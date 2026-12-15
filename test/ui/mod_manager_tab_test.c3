// Tests for goggles::ui::mod_manager_tab (src/ui/mod_manager_tab.c3). Zig's ModManagerTab.zig has no tests; the texts
// and positions here are what the frozen Zig tab (0.8.9) gave for the same rows, in the parity run described in
// docs/api/mod_manager_tab.md. The tab's widgets, dialogs and worker thread need a Raven window and aren't run here;
// the rows are, built from a manager in a folder under the system's temporary folder (never the user's mods folders).
module goggles::tests::ui::mod_manager_tab;
import goggles::ui::mod_manager_tab;
import goggles::core::mod_manager::manager;
import goggles::core::mod_manager::manifest;
import goggles::core::mod_manager::diff_engine;
import goggles::core::mod_manager::archive;
import goggles::core::mod_manager::version_text;
import raven;
import goggles::core::hash;
import goggles::core::fs;
import goggles::platform::saves;
import goggles::platform::host;
import std::io, std::time;

// ------------------------------------------------------------------------------------------------------ helpers

fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_mod_tab_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return fs::absolute(tmem, folder)!!;
}

fn void add_diff(ModManifest* mod, String relative_path, String content) @local
{
	ModDiff diff = {
		.relative_path = dstring::new(mod.diffs.allocator, relative_path),
		.content_digest = hash::blake3_digest(content),
		.kind = NEW_ASSET,
		.is_evaluated = true,
	};
	diff.mutated_ranges.init(mod.diffs.allocator, 0);
	mod.diffs.push(diff);
}

<* Puts a mod straight into the manager's storage, as an install would leave it: every file a new asset. *>
fn void install_test_mod(ModManager* manager, String mod_id, String shown_name, uint priority, String[2][] files,
	ModKind kind = ARCHIVE) @local
{
	ModManifest mod;
	mod.init(mem, mod_id, shown_name);
	mod.kind = kind;
	foreach (file : files)
	{
		String path = manager.mod_file_path_in(tmem, &mod, file[0]);
		fs::make_path(fs::dirname(path))!!;
		fs::write_all(path, file[1])!!;
		add_diff(&mod, file[0], file[1]);
	}
	mod.state = ENABLED;
	mod.priority = priority;
	manager.save_mod_manifest(&mod)!!;
	manager.mods.push(mod);
	manager.system.mod_states.push({ .mod_id = dstring::new(mem, mod_id), .enabled = true, .priority = priority });
	manager.sort_by_priority();
	manager.refresh_mod_states();
}

fn ConflictRow conflict(String path, String existing_id, String existing_name, String incoming_id, String incoming_name,
	bool existing_is_seed = false, bool incoming_is_seed = false) @local
{
	return {
		.relative_path = path,
		.existing_mod_id = existing_id,
		.existing_name = existing_name,
		.incoming_mod_id = incoming_id,
		.incoming_name = incoming_name,
		.existing_is_seed = existing_is_seed,
		.incoming_is_seed = incoming_is_seed,
		.reason = SAME_NEW_ASSET,
	};
}

// ------------------------------------------------------------------------------------------------------ the rows

fn void a_mods_info_says_its_kind_its_files_and_a_conflict_to_resolve() @test => @pool()
{
	ModManifest mod;
	mod.init(tmem, "sky-11111111", "Sky");
	add_diff(&mod, "Model/Sky.bfres.zs", "a");
	add_diff(&mod, "Model/Sea.bfres.zs", "b");
	assert(mod_manager_tab::mod_info_text(tmem, &mod) == "2 files");
	mod.state = HAS_UNRESOLVED_CONFLICT;
	assert(mod_manager_tab::mod_info_text(tmem, &mod) == "2 files   ·   ⚠ conflict to resolve");

	ModManifest seed;
	seed.init(tmem, "seed-22222222", "GogglesOfTruth_ABC");
	seed.kind = SEED;
	add_diff(&seed, "Message/Item.msbt", "c");
	assert(mod_manager_tab::mod_info_text(tmem, &seed) == "Seed   ·   1 file");

	ModManifest code;
	code.init(tmem, "hsml-33333333", "HSML");
	code.kind = CODE;
	add_diff(&code, "HSML/plugin.dll", "d");
	assert(mod_manager_tab::mod_info_text(tmem, &code) == "HSML code mod   ·   1 file");
	add_diff(&code, "HSML/exefs/subsdk9", "e");
	assert(mod_manager_tab::mod_info_text(tmem, &code) == "HSML code mod (Switch)   ·   2 files");
}

