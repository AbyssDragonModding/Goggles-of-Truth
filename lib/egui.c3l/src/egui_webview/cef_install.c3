<*
 Where CEF's files are on this machine, and the download that puts them there (chromium/install.rs,
 chromium/install/download.rs, chromium/temp_cache.rs).

 CEF for this build lives in `<cef_dir>/<CEF version>/cef_<os>_<arch>`, with the files of the archive's `Release`
 and `Resources` folders in one flat folder, as Rust's `cef` crate lays it out. Nothing is downloaded unless the app
 calls `cef_install`.

 Deviations from Rust, which links ureq, bzip2, tar and sha1 crates: the download runs `curl` and the archive is
 unpacked with `tar` (both ship with Windows 10 and later, macOS and common Linux distributions), on a thread of its
 own; the SHA-1 is computed while the archive arrives (`std::hash::sha1`). The archive is saved next to the final
 folder before it is unpacked, where Rust unpacks while it downloads. Rust's `install.lock`, which keeps two
 processes from installing at once, is not ported.
*>
module egui_webview @feat(!WASM);
import egui, std::io, std::core::string, std::collections::list, std::os::env, std::io::path, std::thread, std::hash::sha1, std::time;
import std::os::process @norecurse;
import std::math @norecurse;
import epaint::corner_radius;
import libc;

<* CEF's build server (Rust: `DOWNLOAD_URL`). *>
const String CEF_DEFAULT_DOWNLOAD_URL = "https://cef-builds.spotifycdn.com";
<* The environment variable that says where to download CEF from (Rust: `DOWNLOAD_URL_ENV`). *>
const String CEF_DOWNLOAD_URL_ENV = "CEF_DOWNLOAD_URL";
<* The environment variable with a CEF folder, as a help for development (Rust: `env_dir`). *>
const String CEF_PATH_ENV = "CEF_PATH";
<* The bytes in a mebibyte. *>
const ulong MIB = 1024 * 1024;

<* Rust's `std::env::consts::OS` of this target. *>
const String CEF_OS = env::WIN32 ? "windows" : env::DARWIN ? "macos" : "linux";
<* Rust's `std::env::consts::ARCH` of this target. *>
const String CEF_ARCH = env::AARCH64 ? "aarch64" : env::ARCH_64_BIT ? "x86_64" : env::WIN32 ? "x86" : "arm";
<* The platform name of CEF's build server for this target. *>
const String CEF_PLATFORM = env::WIN32
	? (env::AARCH64 ? "windowsarm64" : env::ARCH_64_BIT ? "windows64" : "windows32")
	: env::DARWIN ? (env::AARCH64 ? "macosarm64" : "macosx64")
	: (env::AARCH64 ? "linuxarm64" : env::ARCH_64_BIT ? "linux64" : "linuxarm");

<* The archive that `cef_install` downloads (Rust: `cef::sys::ARCHIVE_NAME`). *>
const String CEF_ARCHIVE_NAME = "cef_binary_" +++ cef_capi::VERSION_FULL +++ "_" +++ CEF_PLATFORM +++ "_minimal.tar.bz2";

<* The size and SHA-1 of the archive on CEF's build server (Rust: `cef::sys::ARCHIVE_SIZE`, `ARCHIVE_SHA1`). *>
fn ulong cef_archive_size() @local => @archive_info()[0].to_ulong()!!;
fn String cef_archive_sha1() => @archive_info()[1];

macro String[2] @archive_info() @private
{
	$switch CEF_PLATFORM:
		$case "windows64": return { "181219954", "2b5634cb982bdac9463a161e009240fcb2601726" };
		$case "windowsarm64": return { "174242410", "070e9ff0131b1e973848aebaccf9711ce5491b08" };
		$case "windows32": return { "159212571", "4f98021859fadd4f649e563e9779fb674981ed65" };
		$case "linux64": return { "339832832", "8254a68ce46a6eff19c76ad964dcab5f5d50b02d" };
		$case "linuxarm64": return { "435642106", "3631929f252895b585ed044fa4c3ee26d1d6727d" };
		$case "linuxarm": return { "418286233", "bd1928a54eac4226fc538f1afa7adaad6e9808b2" };
		$case "macosarm64": return { "140860980", "065a3f6ef3b792f634a000043e66904435a40b9f" };
		$default: return { "149281486", "7bbdda4e68b311ad5b62aa163b64e3afbfd870c1" };
	$endswitch
}

