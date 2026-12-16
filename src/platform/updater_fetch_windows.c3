// The HTTPS download of goggles::platform::updater on Windows: WinHTTP, the system's own HTTP client (with its TLS).
// Zig used std.http.Client, which brings its own TLS; C3's standard library has none, so each system's own client
// does it (updater_fetch_unix.c3: curl).
//
// As Zig's client.fetch: a GET with the User-Agent and Accept headers, no proxy (Zig's client used none unless told
// to), up to 3 redirects followed, the whole body read, then the final answer must be "200 OK".
module goggles::platform::updater @feat(WIN32) @link("winhttp");
import std::io;

const uint WINHTTP_ACCESS_TYPE_NO_PROXY @local = 1;
const uint WINHTTP_FLAG_SECURE @local = 0x0080_0000;
const uint WINHTTP_OPTION_MAX_HTTP_AUTOMATIC_REDIRECTS @local = 89;
const uint WINHTTP_QUERY_STATUS_CODE @local = 19;
const uint WINHTTP_QUERY_FLAG_NUMBER @local = 0x2000_0000;
const int INTERNET_SCHEME_HTTPS @local = 2;
// Zig's fetch: `redirect_behavior = @enumFromInt(3)` for a request without a body
const uint ZIG_FETCH_REDIRECT_LIMIT @local = 3;
const uint HTTP_STATUS_OK @local = 200;

<* URL_COMPONENTS (winhttp.h). *>
struct WinHttpUrlComponents @local
{
	uint struct_size;
	Char16* scheme;
	uint scheme_length;
	CInt scheme_number;
	Char16* host_name;
	uint host_name_length;
	ushort port;
	Char16* user_name;
	uint user_name_length;
	Char16* password;
	uint password_length;
	Char16* url_path;
	uint url_path_length;
	Char16* extra_info;
	uint extra_info_length;
}

extern fn void* winhttp_open(WString user_agent, uint access_type, WString proxy_name, WString proxy_bypass, uint flags)
	@cname("WinHttpOpen") @local;
extern fn CInt winhttp_crack_url(WString url, uint url_length, uint flags, WinHttpUrlComponents* components)
	@cname("WinHttpCrackUrl") @local;
extern fn void* winhttp_connect(void* session, WString server_name, ushort server_port, uint reserved)
	@cname("WinHttpConnect") @local;
extern fn void* winhttp_open_request(void* connection, WString verb, WString object_name, WString version,
	WString referrer, WString* accept_types, uint flags) @cname("WinHttpOpenRequest") @local;
extern fn CInt winhttp_set_option(void* handle, uint option, void* buffer, uint buffer_length)
	@cname("WinHttpSetOption") @local;
extern fn CInt winhttp_send_request(void* request, WString headers, uint headers_length, void* optional_data,
	uint optional_length, uint total_length, usz context) @cname("WinHttpSendRequest") @local;
extern fn CInt winhttp_receive_response(void* request, void* reserved) @cname("WinHttpReceiveResponse") @local;
extern fn CInt winhttp_query_headers(void* request, uint info_level, WString name, void* buffer, uint* buffer_length,
	uint* index) @cname("WinHttpQueryHeaders") @local;
extern fn CInt winhttp_read_data(void* request, void* buffer, uint bytes_to_read, uint* bytes_read)
	@cname("WinHttpReadData") @local;
extern fn CInt winhttp_close_handle(void* handle) @cname("WinHttpCloseHandle") @local;

<*
 Downloads `url` into `sink` (see ReleaseFetcher in updater.c3). NETWORK_FAILED for anything that goes wrong:
 no connection, a refused or broken TLS session, a failing `sink`, or a final answer other than 200.
*>
fn void? fetch_from_internet(String url, String accept, DownloadedBytesSink sink, void* sink_context) => @pool()
{
	WString? wide_url = url.to_temp_wstring();
	if (catch wide_url) return NETWORK_FAILED~;
	WinHttpUrlComponents parts = {
		.struct_size = WinHttpUrlComponents::size,
		// why: a length of -1 asks for each part as a pointer into wide_url and its length
		.scheme_length = uint::max,
		.host_name_length = uint::max,
		.url_path_length = uint::max,
		.extra_info_length = uint::max,
	};
	if (!winhttp_crack_url(wide_url, 0, 0, &parts)) return NETWORK_FAILED~;
	// the host name, zero-terminated (it sits inside the URL), and the path with the query after it
	sz host_length = parts.host_name_length;
	sz path_length = parts.url_path_length;
	sz query_length = parts.extra_info_length;
	Char16[] host = alloc::new_array(tmem, Char16, host_length + 1);
	host[:host_length] = parts.host_name[:host_length];
	Char16[] path_and_query = alloc::new_array(tmem, Char16, path_length + query_length + 1);
	path_and_query[:path_length] = parts.url_path[:path_length];
	if (query_length > 0) path_and_query[path_length:query_length] = parts.extra_info[:query_length];

	void* session = winhttp_open(USER_AGENT.to_temp_wstring()!!, WINHTTP_ACCESS_TYPE_NO_PROXY, null, null, 0);
	if (!session) return NETWORK_FAILED~;
	defer winhttp_close_handle(session);
	void* connection = winhttp_connect(session, (WString)host.ptr, parts.port, 0);
	if (!connection) return NETWORK_FAILED~;
	defer winhttp_close_handle(connection);
	uint request_flags = parts.scheme_number == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0;
	void* request = winhttp_open_request(connection, "GET".to_temp_wstring()!!, (WString)path_and_query.ptr, null, null,
		null, request_flags);
	if (!request) return NETWORK_FAILED~;
	defer winhttp_close_handle(request);
	uint redirect_limit = ZIG_FETCH_REDIRECT_LIMIT;
	winhttp_set_option(request, WINHTTP_OPTION_MAX_HTTP_AUTOMATIC_REDIRECTS, &redirect_limit, uint::size);

	WString? headers = string::tformat("Accept: %s\r\n", accept).to_temp_wstring();
	if (catch headers) return NETWORK_FAILED~;
	if (!winhttp_send_request(request, headers, uint::max, null, 0, 0, 0)) return NETWORK_FAILED~;
	if (!winhttp_receive_response(request, null)) return NETWORK_FAILED~;

	// the body first, then the status, as Zig's fetch wrote the body before looking at the status
	char[] buffer = alloc::new_array(tmem, char, 64 * 1024);
	while (true)
	{
		uint read_count;
		if (!winhttp_read_data(request, buffer.ptr, (uint)buffer.len, &read_count)) return NETWORK_FAILED~;
		if (read_count == 0) break;
		if (catch sink(sink_context, buffer[:read_count])) return NETWORK_FAILED~;
	}
	uint status_code;
	uint status_size = uint::size;
	if (!winhttp_query_headers(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, null, &status_code,
		&status_size, null)) return NETWORK_FAILED~;
	if (status_code != HTTP_STATUS_OK) return NETWORK_FAILED~;
}
