<*
 Loading `http://` and `https://` uris (Rust: `egui_extras::loaders::http_loader`).

 `HttpLoader` caches what an `HttpFetcher` delivers. The C3 egui loads synchronously, so a fetcher
 should call its callback before `fetch` returns (as `TcpHttpFetcher` does); a fetch that is still
 running is reported as `HTTP_PENDING`. `TcpHttpFetcher` speaks plain HTTP/1.0 over `std::net`;
 `https://` needs TLS, which is not available in pure C3, so it fails with `HTTPS_NOT_SUPPORTED`.
*>
module egui_extras::image;
import egui, std::collections::map, std::io;

<*
 HTTP_PENDING: the fetch has not finished yet.
 HTTPS_NOT_SUPPORTED: `https://` needs TLS, which this port does not have.
 HTTP_ERROR: a non-2xx status, a malformed response or a malformed url.
*>
excuse HTTP_PENDING, HTTPS_NOT_SUPPORTED, HTTP_ERROR;

<* A fetched file. Rust: `egui_extras::loaders::http_loader::HttpFile`. *>
struct HttpFile
{
	<* The contents of the file (the body). *>
	char[] bytes;
	<* The value of the `Content-Type` header; empty if there is none (Rust: `Option<String>`). *>
	String mime;
}

<*
 Called by an `HttpFetcher` when a download finishes. Receives the result of the fetch: the file,
 or null and the error (Rust: `HttpFetchCallback`, a boxed `FnOnce(Result<HttpFile, String>)`). The file only lives during the call: copy what you keep.
*>
alias HttpFetchCallback = fn void(HttpFile* file, fault error, void* user);

<*
 Downloads files over `http://` and `https://` for an `HttpLoader`.
 Rust: `egui_extras::loaders::http_loader::HttpFetcher`.

 Implement this to use your own HTTP client with `HttpLoader`.
*>
interface HttpFetcher
{
	<*
	 Start a GET request for `uri`, and call `on_done` (with `user`) with the result, exactly once.
	 Responses with a non-success status code should be reported as errors. Unlike Rust, this
	 should call `on_done` before returning (see the module doc).
	*>
	fn void fetch(String uri, HttpFetchCallback on_done, void* user);
}

<* A cache entry of the HttpLoader. *>
struct HttpEntry @private
{
	bool ready;
	fault error;
	char[] bytes;   // allocated with the loader's cache allocator
	String mime;    // allocated with the loader's cache allocator
}

<*
 A `BytesLoader` for `http://` and `https://` URIs.
 Rust: `egui_extras::loaders::http_loader::HttpLoader`.

 The actual downloading is done by an `HttpFetcher`.

 To use your own `HttpFetcher`, install this loader before calling
 `egui_extras::install_image_loaders`.
*>
struct HttpLoader (egui::BytesLoader)
{
	HttpFetcher fetcher;
	HashMap{String, HttpEntry} cache;
	<* The allocator of the cache; `mem` when zero (see `http_loader::new`). *>
	Allocator allocator;
}

<* Rust: `HttpLoader::ID` (also via `id()`). *>
fn String HttpLoader.id(&self) @dynamic => http_loader::ID;

struct HttpDone @private
{
	HttpLoader* loader;
	String uri;
}

<* The bytes of an `http(s)://` uri; other uris are `IMAGE_NOT_SUPPORTED`. *>
fn char[]? HttpLoader.load(&self, Allocator allocator, String uri) @dynamic
{
	if (!uri.starts_with("http://") && !uri.starts_with("https://")) return egui::IMAGE_NOT_SUPPORTED~;
	if (!self.cache.is_initialized()) self.cache.init(self.allocator ?: mem);
	if (!self.cache.has_key(uri))
	{
		self.cache.set(uri, {});
		HttpDone done = { self, uri };
		self.fetcher.fetch(uri, fn (HttpFile* file, fault error, void* user) {
			HttpDone* d = user;
			HttpEntry*? e = d.loader.cache.get_ref(d.uri);
			if (catch e) return;  // forgotten while loading
			e.ready = true;
			e.error = error;
			if (file)
			{
				Allocator a = d.loader.cache.allocator;
				e.bytes = (char[])((String)file.bytes).copy(a);
				e.mime = file.mime.copy(a);
			}
		}, &done);
	}
	HttpEntry* e = self.cache.get_ref(uri)!!;
	if (!e.ready) return HTTP_PENDING~;
	if (e.error) return e.error~;
	return (char[])((String)e.bytes).copy(allocator);
}

