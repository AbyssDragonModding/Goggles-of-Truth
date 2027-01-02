// Tests for goggles::platform::updater (src/platform/updater*.c3): the five tests of Zig's updater.zig, same cases and
// expectations, then the Zig reference's own answers (updater_zig_values.c3) for version comparison, GitHub's JSON,
// Windows long paths, the player's file names and 45 ZIPs, and whole installs from a fake download.
//
// Nothing here touches the network, downloads anything or replaces a real program: every download is a fake
// (ReleaseFetcher) serving bytes from memory, and every install goes into a fresh folder under the system's temporary
// folder.
module goggles::tests::platform::updater;
import goggles::platform::updater, goggles::platform::native_files, goggles::platform::host;
import goggles::tests::platform::updater_zig_values;
import goggles::core::fs, goggles::formats::flate, goggles::version;
import std::io, std::os, std::time, std::collections::list;

<* A new empty folder under the system's temporary folder (absolute), allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_updater_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

fn String read_text(String folder, String name) @local => (String)fs::read_all(tmem, fs::join(tmem, folder, name))!!;

fn void write_text(String folder, String name, String text) @local
{
	fs::write_all(fs::join(tmem, folder, name), text)!!;
}

// ---------------------------------------------------------------------------------------------------------------------
// Zig's tests
// ---------------------------------------------------------------------------------------------------------------------

fn void a_newer_release_is_found_for_this_system_s_zip() @test => @pool()
{
	String json = `{"tag_name":"0.9.0","html_url":"https://github.com/AbyssDragonModding/Goggles-of-Truth/releases/tag/0.9.0",
 "draft":false,"prerelease":false,"assets":[
  {"name":"Goggles-of-Truth-0.9.0-linux-x64.zip","size":10,
   "browser_download_url":"https://github.com/AbyssDragonModding/Goggles-of-Truth/releases/download/0.9.0/Goggles-of-Truth-0.9.0-linux-x64.zip"},
  {"name":"Goggles-of-Truth-0.9.0-windows-x64.zip","size":20,
   "browser_download_url":"https://github.com/AbyssDragonModding/Goggles-of-Truth/releases/download/0.9.0/Goggles-of-Truth-0.9.0-windows-x64.zip"}]}`;
	Release found = updater::newer_release_from_json(tmem, json, "0.8.0", "windows-x64")!!;
	assert(found.version == "0.9.0");
	assert(found.asset_size == 20);
	// the same version, an older one, and a system without a ZIP: nothing to install
	assert(@catch(updater::newer_release_from_json(tmem, json, "0.9.0", "windows-x64")) == updater::NO_NEWER_RELEASE);
	assert(@catch(updater::newer_release_from_json(tmem, json, "1.0.0", "windows-x64")) == updater::NO_NEWER_RELEASE);
	assert(@catch(updater::newer_release_from_json(tmem, json, "0.8.0", "macos-arm64")) == updater::NO_NEWER_RELEASE);
}

fn void what_the_player_made_is_never_replaced() @test
{
	assert(updater::is_kept_user_file("user_settings.toml"));
	assert(updater::is_kept_user_file("save_backups"));
	assert(updater::is_kept_user_file("error_log.txt"));
	assert(updater::is_kept_user_file("logs"));
	assert(!updater::is_kept_user_file("goggles_cli"));
	assert(!updater::is_kept_user_file("README.md"));
}

fn void an_interrupted_install_is_put_back() @test => @pool()
{
	String folder = make_scratch_folder("interrupted");
	defer (void)fs::delete_tree(folder);
	// goggles_cli was replaced (the new one in place, the old one kept), raven.dll not reached yet, and the player's
	// settings sit beside them
	write_text(folder, "goggles_cli", "new");
	write_text(folder, "goggles_cli" +++ updater::REPLACED_SUFFIX, "old");
	write_text(folder, "raven.dll", "old library");
	write_text(folder, "user_settings.toml", "mine");
	write_text(folder, updater::INSTALL_JOURNAL_NAME, "goggles_cli\nraven.dll\n../outside\n");
	assert(updater::undo_interrupted_install(folder));
	assert(read_text(folder, "goggles_cli") == "old");
	assert(read_text(folder, "raven.dll") == "old library");
	assert(read_text(folder, "user_settings.toml") == "mine");
	assert(!fs::exists(fs::join(tmem, folder, updater::INSTALL_JOURNAL_NAME)));
	// nothing interrupted: nothing to do
	assert(!updater::undo_interrupted_install(folder));
}