fn void the_rows_show_the_managers_mods_and_the_conflicts_between_them() @test => @pool()
{
	String root = make_scratch_folder("rows");
	String app_dir = fs::join(tmem, root, "app");
	ModManager manager = manager::load(mem, app_dir);
	defer manager.free();
	install_test_mod(&manager, "red-tunic-11111111", "Red Tunic", 2, { { "Model/Tunic.txt", "red" } });
	install_test_mod(&manager, "blue-tunic-22222222", "Blue Tunic", 1, { { "Model/Tunic.txt", "blue" }, { "Model/Hat.txt", "hat" } });

	ManagerRows rows;
	rows.init(mem);
	defer rows.free();
	rows.rebuild(&manager);
	// highest priority first
	assert(rows.mods.len() == 2);
	assert(rows.mod_at(0).display_name == "Red Tunic");
	assert(rows.mod_at(0).mod_id == "red-tunic-11111111");
	assert(rows.mod_at(0).info == "1 file   ·   ⚠ conflict to resolve", "%s", rows.mod_at(0).info);
	// both mods of an unresolved conflict are marked
	assert(rows.mod_at(1).info == "2 files   ·   ⚠ conflict to resolve", "%s", rows.mod_at(1).info);
	assert(rows.mod_at(2) == null);
	assert(rows.shared_file_count == 1);
	assert(rows.conflicts.len() == 1);
	assert(rows.unresolved_count() == 1);
	ConflictRow* row = &rows.conflicts[0];
	assert(row.existing_name == "Blue Tunic" && row.incoming_name == "Red Tunic");
	assert(mod_manager_tab::conflict_row_text(tmem, row) == "Model/Tunic.txt   ·   Blue Tunic / Red Tunic (both add this file)   →   choose which wins");
	assert(mod_manager_tab::resolver_row_text(tmem, row) == "Model/Tunic.txt    ·    existing: Blue Tunic    ·    new: Red Tunic");

	// the player chooses the older one: the row names it
	manager.resolve_conflict("Model/Tunic.txt", "blue-tunic-22222222", "red-tunic-11111111")!!;
	rows.rebuild(&manager);
	assert(rows.unresolved_count() == 0);
	assert(rows.conflicts[0].has_winner && rows.conflicts[0].winner_name == "Blue Tunic");
	assert(mod_manager_tab::conflict_row_text(tmem, &rows.conflicts[0]) == "Model/Tunic.txt   ·   Blue Tunic / Red Tunic (both add this file)   →   Blue Tunic wins");
	assert(rows.mod_at(0).info == "1 file");
	assert(rows.mod_at(1).info == "2 files");
	(void)fs::delete_tree(root);
}

fn void a_conflict_row_says_why_the_two_mods_clash() @test => @pool()
{
	ConflictRow row = conflict("Model/Link.bfres.zs", "a", "Old", "b", "New");
	row.reason = OVERLAPPING_RANGES;
	assert(mod_manager_tab::conflict_row_text(tmem, &row) == "Model/Link.bfres.zs   ·   Old / New (same bytes changed)   →   choose which wins");
	row.reason = WHOLE_FILE_REPLACED;
	assert(mod_manager_tab::conflict_row_text(tmem, &row) == "Model/Link.bfres.zs   ·   Old / New (one replaces the whole file)   →   choose which wins");
}

// --------------------------------------------------------------------------------------- comparing two versions

