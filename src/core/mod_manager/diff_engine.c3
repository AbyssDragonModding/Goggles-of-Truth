// The Mod Manager's range diff and merge engine (pure: no files, no threads). Zig: src/core/mod_manager/diff_engine.zig.
//
// A mod's file is compared with the game's own (vanilla) copy of the same file, both decompressed. What the mod
// changed is kept as a sorted list of byte ranges (`OffsetRange`). Two mods that change the same file can be merged
// automatically when their ranges don't overlap: the merged file is the vanilla file with each mod's changed bytes
// written over it. When ranges overlap (or a mod replaces the whole file, or two mods add the same new file with
// different bytes) the player chooses which mod wins; `order_layers_for_merge` turns those choices into the order the
// layers are written in, so the winner's bytes are written last.
//
// Text assets are diffed as bytes too: the game's romfs holds almost no plain text (texts are MSBT inside SARC
// archives), and a byte range is exact for both.
//
// Zig's functions here return error.OutOfMemory; C3's allocators stop the program when memory runs out instead, so
// these return plain values. Every returned slice is allocated with the allocator passed in (free it with
// `alloc::free(allocator, slice.ptr)`); an empty result is an empty slice that owns nothing, as in Zig.
module goggles::core::mod_manager::diff_engine;
import std::collections::list;
import std::core::mem::alloc;

<* A run of changed bytes in a decompressed file: [start, start + length). *>
struct OffsetRange
{
	ulong start;
	ulong length;
}

fn ulong OffsetRange.end_offset(self) => self.start + self.length;

