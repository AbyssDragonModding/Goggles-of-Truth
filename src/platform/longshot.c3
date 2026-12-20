// Longshot (https://git.magicbean.dev/MagicBeanDev/Longshot): find its game builds and their mods folder
// (Zig src/platform/longshot.zig).
//
// Longshot runs the game natively on PC. Its launcher builds the game from your own .nup into a game folder,
// <builds>/<track>/<version> (Games/Longshot/stable/v3.1.1 in your user folder by default; track: stable, nightly or
// a pull request), and lists every build in builds.json, in the launcher's home (LongshotLauncher's
// Core/LauncherHome.cs):
//     Windows: %LOCALAPPDATA%\LongshotLauncher\builds.json
//     Linux:   ${XDG_DATA_HOME:-~/.local/share}/longshot/launcher/builds.json
//     both:    $LONGSHOT_LAUNCHER_HOME/builds.json when that is set
// (0.7.3 and before looked in ~/.local/share/LongshotLauncher on Linux, which the launcher never uses, and only one
// folder deep under ~/Games/Longshot: Linux users had to choose the mods folder by hand.)
// Each entry has "folder", "name", "nup" and "default". The launcher's settings.json next to it has "nup" too.
//
// Mods go in the game folder's "mods" folder, one folder per mod with a romfs folder inside: exactly what the
// randomizer writes. Longshot loads every mod in that folder, sorted by name, and skips a folder whose name starts
// with ".", "-" or "_". Two seeds at once would mix, so writing a seed there renames the older randomizer seeds to
// "_<name>" (they stay, only switched off).
//
// MEMORY: as in Zig, the functions that return lists or text (find_builds, launcher_dirs, switch_off_other_seeds,
// ...) allocate everything with the allocator given and free nothing piecewise: pass `tmem` inside a `@pool()` or an
// arena. Functions that return only a bool or nothing use scratch memory of their own and take no allocator.
// The JSON reader and writer (Zig: std.json) are in longshot_json.c3, same module.
module goggles::platform::longshot;
import std::collections::list, std::collections::set, std::core::string;
import goggles::core::fs, goggles::platform::env, goggles::platform::host;

// A seed's folder is MOD_PREFIX + its seed number (or a test plan's name, or "AP_" + an Archipelago slot's seed).
const String MOD_PREFIX = "GoT_";
// why: seeds made from 0.6.0 up to 0.9.0 are in GogglesOfTruth_<seed> folders. They stay seeds (switched off when
// another is made, rebuilt, listed with their saves and checklist), so players' old seeds and saves keep working.
const String LEGACY_MOD_PREFIX = "GogglesOfTruth_";
// seeds made before the 0.6.0 rename
const String PRE_RENAME_MOD_PREFIX = "OoTR_Remake_";
const String[] SEED_PREFIXES = { MOD_PREFIX, LEGACY_MOD_PREFIX, PRE_RENAME_MOD_PREFIX };
const String[] OFF_PREFIXES = { ".", "-", "_" };

// No newer Longshot build than the one whose mods folder was given (Zig: newerBuild returned null).
excuse NO_NEWER_BUILD;

<* A folder name the randomizer gave a seed (now, before 0.9.0 or before the 0.6.0 rename). *>
fn bool is_seed_name(String name)
{
	foreach (prefix : SEED_PREFIXES) if (name.starts_with(prefix)) return true;
	return false;
}

<* `name` without its seed prefix ("ABC" for GoT_ABC or GogglesOfTruth_ABC); other names as they are. *>
fn String seed_name_without_prefix(String name)
{
	foreach (prefix : (String[2]){ MOD_PREFIX, LEGACY_MOD_PREFIX })
	{
		if (name.starts_with(prefix)) return name[prefix.len..];
	}
	return name;
}

<* Is `name` the folder of seed `seed` (GoT_<seed> or the legacy GogglesOfTruth_<seed>)? *>
fn bool is_folder_of_seed(String name, String seed)
{
	foreach (prefix : (String[2]){ MOD_PREFIX, LEGACY_MOD_PREFIX })
	{
		if (name.len == prefix.len + seed.len && name.starts_with(prefix) && name.ends_with(seed)) return true;
	}
	return false;
}

