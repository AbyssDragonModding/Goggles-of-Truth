// Tests for goggles::core::error_messages (src/core/error_messages.c3), ported from the Zig reference's
// src/core/error_messages.zig tests (release 0.8.9), plus a table of every error name the Zig switch lists.
module goggles::tests::core::error_messages @test;
import std::io, std::core::mem;
import goggles::core::error_messages;
import goggles::core::bytes;

// Faults standing in for errors other modules raise (Zig errors are global names; C3 matches by short name).
excuse NOT_FOUND, ACCESS_DENIED, PERMISSION_DENIED, NO_SPACE_LEFT, CONNECTION_REFUSED, UNKNOWN_HOST_NAME, GAME_FILES,
	NOT_A_GAME, GENERATION_FAILED, LAUNCH_FAILED, SOMETHING_NOBODY_EXPECTED;

macro void @expect_same_explanation(PlainErrorMessage expected, PlainErrorMessage actual) @local
{
	assert(expected.what_happened == actual.what_happened, "expected \"%s\", got \"%s\"", expected.what_happened, actual.what_happened);
	assert(expected.what_to_try == actual.what_to_try);
}

fn void common_errors_get_their_own_explanation() @test
{
	@expect_same_explanation(error_messages::OUT_OF_MEMORY_MESSAGE, error_messages::plain_message_for(mem::OUT_OF_MEMORY));
	@expect_same_explanation(error_messages::FILE_MISSING_MESSAGE, error_messages::plain_message_for(io::FILE_NOT_FOUND));
	// core/fs's short names mean the same as std's
	@expect_same_explanation(error_messages::FILE_MISSING_MESSAGE, error_messages::plain_message_for(NOT_FOUND));
	@expect_same_explanation(error_messages::ACCESS_DENIED_MESSAGE, error_messages::plain_message_for(ACCESS_DENIED));
	@expect_same_explanation(error_messages::ACCESS_DENIED_MESSAGE, error_messages::plain_message_for(PERMISSION_DENIED));
	@expect_same_explanation(error_messages::DISK_FULL_MESSAGE, error_messages::plain_message_for(NO_SPACE_LEFT));
	@expect_same_explanation(error_messages::NETWORK_FAILED_MESSAGE, error_messages::plain_message_for(CONNECTION_REFUSED));
	@expect_same_explanation(error_messages::NETWORK_FAILED_MESSAGE, error_messages::plain_message_for(UNKNOWN_HOST_NAME));
	@expect_same_explanation(error_messages::GAME_FILES_UNEXPECTED_MESSAGE, error_messages::plain_message_for(GAME_FILES));
	@expect_same_explanation(error_messages::GAME_FILES_UNEXPECTED_MESSAGE, error_messages::plain_message_for(NOT_A_GAME));
	@expect_same_explanation(error_messages::GENERATION_FAILED_MESSAGE, error_messages::plain_message_for(GENERATION_FAILED));
	@expect_same_explanation(error_messages::LAUNCH_FAILED_MESSAGE, error_messages::plain_message_for(LAUNCH_FAILED));
	// an already translated module's fault (bytes::INVALID_DATA, Zig error.InvalidData)
	@expect_same_explanation(error_messages::GAME_FILES_UNEXPECTED_MESSAGE, error_messages::plain_message_for(bytes::INVALID_DATA));
}

fn void c3_std_faults_get_the_explanation_of_their_zig_equivalent() @test
{
	@expect_same_explanation(error_messages::ACCESS_DENIED_MESSAGE, error_messages::plain_message_for(io::NO_PERMISSION));
	@expect_same_explanation(error_messages::FILE_MISSING_MESSAGE, error_messages::plain_message_for(io::FILE_NOT_DIR));
	@expect_same_explanation(error_messages::FILE_MISSING_MESSAGE, error_messages::plain_message_for(io::PATH_COULD_NOT_BE_FOUND));
	@expect_same_explanation(error_messages::DISK_FULL_MESSAGE, error_messages::plain_message_for(io::OUT_OF_SPACE));
	@expect_same_explanation(error_messages::ALREADY_EXISTS_MESSAGE, error_messages::plain_message_for(io::ALREADY_EXISTS));
	@expect_same_explanation(error_messages::FILE_MISSING_MESSAGE, error_messages::plain_message_for(io::NAME_TOO_LONG));
}