<* Same start and length (C3 structs have no `==` of their own; Zig's expectEqual compared the fields). *>
fn bool OffsetRange.equals(self, OffsetRange other) @operator(==)
{
	return self.start == other.start && self.length == other.length;
}

fn bool OffsetRange.overlaps_range(self, OffsetRange other)
{
	return self.start < other.end_offset() && other.start < self.end_offset();
}

<* How a mod changes one file. The ordinals are the Zig enum's u8 values. *>
enum MutationKind : char
{
	NEW_ASSET,   // 0: the game has no such file: the mod adds it
	BYTE_RANGES, // 1: the same length as the game's file, some byte ranges changed
	WHOLE_FILE,  // 2: another length (or too many scattered changes to list): the whole file is replaced
	UNCHANGED,   // 3: byte for byte the game's own file (it changes nothing)
}

<* What `compute_file_mutation` found. `ranges` is owned by the caller's allocator (empty unless BYTE_RANGES). *>
struct FileMutation
{
	MutationKind kind;
	OffsetRange[] ranges;
}

<* Zig: deinit. Frees the ranges and leaves an empty list. *>
fn void FileMutation.free(&self, Allocator allocator)
{
	if (self.ranges.len > 0) alloc::free(allocator, self.ranges.ptr);
	self.ranges = {};
}

struct DiffOptions
{
	<*
	 Two changed runs this close together are kept as one range. Why: a recoloured texture or edited table changes
	 most bytes of a region, with a few equal bytes in between; listing each run apart would make millions of tiny
	 ranges. The equal bytes inside a joined range are written back as they were, so a merge stays exact; only a
	 second mod changing those very bytes is reported as an overlap (a safe false alarm).
	*>
	ulong joined_gap_bytes;
	<* More ranges than this and the file counts as replaced whole (the merge would gain nothing). *>
	sz max_range_count;
}

const ulong DEFAULT_JOINED_GAP_BYTES = 16;
const sz DEFAULT_MAX_RANGE_COUNT = 65536;
<* Zig: `.{}` (every option at its default). *>
const DiffOptions DEFAULT_DIFF_OPTIONS = { .joined_gap_bytes = DEFAULT_JOINED_GAP_BYTES, .max_range_count = DEFAULT_MAX_RANGE_COUNT };

<*
 Diff options with Zig's defaults for any option left out, so `diff_options(joined_gap_bytes: 4)` is Zig's
 `.{ .joined_gap_bytes = 4 }`.
*>
fn DiffOptions diff_options(ulong joined_gap_bytes = DEFAULT_JOINED_GAP_BYTES, sz max_range_count = DEFAULT_MAX_RANGE_COUNT)
{
	return { .joined_gap_bytes = joined_gap_bytes, .max_range_count = max_range_count };
}

<*
 Compares a mod's decompressed file with the game's. `vanilla` null: the game has no such file (a pointer, because an
 empty vanilla file and a missing one are different answers; Zig: `?[]const u8`).
*>
fn FileMutation compute_file_mutation(Allocator allocator, char[]* vanilla, char[] modded, DiffOptions options = DEFAULT_DIFF_OPTIONS)
{
	if (vanilla == null) return { .kind = NEW_ASSET };
	char[] base = *vanilla;
	if (base.len != modded.len) return { .kind = WHOLE_FILE };

	List{OffsetRange} ranges;
	ranges.init(allocator, initial_capacity: 0);
	defer ranges.free();
	sz offset = 0;
	while (offset < base.len)
	{
		// skip equal bytes quickly, a machine word at a time
		// (mem::equals compares the bytes: `==` on two slices would compare where they point)
		if (offset + 8 <= base.len && mem::equals(base[offset:8], modded[offset:8]))
		{
			offset += 8;
			continue;
		}
		if (base[offset] == modded[offset])
		{
			offset += 1;
			continue;
		}
		sz run_start = offset;
		while (offset < base.len && base[offset] != modded[offset]) offset += 1;
		OffsetRange run = { .start = (ulong)run_start, .length = (ulong)(offset - run_start) };
		if (ranges.len() > 0)
		{
			OffsetRange* last = ranges.get_ref(ranges.len() - 1);
			// runs are found in order, so the new run never starts before the last one ends (no wrap)
			if (run.start - last.end_offset() <= options.joined_gap_bytes)
			{
				last.length = run.end_offset() - last.start;
				continue;
			}
		}
		if (ranges.len() == options.max_range_count) return { .kind = WHOLE_FILE };
		ranges.push(run);
	}
	if (ranges.len() == 0) return { .kind = UNCHANGED };
	return { .kind = BYTE_RANGES, .ranges = ranges.to_array(allocator) };
}

<* True when two sorted, non-overlapping range lists share at least one byte. *>
fn bool range_lists_overlap(OffsetRange[] first, OffsetRange[] second)
{
	sz first_index = 0;
	sz second_index = 0;
	while (first_index < first.len && second_index < second.len)
	{
		OffsetRange a = first[first_index];
		OffsetRange b = second[second_index];
		if (a.overlaps_range(b)) return true;
		if (a.end_offset() <= b.start)
		{
			first_index += 1;
		}
		else
		{
			second_index += 1;
		}
	}
	return false;
}

<*
 The bytes two sorted range lists both cover (sorted, no two touching), allocated with `allocator`: where two mods
 write the same bytes.
*>
fn OffsetRange[] range_list_intersection(Allocator allocator, OffsetRange[] first, OffsetRange[] second)
{
	List{OffsetRange} shared;
	shared.init(allocator, initial_capacity: 0);
	defer shared.free();
	sz first_index = 0;
	sz second_index = 0;
	while (first_index < first.len && second_index < second.len)
	{
		OffsetRange a = first[first_index];
		OffsetRange b = second[second_index];
		ulong start = max(a.start, b.start);
		ulong end = min(a.end_offset(), b.end_offset());
		if (start < end) shared.push({ .start = start, .length = end - start });
		if (a.end_offset() <= b.end_offset())
		{
			first_index += 1;
		}
		else
		{
			second_index += 1;
		}
	}
	return shared.to_array(allocator);
}

<* One enabled mod's version of a file, as the conflict check and the merge see it. *>
struct MergeLayer
{
	<* the caller's index for the mod (into its own list) *>
	sz mod_index;
	MutationKind kind;
	OffsetRange[] ranges;
	<* a digest of the mod's file bytes: two mods with the same bytes never conflict *>
	char[32] content_digest;
}

<* Why two mods can't both have their way with a file. The ordinals are the Zig enum's u8 values. *>
enum ConflictReason : char
{
	OVERLAPPING_RANGES,  // 0: both change some of the same bytes
	WHOLE_FILE_REPLACED, // 1: one replaces the whole file (another length), so the other's changes can't be laid over it
	SAME_NEW_ASSET,      // 2: both add the same new file, with different bytes
}

<* Two layers of one file that conflict (`first` and `second` are indices into the layers given). *>
struct LayerConflict
{
	sz first;
	sz second;
	ConflictReason reason;
}

<*
 Every pair of layers that can't be merged automatically. Layers with the same bytes, and layers that change
 nothing, never conflict.
*>
fn LayerConflict[] find_layer_conflicts(Allocator allocator, MergeLayer[] layers)
{
	List{LayerConflict} conflicts;
	conflicts.init(allocator, initial_capacity: 0);
	defer conflicts.free();
	foreach (first_index, first : layers)
	{
		for (sz second_index = first_index + 1; second_index < layers.len; second_index++)
		{
			ConflictReason reason;
			if (!find_conflict_reason_between(first, layers[second_index], &reason)) continue;
			conflicts.push({ .first = first_index, .second = second_index, .reason = reason });
		}
	}
	return conflicts.to_array(allocator);
}

<* True (and the reason in `reason`) when the two layers conflict. Zig: conflictReasonBetween returning `?ConflictReason`. *>
fn bool find_conflict_reason_between(MergeLayer first, MergeLayer second, ConflictReason* reason) @private
{
	if (mem::equals(first.content_digest[..], second.content_digest[..])) return false;
	if (first.kind == UNCHANGED || second.kind == UNCHANGED) return false;
	if (first.kind == NEW_ASSET || second.kind == NEW_ASSET)
	{
		*reason = SAME_NEW_ASSET;
		return true;
	}
	if (first.kind == WHOLE_FILE || second.kind == WHOLE_FILE)
	{
		*reason = WHOLE_FILE_REPLACED;
		return true;
	}
	if (!range_lists_overlap(first.ranges, second.ranges)) return false;
	*reason = OVERLAPPING_RANGES;
	return true;
}

<* The player's choice for one conflicting pair: `winner` and `loser` are indices into the layers. *>
struct LayerPrecedence
{
	sz winner;
	sz loser;
}

<*
 The order to write the layers in (indices into the layers, allocated with `allocator`), so every chosen winner is
 written after its loser. Without a choice between two layers, the mod with the higher priority (`priorities[layer]`,
 larger wins) is written later. Choices that contradict each other (a beats b, b beats c, c beats a) can't all hold:
 priority decides those.
*>
fn sz[] order_layers_for_merge(Allocator allocator, uint[] priorities, LayerPrecedence[] precedences)
{
	sz layer_count = priorities.len;
	List{sz} order;
	order.init(allocator, initial_capacity: 0);
	defer order.free();
	@pool()
	{
		// Kahn's topological sort over "loser before winner", always taking the lowest-priority layer that is free
		sz[] losers_waiting_count = alloc::new_array(tmem, sz, layer_count);
		foreach (precedence : precedences) losers_waiting_count[precedence.winner] += 1;
		bool[] placed = alloc::new_array(tmem, bool, layer_count);

		while (order.len() < layer_count)
		{
			bool found_layer = false;
			sz chosen = 0;
			for (sz layer = 0; layer < layer_count; layer++)
			{
				if (placed[layer] || losers_waiting_count[layer] != 0) continue;
				if (!found_layer || is_written_earlier(priorities, layer, chosen))
				{
					chosen = layer;
					found_layer = true;
				}
			}
			// a cycle of choices: take the lowest-priority layer left and let priority settle the rest
			if (!found_layer)
			{
				for (sz layer = 0; layer < layer_count; layer++)
				{
					if (placed[layer]) continue;
					if (!found_layer || is_written_earlier(priorities, layer, chosen))
					{
						chosen = layer;
						found_layer = true;
					}
				}
			}
			// proven: fewer layers placed than exist, so one is left and found_layer is true here
			placed[chosen] = true;
			order.push(chosen);
			foreach (precedence : precedences)
			{
				if (precedence.loser == chosen && losers_waiting_count[precedence.winner] > 0) losers_waiting_count[precedence.winner] -= 1;
			}
		}
	};
	return order.to_array(allocator);
}

<* Lower priority is written first; equal priorities keep the layers' order. *>
fn bool is_written_earlier(uint[] priorities, sz layer, sz other) @private
{
	if (priorities[layer] != priorities[other]) return priorities[layer] < priorities[other];
	return layer < other;
}

<* One layer's bytes for `synthesize_merged_file`: the mod's whole decompressed file. *>
struct LayerContent
{
	MutationKind kind;
	OffsetRange[] ranges;
	char[] content;
}

<*
 The merged file (allocated with `allocator`): the game's bytes (`vanilla`, null for a new asset) with each layer
 written over them in order. A whole-file layer replaces everything written so far; a byte-range layer writes its
 changed bytes. A range layer that no longer fits (a longer or shorter file was laid under it) is skipped; the
 conflict check reports that pair, so it only happens when the player chose the whole-file mod to lose and its length
 still differs.
*>
fn char[] synthesize_merged_file(Allocator allocator, char[]* vanilla, LayerContent[] layers_in_write_order)
{
	List{char} merged;
	merged.init(allocator, initial_capacity: 0);
	defer merged.free();
	if (vanilla != null) merged.push_all(*vanilla);
	foreach (layer : layers_in_write_order)
	{
		switch (layer.kind)
		{
			case UNCHANGED:
				break;
			case NEW_ASSET:
			case WHOLE_FILE:
				merged.clear();
				merged.push_all(layer.content);
			case BYTE_RANGES:
				if (layer.content.len != merged.len()) continue;
				char[] merged_bytes = merged.array_view();
				foreach (range : layer.ranges)
				{
					sz start = (sz)range.start;
					sz end = (sz)range.end_offset();
					merged_bytes[start:end - start] = layer.content[start:end - start];
				}
		}
	}
	return merged.to_array(allocator);
}
