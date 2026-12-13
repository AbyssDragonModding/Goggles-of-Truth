// Tests for goggles::ui::mod_install_chooser (src/ui/mod_install_chooser.c3). Zig's ModInstallChooser.zig has no
// tests; the values here are what the frozen Zig chooser (0.8.9) gave for the same trees and messages, in the parity
// run described in docs/api/mod_install_chooser.md. The dialog itself (open, rows, callbacks) needs a Raven window and
// isn't run here: the model is, through `update_model` with rows that have no widgets.
module goggles::tests::ui::mod_install_chooser;
import goggles::ui::mod_install_chooser;
import goggles::core::mod_manager::install_tree;
import raven;

// Emulator (0..4) | Fierce Deity (4..10): readme.txt, romfs/Model/{Armor,Sword}.bin | Reskin B (10..14)
const String[5] ARCHIVE_NAMES @local = {
	"Fierce Deity/romfs/Model/Sword.bin",
	"Emulator/romfs/System/Size.bin",
	"Fierce Deity/readme.txt",
	"Fierce Deity/romfs/Model/Armor.bin",
	"Reskin B/romfs/Model/Sword.bin",
};

<* A chooser on ARCHIVE_NAMES with its defaults, and a row (with no widgets) for each node shown, as the dialog makes them. *>
fn void make_chooser(ModInstallChooser* chooser) @local
{
	chooser.init(mem, "C:\\Downloads\\Fierce Deity Pack.zip");
	String[] names = ARCHIVE_NAMES[..];
	chooser.tree.build_tree(names, null);
	chooser.tree.choose_defaults();
	make_rows(chooser);
}

fn void make_rows(ModInstallChooser* chooser) @local => @pool()
{
	chooser.row_widgets.clear();
	foreach (node_index : mod_install_chooser::shown_node_indices(tmem, &chooser.tree))
	{
		chooser.row_widgets.push({ .node_index = node_index, .checkbox = (Checkbox)raven::INVALID_ID, .info = (Label)raven::INVALID_ID });
	}
}

fn String shown_names(ModInstallChooser* chooser) @local
{
	DString text;
	text.init(tmem);
	foreach (index : mod_install_chooser::shown_node_indices(tmem, &chooser.tree))
	{
		text.appendf("%s|", chooser.tree.nodes[(sz)index].name);
	}
	return text.str_view();
}

fn void the_name_field_starts_with_the_archives_stem_as_zigs_path_stem_gives_it() @test
{
	// `\` separates folders only on Windows, as in Zig's std.fs.path.stem: elsewhere it is part of the name
	String windows_path_stem = env::WIN32 ? "Fierce Deity Pack" : "C:\\Downloads\\Fierce Deity Pack";
	assert(mod_install_chooser::archive_stem("C:\\Downloads\\Fierce Deity Pack.zip") == windows_path_stem);
	assert(mod_install_chooser::archive_stem("/home/player/mods/pack.v2.zip") == "pack.v2");
	assert(mod_install_chooser::archive_stem("mods/NoExtension") == "NoExtension");
	// a name that is only an extension keeps it, as std.fs.path.stem does
	assert(mod_install_chooser::archive_stem("mods/.zip") == ".zip");
	assert(mod_install_chooser::archive_stem("trailing.") == "trailing");
}

fn void top_folders_start_unfolded_and_folding_one_hides_its_rows_until_the_next_tick() @test => @pool()
{
	ModInstallChooser chooser;
	make_chooser(&chooser);
	defer chooser.free();
	assert(shown_names(&chooser) == "Emulator|romfs|Fierce Deity|readme.txt|romfs|Reskin B|romfs|", "%s", shown_names(&chooser));

	// a file's row has no arrow: toggling it changes nothing
	assert(chooser.update_model({ .kind = FOLDER_TOGGLED, .row = 3 }) == NONE);
	// a row past the end changes nothing
	assert(chooser.update_model({ .kind = FOLDER_TOGGLED, .row = 99 }) == NONE);
	assert(chooser.update_model({ .kind = NODE_SWITCHED, .row = 99, .chosen = true }) == NONE);
	assert(!chooser.rows_dirty);

	// row 2 is Fierce Deity: the rows are made again on the timer (not inside the arrow's own click)
	assert(chooser.update_model({ .kind = FOLDER_TOGGLED, .row = 2 }) == REMAKE_ROWS_LATER);
	assert(chooser.rows_dirty);
	assert(shown_names(&chooser) == "Emulator|romfs|Fierce Deity|Reskin B|romfs|", "%s", shown_names(&chooser));
	make_rows(&chooser);
	// Emulator's romfs (row 1) unfolded: its System folder shows, still folded
	assert(chooser.update_model({ .kind = FOLDER_TOGGLED, .row = 1 }) == REMAKE_ROWS_LATER);
	assert(shown_names(&chooser) == "Emulator|romfs|System|Fierce Deity|Reskin B|romfs|", "%s", shown_names(&chooser));
	assert(chooser.update_model({ .kind = TIMER_TICKED }) == NONE);
}

