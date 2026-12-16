// The Mod Manager's records on disk, next to the program (Zig: src/core/mod_manager/manifest.zig):
//
//   mods/
//     backups/<mod id>/
//       manifest.json        the mod: its name, the archive it came from, its game files (with a digest each)
//       source/<archive>     the archive as it was installed, unchanged
//       data/romfs/...       the mod's game files, unpacked from the archive (never changed afterwards)
//       data/port/...        an HSML code mod's files instead, by their path in the port's folder
//     cache/diff_index.bin   what each mod file changes (diff_index.c3)
//     merged/<path hash>/    merged files, made from several mods (manager)
//     system_manifest.json   which mods are on, their priority, the player's conflict choices and what was deployed
//
// The model types own their texts as `DString`s (each made with the allocator given to `init`/`parse`, freed by
// `free()`); the JSON documents (manifest_json.c3) are the boundary to the files. Both files are written and read
// byte for byte as the Zig program does, so either program reads what the other wrote.
module goggles::core::mod_manager::manifest;
import std::collections::list;
import goggles::core::hash;
import goggles::core::mod_manager::diff_engine;

const String MODS_FOLDER_NAME = "mods";
const String BACKUPS_FOLDER_NAME = "backups";
const String CACHE_FOLDER_NAME = "cache";
const String MERGED_FOLDER_NAME = "merged";
const String SYSTEM_MANIFEST_NAME = "system_manifest.json";
const String MOD_MANIFEST_NAME = "manifest.json";
const String MOD_DATA_FOLDER_NAME = "data";
const String MOD_SOURCE_FOLDER_NAME = "source";
const String DIFF_INDEX_NAME = "diff_index.bin";
const String ROMFS_FOLDER_NAME = "romfs";

<* The format of system_manifest.json and manifest.json (a newer program may add fields; an older one ignores them). *>
const uint MANIFEST_FORMAT = 1;

<* A manifest isn't valid JSON, misses a field, or has a value of the wrong kind (Zig: error.InvalidManifest). *>
excuse INVALID_MANIFEST;

