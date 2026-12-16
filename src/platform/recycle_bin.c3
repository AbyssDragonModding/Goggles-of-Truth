// Moving a file or folder to the system's Recycle Bin (the Trash on macOS and Linux), so it can be restored there.
// Written in C3 (0.9.0) for the seed list's Delete button (src/ui/seed_list.c3); the Zig program deleted no seeds.
//
//   - Windows: SHFileOperationW with FOF_ALLOWUNDO (recycle_bin_windows.c3). On a drive without a Recycle Bin (a
//     network share, some USB drives) Windows would delete the folder for good: FOF_WANTNUKEWARNING makes it ask the
//     player first, and a "No" there leaves everything in place (RECYCLE_CANCELLED).
//   - Linux: `gio trash` (GLib, on nearly every desktop), else `trash-put` (trash-cli). Both follow the freedesktop.org
//     Trash spec, so the desktop's own Trash shows the folder and can restore it.
//   - macOS: Finder's "delete" (osascript), which moves the item to the Trash, with Put Back.
//
// Never a permanent delete: when no Recycle Bin can be reached this fails with RECYCLE_BIN_UNAVAILABLE and nothing is
// touched.
module goggles::platform::recycle_bin;
import std::os::process, std::core::string;
import goggles::core::fs;

<* No Recycle Bin / Trash could be used for the path; it is untouched. *>
excuse RECYCLE_BIN_UNAVAILABLE;
<* The player answered No when Windows warned the item would be deleted for good instead; it is untouched. *>
excuse RECYCLE_CANCELLED;
<* The path doesn't exist. *>
excuse RECYCLE_PATH_MISSING;

<* Moves `path` (a file or a folder with everything in it) to the Recycle Bin. *>
fn void? move_to_recycle_bin(String path)
{
	if (!fs::exists(path)) return RECYCLE_PATH_MISSING~;
	$if env::WIN32:
		return move_to_recycle_bin_windows(path);
	$else
		return move_to_trash_posix(path);
	$endif
}

<* The plain-language reason a move failed, for the window's error box. *>
fn String failure_text(fault failure)
{
	switch (failure)
	{
		case RECYCLE_CANCELLED: return "Nothing was deleted.";
		case RECYCLE_PATH_MISSING: return "The folder wasn't found (it may have been moved or deleted already).";
		case RECYCLE_BIN_UNAVAILABLE:
			$if env::WIN32:
				return "Windows couldn't move it to the Recycle Bin (close the game and any window showing that folder, then try again). Nothing was deleted.";
			$else
				return "It couldn't be moved to the Trash (Linux needs `gio` or `trash-put`). Nothing was deleted.";
			$endif
		default: return "It couldn't be moved to the Recycle Bin. Nothing was deleted.";
	}
}

// --------------------------------------------------------------------------------------------- macOS and Linux

<* Runs `command_line`; true when it ran and exited with 0. *>
fn bool run_quietly(String[] command_line) @local @feat(!WIN32)
{
	int? exit_code = process::run(command_line, SpawnOptions.INHERIT_ENV);
	if (catch exit_code) return false;
	return exit_code == 0;
}

<* The AppleScript text literal of `text`: in double quotes, with `\` and `"` escaped. *>
fn String applescript_text(Allocator allocator, String text) @feat(!WIN32)
{
	DString quoted;
	quoted.init(allocator);
	quoted.append('"');
	foreach (c : text)
	{
		if (c == '\\' || c == '"') quoted.append('\\');
		quoted.append(c);
	}
	quoted.append('"');
	return quoted.str_view();
}

fn void? move_to_trash_posix(String path) @local @feat(!WIN32) => @pool()
{
	$if env::DARWIN:
		String script = string::tformat("tell application \"Finder\" to delete (POSIX file %s as alias)", applescript_text(tmem, path));
		if (run_quietly({ "osascript", "-e", script })) return;
	$else
		if (run_quietly({ "gio", "trash", "--", path })) return;
		if (run_quietly({ "trash-put", "--", path })) return;
	$endif
	// it is checked again: a helper that failed after moving it is still a success
	if (!fs::exists(path)) return;
	return RECYCLE_BIN_UNAVAILABLE~;
}
