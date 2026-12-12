// Game version check: only run on game versions the randomizer is known to work with (Zig src/game/gamecheck.zig,
// release 0.8.9).
//
// The randomizer edits data files whose layout can change between game updates, so a different version could produce
// a broken mod. The check hashes the game's executable (exefs/main) with SHA-256 and compares it with KNOWN_VERSIONS.
// The exefs folder is normally next to the romfs folder (<game>/exefs and <game>/romfs). For a .nup the exefs inside
// the package the generator reads is checked.
//
// To add a version: dump its exefs, run `goggles_cli check <exefs folder or .nup>` and add the printed hash.
//
// Every message is Zig's word for word. The only fault `check` returns is mem::OUT_OF_MEMORY (Zig's OutOfMemory);
// every other problem is a GameCheck whose status says what is wrong.
module goggles::game::gamecheck;
import goggles::game::gamefiles;
import goggles::core::fs;
import goggles::core::hash;
import goggles::core::bytes;
import goggles::core::progress;
import std::io;

<* The program ID of the one supported game, as lower-case hex. Zig: `title_id`. *>
const String TITLE_ID = "0400486024dec000";

<* A game version the randomizer works with: the hex SHA-256 of its exefs/main and the name shown to the user. *>
struct KnownVersion
{
	String sha256;
	String name;
}

<* SHA-256 of exefs/main -> the version shown to the user. Zig: `known_versions`. *>
const KnownVersion[*] KNOWN_VERSIONS = {
	{ .sha256 = "7db9ddfda088c22d219ef13496decd7077c68cd67d4b37f53f4ac46a082768f2", .name = "v1.1.1" },
};

<* `default_exefs` found no exefs folder for the chosen romfs (Zig: null). *>
excuse EXEFS_NOT_FOUND;

<* What a check found. Zig: `Status`. *>
enum GameCheckStatus : char
{
	OK,
	MISSING,
	WRONG_GAME,
	UNSUPPORTED,
}

<*
 The result of a check. `ok` only for a known version; `message` explains the result. `message`, `source` and `sha256`
 are allocated with the allocator given to `check` (empty ones are not allocated; free with `GameCheck.free` or use
 an arena / `tmem`); `version` is a constant. Zig: `GameCheck`.
*>
struct GameCheck
{
	bool ok;
	GameCheckStatus status;
	String message;
	<* the exefs folder or the .nup that was checked *>
	String source;
	<* hex SHA-256 of exefs/main, or "" when it couldn't be read *>
	String sha256;
	String version;
}

<* Frees the strings `check` allocated with `allocator`. *>
fn void GameCheck.free(&self, Allocator allocator)
{
	if (self.message.len > 0) alloc::free(allocator, self.message.ptr);
	if (self.source.len > 0) alloc::free(allocator, self.source.ptr);
	if (self.sha256.len > 0) alloc::free(allocator, self.sha256.ptr);
	*self = {};
}

// ------------------------------------------------------------------------------------------------------- verdicts

<* The name of the known version with this exefs/main hash, or "" when it is not one. Zig: knownVersion (null = ""). *>
fn String known_version_name(String sha256_hex) @local
{
	foreach (known : KNOWN_VERSIONS)
	{
		if (known.sha256 == sha256_hex) return known.name;
	}
	return "";
}

<*
 The program ID from main.npdm's ACI0 section as lower-case hex (in scratch memory), or "" when it can't be read.
 Zig: titleIdOf (null = "": a title ID read from the file is never empty).
*>
fn String title_id_from_npdm(char[] npdm) @local
{
	// the first "ACI0", as std.mem.indexOf finds it
	for (usz position = 0; position + 4 <= npdm.len; position++)
	{
		if ((String)npdm[position:4] != "ACI0") continue;
		if (position + 0x18 > npdm.len) return "";
		// the range was just checked, so the read can't fail
		ulong program_id = bytes::u64_at(npdm, (sz)position + 0x10)!!;
		return string::tformat("%016x", program_id);
	}
	return "";
}