<*
 Whether a mod is used (`HAS_UNRESOLVED_CONFLICT`: switched on, but it shares bytes of a file with another mod
 switched on and the player hasn't chosen which one wins yet).
*>
enum ModState : char
{
	DISABLED,
	ENABLED,
	HAS_UNRESOLVED_CONFLICT,
}

<* A mod's id: its folder name in mods/backups (lower-case letters, digits and "-"). *>
struct ModId
{
	DString id;
}

<* What one mod file changes compared with the game's own file. *>
struct ModDiff
{
	<* romfs-relative, "/" between folders ("Model/Link.bfres.zs") *>
	DString relative_path;
	<* BLAKE3 of the mod's file as stored (compressed when it is a .zs) *>
	char[32] content_digest;
	MutationKind kind;
	<* sorted byte ranges of the decompressed file (only for `BYTE_RANGES`) *>
	List{OffsetRange} mutated_ranges;
	<* whether the diff is known (false until it was computed against the game) *>
	bool is_evaluated;
}

fn void ModDiff.free(&self)
{
	self.relative_path.free();
	self.mutated_ranges.free();
}

<* Where a mod's files come from. The names are written in manifest.json ("archive", "seed", "code"). *>
enum ModKind : char (String json_name)
{
	<* installed from an archive: its files are kept in backups/<id>/data/romfs *>
	ARCHIVE { "archive" },
	<*
	 a randomizer seed the generator made: its files stay in the seed's own folder in the mods folder (linked, not
	 copied); backups/<id> holds only its manifest and, while other mods are merged into some of its files, the
	 seed's own versions of those files (originals/romfs)
	*>
	SEED { "seed" },
	<*
	 an HSML code mod, or HSML itself (archive's HSML layout): installed from an archive, its files kept in
	 backups/<id>/data/port by their path in the port's root folder ("mods/<Name>/hsml/<mod>.dll"). They go into
	 the game program's folder, not the mods folder, and aren't game files: never diffed or merged
	*>
	CODE { "code" },
}

<* One installed mod. *>
struct ModManifest
{
	ModId id;
	DString display_name;
	<* the name the player gave it in the window (empty: none); the id and the folders keep the original name *>
	DString custom_name;
	DString version;
	<* the archive's file name (kept in backups/<id>/source) *>
	DString source_archive;
	ModKind kind;
	<*
	 a seed: its name ("GoT_ABC", or a legacy "GogglesOfTruth_ABC") and where its folder is (as last seen: the window follows it when it is
	 switched on, off "_GoT_ABC", or moved aside by an emulator target); empty while it isn't known
	*>
	DString seed_name;
	DString linked_folder;
	<*
	 the folder its files go into in the game's mods folder: the mod's name when it was installed (the name typed in
	 the install chooser, or the archive's), made safe for a folder name (manager's deploy folder name); empty for a
	 mod installed before 0.8.7 until the manager gives it one. A rename in the window keeps it.
	*>
	DString deploy_folder;
	ModState state;
	<* larger wins when two mods change the same bytes and the player hasn't chosen; new mods go on top *>
	uint priority;
	List{ModDiff} diffs;
}

<*
 A new mod record: the id and name given, version "1.0.0", kind ARCHIVE, DISABLED, priority 0, no files. Every text
 is made with `allocator` (Zig: ModManifest.init).
*>
fn void ModManifest.init(&self, Allocator allocator, String id, String display_name)
{
	*self = {
		.id = { .id = dstring::new(allocator, id) },
		.display_name = dstring::new(allocator, display_name),
		.custom_name = dstring::new(allocator),
		.version = dstring::new(allocator, "1.0.0"),
		.source_archive = dstring::new(allocator),
		.kind = ARCHIVE,
		.seed_name = dstring::new(allocator),
		.linked_folder = dstring::new(allocator),
		.deploy_folder = dstring::new(allocator),
		.state = DISABLED,
		.priority = 0,
	};
	self.diffs.init(allocator, 0);
}

fn void ModManifest.free(&self)
{
	self.id.id.free();
	self.display_name.free();
	self.custom_name.free();
	self.version.free();
	self.source_archive.free();
	self.seed_name.free();
	self.linked_folder.free();
	self.deploy_folder.free();
	foreach (&diff : self.diffs) diff.free();
	self.diffs.free();
}

fn String ModManifest.id_text(&self) => self.id.id.str_view();

<* The name the window shows: the player's, or the mod's own. *>
fn String ModManifest.shown_name(&self)
{
	return self.custom_name.len() > 0 ? self.custom_name.str_view() : self.display_name.str_view();
}

fn bool ModManifest.is_seed(&self) => self.kind == SEED;

<* An HSML code mod (or HSML itself): its files go into the port's folder. *>
fn bool ModManifest.is_code_mod(&self) => self.kind == CODE;

fn bool ModManifest.is_switched_on(&self) => self.state != DISABLED;

<* The mod's record for the file at `relative_path`, or null (Zig: `?*ModDiff`). *>
fn ModDiff* ModManifest.find_diff(&self, String relative_path)
{
	foreach (&diff : self.diffs)
	{
		if (diff.relative_path.str_view() == relative_path) return diff;
	}
	return null;
}

<* The player's choice for two mods that change the same bytes of one file. *>
struct ConflictResolution
{
	DString relative_path;
	DString winner_mod_id;
	DString loser_mod_id;
}

fn void ConflictResolution.free(&self)
{
	self.relative_path.free();
	self.winner_mod_id.free();
	self.loser_mod_id.free();
}

<* True when this is the choice for `relative_path` between mods `first` and `second` (either order). *>
fn bool ConflictResolution.decides(&self, String relative_path, String first, String second)
{
	if (self.relative_path.str_view() != relative_path) return false;
	String winner = self.winner_mod_id.str_view();
	String loser = self.loser_mod_id.str_view();
	return (winner == first && loser == second) || (winner == second && loser == first);
}

<*
 The record path of a file the manager merged into a seed's own folder: "seed:<seed id>/<romfs path>" (the seed's
 folder can move when it is switched on or off, so it is found again from the seed). Removing such a file means
 putting the seed's own version back (backups/<seed id>/originals/romfs), never deleting it.
*>
const String SEED_OVERLAY_PREFIX = "seed:";

<*
 The record path of a code mod's file put into a port's folder: "port:<port folder>|<path in it>" ("|" can't be in a
 Windows path, and the port folder must be known to tidy up its emptied folders). The port folder is absolute.
*>
const String PORT_FILE_PREFIX = "port:";
const char PORT_FILE_SEPARATOR = '|';

<* backups/<id>/data/port: where a code mod's files are kept (`ModKind.CODE`). *>
const String PORT_FOLDER_NAME = "port";

