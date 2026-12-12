// Tests for the path text rules of goggles::core::fs (src/core/fs_paths.c3).
//
// Zig's src/core/fs.zig had no tests of its own; its join, dirname, basename and absolute came from Zig 0.17's
// std.fs.path, so the cases below are that file's own test cases (join, dirname, basename, resolve), copied for both
// path styles, which keeps the C3 rules byte for byte with what the Zig program produced.
module goggles::tests::core::fs_paths;
import goggles::core::fs, goggles::platform::host;

fn void check_join(PathStyle style, String expected, String... parts) @local => @pool()
{
	String actual = fs::join_for(style, tmem, parts);
	assert(actual == expected, "join %s %s: got '%s', expected '%s'", style, parts, actual, expected);
}

fn void check_dirname(PathStyle style, String path, String expected) @local
{
	String actual = fs::dirname_for(style, path);
	assert(actual == expected, "dirname %s '%s': got '%s', expected '%s'", style, path, actual, expected);
}

fn void check_basename(PathStyle style, String path, String expected) @local
{
	String actual = fs::basename_for(style, path);
	assert(actual == expected, "basename %s '%s': got '%s', expected '%s'", style, path, actual, expected);
}

fn void check_resolve(PathStyle style, String expected, String... paths) @local => @pool()
{
	String actual = fs::resolve_for(style, tmem, paths);
	assert(actual == expected, "resolve %s %s: got '%s', expected '%s'", style, paths, actual, expected);
}

fn void zig_std_join_cases() @test
{
	check_join(PathStyle.POSIX, "");
	check_join(PathStyle.POSIX, "", "", "");
	check_join(PathStyle.POSIX, "/a/b/c", "", "/", "a", "", "b/", "c", "");
	check_join(PathStyle.POSIX, "/a/b/c", "/", "a", "b/", "c");
	check_join(PathStyle.POSIX, "/a/b/c", "/a/", "", "", "b/", "c");
	check_join(PathStyle.POSIX, "/a/b/c", "/a/", "b/", "c");
	check_join(PathStyle.POSIX, "/a/b/c", "/a/b", "c");
	check_join(PathStyle.POSIX, "/a/b/c", "/a/b/", "c");
	check_join(PathStyle.POSIX, "/home/andy/dev/zig/build/lib/zig/std/ab.zig", "/home/andy/dev/zig/build/lib/zig/std", "ab.zig");
	check_join(PathStyle.POSIX, "a/c", "a", "/c");
	check_join(PathStyle.POSIX, "a/c", "a/", "/c");
	check_join(PathStyle.WINDOWS, "");
	check_join(PathStyle.WINDOWS, "", "", "");
	check_join(PathStyle.WINDOWS, "c:\\a/b\\c", "c:\\a/", "", "b\\", "", "/c");
	check_join(PathStyle.WINDOWS, "c:\\a/b\\c", "c:\\a/", "b\\", "/c");
	check_join(PathStyle.WINDOWS, "c:\\a\\b/c", "c:\\", "a", "b/", "c");
	check_join(PathStyle.WINDOWS, "c:\\a\\b\\c", "", "c:\\", "", "", "a", "b\\", "c", "");
	check_join(PathStyle.WINDOWS, "c:\\a\\b\\c", "c:\\", "a", "b\\", "c");
	check_join(PathStyle.WINDOWS, "c:\\a\\b\\c", "c:\\a\\", "b\\", "c");
	check_join(PathStyle.WINDOWS, "c:\\a\\b\\c", "c:\\a\\b", "c");
	check_join(PathStyle.WINDOWS, "c:\\a\\b\\c", "c:\\a\\b\\", "\\c");
	check_join(PathStyle.WINDOWS, "c:\\home\\andy\\dev\\zig\\build\\lib\\zig\\std\\ab.zig", "c:\\home\\andy\\dev\\zig\\build\\lib\\zig\\std", "ab.zig");
}