<* A copy of `text` with `allocator`, or "" (nothing allocated) when it is empty. *>
fn String copy_unless_empty(Allocator allocator, String text) @local => text.len > 0 ? text.copy(allocator) : "";

<* A MISSING result: `message` formatted with `allocator`, `source` copied. Zig: missing. *>
fn GameCheck missing_result(Allocator allocator, String source, String format, args...) @local @format(2)
{
	return {
		.ok = false,
		.status = MISSING,
		.message = string::format(allocator, format, ...args),
		.source = copy_unless_empty(allocator, source),
	};
}

<* The verdict for a title ID ("" = unknown) and exefs/main hash read from `source`. Zig: verdict. *>
fn GameCheck verdict(Allocator allocator, String source, String title_id, String sha256_hex) @local => @pool()
{
	if (title_id.len > 0 && title_id != TITLE_ID)
	{
		// Zig printed the first 16 characters upper-cased (a title ID read from main.npdm always has 16)
		String shown_title_id = title_id[:title_id.len < 16 ? title_id.len : 16].copy(tmem);
		shown_title_id.convert_to_upper();
		String shown_expected = TITLE_ID.copy(tmem);
		shown_expected.convert_to_upper();
		return {
			.ok = false,
			.status = WRONG_GAME,
			.message = string::format(allocator, "This game is a different title (title ID %s, expected %s).", shown_title_id, shown_expected),
			.source = copy_unless_empty(allocator, source),
		};
	}
	String version = known_version_name(sha256_hex);
	if (version.len == 0)
	{
		return {
			.ok = false,
			.status = UNSUPPORTED,
			.message = string::format(allocator, "Sorry, this game version isn't supported. It may be outdated, or newer than this release "
				"of the randomizer. Please update the game and the randomizer to their latest versions.\n(SHA-256 of exefs/main: %s)", sha256_hex),
			.source = copy_unless_empty(allocator, source),
			.sha256 = copy_unless_empty(allocator, sha256_hex),
		};
	}
	return {
		.ok = true,
		.status = OK,
		.message = string::format(allocator, "Supported game version (%s).", version),
		.source = copy_unless_empty(allocator, source),
		.sha256 = copy_unless_empty(allocator, sha256_hex),
		.version = version,
	};
}

<* The lower-case hex SHA-256 of `data`, in scratch memory. *>
fn String sha256_hex_of(char[] data) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return ((String)digest_hex[..]).copy(tmem);
}

<* The name Zig's @errorName gave the same fs failure (fs only returns these), so the message reads the same. *>
fn String zig_error_name(fault failure) @local
{
	switch (failure)
	{
		case fs::NOT_FOUND: return "NotFound";
		case fs::ACCESS_DENIED: return "AccessDenied";
		case fs::ALREADY_EXISTS: return "AlreadyExists";
		case fs::OUT_OF_MEMORY: return "OutOfMemory";
		default: return "IoFailed";
	}
}

// --------------------------------------------------------------------------------------------------------- checks

<* Checks the exefs of the package a .nup's romfs is read from. Zig: checkNup. *>
fn GameCheck? check_nup(Allocator allocator, String path) => @pool()
{
	Progress quiet = progress::silent();
	GameFiles*? files = gamefiles::open(allocator, path, &quiet);
	if (catch failure = files)
	{
		if (failure == mem::OUT_OF_MEMORY) return mem::OUT_OF_MEMORY~;
		return missing_result(allocator, path, "%s", quiet.failure_message());
	}
	defer files.free();

	// a missing or unreadable main.npdm only means the title ID isn't checked
	char[]? npdm = files.exefs_read(allocator, "main.npdm");
	defer if (try npdm) alloc::free(allocator, npdm.ptr);

	char[]? main_code = files.exefs_read(allocator, "main");
	if (catch failure = main_code)
	{
		switch (failure)
		{
			case mem::OUT_OF_MEMORY: return mem::OUT_OF_MEMORY~;
			case gamefiles::FILE_NOT_FOUND: return missing_result(allocator, path, "The .nup has no exefs/main to check the game version with.");
			default: return missing_result(allocator, path, "exefs/main in %s is damaged or unreadable.", path);
		}
	}
	defer alloc::free(allocator, main_code.ptr);

	String sha256_hex = sha256_hex_of(main_code);
	String title_id = "";
	if (try npdm) title_id = title_id_from_npdm(npdm);
	return verdict(allocator, path, title_id, sha256_hex);
}