<* The size in bytes of the archive that `cef_install` downloads. Show it before the user agrees (Rust: `cef_download_size`). *>
fn ulong cef_download_size() => cef_archive_size();

// ---------------------------------------------------------------------------------------------------------------------
// Paths

<* The platform's path separator. *>
const String SEP @private = env::WIN32 ? "\\" : "/";

<* `a` and `b` joined with the platform's separator, in `allocator`. *>
fn String cef_join_path(Allocator allocator, String a, String b)
{
	if (!a.len) return b.copy(allocator);
	if (a[^1] == '/' || a[^1] == '\\') return string::format(allocator, "%s%s", a, b);
	return string::format(allocator, "%s%s%s", a, SEP, b);
}

<* The folder that holds `p` (its text before the last separator), or NOT_FOUND. *>
fn String? cef_parent_dir(String p)
{
	for (usz i = p.len; i > 0; i--)
	{
		char c = p[i - 1];
		if (c == '/' || (env::WIN32 && c == '\\')) return i == 1 ? p[:1] : p[:i - 1];
	}
	return NOT_FOUND~;
}

<* Is `p` an absolute path? *>
fn bool cef_is_absolute(String p)
{
	$if env::WIN32:
		return (p.len >= 3 && p[1] == ':' && (p[2] == '\\' || p[2] == '/')) || p.starts_with("\\\\");
	$else
		return p.starts_with("/");
	$endif
}

<* `p` as an absolute path, in `allocator` (Rust: `std::path::absolute`). *>
fn String? cef_absolute(Allocator allocator, String p)
{
	if (cef_is_absolute(p)) return p.copy(allocator);
	path::Path cwd = path::cwd(tmem)!;
	return cef_join_path(allocator, (String)cwd, p);
}

<*
 Where CEF for this build is, or gets installed, in the app's folder `cef_dir`: `<cef_dir>/<CEF version>/cef_<os>_<arch>`
 (crate-private in Rust: `versioned_dir`). Allocated with `allocator`.
*>
fn String cef_versioned_dir(Allocator allocator, String cef_dir)
{
	@pool()
	{
		String version = string::tformat("%d.%d.%d", cef_capi::VERSION[0], cef_capi::VERSION[1], cef_capi::VERSION[2]);
		String sub = cef_join_path(tmem, cef_dir, version);
		return cef_join_path(allocator, sub, string::tformat("cef_%s_%s", CEF_OS, CEF_ARCH));
	};
}

<* The default `CefInitOptions.cef_dir`: `egui_webview/cef` in the platform's cache folder (Rust: `dirs::cache_dir`). *>
fn String? cef_default_dir(Allocator allocator)
{
	@pool()
	{
		String cache;
		$switch:
			$case env::WIN32:
				cache = env::get_var(tmem, "LOCALAPPDATA")!;
			$case env::DARWIN:
				cache = cef_join_path(tmem, env::get_home_dir(tmem)!, "Library/Caches");
			$default:
				String xdg = env::get_var(tmem, "XDG_CACHE_HOME") ?? "";
				cache = xdg.len && cef_is_absolute(xdg) ? xdg : cef_join_path(tmem, env::get_home_dir(tmem)!, ".cache");
		$endswitch
		return cef_join_path(allocator, cef_join_path(tmem, cache, "egui_webview"), "cef");
	};
}

<* The `cef_dir` that `options` stand for: theirs, the default, or NOT_FOUND for none. *>
fn String? cef_options_dir(Allocator allocator, CefInitOptions* options)
{
	if (options.no_cef_dir) return NOT_FOUND~;
	if (options.cef_dir.len) return options.cef_dir.copy(allocator);
	return cef_default_dir(allocator);
}

<* The path of this process's executable (Rust: `std::env::current_exe`). *>
fn String? cef_current_exe(Allocator allocator)
{
	$switch:
		$case env::WIN32:
			Char16[1024] buffer;
			uint len = cef_capi::get_module_file_name_w(null, &buffer, buffer.len);
			if (len == 0 || len >= buffer.len) return CEF_CURRENT_EXE~;
			return string::from_utf16(allocator, buffer[:len]) ?? CEF_CURRENT_EXE~;
		$case env::DARWIN:
			return env::executable_path().copy(allocator) ?? CEF_CURRENT_EXE~;
		$default:
			return path::readlink(allocator, "/proc/self/exe") ?? CEF_CURRENT_EXE~;
	$endswitch
}