fn void zig_std_dirname_cases() @test
{
	check_dirname(PathStyle.POSIX, "/a/b/c", "/a/b");
	check_dirname(PathStyle.POSIX, "/a/b/c///", "/a/b");
	check_dirname(PathStyle.POSIX, "/a", "/");
	check_dirname(PathStyle.POSIX, "/", "");
	check_dirname(PathStyle.POSIX, "//", "");
	check_dirname(PathStyle.POSIX, "///", "");
	check_dirname(PathStyle.POSIX, "////", "");
	check_dirname(PathStyle.POSIX, "", "");
	check_dirname(PathStyle.POSIX, "a", "");
	check_dirname(PathStyle.POSIX, "a/", "");
	check_dirname(PathStyle.POSIX, "a//", "");
	check_dirname(PathStyle.WINDOWS, "c:\\", "");
	check_dirname(PathStyle.WINDOWS, "c:\\\\", "");
	check_dirname(PathStyle.WINDOWS, "c:\\foo", "c:\\");
	check_dirname(PathStyle.WINDOWS, "c:\\\\foo\\", "c:\\");
	check_dirname(PathStyle.WINDOWS, "c:\\foo\\bar", "c:\\foo");
	check_dirname(PathStyle.WINDOWS, "c:\\foo\\bar\\", "c:\\foo");
	check_dirname(PathStyle.WINDOWS, "c:\\\\foo\\bar\\baz", "c:\\\\foo\\bar");
	check_dirname(PathStyle.WINDOWS, "\\", "");
	check_dirname(PathStyle.WINDOWS, "\\foo", "\\");
	check_dirname(PathStyle.WINDOWS, "\\foo\\", "\\");
	check_dirname(PathStyle.WINDOWS, "\\foo\\bar", "\\foo");
	check_dirname(PathStyle.WINDOWS, "\\foo\\bar\\", "\\foo");
	check_dirname(PathStyle.WINDOWS, "\\foo\\bar\\baz", "\\foo\\bar");
	check_dirname(PathStyle.WINDOWS, "c:", "");
	check_dirname(PathStyle.WINDOWS, "c:foo", "c:");
	check_dirname(PathStyle.WINDOWS, "c:foo\\", "c:");
	check_dirname(PathStyle.WINDOWS, "c:foo\\bar", "c:foo");
	check_dirname(PathStyle.WINDOWS, "c:foo\\bar\\", "c:foo");
	check_dirname(PathStyle.WINDOWS, "c:foo\\bar\\baz", "c:foo\\bar");
	check_dirname(PathStyle.WINDOWS, "file:stream", "");
	check_dirname(PathStyle.WINDOWS, "dir\\file:stream", "dir");
	check_dirname(PathStyle.WINDOWS, "\\\\unc\\share", "");
	check_dirname(PathStyle.WINDOWS, "\\\\unc\\share\\\\", "");
	check_dirname(PathStyle.WINDOWS, "\\\\unc\\share\\foo", "\\\\unc\\share\\");
	check_dirname(PathStyle.WINDOWS, "\\\\unc\\share\\foo\\", "\\\\unc\\share\\");
	check_dirname(PathStyle.WINDOWS, "\\\\unc\\share\\foo\\bar", "\\\\unc\\share\\foo");
	check_dirname(PathStyle.WINDOWS, "\\\\unc\\share\\foo\\bar\\", "\\\\unc\\share\\foo");
	check_dirname(PathStyle.WINDOWS, "\\\\unc\\share\\foo\\bar\\baz", "\\\\unc\\share\\foo\\bar");
	check_dirname(PathStyle.WINDOWS, "\\\\.", "");
	check_dirname(PathStyle.WINDOWS, "\\\\.\\", "");
	check_dirname(PathStyle.WINDOWS, "\\\\.\\device", "\\\\.\\");
	check_dirname(PathStyle.WINDOWS, "\\\\.\\device\\", "\\\\.\\");
	check_dirname(PathStyle.WINDOWS, "\\\\.\\device\\foo", "\\\\.\\device");
	check_dirname(PathStyle.WINDOWS, "\\\\?", "");
	check_dirname(PathStyle.WINDOWS, "\\\\?\\", "");
	check_dirname(PathStyle.WINDOWS, "\\\\?\\device", "\\\\?\\");
	check_dirname(PathStyle.WINDOWS, "\\\\?\\device\\", "\\\\?\\");
	check_dirname(PathStyle.WINDOWS, "\\\\?\\device\\foo", "\\\\?\\device");
	check_dirname(PathStyle.WINDOWS, "/a/b/", "/a");
	check_dirname(PathStyle.WINDOWS, "/a/b", "/a");
	check_dirname(PathStyle.WINDOWS, "/a", "/");
	check_dirname(PathStyle.WINDOWS, "", "");
	check_dirname(PathStyle.WINDOWS, "/", "");
	check_dirname(PathStyle.WINDOWS, "////", "");
	check_dirname(PathStyle.WINDOWS, "foo", "");
}

