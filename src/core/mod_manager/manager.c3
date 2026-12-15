// The Mod Manager: installs mod archives, keeps them switched on or off in a priority order, finds where two mods
// change the same game file, merges what can be merged and deploys the result into the game's mods folder.
// Translated from src/core/mod_manager/manager.zig (Zig reference 0.8.9); every message, record and file it writes is
// the Zig program's.
//
// Storage (manifest.c3): every mod is kept unpacked in <program>/mods/backups/<id> with its original archive; the
// mods folder of the game only ever gets copies, which the manager can always remove and make again.
//
// Deploying into the mods folder (the output folder the window already resolves: Longshot, a Longshot Nightly
// profile, Triforce or an emulator's load folder; platform/modsfolders.c3):
//   - a file only one switched-on mod has goes to that mod's own folder, <mod's name>/romfs/<path>, as the mod made it
//     (byte for byte). The folder is named after the mod when it was installed (the name typed in the install
//     chooser, or the archive's: ModManifest.deploy_folder, `deploy_folder_name_for`); when the player has a folder of
//     that name the manager didn't make, "<name> (Mod Manager)" is used instead, so it is never written into;
//   - a file several switched-on mods change goes, merged, to GogglesModManager_Merged/romfs/<path>, and to none of the
//     mods' own folders.
// So no file is ever in two deployed folders: the merged file always wins (it is the only copy), whatever order the
// game loads mod folders in. The folders start with neither "-", "_" nor "." (switched off) nor a seed prefix ("GoT_", or the legacy
// "GogglesOfTruth_": a randomizer seed, which the generator switches off when it makes a new one).
//
// The randomizer's own seeds (GoT_<seed> in the same mods folder) are not managed here: the generator makes,
// rebuilds and switches them, and a seed is built from the vanilla game, so merging a mod into it would make a seed
// that no longer rebuilds the same. They are checked instead: after a seed is made, the generator names any mod
// switched on in the mods folder that replaces some of the seed's files, and before it is made, mods conflicting with
// each other stop it (`validate_active_mod_conflicts`).
//
// Only the files recorded in system_manifest.json's deployment are ever removed from the mods folder: the player's own
// mods and seeds there are never touched.
//
// HSML code mods (ModKind.CODE; https://github.com/ClaudioSchmidt/hsml): HSML is a code mod loader for the PC ports
// (Longshot, Triforce), and it and its mods are unpacked into the port's own folder (the one holding the game program),
// not into the mods folder: mfplat.dll and hsml/ for HSML itself, mods/<Name>/hsml/<mod>.dll and mods/<Name>/mod.txt
// for a mod. The deploy copies a switched-on code mod's files there, by the same path (`deploy_code_mods`; the port
// folders are found from the mods folder by `code_targets_for`, the way the checklist overlay's Install to game finds
// them). They are libraries, not game files: never compared with the game or merged, and when two code mods have the
// same file the higher one in the list wins. A file already there that the manager didn't put there is left alone, and
// only files recorded as "port:<port folder>|<path>" are ever removed.
// HSML's Switch build (and the Switch builds of its mods) are exefs modules instead, one folder each
// (HSML/exefs/subsdk3, immersive-camera/exefs/subsdk6): those folders go into the emulator's mods folder
// (load/0400486024DEC000) when the output folder is one, recorded the same way. `CodeTargets` says where both go.
//
// Memory: the manager's records use the allocator given to `load` (thread-safe: the diffs and the deploy run on worker
// threads); scratch work (Zig's arenas) uses `tmem` inside `@pool()`. Running out of memory stops the program, as
// everywhere in the C3 port, so Zig's `error.OutOfMemory` returns are gone.
module goggles::core::mod_manager::manager;
import goggles::core::fs;
import goggles::core::hash;
import goggles::core::bytes;
import goggles::core::progress;
import goggles::core::zig_string_map;
import goggles::core::mod_manager::diff_engine;
import goggles::core::mod_manager::manifest;
import goggles::core::mod_manager::diff_index;
import goggles::core::mod_manager::vanilla_cache;
import goggles::core::mod_manager::archive;
import goggles::core::mod_manager::version_text;
import goggles::formats::zstd;
import goggles::game::gamefiles;
import goggles::platform::env;
import goggles::platform::longshot;
import goggles::platform::modsfolders;
import goggles::platform::overlayinstall;
import goggles::platform::saves;
import std::collections::list, std::collections::map, std::atomic;
import std::core::mem::alloc;

alias OffsetRange @local = diff_engine::OffsetRange;
alias MutationKind @local = diff_engine::MutationKind;
alias VersionTexts @local = version_text::VersionTexts;

<* Deployed folders in the mods folder: GogglesModManager_Merged (and, before 0.8.7, GogglesModManager_<mod id>). *>
const String DEPLOYED_FOLDER_PREFIX = "GogglesModManager_";
const String MERGED_DEPLOYED_FOLDER = "GogglesModManager_Merged";

// Zig's ManagerError, beside the faults of archive, vanilla_cache, fs, manifest, bytes and zstd it also returns.
<* the same archive is installed already *>
excuse MOD_ALREADY_INSTALLED;
<* no installed mod has that id *>
excuse MOD_NOT_INSTALLED;
<* mods switched on change the same bytes of a file and the player hasn't chosen which one wins *>
excuse UNRESOLVED_MOD_CONFLICTS;
<* two files the player chose to install would become the same game file *>
excuse DUPLICATE_CHOSEN_FILE;
<* merging needs the game's own files: no game is chosen, or it couldn't be opened *>
excuse GAME_NEEDED_FOR_MERGE;
<* the mods folder is inside the Mod Manager's own storage (or the other way round) *>
excuse INVALID_MODS_FOLDER;
<* `describe_unresolved_conflicts` found none (Zig: its null) *>
excuse NO_UNRESOLVED_CONFLICTS;