<*
 One file the manager put into the mods folder: its path inside the mods folder (or a seed overlay, see
 `SEED_OVERLAY_PREFIX`) and the digest of what it was made from.
*>
struct DeployedFile
{
	DString path_in_mods_folder;
	char[32] content_digest;
	<*
	 a seed overlay: BLAKE3 of the bytes written, to tell whether the generator wrote the seed again since (zeros for
	 other files; C3 has no field defaults, but a designated initializer leaves it zero as Zig's `@splat(0)` did)
	*>
	char[32] written_digest;
}

fn void DeployedFile.free(&self)
{
	self.path_in_mods_folder.free();
}

<* What the last deploy put where. Only these files are ever removed by the manager. *>
struct DeploymentRecord
{
	DString mods_folder;
	List{DeployedFile} files;
}

fn void DeploymentRecord.free(&self)
{
	self.mods_folder.free();
	foreach (&file : self.files) file.free();
	self.files.free();
}

// ------------------------------------------------------------------------------------------ hex digests

fn char[64] digest_hex(char[32] digest) @private => hash::hex_lower(digest);

<*
 The digest a 64-character hex text spells (either case), else all zeros (Zig: `std.fmt.hexToBytes`, any failure
 giving zeros).
*>
fn char[32] digest_from_hex(String text) @private
{
	char[32] digest;
	if (text.len != 64) return digest;
	for (sz i = 0; i < 32; i++)
	{
		int high = hex_digit_value(text[2 * i]);
		int low = hex_digit_value(text[2 * i + 1]);
		if (high < 0 || low < 0) return {};
		digest[i] = (char)(high << 4 | low);
	}
	return digest;
}

fn bool is_all_zero(char[32] digest) @private
{
	foreach (byte : digest) if (byte != 0) return false;
	return true;
}

// ------------------------------------------------------------------------------------------ manifest.json

<*
 The mod manifest's JSON text, allocated with `allocator` (free with `.free(allocator)`). The fields, in this order:
 format, id, display_name, version, source_archive, custom_name, kind, seed_name, linked_folder, deploy_folder and
 files (each `{"path", "digest"}`), indented by two spaces (Zig: Stringify of ModManifestDocument, indent_2).
*>
fn String mod_manifest_json(Allocator allocator, ModManifest* manifest) => @pool()
{
	DString out;
	out.tinit(512);
	JsonDocumentWriter writer = { .out = &out };
	writer.begin_container('{');
	writer.unsigned_field("format", MANIFEST_FORMAT);
	writer.text_field("id", manifest.id_text());
	writer.text_field("display_name", manifest.display_name.str_view());
	writer.text_field("version", manifest.version.str_view());
	writer.text_field("source_archive", manifest.source_archive.str_view());
	writer.text_field("custom_name", manifest.custom_name.str_view());
	writer.text_field("kind", manifest.kind.json_name);
	writer.text_field("seed_name", manifest.seed_name.str_view());
	writer.text_field("linked_folder", manifest.linked_folder.str_view());
	writer.text_field("deploy_folder", manifest.deploy_folder.str_view());
	writer.field_name("files");
	writer.begin_container('[');
	foreach (&diff : manifest.diffs)
	{
		writer.begin_item();
		writer.begin_container('{');
		char[64] digest_text = digest_hex(diff.content_digest);
		writer.text_field("path", diff.relative_path.str_view());
		writer.text_field("digest", (String)&digest_text);
		writer.end_container('}', true);
	}
	writer.end_container(']', manifest.diffs.len() > 0);
	writer.end_container('}', true);
	return out.copy_str(allocator);
}

<*
 Reads a mod's manifest.json (Zig: parseModManifest). Its diffs are listed (path and digest) but not evaluated yet:
 the diff index fills those in (a code mod's files are NEW_ASSET and evaluated: nothing to compare with the game).
 INVALID_MANIFEST when the text isn't a manifest. The result's texts are made with `allocator` (not `tmem`: this
 uses its own `@pool`); free it with `free()`.
*>
fn ModManifest? parse_mod_manifest(Allocator allocator, String json_text) => @pool()
{
	JsonDocumentReader reader = { .text = json_text };
	ModManifestDocument document = reader.read_mod_manifest_document()!;
	reader.expect_end_of_document()!;

	ModManifest manifest;
	manifest.init(allocator, document.id, document.display_name);
	manifest.version.clear();
	manifest.version.append(document.version);
	manifest.source_archive.append(document.source_archive);
	manifest.custom_name.append(document.custom_name);
	manifest.kind = ARCHIVE;
	foreach (kind : ModKind::values)
	{
		if (kind.json_name == document.kind) manifest.kind = kind;
	}
	manifest.seed_name.append(document.seed_name);
	manifest.linked_folder.append(document.linked_folder);
	manifest.deploy_folder.append(document.deploy_folder);
	foreach (file : document.files)
	{
		List{OffsetRange} no_ranges;
		no_ranges.init(allocator, 0);
		manifest.diffs.push({
			.relative_path = dstring::new(allocator, file.path),
			.content_digest = digest_from_hex(file.digest),
			// a code mod's files aren't game files: nothing to compare with the game
			.kind = manifest.kind == CODE ? NEW_ASSET : WHOLE_FILE,
			.mutated_ranges = no_ranges,
			.is_evaluated = manifest.kind == CODE,
		});
	}
	return manifest;
}

// The JSON documents as read (Zig's `*Document` structs). Texts are in tmem, valid inside the caller's @pool.

struct DiffDocument @private
{
	String path;
	String digest;
}

struct ModManifestDocument @private
{
	String id;
	String display_name;
	String version;
	String source_archive;
	String custom_name;
	String kind;
	String seed_name;
	String linked_folder;
	String deploy_folder;
	DiffDocument[] files;
}

fn DiffDocument? JsonDocumentReader.read_diff_document(&self)
{
	DiffDocument document;
	bool seen_path;
	bool seen_digest;
	self.expect_char('{')!;
	bool is_first_field = true;
	String field_name;
	while (self.next_field(&is_first_field, &field_name)!)
	{
		switch (field_name)
		{
			case "path":
				mark_field_seen(&seen_path)!;
				document.path = self.read_text()!;
			case "digest":
				mark_field_seen(&seen_digest)!;
				document.digest = self.read_text()!;
			default:
				self.skip_value()!;
		}
	}
	// no default values: both must be there
	if (!seen_path || !seen_digest) return INVALID_MANIFEST~;
	return document;
}

fn ModManifestDocument? JsonDocumentReader.read_mod_manifest_document(&self)
{
	// the defaults of the Zig document's fields
	ModManifestDocument document = {
		.version = "1.0.0",
		.source_archive = "",
		.custom_name = "",
		.kind = "archive",
		.seed_name = "",
		.linked_folder = "",
		.deploy_folder = "",
		.files = {},
	};
	bool seen_format, seen_id, seen_display_name, seen_version, seen_source_archive, seen_custom_name, seen_kind,
		seen_seed_name, seen_linked_folder, seen_deploy_folder, seen_files;
	self.expect_char('{')!;
	bool is_first_field = true;
	String field_name;
	while (self.next_field(&is_first_field, &field_name)!)
	{
		switch (field_name)
		{
			case "format":
				mark_field_seen(&seen_format)!;
				// read (it must be a u32) but not used
				(void)self.read_unsigned(uint::max)!;
			case "id":
				mark_field_seen(&seen_id)!;
				document.id = self.read_text()!;
			case "display_name":
				mark_field_seen(&seen_display_name)!;
				document.display_name = self.read_text()!;
			case "version":
				mark_field_seen(&seen_version)!;
				document.version = self.read_text()!;
			case "source_archive":
				mark_field_seen(&seen_source_archive)!;
				document.source_archive = self.read_text()!;
			case "custom_name":
				mark_field_seen(&seen_custom_name)!;
				document.custom_name = self.read_text()!;
			case "kind":
				mark_field_seen(&seen_kind)!;
				document.kind = self.read_text()!;
			case "seed_name":
				mark_field_seen(&seen_seed_name)!;
				document.seed_name = self.read_text()!;
			case "linked_folder":
				mark_field_seen(&seen_linked_folder)!;
				document.linked_folder = self.read_text()!;
			case "deploy_folder":
				mark_field_seen(&seen_deploy_folder)!;
				document.deploy_folder = self.read_text()!;
			case "files":
				mark_field_seen(&seen_files)!;
				List{DiffDocument} files;
				files.init(tmem, 0);
				self.expect_char('[')!;
				bool is_first_item = true;
				while (self.next_item(&is_first_item)!) files.push(self.read_diff_document()!);
				document.files = files.array_view();
			default:
				self.skip_value()!;
		}
	}
	// id and display_name have no default values
	if (!seen_id || !seen_display_name) return INVALID_MANIFEST~;
	return document;
}

// ------------------------------------------------------------------------------------------ system_manifest.json

<* One installed mod's place in system_manifest.json (the per-mod details are in backups/<id>/manifest.json). *>
struct InstalledModState
{
	DString mod_id;
	bool enabled;
	uint priority;
}

<* system_manifest.json in memory: the order and state of the mods, the player's choices and the last deploy. *>
struct SystemManifest
{
	<* installed mods by id *>
	List{InstalledModState} mod_states;
	List{ConflictResolution} conflict_resolutions;
	DeploymentRecord deployment;
}

<* No mods, no choices, nothing deployed (Zig: SystemManifest.initEmpty). *>
fn void SystemManifest.init(&self, Allocator allocator)
{
	*self = {};
	self.mod_states.init(allocator, 0);
	self.conflict_resolutions.init(allocator, 0);
	self.deployment.mods_folder = dstring::new(allocator);
	self.deployment.files.init(allocator, 0);
}

fn void SystemManifest.free(&self)
{
	foreach (&state : self.mod_states) state.mod_id.free();
	self.mod_states.free();
	foreach (&resolution : self.conflict_resolutions) resolution.free();
	self.conflict_resolutions.free();
	self.deployment.free();
}

<*
 Reads system_manifest.json (Zig: SystemManifest.parse). INVALID_MANIFEST when the text isn't one. The result's
 texts are made with `allocator` (not `tmem`: this uses its own `@pool`); free it with `free()`.
*>
fn SystemManifest? parse_system_manifest(Allocator allocator, String json_text) => @pool()
{
	JsonDocumentReader reader = { .text = json_text };
	SystemManifestDocument document = reader.read_system_manifest_document()!;
	reader.expect_end_of_document()!;

	SystemManifest system;
	system.init(allocator);
	foreach (mod_document : document.mods)
	{
		system.mod_states.push({
			.mod_id = dstring::new(allocator, mod_document.id),
			.enabled = mod_document.enabled,
			.priority = mod_document.priority,
		});
	}
	foreach (resolution_document : document.conflict_resolutions)
	{
		system.conflict_resolutions.push({
			.relative_path = dstring::new(allocator, resolution_document.file),
			.winner_mod_id = dstring::new(allocator, resolution_document.winner),
			.loser_mod_id = dstring::new(allocator, resolution_document.loser),
		});
	}
	system.deployment.mods_folder.append(document.deployment.mods_folder);
	foreach (file_document : document.deployment.files)
	{
		system.deployment.files.push({
			.path_in_mods_folder = dstring::new(allocator, file_document.path),
			.content_digest = digest_from_hex(file_document.digest),
			.written_digest = digest_from_hex(file_document.written),
		});
	}
	return system;
}

<*
 system_manifest.json's text, allocated with `allocator` (free with `.free(allocator)`): format, mods (each
 `{"id", "enabled", "priority"}`), conflict_resolutions (each `{"file", "winner", "loser"}`) and deployment
 (`{"mods_folder", "files"}`, each file `{"path", "digest", "written"}`, "written" "" for a zero digest), indented
 by two spaces (Zig: SystemManifest.toJson).
*>
fn String SystemManifest.to_json(&self, Allocator allocator) => @pool()
{
	DString out;
	out.tinit(512);
	JsonDocumentWriter writer = { .out = &out };
	writer.begin_container('{');
	writer.unsigned_field("format", MANIFEST_FORMAT);

	writer.field_name("mods");
	writer.begin_container('[');
	foreach (&state : self.mod_states)
	{
		writer.begin_item();
		writer.begin_container('{');
		writer.text_field("id", state.mod_id.str_view());
		writer.bool_field("enabled", state.enabled);
		writer.unsigned_field("priority", state.priority);
		writer.end_container('}', true);
	}
	writer.end_container(']', self.mod_states.len() > 0);

	writer.field_name("conflict_resolutions");
	writer.begin_container('[');
	foreach (&resolution : self.conflict_resolutions)
	{
		writer.begin_item();
		writer.begin_container('{');
		writer.text_field("file", resolution.relative_path.str_view());
		writer.text_field("winner", resolution.winner_mod_id.str_view());
		writer.text_field("loser", resolution.loser_mod_id.str_view());
		writer.end_container('}', true);
	}
	writer.end_container(']', self.conflict_resolutions.len() > 0);

	writer.field_name("deployment");
	writer.begin_container('{');
	writer.text_field("mods_folder", self.deployment.mods_folder.str_view());
	writer.field_name("files");
	writer.begin_container('[');
	foreach (&file : self.deployment.files)
	{
		writer.begin_item();
		writer.begin_container('{');
		char[64] digest_text = digest_hex(file.content_digest);
		char[64] written_text = digest_hex(file.written_digest);
		writer.text_field("path", file.path_in_mods_folder.str_view());
		writer.text_field("digest", (String)&digest_text);
		writer.text_field("written", is_all_zero(file.written_digest) ? "" : (String)&written_text);
		writer.end_container('}', true);
	}
	writer.end_container(']', self.deployment.files.len() > 0);
	writer.end_container('}', true);

	writer.end_container('}', true);
	return out.copy_str(allocator);
}

<* The state of the mod `mod_id`, or null. *>
fn InstalledModState* SystemManifest.find_mod_state(&self, String mod_id)
{
	foreach (&state : self.mod_states)
	{
		if (state.mod_id.str_view() == mod_id) return state;
	}
	return null;
}

<*
 The winner the player chose for `relative_path` between `first` and `second` (a view of the record's text), or
 NO_CHOICE (Zig: null).
*>
fn String? SystemManifest.chosen_winner(&self, String relative_path, String first, String second)
{
	foreach (&resolution : self.conflict_resolutions)
	{
		if (resolution.decides(relative_path, first, second)) return resolution.winner_mod_id.str_view();
	}
	return NO_CHOICE~;
}

<* No conflict choice recorded for that file and those mods (Zig: chosenWinner's null). *>
excuse NO_CHOICE;

<* Keeps the player's choice (replacing an earlier one for the same file and mods). New texts use `allocator`. *>
fn void SystemManifest.record_conflict_resolution(&self, Allocator allocator, String relative_path, String winner, String loser)
{
	foreach (&resolution : self.conflict_resolutions)
	{
		if (!resolution.decides(relative_path, winner, loser)) continue;
		resolution.winner_mod_id.clear();
		resolution.winner_mod_id.append(winner);
		resolution.loser_mod_id.clear();
		resolution.loser_mod_id.append(loser);
		return;
	}
	self.conflict_resolutions.push({
		.relative_path = dstring::new(allocator, relative_path),
		.winner_mod_id = dstring::new(allocator, winner),
		.loser_mod_id = dstring::new(allocator, loser),
	});
}

<* Drops every choice that names `mod_id` (it was uninstalled), keeping the others in order. *>
fn void SystemManifest.forget_resolutions_of(&self, String mod_id)
{
	sz index = 0;
	while (index < self.conflict_resolutions.len())
	{
		ConflictResolution* resolution = &self.conflict_resolutions[index];
		if (resolution.winner_mod_id.str_view() == mod_id || resolution.loser_mod_id.str_view() == mod_id)
		{
			resolution.free();
			self.conflict_resolutions.remove_at(index);
		}
		else
		{
			index++;
		}
	}
}

// The system manifest's JSON documents as read.

struct InstalledModDocument @private
{
	String id;
	bool enabled;
	uint priority;
}

struct ResolutionDocument @private
{
	String file;
	String winner;
	String loser;
}

struct DeployedFileDocument @private
{
	String path;
	String digest;
	String written;
}

struct DeploymentDocument @private
{
	String mods_folder;
	DeployedFileDocument[] files;
}

struct SystemManifestDocument @private
{
	InstalledModDocument[] mods;
	ResolutionDocument[] conflict_resolutions;
	DeploymentDocument deployment;
}

fn InstalledModDocument? JsonDocumentReader.read_installed_mod_document(&self)
{
	InstalledModDocument document = { .enabled = false, .priority = 0 };
	bool seen_id, seen_enabled, seen_priority;
	self.expect_char('{')!;
	bool is_first_field = true;
	String field_name;
	while (self.next_field(&is_first_field, &field_name)!)
	{
		switch (field_name)
		{
			case "id":
				mark_field_seen(&seen_id)!;
				document.id = self.read_text()!;
			case "enabled":
				mark_field_seen(&seen_enabled)!;
				document.enabled = self.read_bool()!;
			case "priority":
				mark_field_seen(&seen_priority)!;
				document.priority = (uint)self.read_unsigned(uint::max)!;
			default:
				self.skip_value()!;
		}
	}
	if (!seen_id) return INVALID_MANIFEST~;
	return document;
}

fn ResolutionDocument? JsonDocumentReader.read_resolution_document(&self)
{
	ResolutionDocument document;
	bool seen_file, seen_winner, seen_loser;
	self.expect_char('{')!;
	bool is_first_field = true;
	String field_name;
	while (self.next_field(&is_first_field, &field_name)!)
	{
		switch (field_name)
		{
			case "file":
				mark_field_seen(&seen_file)!;
				document.file = self.read_text()!;
			case "winner":
				mark_field_seen(&seen_winner)!;
				document.winner = self.read_text()!;
			case "loser":
				mark_field_seen(&seen_loser)!;
				document.loser = self.read_text()!;
			default:
				self.skip_value()!;
		}
	}
	if (!seen_file || !seen_winner || !seen_loser) return INVALID_MANIFEST~;
	return document;
}

fn DeployedFileDocument? JsonDocumentReader.read_deployed_file_document(&self)
{
	DeployedFileDocument document = { .written = "" };
	bool seen_path, seen_digest, seen_written;
	self.expect_char('{')!;
	bool is_first_field = true;
	String field_name;
	while (self.next_field(&is_first_field, &field_name)!)
	{
		switch (field_name)
		{
			case "path":
				mark_field_seen(&seen_path)!;
				document.path = self.read_text()!;
			case "digest":
				mark_field_seen(&seen_digest)!;
				document.digest = self.read_text()!;
			case "written":
				mark_field_seen(&seen_written)!;
				document.written = self.read_text()!;
			default:
				self.skip_value()!;
		}
	}
	if (!seen_path || !seen_digest) return INVALID_MANIFEST~;
	return document;
}

fn DeploymentDocument? JsonDocumentReader.read_deployment_document(&self)
{
	DeploymentDocument document = { .mods_folder = "", .files = {} };
	bool seen_mods_folder, seen_files;
	self.expect_char('{')!;
	bool is_first_field = true;
	String field_name;
	while (self.next_field(&is_first_field, &field_name)!)
	{
		switch (field_name)
		{
			case "mods_folder":
				mark_field_seen(&seen_mods_folder)!;
				document.mods_folder = self.read_text()!;
			case "files":
				mark_field_seen(&seen_files)!;
				List{DeployedFileDocument} files;
				files.init(tmem, 0);
				self.expect_char('[')!;
				bool is_first_item = true;
				while (self.next_item(&is_first_item)!) files.push(self.read_deployed_file_document()!);
				document.files = files.array_view();
			default:
				self.skip_value()!;
		}
	}
	return document;
}

fn SystemManifestDocument? JsonDocumentReader.read_system_manifest_document(&self)
{
	SystemManifestDocument document = { .mods = {}, .conflict_resolutions = {}, .deployment = { .mods_folder = "", .files = {} } };
	bool seen_format, seen_mods, seen_conflict_resolutions, seen_deployment;
	self.expect_char('{')!;
	bool is_first_field = true;
	String field_name;
	while (self.next_field(&is_first_field, &field_name)!)
	{
		switch (field_name)
		{
			case "format":
				mark_field_seen(&seen_format)!;
				(void)self.read_unsigned(uint::max)!;
			case "mods":
				mark_field_seen(&seen_mods)!;
				List{InstalledModDocument} mods;
				mods.init(tmem, 0);
				self.expect_char('[')!;
				bool is_first_item = true;
				while (self.next_item(&is_first_item)!) mods.push(self.read_installed_mod_document()!);
				document.mods = mods.array_view();
			case "conflict_resolutions":
				mark_field_seen(&seen_conflict_resolutions)!;
				List{ResolutionDocument} resolutions;
				resolutions.init(tmem, 0);
				self.expect_char('[')!;
				bool is_first_item = true;
				while (self.next_item(&is_first_item)!) resolutions.push(self.read_resolution_document()!);
				document.conflict_resolutions = resolutions.array_view();
			case "deployment":
				mark_field_seen(&seen_deployment)!;
				document.deployment = self.read_deployment_document()!;
			default:
				self.skip_value()!;
		}
	}
	return document;
}
