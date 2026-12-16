// Tests for goggles::core::mod_manager::install_tree (src/core/mod_manager/install_tree.c3): the Zig reference's
// src/core/mod_manager/install_tree.zig test (release 0.8.9), same case and expectations, plus trees whose shape the
// frozen Zig code was run on (empty pieces, folder entries, duplicates, the real game's top folders).
module goggles::tests::core::mod_manager::install_tree;
import goggles::core::mod_manager::install_tree;
import goggles::core::mod_manager::vanilla_cache;
import goggles::core::progress;
import goggles::core::fs;

fn void the_archives_files_make_a_tree_and_two_versions_of_one_game_file_start_with_the_first_one_ticked() @test
{
	InstallTree chooser;
	chooser.init(mem);
	defer chooser.free();
	String[] names = {
		"Fierce Deity/romfs/Model/Sword.bin",
		"Emulator/romfs/System/Size.bin",
		"Fierce Deity/readme.txt",
		"Fierce Deity/romfs/Model/Armor.bin",
		"Reskin B/romfs/Model/Sword.bin",
	};
	chooser.build_tree(names, null);
	chooser.choose_defaults();
	// Emulator, romfs, System, Size.bin | Fierce Deity, readme.txt, romfs, Model, Armor.bin, Sword.bin | Reskin B ...
	Node[] nodes = chooser.nodes.array_view();
	assert(mem::equals(nodes[0].name, "Emulator"));
	assert(nodes[0].subtree_end == 4);
	assert(mem::equals(nodes[4].name, "Fierce Deity"));
	assert(nodes[4].subtree_end == 10);
	assert(mem::equals(nodes[5].archive_name, "Fierce Deity/readme.txt"));
	assert(!nodes[5].has_game_path() && !nodes[5].chosen);
	assert(mem::equals(nodes[9].game_path, "Model/Sword.bin"));
	assert(nodes[9].chosen);
	// Reskin B's Sword.bin would become the same game file: not ticked to start with
	assert(!nodes[nodes.len - 1].chosen);
	assert(chooser.can_install());

	// ticking the second version too: two files on Model/Sword.bin can't be installed
	chooser.set_chosen(10, true);
	assert(mem::equals(chooser.check_choice().duplicate_game_path, "Model/Sword.bin"));
	assert(!chooser.can_install());
	// the first version's folder unticked: only Reskin B's sword and the emulator table are left
	chooser.set_chosen(4, false);
	assert(chooser.can_install());
	assert(chooser.count_files(4).chosen == 0);
	assert(chooser.count_files(4).files == 3);
	@pool()
	{
		String[] chosen = chooser.chosen_archive_names(tmem);
		assert(chosen.len == 2);
		assert(mem::equals(chosen[0], "Emulator/romfs/System/Size.bin"));
		assert(mem::equals(chosen[1], "Reskin B/romfs/Model/Sword.bin"));
	};
}

<* One line per node, as the parity harnesses print it: name|archive name|depth|folder|end|unfolded|chosen|game path. *>
fn String describe_nodes(InstallTree* tree) @local
{
	DString text;
	text.init(tmem);
	foreach (node : tree.nodes)
	{
		text.appendf("%s|%s|%d|%d|%d|%d|%d|%s\n", node.name, node.archive_name, node.depth, node.is_folder ? 1 : 0,
			node.subtree_end, node.unfolded ? 1 : 0, node.chosen ? 1 : 0,
			node.has_game_path() ? node.game_path : "(none)");
	}
	return text.str_view();
}

fn void empty_pieces_folder_entries_and_duplicate_names_give_zigs_tree() @test => @pool()
{
	InstallTree chooser;
	chooser.init(mem);
	defer chooser.free();
	String[] names = { "b/", "a//c", "b/romfs/x", "", "b/romfs/x", "/top", "b/ROMFS/", "a/Model/y" };
	chooser.build_tree(names, null);
	chooser.choose_defaults();
	// the frozen Zig buildTree + chooseDefaults printed exactly this
	String expected =
		"||0|0|1|0|0|(none)\n"
		"|/|0|1|3|1|0|(none)\n"
		"top|/top|1|0|3|0|0|(none)\n"
		"a|a/|0|1|8|1|0|(none)\n"
		"|a//|1|1|6|0|0|(none)\n"
		"c|a//c|2|0|6|0|0|(none)\n"
		"Model|a/Model/|1|1|8|0|0|(none)\n"
		"y|a/Model/y|2|0|8|0|0|(none)\n"
		"b|b/|0|1|15|1|0|(none)\n"
		"|b/|1|0|10|0|0|(none)\n"
		"ROMFS|b/ROMFS/|1|1|12|0|0|(none)\n"
		"|b/ROMFS/|2|0|12|0|0|(none)\n"
		"romfs|b/romfs/|1|1|15|0|0|(none)\n"
		"x|b/romfs/x|2|0|14|0|1|x\n"
		"x|b/romfs/x|2|0|15|0|0|x\n";
	assert(mem::equals(describe_nodes(&chooser), expected));
	ChoiceCheck check = chooser.check_choice();
	assert(check.chosen_count == 1 && check.game_file_count == 1 && !check.has_duplicate());
	chooser.set_chosen(8, true);
	check = chooser.check_choice();
	assert(check.chosen_count == 4 && check.game_file_count == 2 && mem::equals(check.duplicate_game_path, "x"));
	assert(chooser.count_files(8).files == 4 && chooser.count_files(8).chosen == 4);
	assert(chooser.count_files(13).files == 1);
}

const String ROMFS_FOLDER = `D:\Emulation\ROMS\Switch 2\The Legend of Zelda Ocarina of Time_extracted\romfs`;

fn void the_games_own_top_folders_place_files_without_a_romfs_folder() @test => @pool()
{
	if (!fs::is_dir(ROMFS_FOLDER)) return; // the real game isn't on this machine
	Progress progress = progress::silent();
	VanillaBase* vanilla = vanilla_cache::open(mem, ROMFS_FOLDER, &progress)!!;
	defer vanilla.free();
	InstallTree chooser;
	chooser.init(mem);
	defer chooser.free();
	String[] names = { "Option A/Model/x.zs", "Option B/Pack/y.pack.zs", "Notes/NotAGameFolder/z", "Option A/romfs/Model/x.zs" };
	chooser.build_tree(names, vanilla);
	chooser.choose_defaults();
	// the frozen Zig buildTree with the extracted romfs open printed exactly this
	String expected =
		"Notes|Notes/|0|1|3|1|0|(none)\n"
		"NotAGameFolder|Notes/NotAGameFolder/|1|1|3|0|0|(none)\n"
		"z|Notes/NotAGameFolder/z|2|0|3|0|0|(none)\n"
		"Option A|Option A/|0|1|9|1|0|(none)\n"
		"Model|Option A/Model/|1|1|6|0|0|(none)\n"
		"x.zs|Option A/Model/x.zs|2|0|6|0|1|Model/x.zs\n"
		"romfs|Option A/romfs/|1|1|9|0|0|(none)\n"
		"Model|Option A/romfs/Model/|2|1|9|0|0|(none)\n"
		"x.zs|Option A/romfs/Model/x.zs|3|0|9|0|0|Model/x.zs\n"
		"Option B|Option B/|0|1|12|1|0|(none)\n"
		"Pack|Option B/Pack/|1|1|12|0|0|(none)\n"
		"y.pack.zs|Option B/Pack/y.pack.zs|2|0|12|0|1|Pack/y.pack.zs\n";
	assert(mem::equals(describe_nodes(&chooser), expected));
}