fn void the_resolver_compares_the_two_mods_versions_older_on_the_left() @test => @pool()
{
	String root = make_scratch_folder("versions");
	String app_dir = fs::join(tmem, root, "app");
	ModManager manager = manager::load(mem, app_dir);
	defer manager.free();
	install_test_mod(&manager, "red-tunic-11111111", "Red Tunic", 2, { { "Model/Tunic.txt", "color = red\nhat = yes\n" } });
	install_test_mod(&manager, "blue-tunic-22222222", "Blue Tunic", 1, { { "Model/Tunic.txt", "color = blue\nhat = yes\n" } });
	ManagerRows rows;
	rows.init(mem);
	defer rows.free();
	rows.rebuild(&manager);
	assert(rows.conflicts.len() == 1);
	ConflictRow* row = &rows.conflicts[0];
	assert(!row.has_versions);

	// no game is needed for a file that isn't compressed: the existing (older) mod's version is the left one
	VersionTexts versions = manager.conflict_version_texts(mem, null, {
		.relative_path = row.relative_path,
		.first_mod_id = row.existing_mod_id,
		.second_mod_id = row.incoming_mod_id,
		.reason = row.reason,
	})!!;
	assert(!versions.is_hexadecimal);
	assert(versions.left_text == "color = blue\nhat = yes\n");
	assert(versions.right_text == "color = red\nhat = yes\n");
	row.store_versions(mem, true, versions);
	assert(row.has_versions && row.versions_readable);
	assert(row.versions.left_text == "color = blue\nhat = yes\n");
	String[2] names = mod_manager_tab::version_side_names(tmem, row);
	assert(names[0] == "Blue Tunic (older)" && names[1] == "Red Tunic (newer)");

	// a .zs file can't be read without the game: the comparison is hidden, not shown empty
	if (catch failure = manager.conflict_version_texts(mem, null, {
		.relative_path = "Model/Link.bfres.zs",
		.first_mod_id = row.existing_mod_id,
		.second_mod_id = row.incoming_mod_id,
	}))
	{
		assert(failure == manager::GAME_NEEDED_FOR_MERGE);
	}
	else
	{
		unreachable("a .zs file was read without the game");
	}
	row.store_versions(mem, false, {});
	assert(row.has_versions && !row.versions_readable && row.versions.left_text.len == 0);
	(void)fs::delete_tree(root);
}

fn void the_comparison_switches_between_two_columns_and_one() @test
{
	assert(mod_manager_tab::diff_view_mode(true) == DiffViewMode.SPLIT);
	assert(mod_manager_tab::diff_view_mode(false) == DiffViewMode.UNIFIED);
	// the button offers the other layout
	assert(mod_manager_tab::diff_layout_button_text(true).str_view() == "  Show in One Column  ");
	assert(mod_manager_tab::diff_layout_button_text(false).str_view() == "  Show Side by Side  ");
}

fn void a_seed_is_named_randomizer_over_its_side() @test => @pool()
{
	ConflictRow row = conflict("Message/Item.msbt", "seed-1", "GogglesOfTruth_ABC", "text-2", "Better Text", true, false);
	String[2] names = mod_manager_tab::version_side_names(tmem, &row);
	assert(names[0] == "Randomizer (older)" && names[1] == "Better Text (newer)");
}

// ------------------------------------------------------------------------------------------------- the resolver

