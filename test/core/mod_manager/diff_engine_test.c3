// Tests for goggles::core::mod_manager::diff_engine (src/core/mod_manager/diff_engine.c3): the Zig reference's
// src/core/mod_manager/diff_engine.zig tests (release 0.8.9), same cases and expectations, plus a few edge cases.
module goggles::tests::core::mod_manager::diff_engine @test;
import goggles::core::mod_manager::diff_engine;
import goggles::core::hash;
import std::core::mem::alloc;

macro void free_slice(slice) => alloc::free(mem, slice.ptr);

fn void changed_bytes_become_ranges_close_runs_joined()
{
	char[] vanilla = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
	char[] modded = "AABBAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACCAA";
	FileMutation mutation = diff_engine::compute_file_mutation(mem, &vanilla, modded, diff_engine::diff_options(joined_gap_bytes: 4));
	defer mutation.free(mem);
	assert(mutation.kind == BYTE_RANGES);
	assert(mutation.ranges.len == 2);
	assert(mutation.ranges[0] == (OffsetRange){ .start = 2, .length = 2 });
	assert(mutation.ranges[1] == (OffsetRange){ .start = 46, .length = 2 });

	char[] short_vanilla = "AAAAAAAAAA";
	FileMutation joined = diff_engine::compute_file_mutation(mem, &short_vanilla, "ABAABAAAAA", diff_engine::diff_options(joined_gap_bytes: 4));
	defer joined.free(mem);
	assert(joined.ranges.len == 1);
	assert(joined.ranges[0] == (OffsetRange){ .start = 1, .length = 4 });
}

fn void another_length_the_same_bytes_and_a_new_file()
{
	char[] vanilla = "AAAA";
	FileMutation longer = diff_engine::compute_file_mutation(mem, &vanilla, "AAAAA");
	defer longer.free(mem);
	assert(longer.kind == WHOLE_FILE);
	FileMutation same = diff_engine::compute_file_mutation(mem, &vanilla, "AAAA");
	defer same.free(mem);
	assert(same.kind == UNCHANGED);
	FileMutation new_asset = diff_engine::compute_file_mutation(mem, null, "fresh");
	defer new_asset.free(mem);
	assert(new_asset.kind == NEW_ASSET);
}

fn void clean_merge_two_mods_changing_different_bytes_of_one_file()
{
	char[] vanilla = "0123456789abcdefghijklmnopqrstuvwxyz0123456789ABCDEF";
	char[] first_mod = "0123XX6789abcdefghijklmnopqrstuvwxyz0123456789ABCDEF";
	char[] second_mod = "0123456789abcdefghijklmnopqrstuvwxyz0123456789ABYYEF";
	FileMutation first = diff_engine::compute_file_mutation(mem, &vanilla, first_mod, diff_engine::diff_options(joined_gap_bytes: 0));
	defer first.free(mem);
	FileMutation second = diff_engine::compute_file_mutation(mem, &vanilla, second_mod, diff_engine::diff_options(joined_gap_bytes: 0));
	defer second.free(mem);

	MergeLayer[2] layers = {
		{ .mod_index = 0, .kind = first.kind, .ranges = first.ranges, .content_digest = hash::blake3_digest(first_mod) },
		{ .mod_index = 1, .kind = second.kind, .ranges = second.ranges, .content_digest = hash::blake3_digest(second_mod) },
	};
	LayerConflict[] conflicts = diff_engine::find_layer_conflicts(mem, &layers);
	defer free_slice(conflicts);
	assert(conflicts.len == 0);

	uint[2] priorities = { 1, 2 };
	sz[] order = diff_engine::order_layers_for_merge(mem, &priorities, {});
	defer free_slice(order);
	LayerContent[2] contents = {
		{ .kind = first.kind, .ranges = first.ranges, .content = first_mod },
		{ .kind = second.kind, .ranges = second.ranges, .content = second_mod },
	};
	LayerContent[2] ordered;
	foreach (i, layer : order) ordered[i] = contents[layer];
	char[] merged = diff_engine::synthesize_merged_file(mem, &vanilla, &ordered);
	defer free_slice(merged);
	assert((String)merged == "0123XX6789abcdefghijklmnopqrstuvwxyz0123456789ABYYEF");
}