fn void zig_std_basename_cases() @test
{
	check_basename(PathStyle.WINDOWS, "", "");
	check_basename(PathStyle.POSIX, "", "");
	check_basename(PathStyle.WINDOWS, "/", "");
	check_basename(PathStyle.POSIX, "/", "");
	check_basename(PathStyle.WINDOWS, "/dir/basename.ext", "basename.ext");
	check_basename(PathStyle.POSIX, "/dir/basename.ext", "basename.ext");
	check_basename(PathStyle.WINDOWS, "/basename.ext", "basename.ext");
	check_basename(PathStyle.POSIX, "/basename.ext", "basename.ext");
	check_basename(PathStyle.WINDOWS, "basename.ext", "basename.ext");
	check_basename(PathStyle.POSIX, "basename.ext", "basename.ext");
	check_basename(PathStyle.WINDOWS, "basename.ext/", "basename.ext");
	check_basename(PathStyle.POSIX, "basename.ext/", "basename.ext");
	check_basename(PathStyle.WINDOWS, "basename.ext//", "basename.ext");
	check_basename(PathStyle.POSIX, "basename.ext//", "basename.ext");
	check_basename(PathStyle.WINDOWS, "/aaa/bbb", "bbb");
	check_basename(PathStyle.POSIX, "/aaa/bbb", "bbb");
	check_basename(PathStyle.WINDOWS, "/aaa/", "aaa");
	check_basename(PathStyle.POSIX, "/aaa/", "aaa");
	check_basename(PathStyle.WINDOWS, "/aaa/b", "b");
	check_basename(PathStyle.POSIX, "/aaa/b", "b");
	check_basename(PathStyle.WINDOWS, "/a/b", "b");
	check_basename(PathStyle.POSIX, "/a/b", "b");
	check_basename(PathStyle.WINDOWS, "//a", "");
	check_basename(PathStyle.POSIX, "//a", "a");
	check_basename(PathStyle.POSIX, "\\dir\\basename.ext", "\\dir\\basename.ext");
	check_basename(PathStyle.POSIX, "\\basename.ext", "\\basename.ext");
	check_basename(PathStyle.POSIX, "basename.ext", "basename.ext");
	check_basename(PathStyle.POSIX, "basename.ext\\", "basename.ext\\");
	check_basename(PathStyle.POSIX, "basename.ext\\\\", "basename.ext\\\\");
	check_basename(PathStyle.POSIX, "foo", "foo");
	check_basename(PathStyle.WINDOWS, "\\dir\\basename.ext", "basename.ext");
	check_basename(PathStyle.WINDOWS, "\\basename.ext", "basename.ext");
	check_basename(PathStyle.WINDOWS, "basename.ext", "basename.ext");
	check_basename(PathStyle.WINDOWS, "basename.ext\\", "basename.ext");
	check_basename(PathStyle.WINDOWS, "basename.ext\\\\", "basename.ext");
	check_basename(PathStyle.WINDOWS, "foo", "foo");
	check_basename(PathStyle.WINDOWS, "C:", "");
	check_basename(PathStyle.WINDOWS, "C:.", ".");
	check_basename(PathStyle.WINDOWS, "C:\\", "");
	check_basename(PathStyle.WINDOWS, "C:\\dir\\base.ext", "base.ext");
	check_basename(PathStyle.WINDOWS, "C:\\basename.ext", "basename.ext");
	check_basename(PathStyle.WINDOWS, "C:basename.ext", "basename.ext");
	check_basename(PathStyle.WINDOWS, "C:basename.ext\\", "basename.ext");
	check_basename(PathStyle.WINDOWS, "C:basename.ext\\\\", "basename.ext");
	check_basename(PathStyle.WINDOWS, "\\\\.", "");
	check_basename(PathStyle.WINDOWS, "\\\\.\\", "");
	check_basename(PathStyle.WINDOWS, "\\\\.\\basename.ext", "basename.ext");
	check_basename(PathStyle.WINDOWS, "\\\\?", "");
	check_basename(PathStyle.WINDOWS, "\\\\?\\", "");
	check_basename(PathStyle.WINDOWS, "\\\\?\\basename.ext", "basename.ext");
	check_basename(PathStyle.WINDOWS, "C:foo", "foo");
	check_basename(PathStyle.WINDOWS, "file:stream", "file:stream");
}