fn void resolver_buttons_name_the_selected_files_mods_and_the_randomizer_for_a_seed() @test => @pool()
{
	ConflictRow[] conflicts = {
		conflict("Message/Item.msbt", "seed-1", "GogglesOfTruth_ABC", "text-2", "Better Text", true, false),
		conflict("Message/Shop.msbt", "seed-1", "GogglesOfTruth_ABC", "text-2", "Better Text", true, false),
	};
	usz[] all = { 0, 1 };
	// nothing selected: the general names; the same two mods everywhere: the "for All" buttons name them
	String[4] texts = mod_manager_tab::resolver_button_texts(tmem, conflicts, all, -1);
	assert(texts[0] == "Prioritize Existing Mod");
	assert(texts[1] == "Prioritize New Mod");
	assert(texts[2] == "Prioritize Randomizer for All", "%s", texts[2]);
	assert(texts[3] == "Prioritize Better Text for All");
	texts = mod_manager_tab::resolver_button_texts(tmem, conflicts, all, 1);
	assert(texts[0] == "Prioritize Randomizer");
	assert(texts[1] == "Prioritize Better Text");
	// a row past the list: the general names
	texts = mod_manager_tab::resolver_button_texts(tmem, conflicts, all, 2);
	assert(texts[0] == "Prioritize Existing Mod");
	// the seed incoming instead
	ConflictRow[] seed_on_top = { conflict("Message/Item.msbt", "text-2", "Better Text", "seed-1", "GogglesOfTruth_ABC", false, true) };
	usz[] one = { 0 };
	texts = mod_manager_tab::resolver_button_texts(tmem, seed_on_top, one, 0);
	assert(texts[1] == "Prioritize Randomizer");
	assert(texts[3] == "Prioritize Randomizer for All");
}

fn void resolver_buttons_say_older_and_newer_when_the_files_are_between_different_mods() @test => @pool()
{
	ConflictRow[] conflicts = {
		conflict("Model/Tunic.txt", "blue", "Blue Tunic", "red", "Red Tunic"),
		conflict("Model/Hat.txt", "blue", "Blue Tunic", "green", "Green Hat"),
	};
	usz[] all = { 0, 1 };
	String[4] texts = mod_manager_tab::resolver_button_texts(tmem, conflicts, all, 1);
	assert(texts[0] == "Prioritize Blue Tunic");
	assert(texts[1] == "Prioritize Green Hat");
	assert(texts[2] == "Prioritize Older Mods for All");
	assert(texts[3] == "Prioritize Newer Mods for All");
	// only the second file left in the resolver: one pair again
	usz[] second = { 1 };
	texts = mod_manager_tab::resolver_button_texts(tmem, conflicts, second, 0);
	assert(texts[2] == "Prioritize Blue Tunic for All");
	assert(texts[3] == "Prioritize Green Hat for All");
	// an empty resolver
	texts = mod_manager_tab::resolver_button_texts(tmem, conflicts, {}, -1);
	assert(texts[2] == "Prioritize Older Mods for All");
}

fn void the_resolvers_description_and_generate_mods_stop() @test => @pool()
{
	assert(mod_manager_tab::resolver_description(true).str_view().starts_with("Generate Mod is waiting:"));
	assert(mod_manager_tab::resolver_description(false).str_view().starts_with("The following mods modify the same part of a file."));
	assert(mod_manager_tab::generation_stop_detail(tmem, 3, "Model/Tunic.txt") == "3 file conflicts between your mods aren't resolved (first: Model/Tunic.txt).");
}

// ------------------------------------------------------------------------------------------------- the page's texts

fn void the_page_summary_status_and_target_lines() @test => @pool()
{
	assert(mod_manager_tab::page_summary_text(tmem, 0, 0, 0) == "No mods installed yet.");
	assert(mod_manager_tab::page_summary_text(tmem, 2, 0, 0) == "No file is changed by more than one switched-on mod.");
	assert(mod_manager_tab::page_summary_text(tmem, 2, 1, 0) == "1 file is shared by your switched-on mods: merged into one, or settled by your choices.");
	assert(mod_manager_tab::page_summary_text(tmem, 3, 4, 0) == "4 files are shared by your switched-on mods: merged into one, or settled by your choices.");
	assert(mod_manager_tab::page_summary_text(tmem, 3, 1, 1) == "1 file is shared by your switched-on mods; 1 needs you to choose which mod wins.");
	assert(mod_manager_tab::page_summary_text(tmem, 3, 4, 2) == "4 files are shared by your switched-on mods; 2 need you to choose which mod wins.");

	assert(mod_manager_tab::status_label_text(tmem, "Installed Sky (3 files).", "No mods installed yet.") == "Installed Sky (3 files).\nNo mods installed yet.");
	assert(mod_manager_tab::status_label_text(tmem, "", "No mods installed yet.") == "No mods installed yet.");
	assert(mod_manager_tab::target_label_text(tmem, "D:\\Longshot\\mods") == "Mods go to: D:\\Longshot\\mods");
	assert(mod_manager_tab::target_label_text(tmem, "") == "Choose the output folder on the General Settings tab: your mods go to that game.");
}