<* The folders `find` skips: they had a CEF of another version (Rust: `REJECTED`). Strings owned with `mem`. *>
List{String} g_cef_rejected;
Mutex g_cef_rejected_lock;
bool g_cef_rejected_init;

fn void rejected_lock() @private
{
	if (!g_cef_rejected_init)
	{
		g_cef_rejected_lock.init()!!;
		g_cef_rejected_init = true;
	}
	g_cef_rejected_lock.lock();
}

<* Have `cef_find` skip `dir`, a folder that it returned (Rust: `install::reject`). *>
fn void cef_reject(String dir)
{
	rejected_lock();
	defer g_cef_rejected_lock.unlock();
	if (!g_cef_rejected.allocator) g_cef_rejected.init(mem);
	g_cef_rejected.push(dir.copy(mem));
}

fn bool is_rejected(String dir) @private
{
	rejected_lock();
	defer g_cef_rejected_lock.unlock();
	foreach (r : g_cef_rejected) if (r == dir) return true;
	return false;
}

<* Have `cef_find` look in `dir` again; returns whether it skipped it (Rust: `take_rejected`). *>
fn bool cef_take_rejected(String dir)
{
	rejected_lock();
	defer g_cef_rejected_lock.unlock();
	bool found;
	for (sz i = g_cef_rejected.len(); i > 0; i--)
	{
		if (g_cef_rejected[i - 1] != dir) continue;
		alloc::free(mem, g_cef_rejected[i - 1].ptr);
		g_cef_rejected.remove_at(i - 1);
		found = true;
	}
	if (found && !g_cef_rejected.len())
	{
		g_cef_rejected.free();
		g_cef_rejected = {};
	}
	return found;
}