<*
 `<game>/exefs` for a romfs at `<game>/romfs` (or for the game folder itself), allocated with `allocator`, or
 EXEFS_NOT_FOUND (Zig: null). Zig: defaultExefs.
*>
fn String? default_exefs(Allocator allocator, String romfs_choice) => @pool()
{
	String cleaned = gamefiles::clean_path(tmem, romfs_choice);
	if (cleaned.len == 0) return EXEFS_NOT_FOUND~;
	String found = gamefiles::find_romfs(tmem, cleaned) ?? cleaned;
	String? romfs = fs::absolute(tmem, found);
	if (catch romfs) return EXEFS_NOT_FOUND~;
	String parent_exefs = fs::join(tmem, fs::dirname(romfs), "exefs");
	String inner_exefs = fs::join(tmem, romfs, "exefs");
	String[2] candidates = { parent_exefs, inner_exefs };
	// a folder holding main wins; else any exefs folder
	foreach (candidate : candidates)
	{
		if (fs::is_file(fs::join(tmem, candidate, "main"))) return candidate.copy(allocator);
	}
	foreach (candidate : candidates)
	{
		if (fs::is_dir(candidate)) return candidate.copy(allocator);
	}
	return EXEFS_NOT_FOUND~;
}

<*
 Checks a game: `romfs_choice` may be a .nup (its own exefs is checked), else the exefs folder `exefs_choice` (or the
 one next to the romfs folder when that is empty). Strings in the result are allocated with `allocator` (see
 GameCheck). The only fault is mem::OUT_OF_MEMORY. Zig: check.
*>
fn GameCheck? check(Allocator allocator, String exefs_choice, String romfs_choice) => @pool()
{
	String romfs = gamefiles::clean_path(tmem, romfs_choice);
	if (romfs.len > 0 && gamefiles::is_nup(romfs)) return check_nup(allocator, romfs);

	String exefs = gamefiles::clean_path(tmem, exefs_choice);
	if (exefs.len == 0) exefs = default_exefs(tmem, romfs) ?? "";
	if (exefs.len == 0)
	{
		// find_romfs never answers "" for a romfs it found
		String found = gamefiles::find_romfs(tmem, romfs) ?? "";
		if (romfs.len > 0 && found.len == 0)
		{
			return missing_result(allocator, "", "%s is not the game's romfs folder (it holds Banc, Event, Pack, RSDB...). "
				"Choose the romfs folder or the game's .nup file.", romfs);
		}
		String where = found.len > 0 ? fs::dirname(found) : "the romfs folder's parent";
		return missing_result(allocator, "", "exefs folder not found in %s. Extract the exefs from your game the same way as the romfs "
			"and keep both side by side (<game>/romfs and <game>/exefs), or choose the game's .nup file.", where);
	}
	String main_path = fs::join(tmem, exefs, "main");
	if (!fs::is_file(main_path)) return missing_result(allocator, exefs, "No 'main' file in %s. Choose the game's extracted exefs folder.", exefs);

	char[]? main_code = fs::read_all(allocator, main_path);
	if (catch failure = main_code)
	{
		if (failure == fs::OUT_OF_MEMORY) return mem::OUT_OF_MEMORY~;
		return missing_result(allocator, exefs, "Couldn't read the exefs: %s", zig_error_name(failure));
	}
	defer alloc::free(allocator, main_code.ptr);
	String sha256_hex = sha256_hex_of(main_code);

	// a missing or unreadable main.npdm only means the title ID isn't checked
	char[]? npdm = fs::read_all(tmem, fs::join(tmem, exefs, "main.npdm"));
	String title_id = "";
	if (try npdm) title_id = title_id_from_npdm(npdm);
	return verdict(allocator, exefs, title_id, sha256_hex);
}