fn void a_deploys_summary_counts_files_and_adds_each_warning() @test => @pool()
{
	DeployReport report = { .files_copied = 2, .code_files_copied = 1, .files_merged = 3, .merged_from_cache = 1, .files_unchanged = 4, .files_removed = 5 };
	assert(mod_manager_tab::deploy_summary_text(tmem, report) == "Mods put into the game: 3 copied, 3 merged (1 from the cache), 4 unchanged, 5 removed.");
	report = { .code_mods_without_port = true, .switch_mods_without_emulator = true, .hsml_missing = true, .module_slot_clash = true, .code_files_left_alone = 2 };
	String expected = "Mods put into the game: 0 copied, 0 merged (0 from the cache), 0 unchanged, 0 removed."
		" The PC version of HSML runs only in Longshot and Triforce: for an emulator, install the Switch zips."
		" The Switch version of HSML runs only in an emulator: for Longshot or Triforce, install the Windows or Linux zips."
		" HSML itself isn't in the game yet: install HSML's own zip too, or the code mods won't load."
		" Two Switch code mods use the same exefs slot, so one won't load (the log says which)."
		" 2 HSML files were left alone: other files are in their place in the game's folder.";
	assert(mod_manager_tab::deploy_summary_text(tmem, report) == expected);
}

fn void job_summaries_and_dialog_texts_match_zig() @test => @pool()
{
	assert(mod_manager_tab::installed_summary_text(tmem, "Sky", 3) == "Installed Sky (3 files).");
	assert(mod_manager_tab::reloaded_summary_text(tmem, 2) == "Reloaded 2 mods from disk.");
	assert(mod_manager_tab::uninstalled_summary_text(tmem, false, "Sky") == "Uninstalled Sky.");
	assert(mod_manager_tab::uninstalled_summary_text(tmem, true, "GogglesOfTruth_ABC") == "Removed GogglesOfTruth_ABC.");
	assert(mod_manager_tab::seed_added_summary_text(tmem, "GogglesOfTruth_ABC", 240) == "Added the seed GogglesOfTruth_ABC to the Mod Manager (240 files).");

	assert(mod_manager_tab::uninstall_question(tmem, false, "Sky").starts_with("Uninstall Sky?\n\nIts files leave the game's mods folder"));
	assert(mod_manager_tab::uninstall_question(tmem, true, "GogglesOfTruth_ABC").starts_with("Remove GogglesOfTruth_ABC from the Mod Manager?\n\n"));
	assert(mod_manager_tab::uninstall_box_title(true).str_view() == "Remove seed");
	assert(mod_manager_tab::uninstall_box_title(false).str_view() == "Uninstall mod");
	assert(mod_manager_tab::delete_item_text(true).str_view() == "Remove from the Mod Manager");
	assert(mod_manager_tab::delete_item_text(false).str_view() == "Delete");
	assert(mod_manager_tab::rename_title(tmem, true) == "Rename seed");
	assert(mod_manager_tab::rename_title(tmem, false) == "Rename mod");
}

// ------------------------------------------------------------------------------------------------------- dragging

fn void a_click_becomes_a_drag_five_pixels_away() @test
{
	assert(!mod_manager_tab::moved_past_threshold(100, 104.9));
	assert(mod_manager_tab::moved_past_threshold(100, 105));
	assert(mod_manager_tab::moved_past_threshold(100, 95));
}