fn void zig_std_resolve_cases() @test
{
	check_resolve(PathStyle.WINDOWS, "..\\..", "a", "..\\..\\..");
	check_resolve(PathStyle.WINDOWS, "..\\..\\..\\foo", "..", "", "..\\..\\foo");
	check_resolve(PathStyle.WINDOWS, ".", "a\\b\\c\\", "..\\..\\..");
	check_resolve(PathStyle.WINDOWS, ".", ".");
	check_resolve(PathStyle.WINDOWS, ".", "");
	check_resolve(PathStyle.POSIX, "../..", "a", "../../..");
	check_resolve(PathStyle.POSIX, "../../../foo", "..", "", "../../foo");
	check_resolve(PathStyle.POSIX, ".", "a/b/c/", "../../..");
	check_resolve(PathStyle.POSIX, ".", ".");
	check_resolve(PathStyle.POSIX, ".", "");
	check_resolve(PathStyle.WINDOWS, "Z:\\usr\\local\\lib\\zig\\std\\array_list.zig", "Z:\\", "/usr/local", "lib\\zig\\std\\array_list.zig");
	check_resolve(PathStyle.WINDOWS, "Z:\\usr\\local\\lib\\zig", "z:\\", "usr/local", "lib\\zig");
	check_resolve(PathStyle.WINDOWS, "C:\\hi\\ok", "c:\\a\\b\\c", "/hi", "ok");
	check_resolve(PathStyle.WINDOWS, "C:\\a\\b\\foo", "c:\\a\\b\\c\\", ".\\..\\foo");
	check_resolve(PathStyle.WINDOWS, "C:\\blah\\a", "c:/blah\\blah", "d:/games", "c:../a");
	check_resolve(PathStyle.WINDOWS, "C:\\blah\\a", "c:/blah\\blah", "d:/games", "C:../a");
	check_resolve(PathStyle.WINDOWS, "D:\\e.exe", "c:/ignore", "d:\\a/b\\c/d", "\\e.exe");
	check_resolve(PathStyle.WINDOWS, "C:\\some\\file", "c:/ignore", "c:/some/file");
	check_resolve(PathStyle.WINDOWS, "D:\\foo\\some\\dir\\another", "d:/foo", "d:some/dir//", "D:another");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\share\\relative", "//server/share", "..", "relative\\");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\share\\relative", "\\\\server/share", "..", "relative\\");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\share\\bar", "\\\\server/share/ignore", "//server/share/bar");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\share\\relative", "\\/server\\share/", "..", "relative");
	check_resolve(PathStyle.WINDOWS, "C:drive-relative", "\\\\server\\share", "C:drive-relative");
	check_resolve(PathStyle.WINDOWS, "\\\\", "c:/", "//");
	check_resolve(PathStyle.WINDOWS, "\\\\server", "c:/", "//server");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\share", "c:/", "//server/share");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\share\\", "c:/", "//server//share////");
	check_resolve(PathStyle.WINDOWS, "\\\\\\some\\dir", "c:/", "///some//dir");
	check_resolve(PathStyle.WINDOWS, "C:foo\\bar", "c:foo", "bar");
	check_resolve(PathStyle.WINDOWS, "C:\\foo\\tmp.3\\cycles\\root.js", "C:\\foo\\tmp.3\\", "..\\tmp.3\\cycles\\root.js");
	check_resolve(PathStyle.WINDOWS, "D:foo", "relative", "d:foo");
	check_resolve(PathStyle.WINDOWS, "D:foo", "../..\\..", "d:foo");
	check_resolve(PathStyle.WINDOWS, "D:foo", "../..\\..", "\\rooted", "d:foo");
	check_resolve(PathStyle.WINDOWS, "D:foo", "C:\\foo", "../..\\..", "\\rooted", "d:foo");
	check_resolve(PathStyle.WINDOWS, "D:..\\..\\foo", "D:relevant", "../..\\..", "d:foo");
	check_resolve(PathStyle.WINDOWS, "D:..\\..\\foo", "D:relevant", "../..\\..", "\\\\.\\ignored", "C:\\ignored", "C:ignored", "\\\\ignored", "d:foo");
	check_resolve(PathStyle.WINDOWS, "D:foo", "ignored", "\\\\.\\ignored", "C:\\ignored", "C:ignored", "\\\\ignored", "d:foo");
	check_resolve(PathStyle.WINDOWS, "\\foo\\bar", "/foo", "bar");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\share\\foo\\bar", "//server/share/ignore", "/foo", "bar");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\share\\foo", "//server/share/", "/foo");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\share\\foo", "//server/share", "/foo");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\foo", "//server/", "/foo");
	check_resolve(PathStyle.WINDOWS, "\\\\server\\foo", "//server", "/foo");
	check_resolve(PathStyle.WINDOWS, "\\\\foo", "//", "/foo");
	check_resolve(PathStyle.WINDOWS, "C:\\foo\\bar", "C:", "/foo", "bar");
	check_resolve(PathStyle.WINDOWS, "C:\\foo\\bar", "C:\\ignore", "C:", "/foo", "bar");
	check_resolve(PathStyle.WINDOWS, "C:\\foo\\bar", "C:\\ignore", "\\foo", "C:bar");
	check_resolve(PathStyle.WINDOWS, "\\foo", "\\ignore", "\\foo");
	check_resolve(PathStyle.WINDOWS, "C:\\foo", "c:ignore", "ignore", "\\ignore", "\\foo");
	check_resolve(PathStyle.WINDOWS, "C:foo", "\\ignore", "C:foo");
	check_resolve(PathStyle.WINDOWS, "C:foo", "\\ignore", "\\ignore2", "C:foo");
	check_resolve(PathStyle.WINDOWS, "C:\\rooted\\foo", "c:ignore", "\\ignore", "\\rooted", "C:foo");
	check_resolve(PathStyle.WINDOWS, "C:\\rooted\\foo", "c:\\ignore", "\\ignore", "\\rooted", "C:foo");
	check_resolve(PathStyle.WINDOWS, "C:foo", "d:\\ignore", "\\ignore", "\\ignore2", "C:foo");
	check_resolve(PathStyle.WINDOWS, "\\\\.", "\\/.");
	check_resolve(PathStyle.WINDOWS, "C:drive-relative", "\\/.", "C:drive-relative");
	check_resolve(PathStyle.WINDOWS, "\\\\?", "/\\?");
	check_resolve(PathStyle.WINDOWS, "\\\\.\\foo", "ignore", "c:\\ignore", "\\\\.", "foo");
	check_resolve(PathStyle.WINDOWS, "\\\\?\\foo", "ignore", "c:\\ignore", "\\\\?", "foo");
	check_resolve(PathStyle.WINDOWS, "\\\\.\\foo", "ignore", "c:\\ignore", "//.", "ignore", "\\foo");
	check_resolve(PathStyle.WINDOWS, "\\\\?\\foo", "ignore", "c:\\ignore", "\\\\?", "ignore", "\\foo");
	check_resolve(PathStyle.WINDOWS, "a\\b", "a/b");
	check_resolve(PathStyle.WINDOWS, "..", "..");
	check_resolve(PathStyle.WINDOWS, "..\\..", "../..");
	check_resolve(PathStyle.WINDOWS, "C:..", "C:foo", "../..");
	check_resolve(PathStyle.WINDOWS, "D:..\\..", "d:foo", "../..\\..");
	check_resolve(PathStyle.WINDOWS, "\\\\?\\C:\\bar\\baz", "\\\\?\\C:\\foo", "../bar", "baz");
	check_resolve(PathStyle.WINDOWS, "\\\\.\\bar\\baz", "\\\\.\\C:/foo", "../../../../bar", "baz");
	check_resolve(PathStyle.WINDOWS, "\\\\.\\bar\\baz", "//./C:/foo", "../../../../bar", "baz");
	check_resolve(PathStyle.WINDOWS, "\\\\.", "\\\\.\\foo", "..");
	check_resolve(PathStyle.WINDOWS, "\\\\.", "\\\\.\\foo", "..\\..");
	check_resolve(PathStyle.WINDOWS, "\\bar\\baz", "\\??\\C:\\foo", "/bar", "baz");
	check_resolve(PathStyle.WINDOWS, "C:\\??\\C:\\foo\\bar", "C:\\", "\\??\\C:\\foo", "bar");
	check_resolve(PathStyle.POSIX, "/a/b/c", "/a/b", "c");
	check_resolve(PathStyle.POSIX, "/d/e", "/a/b", "c", "//d", "e///");
	check_resolve(PathStyle.POSIX, "/a", "/a/b/c", "..", "../");
	check_resolve(PathStyle.POSIX, "/", "/", "..", "..");
	check_resolve(PathStyle.POSIX, "/a/b/c", "/a/b/c/");
	check_resolve(PathStyle.POSIX, "/var/file", "/var/lib", "../", "file/");
	check_resolve(PathStyle.POSIX, "/file", "/var/lib", "/../", "file/");
	check_resolve(PathStyle.POSIX, "/absolute", "/some/dir", ".", "/absolute/");
	check_resolve(PathStyle.POSIX, "/foo/tmp.3/cycles/root.js", "/foo/tmp.3/", "../tmp.3/cycles/root.js");
	check_resolve(PathStyle.POSIX, "a/b", "a/b");
	check_resolve(PathStyle.POSIX, ".", ".");
	check_resolve(PathStyle.POSIX, "test/cases.zig", ".", "src/test.zig", "..", "../test/cases.zig");
}