fn void overlap_conflict_the_chosen_winners_bytes_are_written_last()
{
	char[] vanilla = "................................";
	char[] first_mod = "....AAAAAA......................";
	char[] second_mod = "......BBBBBB....................";
	FileMutation first = diff_engine::compute_file_mutation(mem, &vanilla, first_mod, diff_engine::diff_options(joined_gap_bytes: 0));
	defer first.free(mem);
	FileMutation second = diff_engine::compute_file_mutation(mem, &vanilla, second_mod, diff_engine::diff_options(joined_gap_bytes: 0));
	defer second.free(mem);
	MergeLayer[2] layers = {
		{ .mod_index = 0, .kind = first.kind, .ranges = first.ranges, .content_digest = hash::blake3_digest(first_mod) },
		{ .mod_index = 1, .kind = second.kind, .ranges = second.ranges, .content_digest = hash::blake3_digest(second_mod) },
	};
	LayerConflict[] conflicts = diff_engine::find_layer_conflicts(mem, &layers);
	defer free_slice(conflicts);
	assert(conflicts.len == 1);
	assert(conflicts[0].reason == OVERLAPPING_RANGES);

	// the player picks the first mod, though the second has the higher priority
	uint[2] priorities = { 1, 5 };
	LayerPrecedence[1] precedences = { { .winner = 0, .loser = 1 } };
	sz[] order = diff_engine::order_layers_for_merge(mem, &priorities, &precedences);
	defer free_slice(order);
	assert(order.len == 2 && order[0] == 1 && order[1] == 0);
	LayerContent[2] contents = {
		{ .kind = first.kind, .ranges = first.ranges, .content = first_mod },
		{ .kind = second.kind, .ranges = second.ranges, .content = second_mod },
	};
	LayerContent[2] ordered = { contents[order[0]], contents[order[1]] };
	char[] merged = diff_engine::synthesize_merged_file(mem, &vanilla, &ordered);
	defer free_slice(merged);
	assert((String)merged == "....AAAAAABB....................");
}

fn void new_asset_two_mods_adding_the_same_file_conflict_unless_the_bytes_match()
{
	MergeLayer[3] added = {
		{ .mod_index = 0, .kind = NEW_ASSET, .content_digest = hash::blake3_digest("one") },
		{ .mod_index = 1, .kind = NEW_ASSET, .content_digest = hash::blake3_digest("two") },
		{ .mod_index = 2, .kind = NEW_ASSET, .content_digest = hash::blake3_digest("one") },
	};
	LayerConflict[] conflicts = diff_engine::find_layer_conflicts(mem, &added);
	defer free_slice(conflicts);
	// 0-1 and 1-2 differ; 0-2 are the same bytes
	assert(conflicts.len == 2);
	assert(conflicts[0].reason == SAME_NEW_ASSET);
	assert(conflicts[0].first == 0 && conflicts[0].second == 1);
	assert(conflicts[1].first == 1 && conflicts[1].second == 2);

	LayerContent[1] layers = { { .kind = NEW_ASSET, .content = "one" } };
	char[] merged = diff_engine::synthesize_merged_file(mem, null, &layers);
	defer free_slice(merged);
	assert((String)merged == "one");
}

fn void a_whole_file_replacement_conflicts_with_any_change_to_the_file()
{
	OffsetRange[1] first_byte = { { .start = 0, .length = 1 } };
	MergeLayer[2] layers = {
		{ .mod_index = 0, .kind = WHOLE_FILE, .content_digest = hash::blake3_digest("long file") },
		{ .mod_index = 1, .kind = BYTE_RANGES, .ranges = &first_byte, .content_digest = hash::blake3_digest("x") },
	};
	LayerConflict[] conflicts = diff_engine::find_layer_conflicts(mem, &layers);
	defer free_slice(conflicts);
	assert(conflicts[0].reason == WHOLE_FILE_REPLACED);
}

