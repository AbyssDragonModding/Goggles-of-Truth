// Tests for goggles::core::seedinfo (src/core/seedinfo.c3).
module goggles::tests::core::seedinfo @test;
import goggles::core::seedinfo;

// Zig test "settings.txt read back, old and new"
fn void settings_text_read_back_old_and_new()
{
	String new_text = "Goggles of Truth Randomizer 0.7.4\r\nPlacement version: 0.7.3\r\nSeed: ABCDEFGHJK\r\nSettings string: eNqX\r\n";
	String old_text = "Goggles of Truth Randomizer 0.7.3\nSeed: ABCDEFGHJK\nSettings string: eNqX\n";
	SeedInfo new_info = seedinfo::parse_settings_text(new_text)!!;
	SeedInfo old_info = seedinfo::parse_settings_text(old_text)!!;
	assert(new_info.release == "0.7.4");
	assert(new_info.logic_version == "0.7.3");
	assert(old_info.logic_version == "0.7.3");
	assert(old_info.seed == "ABCDEFGHJK");
	assert(new_info.has_same_placements(old_info));

	SeedInfo other_placements = seedinfo::parse_settings_text("Goggles of Truth Randomizer 0.7.2\nSeed: ABCDEFGHJK\nSettings string: eNqX\n")!!;
	assert(!new_info.has_same_placements(other_placements));
	assert(!@ok(seedinfo::parse_settings_text("")));
	assert(!@ok(seedinfo::parse_settings_text("Goggles of Truth Randomizer 0.7.4\nSeed: X\n")));

	// a test seed is not the same seed as the normal one with that seed number and settings string
	SeedInfo test_seed = seedinfo::parse_settings_text("Goggles of Truth Randomizer 0.7.4\nPlacement version: 0.7.3\nSeed: ABCDEFGHJK\nSettings string: eNqX\nTest placements: Kokiri Forest Chest 1=Bomb Bag\n")!!;
	assert(test_seed.test_placements == "Kokiri Forest Chest 1=Bomb Bag");
	assert(!test_seed.has_same_placements(new_info));
}

// Zig test "test placements written and read back"
fn void test_placements_written_and_read_back()
{
	TestPlacement[2] placements = {
		{ .location = "Kokiri Forest Chest 1", .item = "Bomb Bag" },
		{ .location = "Kokiri Forest Chest 3", .item = "Goron Bracelet" },
	};
	String text = seedinfo::format_test_placements(mem, &placements);
	defer text.free(mem);
	assert(text == "Kokiri Forest Chest 1=Bomb Bag; Kokiri Forest Chest 3=Goron Bracelet");
	TestPlacement[] back = seedinfo::parse_test_placements(mem, text)!!;
	defer mem::free(back);
	assert(back.len == 2);
	assert(back[1].item == "Goron Bracelet");
	assert(@catch(seedinfo::parse_test_placement("no equals sign")) == seedinfo::INVALID_TEST_PLACEMENT);
	assert(@catch(seedinfo::parse_test_placement("=Bomb Bag")) == seedinfo::INVALID_TEST_PLACEMENT);
}

// Edge cases the Zig code handles a particular way; these pin that behavior.
fn void test_placement_edge_cases()
{
	TestPlacement trimmed = seedinfo::parse_test_placement("  Kokiri Forest Chest 1 =\tBomb Bag  ")!!;
	assert(trimmed.location == "Kokiri Forest Chest 1");
	assert(trimmed.item == "Bomb Bag");
	assert(@catch(seedinfo::parse_test_placement("A=")) == seedinfo::INVALID_TEST_PLACEMENT);
	assert(@catch(seedinfo::parse_test_placement("A=B=C")) == seedinfo::INVALID_TEST_PLACEMENT);
	assert(@catch(seedinfo::parse_test_placement("A;X=B")) == seedinfo::INVALID_TEST_PLACEMENT);

	// no placements: empty text both ways
	String none = seedinfo::format_test_placements(mem, {});
	defer none.free(mem);
	assert(none == "");
	TestPlacement[] none_back = seedinfo::parse_test_placements(mem, "")!!;
	defer mem::free(none_back);
	assert(none_back.len == 0);

	// blank parts are skipped, a bad part fails the whole text
	TestPlacement[] skipped = seedinfo::parse_test_placements(mem, " ; A=B;;\t;C=D;")!!;
	defer mem::free(skipped);
	assert(skipped.len == 2);
	assert(skipped[0].location == "A" && skipped[1].item == "D");
	assert(@catch(seedinfo::parse_test_placements(mem, "A=B; nonsense")) == seedinfo::INVALID_TEST_PLACEMENT);
}

fn void settings_text_edge_cases()
{
	// a first line with no space isn't a settings.txt; a first line ending in a space has an empty release
	assert(!@ok(seedinfo::parse_settings_text("Goggles\nSeed: 1\nSettings string: x\n")));
	assert(!@ok(seedinfo::parse_settings_text("Goggles \nSeed: 1\nSettings string: x\n")));
	// no trailing newline, blank values ignored, a later line wins
	SeedInfo info = seedinfo::parse_settings_text("Goggles of Truth Randomizer 0.8.9\nSeed:   \nSeed: 1001\nSettings string:\teJy \nSeed: 1002")!!;
	assert(info.release == "0.8.9");
	assert(info.logic_version == "0.8.9");
	assert(info.seed == "1002");
	assert(info.settings_string == "eJy");
	assert(info.test_placements == "");
	// labels only count at the start of a (trimmed) line
	assert(!@ok(seedinfo::parse_settings_text("Goggles of Truth Randomizer 0.8.9\nMy Seed: 1\nSettings string: x\n")));
	assert(seedinfo::parse_settings_text("Goggles of Truth Randomizer 0.8.9\n  Seed: 7\nSettings string: x\n")!!.seed == "7");
}

// A settings.txt as the Zig reference 0.8.9 writes it (baseline seed_1001), read back.
fn void baseline_settings_text_reads_back()
{
	String baseline_text = "Goggles of Truth Randomizer 0.8.9\nPlacement version: 0.8.8\nSeed: 1001\nSettings string: eJyrrgUAAXUA-Q\n";
	SeedInfo info = seedinfo::parse_settings_text(baseline_text)!!;
	assert(info.release == "0.8.9");
	assert(info.logic_version == "0.8.8");
	assert(info.seed == "1001");
	assert(info.settings_string == "eJyrrgUAAXUA-Q");
	assert(info.test_placements == "");
}