fn void a_dragged_row_lands_below_the_middles_above_the_mouse_and_outlines_the_row_there() @test
{
	// four rows, 30 high: middles 15, 45, 75, 105
	float[] middles = { 15, 45, 75, 105 };
	// row 0 dragged: the other rows' middles above the mouse
	assert(mod_manager_tab::drop_position(middles, 0, 0) == 0);
	assert(mod_manager_tab::drop_position(middles, 0, 50) == 1);
	assert(mod_manager_tab::drop_position(middles, 0, 200) == 3);
	// row 2 dragged: its own middle doesn't count
	assert(mod_manager_tab::drop_position(middles, 2, 80) == 2);
	assert(mod_manager_tab::drop_position(middles, 2, 40) == 1);

	// row 1 of 4 to position 0: row 0 outlined; to 2: row 3; to the bottom (3): the last other row
	assert(mod_manager_tab::outlined_row(4, 1, 0)!! == 0);
	assert(mod_manager_tab::outlined_row(4, 1, 2)!! == 3);
	assert(mod_manager_tab::outlined_row(4, 1, 3)!! == 3);
	assert(mod_manager_tab::outlined_row(4, 3, 1)!! == 1);
	// one row alone: nothing to outline
	assert(@catch(mod_manager_tab::outlined_row(1, 0, 0)));
	assert(@catch(mod_manager_tab::outlined_row(0, 0, 0)));
}

// ------------------------------------------------------------------------------------------------------------ jobs

fn void an_install_that_needs_a_file_choice_opens_the_chooser_once() @test
{
	assert(mod_manager_tab::needs_file_choice(INSTALL, false, archive::SEVERAL_MOD_VARIANTS));
	assert(mod_manager_tab::needs_file_choice(INSTALL, false, archive::NO_ROMFS_IN_ARCHIVE));
	// not again after a choice, not for another job or fault
	assert(!mod_manager_tab::needs_file_choice(INSTALL, true, archive::SEVERAL_MOD_VARIANTS));
	assert(!mod_manager_tab::needs_file_choice(RELOAD, false, archive::SEVERAL_MOD_VARIANTS));
	assert(!mod_manager_tab::needs_file_choice(INSTALL, false, io::FILE_NOT_FOUND));

	// an uninstall deploys by itself, before the mod is deleted (manager.remove_mod_safely)
	assert(mod_manager_tab::deploys_after(INSTALL) && !mod_manager_tab::deploys_after(UNINSTALL));
	assert(mod_manager_tab::deploys_after(ADOPT_SEED) && mod_manager_tab::deploys_after(RELOAD));
	assert(!mod_manager_tab::deploys_after(DEPLOY));

	assert(mod_manager_tab::job_status_text(INSTALL) == "Installing the mod...");
	assert(mod_manager_tab::job_status_text(ADOPT_SEED) == "Adding the new seed to the Mod Manager...");
	assert(mod_manager_tab::job_failure_title(DEPLOY) == "The mods couldn't be put into the game");
	assert(mod_manager_tab::job_failure_title(UNINSTALL) == "The mod couldn't be uninstalled");
}

// ------------------------------------------------------------------------------------------------------------ seeds

fn void a_switched_off_seed_moves_to_the_off_folder_or_gets_an_underscore() @test => @pool()
{
	saves::SaveTarget emulator = { .kind = EMULATOR, .mods = "E:/emu/load/01008CF01BAAC000", .off = "E:/emu/load/off" };
	assert(mod_manager_tab::switched_off_folder_for(tmem, emulator, "GogglesOfTruth_ABC") == fs::join(tmem, "E:/emu/load/off", "GogglesOfTruth_ABC"));
	saves::SaveTarget longshot = { .kind = LONGSHOT, .mods = "D:/Longshot/mods" };
	assert(mod_manager_tab::switched_off_folder_for(tmem, longshot, "GogglesOfTruth_ABC")
		== string::tformat("D:/Longshot/mods%c_GogglesOfTruth_ABC", host::NATIVE_PATH_SEPARATOR));
}