<* Free the entry's bytes and mime, allocated with `allocator` (internal). *>
fn void HttpEntry.free(&self, Allocator allocator)
{
	if (self.bytes.ptr) alloc::free(allocator, self.bytes.ptr);
	if (self.mime.ptr) alloc::free(allocator, self.mime.ptr);
	*self = {};
}

<* The Content-Type of a loaded uri, empty if unknown or not loaded. Rust: the `mime` of `BytesPoll::Ready`. *>
fn String HttpLoader.mime(&self, String uri)
{
	if (!self.cache.is_initialized()) return "";
	if (try e = self.cache.get_ref(uri)) return e.mime;
	return "";
}

<* Drop the cached file of `uri`. Rust: `BytesLoader::forget`. *>
fn void HttpLoader.forget(&self, String uri)
{
	if (!self.cache.is_initialized()) return;
	if (try e = self.cache.get_ref(uri))
	{
		e.free(self.cache.allocator);
		(void)self.cache.remove(uri);
	}
}

<* Drop all cached files. Rust: `BytesLoader::forget_all`. *>
fn void HttpLoader.forget_all(&self) @dynamic
{
	if (!self.cache.is_initialized()) return;
	Allocator allocator = self.cache.allocator;
	self.cache.@each(; String key, HttpEntry value) { value.free(allocator); };
	self.cache.free();
	self.cache = {}; // a freed map keeps its allocator but no table: start over on the next load
}

<* Release the cache (Rust: `Drop`; `Context.free` does this through `forget_all`). The loader stays usable. *>
fn void HttpLoader.free(&self) => self.forget_all();

<* Bytes used by the cache. Rust: `BytesLoader::byte_size`. *>
fn sz HttpLoader.byte_size(&self)
{
	sz n = 0;
	if (!self.cache.is_initialized()) return 0;
	self.cache.@each(; String key, HttpEntry value) { n += value.bytes.len + value.mime.len; };
	return n;
}

<* Is a fetch still running? Rust: `BytesLoader::has_pending`. *>
fn bool HttpLoader.has_pending(&self)
{
	bool pending = false;
	if (!self.cache.is_initialized()) return false;
	self.cache.@each(; String key, HttpEntry value) { pending |= !value.ready; };
	return pending;
}

<*
 Parse a complete HTTP/1.x response (status line, headers, body; `Transfer-Encoding: chunked`
 is supported). The file's bytes and mime point into `raw` or are allocated with `allocator`.

 @return? HTTP_ERROR
*>
fn HttpFile? parse_http_response(char[] raw, Allocator allocator = tmem)
{
	HttpFile out;
	String text = (String)raw;
	sz? header_end = text.index_of("\r\n\r\n");
	if (catch header_end) return HTTP_ERROR~;
	String head = text[:header_end];
	char[] body = raw[header_end + 4..];
	// Status line: HTTP/1.1 200 OK
	if (!head.starts_with("HTTP/")) return HTTP_ERROR~;
	sz? sp = head.index_of_char(' ');
	if (catch sp) return HTTP_ERROR~;
	if (sp + 4 > head.len) return HTTP_ERROR~;
	int status = 0;
	for (sz i = sp + 1; i < sp + 4; i++)
	{
		char c = head[i];
		if (c < '0' || c > '9') return HTTP_ERROR~;
		status = status * 10 + (c - '0');
	}
	if (status < 200 || status >= 300) return HTTP_ERROR~;

	bool chunked = false;
	out.mime = "";
	foreach (line : head.tsplit("\r\n"))
	{
		sz? colon = line.index_of_char(':');
		if (catch colon) continue;
		String name = line[:colon].trim();
		String value = line[colon + 1..].trim();
		if (ascii_eq_ignore_case(name, "content-type")) out.mime = value;
		if (ascii_eq_ignore_case(name, "transfer-encoding") && ascii_eq_ignore_case(value, "chunked")) chunked = true;
	}
	if (!chunked)
	{
		out.bytes = body;
		return out;
	}
	DString d;
	d.init(allocator);
	sz at = 0;
	while (true)
	{
		String rest = (String)body[at..];
		sz? eol = rest.index_of("\r\n");
		if (catch eol) return HTTP_ERROR~;
		sz size = 0;
		foreach (c : rest[:eol])
		{
			int v;
			switch
			{
				case c >= '0' && c <= '9': v = c - '0';
				case c >= 'a' && c <= 'f': v = c - 'a' + 10;
				case c >= 'A' && c <= 'F': v = c - 'A' + 10;
				default: v = -1;
			}
			if (v < 0) break;  // chunk extensions
			size = size * 16 + v;
		}
		at += eol + 2;
		if (size == 0) break;
		if (at + size > body.len) return HTTP_ERROR~;
		d.append((String)body[at : size]);
		at += size + 2;
	}
	out.bytes = (char[])d.str_view();
	return out;
}