fn void windows_path_kinds() @test
{
	// Zig test getWin32PathType / parsePathWindows (the cases written in plain ASCII)
	assert(fs::windows_path_kind("") == RELATIVE);
	assert(fs::windows_path_kind("x") == RELATIVE);
	assert(fs::windows_path_kind("x\\") == RELATIVE);
	assert(fs::windows_path_kind("//.") == ROOT_LOCAL_DEVICE);
	assert(fs::windows_path_kind("/\\?") == ROOT_LOCAL_DEVICE);
	assert(fs::windows_path_kind("//./x") == LOCAL_DEVICE);
	assert(fs::windows_path_kind("\\\\?\\x") == LOCAL_DEVICE);
	assert(fs::windows_path_kind("\\\\?x") == UNC_ABSOLUTE);
	assert(fs::windows_path_kind("//.x") == UNC_ABSOLUTE);
	assert(fs::windows_path_kind("€:\\") == DRIVE_ABSOLUTE);
	assert(fs::windows_path_kind("€:") == DRIVE_RELATIVE);
	assert(fs::windows_path_kind("\U00010000:\\") == RELATIVE);
	assert(fs::parse_windows_path("//a/b").root == "//a/b");
	assert(fs::parse_windows_path("\\/a/b/c").root == "\\/a/b/");
	assert(fs::parse_windows_path("\\\\a\\").root == "\\\\a\\");
	assert(fs::parse_windows_path("\\\\a\\/b\\/").root == "\\\\a\\/b\\");
	assert(fs::parse_windows_path("/usr/local").root == "/");
	assert(fs::parse_windows_path("\\\\.\\a").root == "\\\\.\\");
	assert(fs::parse_windows_path("c:../").root == "c:");
	assert(fs::parse_windows_path("C:\\../").root == "C:\\");
	assert(fs::parse_windows_path("\\??\\foo").root == "\\");
}