<* Two switched-on mods that both change a file in a way that can't be merged by itself. *>
struct FileConflict
{
	<* romfs-relative path (a view of the manager's record; valid until it changes) *>
	String relative_path;
	String first_mod_id;
	String second_mod_id;
	diff_engine::ConflictReason reason;
	<* the player's choice, or the null String (`has_chosen_winner` false) while it is unresolved *>
	String chosen_winner_id;
}

fn bool FileConflict.has_chosen_winner(&self) => self.chosen_winner_id.ptr != null;

<* The check before a seed is made. Free `unresolved_conflicts` with `alloc::free(allocator, ....ptr)`. *>
struct ConflictValidation
{
	FileConflict[] unresolved_conflicts;
}

fn bool ConflictValidation.is_clear(&self) => self.unresolved_conflicts.len == 0;

<* What a deploy did (zero-initialised, as Zig's field defaults). *>
struct DeployReport
{
	usz files_copied;
	usz files_merged;
	usz files_unchanged;
	usz files_removed;
	usz merged_from_cache;
	<* HSML code mods: files copied into the port's folder *>
	usz code_files_copied;
	<* code mod files not written because a file the manager didn't put there is in the way *>
	usz code_files_left_alone;
	<* PC code mods are switched on, but the output folder belongs to no PC port (an emulator's, or the game isn't built) *>
	bool code_mods_without_port;
	<* Switch code mods are switched on, but the output folder isn't an emulator's mods folder *>
	bool switch_mods_without_emulator;
	<* two Switch modules use the same exefs slot (subsdk<N>): one of them won't load *>
	bool module_slot_clash;
	<* code mods were put into a port that has no HSML (its own zip isn't installed): they won't load *>
	bool hsml_missing;
}

enum PriorityDirection : char
{
	UP,
	DOWN,
}

<* The files of an archive the player chose (the install chooser, like Mod Organizer's), and the mod's name. *>
struct InstallChoice
{
	<* the name the mod gets ("": the archive's name) *>
	String display_name;
	<* the chosen files' names inside the archive ("/" between folders) *>
	String[] chosen_names;
}

<* Where a seed is now, as the window finds it (switched on, or off): `folder` "" when it is gone. *>
struct SeedLocation
{
	String seed_name;
	String folder;
	bool is_switched_on;
}

<* Where HSML code mods go for one output folder. Zero-initialised: nowhere. *>
struct CodeTargets
{
	<* the PC ports' root folders (HSML's PC build and its mods), absolute; empty when the output folder isn't a PC
	   port's mods folder *>
	String[] port_folders;
	<* the emulator's mods folder (HSML's Switch build and its mods), absolute; the null String when the output folder
	   isn't one (`has_emulator_mods_folder`) *>
	String emulator_mods_folder;
}

fn bool CodeTargets.has_emulator_mods_folder(&self) => self.emulator_mods_folder.ptr != null;

<*
 The Mod Manager's state: its storage folder, the installed mods (highest priority first), system_manifest.json and
 the diff index. Made by `manager::load`; `free()` when done. Zig: ModManager.
*>
struct ModManager
{
	<* thread-safe (the deploy and the diffs run on several threads) *>
	Allocator gpa;
	<* <program folder>/mods *>
	DString root_folder;
	<* installed mods, highest priority first *>
	List{ModManifest} mods;
	SystemManifest system;
	DiffIndex diff_index;
}

alias ModManifest @local = manifest::ModManifest;
alias ModDiff @local = manifest::ModDiff;
alias SystemManifest @local = manifest::SystemManifest;
alias DiffIndex @local = diff_index::DiffIndex;
alias VanillaBase @local = vanilla_cache::VanillaBase;
alias ProgramEnvironment @local = env::ProgramEnvironment;

// ------------------------------------------------------------------------------------------------- loading and saving

<*
 Reads the Mod Manager's records under `<app_dir>/mods` (nothing there yet: no mods). `gpa` keeps every record and must
 be thread-safe (`mem`). Zig: ModManager.load.
*>
fn ModManager load(Allocator gpa, String app_dir) => @pool()
{
	ModManager manager = { .gpa = gpa };
	manager.root_folder = dstring::new(gpa, fs::join(tmem, app_dir, manifest::MODS_FOLDER_NAME));
	manager.mods.init(gpa, 0);
	manager.system.init(gpa);
	String root = manager.root_folder.str_view();

	manager.diff_index = diff_index::load(gpa, fs::join(tmem, root, manifest::CACHE_FOLDER_NAME, manifest::DIFF_INDEX_NAME));

	char[]? system_text = fs::read_all(tmem, fs::join(tmem, root, manifest::SYSTEM_MANIFEST_NAME));
	if (try system_text)
	{
		// a damaged record: start over (the backups are still there and are listed again below)
		if (try parsed = manifest::parse_system_manifest(gpa, (String)system_text))
		{
			manager.system.free();
			manager.system = parsed;
		}
	}

	// every backup folder with a readable manifest.json is an installed mod
	String backups_path = fs::join(tmem, root, manifest::BACKUPS_FOLDER_NAME);
	String[] folder_names;
	if (try listed = fs::list_dir_sorted(tmem, backups_path)) folder_names = listed;
	foreach (folder_name : folder_names)
	{
		char[]? manifest_text = fs::read_all(tmem, fs::join(tmem, backups_path, folder_name, manifest::MOD_MANIFEST_NAME));
		if (catch manifest_text) continue;
		ModManifest? parsed = manifest::parse_mod_manifest(gpa, (String)manifest_text);
		if (catch parsed) continue;
		ModManifest mod = parsed;
		if (mod.id_text() != folder_name)
		{
			mod.free();
			continue;
		}
		manifest::InstalledModState* state = manager.system.find_mod_state(mod.id_text());
		mod.state = state != null && state.enabled ? ENABLED : DISABLED;
		mod.priority = state != null ? state.priority : 0;
		manager.mods.push(mod);
		if (state == null)
		{
			manager.system.mod_states.push({ .mod_id = dstring::new(gpa, mod.id_text()), .enabled = false, .priority = 0 });
		}
	}
	// a mod whose backup is gone is forgotten
	sz state_index = 0;
	while (state_index < manager.system.mod_states.len())
	{
		manifest::InstalledModState* state = &manager.system.mod_states[state_index];
		if (manager.find_mod(state.mod_id.str_view()) == null)
		{
			state.mod_id.free();
			manager.system.mod_states.remove_at(state_index);
		}
		else
		{
			state_index++;
		}
	}
	manager.sort_by_priority();
	manager.apply_cached_diffs_without_game();
	// mods installed before their folders were named after them get a name now (kept in their manifest.json)
	foreach (&mod : manager.mods)
	{
		if (mod.is_seed() || mod.is_code_mod() || mod.deploy_folder.len() > 0) continue;
		manager.assign_deploy_folder(mod);
		(void)manager.save_mod_manifest(mod);
	}
	manager.refresh_mod_states();
	return manager;
}

fn void ModManager.free(&self)
{
	foreach (&mod : self.mods) mod.free();
	self.mods.free();
	self.system.free();
	self.diff_index.free();
	self.root_folder.free();
}

<* Where a mod's file is kept: backups/<id>/data/romfs/<path>. In `allocator`. Zig: modFilePath. *>
fn String ModManager.mod_file_path(&self, Allocator allocator, String mod_id, String relative_path)
{
	return fs::join(allocator, self.root_folder.str_view(), manifest::BACKUPS_FOLDER_NAME, mod_id,
		manifest::MOD_DATA_FOLDER_NAME, manifest::ROMFS_FOLDER_NAME, relative_path);
}

<* backups/<id>. Zig: modFolderPath. *>
fn String ModManager.mod_folder_path(&self, Allocator allocator, String mod_id)
{
	return fs::join(allocator, self.root_folder.str_view(), manifest::BACKUPS_FOLDER_NAME, mod_id);
}

<* Where a code mod's files are kept: backups/<id>/data/port. Zig: codeModFilesRoot. *>
fn String ModManager.code_mod_files_root(&self, Allocator allocator, String mod_id)
{
	return fs::join(allocator, self.root_folder.str_view(), manifest::BACKUPS_FOLDER_NAME, mod_id,
		manifest::MOD_DATA_FOLDER_NAME, manifest::PORT_FOLDER_NAME);
}

<* Writes system_manifest.json and the diff index (fs faults). Zig: save. *>
fn void? ModManager.save(&self) => @pool()
{
	foreach (&mod : self.mods)
	{
		manifest::InstalledModState* state = self.system.find_mod_state(mod.id_text());
		if (state == null) continue;
		state.enabled = mod.is_switched_on();
		state.priority = mod.priority;
	}
	String root = self.root_folder.str_view();
	fs::make_path(root)!;
	String system_text = self.system.to_json(tmem);
	fs::write_atomic(fs::join(tmem, root, manifest::SYSTEM_MANIFEST_NAME), system_text)!;
	self.diff_index.save_if_changed(self.gpa, fs::join(tmem, root, manifest::CACHE_FOLDER_NAME, manifest::DIFF_INDEX_NAME))!;
}

<* Writes backups/<id>/manifest.json. Zig: saveModManifest. *>
fn void? ModManager.save_mod_manifest(&self, ModManifest* mod) => @pool()
{
	String text = manifest::mod_manifest_json(tmem, mod);
	String path = fs::join(tmem, self.root_folder.str_view(), manifest::BACKUPS_FOLDER_NAME, mod.id_text(), manifest::MOD_MANIFEST_NAME);
	fs::write_atomic(path, text)!;
}

<* The position of mod `mod_id` in the list, or MOD_NOT_INSTALLED (Zig: findModIndex's null). *>
fn sz? ModManager.find_mod_index(&self, String mod_id)
{
	foreach (index, &mod : self.mods)
	{
		if (mod.id_text() == mod_id) return index;
	}
	return MOD_NOT_INSTALLED~;
}

<* Mod `mod_id`, or null. Zig: findMod. *>
fn ModManifest* ModManager.find_mod(&self, String mod_id)
{
	foreach (&mod : self.mods)
	{
		if (mod.id_text() == mod_id) return mod;
	}
	return null;
}

<* Highest priority first, then by id (Zig: std.mem.sort, a stable sort; ids are unique, so any order of ties is the
   same). *>
fn void ModManager.sort_by_priority(&self)
{
	ModManifest[] mods = self.mods.array_view();
	for (sz sorted = 1; sorted < mods.len; sorted++)
	{
		ModManifest moving = mods[sorted];
		sz position = sorted;
		while (position > 0 && higher_priority_first(&moving, &mods[position - 1]))
		{
			mods[position] = mods[position - 1];
			position--;
		}
		mods[position] = moving;
	}
}

fn bool higher_priority_first(ModManifest* first, ModManifest* second) @local
{
	if (first.priority != second.priority) return first.priority > second.priority;
	return compare_bytes(first.id_text(), second.id_text()) < 0;
}

<* std.mem.order: by bytes, then by length. *>
fn int compare_bytes(String first, String second) @local
{
	sz shorter = min(first.len, second.len);
	for (sz index = 0; index < shorter; index++)
	{
		if (first[index] != second[index]) return first[index] < second[index] ? -1 : 1;
	}
	if (first.len == second.len) return 0;
	return first.len < second.len ? -1 : 1;
}

// --------------------------------------------------------------------------------------------------------- installing

<*
 Installs a mod from its archive: kept in backups/<id> (the archive itself and its romfs unpacked), diffed against the
 game, switched on at the top of the list. An HSML package (HSML or a code mod: archive::find_hsml_layout) is kept the
 same way, its port files unpacked instead, and needs no game (`vanilla` may be null for it). Returns the new mod's id
 (a view of the manager's record). An archive whose layout isn't recognised fails with SEVERAL_MOD_VARIANTS or
 NO_ROMFS_IN_ARCHIVE: the window then lets the player choose the files (`install_chosen_archive_files`).
*>
fn String? ModManager.install_mod_archive(&self, String archive_path, VanillaBase* vanilla, Progress* progress)
{
	return self.install_archive(archive_path, null, vanilla, progress);
}

<*
 Installs only the files the player chose from an archive (`choice`). Each goes into the romfs by its own folders
 (archive::romfs_path_of_archive_name: below its romfs folder, or from the game's own folder); chosen files that are no
 game file (a readme) are left out. When the chosen files are HSML's, they install as a code mod. Two chosen files that
 would land on the same game file fail (DUPLICATE_CHOSEN_FILE): the player unticks one.
*>
fn String? ModManager.install_chosen_archive_files(&self, String archive_path, InstallChoice choice, VanillaBase* vanilla, Progress* progress)
{
	return self.install_archive(archive_path, &choice, vanilla, progress);
}

fn bool vanilla_has_folder(void* context, String folder_name) @local
{
	return ((VanillaBase*)context).has_folder(folder_name);
}

<* Zig: installArchive (`choice` null: the archive as it is packed). *>
fn String? ModManager.install_archive(&self, String archive_path, InstallChoice* choice, VanillaBase* vanilla, Progress* progress) => @pool()
{
	Allocator gpa = self.gpa;
	String archive_name = fs::basename(archive_path);
	archive::ArchiveFormat? format = archive::archive_format_of_path(archive_path);
	if (catch format) return progress.fail(archive::UNSUPPORTED_ARCHIVE, "%s isn't a .zip archive.", archive_name)~;
	if (format != ZIP)
	{
		return progress.fail(archive::UNSUPPORTED_ARCHIVE, "%s: only .zip archives can be installed for now. Unpack it and zip it again.", archive_name)~;
	}

	char[]? archive_bytes = fs::read_all(gpa, archive_path);
	if (catch failure = archive_bytes) return progress.fail(failure, "%s couldn't be read.", archive_path)~;
	char[32] archive_digest = hash::blake3_digest(archive_bytes);
	alloc::free(gpa, archive_bytes.ptr);
	String chosen_name; // null: none (Zig's ?[]const u8)
	if (choice != null)
	{
		String trimmed = choice.display_name.trim(" \t\r\n");
		if (trimmed.len > 0) chosen_name = trimmed;
	}
	String display_name = chosen_name.ptr != null ? chosen_name : zig_path_stem(archive_name);
	DString id_text = mod_id_for(tmem, display_name, archive_digest);
	if (self.find_mod(id_text.str_view()) != null)
	{
		return progress.fail(MOD_ALREADY_INSTALLED, "%s is installed already.", display_name)~;
	}

	progress.log("Mod Manager: reading %s", archive_name);
	archive::ArchiveFile[] all_files = archive::list_zip_files(gpa, archive_path)!;
	defer archive::free_archive_files(gpa, all_files);

	// the player's choice: only those files (their names stay owned by `all_files`)
	List{archive::ArchiveFile} chosen_files;
	chosen_files.init(tmem);
	if (choice != null)
	{
		HashMap{String, bool} wanted;
		wanted.init(tmem);
		foreach (name : choice.chosen_names) wanted.set(name, true);
		foreach (file : all_files)
		{
			if (wanted.has_key(file.name)) chosen_files.push(file);
		}
		if (chosen_files.len() == 0)
		{
			return progress.fail(archive::NO_ROMFS_IN_ARCHIVE, "No file of %s was chosen.", archive_name)~;
		}
	}
	else
	{
		chosen_files.push_all(all_files);
	}
	archive::ArchiveFile[] files = chosen_files.array_view();
	String[] names = alloc::alloc_array(tmem, String, files.len);
	foreach (index, file : files) names[index] = file.name;

	archive::HsmlLayout hsml_layout;
	bool is_hsml_package = false;
	archive::HsmlLayout? found_layout = archive::find_hsml_layout(names);
	if (catch failure = found_layout)
	{
		if (failure == archive::SEVERAL_MOD_VARIANTS)
		{
			return progress.fail(failure, "%s holds HSML files for several systems (more than one game folder layout). Choose only the files for your system.", archive_name)~;
		}
		if (failure != archive::NOT_AN_HSML_PACKAGE) return failure~;
	}
	else
	{
		hsml_layout = found_layout;
		is_hsml_package = true;
	}

	// where each file goes in the romfs (game-file mods)
	List{archive::ExtractionItem} items;
	items.init(tmem);
	if (!is_hsml_package)
	{
		if (vanilla == null)
		{
			return progress.fail(GAME_NEEDED_FOR_MERGE, "%s changes the game's files, and comparing them with the game needs your game: choose it on the General Settings tab.", archive_name)~;
		}
		if (choice != null)
		{
			HashMap{String, String} archive_name_of;
			archive_name_of.init(tmem);
			foreach (&file : files)
			{
				String? relative_path = archive::romfs_path_of_archive_name(file.name, vanilla, &vanilla_has_folder);
				if (catch relative_path) continue;
				if (try earlier_name = archive_name_of.get(relative_path))
				{
					return progress.fail(DUPLICATE_CHOSEN_FILE, "%s and %s would both become the game's %s. Untick one of them.", earlier_name, file.name, relative_path)~;
				}
				archive_name_of.set(relative_path, file.name);
				items.push({ .file = file, .relative_path = relative_path });
			}
			if (items.len() == 0)
			{
				return progress.fail(archive::NO_ROMFS_IN_ARCHIVE, "None of the chosen files is a game file: choose files inside a romfs folder (or inside the game's own folders, such as Model or Pack).")~;
			}
		}
		else
		{
			archive::RomfsRoot? romfs_root = archive::find_mod_romfs_root(names, vanilla, &vanilla_has_folder);
			if (catch failure = romfs_root)
			{
				switch (failure)
				{
					case archive::SEVERAL_MOD_VARIANTS:
						return progress.fail(failure, "%s holds several versions of the mod (more than one romfs folder). Choose the files you want.", archive_name)~;
					case archive::NO_ROMFS_IN_ARCHIVE:
						return progress.fail(failure, "%s has no romfs folder and none of the game's folders, so it isn't packed the usual way. Choose its game files.", archive_name)~;
					default:
						return failure~;
				}
			}
			foreach (&file : files)
			{
				if (!file.name.starts_with(romfs_root.prefix)) continue;
				String relative_path = file.name[romfs_root.prefix.len..];
				if (relative_path.len > 0) items.push({ .file = file, .relative_path = relative_path });
			}
		}
	}

	String mod_folder = self.mod_folder_path(tmem, id_text.str_view());
	(void)fs::delete_tree(mod_folder); // a half-made install from before
	defer catch (void)fs::delete_tree(mod_folder);
	String source_folder = fs::join(tmem, mod_folder, manifest::MOD_SOURCE_FOLDER_NAME);
	fs::make_path(source_folder)!;
	fs::copy_file(archive_path, fs::join(tmem, source_folder, archive_name))!;
	if (is_hsml_package)
	{
		return self.install_code_mod_files(archive_path, files, hsml_layout, mod_folder, id_text.str_view(), display_name, chosen_name, progress);
	}
	String data_romfs = fs::join(tmem, mod_folder, manifest::MOD_DATA_FOLDER_NAME, manifest::ROMFS_FOLDER_NAME);
	fs::make_path(data_romfs)!;

	archive::ExtractionSummary extracted = archive::extract_zip_items(gpa, archive_path, items.array_view(), data_romfs)!;
	defer extracted.free(gpa);
	if (extracted.relative_paths.len == 0)
	{
		return progress.fail(archive::NO_ROMFS_IN_ARCHIVE, "%s has an empty romfs folder.", archive_name)~;
	}
	progress.log("Mod Manager: unpacked %d files (%d KB) of %s", extracted.relative_paths.len, extracted.total_bytes / 1024, display_name);

	ModManifest mod;
	mod.init(gpa, id_text.str_view(), display_name);
	mod.source_archive.append(archive_name);
	foreach (relative_path : extracted.relative_paths)
	{
		mod.diffs.push(new_mod_diff(gpa, relative_path, {}, WHOLE_FILE, false));
	}
	mod.state = ENABLED;
	mod.priority = self.highest_priority() + 1;
	self.mods.push(mod);
	sz mod_index = self.mods.len() - 1;
	// Zig's errdefer pops the last mod (and, by a second errdefer, frees the value it had copied in as well: a double
	// free there, freed once here)
	defer catch pop_and_free_last_mod(self);

	self.evaluate_diffs_of_mod(mod_index, vanilla, progress, true)!;
	return self.finish_install(mod_index);
}

fn void pop_and_free_last_mod(ModManager* manager) @local
{
	if (try appended = manager.mods.pop()) appended.free();
}

<* A file record of a mod: `relative_path` copied with `allocator`, no ranges yet. *>
fn ModDiff new_mod_diff(Allocator allocator, String relative_path, char[32] content_digest, MutationKind kind, bool is_evaluated) @local
{
	ModDiff diff = {
		.relative_path = dstring::new(allocator, relative_path),
		.content_digest = content_digest,
		.kind = kind,
		.is_evaluated = is_evaluated,
	};
	diff.mutated_ranges.init(allocator, 0);
	return diff;
}

<*
 Zig's std.fs.path.stem of a file name: up to its last ".", unless that is its first character (".zip" stays ".zip").
*>
fn String zig_path_stem(String path) @local
{
	String file_name = fs::basename(path);
	sz? dot = file_name.rindex_of_char('.');
	if (catch dot) return file_name;
	if (dot == 0) return file_name;
	return file_name[:dot];
}

<* The end of an install: the new mod (`mod_index`, appended) is recorded, switched on, and its id returned. *>
fn String? ModManager.finish_install(&self, sz mod_index) => @pool()
{
	Allocator gpa = self.gpa;
	self.assign_deploy_folder(&self.mods[mod_index]);
	self.save_mod_manifest(&self.mods[mod_index])!;
	String id_text = self.mods[mod_index].id_text().copy(tmem);
	self.system.mod_states.push({ .mod_id = dstring::new(gpa, id_text), .enabled = true, .priority = self.mods[mod_index].priority });
	self.sort_by_priority();
	self.refresh_mod_states();
	self.save()!;
	sz installed_index = self.find_mod_index(id_text)!!; // proven: appended by the caller
	return self.mods[installed_index].id_text();
}

<*
 Installs an HSML package's port files (`layout`) into backups/<id>/data/port. The name the window shows is the one
 the player typed (`chosen_name`, the null String for none), else the mod.txt's "name" when the package holds one
 mod, else the archive's name (HSML itself has no mod.txt). Zig: installCodeModFiles.
*>
fn String? ModManager.install_code_mod_files(&self, String archive_path, archive::ArchiveFile[] files, archive::HsmlLayout layout,
	String mod_folder, String mod_id, String archive_display_name, String chosen_name, Progress* progress) => @pool()
{
	Allocator gpa = self.gpa;
	String[] names = alloc::alloc_array(tmem, String, files.len);
	foreach (index, file : files) names[index] = file.name;
	String[] module_folders;
	if (layout.target == SWITCH_EMULATOR) module_folders = archive::switch_module_folders(tmem, layout, names);
	List{archive::ArchiveFile} port_files;
	port_files.init(tmem);
	foreach (file : files)
	{
		if (!file.name.starts_with(layout.prefix)) continue;
		if (archive::is_hsml_port_file(layout, file.name[layout.prefix.len..], module_folders)) port_files.push(file);
	}
	String data_port = fs::join(tmem, mod_folder, manifest::MOD_DATA_FOLDER_NAME, manifest::PORT_FOLDER_NAME);
	String destination = layout.destination_prefix.len > 0 ? fs::join(tmem, data_port, layout.destination_prefix) : data_port;
	fs::make_path(destination)!;
	archive::ExtractionSummary extracted = archive::extract_zip_files_under(gpa, archive_path, port_files.array_view(),
		{ .prefix = layout.prefix }, destination)!;
	defer extracted.free(gpa);
	String archive_name = fs::basename(archive_path);
	if (extracted.relative_paths.len == 0)
	{
		return progress.fail(archive::NO_ROMFS_IN_ARCHIVE, "%s has no files for the game's folder.", archive_name)~;
	}
	progress.log("Mod Manager: unpacked %d HSML files (%d KB) of %s", extracted.relative_paths.len, extracted.total_bytes / 1024, archive_display_name);

	String[] port_paths = alloc::alloc_array(tmem, String, extracted.relative_paths.len);
	foreach (index, relative_path : extracted.relative_paths)
	{
		port_paths[index] = string::tformat("%s%s", layout.destination_prefix, relative_path);
	}
	HsmlModInfo mod_info = read_hsml_mod_info(tmem, data_port, port_paths);
	String shown_name = chosen_name.ptr != null ? chosen_name : (mod_info.name.len > 0 ? mod_info.name : archive_display_name);
	ModManifest mod;
	mod.init(gpa, mod_id, shown_name);
	mod.kind = CODE;
	mod.source_archive.append(archive_name);
	if (mod_info.version.len > 0)
	{
		mod.version.clear();
		mod.version.append(mod_info.version);
	}
	if (catch failure = self.list_code_mod_files(&mod, data_port, port_paths))
	{
		mod.free();
		return failure~;
	}
	mod.state = ENABLED;
	mod.priority = self.highest_priority() + 1;
	self.mods.push(mod);
	defer catch pop_and_free_last_mod(self);
	return self.finish_install(self.mods.len() - 1);
}

<*
 Sets a code mod's file list to `port_paths` (paths in the port's folder, kept under `files_root`), each with its
 digest. Nothing is compared with the game: the files are new to it. Zig: listCodeModFiles.
*>
fn void? ModManager.list_code_mod_files(&self, ModManifest* mod, String files_root, String[] port_paths) => @pool()
{
	Allocator gpa = self.gpa;
	foreach (&diff : mod.diffs) diff.free();
	mod.diffs.clear();
	foreach (port_path : port_paths)
	{
		char[] content = fs::read_all(tmem, fs::join(tmem, files_root, port_path))!;
		mod.diffs.push(new_mod_diff(gpa, port_path, hash::blake3_digest(content), NEW_ASSET, true));
	}
}

<*
 Gives `mod` its folder in the mods folder: from its name (`deploy_folder_name_for`), with " (2)", " (3)"... when
 another mod has that folder already (names compared ignoring case, as Windows does). Zig: assignDeployFolder.
*>
fn void ModManager.assign_deploy_folder(&self, ModManifest* mod) => @pool()
{
	String base_name = deploy_folder_name_for(tmem, mod.display_name.str_view(), mod.id_text());
	DString candidate = dstring::new(tmem, base_name);
	for (uint number = 2; self.deploy_folder_taken(mod, candidate.str_view()); number++)
	{
		candidate.clear();
		candidate.appendf("%s (%d)", base_name, number);
	}
	mod.deploy_folder.clear();
	mod.deploy_folder.append(candidate.str_view());
}

fn bool ModManager.deploy_folder_taken(&self, ModManifest* mod, String name)
{
	if (ascii_equal_ignoring_case(name, MERGED_DEPLOYED_FOLDER)) return true;
	foreach (&other : self.mods)
	{
		if (other == mod) continue;
		if (ascii_equal_ignoring_case(other.deploy_folder.str_view(), name)) return true;
	}
	return false;
}

<* std.ascii.eqlIgnoreCase. *>
fn bool ascii_equal_ignoring_case(String first, String second) @local
{
	if (first.len != second.len) return false;
	foreach (index, character : first)
	{
		if (ascii_lower(character) != ascii_lower(second[index])) return false;
	}
	return true;
}

fn char ascii_lower(char character) @local @inline => character >= 'A' && character <= 'Z' ? character + ('a' - 'A') : character;

<* std.ascii.startsWithIgnoreCase. *>
fn bool ascii_starts_with_ignoring_case(String text, String prefix) @local
{
	return text.len >= prefix.len && ascii_equal_ignoring_case(text[:prefix.len], prefix);
}

<*
 The folders of the mods folder the last deploy wrote mods' files into (for Longshot's mod.json). The array and the
 names in `allocator`. Zig: deployedFolderNames.
*>
fn String[] ModManager.deployed_folder_names(&self, Allocator allocator)
{
	List{String} names;
	names.init(allocator);
	foreach (&file : self.system.deployment.files)
	{
		String top = deployed_top_folder_of(file.path_in_mods_folder.str_view());
		if (top.ptr == null) continue;
		bool is_known = false;
		foreach (known : names)
		{
			if (known == top) is_known = true;
		}
		if (!is_known) names.push(top.copy(allocator));
	}
	return names.array_view();
}

fn uint ModManager.highest_priority(&self)
{
	uint highest = 0;
	foreach (&mod : self.mods) highest = max(highest, mod.priority);
	return highest;
}

// ---------------------------------------------------------------------------------------------------------- the diffs

<*
 Fills in each mod's diffs from the diff index without the game (whatever game they were made against): enough to check
 conflicts before a seed is made. A diff never made stays a whole-file change (the safe guess).
*>
fn void ModManager.apply_cached_diffs_without_game(&self)
{
	foreach (&mod : self.mods)
	{
		if (mod.is_code_mod()) continue;
		foreach (&diff : mod.diffs)
		{
			diff_index::CachedDiff? cached = self.diff_index.lookup_any_vanilla(mod.id_text(), diff.relative_path.str_view(), diff.content_digest);
			if (catch cached) continue;
			diff.kind = cached.kind;
			diff.mutated_ranges.clear();
			diff.mutated_ranges.push_all(cached.ranges);
			diff.is_evaluated = true;
		}
	}
}

<* Diffs every installed mod against the game (from the diff index when it holds them), on every CPU core. *>
fn void? ModManager.evaluate_all_mod_diffs(&self, VanillaBase* vanilla, Progress* progress)
{
	for (sz mod_index = 0; mod_index < self.mods.len(); mod_index++)
	{
		self.evaluate_diffs_of_mod(mod_index, vanilla, progress, false)!;
	}
	self.refresh_mod_states();
	if (catch failure = self.save())
	{
		progress.log("Mod Manager: the diff cache couldn't be saved (%s)", zig_error_name(failure));
	}
}

<*
 Reads every mod's files from disk again (Reload): files added, removed or edited by hand in a mod's kept folder
 (backups/<id>/data/romfs) or in a seed's folder are listed anew, their digests worked out again and each compared with
 the game (the diff index still saves the work for files that didn't change). A mod whose folder is gone keeps what it
 had. Code mods are listed again from backups/<id>/data/port and need no game; `vanilla` null fails on the first
 game-file mod or seed.
*>
fn void? ModManager.reload_mod_files_from_disk(&self, VanillaBase* vanilla, Progress* progress) => @pool()
{
	Allocator gpa = self.gpa;
	for (sz mod_index = 0; mod_index < self.mods.len(); mod_index++)
	{
		ModManifest* mod = &self.mods[mod_index];
		String files_root;
		switch (mod.kind)
		{
			case ARCHIVE:
				files_root = fs::join(tmem, self.root_folder.str_view(), manifest::BACKUPS_FOLDER_NAME, mod.id_text(),
					manifest::MOD_DATA_FOLDER_NAME, manifest::ROMFS_FOLDER_NAME);
			case SEED:
				if (mod.linked_folder.len() == 0) continue;
				files_root = fs::join(tmem, mod.linked_folder.str_view(), manifest::ROMFS_FOLDER_NAME);
			case CODE:
				files_root = self.code_mod_files_root(tmem, mod.id_text());
		}
		if (!fs::is_dir(files_root)) continue;
		List{String} relative_paths;
		relative_paths.init(tmem);
		collect_files_below(tmem, files_root, "", &relative_paths);
		if (mod.is_code_mod())
		{
			self.list_code_mod_files(mod, files_root, relative_paths.array_view())!;
			self.save_mod_manifest(mod)!;
			continue;
		}
		if (vanilla == null)
		{
			return progress.fail(GAME_NEEDED_FOR_MERGE, "Reading %s again means comparing it with the game: choose your game on the General Settings tab.", mod.shown_name())~;
		}
		foreach (&diff : mod.diffs) diff.free();
		mod.diffs.clear();
		foreach (relative_path : relative_paths)
		{
			mod.diffs.push(new_mod_diff(gpa, relative_path, {}, WHOLE_FILE, false));
		}
		self.evaluate_diffs_of_mod(mod_index, vanilla, progress, true)!;
		self.save_mod_manifest(&self.mods[mod_index])!;
	}
	self.refresh_mod_states();
	self.save()!;
}

<* One file of a mod compared with the game, on a worker thread. Zig: DiffJob. *>
struct DiffJob @local
{
	sz diff_index;
	<* owned (the manager's allocator) *>
	String mod_file_path;
	<* a view of the mod's record *>
	String relative_path;
	diff_index::VanillaKey vanilla_key;
	char[32] content_digest;
	MutationKind kind;
	<* owned (the manager's allocator) *>
	OffsetRange[] ranges;
	bool has_failure;
	fault failure;
}

fn void DiffJob.free(&self, Allocator allocator)
{
	alloc::free(allocator, self.mod_file_path.ptr);
	if (self.ranges.ptr != null) alloc::free(allocator, self.ranges.ptr);
}

struct DiffPool @local
{
	Allocator gpa;
	VanillaBase* vanilla;
	DiffJob[] jobs;
	Atomic{usz} next_job;
}

fn void diff_pool_work(void* context) @local
{
	DiffPool* pool = context;
	while (true)
	{
		usz job_index = pool.next_job.add(1, RELAXED);
		if (job_index >= pool.jobs.len) return;
		DiffJob* job = &pool.jobs[job_index];
		if (catch failure = compare_with_game(pool, job))
		{
			job.has_failure = true;
			job.failure = failure;
		}
	}
}

<* Zig: DiffPool.compare. *>
fn void? compare_with_game(DiffPool* pool, DiffJob* job) @local
{
	Allocator gpa = pool.gpa;
	char[] stored = fs::read_all(gpa, job.mod_file_path)!;
	job.content_digest = hash::blake3_digest(stored);
	// why the game's own copy is read whole: the diff is over the decompressed bytes of both
	vanilla_cache::DecodedFile? read_file = pool.vanilla.read_decoded(gpa, job.relative_path);
	vanilla_cache::DecodedFile vanilla_file;
	bool has_vanilla_file = true;
	if (catch failure = read_file)
	{
		if (failure != gamefiles::FILE_NOT_FOUND)
		{
			alloc::free(gpa, stored.ptr);
			return failure~;
		}
		has_vanilla_file = false;
	}
	else
	{
		vanilla_file = read_file;
	}
	defer if (has_vanilla_file) alloc::free(gpa, vanilla_file.data.ptr);
	vanilla_cache::DecodedFile? modded = pool.vanilla.decode(gpa, job.relative_path, stored);
	if (catch failure = modded)
	{
		// a .zs the game's dictionaries can't open: it can only replace the file whole
		if (failure == bytes::INVALID_DATA || failure == zstd::UNKNOWN_DICTIONARY)
		{
			job.kind = has_vanilla_file ? WHOLE_FILE : NEW_ASSET;
			return;
		}
		return failure~;
	}
	defer alloc::free(gpa, modded.data.ptr);
	char[] vanilla_bytes = has_vanilla_file ? vanilla_file.data : {};
	diff_engine::FileMutation mutation = diff_engine::compute_file_mutation(gpa, has_vanilla_file ? &vanilla_bytes : null, modded.data);
	job.kind = mutation.kind;
	job.ranges = mutation.ranges;
}

<* Diffs one mod's files. `digests_unknown`: a new install, whose files' digests are worked out here. *>
fn void? ModManager.evaluate_diffs_of_mod(&self, sz mod_index, VanillaBase* vanilla, Progress* progress, bool digests_unknown)
{
	Allocator gpa = self.gpa;
	ModManifest* mod = &self.mods[mod_index];
	if (mod.is_code_mod()) return; // libraries for the port, not game files
	List{DiffJob} jobs;
	jobs.init(gpa);
	defer
	{
		foreach (&job : jobs) job.free(gpa);
		jobs.free();
	}
	foreach (diff_position, &diff : mod.diffs)
	{
		diff_index::VanillaKey vanilla_key = vanilla.vanilla_key(diff.relative_path.str_view())!;
		if (!digests_unknown)
		{
			if (try cached = self.diff_index.lookup(mod.id_text(), diff.relative_path.str_view(), diff.content_digest, vanilla_key))
			{
				diff.kind = cached.kind;
				diff.mutated_ranges.clear();
				diff.mutated_ranges.push_all(cached.ranges);
				diff.is_evaluated = true;
				continue;
			}
		}
		jobs.push({
			.diff_index = diff_position,
			.mod_file_path = self.mod_file_path_in(gpa, mod, diff.relative_path.str_view()),
			.relative_path = diff.relative_path.str_view(),
			.vanilla_key = vanilla_key,
			.kind = WHOLE_FILE,
		});
	}
	if (jobs.len() == 0) return;
	progress.log("Mod Manager: comparing %d files of %s with the game", jobs.len(), mod.display_name.str_view());

	DiffPool pool = { .gpa = gpa, .vanilla = vanilla, .jobs = jobs.array_view() };
	archive::run_on_worker_threads(gpa, &pool, &diff_pool_work, (usz)jobs.len());
	foreach (&job : jobs)
	{
		if (job.has_failure)
		{
			return progress.fail(job.failure, "%s of %s couldn't be compared with the game (%s).", job.relative_path,
				mod.display_name.str_view(), zig_error_name(job.failure))~;
		}
		ModDiff* diff = &mod.diffs[job.diff_index];
		diff.content_digest = job.content_digest;
		diff.kind = job.kind;
		diff.mutated_ranges.clear();
		diff.mutated_ranges.push_all(job.ranges);
		diff.is_evaluated = true;
		self.diff_index.store(mod.id_text(), diff.relative_path.str_view(), {
			.mod_file_digest = job.content_digest,
			.vanilla_key = job.vanilla_key,
			.kind = job.kind,
			.ranges = job.ranges,
		});
	}
}

// ------------------------------------------------------------------------------------------------------ the conflicts

<* A mod's file among the layers of one path. *>
struct LayerRef @local
{
	sz mod_index;
	sz diff_index;
}

<* One path changed by switched-on mods and their layers (highest priority first). *>
struct PathLayers @local
{
	<* a view of the first mod's record *>
	String relative_path;
	List{LayerRef} layer_refs;
}

<* Zig's StringArrayHashMap of paths to layers: the paths in the order they were first seen. *>
struct LayersByPath @local
{
	List{PathLayers} entries;
	HashMap{String, sz} position_of;
}

<*
 For every file a switched-on mod changes: the mods that change it (highest priority first). Files a mod has unchanged
 from the game are left out. Paths are views of the manager's records; lists in `arena`. Zig: layersByPath.
*>
fn LayersByPath ModManager.layers_by_path(&self, Allocator arena)
{
	LayersByPath paths;
	paths.entries.init(arena);
	paths.position_of.init(arena);
	foreach (mod_index, &mod : self.mods)
	{
		// code mods go into the port's folder, never into the game's files (`deploy_code_mods`)
		if (!mod.is_switched_on() || mod.is_code_mod()) continue;
		foreach (diff_position, &diff : mod.diffs)
		{
			if (diff.kind == UNCHANGED) continue;
			String relative_path = diff.relative_path.str_view();
			sz position;
			if (try known = paths.position_of.get(relative_path))
			{
				position = known;
			}
			else
			{
				position = paths.entries.len();
				PathLayers entry = { .relative_path = relative_path };
				entry.layer_refs.init(arena);
				paths.entries.push(entry);
				paths.position_of.set(relative_path, position);
			}
			paths.entries[position].layer_refs.push({ .mod_index = mod_index, .diff_index = diff_position });
		}
	}
	return paths;
}

fn diff_engine::MergeLayer layer_of(ModManifest* mod, LayerRef layer_ref) @local
{
	ModDiff* diff = &mod.diffs[layer_ref.diff_index];
	return {
		.mod_index = layer_ref.mod_index,
		// a diff never made against the game: the safe guess, a whole-file change
		.kind = diff.is_evaluated ? diff.kind : MutationKind.WHOLE_FILE,
		.ranges = diff.mutated_ranges.array_view(),
		.content_digest = diff.content_digest,
	};
}

<*
 Every pair of switched-on mods that change a file in a way that can't be merged by itself, resolved or not. The array
 in `allocator` (free with `alloc::free(allocator, conflicts.ptr)`); the texts are views of the manager's records.
 Zig: evaluateFileMutationConflicts.
*>
fn FileConflict[] ModManager.evaluate_file_mutation_conflicts(&self, Allocator allocator)
{
	List{FileConflict} conflicts;
	conflicts.init(allocator);
	@pool()
	{
		LayersByPath paths = self.layers_by_path(tmem);
		foreach (&entry : paths.entries)
		{
			LayerRef[] layer_refs = entry.layer_refs.array_view();
			if (layer_refs.len < 2) continue;
			diff_engine::MergeLayer[] layers = alloc::alloc_array(tmem, diff_engine::MergeLayer, layer_refs.len);
			foreach (index, layer_ref : layer_refs) layers[index] = layer_of(&self.mods[layer_ref.mod_index], layer_ref);
			foreach (layer_conflict : diff_engine::find_layer_conflicts(tmem, layers))
			{
				String first_id = self.mods[layers[layer_conflict.first].mod_index].id_text();
				String second_id = self.mods[layers[layer_conflict.second].mod_index].id_text();
				conflicts.push({
					.relative_path = entry.relative_path,
					.first_mod_id = first_id,
					.second_mod_id = second_id,
					.reason = layer_conflict.reason,
					.chosen_winner_id = self.system.chosen_winner(entry.relative_path, first_id, second_id) ?? (String){},
				});
			}
		}
	};
	// Zig's std.mem.sort is stable: equal conflicts keep the order they were found in
	FileConflict[] sorted = conflicts.array_view();
	for (sz position = 1; position < sorted.len; position++)
	{
		FileConflict moving = sorted[position];
		sz target = position;
		while (target > 0 && conflict_less_than(&moving, &sorted[target - 1]))
		{
			sorted[target] = sorted[target - 1];
			target--;
		}
		sorted[target] = moving;
	}
	return sorted;
}

fn bool conflict_less_than(FileConflict* first, FileConflict* second) @local
{
	int path_order = compare_bytes(first.relative_path, second.relative_path);
	if (path_order != 0) return path_order < 0;
	return compare_bytes(first.first_mod_id, second.first_mod_id) < 0;
}

<* How many files several switched-on mods change (merged, or settled by a choice); for the tab's summary. *>
fn usz ModManager.count_files_shared_by_mods(&self) => @pool()
{
	LayersByPath paths = self.layers_by_path(tmem);
	usz shared_count = 0;
	foreach (&entry : paths.entries)
	{
		if (entry.layer_refs.len() > 1) shared_count++;
	}
	return shared_count;
}

<* The check before a seed is made (and before a deploy): the conflicts the player hasn't resolved yet. *>
fn ConflictValidation ModManager.validate_active_mod_conflicts(&self, Allocator allocator)
{
	FileConflict[] all_conflicts = self.evaluate_file_mutation_conflicts(allocator);
	sz unresolved_count = 0;
	foreach (conflict : all_conflicts)
	{
		if (conflict.has_chosen_winner()) continue;
		all_conflicts[unresolved_count] = conflict;
		unresolved_count++;
	}
	// the array keeps its allocation (freeing `.ptr` frees it all), as Zig's failed realloc did
	return { .unresolved_conflicts = all_conflicts[:unresolved_count] };
}

<* Keeps the player's choice: for `relative_path`, `winner_mod_id`'s bytes win over `loser_mod_id`'s. *>
fn void? ModManager.resolve_conflict(&self, String relative_path, String winner_mod_id, String loser_mod_id)
{
	self.system.record_conflict_resolution(self.gpa, relative_path, winner_mod_id, loser_mod_id);
	self.refresh_mod_states();
	self.save()!;
}

const sz MAX_DESCRIBED_REGIONS @local = 16;
const sz MAX_DESCRIBED_BYTES @local = 32;
const sz MAX_LISTED_RANGES @local = 8;

<* Bytes that may be missing (Zig's ?[]u8). *>
struct OptionalBytes @local
{
	char[] bytes;
	bool is_present;
}

fn void OptionalBytes.free(&self, Allocator allocator)
{
	if (self.is_present && self.bytes.ptr != null) alloc::free(allocator, self.bytes.ptr);
}

<*
 A readable account of one conflict down to the bytes: which bytes each mod writes, where they write the same ones, and
 what the game, the first mod and the second mod have there (hexadecimal, offsets in the decompressed file). `vanilla`
 (the game) is needed to read .zs files and the game's own bytes; without it only the offsets are listed. The text is
 made with `allocator`. Zig: describeConflictBytes.
*>
fn DString? ModManager.describe_conflict_bytes(&self, Allocator allocator, VanillaBase* vanilla, FileConflict conflict)
{
	ModManifest* first_mod = self.find_mod(conflict.first_mod_id);
	if (first_mod == null) return MOD_NOT_INSTALLED~;
	ModManifest* second_mod = self.find_mod(conflict.second_mod_id);
	if (second_mod == null) return MOD_NOT_INSTALLED~;
	ModDiff* first_diff = first_mod.find_diff(conflict.relative_path);
	if (first_diff == null) return MOD_NOT_INSTALLED~;
	ModDiff* second_diff = second_mod.find_diff(conflict.relative_path);
	if (second_diff == null) return MOD_NOT_INSTALLED~;
	String first_name = first_mod.shown_name();
	String second_name = second_mod.shown_name();

	DString text = dstring::new(allocator);
	defer catch text.free();
	text.appendf("%s\n", conflict.relative_path);
	append_what_mod_writes(&text, first_name, first_diff);
	append_what_mod_writes(&text, second_name, second_diff);

	// the decompressed files (missing when they can't be read here)
	OptionalBytes first_content;
	defer first_content.free(allocator);
	OptionalBytes second_content;
	defer second_content.free(allocator);
	OptionalBytes vanilla_content;
	defer vanilla_content.free(allocator);
	bool needs_game_to_decode = vanilla_cache::is_compressed_path(conflict.relative_path);
	if (vanilla != null)
	{
		first_content = self.read_decoded_mod_file(allocator, vanilla, first_mod, conflict.relative_path)!;
		second_content = self.read_decoded_mod_file(allocator, vanilla, second_mod, conflict.relative_path)!;
		vanilla_cache::DecodedFile? vanilla_file = vanilla.read_decoded(allocator, conflict.relative_path);
		if (catch failure = vanilla_file)
		{
			if (failure != gamefiles::FILE_NOT_FOUND) return failure~;
		}
		else
		{
			vanilla_content = { .bytes = vanilla_file.data, .is_present = true };
		}
	}
	else if (!needs_game_to_decode)
	{
		first_content = { .bytes = self.read_stored_mod_file(allocator, first_mod, conflict.relative_path)!, .is_present = true };
		second_content = { .bytes = self.read_stored_mod_file(allocator, second_mod, conflict.relative_path)!, .is_present = true };
	}

	// the bytes to show: both mods' shared ranges, or, when one replaces the whole file or both add it, where the two
	// versions differ
	OffsetRange[] shown_ranges;
	defer if (shown_ranges.ptr != null) alloc::free(allocator, shown_ranges.ptr);
	switch (conflict.reason)
	{
		case OVERLAPPING_RANGES:
			shown_ranges = diff_engine::range_list_intersection(allocator, first_diff.mutated_ranges.array_view(), second_diff.mutated_ranges.array_view());
			text.appendf("Both write %d %s:\n", shown_ranges.len, shown_ranges.len == 1 ? "region" : "regions");
		case WHOLE_FILE_REPLACED:
		case SAME_NEW_ASSET:
			if (!first_content.is_present)
			{
				text.append("Choose your game on the General Settings tab to see the bytes.\n");
				return text;
			}
			if (!second_content.is_present) return text;
			char[] first_bytes = first_content.bytes;
			char[] second_bytes = second_content.bytes;
			text.appendf("Sizes: %s %d bytes, %s %d bytes", first_name, first_bytes.len, second_name, second_bytes.len);
			if (vanilla_content.is_present) text.appendf(", the game %d bytes", vanilla_content.bytes.len);
			text.append("\n");
			sz shared_length = min(first_bytes.len, second_bytes.len);
			char[] first_part = first_bytes[:shared_length];
			diff_engine::FileMutation differences = diff_engine::compute_file_mutation(allocator, &first_part, second_bytes[:shared_length]);
			shown_ranges = differences.ranges;
			if (first_bytes.len != second_bytes.len)
			{
				text.appendf("The two versions have different sizes; where their first %d bytes differ:\n", shared_length);
			}
			else
			{
				text.appendf("Where the two versions differ (%d %s):\n", shown_ranges.len, shown_ranges.len == 1 ? "region" : "regions");
			}
	}
	sz name_width = max(max(first_name.len, second_name.len), (sz)"the game".len);
	foreach (range : shown_ranges[:min(shown_ranges.len, MAX_DESCRIBED_REGIONS)])
	{
		text.appendf("\n  0x%08X to 0x%08X  (%d bytes)\n", range.start, range.end_offset() - 1, range.length);
		if (vanilla_content.is_present) append_bytes_line(&text, "the game", name_width, vanilla_content.bytes, range);
		if (first_content.is_present) append_bytes_line(&text, first_name, name_width, first_content.bytes, range);
		if (second_content.is_present) append_bytes_line(&text, second_name, name_width, second_content.bytes, range);
	}
	if (shown_ranges.len > MAX_DESCRIBED_REGIONS) text.appendf("\n  and %d more regions\n", shown_ranges.len - MAX_DESCRIBED_REGIONS);
	if (!first_content.is_present && needs_game_to_decode) text.append("\nChoose your game on the General Settings tab to see the bytes themselves.\n");
	return text;
}

<*
 The two mods' versions of a conflicting file as texts to compare side by side (version_text.c3): the first mod's on the
 left, the second's on the right. Allocated with `allocator`. Fails with GAME_NEEDED_FOR_MERGE when the versions can't
 be read here: a .zs file without the game's dictionaries (`vanilla` null), or one they can't open. Written in C3
 (0.9.0), for the conflict resolver's diff view.
*>
fn VersionTexts? ModManager.conflict_version_texts(&self, Allocator allocator, VanillaBase* vanilla, FileConflict conflict) => @pool()
{
	ModManifest* first_mod = self.find_mod(conflict.first_mod_id);
	if (first_mod == null) return MOD_NOT_INSTALLED~;
	ModManifest* second_mod = self.find_mod(conflict.second_mod_id);
	if (second_mod == null) return MOD_NOT_INSTALLED~;
	char[] first_bytes;
	char[] second_bytes;
	if (vanilla != null)
	{
		OptionalBytes first_content = self.read_decoded_mod_file(tmem, vanilla, first_mod, conflict.relative_path)!;
		OptionalBytes second_content = self.read_decoded_mod_file(tmem, vanilla, second_mod, conflict.relative_path)!;
		if (!first_content.is_present || !second_content.is_present) return GAME_NEEDED_FOR_MERGE~;
		first_bytes = first_content.bytes;
		second_bytes = second_content.bytes;
	}
	else
	{
		if (vanilla_cache::is_compressed_path(conflict.relative_path)) return GAME_NEEDED_FOR_MERGE~;
		first_bytes = self.read_stored_mod_file(tmem, first_mod, conflict.relative_path)!;
		second_bytes = self.read_stored_mod_file(tmem, second_mod, conflict.relative_path)!;
	}
	return version_text::make_version_texts(allocator, first_bytes, second_bytes);
}

fn void append_what_mod_writes(DString* text, String mod_name, ModDiff* diff) @local
{
	switch (diff.is_evaluated ? diff.kind : MutationKind.WHOLE_FILE)
	{
		case NEW_ASSET: text.appendf("%s adds this file (the game has none).\n", mod_name);
		case WHOLE_FILE: text.appendf("%s replaces the whole file.\n", mod_name);
		case UNCHANGED: text.appendf("%s leaves it as the game has it.\n", mod_name);
		case BYTE_RANGES:
			OffsetRange[] ranges = diff.mutated_ranges.array_view();
			ulong total_bytes = 0;
			foreach (range : ranges) total_bytes += range.length;
			text.appendf("%s writes %d bytes in %d %s:", mod_name, total_bytes, ranges.len, ranges.len == 1 ? "region" : "regions");
			foreach (range : ranges[:min(ranges.len, MAX_LISTED_RANGES)])
			{
				text.appendf(" 0x%X-0x%X", range.start, range.end_offset() - 1);
			}
			if (ranges.len > MAX_LISTED_RANGES) text.appendf(" and %d more", ranges.len - MAX_LISTED_RANGES);
			text.append("\n");
	}
}

<* "    Mod name   AA BB CC ..." for the bytes of `range` (at most MAX_DESCRIBED_BYTES). *>
fn void append_bytes_line(DString* text, String name, sz name_width, char[] content, OffsetRange range) @local
{
	text.appendf("    %s", name);
	for (sz column = name.len; column < name_width; column++) text.append_char(' ');
	text.append("  ");
	sz start = (sz)min(range.start, (ulong)content.len);
	sz end = (sz)min(min(range.end_offset(), (ulong)content.len), range.start + (ulong)MAX_DESCRIBED_BYTES);
	if (start >= end)
	{
		text.append("(file ends before this)\n");
		return;
	}
	foreach (index, byte : content[start..end - 1])
	{
		if (index > 0) text.append_char(' ');
		text.appendf("%02X", byte);
	}
	if (range.length > (ulong)MAX_DESCRIBED_BYTES) text.append(" ...");
	text.append("\n");
}

fn char[]? ModManager.read_stored_mod_file(&self, Allocator allocator, ModManifest* mod, String relative_path)
{
	String path = self.mod_file_path_in(allocator, mod, relative_path);
	defer alloc::free(allocator, path.ptr);
	return fs::read_all(allocator, path);
}

<* A mod's file decompressed; missing (not a fault) when it is a .zs the game's dictionaries can't open. *>
fn OptionalBytes? ModManager.read_decoded_mod_file(&self, Allocator allocator, VanillaBase* vanilla, ModManifest* mod, String relative_path)
{
	char[] stored = self.read_stored_mod_file(allocator, mod, relative_path)!;
	vanilla_cache::DecodedFile? decoded = vanilla.decode(allocator, relative_path, stored);
	if (catch failure = decoded)
	{
		// a .zs the game's dictionaries can't open: its bytes can't be shown
		if (failure == bytes::INVALID_DATA || failure == zstd::UNKNOWN_DICTIONARY) return { .is_present = false };
		return failure~;
	}
	return { .bytes = decoded.data, .is_present = true };
}

<* Sets each mod's state from the conflicts (switched-on mods with an unresolved one show it). *>
fn void ModManager.refresh_mod_states(&self)
{
	foreach (&mod : self.mods)
	{
		if (mod.state == HAS_UNRESOLVED_CONFLICT) mod.state = ENABLED;
	}
	// one seed on at most (register_seed's rule; lists saved before it can have several): the newest, the highest
	// priority, stays on
	ModManifest* seed_kept_on = null;
	foreach (&mod : self.mods)
	{
		if (!mod.is_seed() || mod.state != ENABLED) continue;
		if (seed_kept_on == null || mod.priority > seed_kept_on.priority) seed_kept_on = mod;
	}
	foreach (&mod : self.mods)
	{
		if (mod.is_seed() && mod.state == ENABLED && mod != seed_kept_on) mod.state = DISABLED;
	}
	ConflictValidation validation = self.validate_active_mod_conflicts(self.gpa);
	defer if (validation.unresolved_conflicts.ptr != null) alloc::free(self.gpa, validation.unresolved_conflicts.ptr);
	foreach (conflict : validation.unresolved_conflicts)
	{
		foreach (mod_id : (String[2]){ conflict.first_mod_id, conflict.second_mod_id })
		{
			ModManifest* mod = self.find_mod(mod_id);
			if (mod != null) mod.state = HAS_UNRESOLVED_CONFLICT;
		}
	}
}

// --------------------------------------------------------------------------------------------- switching, ordering

fn void? ModManager.set_mod_enabled(&self, String mod_id, bool enabled)
{
	ModManifest* mod = self.find_mod(mod_id);
	if (mod == null) return MOD_NOT_INSTALLED~;
	mod.state = enabled ? ENABLED : DISABLED;
	self.refresh_mod_states();
	self.save()!;
}

<* The list renumbered top to bottom so every mod has its own priority. *>
fn void ModManager.renumber_priorities(&self)
{
	uint count = (uint)self.mods.len();
	foreach (position, &mod : self.mods) mod.priority = count - (uint)position;
}

<* Moves a mod one place up (higher priority) or down the list. *>
fn void? ModManager.move_mod_priority(&self, String mod_id, PriorityDirection direction)
{
	sz index = self.find_mod_index(mod_id)!;
	sz other_index;
	switch (direction)
	{
		case UP:
			if (index == 0) return;
			other_index = index - 1;
		case DOWN:
			if (index + 1 >= self.mods.len()) return;
			other_index = index + 1;
	}
	self.mods.swap(index, other_index);
	self.renumber_priorities();
	self.save()!;
}

<*
 Moves a mod to `new_position` in the list (0: the top, the highest priority), as dragging it there in the window does.
 The list is renumbered so every mod keeps its own priority.
*>
fn void? ModManager.move_mod_to_position(&self, String mod_id, usz new_position)
{
	sz index = self.find_mod_index(mod_id)!;
	sz target = (sz)min(new_position, (usz)self.mods.len() - 1);
	if (target == index) return;
	ModManifest moved = self.mods[index];
	self.mods.remove_at(index);
	self.mods.insert_at(target, moved);
	self.renumber_priorities();
	self.save()!;
}

<*
 Uninstalls a mod: its deployed files leave the mods folder (the next deploy, which the caller runs with
 `deploy_merged_mod_assets`; this one already stops deploying it), its backup folder, its merged files and its diffs
 are deleted, and the player's choices that name it are forgotten.
*>
fn void? ModManager.uninstall_mod(&self, String mod_id) => @pool()
{
	sz index = self.find_mod_index(mod_id)!;
	if (self.mods[index].is_seed()) self.restore_all_overlays_of_seed(mod_id);
	ModManifest removed = self.mods[index];
	self.mods.remove_at(index);
	defer removed.free();
	// merged files that used one of its files
	foreach (&diff : removed.diffs)
	{
		(void)fs::delete_tree(self.merged_folder_of(tmem, diff.relative_path.str_view()));
	}
	fs::delete_tree(self.mod_folder_path(tmem, removed.id_text()))!;
	self.diff_index.evict_mod(removed.id_text());
	self.system.forget_resolutions_of(removed.id_text());
	foreach (state_index, &state : self.system.mod_states)
	{
		if (state.mod_id.str_view() != removed.id_text()) continue;
		state.mod_id.free();
		self.system.mod_states.remove_at(state_index);
		break;
	}
	self.refresh_mod_states();
	self.save()!;
}

<*
 Removes a mod safely (written in C3, 0.9.0): the game's mods folder first, then the mod. It is switched off and the
 mods are put into the game again (`deploy_merged_mod_assets`): its files leave the mods folder, and where it replaced
 the game's own file or another mod's, that comes back (another mod's version, or a merge without it, or nothing:
 the game's own file). Only once that worked is it uninstalled (`uninstall_mod`: its kept copy, merges and diffs go).
 When the deploy fails (a conflict left unresolved between other mods, the game needed for a merge, a file the game
 keeps open), the mod is switched back as it was and stays installed: nothing is removed, and `progress` says why.
 Returns what the deploy did.
*>
fn DeployReport? ModManager.remove_mod_safely(&self, String mod_id, String mods_folder, CodeTargets code_targets,
	VanillaBase* vanilla, Progress* progress)
{
	ModManifest* mod = self.find_mod(mod_id);
	if (mod == null) return MOD_NOT_INSTALLED~;
	bool was_switched_on = mod.state != DISABLED;
	if (was_switched_on) self.set_mod_enabled(mod_id, false)!;
	DeployReport? report = self.deploy_merged_mod_assets(mods_folder, code_targets, vanilla, progress);
	if (catch failure = report)
	{
		// why ignored: the switch is only put back as it was; the failure reported is the deploy's
		if (was_switched_on) (void)self.set_mod_enabled(mod_id, true);
		return progress.fail(failure, "%s Nothing was removed: the mod stays installed.", progress.failure_message())~;
	}
	self.uninstall_mod(mod_id)!;
	return report;
}

<*
 Takes each of `folder_names` (folders of `mods_folder` the manager had deployed into) that is no longer there out of
 the mod list of the Longshot Nightly profile `mods_folder` belongs to (profile.json), so the profile doesn't keep a
 mod that is gone. Nothing for another kind of mods folder; a profile that can't be changed is left as it is (Longshot
 drops a missing mod from its own list).
*>
fn void forget_vanished_folders_in_nightly_profile(Allocator allocator, String mods_folder, String[] folder_names) @local
{
	if (mods_folder.len == 0) return;
	String? nightly_profile = modsfolders::longshot_nightly_profile_of(allocator, mods_folder);
	if (catch nightly_profile) return;
	foreach (folder_name : folder_names)
	{
		if (fs::exists(fs::join(allocator, mods_folder, folder_name))) continue;
		(void)longshot::remove_mod_from_profile(nightly_profile, folder_name, longshot::mod_id_of(allocator, folder_name));
	}
}

// --------------------------------------------------------------------------------------------------------------- seeds

<*
 Adds a seed the generator made (or updates it after a rebuild): its files are listed from `seed_folder`'s romfs where
 they are (not copied) and compared with the game. A new seed goes on top of the list, switched on (the generator just
 made it the seed the game loads). Returns its id (a view of the manager's record).
*>
fn String? ModManager.register_seed(&self, String seed_name, String seed_folder, VanillaBase* vanilla, Progress* progress) => @pool()
{
	Allocator gpa = self.gpa;
	DString id_text = seed_id_for(tmem, seed_name);
	String seed_id = id_text.str_view();

	List{String} relative_paths;
	relative_paths.init(tmem);
	collect_files_below(tmem, fs::join(tmem, seed_folder, manifest::ROMFS_FOLDER_NAME), "", &relative_paths);
	if (relative_paths.len() == 0)
	{
		return progress.fail(archive::NO_ROMFS_IN_ARCHIVE, "The seed folder %s has no romfs files.", seed_folder)~;
	}

	bool is_new = self.find_mod(seed_id) == null;
	if (is_new)
	{
		ModManifest seed;
		seed.init(gpa, seed_id, seed_name);
		seed.kind = SEED;
		seed.seed_name.append(seed_name);
		seed.state = ENABLED;
		seed.priority = self.highest_priority() + 1;
		self.mods.push(seed);
		self.system.mod_states.push({ .mod_id = dstring::new(gpa, seed_id), .enabled = true, .priority = seed.priority });
	}
	else
	{
		// rebuilt: files the generator wrote again hold none of the merges any more
		self.forget_rewritten_seed_overlays(seed_id, seed_folder);
	}
	// the game plays one seed at a time: the seed just made is the one on, every other seed is switched off (a plain
	// output folder has no switched-off place the generator could move them to, so the list would keep two seeds on,
	// and every file of theirs would be a conflict between them)
	foreach (&other : self.mods)
	{
		if (other.is_seed() && other.id_text() != seed_id) other.state = DISABLED;
	}
	sz seed_index = self.find_mod_index(seed_id)!!; // proven: found or appended above
	ModManifest* seed = &self.mods[seed_index];
	seed.state = ENABLED;
	seed.linked_folder.clear();
	seed.linked_folder.append(seed_folder);
	foreach (&diff : seed.diffs) diff.free();
	seed.diffs.clear();
	foreach (relative_path : relative_paths) seed.diffs.push(new_mod_diff(gpa, relative_path, {}, WHOLE_FILE, false));
	fs::make_path(self.mod_folder_path(tmem, seed_id))!;
	self.evaluate_diffs_of_mod(seed_index, vanilla, progress, true)!;
	self.save_mod_manifest(&self.mods[seed_index])!;
	self.sort_by_priority();
	self.refresh_mod_states();
	self.save()!;
	return self.mods[self.find_mod_index(seed_id)!!].id_text(); // proven: registered above
}

<*
 Follows the seeds' folders (the generator and Play This Seed rename them when they switch seeds): each seed entry
 gets its folder and on/off state from `locations`; a seed whose folder is gone is removed from the list.
*>
fn void? ModManager.update_seed_locations(&self, SeedLocation[] locations) => @pool()
{
	sz index = 0;
	while (index < self.mods.len())
	{
		ModManifest* seed = &self.mods[index];
		if (!seed.is_seed())
		{
			index++;
			continue;
		}
		SeedLocation found;
		bool is_found = false;
		foreach (location : locations)
		{
			if (location.seed_name == seed.seed_name.str_view() && location.folder.len > 0)
			{
				found = location;
				is_found = true;
			}
		}
		if (is_found)
		{
			bool folder_moved = seed.linked_folder.str_view() != found.folder;
			seed.linked_folder.clear();
			seed.linked_folder.append(found.folder);
			// the folder is kept in its manifest.json, so the next start (or the command-line tool) finds it
			if (folder_moved) self.save_mod_manifest(seed)!;
			seed.state = found.is_switched_on ? ENABLED : DISABLED;
			index++;
		}
		else if (seed.linked_folder.len() > 0 && fs::is_dir(seed.linked_folder.str_view()))
		{
			// not in these places (another output folder is chosen): left as it is
			index++;
		}
		else
		{
			// the seed was deleted: nothing of it to put back, its entry goes
			String seed_id = seed.id_text().copy(tmem);
			self.drop_seed_overlay_records(seed_id);
			if (catch failure = self.uninstall_mod(seed_id))
			{
				if (failure != MOD_NOT_INSTALLED) return failure~;
				index++;
			}
		}
	}
	self.refresh_mod_states();
	self.save()!;
}

<* Gives a mod the name the window shows ("" puts its own name back). Its id and folders keep the original. *>
fn void? ModManager.rename_mod(&self, String mod_id, String shown_name)
{
	ModManifest* mod = self.find_mod(mod_id);
	if (mod == null) return MOD_NOT_INSTALLED~;
	String trimmed = shown_name.trim(" \t\r\n");
	// copied first: `shown_name` may be the mod's own custom name
	String kept = trimmed.copy(mem);
	defer alloc::free(mem, kept.ptr);
	mod.custom_name.clear();
	if (kept != mod.display_name.str_view()) mod.custom_name.append(kept);
	self.save_mod_manifest(mod)!;
}

<* True when `path` holds a file whose BLAKE3 is `digest`. *>
fn bool file_has_digest(String path, char[32] digest) @local
{
	char[]? content = fs::read_all(mem, path);
	if (catch content) return false;
	defer alloc::free(mem, content.ptr);
	return hash::blake3_digest(content) == digest;
}

struct SeedOverlayParts @local
{
	String seed_id;
	String relative_path;
}

<* The seed and romfs path of a seed overlay record ("seed:<id>/<path>"); false when it isn't one. *>
fn bool split_seed_overlay_path(String path_in_record, SeedOverlayParts* parts) @local
{
	if (!is_seed_overlay_path(path_in_record)) return false;
	String rest = path_in_record[manifest::SEED_OVERLAY_PREFIX.len..];
	sz? slash = rest.index_of_char('/');
	if (catch slash) return false;
	*parts = { .seed_id = rest[:slash], .relative_path = rest[slash + 1..] };
	return true;
}

<*
 Puts a seed's own version of a file back where a merge was written (the record `deployed`). True when it was put
 back. When the seed's file is no longer the merge (the generator wrote the seed again), the new file stays and only
 the kept original is dropped. Zig: restoreSeedOverlay.
*>
fn bool ModManager.restore_seed_overlay(&self, manifest::DeployedFile* deployed) => @pool()
{
	SeedOverlayParts parts;
	if (!split_seed_overlay_path(deployed.path_in_mods_folder.str_view(), &parts)) return false;
	ModManifest* seed = self.find_mod(parts.seed_id);
	if (seed == null) return false;
	String original_path = self.seed_original_path(tmem, parts.seed_id, parts.relative_path);
	if (!fs::is_file(original_path)) return false;
	defer (void)fs::delete_file(original_path);
	if (seed.linked_folder.len() == 0) return false;
	String target_path = fs::join(tmem, seed.linked_folder.str_view(), manifest::ROMFS_FOLDER_NAME, parts.relative_path);
	if (!file_has_digest(target_path, deployed.written_digest)) return false;
	if (catch fs::copy_file(original_path, target_path)) return false;
	return true;
}

<* Puts back every file of seed `seed_id` a merge was written into (it is being removed from the list). *>
fn void ModManager.restore_all_overlays_of_seed(&self, String seed_id)
{
	foreach (&file : self.system.deployment.files)
	{
		SeedOverlayParts parts;
		if (!split_seed_overlay_path(file.path_in_mods_folder.str_view(), &parts)) continue;
		if (parts.seed_id == seed_id) self.restore_seed_overlay(file);
	}
	self.drop_seed_overlay_records(seed_id);
}

<* Forgets the records of merges written into seed `seed_id` (put back, or the seed is gone). *>
fn void ModManager.drop_seed_overlay_records(&self, String seed_id)
{
	sz index = 0;
	while (index < self.system.deployment.files.len())
	{
		manifest::DeployedFile* file = &self.system.deployment.files[index];
		SeedOverlayParts parts;
		if (!split_seed_overlay_path(file.path_in_mods_folder.str_view(), &parts) || parts.seed_id != seed_id)
		{
			index++;
			continue;
		}
		file.free();
		self.system.deployment.files.remove_at(index);
	}
}

<*
 After a rebuild: the files of `seed_folder` that no longer hold the merge the manager wrote are the seed's new own
 files, so their kept originals and records go (the next deploy merges into them again).
*>
fn void ModManager.forget_rewritten_seed_overlays(&self, String seed_id, String seed_folder) => @pool()
{
	sz index = 0;
	while (index < self.system.deployment.files.len())
	{
		manifest::DeployedFile* file = &self.system.deployment.files[index];
		SeedOverlayParts parts;
		if (!split_seed_overlay_path(file.path_in_mods_folder.str_view(), &parts))
		{
			index++;
			continue;
		}
		String target_path = fs::join(tmem, seed_folder, manifest::ROMFS_FOLDER_NAME, parts.relative_path);
		if (parts.seed_id != seed_id || file_has_digest(target_path, file.written_digest))
		{
			index++;
			continue;
		}
		(void)fs::delete_file(self.seed_original_path(tmem, seed_id, parts.relative_path));
		file.free();
		self.system.deployment.files.remove_at(index);
	}
}

<* mods/merged/<first 16 hex digits of the path's BLAKE3>: where merged versions of one game file are kept. *>
fn String ModManager.merged_folder_of(&self, Allocator allocator, String relative_path)
{
	char[64] path_hex = hash::hex_lower(hash::blake3_digest(relative_path));
	return fs::join(allocator, self.root_folder.str_view(), manifest::MERGED_FOLDER_NAME, (String)path_hex[:16]);
}

// ----------------------------------------------------------------------------------------------------------- deploying

<* Where a deployed file comes from. *>
enum DeploySource : char @local
{
	<* the mod's own file (backups/<id>/data/romfs/<path>) *>
	COPY,
	<* the layers to merge, in the order they are written (lowest priority / chosen loser first) *>
	MERGE,
}

struct MergeInput @local
{
	String mod_file_path;
	MutationKind kind;
	OffsetRange[] ranges;
}

<* One file to put into the mods folder. Zig: DeployJob. *>
struct DeployJob @local
{
	<* "<mod's folder>/romfs/<path>" *>
	String path_in_mods_folder;
	String target_path;
	String relative_path;
	<* copy: the mod's file's digest; merge: a digest of everything the merged file is made from *>
	char[32] content_key;
	DeploySource source;
	String copy_source;
	MergeInput[] merge_inputs;
	<* merged into a seed's own folder: where the seed's own version is kept (null String: not a seed overlay) *>
	String seed_original_path;
	<* a seed overlay: BLAKE3 of the bytes written *>
	char[32] written_digest;
	bool is_already_deployed;
	bool merged_from_cache;
	bool has_failure;
	fault failure;
}

<*
 Puts the switched-on mods into `mods_folder` (see the top of this file), on every CPU core. Files already
 there from the last deploy are kept when unchanged; files no longer wanted are removed (only ones the manager put
 there). `vanilla`: the game, needed only when files must be merged (null: no game chosen). `code_targets`: where HSML
 code mods go (`code_targets_for(mods_folder)`). Refuses while conflicts are unresolved.
*>
fn DeployReport? ModManager.deploy_merged_mod_assets(&self, String mods_folder, CodeTargets code_targets, VanillaBase* vanilla, Progress* progress) => @pool()
{
	Allocator gpa = self.gpa;
	DeployReport report;
	ConflictValidation validation = self.validate_active_mod_conflicts(tmem);
	if (!validation.is_clear())
	{
		return progress.fail(UNRESOLVED_MOD_CONFLICTS, "%d file conflicts between your mods aren't resolved yet (first: %s). Choose which mod wins on the Mod Manager tab.",
			validation.unresolved_conflicts.len, validation.unresolved_conflicts[0].relative_path)~;
	}

	String mods_folder_absolute = fs::absolute(tmem, mods_folder)!;
	String storage_absolute = fs::absolute(tmem, self.root_folder.str_view())!;
	if (mods_folder_absolute.len == 0 || fs::is_inside(storage_absolute, mods_folder_absolute) || fs::is_inside(mods_folder_absolute, storage_absolute))
	{
		return progress.fail(INVALID_MODS_FOLDER, "The output folder %s can't hold the Mod Manager's mods: it is its own storage folder. Choose the game's mods folder as the output folder (Auto Detect finds it).", mods_folder)~;
	}

	HashMap{String, bool} owned_folders = self.owned_deploy_folders(tmem, mods_folder_absolute);
	DeployJob[] jobs = self.plan_deploy_jobs(tmem, mods_folder_absolute, &owned_folders);

	// what the last deploy left there, by path: unchanged files stay
	bool same_mods_folder = fs::same_path(self.system.deployment.mods_folder.str_view(), mods_folder_absolute);
	HashMap{String, manifest::DeployedFile*} previously_deployed;
	previously_deployed.init(tmem);
	foreach (&file : self.system.deployment.files)
	{
		// a seed's merged files are where the seed is, whatever the output folder
		if (same_mods_folder || is_seed_overlay_path(file.path_in_mods_folder.str_view()))
		{
			previously_deployed.set(file.path_in_mods_folder.str_view(), file);
		}
	}
	bool has_merges = false;
	foreach (&job : jobs)
	{
		if (try deployed = previously_deployed.get(job.path_in_mods_folder))
		{
			bool still_there = job.seed_original_path.ptr != null
				? file_has_digest(job.target_path, deployed.written_digest)
				: fs::is_file(job.target_path);
			if (deployed.content_digest == job.content_key && still_there)
			{
				job.is_already_deployed = true;
				job.written_digest = deployed.written_digest;
				report.files_unchanged++;
				continue;
			}
		}
		if (job.source == MERGE) has_merges = true;
	}
	if (has_merges)
	{
		if (vanilla == null)
		{
			return progress.fail(GAME_NEEDED_FOR_MERGE, "Some of your mods change the same files, and merging them needs your game: choose it on the General Settings tab.")~;
		}
		// a compression dictionary is built on first use, which two threads must not do at the same time
		foreach (dictionary : vanilla.zstd_context.dictionaries)
		{
			if (catch vanilla.zstd_context.prepare(dictionary.name)) return mem::OUT_OF_MEMORY~;
		}
	}

	// first remove what isn't wanted any more (a file can move from a mod's folder to the merged one)
	String old_mods_folder = self.system.deployment.mods_folder.str_view();
	HashMap{String, bool} wanted_paths;
	wanted_paths.init(tmem);
	foreach (&job : jobs) wanted_paths.set(job.path_in_mods_folder, true);
	List{String} old_top_folders;
	old_top_folders.init(tmem);
	foreach (&file : self.system.deployment.files)
	{
		String top = deployed_top_folder_of(file.path_in_mods_folder.str_view());
		if (top.ptr == null) continue;
		bool is_known = false;
		foreach (known : old_top_folders)
		{
			if (known == top) is_known = true;
		}
		if (!is_known) old_top_folders.push(top);
	}
	foreach (&file : self.system.deployment.files)
	{
		String path_in_folder = file.path_in_mods_folder.str_view();
		if (is_seed_overlay_path(path_in_folder))
		{
			if (wanted_paths.has_key(path_in_folder)) continue;
			if (self.restore_seed_overlay(file)) report.files_removed++;
			continue;
		}
		if (same_mods_folder && wanted_paths.has_key(path_in_folder)) continue;
		// a code mod's file is the code deploy's (`deploy_code_mods`); every other record is a file the manager wrote
		if (path_in_folder.starts_with(manifest::PORT_FILE_PREFIX)) continue;
		if (catch fs::delete_file(fs::join(tmem, old_mods_folder, path_in_folder))) continue;
		report.files_removed++;
	}
	remove_empty_deployed_folders(tmem, old_mods_folder, old_top_folders.array_view());

	DeployPool pool = { .manager = self, .vanilla = vanilla, .jobs = jobs };
	archive::run_on_worker_threads(gpa, &pool, &deploy_pool_work, jobs.len);

	// the record is the files that are there now (a failed one isn't), so the next deploy cleans up exactly
	List{manifest::DeployedFile} new_record_files;
	new_record_files.init(gpa, 0);
	DeployJob* first_failure = null;
	foreach (&job : jobs)
	{
		if (job.has_failure)
		{
			if (first_failure == null) first_failure = job;
			continue;
		}
		if (!job.is_already_deployed)
		{
			switch (job.source)
			{
				case COPY:
					report.files_copied++;
				case MERGE:
					report.files_merged++;
					if (job.merged_from_cache) report.merged_from_cache++;
			}
		}
		new_record_files.push({
			.path_in_mods_folder = dstring::new(gpa, job.path_in_mods_folder),
			.content_digest = job.content_key,
			.written_digest = job.written_digest,
		});
	}
	CodeDeployFailure code_failure = self.deploy_code_mods(code_targets, progress, &report, &new_record_files);
	// a folder of the manager's that is gone now (its mod uninstalled or switched off) leaves a Nightly profile's list
	forget_vanished_folders_in_nightly_profile(tmem, old_mods_folder, old_top_folders.array_view());
	foreach (&file : self.system.deployment.files) file.free();
	self.system.deployment.files.free();
	self.system.deployment.files = new_record_files;
	self.system.deployment.mods_folder.clear();
	self.system.deployment.mods_folder.append(mods_folder_absolute);
	self.save()!;
	if (first_failure != null)
	{
		return progress.fail(first_failure.failure, "%s couldn't be written to the mods folder (%s).", first_failure.path_in_mods_folder,
			zig_error_name(first_failure.failure))~;
	}
	if (code_failure.has_failure)
	{
		return progress.fail(code_failure.failure, "%s couldn't be written into the game's folder (%s). Close the game first: it keeps its code mods open while it runs.",
			code_failure.target_path, zig_error_name(code_failure.failure))~;
	}
	return report;
}

<* A code mod file that couldn't be written (`has_failure` false: none). *>
struct CodeDeployFailure @local
{
	bool has_failure;
	String target_path;
	fault failure;
}

<* One code mod file in a port's folder. *>
struct PortFile @local
{
	String port_folder;
	<* "mods/<Name>/hsml/<mod>.dll", "/" between folders *>
	String port_path;
	char[32] content_digest;
}

<* "port:<port folder>|<path>": the record of a code mod file (manifest::PORT_FILE_PREFIX). *>
fn String port_record_path(Allocator allocator, String port_folder, String port_path) @local
{
	return string::format(allocator, "%s%s%c%s", manifest::PORT_FILE_PREFIX, port_folder, manifest::PORT_FILE_SEPARATOR, port_path);
}

<* The port folder and path of a code mod file's record; false when it isn't one. *>
fn bool split_port_record_path(String path_in_record, PortFile* parts) @local
{
	if (!path_in_record.starts_with(manifest::PORT_FILE_PREFIX)) return false;
	String rest = path_in_record[manifest::PORT_FILE_PREFIX.len..];
	sz? separator = rest.rindex_of_char(manifest::PORT_FILE_SEPARATOR);
	if (catch separator) return false;
	parts.port_folder = rest[:separator];
	parts.port_path = rest[separator + 1..];
	return true;
}

<* Zig's StringArrayHashMap of wanted code files: the paths in the order they were first wanted. *>
struct WantedPortFiles @local
{
	List{String} target_paths;
	List{PortFile} port_files;
	HashMap{String, sz} position_of;
}

<*
 Puts the switched-on code mods' files into every port folder of `code_targets` (one, or each build of a Longshot
 Nightly profile's version), highest in the list first when two have the same file, and takes out the code files of the
 last deploy no longer wanted. Their records are added to `record_files`. A handful of small files, so this runs on one
 thread (starting threads would take longer than the copies). Runs inside the caller's `@pool`. Zig: deployCodeMods.
*>
fn CodeDeployFailure ModManager.deploy_code_mods(&self, CodeTargets code_targets, Progress* progress, DeployReport* report,
	List{manifest::DeployedFile}* record_files)
{
	String[] port_folders = code_targets.port_folders;
	// what the last deploy put into port folders, by the file's full path (iterated in Zig's StringHashMap order)
	ZigStringMap{PortFile} previously_deployed;
	previously_deployed.init(tmem);
	foreach (&file : self.system.deployment.files)
	{
		PortFile parts;
		if (!split_port_record_path(file.path_in_mods_folder.str_view(), &parts)) continue;
		parts.content_digest = file.content_digest;
		GetOrPutResult{PortFile} slot = previously_deployed.get_or_put(fs::join(tmem, parts.port_folder, parts.port_path));
		*slot.value_ptr = parts;
	}

	// what is wanted now (the list is highest priority first: the first mod with a path wins it)
	WantedPortFiles wanted;
	wanted.target_paths.init(tmem);
	wanted.port_files.init(tmem);
	wanted.position_of.init(tmem);
	bool has_code_mod = false;
	bool has_mod_for_hsml = false;
	bool has_switch_code_mod = false;
	bool has_switch_mod_for_hsml = false;
	// a Switch module's slot ("subsdk3", lower-case) and the folder that uses it
	HashMap{String, String} module_slots;
	module_slots.init(tmem);
	foreach (&mod : self.mods)
	{
		if (!mod.is_switched_on() || !mod.is_code_mod()) continue;
		if (code_target_of(mod) == SWITCH_EMULATOR)
		{
			has_switch_code_mod = true;
			if (!code_targets.has_emulator_mods_folder()) continue;
			String emulator_folder = code_targets.emulator_mods_folder;
			foreach (&diff : mod.diffs)
			{
				String module_path = diff.relative_path.str_view();
				String target_path = fs::join(tmem, emulator_folder, module_path);
				if (archive::is_switch_module_path(module_path))
				{
					String module_folder = module_path[:module_path.index_of_char('/')!!]; // proven: a module path has folders
					if (!ascii_equal_ignoring_case(module_folder, "HSML")) has_switch_mod_for_hsml = true;
					String slot_name = ascii_lower_copy(tmem, fs::basename(module_path));
					if (try slot_folder = module_slots.get(slot_name))
					{
						if (slot_folder != module_folder)
						{
							report.module_slot_clash = true;
							progress.log("Mod Manager: %s and %s both use the exefs slot %s, so one of them won't load: rename one's exefs/%s to a slot no other mod folder uses (subsdk0 to subsdk9) in its kept files, then Reload.",
								slot_folder, module_folder, slot_name, slot_name);
						}
						else
						{
							module_slots.set(slot_name, module_folder);
						}
					}
					else
					{
						module_slots.set(slot_name, module_folder);
					}
				}
				if (wanted.position_of.has_key(target_path)) continue;
				want_port_file(&wanted, target_path, { .port_folder = emulator_folder, .port_path = module_path, .content_digest = diff.content_digest });
			}
			continue;
		}
		has_code_mod = true;
		foreach (&diff : mod.diffs)
		{
			if (diff.relative_path.str_view().starts_with("mods/")) has_mod_for_hsml = true;
		}
		foreach (port_folder : port_folders)
		{
			foreach (&diff : mod.diffs)
			{
				String target_path = fs::join(tmem, port_folder, diff.relative_path.str_view());
				if (wanted.position_of.has_key(target_path))
				{
					progress.log("Mod Manager: %s is in two code mods; the one higher in the list is used.", diff.relative_path.str_view());
					continue;
				}
				want_port_file(&wanted, target_path, { .port_folder = port_folder, .port_path = diff.relative_path.str_view(), .content_digest = diff.content_digest });
			}
		}
	}
	if (has_code_mod && port_folders.len == 0)
	{
		report.code_mods_without_port = true;
		progress.log("Mod Manager: the PC version of HSML and its mods runs only in Longshot and Triforce (built on this computer), and the output folder isn't one of their mods folders, so they weren't put in. For an emulator, install the Switch zips instead.");
	}
	if (has_switch_code_mod && !code_targets.has_emulator_mods_folder())
	{
		report.switch_mods_without_emulator = true;
		progress.log("Mod Manager: the Switch version of HSML and its mods runs only in an emulator, and the output folder isn't an emulator's mods folder, so they weren't put in. For Longshot or Triforce, install the Windows or Linux zips instead.");
	}

	// files no longer wanted: removed when they are still what the manager wrote (a file the player replaced stays)
	for (uint slot = 0; slot < previously_deployed.capacity(); slot++)
	{
		if (!previously_deployed.is_slot_used(slot)) continue;
		String full_path = previously_deployed.keys[slot];
		PortFile previous = previously_deployed.values[slot];
		if (wanted.position_of.has_key(full_path)) continue;
		if (file_has_digest(full_path, previous.content_digest))
		{
			if (catch fs::delete_file(full_path)) continue;
			report.files_removed++;
			remove_emptied_port_folders(tmem, previous.port_folder, previous.port_path);
		}
	}

	CodeDeployFailure failure;
	foreach (position, target_path : wanted.target_paths)
	{
		PortFile port_file = wanted.port_files[position];
		PortFile* previous = previously_deployed.get_ptr(target_path);
		bool was_ours = previous != null;
		if (fs::is_file(target_path))
		{
			if (file_has_digest(target_path, port_file.content_digest))
			{
				report.files_unchanged++;
				// the same file put there by hand stays the player's: not recorded, never removed
				if (was_ours) append_port_record(self.gpa, record_files, port_file);
				continue;
			}
			if (!was_ours)
			{
				report.code_files_left_alone++;
				progress.log("Mod Manager: left %s alone: a different file the Mod Manager didn't put there is in the way.", target_path);
				continue;
			}
		}
		String source_path = self.code_mod_source_path(tmem, port_file);
		fault write_failure;
		bool is_written = true;
		if (catch made = fs::make_path(fs::dirname(target_path)))
		{
			is_written = false;
			write_failure = made;
		}
		else if (catch copied = fs::copy_file(source_path, target_path))
		{
			is_written = false;
			write_failure = copied;
		}
		if (!is_written)
		{
			if (!failure.has_failure) failure = { .has_failure = true, .target_path = target_path, .failure = write_failure };
			// the old version, when it is still there, stays recorded so a later deploy can replace or remove it
			if (was_ours && fs::is_file(target_path))
			{
				PortFile kept = port_file;
				kept.content_digest = previous.content_digest;
				append_port_record(self.gpa, record_files, kept);
			}
			continue;
		}
		report.code_files_copied++;
		append_port_record(self.gpa, record_files, port_file);
	}

	// a Switch mod without HSML's module beside it has no Mod Menu
	if (has_switch_mod_for_hsml && code_targets.has_emulator_mods_folder())
	{
		String emulator_folder = code_targets.emulator_mods_folder;
		if (!fs::is_dir(fs::join(tmem, emulator_folder, "HSML", "exefs")))
		{
			report.hsml_missing = true;
			progress.log("Mod Manager: HSML itself isn't in %s: install HSML's Switch zip in the Mod Manager too, and switch HSML on once in the emulator's Add-Ons list.", emulator_folder);
		}
	}
	// a code mod without HSML itself in the port won't load
	if (has_mod_for_hsml)
	{
		foreach (port_folder : port_folders)
		{
			if (!has_hsml_core(tmem, port_folder))
			{
				report.hsml_missing = true;
				progress.log("Mod Manager: HSML itself isn't in %s: install HSML's own zip in the Mod Manager too, or the code mods won't load.", port_folder);
			}
		}
	}
	return failure;
}

fn void want_port_file(WantedPortFiles* wanted, String target_path, PortFile port_file) @local
{
	wanted.position_of.set(target_path, wanted.target_paths.len());
	wanted.target_paths.push(target_path);
	wanted.port_files.push(port_file);
}

fn String ascii_lower_copy(Allocator allocator, String text) @local
{
	String lower = text.copy(allocator);
	foreach (&character : lower) *character = ascii_lower(*character);
	return lower;
}

<* Where the code mod that has `port_file` keeps it (the first switched-on code mod with that path and digest). *>
fn String ModManager.code_mod_source_path(&self, Allocator allocator, PortFile port_file)
{
	foreach (&mod : self.mods)
	{
		if (!mod.is_switched_on() || !mod.is_code_mod()) continue;
		ModDiff* diff = mod.find_diff(port_file.port_path);
		if (diff == null) continue;
		if (diff.content_digest == port_file.content_digest) return self.mod_file_path_in(allocator, mod, port_file.port_path);
	}
	return ""; // not reached: every wanted file comes from a switched-on code mod
}

fn void append_port_record(Allocator gpa, List{manifest::DeployedFile}* record_files, PortFile port_file) @local
{
	String path = port_record_path(tmem, port_file.port_folder, port_file.port_path);
	record_files.push({ .path_in_mods_folder = dstring::new(gpa, path), .content_digest = port_file.content_digest });
}

<* The folders of `mods_folder` the last deploy wrote files into (the manager's own, by its record). In `arena`. *>
fn HashMap{String, bool} ModManager.owned_deploy_folders(&self, Allocator arena, String mods_folder)
{
	HashMap{String, bool} owned;
	owned.init(arena);
	if (!fs::same_path(self.system.deployment.mods_folder.str_view(), mods_folder)) return owned;
	foreach (&file : self.system.deployment.files)
	{
		String top = deployed_top_folder_of(file.path_in_mods_folder.str_view());
		if (top.ptr == null) continue;
		owned.set(top, true);
	}
	return owned;
}

<*
 The folder `mod`'s own files go into in `mods_folder`: its deploy folder, or "<it> (Mod Manager)" when the player has
 a folder of that name the manager didn't write (`owned`: the folders it did). In `arena`.
*>
fn String ModManager.deploy_folder_in(&self, Allocator arena, ModManifest* mod, String mods_folder, HashMap{String, bool}* owned)
{
	String name = mod.deploy_folder.len() > 0 ? mod.deploy_folder.str_view() : deploy_folder_name_for(arena, mod.display_name.str_view(), mod.id_text());
	if (owned.has_key(name)) return name;
	if (!fs::exists(fs::join(arena, mods_folder, name))) return name;
	return string::format(arena, "%s (Mod Manager)", name);
}

<* Every file the switched-on mods put into the mods folder. In `arena`. Zig: planDeployJobs. *>
fn DeployJob[] ModManager.plan_deploy_jobs(&self, Allocator arena, String mods_folder, HashMap{String, bool}* owned_folders)
{
	List{DeployJob} jobs;
	jobs.init(arena);
	LayersByPath paths = self.layers_by_path(arena);
	foreach (&entry : paths.entries)
	{
		String relative_path = entry.relative_path;
		// mods with byte-for-byte the same file count once (the highest priority one is kept)
		List{LayerRef} layer_refs;
		layer_refs.init(arena);
		foreach (layer_ref : entry.layer_refs)
		{
			char[32] digest = self.mods[layer_ref.mod_index].diffs[layer_ref.diff_index].content_digest;
			bool duplicate = false;
			foreach (kept : layer_refs)
			{
				if (self.mods[kept.mod_index].diffs[kept.diff_index].content_digest == digest) duplicate = true;
			}
			if (!duplicate) layer_refs.push(layer_ref);
		}

		// a switched-on seed among them: the merge goes into the seed's own folder (a second copy in another folder
		// would leave it to the game which one is used); the seed alone keeps its own file
		LayerRef seed_ref;
		bool has_seed = false;
		foreach (layer_ref : layer_refs)
		{
			if (self.mods[layer_ref.mod_index].is_seed())
			{
				seed_ref = layer_ref;
				has_seed = true;
			}
		}
		if (has_seed && layer_refs.len() == 1) continue;

		if (layer_refs.len() == 1)
		{
			LayerRef layer_ref = layer_refs[0];
			ModManifest* mod = &self.mods[layer_ref.mod_index];
			String mod_folder_name = self.deploy_folder_in(arena, mod, mods_folder, owned_folders);
			String path_in_folder = string::format(arena, "%s/%s/%s", mod_folder_name, manifest::ROMFS_FOLDER_NAME, relative_path);
			jobs.push({
				.path_in_mods_folder = path_in_folder,
				.target_path = fs::join(arena, mods_folder, path_in_folder),
				.relative_path = relative_path,
				.content_key = mod.diffs[layer_ref.diff_index].content_digest,
				.source = COPY,
				.copy_source = self.mod_file_path_in(arena, mod, relative_path),
			});
			continue;
		}

		// several mods: the merge order from priorities and the player's choices
		LayerRef[] refs = layer_refs.array_view();
		uint[] priorities = alloc::alloc_array(arena, uint, refs.len);
		foreach (index, layer_ref : refs) priorities[index] = self.mods[layer_ref.mod_index].priority;
		List{diff_engine::LayerPrecedence} precedences;
		precedences.init(arena);
		foreach (first, first_ref : refs)
		{
			for (sz second = first + 1; second < refs.len; second++)
			{
				String first_id = self.mods[first_ref.mod_index].id_text();
				String second_id = self.mods[refs[second].mod_index].id_text();
				String? winner_id = self.system.chosen_winner(relative_path, first_id, second_id);
				if (catch winner_id) continue;
				bool first_wins = winner_id == first_id;
				precedences.push({ .winner = first_wins ? (sz)first : (sz)second, .loser = first_wins ? (sz)second : (sz)first });
			}
		}
		sz[] order = diff_engine::order_layers_for_merge(arena, priorities, precedences.array_view());
		MergeInput[] inputs = alloc::alloc_array(arena, MergeInput, order.len);
		// the key: BLAKE3 of the path, then each input's digest and kind byte (Zig fed one hasher; the same bytes)
		List{char} key_bytes;
		key_bytes.init(arena);
		key_bytes.push_all(relative_path);
		foreach (index, layer_position : order)
		{
			LayerRef layer_ref = refs[layer_position];
			ModManifest* mod = &self.mods[layer_ref.mod_index];
			ModDiff* diff = &mod.diffs[layer_ref.diff_index];
			inputs[index] = {
				// a seed's input is always its kept original (made before the merge is written over the file)
				.mod_file_path = mod.is_seed() ? self.seed_original_path(arena, mod.id_text(), relative_path) : self.mod_file_path_in(arena, mod, relative_path),
				.kind = diff.is_evaluated ? diff.kind : MutationKind.WHOLE_FILE,
				.ranges = diff.mutated_ranges.array_view(),
			};
			key_bytes.push_all(diff.content_digest[..]);
			key_bytes.push((char)inputs[index].kind.ordinal);
		}
		char[32] content_key = hash::blake3_digest(key_bytes.array_view());
		if (has_seed)
		{
			ModManifest* seed = &self.mods[seed_ref.mod_index];
			if (seed.linked_folder.len() == 0) continue; // its folder isn't known: nothing to merge into
			jobs.push({
				.path_in_mods_folder = string::format(arena, "%s%s/%s", manifest::SEED_OVERLAY_PREFIX, seed.id_text(), relative_path),
				.target_path = fs::join(arena, seed.linked_folder.str_view(), manifest::ROMFS_FOLDER_NAME, relative_path),
				.relative_path = relative_path,
				.content_key = content_key,
				.source = MERGE,
				.merge_inputs = inputs,
				.seed_original_path = self.seed_original_path(arena, seed.id_text(), relative_path),
			});
			continue;
		}
		String path_in_folder = string::format(arena, "%s/%s/%s", MERGED_DEPLOYED_FOLDER, manifest::ROMFS_FOLDER_NAME, relative_path);
		jobs.push({
			.path_in_mods_folder = path_in_folder,
			.target_path = fs::join(arena, mods_folder, path_in_folder),
			.relative_path = relative_path,
			.content_key = content_key,
			.source = MERGE,
			.merge_inputs = inputs,
		});
	}
	return jobs.array_view();
}

<*
 Where a mod's own version of `relative_path` is: an archive mod's in backups/<id>/data/romfs, a code mod's in
 backups/<id>/data/port; a seed's in its folder, or, while another mod is merged into that file, the seed's own version
 kept in backups/<id>/originals. In `allocator`. Zig: modFilePathIn.
*>
fn String ModManager.mod_file_path_in(&self, Allocator allocator, ModManifest* mod, String relative_path)
{
	switch (mod.kind)
	{
		case ARCHIVE:
			return fs::join(allocator, self.root_folder.str_view(), manifest::BACKUPS_FOLDER_NAME, mod.id_text(),
				manifest::MOD_DATA_FOLDER_NAME, manifest::ROMFS_FOLDER_NAME, relative_path);
		case CODE:
			return fs::join(allocator, self.root_folder.str_view(), manifest::BACKUPS_FOLDER_NAME, mod.id_text(),
				manifest::MOD_DATA_FOLDER_NAME, manifest::PORT_FOLDER_NAME, relative_path);
		case SEED:
			String original = self.seed_original_path(allocator, mod.id_text(), relative_path);
			if (fs::is_file(original) || mod.linked_folder.len() == 0) return original;
			alloc::free(allocator, original.ptr);
			return fs::join(allocator, mod.linked_folder.str_view(), manifest::ROMFS_FOLDER_NAME, relative_path);
	}
}

<* backups/<seed id>/originals/romfs/<path>: the seed's own version of a file other mods are merged into. *>
fn String ModManager.seed_original_path(&self, Allocator allocator, String seed_id, String relative_path)
{
	return fs::join(allocator, self.root_folder.str_view(), manifest::BACKUPS_FOLDER_NAME, seed_id, SEED_ORIGINALS_FOLDER_NAME,
		manifest::ROMFS_FOLDER_NAME, relative_path);
}

<*
 The merged file of `job`: from mods/merged when it was made before from the same inputs, else merged now, compressed
 again with the game's dictionary when it is a .zs, and kept there. Allocated with the manager's allocator (worker
 threads). Zig: mergedFileBytes.
*>
fn char[]? ModManager.merged_file_bytes(&self, VanillaBase* vanilla, DeployJob* job, zstd::ReusableCompression* reusable) => @pool()
{
	Allocator gpa = self.gpa;
	String merged_folder = self.merged_folder_of(tmem, job.relative_path);
	char[64] key_hex = hash::hex_lower(job.content_key);
	String cached_path = fs::join(tmem, merged_folder, string::tformat("%s.bin", (String)key_hex[..]));
	if (try cached = fs::read_all(gpa, cached_path))
	{
		job.merged_from_cache = true;
		return cached;
	}

	vanilla_cache::DecodedFile? read_file = vanilla.read_decoded(gpa, job.relative_path);
	vanilla_cache::DecodedFile vanilla_file;
	bool has_vanilla_file = true;
	if (catch failure = read_file)
	{
		if (failure != gamefiles::FILE_NOT_FOUND) return failure~;
		has_vanilla_file = false;
	}
	else
	{
		vanilla_file = read_file;
	}
	defer if (has_vanilla_file) alloc::free(gpa, vanilla_file.data.ptr);
	String dictionary = has_vanilla_file ? vanilla_file.dictionary : zstd::NO_DICTIONARY;

	MergeInput[] inputs = job.merge_inputs;
	diff_engine::LayerContent[] layer_contents = alloc::alloc_array(tmem, diff_engine::LayerContent, inputs.len);
	sz decoded_count = 0;
	defer foreach (layer : layer_contents[:decoded_count]) alloc::free(gpa, layer.content.ptr);
	foreach (index, input : inputs)
	{
		char[] stored = fs::read_all(gpa, input.mod_file_path)!;
		vanilla_cache::DecodedFile decoded = vanilla.decode(gpa, job.relative_path, stored)!;
		// a new file: compressed like the mods' own copy
		if (dictionary.ptr == null && !has_vanilla_file) dictionary = decoded.dictionary;
		layer_contents[index] = { .kind = input.kind, .ranges = input.ranges, .content = decoded.data };
		decoded_count++;
	}
	char[] vanilla_bytes = has_vanilla_file ? vanilla_file.data : {};
	char[] merged = diff_engine::synthesize_merged_file(gpa, has_vanilla_file ? &vanilla_bytes : null, layer_contents);
	char[] output = merged;
	if (vanilla_cache::is_compressed_path(job.relative_path))
	{
		defer alloc::free(gpa, merged.ptr);
		char[]? compressed = vanilla.zstd_context.compress_reusing(gpa, merged, dictionary, reusable);
		if (catch failure = compressed)
		{
			if (failure == mem::OUT_OF_MEMORY || failure == zstd::UNKNOWN_DICTIONARY) return failure~;
			return zstd::COMPRESS_FAILED~;
		}
		output = compressed;
	}
	// kept for the next deploy (best-effort: a merge that isn't cached is only made again)
	if (catch fs::make_path(merged_folder)) return output;
	(void)fs::write_atomic(cached_path, output);
	return output;
}

struct DeployPool @local
{
	ModManager* manager;
	VanillaBase* vanilla;
	DeployJob[] jobs;
	Atomic{usz} next_job;
}

fn void deploy_pool_work(void* context) @local
{
	DeployPool* pool = context;
	zstd::ReusableCompression reusable;
	defer reusable.free();
	while (true)
	{
		usz job_index = pool.next_job.add(1, RELAXED);
		if (job_index >= pool.jobs.len) return;
		DeployJob* job = &pool.jobs[job_index];
		if (job.is_already_deployed) continue;
		if (catch failure = deploy_one(pool, job, &reusable))
		{
			job.has_failure = true;
			job.failure = failure;
		}
	}
}

<* Zig: DeployPool.deployOne. *>
fn void? deploy_one(DeployPool* pool, DeployJob* job, zstd::ReusableCompression* reusable) @local
{
	fs::make_path(fs::dirname(job.target_path))!;
	switch (job.source)
	{
		case COPY:
			fs::copy_file(job.copy_source, job.target_path)!;
		case MERGE:
			if (pool.vanilla == null) return GAME_NEEDED_FOR_MERGE~;
			if (job.seed_original_path.ptr != null)
			{
				// the seed's own version is kept before anything is written over it (once: a second merge into the
				// same file finds it already kept)
				if (!fs::is_file(job.seed_original_path))
				{
					fs::make_path(fs::dirname(job.seed_original_path))!;
					fs::copy_file(job.target_path, job.seed_original_path)!;
				}
			}
			char[] merged = pool.manager.merged_file_bytes(pool.vanilla, job, reusable)!;
			defer alloc::free(pool.manager.gpa, merged.ptr);
			fs::write_atomic(job.target_path, merged)!;
			if (job.seed_original_path.ptr != null) job.written_digest = hash::blake3_digest(merged);
	}
}

<* backups/<seed id>/originals: a seed's own versions of the files other mods are merged into. *>
const String SEED_ORIGINALS_FOLDER_NAME @local = "originals";

fn bool is_seed_overlay_path(String path_in_record) @local => path_in_record.starts_with(manifest::SEED_OVERLAY_PREFIX);

// ------------------------------------------------------------------------------------------------------------ helpers

<* A seed's id from its name: "seed-abc123" for GoT_ABC123 or GogglesOfTruth_ABC123 (lower-case letters, digits and "-"). *>
fn DString seed_id_for(Allocator allocator, String seed_name)
{
	String short_name = longshot::seed_name_without_prefix(seed_name);
	DString id = dstring::new(allocator, "seed-");
	foreach (character : short_name)
	{
		id.append_char(is_ascii_alphanumeric(character) ? ascii_lower(character) : '-');
	}
	return id;
}

fn bool is_ascii_alphanumeric(char character) @local
{
	return (character >= '0' && character <= '9') || (character >= 'a' && character <= 'z') || (character >= 'A' && character <= 'Z');
}

<* Every file below `root`/`relative` (paths relative to `root`, "/" between folders), added to `out` (in `arena`). *>
fn void collect_files_below(Allocator arena, String root, String relative, List{String}* out) @local
{
	String folder = relative.len == 0 ? root : fs::join(arena, root, relative);
	String[]? names = fs::list_dir_sorted(arena, folder);
	if (catch names) return;
	foreach (name : names)
	{
		String child = relative.len == 0 ? name.copy(arena) : string::format(arena, "%s/%s", relative, name);
		if (fs::is_dir(fs::join(arena, root, child)))
		{
			collect_files_below(arena, root, child, out);
		}
		else
		{
			out.push(child);
		}
	}
}

<*
 After a code mod file was removed from a port: its folders that are empty now go too ("mods/<Name>/hsml", then
 "mods/<Name>"), but never the port folder itself, nor its "mods" and "bin" folders (the game's own).
*>
fn void remove_emptied_port_folders(Allocator arena, String port_folder, String port_path) @local
{
	String folder_path = fs::dirname(port_path);
	while (folder_path.len > 0 && folder_path != ".")
	{
		bool is_top = true;
		foreach (character : folder_path)
		{
			if (character == '/' || character == '\\') is_top = false;
		}
		if (is_top && (ascii_equal_ignoring_case(folder_path, "mods") || ascii_equal_ignoring_case(folder_path, "bin"))) return;
		String folder = fs::join(arena, port_folder, folder_path);
		String[]? names = fs::list_dir(arena, folder);
		if (catch names) return;
		if (names.len > 0) return;
		if (catch fs::delete_tree(folder)) return;
		if (is_top) return;
		folder_path = fs::dirname(folder_path);
	}
}

<* True when HSML itself is in `port_folder` (its core library, Windows or Linux). *>
fn bool has_hsml_core(Allocator arena, String port_folder) @local
{
	foreach (core_path : (String[2]){ "hsml/hsml.dll", "hsml/libhsml.so" })
	{
		if (fs::is_file(fs::join(arena, port_folder, core_path))) return true;
	}
	return false;
}

struct HsmlModInfo @local
{
	String name;
	String version;
}

<*
 The name and version in an HSML package's mod.txt ("name = My Mod", "version = 1.0.0") when it holds exactly one, else
 empty texts. `port_paths` are the package's files below `files_root`. Allocated in `arena`.
*>
fn HsmlModInfo read_hsml_mod_info(Allocator arena, String files_root, String[] port_paths) @local
{
	String mod_txt_path;
	foreach (port_path : port_paths)
	{
		if (!ascii_equal_ignoring_case(fs::basename(port_path), "mod.txt")) continue;
		if (mod_txt_path.ptr != null) return { "", "" }; // several mods in one package
		mod_txt_path = port_path;
	}
	if (mod_txt_path.ptr == null) return { "", "" };
	char[]? text = fs::read_all(arena, fs::join(arena, files_root, mod_txt_path));
	if (catch text) return { "", "" };
	return { .name = mod_txt_value((String)text, "name"), .version = mod_txt_value((String)text, "version") };
}

<* The value of `key` in a mod.txt ("key = value" lines; "#" starts a comment line), or "". *>
fn String mod_txt_value(String text, String key)
{
	sz line_start = 0;
	while (line_start <= text.len)
	{
		sz line_end = line_start;
		while (line_end < text.len && text[line_end] != '\n') line_end++;
		String line = text[line_start:line_end - line_start].trim(" \t\r");
		line_start = line_end + 1;
		if (line.len == 0 || line[0] == '#') continue;
		sz? equals = line.index_of_char('=');
		if (catch equals) continue;
		if (!ascii_equal_ignoring_case(line[:equals].trim(" \t"), key)) continue;
		return line[equals + 1..].trim(" \t");
	}
	return "";
}

<*
 Where HSML code mods go for mods folder `mods_folder` (HSML's own install steps):
   - a PC port's: the port's root folder, the one holding the game program (or its bin folder): Longshot, each build of
     a Longshot Nightly profile's version, Triforce. Found as the checklist overlay finds it (platform/overlayinstall);
     none while the game isn't built.
   - an emulator's load/0400486024DEC000: that folder itself, where each module folder goes beside HSML's.
 In `allocator` (scratch memory is fine).
*>
fn CodeTargets code_targets_for(Allocator allocator, ProgramEnvironment* environment, String mods_folder)
{
	if (mods_folder.len == 0) return {};
	if (try target = saves::target_for(allocator, environment, mods_folder))
	{
		if (target.kind == EMULATOR) return { .emulator_mods_folder = target.mods };
	}
	// every fault is a refusal here (Zig: anything but OutOfMemory, which stops the C3 program)
	overlayinstall::OverlayTarget? target = overlayinstall::target_for(allocator, environment, mods_folder);
	if (catch target) return {};
	String[] absolute_folders = alloc::alloc_array(allocator, String, target.game_folders.len);
	foreach (index, folder : target.game_folders) absolute_folders[index] = fs::absolute(allocator, folder) ?? folder;
	return { .port_folders = absolute_folders };
}

<* Where a code mod goes: the Switch build's files are exefs module folders. *>
fn archive::CodeModTarget code_target_of(ModManifest* mod)
{
	foreach (&diff : mod.diffs)
	{
		if (archive::is_switch_module_path(diff.relative_path.str_view())) return SWITCH_EMULATOR;
	}
	return PC_PORT;
}

<*
 A mod's folder name in the game's mods folder, from its name (`display_name`): the characters a folder name can't have
 become spaces, and a leading "_", "-" or "." (a switched-off folder) and trailing dots and spaces go. A name a
 randomizer seed or the merged folder has gets "Mod " in front; an empty one is the mod's id. In `allocator`.
*>
fn String deploy_folder_name_for(Allocator allocator, String display_name, String mod_id)
{
	char[] cleaned = alloc::alloc_array(tmem, char, display_name.len);
	foreach (index, character : display_name)
	{
		bool is_forbidden = character < 0x20;
		foreach (forbidden : "<>:\"/\\|?*")
		{
			if (character == forbidden) is_forbidden = true;
		}
		cleaned[index] = is_forbidden ? ' ' : character;
	}
	String name = ((String)cleaned).trim(" ");
	name = name.trim_left("_-. ");
	name = name.trim_right(". ");
	if (name.len == 0) return mod_id.copy(allocator);
	foreach (taken_prefix : (String[4]){ longshot::MOD_PREFIX, longshot::LEGACY_MOD_PREFIX, longshot::PRE_RENAME_MOD_PREFIX, DEPLOYED_FOLDER_PREFIX })
	{
		if (ascii_starts_with_ignoring_case(name, taken_prefix)) return string::format(allocator, "Mod %s", name);
	}
	return name.copy(allocator);
}

<*
 The first folder of a deployment record's path ("Fierce Deity" for "Fierce Deity/romfs/Model/x.zs"), or the null
 String for a seed overlay or a code mod's file (those aren't in the mods folder's own folders).
*>
fn String deployed_top_folder_of(String path_in_record) @local
{
	if (is_seed_overlay_path(path_in_record) || path_in_record.starts_with(manifest::PORT_FILE_PREFIX)) return {};
	sz? slash = path_in_record.index_of_char('/');
	if (catch slash) return {};
	return path_in_record[:slash];
}

<*
 After stale files were removed: each folder in `folder_names` (of the mods folder) the deploy record had files in, when
 nothing but empty folders (and Longshot's mod.json) is left inside.
*>
fn void remove_empty_deployed_folders(Allocator arena, String mods_folder, String[] folder_names) @local
{
	if (mods_folder.len == 0) return;
	foreach (name : folder_names)
	{
		String folder = fs::join(arena, mods_folder, name);
		// the manifests a Longshot Nightly profile needs (`write_longshot_mod_manifests`) don't keep an emptied folder:
		// Longshot would load an empty mod
		bool has_manifest = false;
		foreach (manifest_name : longshot::MOD_MANIFEST_FILES)
		{
			if (fs::is_file(fs::join(arena, folder, manifest_name)))
			{
				has_manifest = true;
				break;
			}
		}
		if (has_manifest && holds_no_file_but(arena, folder, longshot::MOD_MANIFEST_FILES))
		{
			(void)fs::delete_tree(folder);
			continue;
		}
		remove_if_empty(arena, folder);
	}
}

<* True when the only files anywhere inside `folder` are its own `kept_names` (empty folders don't count). *>
fn bool holds_no_file_but(Allocator arena, String folder, String[] kept_names) @local
{
	String[]? names = fs::list_dir(arena, folder);
	if (catch names) return false;
	foreach (name : names)
	{
		String child = fs::join(arena, folder, name);
		if (fs::is_dir(child))
		{
			List{String} files;
			files.init(arena);
			collect_files_below(arena, child, "", &files);
			if (files.len() > 0) return false;
		}
		else
		{
			bool is_kept = false;
			foreach (kept_name : kept_names)
			{
				if (name == kept_name) is_kept = true;
			}
			if (!is_kept) return false;
		}
	}
	return true;
}

<*
 A Longshot Nightly profile only loads a mod folder that has a manifest (newer Nightly builds call a bare romfs folder
 "an emulator's layout" and ask for `Longshot.exe mod import` first). When `mods_folder` is such a profile's, every
 folder the deploy wrote mods into (`deployed_folders`: ModManager.deployed_folder_names) gets the mod.toml and
 mod.json Longshot's own import writes (platform/longshot), unless it has them. Returns how many were written. Call it
 after `deploy_merged_mod_assets`. Seeds get theirs from the generator. `environment` is unused in C3 (Zig passed it
 for its file system); kept so callers match. Zig: writeLongshotModManifests.
*>
fn usz? write_longshot_mod_manifests(Allocator allocator, ProgramEnvironment* environment, String mods_folder, String[] deployed_folders) => @pool()
{
	String? nightly_profile = modsfolders::longshot_nightly_profile_of(tmem, mods_folder);
	if (catch nightly_profile) return 0;
	usz written_count = 0;
	foreach (folder_name : deployed_folders)
	{
		String mod_name = folder_name;
		String folder = fs::join(tmem, mods_folder, folder_name);
		if (!fs::is_dir(folder)) continue;
		bool has_every_manifest = true;
		foreach (manifest_name : longshot::MOD_MANIFEST_FILES)
		{
			if (!fs::exists(fs::join(tmem, folder, manifest_name)))
			{
				has_every_manifest = false;
				break;
			}
		}
		if (has_every_manifest) continue;
		longshot::write_mod_manifest_if_missing(folder, mod_name)!;
		// first time Longshot sees it: switched on in the profile (a mod it hasn't seen starts off). Later deploys leave
		// the switch to the player.
		(void)longshot::switch_mod_on_in_profile(nightly_profile, folder_name, longshot::mod_id_of(tmem, mod_name))!;
		written_count++;
	}
	return written_count;
}

<* Deletes `folder` when nothing but empty folders is inside it; true when it was deleted. *>
fn bool remove_if_empty(Allocator arena, String folder) @local
{
	if (!fs::is_dir(folder)) return false;
	String[]? names = fs::list_dir(arena, folder);
	if (catch names) return false;
	bool all_removed = true;
	foreach (name : names)
	{
		if (!remove_if_empty(arena, fs::join(arena, folder, name))) all_removed = false;
	}
	if (!all_removed) return false;
	if (catch fs::delete_tree(folder)) return false;
	return true;
}

<*
 A mod's id from its name and its archive's digest: "linkle-conversion-1a2b3c4d" (lower-case letters, digits and "-",
 at most 40 characters of the name). In `allocator`.
*>
fn DString mod_id_for(Allocator allocator, String display_name, char[32] archive_digest)
{
	DString id = dstring::new(allocator);
	bool last_was_dash = true;
	foreach (character : display_name)
	{
		if (id.len() >= 40) break;
		if (is_ascii_alphanumeric(character))
		{
			id.append_char(ascii_lower(character));
			last_was_dash = false;
		}
		else if (!last_was_dash)
		{
			id.append_char('-');
			last_was_dash = true;
		}
	}
	if (id.len() == 0) id.append("mod");
	if (!last_was_dash) id.append_char('-');
	char[64] digest_hex = hash::hex_lower(archive_digest);
	id.append((String)digest_hex[:8]);
	return id;
}

<*
 The check before a seed is made, for code that keeps no ModManager (the generator, the command-line tool): reads the
 records under `<app_dir>/mods` (no game needed: the cached diffs are used) and gives a short text naming the unresolved
 conflicts in `allocator`, or NO_UNRESOLVED_CONFLICTS (Zig: null) when there are none. `allocator` keeps the records
 while they are read (not `tmem`: this uses its own `@pool`).
*>
fn String? describe_unresolved_conflicts(Allocator allocator, String app_dir) => @pool()
{
	ModManager manager = load(allocator, app_dir);
	defer manager.free();
	ConflictValidation validation = manager.validate_active_mod_conflicts(tmem);
	if (validation.is_clear()) return NO_UNRESOLVED_CONFLICTS~;
	FileConflict[] unresolved = validation.unresolved_conflicts;
	DString text = dstring::new(tmem);
	text.appendf("%d file conflicts between the mods switched on in the Mod Manager aren't resolved yet:", unresolved.len);
	foreach (conflict : unresolved[:min(unresolved.len, 5)])
	{
		// proven: the ids come from the list
		text.appendf("\n  %s: %s and %s", conflict.relative_path, manager.find_mod(conflict.first_mod_id).shown_name(),
			manager.find_mod(conflict.second_mod_id).shown_name());
	}
	if (unresolved.len > 5) text.appendf("\n  and %d more", unresolved.len - 5);
	text.append("\nChoose which mod wins for each on the Mod Manager tab, or switch one of them off, then make the seed again.");
	return text.str_view().copy(allocator);
}

<* The name Zig's @errorName gave a fault this module reports in a message ("NotFound", "CompressFailed"...). *>
fn String zig_error_name(fault failure)
{
	switch (failure)
	{
		case fs::NOT_FOUND: return "NotFound";
		case fs::ACCESS_DENIED: return "AccessDenied";
		case fs::ALREADY_EXISTS: return "AlreadyExists";
		case fs::IO_FAILED: return "IoFailed";
		case fs::OUT_OF_MEMORY: return "OutOfMemory";
		case mem::OUT_OF_MEMORY: return "OutOfMemory";
		case bytes::INVALID_DATA: return "InvalidData";
		case zstd::UNKNOWN_DICTIONARY: return "UnknownDictionary";
		case zstd::COMPRESS_FAILED: return "CompressFailed";
		case vanilla_cache::READ_FAILED: return "ReadFailed";
		case vanilla_cache::GAME_NOT_OPENED: return "GameNotOpened";
		case manifest::INVALID_MANIFEST: return "InvalidManifest";
		case archive::UNSUPPORTED_ARCHIVE: return "UnsupportedArchive";
		case archive::ARCHIVE_DAMAGED: return "ArchiveDamaged";
		case archive::NO_ROMFS_IN_ARCHIVE: return "NoRomfsInArchive";
		case archive::SEVERAL_MOD_VARIANTS: return "SeveralModVariants";
		case archive::UNSAFE_ARCHIVE_PATH: return "UnsafeArchivePath";
		case MOD_ALREADY_INSTALLED: return "ModAlreadyInstalled";
		case MOD_NOT_INSTALLED: return "ModNotInstalled";
		case UNRESOLVED_MOD_CONFLICTS: return "UnresolvedModConflicts";
		case DUPLICATE_CHOSEN_FILE: return "DuplicateChosenFile";
		case GAME_NEEDED_FOR_MERGE: return "GameNeededForMerge";
		case INVALID_MODS_FOLDER: return "InvalidModsFolder";
		default: return "Unexpected";
	}
}