fn bool ascii_eq_ignore_case(String a, String b) @private
{
	if (a.len != b.len) return false;
	for (sz i = 0; i < a.len; i++)
	{
		char x = a[i];
		char y = b[i];
		if (x >= 'A' && x <= 'Z') x += 32;
		if (y >= 'A' && y <= 'Z') y += 32;
		if (x != y) return false;
	}
	return true;
}

<* The parts of an `http://` uri (slices of the uri). *>
struct HttpUri
{
	String host;  // host name or address
	int port;     // 80 unless given
	String path;  // "/" unless given
}

<*
 Split `http://host[:port]/path` into its parts.

 @return? HTTPS_NOT_SUPPORTED, HTTP_ERROR
*>
fn HttpUri? split_http_uri(String uri)
{
	if (uri.starts_with("https://")) return HTTPS_NOT_SUPPORTED~;
	if (!uri.starts_with("http://")) return HTTP_ERROR~;
	String rest = uri[7..];
	sz slash = rest.index_of_char('/') ?? rest.len;
	String authority = rest[:slash];
	HttpUri out = { authority, 80, slash < rest.len ? rest[slash..] : "/" };
	if (try colon = authority.rindex_of_char(':'))
	{
		out.host = authority[:colon];
		int p = 0;
		foreach (c : authority[colon + 1..])
		{
			if (c < '0' || c > '9') return HTTP_ERROR~;
			p = p * 10 + (c - '0');
		}
		if (p <= 0 || p > 65535) return HTTP_ERROR~;
		out.port = p;
	}
	if (out.host.len == 0) return HTTP_ERROR~;
	return out;
}

<* Constructors and constants of `HttpLoader` (Rust: `HttpLoader::...`). *>
module egui_extras::image::http_loader;
import egui_extras::image;

<* Rust: `HttpLoader::ID`. *>
const String ID = "egui_extras::loaders::http_loader::HttpLoader";

<* A loader using `fetcher` (kept by reference), its cache allocated with `allocator`. Rust: `HttpLoader::new`. *>
fn HttpLoader new(HttpFetcher fetcher, Allocator allocator = mem) => { .fetcher = fetcher, .allocator = allocator };

<* A plain-HTTP fetcher over TCP (not on wasm). *>
module egui_extras::image @feat(!WASM);
import std::net, std::net::tcp, std::io, std::time;

<*
 Fetches `http://` uris with a blocking HTTP/1.0 GET over `std::net` (C3 stand-in for Rust's
 `EhttpHttpFetcher`, which uses `ehttp`). `https://` fails with `HTTPS_NOT_SUPPORTED`.
*>
struct TcpHttpFetcher (HttpFetcher)
{
	int unused;
}

<* GET `uri` and call `on_done` before returning. *>
fn void TcpHttpFetcher.fetch(&self, String uri, HttpFetchCallback on_done, void* user) @dynamic
{
	@pool()
	{
		HttpFile? file = http_get(uri);
		if (catch err = file)
		{
			on_done(null, err, user);
		}
		else
		{
			HttpFile f = file;
			on_done(&f, {}, user);
		}
	};
}

<* GET `uri` over a plain TCP connection (faults: `split_http_uri`'s, network errors, `HTTP_ERROR`); the file lives in `tmem`. *>
fn HttpFile? http_get(String uri) @private
{
	HttpUri u = split_http_uri(uri)!;
	TcpSocket socket = tcp::connect(u.host, u.port, time::sec(10))!;
	defer (void)socket.close();  // nothing to do if closing fails
	String request = string::tformat("GET %s HTTP/1.0\r\nHost: %s\r\nUser-Agent: egui_extras\r\nConnection: close\r\n\r\n", u.path, u.host);
	socket.write(request)!;
	DString response;
	response.init(tmem);
	char[4096] buf;
	while (true)
	{
		sz n = socket.read(&buf)!;
		if (n == 0) break;
		response.append((String)buf[:n]);
	}
	return parse_http_response((char[])response.str_view(), tmem);
}
