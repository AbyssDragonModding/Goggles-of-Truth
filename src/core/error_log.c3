// goggles::core::error_log: the error log (Zig src/core/error_log.zig). Every error the window reports
// (core/error_context) is added to logs/goggles_error_log.txt next to the program, one entry per error, oldest first.
// A player attaches that file to a bug report, like a crash report (core/crashlog, crash_logs/: one file per crash,
// with its stack trace).
//
// An entry is one line, then the error's detail (if any) indented under it:
//
//     [2026-11-29 14:03:12 UTC] 0.8.6 | Seed generation | GameFiles | app.c3:1516
//         The romfs folder has no Pack/ZsDic.pack.zs.
//
// Writing it is best-effort: a log that can't be written (a read-only folder, a full disk) is skipped, and the
// error the player is being told about is still shown.
//
// How it differs from Zig:
// - The error's name is the fault's name written the Zig way: `io::FILE_NOT_FOUND` -> "FileNotFound" (see
//   `append_zig_error_name`), so faults named after their Zig errors give the same text as Zig.
// - The place is what ErrorContext records: the bare file name ("app.c3"), not Zig's path from the source root.
module goggles::core::error_log;
import std::io, std::io::file, std::time;
import goggles::version, goggles::core::crashlog, goggles::core::error_context, goggles::core::fs;
import goggles::platform::host;

const String FOLDER_NAME = "logs";
const String FILE_NAME = "goggles_error_log.txt";

<*
 `<app_folder>/logs/goggles_error_log.txt` (with the system's path separator, as Zig's std.fs.path.sep).

 @param allocator : "owns the returned path"
 @param app_folder : "the folder the program keeps its files in"
*>
fn String log_file_path(Allocator allocator, String app_folder)
{
	return string::format(allocator, "%s%c%s%c%s", app_folder, host::NATIVE_PATH_SEPARATOR, FOLDER_NAME,
	                      host::NATIVE_PATH_SEPARATOR, FILE_NAME);
}

<*
 The log's entry for `context`, made at `stamp` (see the file's comment for its form).

 @param allocator : "owns the returned text (free it with .free())"
 @param stamp : "when the error happened, in UTC"
 @param context : "the error"
*>
fn DString format_log_entry(Allocator allocator, UtcDateTime stamp, ErrorContext context)
{
	DString entry;
	entry.init(allocator);
	entry.appendf("[%04d-%02d-%02d %02d:%02d:%02d UTC] %s | %s | ", stamp.year, stamp.month, stamp.day, stamp.hour,
	              stamp.minute, stamp.second, version::RELEASE_VERSION, context.component);
	append_zig_error_name(&entry, context.failure);
	entry.appendf(" | %s:%d\n", context.file, context.line);

	// every line of the detail indented, so an entry's end is where the next unindented line starts
	String detail_left = context.detail;
	while (true)
	{
		sz? line_end = detail_left.index_of_char('\n');
		String raw_line = detail_left[:line_end ?? detail_left.len];
		String detail_line = raw_line.trim_right(" \t\r");
		if (detail_line.len != 0) entry.appendf("    %s\n", detail_line);
		if (catch line_end) break;
		detail_left = detail_left[line_end + 1..];
	}
	return entry;
}

<*
 Appends the fault's name as Zig's `@errorName` wrote the error it stands for: the UPPER_SNAKE short name in
 PascalCase ("FILE_NOT_FOUND" -> "FileNotFound", "NOT_A_GAME" -> "NotAGame"). Faults are named after their Zig
 errors that way (docs/api/error_messages.md), so the log reads the same as Zig's.
*>
fn void append_zig_error_name(DString* text, fault failure)
{
	bool next_is_word_start = true;
	foreach (char name_character : failure.short_name())
	{
		if (name_character == '_')
		{
			next_is_word_start = true;
			continue;
		}
		text.append_char(next_is_word_start ? name_character.to_upper() : name_character.to_lower());
		next_is_word_start = false;
	}
}

<*
 Adds `context` to the log in `app_folder` (the logs folder is made if it isn't there). True when it was written;
 false when it couldn't be (nothing else happens then: the caller still shows the error).

 @param allocator : "for the entry and the paths, all freed before it returns"
 @param app_folder : "the folder the program keeps its files in"
 @param context : "the error to log"
*>
fn bool append_entry(Allocator allocator, String app_folder, ErrorContext context)
{
	UtcDateTime stamp = crashlog::date_time_from_seconds(seconds_since_1970(time::now()));
	DString entry = format_log_entry(allocator, stamp, context);
	defer entry.free();
	String folder = string::format(allocator, "%s%c%s", app_folder, host::NATIVE_PATH_SEPARATOR, FOLDER_NAME);
	defer folder.free(allocator);
	String path = log_file_path(allocator, app_folder);
	defer path.free(allocator);
	// why: the log is best-effort (see the file's comment), so the reason it couldn't be written is not kept
	if (catch append_to_file(folder, path, entry.str_view())) return false;
	return true;
}

<* Adds `text` at the end of the file at `path` (made, with its `folder`, if missing). *>
fn void? append_to_file(String folder, String path, String text) @local
{
	fs::make_path(folder)!;
	File log_file = file::open(path, "ab")!;
	if (catch failure = io::write_all(&log_file, text))
	{
		(void)log_file.close();
		return failure~;
	}
	log_file.close()!;
}

<* Whole seconds since 1970 of a C3 time (microseconds); rounds toward zero, as Zig's Io.Timestamp.toSeconds. *>
fn long seconds_since_1970(Time time_now) @local => (long)time_now / (long)time::SEC;