fn void an_unknown_error_still_says_what_to_try() @test
{
	PlainErrorMessage message = error_messages::plain_message_for(SOMETHING_NOBODY_EXPECTED);
	@expect_same_explanation(error_messages::UNKNOWN_ERROR_MESSAGE, message);
	assert(message.what_to_try.len > 0);
	// no fault at all is not a listed error either
	fault no_fault;
	@expect_same_explanation(error_messages::UNKNOWN_ERROR_MESSAGE, error_messages::plain_message_for(no_fault));
}

struct ErrorNameCase
{
	String error_name;
	PlainErrorMessage expected;
}

// Every name the Zig switch lists, in its order, with the explanation Zig gives it (generated from the Zig source).
const ErrorNameCase[*] ZIG_ERROR_NAME_CASES = {
	{ "OUT_OF_MEMORY", error_messages::OUT_OF_MEMORY_MESSAGE }, // Zig OutOfMemory
	{ "SYSTEM_RESOURCES", error_messages::OUT_OF_MEMORY_MESSAGE }, // Zig SystemResources
	{ "FILE_NOT_FOUND", error_messages::FILE_MISSING_MESSAGE }, // Zig FileNotFound
	{ "NOT_FOUND", error_messages::FILE_MISSING_MESSAGE }, // Zig NotFound
	{ "NOT_DIR", error_messages::FILE_MISSING_MESSAGE }, // Zig NotDir
	{ "BAD_PATH_NAME", error_messages::FILE_MISSING_MESSAGE }, // Zig BadPathName
	{ "NAME_TOO_LONG", error_messages::FILE_MISSING_MESSAGE }, // Zig NameTooLong
	{ "ACCESS_DENIED", error_messages::ACCESS_DENIED_MESSAGE }, // Zig AccessDenied
	{ "PERMISSION_DENIED", error_messages::ACCESS_DENIED_MESSAGE }, // Zig PermissionDenied
	{ "FILE_BUSY", error_messages::ACCESS_DENIED_MESSAGE }, // Zig FileBusy
	{ "READ_ONLY_FILE_SYSTEM", error_messages::ACCESS_DENIED_MESSAGE }, // Zig ReadOnlyFileSystem
	{ "FILE_LOCKS_UNSUPPORTED", error_messages::ACCESS_DENIED_MESSAGE }, // Zig FileLocksUnsupported
	{ "NO_SPACE_LEFT", error_messages::DISK_FULL_MESSAGE }, // Zig NoSpaceLeft
	{ "DISK_QUOTA", error_messages::DISK_FULL_MESSAGE }, // Zig DiskQuota
	{ "FILE_TOO_BIG", error_messages::DISK_FULL_MESSAGE }, // Zig FileTooBig
	{ "PATH_ALREADY_EXISTS", error_messages::ALREADY_EXISTS_MESSAGE }, // Zig PathAlreadyExists
	{ "ALREADY_EXISTS", error_messages::ALREADY_EXISTS_MESSAGE }, // Zig AlreadyExists
	{ "IO_FAILED", error_messages::DISK_READ_FAILED_MESSAGE }, // Zig IoFailed
	{ "INPUT_OUTPUT", error_messages::DISK_READ_FAILED_MESSAGE }, // Zig InputOutput
	{ "READ_FAILED", error_messages::DISK_READ_FAILED_MESSAGE }, // Zig ReadFailed
	{ "WRITE_FAILED", error_messages::DISK_READ_FAILED_MESSAGE }, // Zig WriteFailed
	{ "UNEXPECTED", error_messages::DISK_READ_FAILED_MESSAGE }, // Zig Unexpected
	{ "CONNECTION_REFUSED", error_messages::NETWORK_FAILED_MESSAGE }, // Zig ConnectionRefused
	{ "CONNECTION_RESET_BY_PEER", error_messages::NETWORK_FAILED_MESSAGE }, // Zig ConnectionResetByPeer
	{ "CONNECTION_TIMED_OUT", error_messages::NETWORK_FAILED_MESSAGE }, // Zig ConnectionTimedOut
	{ "NETWORK_UNREACHABLE", error_messages::NETWORK_FAILED_MESSAGE }, // Zig NetworkUnreachable
	{ "NETWORK_DOWN", error_messages::NETWORK_FAILED_MESSAGE }, // Zig NetworkDown
	{ "HOST_UNREACHABLE", error_messages::NETWORK_FAILED_MESSAGE }, // Zig HostUnreachable
	{ "UNKNOWN_HOST_NAME", error_messages::NETWORK_FAILED_MESSAGE }, // Zig UnknownHostName
	{ "TEMPORARY_NAME_SERVER_FAILURE", error_messages::NETWORK_FAILED_MESSAGE }, // Zig TemporaryNameServerFailure
	{ "NAME_SERVER_FAILURE", error_messages::NETWORK_FAILED_MESSAGE }, // Zig NameServerFailure
	{ "TLS_FAILURE", error_messages::NETWORK_FAILED_MESSAGE }, // Zig TlsFailure
	{ "TLS_INITIALIZATION_FAILED", error_messages::NETWORK_FAILED_MESSAGE }, // Zig TlsInitializationFailed
	{ "HTTP_CONNECTION_CLOSING", error_messages::NETWORK_FAILED_MESSAGE }, // Zig HttpConnectionClosing
	{ "DOWNLOAD_FAILED", error_messages::NETWORK_FAILED_MESSAGE }, // Zig DownloadFailed
	{ "NOT_A_GAME", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig NotAGame
	{ "INVALID_PACKAGE", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig InvalidPackage
	{ "DAMAGED", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig Damaged
	{ "GAME_FILES", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig GameFiles
	{ "INVALID_DATA", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig InvalidData
	{ "BAD_MAGIC", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig BadMagic
	{ "UNSUPPORTED_VERSION", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig UnsupportedVersion
	{ "TRUNCATED", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig Truncated
	{ "CORRUPT", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig Corrupt
	{ "TOC_CHECKSUM_MISMATCH", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig TocChecksumMismatch
	{ "FILE_CHECKSUM_MISMATCH", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig FileChecksumMismatch
	{ "UNKNOWN_CODEC", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig UnknownCodec
	{ "UNKNOWN_FLAGS", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig UnknownFlags
	{ "OUT_OF_BOUNDS", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig OutOfBounds
	{ "MISSING_ENTRY", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig MissingEntry
	{ "UNKNOWN_DICTIONARY", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig UnknownDictionary
	{ "GENERATION_FAILED", error_messages::GENERATION_FAILED_MESSAGE }, // Zig GenerationFailed
	{ "LAUNCH_FAILED", error_messages::LAUNCH_FAILED_MESSAGE }, // Zig LaunchFailed
	{ "SAVE_FAILED", error_messages::SAVES_FAILED_MESSAGE }, // Zig SaveFailed
	{ "PROCESS_FD_QUOTA_EXCEEDED", error_messages::PROCESS_FAILED_MESSAGE }, // Zig ProcessFdQuotaExceeded
	{ "SYSTEM_FD_QUOTA_EXCEEDED", error_messages::PROCESS_FAILED_MESSAGE }, // Zig SystemFdQuotaExceeded
	{ "INVALID_EXE", error_messages::PROCESS_FAILED_MESSAGE }, // Zig InvalidExe
	{ "NOT_LONGSHOT_OR_TRIFORCE", error_messages::OVERLAY_NEEDS_LONGSHOT_OR_TRIFORCE_MESSAGE }, // Zig NotLongshotOrTriforce
	{ "GAME_PROGRAM_NOT_FOUND", error_messages::OVERLAY_GAME_NOT_FOUND_MESSAGE }, // Zig GameProgramNotFound
	{ "OVERLAY_FILES_MISSING", error_messages::OVERLAY_FILES_MISSING_MESSAGE }, // Zig OverlayFilesMissing
	{ "OTHER_LOADER_PRESENT", error_messages::OVERLAY_OTHER_WINMM_MESSAGE }, // Zig OtherLoaderPresent
	{ "GAME_FOLDER_NOT_WRITABLE", error_messages::OVERLAY_NOT_WRITABLE_MESSAGE }, // Zig GameFolderNotWritable
	{ "OVERLAY_SYSTEM_UNSUPPORTED", error_messages::OVERLAY_SYSTEM_UNSUPPORTED_MESSAGE }, // Zig OverlaySystemUnsupported
	{ "OVERLAY_FLATPAK_UNSUPPORTED", error_messages::OVERLAY_FLATPAK_UNSUPPORTED_MESSAGE }, // Zig OverlayFlatpakUnsupported
	{ "OVERLAY_KEY_OPENS_LONGSHOT_MENU", error_messages::OVERLAY_KEY_OPENS_LONGSHOT_MENU_MESSAGE }, // Zig OverlayKeyOpensLongshotMenu
	{ "OVERLAY_KEYS_THE_SAME", error_messages::OVERLAY_KEYS_THE_SAME_MESSAGE }, // Zig OverlayKeysTheSame
	{ "OVERLAY_KEY_UNKNOWN", error_messages::OVERLAY_KEY_UNKNOWN_MESSAGE }, // Zig OverlayKeyUnknown
	{ "UNSUPPORTED_ARCHIVE", error_messages::MOD_ARCHIVE_UNSUPPORTED_MESSAGE }, // Zig UnsupportedArchive
	{ "ARCHIVE_DAMAGED", error_messages::MOD_ARCHIVE_DAMAGED_MESSAGE }, // Zig ArchiveDamaged
	{ "NO_ROMFS_IN_ARCHIVE", error_messages::MOD_HAS_NO_ROMFS_MESSAGE }, // Zig NoRomfsInArchive
	{ "SEVERAL_MOD_VARIANTS", error_messages::MOD_HAS_VARIANTS_MESSAGE }, // Zig SeveralModVariants
	{ "UNSAFE_ARCHIVE_PATH", error_messages::MOD_ARCHIVE_UNSAFE_MESSAGE }, // Zig UnsafeArchivePath
	{ "MOD_ALREADY_INSTALLED", error_messages::MOD_ALREADY_INSTALLED_MESSAGE }, // Zig ModAlreadyInstalled
	{ "UNRESOLVED_MOD_CONFLICTS", error_messages::MOD_CONFLICTS_UNRESOLVED_MESSAGE }, // Zig UnresolvedModConflicts
	{ "GAME_NEEDED_FOR_MERGE", error_messages::MOD_MERGE_NEEDS_GAME_MESSAGE }, // Zig GameNeededForMerge
	{ "INVALID_MODS_FOLDER", error_messages::MOD_TARGET_INVALID_MESSAGE }, // Zig InvalidModsFolder
	{ "GAME_NOT_OPENED", error_messages::GAME_FILES_UNEXPECTED_MESSAGE }, // Zig GameNotOpened
};

fn void every_zig_error_name_gets_the_same_explanation() @test
{
	foreach (error_case : ZIG_ERROR_NAME_CASES)
	{
		@expect_same_explanation(error_case.expected, error_messages::plain_message_for_error_name(error_case.error_name));
	}
	// the Zig spelling itself (PascalCase) is not a C3 fault name
	@expect_same_explanation(error_messages::UNKNOWN_ERROR_MESSAGE, error_messages::plain_message_for_error_name("FileNotFound"));
}

fn void an_error_comes_back_from_its_name() @test
{
	fault[] fs_faults = { NOT_FOUND, ACCESS_DENIED };
	fault found = error_messages::fault_from_name(fs_faults, "ACCESS_DENIED")!!;
	assert(found == ACCESS_DENIED);
	fault? missing = error_messages::fault_from_name(fs_faults, "Nonsense");
	if (catch why = missing)
	{
		assert(why == error_messages::NO_FAULT_WITH_THAT_NAME);
	}
	else
	{
		assert(false, "a name not in the list must not come back as a fault");
	}
}
