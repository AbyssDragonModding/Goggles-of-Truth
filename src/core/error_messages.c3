// Plain-language explanations of the errors a player can run into, for the window's error box
// (src/ui/pages/error_box.xml). The raw error name is shown under it too, for bug reports; this is the part a
// player reads first: what went wrong and what they can try. (Zig src/core/error_messages.zig.)
//
// Zig errors are global names, so the Zig code switched on the name whichever module raised it. C3 faults belong to
// their module, so this module does the same by matching the fault's short name (`io::FILE_NOT_FOUND` is
// "FILE_NOT_FOUND"): a fault from any module with a listed name gets that explanation. The names are the Zig error
// names in C3's UPPER_SNAKE spelling (Zig `error.FileNotFound` -> "FILE_NOT_FOUND"), so a translated module that keeps
// its Zig error names keeps its explanation. A few C3 std faults that mean the same as a listed Zig std error are
// listed too (marked "C3 std"). An error not listed gets a general explanation.
module goggles::core::error_messages;

struct PlainErrorMessage
{
	<* what went wrong, in a sentence *>
	String what_happened;
	<* what the player can do about it *>
	String what_to_try;
}

<* fault_from_name was given a name that isn't one of the known faults (Zig returned null). *>
excuse NO_FAULT_WITH_THAT_NAME;

const PlainErrorMessage OUT_OF_MEMORY_MESSAGE = {
	.what_happened = "Your computer ran out of free memory.",
	.what_to_try = "Close other programs (games, browsers, emulators) and try again. If it keeps happening, restart your computer.",
};
const PlainErrorMessage FILE_MISSING_MESSAGE = {
	.what_happened = "A file or folder the randomizer needs wasn't found.",
	.what_to_try = "Check the game file and output folder on the General Settings tab: choose them again with Browse if they were moved, renamed or deleted.",
};
const PlainErrorMessage ACCESS_DENIED_MESSAGE = {
	.what_happened = "The randomizer isn't allowed to read or write a file or folder.",
	.what_to_try = "Close the game, the emulator and any program that may have the file open. Choose an output folder you own (not inside Program Files), or check that your antivirus isn't blocking the randomizer.",
};
const PlainErrorMessage DISK_FULL_MESSAGE = {
	.what_happened = "The disk is full.",
	.what_to_try = "Free some space on the drive of the output folder (a seed needs a few hundred MB), or choose an output folder on another drive.",
};
const PlainErrorMessage ALREADY_EXISTS_MESSAGE = {
	.what_happened = "A file or folder with that name is already there.",
	.what_to_try = "Choose another mod name, or delete or rename the old folder in the output folder, then try again.",
};
const PlainErrorMessage DISK_READ_FAILED_MESSAGE = {
	.what_happened = "Reading or writing a file failed.",
	.what_to_try = "Try again. If the files are on a USB stick, SD card or network drive, copy them to your computer's own drive first.",
};
const PlainErrorMessage NETWORK_FAILED_MESSAGE = {
	.what_happened = "The randomizer couldn't reach the internet.",
	.what_to_try = "Check your internet connection, then try again. A firewall or VPN can also block it.",
};
const PlainErrorMessage GAME_FILES_UNEXPECTED_MESSAGE = {
	.what_happened = "The game files aren't what the randomizer expects.",
	.what_to_try = "Choose your game's own .nup file (or the romfs folder extracted from it) on the General Settings tab. The file may be damaged or from an unsupported version: dump or download it again.",
};
const PlainErrorMessage GENERATION_FAILED_MESSAGE = {
	.what_happened = "The seed couldn't be made with these settings.",
	.what_to_try = "Read the details below. Try another seed number, or loosen some settings (fewer excluded locations, item restrictions or starting items).",
};
const PlainErrorMessage LAUNCH_FAILED_MESSAGE = {
	.what_happened = "The game or emulator couldn't be started.",
	.what_to_try = "Check the Longshot and emulator paths on the General Settings tab's Launch Game card, or start the game yourself.",
};
const PlainErrorMessage SAVES_FAILED_MESSAGE = {
	.what_happened = "The seed's saves couldn't be switched.",
	.what_to_try = "Close the game and the emulator, then try again. Your saves are backed up in save_backups next to the randomizer.",
};
const PlainErrorMessage PROCESS_FAILED_MESSAGE = {
	.what_happened = "Another program couldn't be started.",
	.what_to_try = "Try again. If it keeps happening, restart your computer.",
};
// Install to game (the Checklist tab's in-game overlay, platform/overlayinstall)
const PlainErrorMessage OVERLAY_NEEDS_LONGSHOT_OR_TRIFORCE_MESSAGE = {
	.what_happened = "The in-game overlay only works with Longshot or Triforce, and the output folder isn't one of their mods folders.",
	.what_to_try = "Choose the Longshot or Triforce mods folder as the output folder (Auto Detect finds it), then press Install to game again.",
};
const PlainErrorMessage OVERLAY_GAME_NOT_FOUND_MESSAGE = {
	.what_happened = "The game program (longshot.exe, longshot-game.exe or Triforce.exe) wasn't found for this mods folder.",
	.what_to_try = "Build or start the game once in its launcher, then press Install to game again.",
};
const PlainErrorMessage OVERLAY_FILES_MISSING_MESSAGE = {
	.what_happened = "This copy of the randomizer has no in-game overlay files (the overlay folder next to it).",
	.what_to_try = "Download the randomizer again and keep every file of the zip together.",
};
const PlainErrorMessage OVERLAY_OTHER_WINMM_MESSAGE = {
	.what_happened = "The game folder already has a winmm.dll from another mod, so the overlay wasn't installed. Nothing was changed.",
	.what_to_try = "If you want the overlay, remove that mod's winmm.dll from the game folder first, then press Install to game again.",
};
const PlainErrorMessage OVERLAY_NOT_WRITABLE_MESSAGE = {
	.what_happened = "The overlay's files couldn't be copied into the game folder.",
	.what_to_try = "Close the game (a running game keeps them locked) and press Install to game again.",
};
const PlainErrorMessage OVERLAY_FLATPAK_UNSUPPORTED_MESSAGE = {
	.what_happened = "This game is installed as a Flatpak. A Flatpak keeps the game in a sealed box that the in-game overlay can't reach, so it wasn't installed.",
	.what_to_try = "Use the game's AppImage or normal download instead of the Flatpak, or use the Checklist tab in this window.",
};
const PlainErrorMessage OVERLAY_SYSTEM_UNSUPPORTED_MESSAGE = {
	.what_happened = "The in-game overlay only works on Windows and Linux, with Longshot or Triforce.",
	.what_to_try = "Use the Checklist tab in this window instead.",
};
// the overlay's keys (the Checklist tab's key pickers, platform/OverlaySettings)
const PlainErrorMessage OVERLAY_KEY_OPENS_LONGSHOT_MENU_MESSAGE = {
	.what_happened = "Insert and Esc open Longshot's own in-game menu, so the overlay can't use them.",
	.what_to_try = "Choose another key, such as F9 or Home.",
};
const PlainErrorMessage OVERLAY_KEYS_THE_SAME_MESSAGE = {
	.what_happened = "The overlay's other key is already that key, and each key can only do one thing.",
	.what_to_try = "Choose a different key, or change the other key first.",
};
const PlainErrorMessage OVERLAY_KEY_UNKNOWN_MESSAGE = {
	.what_happened = "That isn't a key the overlay can use.",
	.what_to_try = "Choose one of the keys in the list.",
};