fn void the_bytes_two_mods_both_write()
{
	OffsetRange[2] first = { { .start = 0x40, .length = 8 }, { .start = 0x100, .length = 4 } };
	OffsetRange[2] second = { { .start = 0x44, .length = 12 }, { .start = 0x200, .length = 1 } };
	OffsetRange[] shared = diff_engine::range_list_intersection(mem, &first, &second);
	defer free_slice(shared);
	assert(shared.len == 1);
	assert(shared[0] == (OffsetRange){ .start = 0x44, .length = 4 });
}

fn void contradicting_choices_fall_back_to_priority()
{
	uint[3] priorities = { 3, 2, 1 };
	LayerPrecedence[3] precedences = {
		{ .winner = 0, .loser = 1 },
		{ .winner = 1, .loser = 2 },
		{ .winner = 2, .loser = 0 },
	};
	sz[] order = diff_engine::order_layers_for_merge(mem, &priorities, &precedences);
	defer free_slice(order);
	assert(order.len == 3);
}

// ------------------------------------------------------------------------------------- extra cases (not in Zig)

fn void too_many_ranges_count_as_a_whole_file()
{
	char[] vanilla = "AAAAAAAAAAAA";
	char[] modded = "BABABABABABA";
	FileMutation capped = diff_engine::compute_file_mutation(mem, &vanilla, modded, diff_engine::diff_options(joined_gap_bytes: 0, max_range_count: 5));
	defer capped.free(mem);
	assert(capped.kind == WHOLE_FILE && capped.ranges.len == 0);
	FileMutation fits = diff_engine::compute_file_mutation(mem, &vanilla, modded, diff_engine::diff_options(joined_gap_bytes: 0, max_range_count: 6));
	defer fits.free(mem);
	assert(fits.kind == BYTE_RANGES && fits.ranges.len == 6);
}

fn void an_empty_vanilla_file_is_not_a_new_asset()
{
	char[] empty_vanilla = "";
	FileMutation unchanged = diff_engine::compute_file_mutation(mem, &empty_vanilla, "");
	defer unchanged.free(mem);
	assert(unchanged.kind == UNCHANGED);
}

fn void changes_past_a_word_boundary_and_at_the_end()
{
	// differences inside the word-at-a-time skip and in the trailing bytes after the last full word
	char[] vanilla = "0123456789ABCDEFGHIJ";
	char[] modded = "0123456789ABCDEFGHIx";
	FileMutation tail = diff_engine::compute_file_mutation(mem, &vanilla, modded);
	defer tail.free(mem);
	assert(tail.kind == BYTE_RANGES && tail.ranges.len == 1);
	assert(tail.ranges[0] == (OffsetRange){ .start = 19, .length = 1 });
}

fn void a_byte_range_layer_that_no_longer_fits_is_skipped()
{
	char[] vanilla = "aaaa";
	OffsetRange[1] second_byte = { { .start = 1, .length = 1 } };
	LayerContent[2] layers = {
		{ .kind = WHOLE_FILE, .content = "bbbbbb" },
		{ .kind = BYTE_RANGES, .ranges = &second_byte, .content = "aXaa" },
	};
	char[] merged = diff_engine::synthesize_merged_file(mem, &vanilla, &layers);
	defer free_slice(merged);
	assert((String)merged == "bbbbbb");
}

fn void without_choices_priority_orders_the_layers()
{
	uint[4] priorities = { 5, 1, 5, 0 };
	sz[] order = diff_engine::order_layers_for_merge(mem, &priorities, {});
	defer free_slice(order);
	assert(order.len == 4 && order[0] == 3 && order[1] == 1 && order[2] == 0 && order[3] == 2);
}