<*
 The folder name for the seed named `name_after_prefix` (a test plan's name, "AP_<seed>") in `mods_folder`:
 GoT_<name>, unless only the legacy GogglesOfTruth_<name> is there (switched on or off "_"): that one, so the seed is
 made again in its own folder with its saves, not beside it. In `allocator`.
*>
fn String seed_folder_name_in(Allocator allocator, String mods_folder, String name_after_prefix) => @pool()
{
	String name = string::format(allocator, "%s%s", MOD_PREFIX, name_after_prefix);
	if (has_seed_folder(mods_folder, name)) return name;
	String legacy_name = string::tformat("%s%s", LEGACY_MOD_PREFIX, name_after_prefix);
	if (has_seed_folder(mods_folder, legacy_name)) return legacy_name.copy(allocator);
	return name;
}

<* Is seed folder `name` in `mods_folder`, switched on or off ("_<name>")? *>
fn bool has_seed_folder(String mods_folder, String name) @local => @pool()
{
	return fs::is_dir(fs::join(tmem, mods_folder, name)) || fs::is_dir(fs::join(tmem, mods_folder, string::tformat("_%s", name)));
}

<* A mods-folder name Longshot skips ("." "-" or "_" first). *>
fn bool is_switched_off(String name)
{
	foreach (prefix : OFF_PREFIXES) if (name.starts_with(prefix)) return true;
	return false;
}

<* One Longshot game build (Zig: `Build`). Zero-initialised fields match Zig's defaults (nup "", not default). *>
struct GameBuild
{
	String name;
	String folder;
	// the .nup the launcher built it from, "" when unknown
	String nup;
	// the launcher's default build (Zig: `default`, a keyword in C3)
	bool is_default;
}

<* The build's mods folder, allocated with `allocator` (Zig: `Build.mods`). *>
fn String GameBuild.mods_folder(&self, Allocator allocator) => fs::join(allocator, self.folder, "mods");

<* The launcher's home folders to read, the one it uses first (see the top of this file). Zig: `launcherDirs`. *>
fn String[] launcher_dirs(Allocator allocator, ProgramEnvironment* environment)
{
	List{String} folders;
	folders.init(allocator, 4);
	if (try home_override = environment.get("LONGSHOT_LAUNCHER_HOME")) folders.push(home_override.copy(allocator));
	$if host::HOST_SYSTEM == WINDOWS:
		String local = environment.local_app_data(allocator);
		folders.push(fs::join(allocator, local, "LongshotLauncher"));
		return folders.array_view();
	$else
		String data = environment.xdg_data(allocator);
		String config = environment.xdg_config(allocator);
		folders.push(fs::join(allocator, data, "longshot", "launcher"));
		// older guesses, harmless when they don't exist
		folders.push(fs::join(allocator, data, "LongshotLauncher"));
		folders.push(fs::join(allocator, config, "LongshotLauncher"));
		return folders.array_view();
	$endif
}

<* A Longshot game folder: the launcher writes longshot_version.txt there, next to the game. Zig: `isGameFolder`. *>
fn bool is_game_folder(String folder) => @pool()
{
	if (folder.len == 0) return false;
	return fs::is_file(fs::join(tmem, folder, "longshot_version.txt"));
}

<* Parses a run of ASCII digits as a ulong, 0 when it overflows (Zig: `parseInt(u64, ...) catch 0`). *>
fn ulong digits_value_or_zero(String digits) @local
{
	ulong value = 0;
	foreach (c : digits)
	{
		ulong digit = (ulong)(c - '0');
		if (value > (ulong::max - digit) / 10) return 0;
		value = value * 10 + digit;
	}
	return value;
}

<* Natural order of folder names (numbers compared as numbers), as the Python version sorted versions. *>
fn bool natural_less(String a, String b)
{
	sz i = 0;
	sz j = 0;
	while (i < a.len && j < b.len)
	{
		if (is_ascii_digit(a[i]) && is_ascii_digit(b[j]))
		{
			sz a_end = i;
			while (a_end < a.len && is_ascii_digit(a[a_end])) a_end++;
			sz b_end = j;
			while (b_end < b.len && is_ascii_digit(b[b_end])) b_end++;
			ulong a_number = digits_value_or_zero(a[i:a_end - i]);
			ulong b_number = digits_value_or_zero(b[j:b_end - j]);
			if (a_number != b_number) return a_number < b_number;
			i = a_end;
			j = b_end;
			continue;
		}
		if (a[i] != b[j]) return a[i] < b[j];
		i++;
		j++;
	}
	return a.len - i < b.len - j;
}

<*
 Every Longshot game folder found, the launcher's default build first (Zig: `findBuilds`). Allocated with
 `allocator` (see MEMORY at the top).
*>
fn GameBuild[] find_builds(Allocator allocator, ProgramEnvironment* environment)
{
	List{GameBuild} builds;
	builds.init(allocator, 8);
	List{String} scan_roots;
	scan_roots.init(allocator, 4);
	scan_roots.push(fs::join(allocator, environment.home(), "Games", "Longshot"));

	foreach (launcher_dir : launcher_dirs(allocator, environment))
	{
		if (try builds_json = read_json(allocator, fs::join(allocator, launcher_dir, "builds.json")))
		{
			if (builds_json.kind == OBJECT)
			{
				if (try listed = builds_json.object.get("builds"))
				{
					if (listed.kind == ARRAY)
					{
						foreach (entry : listed.array.items)
						{
							if (entry.kind != OBJECT) continue;
							String? folder = json_string(entry.object, "folder");
							if (catch folder) continue;
							String name = json_string(entry.object, "name") ?? fs::basename(folder);
							JsonValue? default_flag = entry.object.get("default");
							bool is_default = false;
							if (try default_flag) is_default = default_flag.kind == BOOL && default_flag.boolean;
							add_build(allocator, &builds, {
								.name = name.len > 0 ? name : fs::basename(folder),
								.folder = folder,
								.nup = json_string(entry.object, "nup") ?? "",
								.is_default = is_default,
							});
						}
					}
				}
			}
		}
		if (try settings_json = read_json(allocator, fs::join(allocator, launcher_dir, "settings.json")))
		{
			if (settings_json.kind == OBJECT)
			{
				if (try builds_folder = json_string(settings_json.object, "buildsFolder"))
				{
					if (builds_folder.len > 0) scan_roots.push(builds_folder);
				}
			}
		}
	}
	// builds the launcher doesn't list (portable, or made with the command line tools), newest version first:
	// <builds>/<track>/<version> as the launcher makes them, and <builds>/<version> as older ones and the builder's
	// --out did
	foreach (root : scan_roots)
	{
		foreach (name : sorted_folder_names_newest_first(allocator, root))
		{
			String folder = fs::join(allocator, root, name);
			if (is_game_folder(folder))
			{
				add_build(allocator, &builds, { .name = name, .folder = folder });
				continue;
			}
			foreach (version : sorted_folder_names_newest_first(allocator, folder))
			{
				add_build(allocator, &builds, { .name = version, .folder = fs::join(allocator, folder, version) });
			}
		}
	}
	// stable: the launcher's order, default first
	List{GameBuild} ordered;
	ordered.init(allocator, builds.len() + 1);
	foreach (build : builds) if (build.is_default) ordered.push(build);
	foreach (build : builds) if (!build.is_default) ordered.push(build);
	return ordered.array_view();
}

<*
 The names in `root` (none when it can't be listed), in reverse natural order. A stable sort, as Zig's
 std.mem.sort: names equal in natural order ("v01", "v1") keep the order the folder listed them in.
*>
fn String[] sorted_folder_names_newest_first(Allocator allocator, String root) @local
{
	String[]? names = fs::list_dir(allocator, root);
	if (catch names) return {};
	for (sz i = 1; i < names.len; i++)
	{
		String name = names[i];
		sz j = i;
		while (j > 0 && natural_less(names[j - 1], name))
		{
			names[j] = names[j - 1];
			j--;
		}
		names[j] = name;
	}
	return names;
}

<* Adds `build` unless its folder is already listed or isn't a game folder. Zig: `addBuild`. *>
fn void add_build(Allocator allocator, List{GameBuild}* builds, GameBuild build) @local
{
	String key = fs::absolute(allocator, build.folder) ?? build.folder;
	foreach (listed : *builds)
	{
		String other = fs::absolute(allocator, listed.folder) ?? listed.folder;
		if (fs::same_path(key, other)) return;
	}
	if (is_game_folder(build.folder)) builds.push(build);
}

<* The .nup the launcher was given (its settings.json), if that file still exists, else "". Zig: `launcherNup`. *>
fn String launcher_nup(Allocator allocator, ProgramEnvironment* environment)
{
	foreach (launcher_dir : launcher_dirs(allocator, environment))
	{
		if (try settings_json = read_json(allocator, fs::join(allocator, launcher_dir, "settings.json")))
		{
			if (settings_json.kind == OBJECT)
			{
				if (try nup = json_string(settings_json.object, "nup"))
				{
					if (fs::is_file(nup)) return nup;
				}
			}
		}
	}
	foreach (build : find_builds(allocator, environment))
	{
		if (build.nup.len > 0 && fs::is_file(build.nup)) return build.nup;
	}
	return "";
}

<* The version in a game folder's longshot_version.txt ("v3.0.0-rc.4"), or "". Zig: `gameVersion`. *>
fn String game_version(Allocator allocator, String folder)
{
	String path = fs::join(allocator, folder, "longshot_version.txt");
	char[]? data = fs::read_all(allocator, path);
	if (catch data) return "";
	String text = (String)data;
	sz line_start = 0;
	while (true)
	{
		sz line_end = text.len;
		if (try newline = text[line_start..].index_of_char('\n')) line_end = line_start + newline;
		String line = text[line_start:line_end - line_start];
		if (line.starts_with("version=")) return line["version=".len..].trim(" \t\r");
		if (line_end == text.len) return "";
		line_start = line_end + 1;
	}
}

<* "v3.0.0-rc.4" as numbers; a release sorts after its own release candidates. Zig: `VersionKey`. *>
struct VersionKey
{
	ulong major;
	ulong minor;
	ulong patch;
	bool release;
	String pre_name;
	ulong pre_number;
}

fn char ascii_lower(char c) @local @inline => (c >= 'A' && c <= 'Z') ? c + ('a' - 'A') : c;
fn bool is_ascii_letter(char c) @local @inline => (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
fn bool is_ascii_letter_or_digit(char c) @local @inline => is_ascii_letter(c) || is_ascii_digit(c);

<* -1, 0 or 1: `a` before, same as or after `b`, ignoring A-Z/a-z case (Zig: std.ascii.orderIgnoreCase). *>
fn int order_ignoring_case(String a, String b) @local
{
	sz shorter = min(a.len, b.len);
	for (sz i = 0; i < shorter; i++)
	{
		char a_lower = ascii_lower(a[i]);
		char b_lower = ascii_lower(b[i]);
		if (a_lower != b_lower) return a_lower < b_lower ? -1 : 1;
	}
	if (a.len == b.len) return 0;
	return a.len < b.len ? -1 : 1;
}

<* True when `self` is an older version than `other`. Zig: `VersionKey.less`. *>
fn bool VersionKey.less(self, VersionKey other)
{
	if (self.major != other.major) return self.major < other.major;
	if (self.minor != other.minor) return self.minor < other.minor;
	if (self.patch != other.patch) return self.patch < other.patch;
	if (self.release != other.release) return !self.release;
	int name_order = order_ignoring_case(self.pre_name, other.pre_name);
	if (name_order != 0) return name_order < 0;
	return self.pre_number < other.pre_number;
}

<* A run of digits as a ulong; NO_NEWER_BUILD (unreadable) when it overflows, as Zig's parseInt failing returned null. *>
fn ulong? version_number(String digits) @local
{
	ulong value = 0;
	foreach (c : digits)
	{
		ulong digit = (ulong)(c - '0');
		if (value > (ulong::max - digit) / 10) return NO_NEWER_BUILD~;
		value = value * 10 + digit;
	}
	return value;
}

<* The key of a version text; NO_NEWER_BUILD when it isn't "[v]N.N.N..." (Zig: `versionKey`, null). *>
fn VersionKey? version_key(String version)
{
	String rest = version;
	if (rest.len > 0 && rest[0] == 'v') rest = rest[1..];
	ulong[3] parts;
	for (sz i = 0; i < 3; i++)
	{
		sz end = 0;
		while (end < rest.len && is_ascii_digit(rest[end])) end++;
		if (end == 0) return NO_NEWER_BUILD~;
		parts[i] = version_number(rest[:end])!;
		rest = rest[end..];
		if (i < 2)
		{
			if (rest.len == 0 || rest[0] != '.') return NO_NEWER_BUILD~;
			rest = rest[1..];
		}
	}
	VersionKey key = { .major = parts[0], .minor = parts[1], .patch = parts[2], .release = true, .pre_name = "" };
	if (rest.len > 1 && rest[0] == '-' && is_ascii_letter(rest[1]))
	{
		sz end = 1;
		while (end < rest.len && is_ascii_letter(rest[end])) end++;
		key.release = false;
		key.pre_name = rest[1:end - 1];
		String number_text = rest[end..];
		if (number_text.len > 0 && number_text[0] == '.') number_text = number_text[1..];
		sz number_end = 0;
		while (number_end < number_text.len && is_ascii_digit(number_text[number_end])) number_end++;
		key.pre_number = number_end > 0 ? digits_value_or_zero(number_text[:number_end]) : 0;
	}
	return key;
}

<* True if `path` is a Longshot game folder's mods folder. Zig: `isModsFolder`. *>
fn bool is_mods_folder(String path) => @pool()
{
	if (path.len == 0) return false;
	String? absolute_path = fs::absolute(tmem, path);
	if (catch absolute_path) return false;
	return order_ignoring_case(fs::basename(absolute_path), "mods") == 0 && is_game_folder(fs::dirname(absolute_path));
}

<*
 The launcher's default build if `mods_folder` is the mods folder of an older Longshot version, else NO_NEWER_BUILD
 (Zig: `newerBuild`, null). The launcher puts each version in its own folder, so after a Longshot update the saved
 folder is stale. Allocated with `allocator`.
*>
fn GameBuild? newer_build(Allocator allocator, ProgramEnvironment* environment, String mods_folder)
{
	if (!is_mods_folder(mods_folder)) return NO_NEWER_BUILD~;
	GameBuild[] builds = find_builds(allocator, environment);
	if (builds.len == 0 || !builds[0].is_default) return NO_NEWER_BUILD~;
	GameBuild newest = builds[0];
	String? newest_mods = fs::absolute(allocator, newest.mods_folder(allocator));
	if (catch newest_mods) return NO_NEWER_BUILD~;
	String? given_mods = fs::absolute(allocator, mods_folder);
	if (catch given_mods) return NO_NEWER_BUILD~;
	if (fs::same_path(newest_mods, given_mods)) return NO_NEWER_BUILD~;
	VersionKey old_version = version_key(game_version(allocator, fs::dirname(given_mods)))!;
	VersionKey new_version = version_key(game_version(allocator, newest.folder))!;
	if (old_version.less(new_version)) return newest;
	return NO_NEWER_BUILD~;
}

// ---------------------------------------------------------------------------------------------------------------------
// Mod manifests (Longshot Nightly)
// ---------------------------------------------------------------------------------------------------------------------

// The manifest file of a Longshot Nightly mod (a "manifest mod"). Nightly builds from December 2026 no longer load a
// mod folder without one: a bare romfs folder is "an emulator's layout" that must be imported first
// (`Longshot.exe mod import <folder>`), and the game warns at each start, naming the folder (test report: a switched
// off test seed that was never played was named). Nightly builds from 2026-12-01 read mod.toml only and call a folder
// with just a mod.json "an older mod format" (its id unread, the mod off); a folder with both loads in either.
const String MOD_MANIFEST_FILE = "mod.toml";
// The manifest of the Nightly builds before 2026-12-01, still written beside mod.toml for players on them.
const String LEGACY_MOD_MANIFEST_FILE = "mod.json";
// Both manifests a mod folder of ours may hold (a folder holding nothing else is empty: mod_manager removes it).
const String[] MOD_MANIFEST_FILES = { MOD_MANIFEST_FILE, LEGACY_MOD_MANIFEST_FILE };

// The longest half of a mod id (owner/name) Longshot accepts (`Longshot.exe mod schema`: "id").
const sz MAX_MOD_ID_HALF_LEN @local = 64;

<*
 The mod id Longshot's own import gives the folder `mod_name`: "local/" and the name in lower case (Zig: `modIdOf`).
 Longshot's schema allows only a-z, 0-9 and single ".", "_" or "-" between them in each half, so any other character
 (a space, the brackets of "<name> (Mod Manager)") becomes "-", runs of them become one, and none starts or ends it.
 Allocated with `allocator`.
*>
fn String mod_id_of(Allocator allocator, String mod_name) => @pool()
{
	DString id_name;
	id_name.tinit(MAX_MOD_ID_HALF_LEN);
	foreach (c : mod_name)
	{
		char lower = ascii_lower(c);
		bool is_name_char = is_ascii_letter_or_digit(lower);
		bool is_separator = lower == '.' || lower == '_' || lower == '-';
		if (is_name_char)
		{
			if (id_name.len() == MAX_MOD_ID_HALF_LEN) break;
			id_name.append_char(lower);
			continue;
		}
		// a separator (or a character Longshot doesn't allow, as "-") only between two name characters
		bool last_is_separator = id_name.len() == 0 || !is_ascii_letter_or_digit(id_name[id_name.len() - 1]);
		if (last_is_separator || id_name.len() + 1 >= MAX_MOD_ID_HALF_LEN) continue;
		id_name.append_char(is_separator ? lower : '-');
	}
	while (id_name.len() > 0 && !is_ascii_letter_or_digit(id_name[id_name.len() - 1])) id_name.chop(id_name.len() - 1);
	if (id_name.len() == 0) id_name.append("mod");
	return string::format(allocator, "local/%s", id_name.str_view());
}

<*
 The mod.toml Longshot's own import writes, line for line (read from the strings of Longshot.exe, Nightly
 2026-12-01): its schema line, "id" (mod_id_of), "name" the folder's name, "version" 1.0.0, and, for a mod with an
 exefs folder (`patches_game_code`: a game code patch, as Bunny Hood Speed Multiplier's), permissions = ["exefs"],
 which the player accepts once in Longshot's window. Zig: `modManifestToml`. Allocated with `allocator`.
*>
fn String mod_manifest_toml(Allocator allocator, String mod_name, bool patches_game_code) => @pool()
{
	DString text;
	text.tinit(256);
	text.append("#:schema https://longshot.magicbean.dev/schemas/mod.schema.json\n");
	text.append("id = ");
	append_json_string(&text, mod_id_of(tmem, mod_name));
	text.append("\nname = ");
	append_json_string(&text, mod_name);
	text.append("\nversion = \"1.0.0\"\n");
	if (patches_game_code) text.append("permissions = [\"exefs\"]\n");
	return text.copy_str(allocator);
}

<*
 The mod.json of the Nightly builds before 2026-12-01, as their import wrote it: the same id, name and version
 (Zig: `legacyModManifestText`, Stringify of { id, name, version } with indent_2). Allocated with `allocator`.
*>
fn String legacy_mod_manifest_text(Allocator allocator, String mod_name) => @pool()
{
	JsonValue manifest = json_empty_object(tmem);
	manifest.object.put("id", json_text(mod_id_of(tmem, mod_name)));
	manifest.object.put("name", json_text(mod_name));
	manifest.object.put("version", json_text("1.0.0"));
	return json_indented_text(allocator, manifest);
}

<*
 Writes mod.toml and mod.json into mod folder `mod_folder` (named `mod_name`, without a switched-off "_"), each
 unless it has one already: one Longshot wrote is left as it is. Call it after the mod's files are written: an exefs
 folder in it makes the manifest ask for the exefs permission. Zig: `writeModManifestIfMissing`.
*>
fn void? write_mod_manifest_if_missing(String mod_folder, String mod_name) => @pool()
{
	bool patches_game_code = fs::is_dir(fs::join(tmem, mod_folder, "exefs"));

	String toml_path = fs::join(tmem, mod_folder, MOD_MANIFEST_FILE);
	if (!fs::exists(toml_path)) fs::write_all(toml_path, mod_manifest_toml(tmem, mod_name, patches_game_code))!;
	String json_path = fs::join(tmem, mod_folder, LEGACY_MOD_MANIFEST_FILE);
	if (!fs::exists(json_path)) fs::write_all(json_path, legacy_mod_manifest_text(tmem, mod_name))!;
}

// The list of a Nightly profile's mods and their switches (Longshot.exe mod: "enable <id> | disable <id>: a mod of the
// profile switched on or off (profile.json, in place)").
const String NIGHTLY_PROFILE_FILE @local = "profile.json";

<*
 Switches mod folder `mod_folder_name` (in `profile_folder`'s mods folder, with the id `mod_id`) on in the Nightly
 profile's profile.json, as `Longshot.exe mod enable` does: its entry in "mods" ({"id", "path": "mods/<folder>",
 "on"}) gets "on": true, or is added. Why: Nightly builds from 2026-12-01 keep the switches there, and a mod they
 haven't seen starts off, so a new seed would not load (checked with Longshot.exe mod installed). Every other field
 of the file is kept. False when the file can't be read as a profile (nothing is written then); a failed write is
 its fs fault. Zig: `switchModOnInProfile`.
*>
fn bool? switch_mod_on_in_profile(String profile_folder, String mod_folder_name, String mod_id) => @pool()
{
	String profile_path = fs::join(tmem, profile_folder, NIGHTLY_PROFILE_FILE);
	JsonValue? root = read_json(tmem, profile_path);
	if (catch root) return false;
	if (root.kind != OBJECT) return false;
	String mod_path = string::tformat("mods/%s", mod_folder_name);

	if (!@ok(root.object.get("mods"))) root.object.put("mods", json_empty_array(tmem));
	JsonValue* mods_value = root.object.get_ref("mods")!!;
	if (mods_value.kind != ARRAY) return false;

	bool entry_found = false;
	foreach (&entry : mods_value.array.items)
	{
		if (entry.kind != OBJECT) continue;
		String entry_path = json_string(entry.object, "path") ?? "";
		String entry_id = json_string(entry.object, "id") ?? "";
		bool is_this_mod = entry_path == mod_path || order_ignoring_case(entry_id, mod_id) == 0;
		if (!is_this_mod) continue;
		if (entry_found)
		{
			// a second entry of the same mod (an older id spelling Longshot kept): off, so only one counts
			entry.object.put("on", json_bool(false));
			continue;
		}
		entry_found = true;
		entry.object.put("id", json_text(mod_id));
		entry.object.put("path", json_text(mod_path));
		entry.object.put("on", json_bool(true));
	}
	if (!entry_found)
	{
		JsonValue new_entry = json_empty_object(tmem);
		new_entry.object.put("id", json_text(mod_id));
		new_entry.object.put("path", json_text(mod_path));
		new_entry.object.put("on", json_bool(true));
		mods_value.array.push(new_entry);
	}
	fs::write_all(profile_path, json_indented_text(tmem, root))!;
	return true;
}

<*
 Takes mod folder `mod_folder_name` (with the id `mod_id`) out of the Nightly profile's profile.json mod list, as
 Longshot's own Mods tab does when a mod is removed: every entry in "mods" whose path is "mods/<folder>" or whose id
 is `mod_id` goes. Written in C3 (0.9.0) for removing a seed safely (saves::remove_seed). Every other field and
 entry is kept. True when an entry was taken out; false when the file can't be read as a profile or has no such
 entry (nothing is written then); a failed write is its fs fault.
*>
fn bool? remove_mod_from_profile(String profile_folder, String mod_folder_name, String mod_id) => @pool()
{
	String profile_path = fs::join(tmem, profile_folder, NIGHTLY_PROFILE_FILE);
	JsonValue? root = read_json(tmem, profile_path);
	if (catch root) return false;
	if (root.kind != OBJECT) return false;
	JsonValue*? mods_value = root.object.get_ref("mods");
	if (catch mods_value) return false;
	if (mods_value.kind != ARRAY) return false;
	String mod_path = string::tformat("mods/%s", mod_folder_name);
	bool removed_any = false;
	for (sz index = mods_value.array.items.len() - 1; index >= 0; index--)
	{
		JsonValue entry = mods_value.array.items[index];
		if (entry.kind != OBJECT) continue;
		String entry_path = json_string(entry.object, "path") ?? "";
		String entry_id = json_string(entry.object, "id") ?? "";
		if (entry_path != mod_path && order_ignoring_case(entry_id, mod_id) != 0) continue;
		mods_value.array.items.remove_at(index);
		removed_any = true;
	}
	if (!removed_any) return false;
	fs::write_all(profile_path, json_indented_text(tmem, root))!;
	return true;
}

// ---------------------------------------------------------------------------------------------------------------------
// Switching seeds and finding clashing mods
// ---------------------------------------------------------------------------------------------------------------------

<* A seed folder renamed to switch it off (Zig: `Renamed{old, new}`). *>
struct RenamedSeed
{
	String old_name;
	String new_name;
}

<*
 Renames every other randomizer seed in `mods_dir` to _<name>, so Longshot loads only `keep` (Zig:
 `switchOffOtherSeeds`). A seed that can't be renamed (the game has it open) is left as it is. Allocated with
 `allocator`.
*>
fn RenamedSeed[] switch_off_other_seeds(Allocator allocator, String mods_dir, String keep)
{
	List{RenamedSeed} renamed;
	renamed.init(allocator, 4);
	String[]? names = fs::list_dir_sorted(allocator, mods_dir);
	if (catch names) return renamed.array_view();
	foreach (name : names)
	{
		if (name == keep || !is_seed_name(name)) continue;
		String from = fs::join(allocator, mods_dir, name);
		if (!fs::is_dir(from)) continue;
		String new_name = string::format(allocator, "_%s", name);
		for (usz number = 2; fs::exists(fs::join(allocator, mods_dir, new_name)); number++)
		{
			new_name = string::format(allocator, "_%s (%d)", name, number);
		}
		// e.g. the game is running and has it open: left as it is
		if (catch fs::rename(from, fs::join(allocator, mods_dir, new_name))) continue;
		renamed.push({ .old_name = name, .new_name = new_name });
	}
	return renamed.array_view();
}

<* Other randomizer seeds still switched on in `mods_dir` (renaming them failed). Zig: `activeSeeds`. *>
fn String[] active_seeds(Allocator allocator, String mods_dir, String keep)
{
	List{String} active;
	active.init(allocator, 4);
	String[]? names = fs::list_dir(allocator, mods_dir);
	if (catch names) return active.array_view();
	foreach (name : names)
	{
		if (!is_seed_name(name) || name == keep) continue;
		if (fs::is_dir(fs::join(allocator, mods_dir, name))) active.push(name);
	}
	return active.array_view();
}

<*
 Another mod switched on in the mods folder that replaces some of a seed's game files (a texture, model or text mod).
 Longshot loads both, and for a file in both only one copy is used, so the seed may not work as made. Zig: `ModClash`.
*>
struct ModClash
{
	// the mod's folder name (Zig: `mod`)
	String mod_folder_name;
	// how many of the seed's files the mod has too
	usz shared_files;
	// one of them is a message archive (romfs/Mals): the seed's new texts (item names, hints) can go missing, and the
	// game shows "MsgNotFound" and softlocks in an item window without text (test report, 0.8.4: LinkleConversion)
	bool replaces_texts;
}

const String ROMFS_FOLDER @local = "romfs";
const String MESSAGE_FOLDER @local = "Mals/";

<* Every file under `root`/`relative` (paths relative to `root`, "/" between folders) added to `files`. *>
fn void collect_files(Allocator allocator, String root, String relative, List{String}* files) @local
{
	String folder = relative.len == 0 ? root : fs::join(allocator, root, relative);
	String[]? names = fs::list_dir(allocator, folder);
	if (catch names) return;
	foreach (name : names)
	{
		String child_relative = relative.len == 0 ? name.copy(allocator) : string::format(allocator, "%s/%s", relative, name);
		if (fs::is_dir(fs::join(allocator, root, child_relative)))
		{
			collect_files(allocator, root, child_relative, files);
		}
		else
		{
			files.push(child_relative);
		}
	}
}

<*
 The other mods switched on in `mods_dir` (not randomizer seeds) that replace some of seed `seed`'s romfs files, in
 name order. Nothing is changed: they are the player's own mods. Zig: `modsReplacingSeedFiles`. Allocated with
 `allocator`.
*>
fn ModClash[] mods_replacing_seed_files(Allocator allocator, String mods_dir, String seed)
{
	List{ModClash} clashes;
	clashes.init(allocator, 4);
	List{String} seed_files;
	seed_files.init(allocator, 64);
	collect_files(allocator, fs::join(allocator, mods_dir, seed, ROMFS_FOLDER), "", &seed_files);
	if (seed_files.len() == 0) return clashes.array_view();
	HashSet{String} seed_file_set;
	seed_file_set.init(allocator, seed_files.len() * 2);
	foreach (file : seed_files) seed_file_set.add(file);

	String[]? names = fs::list_dir_sorted(allocator, mods_dir);
	if (catch names) return clashes.array_view();
	foreach (name : names)
	{
		if (name == seed || is_seed_name(name) || is_switched_off(name)) continue;
		String mod_romfs = fs::join(allocator, mods_dir, name, ROMFS_FOLDER);
		if (!fs::is_dir(mod_romfs)) continue;
		List{String} mod_files;
		mod_files.init(allocator, 64);
		collect_files(allocator, mod_romfs, "", &mod_files);
		ModClash clash = { .mod_folder_name = name };
		foreach (file : mod_files)
		{
			if (!seed_file_set.contains(file)) continue;
			clash.shared_files++;
			if (file.starts_with(MESSAGE_FOLDER)) clash.replaces_texts = true;
		}
		if (clash.shared_files > 0) clashes.push(clash);
	}
	return clashes.array_view();
}

// ---------------------------------------------------------------------------------------------------------------------
// Longshot Nightly: which version a profile plays

<*
 The id of the Nightly version profile `profile_folder` (<data>/profiles/<id>) plays: its profile.json "version",
 or, when that has none, the launcher's default version, "default" in its library.json (<data>/launcher/library.json,
 or <data>/library.json where the data folder is the launcher's own). The Linux launcher seen in December 2026
 (nightly-1747, a profile made in its window) writes no "version" into profile.json: such a profile plays the
 default version. "" when neither names one. In `allocator`.
*>
fn String nightly_profile_version_id(Allocator allocator, String profile_folder)
{
	if (try profile = read_json(allocator, fs::join(allocator, profile_folder, "profile.json")))
	{
		if (profile.kind == OBJECT)
		{
			String version_id = json_string(profile.object, "version") ?? "";
			if (version_id.len > 0) return version_id;
		}
	}
	String data_folder = fs::dirname(fs::dirname(profile_folder));
	String[2] library_files = {
		fs::join(allocator, data_folder, "launcher", "library.json"),
		fs::join(allocator, data_folder, "library.json"),
	};
	foreach (library_file : library_files)
	{
		JsonValue? library = read_json(allocator, library_file);
		if (catch library) continue;
		if (library.kind != OBJECT) continue;
		String version_id = json_string(library.object, "default") ?? "";
		if (version_id.len > 0) return version_id;
	}
	return "";
}