// the Mod Manager (core/mod_manager)
const PlainErrorMessage MOD_ARCHIVE_UNSUPPORTED_MESSAGE = {
	.what_happened = "That file isn't a mod archive the Mod Manager can open.",
	.what_to_try = "Choose the mod's .zip. If the mod came as another kind of archive, unpack it and zip its folder again.",
};
const PlainErrorMessage MOD_ARCHIVE_DAMAGED_MESSAGE = {
	.what_happened = "The mod's archive is damaged or packed in a way that can't be read.",
	.what_to_try = "Download the mod again. If it still fails, unpack it with another program and zip its folder again.",
};
const PlainErrorMessage MOD_HAS_NO_ROMFS_MESSAGE = {
	.what_happened = "The archive doesn't look like a mod for this game: there is no romfs folder in it.",
	.what_to_try = "Check that the mod is for Ocarina of Time on Switch 2 (Longshot, Triforce). A mod's files are in a folder named romfs.",
};
const PlainErrorMessage MOD_HAS_VARIANTS_MESSAGE = {
	.what_happened = "The archive holds several versions of the mod to choose from.",
	.what_to_try = "Unpack it, zip only the version you want (the folder with its romfs inside) and install that zip.",
};
const PlainErrorMessage MOD_ARCHIVE_UNSAFE_MESSAGE = {
	.what_happened = "The archive has a file that would be written outside the mod's folder, so it wasn't installed.",
	.what_to_try = "Only install mods from a source you trust. Download the mod again from where it was published.",
};
const PlainErrorMessage MOD_ALREADY_INSTALLED_MESSAGE = {
	.what_happened = "This mod is installed already.",
	.what_to_try = "It is in the Mod Manager's list: switch it on there. To install it again, uninstall it first.",
};
const PlainErrorMessage MOD_CONFLICTS_UNRESOLVED_MESSAGE = {
	.what_happened = "Two of your switched-on mods change the same part of a game file, and you haven't chosen which one wins yet.",
	.what_to_try = "On the Mod Manager tab, press Resolve Conflicts and choose a mod for each file, or switch one of the mods off. Then try again.",
};
const PlainErrorMessage MOD_MERGE_NEEDS_GAME_MESSAGE = {
	.what_happened = "Some of your mods change the same files, and merging them needs your game's own files.",
	.what_to_try = "Choose your game (.nup or romfs folder) on the General Settings tab, then press Apply to Game on the Mod Manager tab.",
};
const PlainErrorMessage MOD_TARGET_INVALID_MESSAGE = {
	.what_happened = "The output folder can't hold your mods.",
	.what_to_try = "Choose your game's mods folder as the output folder on the General Settings tab (Auto Detect finds it).",
};