fn void ticking_rows_changes_the_tree_but_not_while_the_view_writes_the_checkboxes() @test => @pool()
{
	ModInstallChooser chooser;
	make_chooser(&chooser);
	defer chooser.free();
	// Reskin B (row 5) ticked: its sword and Fierce Deity's would become the same game file
	assert(chooser.update_model({ .kind = NODE_SWITCHED, .row = 5, .chosen = true }) == ROWS_IN_PLACE);
	assert(!chooser.can_install());
	assert(chooser.tree.check_choice().duplicate_game_path == "Model/Sword.bin");

	// the view writing the checkboxes: their callbacks change nothing
	chooser.updating_view = true;
	assert(chooser.update_model({ .kind = NODE_SWITCHED, .row = 2, .chosen = false }) == NONE);
	assert(chooser.tree.count_files(4).chosen == 2);
	chooser.updating_view = false;
	assert(chooser.update_model({ .kind = NODE_SWITCHED, .row = 2, .chosen = false }) == ROWS_IN_PLACE);
	assert(chooser.tree.count_files(4).chosen == 0);
	assert(chooser.can_install());
	String[] chosen = chooser.chosen_archive_names(tmem);
	assert(chosen.len == 2);
	assert(chosen[0] == "Emulator/romfs/System/Size.bin");
	assert(chosen[1] == "Reskin B/romfs/Model/Sword.bin");

	// Untick All, then Tick All (every file, the readme too)
	assert(chooser.update_model({ .kind = ALL_SWITCHED, .chosen = false }) == ROWS_IN_PLACE);
	assert(chooser.chosen_archive_names(tmem).len == 0);
	assert(!chooser.can_install());
	assert(chooser.update_model({ .kind = ALL_SWITCHED, .chosen = true }) == ROWS_IN_PLACE);
	assert(chooser.chosen_archive_names(tmem).len == 5);
	// the dialog isn't open: no name typed
	assert(chooser.typed_name() == "");
}

fn void row_infos_and_ticks_match_zig() @test => @pool()
{
	ModInstallChooser chooser;
	make_chooser(&chooser);
	defer chooser.free();
	install_tree::Node[] nodes = chooser.tree.nodes.array_view();
	// Fierce Deity: the readme isn't ticked, so 2 of its 3 files
	install_tree::FileCount deity = chooser.tree.count_files(4);
	assert(mod_install_chooser::row_info_text(tmem, &nodes[4], deity) == "2 of 3 files ticked");
	assert(!mod_install_chooser::row_is_ticked(deity));
	// Emulator: its one file ticked
	install_tree::FileCount emulator = chooser.tree.count_files(0);
	assert(mod_install_chooser::row_info_text(tmem, &nodes[0], emulator) == "1 file");
	assert(mod_install_chooser::row_is_ticked(emulator));
	// Reskin B: nothing ticked shows the plain count
	install_tree::FileCount reskin = chooser.tree.count_files(10);
	assert(mod_install_chooser::row_info_text(tmem, &nodes[10], reskin) == "1 file");
	assert(!mod_install_chooser::row_is_ticked(reskin));
	// files: the game file each becomes, or left out
	assert(mod_install_chooser::row_info_text(tmem, &nodes[5], chooser.tree.count_files(5)) == "not a game file (left out)");
	assert(mod_install_chooser::row_info_text(tmem, &nodes[8], chooser.tree.count_files(8)) == "→ Model/Armor.bin");
	// a folder with no file is never ticked
	assert(!mod_install_chooser::row_is_ticked({ .files = 0, .chosen = 0 }));
	assert(mod_install_chooser::row_info_text(tmem, &nodes[4], { .files = 4, .chosen = 4 }) == "4 files");
}

fn void the_summary_says_what_the_choice_comes_to() @test => @pool()
{
	ChooserSummary summary = mod_install_chooser::summary_of(tmem, { .chosen_count = 3, .game_file_count = 3 });
	assert(summary.text == "3 files ticked.");
	assert(!summary.is_problem && summary.can_install);

	summary = mod_install_chooser::summary_of(tmem, { .chosen_count = 1, .game_file_count = 1 });
	assert(summary.text == "1 file ticked.");

	summary = mod_install_chooser::summary_of(tmem, { .chosen_count = 4, .game_file_count = 3 });
	assert(summary.text == "4 files ticked (1 not a game file: left out).", "%s", summary.text);
	assert(!summary.is_problem && summary.can_install);

	summary = mod_install_chooser::summary_of(tmem, { .chosen_count = 0 });
	assert(summary.text == "Tick the files the mod should have.");
	assert(summary.is_problem && !summary.can_install);

	summary = mod_install_chooser::summary_of(tmem, { .chosen_count = 4, .game_file_count = 4, .duplicate_game_path = "Model/Sword.bin" });
	assert(summary.text == "Two ticked files would both become the game's Model/Sword.bin: untick one of them.");
	assert(summary.is_problem && !summary.can_install);
}