fn void an_install_that_is_still_running_is_left_alone() @test => @pool()
{
	String folder = make_scratch_folder("running");
	defer (void)fs::delete_tree(folder);
	write_text(folder, "goggles_cli", "new");
	write_text(folder, "goggles_cli" +++ updater::REPLACED_SUFFIX, "old");
	write_text(folder, updater::INSTALL_JOURNAL_NAME, "goggles_cli");
	InstallLock lock = updater::acquire_install_lock(folder)!!;
	assert(updater::install_is_running(folder));
	assert(!updater::undo_interrupted_install(folder));
	updater::remove_leftovers(folder);
	assert(read_text(folder, "goggles_cli") == "new");
	assert(fs::exists(fs::join(tmem, folder, "goggles_cli" +++ updater::REPLACED_SUFFIX)));
	// a second install can't start meanwhile
	assert(@catch(updater::acquire_install_lock(folder)) == updater::INSTALL_FAILED);
	updater::release_install_lock(folder, lock);
	assert(!updater::install_is_running(folder));
}

fn void versions_compare_as_versions() @test
{
	assert(updater::is_newer_version("0.8.1", "0.8.0"));
	assert(updater::is_newer_version("v0.10.0", "0.9.9"));
	assert(!updater::is_newer_version("0.8.0", "0.8.0"));
	assert(!updater::is_newer_version("latest", "0.8.0"));
}

// ---------------------------------------------------------------------------------------------------------------------
// Against the Zig reference's answers
// ---------------------------------------------------------------------------------------------------------------------

fn void versions_compare_as_zig_s_semantic_version_does() @test
{
	foreach (index, zig_case : updater_zig_values::VERSION_CASES)
	{
		bool newer = updater::is_newer_version(zig_case.candidate, zig_case.current);
		if (newer != zig_case.newer) io::printfn("version case %d: %s vs %s", index, zig_case.candidate, zig_case.current);
		assert(newer == zig_case.newer);
	}
}

<* What newer_release_from_json gave, as the harness printed it. *>
fn String release_outcome(String json, String current, String system) @local
{
	Release? found = updater::newer_release_from_json(tmem, json, current, system);
	if (catch failure = found) return failure == updater::NO_NEWER_RELEASE ? "null" : "error";
	return string::tformat("%s|%s|%s|%s|%d", found.version, found.page_url, found.asset_name, found.asset_url,
		found.asset_size);
}

fn void github_s_answers_read_as_zig_read_them() @test
{
	foreach (index, zig_case : updater_zig_values::RELEASE_CASES)
	{
		@pool()
		{
			String outcome = release_outcome(zig_case.json, zig_case.current, zig_case.system);
			if (outcome != zig_case.expected) io::printfn("release case %d: %s\n  got %s\n  Zig %s", index, zig_case.json, outcome, zig_case.expected);
			assert(outcome == zig_case.expected);
		};
	}
}

fn void long_windows_paths_get_the_prefix_zig_gave_them() @test
{
	foreach (index, zig_case : updater_zig_values::LONG_PATH_CASES)
	{
		@pool()
		{
			String outcome;
			Char16[]? wide = updater::windows_long_path(tmem, zig_case.path);
			if (catch wide)
			{
				outcome = "FAIL";
			}
			else
			{
				DString hex;
				hex.init(tmem);
				foreach (unit : wide) hex.appendf("%04x", unit);
				// the terminating zero is there, past the slice
				assert(wide.ptr[wide.len] == 0);
				outcome = hex.str_view();
			}
			if (outcome != zig_case.utf16_hex) io::printfn("long path case %d: %s", index, zig_case.path);
			assert(outcome == zig_case.utf16_hex);
		};
	}
}

fn void the_player_s_files_are_recognized_as_on_windows() @test
{
	foreach (zig_case : updater_zig_values::KEPT_NAME_CASES)
	{
		$if host::FILE_NAMES_IGNORE_CASE:
			assert(updater::is_kept_user_file(zig_case.name) == zig_case.kept);
		$else
			// names are compared exactly here: only the exact names are kept
			bool exact = false;
			foreach (kept : updater::KEPT_USER_FILES) if (kept == zig_case.name) exact = true;
			assert(updater::is_kept_user_file(zig_case.name) == exact);
		$endif
	}
}