const PlainErrorMessage UNKNOWN_ERROR_MESSAGE = {
	.what_happened = "Something went wrong.",
	.what_to_try = "Try again. If it keeps happening, report it (GitHub issue or Discord) with the details below and the error log.",
};

<*
 The explanation the error box shows for `err`, matched by the fault's name whichever module raised it
 (see the top of this file). Zig: plainMessageFor.
*>
fn PlainErrorMessage plain_message_for(fault err)
{
	if (!err) return UNKNOWN_ERROR_MESSAGE;
	return plain_message_for_error_name(err.short_name());
}

<*
 The explanation for a fault's short name in UPPER_SNAKE spelling ("FILE_NOT_FOUND"), for code that only kept the
 name. Unknown names get the general explanation.
*>
fn PlainErrorMessage plain_message_for_error_name(String error_name)
{
	switch (error_name)
	{
		case "OUT_OF_MEMORY":
		case "SYSTEM_RESOURCES":
			return OUT_OF_MEMORY_MESSAGE;

		case "FILE_NOT_FOUND":
		case "NOT_FOUND":
		case "NOT_DIR":
		case "BAD_PATH_NAME":
		case "NAME_TOO_LONG":
		case "FILE_NOT_DIR":            // C3 std (Zig NotDir)
		case "PATH_COULD_NOT_BE_FOUND": // C3 std (Zig FileNotFound for a folder on the way)
			return FILE_MISSING_MESSAGE;

		case "ACCESS_DENIED":
		case "PERMISSION_DENIED":
		case "FILE_BUSY":
		case "READ_ONLY_FILE_SYSTEM":
		case "FILE_LOCKS_UNSUPPORTED":
		case "NO_PERMISSION": // C3 std (Zig AccessDenied)
		case "BUSY":          // C3 std (Zig FileBusy)
		case "READ_ONLY":     // C3 std (Zig ReadOnlyFileSystem)
			return ACCESS_DENIED_MESSAGE;

		case "NO_SPACE_LEFT":
		case "DISK_QUOTA":
		case "FILE_TOO_BIG":
		case "OUT_OF_SPACE": // C3 std (Zig NoSpaceLeft)
			return DISK_FULL_MESSAGE;

		case "PATH_ALREADY_EXISTS":
		case "ALREADY_EXISTS":
			return ALREADY_EXISTS_MESSAGE;

		case "IO_FAILED":
		case "INPUT_OUTPUT":
		case "READ_FAILED":
		case "WRITE_FAILED":
		case "UNEXPECTED":
		case "INCOMPLETE_WRITE": // C3 std (Zig WriteFailed)
		case "GENERAL_ERROR":    // C3 std (Zig Unexpected)
		case "UNKNOWN_ERROR":    // C3 std (Zig Unexpected)
			return DISK_READ_FAILED_MESSAGE;

		case "CONNECTION_REFUSED":
		case "CONNECTION_RESET_BY_PEER":
		case "CONNECTION_TIMED_OUT":
		case "NETWORK_UNREACHABLE":
		case "NETWORK_DOWN":
		case "HOST_UNREACHABLE":
		case "UNKNOWN_HOST_NAME":
		case "TEMPORARY_NAME_SERVER_FAILURE":
		case "NAME_SERVER_FAILURE":
		case "TLS_FAILURE":
		case "TLS_INITIALIZATION_FAILED":
		case "HTTP_CONNECTION_CLOSING":
		case "DOWNLOAD_FAILED":
			return NETWORK_FAILED_MESSAGE;

		case "NOT_A_GAME":
		case "INVALID_PACKAGE":
		case "DAMAGED":
		case "GAME_FILES":
		case "INVALID_DATA":
		case "BAD_MAGIC":
		case "UNSUPPORTED_VERSION":
		case "TRUNCATED":
		case "CORRUPT":
		case "TOC_CHECKSUM_MISMATCH":
		case "FILE_CHECKSUM_MISMATCH":
		case "UNKNOWN_CODEC":
		case "UNKNOWN_FLAGS":
		case "OUT_OF_BOUNDS":
		case "MISSING_ENTRY":
		case "UNKNOWN_DICTIONARY":
		case "GAME_NOT_OPENED":
			return GAME_FILES_UNEXPECTED_MESSAGE;

		case "GENERATION_FAILED":
			return GENERATION_FAILED_MESSAGE;
		case "LAUNCH_FAILED":
			return LAUNCH_FAILED_MESSAGE;
		case "SAVE_FAILED":
			return SAVES_FAILED_MESSAGE;
		case "PROCESS_FD_QUOTA_EXCEEDED":
		case "SYSTEM_FD_QUOTA_EXCEEDED":
		case "INVALID_EXE":
		case "TOO_MANY_DESCRIPTORS": // C3 std (Zig ProcessFdQuotaExceeded)
			return PROCESS_FAILED_MESSAGE;

		case "NOT_LONGSHOT_OR_TRIFORCE":
			return OVERLAY_NEEDS_LONGSHOT_OR_TRIFORCE_MESSAGE;
		case "GAME_PROGRAM_NOT_FOUND":
			return OVERLAY_GAME_NOT_FOUND_MESSAGE;
		case "OVERLAY_FILES_MISSING":
			return OVERLAY_FILES_MISSING_MESSAGE;
		case "OTHER_LOADER_PRESENT":
			return OVERLAY_OTHER_WINMM_MESSAGE;
		case "GAME_FOLDER_NOT_WRITABLE":
			return OVERLAY_NOT_WRITABLE_MESSAGE;
		case "OVERLAY_SYSTEM_UNSUPPORTED":
			return OVERLAY_SYSTEM_UNSUPPORTED_MESSAGE;
		case "OVERLAY_FLATPAK_UNSUPPORTED":
			return OVERLAY_FLATPAK_UNSUPPORTED_MESSAGE;
		case "OVERLAY_KEY_OPENS_LONGSHOT_MENU":
			return OVERLAY_KEY_OPENS_LONGSHOT_MENU_MESSAGE;
		case "OVERLAY_KEYS_THE_SAME":
			return OVERLAY_KEYS_THE_SAME_MESSAGE;
		case "OVERLAY_KEY_UNKNOWN":
			return OVERLAY_KEY_UNKNOWN_MESSAGE;

		case "UNSUPPORTED_ARCHIVE":
			return MOD_ARCHIVE_UNSUPPORTED_MESSAGE;
		case "ARCHIVE_DAMAGED":
			return MOD_ARCHIVE_DAMAGED_MESSAGE;
		case "NO_ROMFS_IN_ARCHIVE":
			return MOD_HAS_NO_ROMFS_MESSAGE;
		case "SEVERAL_MOD_VARIANTS":
			return MOD_HAS_VARIANTS_MESSAGE;
		case "UNSAFE_ARCHIVE_PATH":
			return MOD_ARCHIVE_UNSAFE_MESSAGE;
		case "MOD_ALREADY_INSTALLED":
			return MOD_ALREADY_INSTALLED_MESSAGE;
		case "UNRESOLVED_MOD_CONFLICTS":
			return MOD_CONFLICTS_UNRESOLVED_MESSAGE;
		case "GAME_NEEDED_FOR_MERGE":
			return MOD_MERGE_NEEDS_GAME_MESSAGE;
		case "INVALID_MODS_FOLDER":
			return MOD_TARGET_INVALID_MESSAGE;

		default:
			return UNKNOWN_ERROR_MESSAGE;
	}
}

<*
 The fault among `known_faults` whose short name is `name` (code that turned a fault into its name, such as
 settings/usersettings's save, gives it back this way), or NO_FAULT_WITH_THAT_NAME for a name not in the list.
 Zig: errorFromName(ErrorSet, name), which took the error set as a type; C3 takes the set's faults as a list.
*>
fn fault? fault_from_name(fault[] known_faults, String name)
{
	foreach (known_fault : known_faults)
	{
		if (known_fault.short_name() == name) return known_fault;
	}
	return NO_FAULT_WITH_THAT_NAME~;
}
