// The HTTPS download of goggles::platform::updater on Linux and macOS: the system's curl program (always on macOS,
// on nearly every Linux desktop). Zig used std.http.Client, which brings its own TLS; C3's standard library has none,
// so each system's own client does it (updater_fetch_windows.c3: WinHTTP).
//
// As Zig's client.fetch: a GET with the User-Agent and Accept headers, no proxy (Zig's client used none unless told
// to), up to 3 redirects followed, the whole body read, then the final answer must be "200 OK". curl writes the body
// to its standard output, then the final status code (--write-out), which is held back from the body.
module goggles::platform::updater @feat(!WIN32);
import std::io, std::os::process;

// Zig's fetch: `redirect_behavior = @enumFromInt(3)` for a request without a body
const String ZIG_FETCH_REDIRECT_LIMIT @local = "3";
// the length of curl's "%{http_code}" (always three digits; "000" when there was no answer)
const usz STATUS_CODE_LENGTH @local = 3;

<* The curl command line for `url` (also checked by the tests). *>
fn String[] curl_command_line(Allocator allocator, String url, String accept)
{
	String[] command_line = alloc::new_array(allocator, String, 14);
	command_line[0] = "curl";
	command_line[1] = "--silent";
	command_line[2] = "--location";
	command_line[3] = "--max-redirs";
	command_line[4] = ZIG_FETCH_REDIRECT_LIMIT;
	command_line[5] = "--noproxy";
	command_line[6] = "*";
	command_line[7] = "--user-agent";
	command_line[8] = USER_AGENT;
	command_line[9] = "--header";
	command_line[10] = string::format(allocator, "Accept: %s", accept);
	command_line[11] = "--write-out";
	command_line[12] = "%{http_code}";
	command_line[13] = url;
	return command_line;
}

<*
 Downloads `url` into `sink` (see ReleaseFetcher in updater.c3). NETWORK_FAILED for anything that goes wrong:
 no curl, no connection, a refused TLS session, a failing `sink`, or a final answer other than 200.
*>
fn void? fetch_from_internet(String url, String accept, DownloadedBytesSink sink, void* sink_context) => @pool()
{
	Process? started = process::spawn(curl_command_line(tmem, url, accept), SpawnOptions.INHERIT_ENV);
	if (catch started) return NETWORK_FAILED~;
	Process curl = started;
	defer (void)curl.destroy();
	char[] buffer = alloc::new_array(tmem, char, 64 * 1024 + STATUS_CODE_LENGTH);
	// the last bytes read so far, which may be the status code rather than body
	usz held_back = 0;
	bool sink_failed = false;
	while (true)
	{
		sz? read_count = curl.read_stdout(&buffer[held_back], (sz)(buffer.len - held_back));
		if (catch read_count) break;
		if (read_count <= 0) break;
		usz available = held_back + (usz)read_count;
		if (available > STATUS_CODE_LENGTH)
		{
			usz body_count = available - STATUS_CODE_LENGTH;
			if (!sink_failed && !@ok(sink(sink_context, buffer[:body_count]))) sink_failed = true;
			// why: a forward copy, as the ranges may overlap when fewer than 3 body bytes came
			for (usz index = 0; index < STATUS_CODE_LENGTH; index++) buffer[index] = buffer[body_count + index];
			held_back = STATUS_CODE_LENGTH;
		}
		else
		{
			held_back = available;
		}
	}
	CInt? exit_code = curl.join();
	if (catch exit_code) return NETWORK_FAILED~;
	if (exit_code != 0 || sink_failed || held_back != STATUS_CODE_LENGTH) return NETWORK_FAILED~;
	if ((String)buffer[:STATUS_CODE_LENGTH] != "200") return NETWORK_FAILED~;
}