<* The unpacked tree as the harness printed it: sorted by name, folders "name/;", files "name=hex;". *>
fn void append_tree(DString* out, String folder, String prefix) @local
{
	String[] names = fs::list_dir_sorted(tmem, folder)!!;
	foreach (name : names)
	{
		String path = fs::join(tmem, folder, name);
		if (fs::is_dir(path))
		{
			out.appendf("%s%s/;", prefix, name);
			append_tree(out, path, string::tformat("%s%s/", prefix, name));
		}
		else
		{
			out.appendf("%s%s=", prefix, name);
			foreach (byte : fs::read_all(tmem, path)!!) out.appendf("%02x", byte);
			out.append_char(';');
		}
	}
}

fn char[] bytes_from_hex(String hex) @local
{
	char[] bytes = alloc::new_array(tmem, char, hex.len / 2);
	foreach (index, &byte : bytes)
	{
		String pair = hex[index * 2:2];
		*byte = (char)pair.to_int(16)!!;
	}
	return bytes;
}

fn void zips_unpack_as_zig_s_std_zip_did() @test => @pool()
{
	String root = make_scratch_folder("zips");
	defer (void)fs::delete_tree(root);
	foreach (index, zig_case : updater_zig_values::ZIP_CASES)
	{
		@pool()
		{
			String destination = fs::join(tmem, root, zig_case.name);
			fs::make_path(destination)!!;
			String outcome;
			if (catch updater::extract_zip(destination, bytes_from_hex(zig_case.zip_hex)))
			{
				outcome = "error";
			}
			else
			{
				DString tree;
				tree.init(tmem);
				append_tree(&tree, destination, "");
				outcome = tree.str_view();
			}
			if (outcome != zig_case.expected) io::printfn("zip case %s:\n  got %s\n  Zig %s", zig_case.name, outcome, zig_case.expected);
			assert(outcome == zig_case.expected);
		};
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Whole installs from fake downloads
// ---------------------------------------------------------------------------------------------------------------------

<* One file of a ZIP the tests make. *>
struct TestZipEntry @local
{
	String name;
	String contents;
	bool deflated;
}

<* A small ZIP (stored or deflated entries, no comment), as the release workflow's ZIP tool writes them. *>
fn char[] make_zip(TestZipEntry[] entries) @local
{
	DString zip;
	zip.init(tmem);
	DString central;
	central.init(tmem);
	foreach (entry : entries)
	{
		char[] data = entry.deflated ? flate::compress(tmem, entry.contents, RAW, flate::DEFAULT) : (char[])entry.contents;
		ushort method = entry.deflated ? 8 : 0;
		uint crc = (uint)crc32_of(entry.contents);
		sz local_offset = zip.len();
		append_u32(&zip, 0x0403_4b50);
		append_u16(&zip, 20);
		append_u16(&zip, 0);
		append_u16(&zip, method);
		append_u16(&zip, 0x6000);
		append_u16(&zip, 0x5c22);
		append_u32(&zip, crc);
		append_u32(&zip, (uint)data.len);
		append_u32(&zip, (uint)entry.contents.len);
		append_u16(&zip, (ushort)entry.name.len);
		append_u16(&zip, 0);
		zip.append_string(entry.name);
		zip.append_bytes(data);

		append_u32(&central, 0x0201_4b50);
		append_u16(&central, 20);
		append_u16(&central, 20);
		append_u16(&central, 0);
		append_u16(&central, method);
		append_u16(&central, 0x6000);
		append_u16(&central, 0x5c22);
		append_u32(&central, crc);
		append_u32(&central, (uint)data.len);
		append_u32(&central, (uint)entry.contents.len);
		append_u16(&central, (ushort)entry.name.len);
		append_u16(&central, 0);
		append_u16(&central, 0);
		append_u16(&central, 0);
		append_u16(&central, 0);
		append_u32(&central, 0);
		append_u32(&central, (uint)local_offset);
		central.append_string(entry.name);
	}
	sz central_offset = zip.len();
	zip.append_dstring(central);
	append_u32(&zip, 0x0605_4b50);
	append_u16(&zip, 0);
	append_u16(&zip, 0);
	append_u16(&zip, (ushort)entries.len);
	append_u16(&zip, (ushort)entries.len);
	append_u32(&zip, (uint)central.len());
	append_u32(&zip, (uint)central_offset);
	append_u16(&zip, 0);
	return (char[])zip.str_view();
}

fn void append_u16(DString* out, ushort value) @local
{
	out.append_char((char)value);
	out.append_char((char)(value >> 8));
}

fn void append_u32(DString* out, uint value) @local
{
	append_u16(out, (ushort)value);
	append_u16(out, (ushort)(value >> 16));
}

<* CRC-32 (the ZIP one), for the ZIPs the tests make. *>
fn uint crc32_of(String data) @local
{
	uint crc = 0xFFFF_FFFF;
	foreach (byte : data)
	{
		crc ^= byte;
		for (int bit = 0; bit < 8; bit++) crc = (crc & 1) ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1;
	}
	return ~crc;
}

// The fake download: what it serves, and what it was asked for.
char[] fake_download_bytes @local;
bool fake_download_fails @local;
// why: kept in fixed buffers, as the updater calls the fetcher inside its own scratch-memory pool
char[512] fake_download_url_buffer @local;
char[128] fake_download_accept_buffer @local;
String fake_download_url @local;
String fake_download_accept @local;

fn String remember_text(char[] buffer, String text) @local
{
	buffer[:text.len] = text[..];
	return (String)buffer[:text.len];
}

<* Serves `fake_download_bytes` in 7-byte pieces, as a slow connection would; never touches the network. *>
fn void? fake_fetch(String url, String accept, DownloadedBytesSink sink, void* sink_context) @local
{
	fake_download_url = remember_text(&fake_download_url_buffer, url);
	fake_download_accept = remember_text(&fake_download_accept_buffer, accept);
	if (fake_download_fails) return updater::NETWORK_FAILED~;
	for (usz start = 0; start < fake_download_bytes.len; start += 7)
	{
		usz end = start + 7 < fake_download_bytes.len ? start + 7 : fake_download_bytes.len;
		sink(sink_context, fake_download_bytes[start:end - start])!;
	}
}

List{String} reported_lines @local;
ulong last_received @local;
ulong last_total @local;
int download_reports @local;

fn void record_line(void* context, String line) @local
{
	// why: on the heap, as the updater reports from inside its own scratch-memory pool
	reported_lines.push(line.copy(mem));
}

fn void record_download(void* context, ulong received, ulong total) @local
{
	assert(received > last_received || download_reports == 0);
	last_received = received;
	last_total = total;
	download_reports++;
}

fn void free_reports() @local
{
	foreach (line : reported_lines) line.free(mem);
	reported_lines.free();
}

fn void reset_reports() @local
{
	free_reports();
	reported_lines.init(mem);
	last_received = 0;
	last_total = 0;
	download_reports = 0;
}

fn void a_release_is_installed_from_a_fake_download() @test => @pool()
{
	String system_name = updater::release_system_name();
	if (system_name.len == 0) return;
	String folder = make_scratch_folder("install");
	defer (void)fs::delete_tree(folder);
	// the program as it is: an old window, an old library, the player's settings and a file the release doesn't have
	write_text(folder, "goggles_cli", "old cli");
	write_text(folder, "raven.dll", "old library");
	write_text(folder, "user_settings.toml", "mine");
	write_text(folder, "notes.txt", "kept as is");
	fs::make_path(fs::join(tmem, folder, "docs"))!!;
	write_text(folder, "docs/old.txt", "old docs");

	String top = string::tformat("Goggles-of-Truth-0.9.0-%s/", system_name);
	TestZipEntry[*] entries = {
		{ .name = top },
		{ .name = top.tconcat("goggles_cli"), .contents = "new cli" },
		{ .name = top.tconcat("raven.dll"), .contents = "new library library library library", .deflated = true },
		{ .name = top.tconcat("docs/"), },
		{ .name = top.tconcat("docs/new.txt"), .contents = "new docs" },
		// a release never holds the player's files; one that did would not replace them
		{ .name = top.tconcat("user_settings.toml"), .contents = "the release's" },
	};
	fake_download_bytes = make_zip(&entries);
	fake_download_fails = false;
	Release release = {
		.version = "0.9.0",
		.page_url = updater::RELEASES_PAGE,
		.asset_name = string::tformat("Goggles-of-Truth-0.9.0-%s.zip", system_name),
		.asset_url = "https://github.com/AbyssDragonModding/Goggles-of-Truth/releases/download/0.9.0/x.zip",
		.asset_size = fake_download_bytes.len,
	};
	reset_reports();
	defer free_reports();
	DownloadProgress download_progress = { .report = &record_download };
	updater::download_and_install_using(release, folder, &record_line, null, download_progress, &fake_fetch)!!;

	assert(fake_download_url == release.asset_url);
	assert(fake_download_accept == "application/octet-stream");
	assert(reported_lines.len() == 4);
	assert(reported_lines[0] == string::tformat("Update: downloading %s (%d KB)...", release.asset_name,
		release.asset_size / 1024));
	assert(reported_lines[1] == "Update: unpacking...");
	assert(reported_lines[2] == "Update: installing...");
	assert(reported_lines[3] == "Update: version 0.9.0 installed.");
	assert(download_reports > 1);
	assert(last_received == release.asset_size && last_total == release.asset_size);

	assert(read_text(folder, "goggles_cli") == "new cli");
	assert(read_text(folder, "raven.dll") == "new library library library library");
	assert(read_text(folder, "docs/new.txt") == "new docs");
	assert(!fs::exists(fs::join(tmem, folder, "docs", "old.txt")));
	assert(read_text(folder, "user_settings.toml") == "mine");
	assert(read_text(folder, "notes.txt") == "kept as is");
	// the replaced ones wait for the next start; the journal and the lock are gone
	assert(read_text(folder, "goggles_cli" +++ updater::REPLACED_SUFFIX) == "old cli");
	assert(read_text(folder, "docs" +++ updater::REPLACED_SUFFIX +++ "/old.txt") == "old docs");
	assert(!fs::exists(fs::join(tmem, folder, updater::INSTALL_JOURNAL_NAME)));
	assert(!fs::exists(fs::join(tmem, folder, updater::INSTALL_LOCK_NAME)));
	$if native_files::FILES_HAVE_EXECUTE_BIT:
		assert(native_files::permission_bits_of(fs::join(tmem, folder, "goggles_cli"))!! == 0o755);
	$endif

	// the next start: nothing interrupted, the leftovers go
	assert(!updater::undo_interrupted_install(folder));
	updater::remove_leftovers(folder);
	assert(!fs::exists(fs::join(tmem, folder, "goggles_cli" +++ updater::REPLACED_SUFFIX)));
	assert(!fs::exists(fs::join(tmem, folder, "docs" +++ updater::REPLACED_SUFFIX)));
	assert(!fs::exists(fs::join(tmem, folder, updater::STAGING_FOLDER_NAME)));
	assert(read_text(folder, "goggles_cli") == "new cli");
	assert(read_text(folder, "notes.txt") == "kept as is");
}

fn void a_failed_install_changes_nothing() @test => @pool()
{
	String system_name = updater::release_system_name();
	if (system_name.len == 0) return;
	String folder = make_scratch_folder("failed");
	defer (void)fs::delete_tree(folder);
	write_text(folder, "goggles_cli", "old cli");
	Release release = {
		.version = "0.9.0",
		.page_url = updater::RELEASES_PAGE,
		.asset_name = string::tformat("Goggles-of-Truth-0.9.0-%s.zip", system_name),
		.asset_url = "https://github.com/AbyssDragonModding/Goggles-of-Truth/releases/download/0.9.0/x.zip",
	};
	DownloadProgress no_reports;

	// the download fails
	fake_download_fails = true;
	fake_download_bytes = {};
	reset_reports();
	defer free_reports();
	assert(@catch(updater::download_and_install_using(release, folder, &record_line, null, no_reports, &fake_fetch))
		== updater::NETWORK_FAILED);
	// it stops early (fewer bytes than GitHub said)
	TestZipEntry[*] entries = { { .name = string::tformat("Goggles-of-Truth-0.9.0-%s/goggles_cli", system_name), .contents = "new" } };
	fake_download_fails = false;
	fake_download_bytes = make_zip(&entries);
	release.asset_size = fake_download_bytes.len + 1;
	assert(@catch(updater::download_and_install_using(release, folder, &record_line, null, no_reports, &fake_fetch))
		== updater::NETWORK_FAILED);
	// a ZIP that isn't one, and one for another version's folder
	release.asset_size = 0;
	fake_download_bytes = "not a zip";
	assert(@catch(updater::download_and_install_using(release, folder, &record_line, null, no_reports, &fake_fetch))
		== updater::BAD_RELEASE);
	TestZipEntry[*] other_version = { { .name = string::tformat("Goggles-of-Truth-0.9.1-%s/goggles_cli", system_name), .contents = "new" } };
	fake_download_bytes = make_zip(&other_version);
	assert(@catch(updater::download_and_install_using(release, folder, &record_line, null, no_reports, &fake_fetch))
		== updater::BAD_RELEASE);
	// another program installs right now
	fake_download_bytes = make_zip(&entries);
	InstallLock lock = updater::acquire_install_lock(folder)!!;
	assert(@catch(updater::download_and_install_using(release, folder, &record_line, null, no_reports, &fake_fetch))
		== updater::INSTALL_FAILED);
	updater::release_install_lock(folder, lock);

	assert(read_text(folder, "goggles_cli") == "old cli");
	assert(!fs::exists(fs::join(tmem, folder, "goggles_cli" +++ updater::REPLACED_SUFFIX)));
	assert(!fs::exists(fs::join(tmem, folder, updater::INSTALL_JOURNAL_NAME)));
	// and it works once nothing is in the way
	updater::download_and_install_using(release, folder, &record_line, null, no_reports, &fake_fetch)!!;
	assert(read_text(folder, "goggles_cli") == "new");
}

fn void the_newest_release_is_asked_for_from_a_fake_github() @test => @pool()
{
	String system_name = updater::release_system_name();
	if (system_name.len == 0) return;
	String json = string::tformat(`{"tag_name":"v99.0.0","assets":[{"name":"Goggles-of-Truth-99.0.0-%s.zip","size":7,"browser_download_url":"https://github.com/AbyssDragonModding/Goggles-of-Truth/releases/download/v99.0.0/z.zip"}]}`, system_name);
	fake_download_bytes = (char[])json;
	fake_download_fails = false;
	Release found = updater::find_release_newer_than_using(mem, version::RELEASE_VERSION, &fake_fetch)!!;
	defer found.free(mem);
	assert(fake_download_url == "https://api.github.com/repos/AbyssDragonModding/Goggles-of-Truth/releases/latest");
	assert(fake_download_accept == "application/vnd.github+json");
	assert(found.version == "99.0.0");
	assert(found.page_url == updater::RELEASES_PAGE);
	assert(found.asset_size == 7);
	assert(@catch(updater::find_release_newer_than_using(mem, "99.0.0", &fake_fetch)) == updater::NO_NEWER_RELEASE);
	fake_download_fails = true;
	assert(@catch(updater::find_release_newer_than_using(mem, "0.1.0", &fake_fetch)) == updater::NETWORK_FAILED);
}

fn void the_window_starts_from_the_program_folder() @test => @pool()
{
	String[] command = updater::window_start_command(mem, "/apps/goggles");
	defer updater::free_window_start_command(mem, command);
	if (!updater::RELEASE_HAS_WINDOW)
	{
		assert(command.len == 0);
		return;
	}
	$switch host::HOST_SYSTEM:
		$case MACOS:
			assert(command.len == 2 && command[0] == "open");
			assert(command[1] == fs::join(tmem, "/apps/goggles", "Goggles of Truth Randomizer.app"));
		$case WINDOWS:
			assert(command.len == 1 && command[0] == fs::join(tmem, "/apps/goggles", "goggles_of_truth_rando.exe"));
		$default:
			assert(command.len == 1 && command[0] == fs::join(tmem, "/apps/goggles", "goggles_of_truth_rando"));
	$endswitch
}

fn void names_and_texts_match_zig() @test
{
	assert(updater::USER_AGENT == "Goggles-of-Truth-Randomizer/0.9.2");
	assert(updater::RELEASES_PAGE == "https://github.com/AbyssDragonModding/Goggles-of-Truth/releases");
	assert(updater::APP_BUNDLE_NAME == "Goggles of Truth Randomizer.app");
	assert(updater::update_fault_zig_name(updater::NETWORK_FAILED) == "NetworkFailed");
	assert(updater::update_fault_zig_name(updater::BAD_RELEASE) == "BadRelease");
	assert(updater::update_fault_zig_name(updater::INSTALL_FAILED) == "InstallFailed");
	$if env::WIN32 && env::X86_64:
		assert(updater::release_system_name() == "windows-x64" && updater::RELEASE_HAS_WINDOW);
	$endif
}
