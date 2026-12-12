// Tests for goggles::settings::startinventory (src/settings/startinventory.c3): the two Zig test blocks of
// src/settings/startinventory.zig, plus checks that pin the table to the Zig one (count, order, keys, labels, groups,
// maxima) and the baseline seed 1069 starting inventory.
module goggles::tests::settings::startinventory;
import goggles::settings::startinventory;

fn void tiers_count_up_and_unknown_names_are_skipped() @test => @pool()
{
	String[*] setting_list = { "Hookshot", "longshot", "Hookshot", "Bottle", "Bottle", "NotAnItem" };
	StartingInventoryCounts counts = startinventory::counts_of(&setting_list);
	usz hookshot = startinventory::entry_index_of("Hookshot")!!;
	assert(counts[hookshot] == 2);
	assert(counts[startinventory::entry_index_of("Bottle")!!] == 2);

	String[] keys = startinventory::item_keys_of(tmem, &counts);
	assert(keys[0] == "Hookshot");
	assert(keys[1] == "Longshot");
	assert(keys.len == 4);

	String[] list = startinventory::list_of(tmem, &counts);
	assert(startinventory::counts_of(list) == counts);

	String[*] with_unknown = { "Hookshot", "NotAnItem" };
	assert(startinventory::unknown_names(tmem, &with_unknown).len == 1);
}

fn void every_id_is_unique() @test
{
	foreach (usz index, entry : startinventory::ENTRIES)
	{
		assert(startinventory::entry_index_of(entry.id())!! == index);
		assert(entry.max_copies >= 1);
	}
}

fn void table_matches_zig() @test
{
	// The Zig table has 47 entries; spot-check its ends and every tiered line.
	assert(startinventory::ENTRY_COUNT == 47);
	StartingInventoryEntry first = startinventory::ENTRIES[0];
	assert(first.id() == "Sword_Kokiri" && first.label == "Kokiri Sword" && first.group == EQUIPMENT);
	StartingInventoryEntry last = startinventory::ENTRIES[46];
	assert(last.id() == "Heart_Piece" && last.label == "Piece of Heart" && last.group == HEARTS && last.max_copies == 3);
	assert(startinventory::ENTRIES[45].max_copies == 17);

	StartingInventoryEntry strength = startinventory::ENTRIES[startinventory::entry_index_of("Gauntlet_Gold")!!];
	assert(strength.max_copies == 3 && strength.tiers.len == 3);
	assert(strength.item_of_copy(0) == "Gauntlet_Goron");
	assert(strength.item_of_copy(2) == "Gauntlet_Gold");
	assert(strength.item_of_copy(9) == "Gauntlet_Gold");

	// Every entry's max equals its tier count when tiered.
	foreach (entry : startinventory::ENTRIES)
	{
		if (entry.tiers.len > 1) assert(entry.max_copies == entry.tiers.len, "%s", entry.label);
	}
}

fn void baseline_seed_1069_start() @test => @pool()
{
	// seed_1069's settings: ['Hookshot', 'Hookshot', 'HoverBoot', 'Melody_ZeldaLullaby'].
	String[*] setting_list = { "Hookshot", "Hookshot", "HoverBoot", "Melody_ZeldaLullaby" };
	StartingInventoryCounts counts = startinventory::counts_of(&setting_list);
	String[] keys = startinventory::item_keys_of(tmem, &counts);
	assert(keys.len == 4);
	assert(keys[0] == "HoverBoot");
	assert(keys[1] == "Hookshot");
	assert(keys[2] == "Longshot");
	assert(keys[3] == "Melody_ZeldaLullaby");
	String[] list = startinventory::list_of(tmem, &counts);
	assert(list[0] == "HoverBoot" && list[1] == "Hookshot" && list[2] == "Hookshot" && list[3] == "Melody_ZeldaLullaby");
	assert(startinventory::unknown_names(tmem, &setting_list).len == 0);
}

fn void counts_are_capped_at_max() @test
{
	String[*] too_many = { "Hookshot", "Hookshot", "Longshot", "Bottle", "Bottle", "Bottle", "Bottle", "Bottle" };
	StartingInventoryCounts counts = startinventory::counts_of(&too_many);
	assert(counts[startinventory::entry_index_of("Hookshot")!!] == 2);
	assert(counts[startinventory::entry_index_of("Bottle")!!] == 4);
	assert(@catch(startinventory::entry_index_of("NotAnItem")) == NOT_FOUND);
}