fn void native_rules_follow_the_host() @test
{
	assert(fs::NATIVE_PATH_STYLE == (host::PATHS_HAVE_DRIVE_PREFIX ? PathStyle.WINDOWS : PathStyle.POSIX));
	@pool()
	{
		String joined = fs::join(tmem, "a", "b");
		assert(joined.len == 3 && joined[1] == host::NATIVE_PATH_SEPARATOR);
	};
	assert(fs::basename("/x/y.txt") == "y.txt");
	assert(fs::dirname("/x/y.txt") == "/x");
	assert(fs::dirname("y.txt") == "");
}

fn void same_path_follows_the_file_system_case_rule() @test
{
	assert(fs::same_path("D:/Games/Rom", "D:/Games/Rom"));
	assert(!fs::same_path("D:/Games/Rom", "D:/Games/Ro"));
	assert(fs::same_path("D:/Games/Rom", "d:\\games\\rom") == host::FILE_NAMES_IGNORE_CASE);
	assert(fs::same_path("a/b", "a\\b") == host::FILE_NAMES_IGNORE_CASE);
}

fn void is_inside_needs_a_separator_after_the_outer_path() @test
{
	assert(fs::is_inside("/a/b", "/a/b"));
	assert(fs::is_inside("/a/b", "/a/b/c"));
	assert(fs::is_inside("/a/b", "/a/b\\c"));
	assert(!fs::is_inside("/a/b", "/a/bc"));
	assert(!fs::is_inside("/a/b", "/a"));
	// an outer path that ends with a separator
	assert(fs::is_inside("/a/", "/a/b"));
	assert(fs::is_inside("C:\\", "C:\\x"));
	// an empty outer path holds only paths that start with a separator
	assert(!fs::is_inside("", "anything"));
	assert(fs::is_inside("", "/anything"));
	assert(fs::is_inside("/A/B", "/a/b/c") == host::FILE_NAMES_IGNORE_CASE);
}