<*
 The places where CEF is looked for, in order (part of Rust's `find`): the versioned folder in `cef_dir` and
 `cef_dir` itself, the folder of the executable `exe` (and on macOS the app bundle's `Frameworks`), and `CEF_PATH`
 (and its versioned folder). Absolute paths in `allocator`.
*>
fn String[] cef_candidates(Allocator allocator, CefInitOptions* options, String exe)
{
	List{String} out;
	out.init(allocator);
	@pool()
	{
		if (try dir = cef_options_dir(tmem, options))
		{
			if (try a = cef_absolute(allocator, cef_versioned_dir(tmem, dir))) out.push(a);
			if (try a = cef_absolute(allocator, dir)) out.push(a);
		}
		if (try exe_dir = cef_parent_dir(exe))
		{
			$if env::DARWIN:
				if (try a = cef_absolute(allocator, cef_join_path(tmem, exe_dir, "../Frameworks"))) out.push(a);
				if (try a = cef_absolute(allocator, cef_join_path(tmem, exe_dir, "../../.."))) out.push(a);
			$else
				if (try a = cef_absolute(allocator, exe_dir)) out.push(a);
			$endif
		}
		if (try env_dir = env::get_var(tmem, CEF_PATH_ENV))
		{
			if (env_dir.len)
			{
				if (try a = cef_absolute(allocator, cef_versioned_dir(tmem, env_dir))) out.push(a);
				if (try a = cef_absolute(allocator, env_dir)) out.push(a);
			}
		}
	};
	return out.array_view();
}

<*
 Find the folder with CEF's files (Rust: `install::find`): the first candidate that has the library and that
 `cef_reject` didn't reject. Allocated with `allocator`.
 @return? CEF_NOT_FOUND, CEF_CURRENT_EXE, CEF_NO_EXE_DIR
*>
fn String? cef_find(Allocator allocator, CefInitOptions* options, String exe)
{
	cef_parent_dir(exe) ?? CEF_NO_EXE_DIR~!;
	@pool()
	{
		foreach (dir : cef_candidates(tmem, options, exe))
		{
			if (is_rejected(dir)) continue;
			if (file::exists(cef_join_path(tmem, dir, cef_capi::LIBRARY_PATH))) return dir.copy(allocator);
		}
	};
	return CEF_NOT_FOUND~;
}

// ---------------------------------------------------------------------------------------------------------------------
// The archive (download.rs)

<*
 CEF's build server, or a mirror of it (crate-private in Rust: `server`): `CEF_DOWNLOAD_URL` if set, else
 `download_url`, else CEF's build server. In `allocator`.
 @return? CEF_INSTALL_DOWNLOAD_URL_ENV
*>
fn String? cef_download_server(Allocator allocator, String download_url)
{
	@pool()
	{
		if (try value = env::get_var(tmem, CEF_DOWNLOAD_URL_ENV))
		{
			if (catch url::parse(tmem, value)) return CEF_INSTALL_DOWNLOAD_URL_ENV~;
			return value.copy(allocator);
		}
	};
	return (download_url.len ? download_url : CEF_DEFAULT_DOWNLOAD_URL).copy(allocator);
}

<*
 The URL of the file `name` on `server` (crate-private in Rust: `archive_url`). CEF's build server reads a `+` in a
 URL's path as a space, so it is escaped; the server's path and query are kept. In `allocator`.
*>
fn String cef_archive_url(Allocator allocator, String server, String name)
{
	@pool()
	{
		String escaped = name.treplace("+", "%2B");
		String base = server;
		String query = "";
		if (try q = server.index_of_char('?'))
		{
			base = server[:q];
			query = server[q..];
		}
		while (base.len && base[^1] == '/') base = base[:base.len - 1];
		return string::format(allocator, "%s/%s%s", base, escaped, query);
	};
}

<*
 Where the archive's file `path` goes in the folder with CEF's files (crate-private in Rust: `runtime_path`), or
 NOT_FOUND for a file that CEF doesn't need at run time. The archive has one top folder; the files of its `Release`
 and (except on macOS) `Resources` folders go into one flat folder. A path with `..` is refused.
*>
fn String? cef_runtime_path(String archive_path)
{
	String[] parts = archive_path.tsplit("/");
	if (parts.len < 3) return NOT_FOUND~;
	String folder = parts[1];
	bool runtime_folder = folder == "Release" || (folder == "Resources" && !env::DARWIN);
	if (!runtime_folder) return NOT_FOUND~;
	foreach (p : parts[2..]) if (p == ".." || p == ".") return NOT_FOUND~;
	usz start = parts[0].len + 1 + folder.len + 1;
	if (start >= archive_path.len) return NOT_FOUND~;
	String rest = archive_path[start..];
	while (rest.len && rest[^1] == '/') rest = rest[:rest.len - 1];
	if (!rest.len) return NOT_FOUND~;
	return rest;
}

// ---------------------------------------------------------------------------------------------------------------------
// The install (download.rs)

<* What `cef_install` is doing (Rust: `INSTALL`); `has_status` is false until it is called. *>
struct InstallState
{
	Mutex lock;
	bool init;
	bool has_status;
	CefInstallStatus status;
	<* What the install thread installs (owned with `mem`). *>
	String cef_dir;
	String download_url;
	Thread thread;
}

InstallState g_cef_install;

fn void install_lock() @private
{
	if (!g_cef_install.init)
	{
		g_cef_install.lock.init()!!;
		g_cef_install.init = true;
	}
	g_cef_install.lock.lock();
}

fn void set_install_status(CefInstallStatus status) @private
{
	install_lock();
	defer g_cef_install.lock.unlock();
	g_cef_install.status = status;
	g_cef_install.has_status = true;
}

<*
 What `cef_install` is doing, if it was called in this process (Rust: `install::status`).
 @return? NOT_FOUND
*>
fn CefInstallStatus? cef_install_status()
{
	install_lock();
	defer g_cef_install.lock.unlock();
	if (!g_cef_install.has_status) return NOT_FOUND~;
	return g_cef_install.status;
}

<*
 Store `err` as the result of an install that couldn't start, so the app shows it (Rust: `install::fail`).
*>
fn void cef_install_fail(Context* ctx, CefInstallError err)
{
	set_install_status({ .kind = INSTALL_FAILED, .error = err });
	if (ctx) ctx.request_repaint();
}

<*
 Download CEF into `cef_dir` on a new thread, unless a download is already running (Rust: `install::install`). The
 strings are copied. The status shows the progress: the app's egui `Context` is single-threaded here, so the install
 doesn't repaint it; `cef_install_ui` repaints while it runs.
*>
fn void cef_install_into(Context* ctx, String cef_dir, String download_url)
{
	{
		install_lock();
		defer g_cef_install.lock.unlock();
		// An earlier install that finished doesn't stop a new one.
		if (g_cef_install.has_status && g_cef_install.status.kind == INSTALLING) return;
		g_cef_install.status = { .kind = INSTALLING };
		g_cef_install.has_status = true;
		if (g_cef_install.cef_dir.ptr) alloc::free(mem, g_cef_install.cef_dir.ptr);
		if (g_cef_install.download_url.ptr) alloc::free(mem, g_cef_install.download_url.ptr);
		g_cef_install.cef_dir = cef_dir.copy(mem);
		g_cef_install.download_url = download_url.copy(mem);
	}
	if (catch g_cef_install.thread.create(&install_thread, null))
	{
		cef_install_fail(ctx, CEF_INSTALL_SPAWN);
		return;
	}
	(void)g_cef_install.thread.detach();
	if (ctx) ctx.request_repaint();
}

fn int install_thread(void* arg) @private
{
	String cef_dir;
	String download_url;
	{
		install_lock();
		defer g_cef_install.lock.unlock();
		cef_dir = g_cef_install.cef_dir;
		download_url = g_cef_install.download_url;
	}
	// Rust's `Finish`: the result is stored when the install ends.
	CefInstallStatus result = { .kind = INSTALLED };
	if (catch err = cef_install_run(cef_dir, download_url))
	{
		io::eprintfn("egui_webview: failed to install CEF: %s", cef_install_error_to_string(err));
		result = { .kind = INSTALL_FAILED, .error = err };
	}
	set_install_status(result);
	return 0;
}

<* Remove `dir` and what is in it, if it exists (crate-private in Rust: `remove_dir`). *>
fn void? cef_remove_dir(String dir)
{
	if (!file::exists(dir)) return;
	path::rmtree(path::tnew(dir)!!) ?? CEF_INSTALL_IO~!;
}

<*
 Install CEF into its folder in `cef_dir`, unless it is already there (crate-private in Rust: `run`). Blocks; runs on
 the install thread.
 @return? CEF_INSTALL_IO, CEF_INSTALL_DOWNLOAD_URL_ENV, CEF_INSTALL_DOWNLOAD, CEF_INSTALL_CUT_OFF, CEF_INSTALL_WRONG_SHA1, CEF_INSTALL_UNPACK, CEF_INSTALL_SPAWN
*>
fn void? cef_install_run(String cef_dir, String download_url)
{
	@pool()
	{
		String dest = cef_absolute(tmem, cef_versioned_dir(tmem, cef_dir)) ?? CEF_INSTALL_IO~!;
		String parent = cef_parent_dir(dest) ?? CEF_INSTALL_IO~!;
		if (!file::is_dir(parent)) path::mkdir(path::tnew(parent)!!, true) ?? CEF_INSTALL_IO~!;
		if (cef_take_rejected(dest)) cef_remove_dir(dest)!;
		if (file::exists(cef_join_path(tmem, dest, cef_capi::LIBRARY_PATH))) return;

		String url = cef_archive_url(tmem, cef_download_server(tmem, download_url)!, CEF_ARCHIVE_NAME);
		// Unpack next to the final folder and rename at the end, so a folder with CEF's library is always complete.
		String partial = string::tformat("%s.partial", dest);
		String archive = string::tformat("%s.tar.bz2", partial);
		cef_remove_dir(partial)!;
		defer (void)file::delete(archive);
		if (catch err = cef_download(url, archive, fn (downloaded, total) => set_install_status({ .kind = INSTALLING, .downloaded = downloaded, .has_total = true, .total = total })))
		{
			(void)cef_remove_dir(partial);
			return err~;
		}
		if (catch err = cef_unpack(archive, partial))
		{
			// Don't leave up to 1.5 GiB of a failed install behind.
			(void)cef_remove_dir(partial);
			return err~;
		}
		cef_remove_dir(dest)!;
		if (cef_rename(partial, dest) != 0) return CEF_INSTALL_IO~;
	};
}

fn CInt cef_rename(String from, String to) @private
{
	@pool()
	{
		$if env::WIN32:
			return cef_capi::move_file_w(from.to_temp_wstring()!!, to.to_temp_wstring()!!) ? 0 : -1;
		$else
			return libc::rename(from.zstr_tcopy(), to.zstr_tcopy());
		$endif
	};
}

<* How the install starts `curl` and `tar`: no console window, the app's environment, and on Windows by full path. *>
fn SpawnOptions install_spawn_options() @private
{
	SpawnOptions options = SpawnOptions.NO_WINDOW | SpawnOptions.INHERIT_ENV;
	if (env::WIN32) options |= SpawnOptions.NO_PATH_SEARCH;
	return options;
}

<* What `cef_download` reports as the archive arrives: the bytes so far, and the size of the archive. *>
alias CefProgressFn = fn void(ulong downloaded, ulong total);

<* The `curl` and `tar` that the install runs: the ones of Windows on Windows, else the first on `PATH`. *>
fn String install_tool(String name) @private
{
	$if env::WIN32:
		String root = env::get_var(tmem, "SystemRoot") ?? "C:\\Windows";
		return string::tformat("%s\\System32\\%s.exe", root, name);
	$else
		return name;
	$endif
}

<*
 Download `url` into the file `archive`, hashing it and reporting the progress to `progress` as it arrives (Rust:
 `download_and_unpack`'s download half, and `Download`).
 @return? CEF_INSTALL_SPAWN, CEF_INSTALL_DOWNLOAD, CEF_INSTALL_CUT_OFF, CEF_INSTALL_WRONG_SHA1, CEF_INSTALL_IO
*>
fn void? cef_download(String url, String archive, CefProgressFn progress = null)
{
	File out = file::open(archive, "wb") ?? CEF_INSTALL_IO~!;
	defer (void)out.close();
	String[*] command = {
		install_tool("curl"), "--silent", "--show-error", "--fail", "--location",
		"--connect-timeout", "30", "--speed-time", "30", "--speed-limit", "1",
		"--user-agent", "egui_webview/0.3.0", url,
	};
	Process p = process::spawn(&command, install_spawn_options()) ?? CEF_INSTALL_SPAWN~!;
	defer (void)p.destroy();
	Sha1 hash;
	hash.init();
	ulong total = cef_archive_size();
	ulong downloaded;
	ulong reported;
	char[] buffer = alloc::new_array(mem, char, 1 << 16);
	defer alloc::free(mem, buffer.ptr);
	bool write_failed;
	while (true)
	{
		sz n = p.read_stdout(buffer.ptr, buffer.len) ?? 0;
		if (n <= 0) break;
		hash.update(buffer[:n]);
		if (catch out.write(buffer[:n])) write_failed = true;
		downloaded += (ulong)n;
		// Often enough for a smooth progress bar.
		if (progress && reported + MIB <= downloaded)
		{
			reported = downloaded;
			progress(downloaded, total);
		}
	}
	int code = p.join() ?? -1;
	if (progress) progress(downloaded, total);
	if (write_failed) return CEF_INSTALL_IO~;
	// curl's 18: "partial file", the server closed the connection early.
	if (code == 18 || (code == 0 && downloaded < total)) return CEF_INSTALL_CUT_OFF~;
	if (code != 0) return CEF_INSTALL_DOWNLOAD~;
	char[20] digest = hash.final();
	@pool()
	{
		DString hex;
		hex.init(tmem);
		foreach (b : digest) hex.appendf("%02x", b);
		if (hex.str_view() != cef_archive_sha1()) return CEF_INSTALL_WRONG_SHA1~;
	};
}

<*
 Unpack the files that CEF needs at run time from the `.tar.bz2` at `archive` into the flat folder `dest` (Rust:
 `unpack`): the archive is unpacked with `tar` into `dest/.archive`, and the entries of its `Release` and (except on
 macOS) `Resources` folders are moved up into `dest`.
 @return? CEF_INSTALL_SPAWN, CEF_INSTALL_UNPACK, CEF_INSTALL_IO
*>
fn void? cef_unpack(String archive, String dest) @private
{
	@pool()
	{
		String raw = cef_join_path(tmem, dest, ".archive");
		path::mkdir(path::tnew(raw)!!, true) ?? CEF_INSTALL_IO~!;
		String[*] command = { install_tool("tar"), "-xjf", archive, "-C", raw };
		int code = process::run(&command, install_spawn_options()) ?? CEF_INSTALL_SPAWN~!;
		if (code != 0) return CEF_INSTALL_UNPACK~;
		// The archive's one top folder.
		PathList tops = path::ls(tmem, path::tnew(raw)!!) ?? CEF_INSTALL_UNPACK~!;
		if (tops.len() != 1) return CEF_INSTALL_UNPACK~;
		String top = cef_join_path(tmem, raw, (String)tops[0]);
		String[2] folders = { "Release", "Resources" };
		foreach (folder : folders)
		{
			if (env::DARWIN && folder == "Resources") continue;
			String from = cef_join_path(tmem, top, folder);
			if (!file::is_dir(from)) continue;
			PathList entries = path::ls(tmem, path::tnew(from)!!) ?? CEF_INSTALL_UNPACK~!;
			foreach (e : entries)
			{
				String name = (String)e;
				if (cef_rename(cef_join_path(tmem, from, name), cef_join_path(tmem, dest, name)) != 0) return CEF_INSTALL_IO~;
			}
		}
		cef_remove_dir(raw)!;
		if (!file::exists(cef_join_path(tmem, dest, cef_capi::LIBRARY_PATH))) return CEF_INSTALL_UNPACK~;
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// The install UI (webviews.rs)

<*
 Show whether CEF is installed, with a button that installs it and the progress of the download (Rust:
 `egui_webview::cef_install_ui`). `WebViews.show` shows it in place of a page that failed with `CEF_NOT_INSTALLED`.
 Returns the status it showed.
*>
fn CefInstallStatus cef_install_ui(Ui* ui)
{
	CefInstallStatus status = cef_status();
	switch (status.kind)
	{
		case INSTALLING:
			// The download runs on a thread of its own, and this port's egui context is single-threaded.
			ui.ctx.request_repaint_after(0.1);
			float downloaded = (float)status.downloaded / MIB;
			ui.label("Downloading Chromium (CEF)…");
			if (status.has_total && status.total > 0)
			{
				float total = (float)status.total / MIB;
				String text = string::tformat("%.0f of %.0f MiB", downloaded, total);
				ui.add(&&progress_bar::new(downloaded / total).desired_width(math::min(240.0f, ui.available_width())).text(text));
			}
			else
			{
				ui.spinner();
			}
		case INSTALL_FAILED:
			ui.colored_label(ui.visuals().error_fg_color, string::tformat("Chromium (CEF) couldn't be installed. %s", cef_install_error_to_string(status.error)));
			cef_install_button(ui, "Try again");
		case INSTALLED:
			break;
		case NOT_INSTALLED:
			ui.label("The webview needs Chromium (CEF), which isn't installed.");
			cef_install_button(ui, "Download Chromium");
	}
	return status;
}

<* The big button that installs CEF, with the size of the download (Rust: `install_button`). *>
fn void cef_install_button(Ui* ui, String text) @private
{
	if (catch err = cef_can_install())
	{
		ui.weak(cef_install_error_to_string(err));
		return;
	}
	double mebibytes = (double)cef_download_size() / MIB;
	ui.add_space(8);
	Visuals* visuals = ui.visuals();
	RichText label = rich_text::new(string::tformat("%s (%.0f MiB)", text, mebibytes))
		.size(1.5f * TextStyle.BUTTON.resolve(&ui.style).size)
		.color(visuals.selection.stroke.color)
		.strong();
	Button button = button::from_rich(label)
		.fill(visuals.selection.bg_fill)
		.corner_radius(corner_radius::same(8))
		.min_size({ 240, 48 });
	if (ui.add(&button).clicked()) cef_install(ui.ctx);
}

// ---------------------------------------------------------------------------------------------------------------------
// The temporary cache directory (temp_cache.rs)

<* The start of the name of each cache directory (Rust: `PREFIX`). *>
const String CEF_TEMP_PREFIX = "egui_webview_";
<* The file in each cache directory that its process keeps open (Rust: `LOCK_FILE`). *>
const String CEF_TEMP_LOCK_FILE = "egui_webview.lock";

<*
 A cache directory in the system's temporary directory, for this process only (Rust: `TempCacheDir`). `free`
 deletes it; if that fails, the next `temp_cache_dir::new` in any process deletes it.

 Rust locks a file in it for as long as the process runs. Here the lock file holds the process id, and a directory
 whose process is gone counts as abandoned (C3 deviation: std has no file locks).
*>
struct TempCacheDir
{
	String path; // owned with `mem`
}

<*
 Delete the directory (Rust: `Drop`). CEF's helper processes may still hold files in it for a moment after CEF shut
 down, so this tries for up to a second; the lock file goes last, so that the next start deletes what is left.
*>
fn void TempCacheDir.free(&self)
{
	if (!self.path.ptr) return;
	for (int attempt = 0; attempt < 20; attempt++)
	{
		if (cef_remove_cache_contents(self.path))
		{
			(void)cef_remove_dir(self.path);
			break;
		}
		thread::sleep_ns((NanoDuration)50_000_000);
	}
	alloc::free(mem, self.path.ptr);
	self.path = {};
}

<* Remove what is in the cache directory `dir` except its lock file; returns whether all of it went. *>
fn bool cef_remove_cache_contents(String dir) @private
{
	@pool()
	{
		PathList? entries = path::ls(tmem, path::tnew(dir)!!);
		if (catch entries) return false;
		bool all = true;
		foreach (e : entries)
		{
			String name = (String)e;
			if (name == CEF_TEMP_LOCK_FILE) continue;
			String p = cef_join_path(tmem, dir, name);
			if (file::is_dir(p))
			{
				if (catch path::rmtree(path::tnew(p)!!)) all = false;
			}
			else if (catch file::delete(p))
			{
				all = false;
			}
		}
		return all;
	};
}

extern fn CInt cef_getpid() @cname("getpid") @feat(!WIN32);
extern fn CInt cef_kill(CInt pid, CInt sig) @cname("kill") @feat(!WIN32);

<* This process's id. *>
fn uint current_pid()
{
	$if env::WIN32:
		return cef_capi::get_current_process_id();
	$else
		return (uint)cef_getpid();
	$endif
}

<* Is the process `pid` alive? *>
fn bool cef_process_alive(uint pid)
{
	$if env::WIN32:
		void* h = cef_capi::open_process(0x1000, 0, pid); // PROCESS_QUERY_LIMITED_INFORMATION
		if (!h) return false;
		uint code;
		bool alive = cef_capi::get_exit_code_process(h, &code) && code == 259; // STILL_ACTIVE
		cef_capi::close_handle(h);
		return alive;
	$else
		return cef_kill((CInt)pid, 0) == 0;
	$endif
}

<*
 Delete the cache directories in `temp` whose process has exited (Rust: `remove_abandoned`). Directories without a
 lock file are left alone.
*>
fn void cef_remove_abandoned(String temp)
{
	@pool()
	{
		PathList? entries = path::ls(tmem, path::tnew(temp)!!);
		if (catch entries) return;
		foreach (e : entries)
		{
			String name = (String)e;
			if (!name.starts_with(CEF_TEMP_PREFIX)) continue;
			String dir = cef_join_path(tmem, temp, name);
			char[]? lock = file::load_temp(cef_join_path(tmem, dir, CEF_TEMP_LOCK_FILE));
			if (catch lock) continue;
			int pid = ((String)lock).trim().to_int() ?? 0;
			if (pid > 0 && cef_process_alive((uint)pid)) continue;
			(void)cef_remove_dir(dir);
		}
	};
}

module egui_webview::temp_cache_dir @feat(!WASM);
import egui_webview, std::io, std::io::path, std::core::string, std::math::random;

<*
 Delete the cache directories that earlier processes left behind, and make a new one (Rust: `TempCacheDir::new`).
 @return? egui_webview::CEF_TEMP_CACHE_DIR
*>
fn TempCacheDir? new()
{
	@pool()
	{
		String temp = (String)(path::temp_directory(tmem) ?? egui_webview::CEF_TEMP_CACHE_DIR~)!;
		egui_webview::cef_remove_abandoned(temp);
		uint pid = egui_webview::current_pid();
		DefaultRandom rng;
		random::seed_entropy(&rng);
		for (int attempt = 0; attempt < 8; attempt++)
		{
			String name = string::tformat("%s%d_%x", egui_webview::CEF_TEMP_PREFIX, pid, random::next(&rng, int::max));
			String dir = egui_webview::cef_join_path(tmem, temp, name);
			if (file::exists(dir)) continue;
			if (catch path::mkdir(path::tnew(dir)!!, true)) continue;
			file::save(egui_webview::cef_join_path(tmem, dir, egui_webview::CEF_TEMP_LOCK_FILE), string::tformat("%d", pid)) ?? egui_webview::CEF_TEMP_CACHE_DIR~!;
			return { .path = dir.copy(mem) };
		}
	};
	return egui_webview::CEF_TEMP_CACHE_DIR~;
}
