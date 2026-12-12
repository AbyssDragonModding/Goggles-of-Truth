# goggles::core::mod_manager::diff_engine (row 13, commit 7de116b): notes for diff_index / manifest threads

`import goggles::core::mod_manager::diff_engine;` Zig -> C3:

- `OffsetRange{start,length: u64}` -> `OffsetRange{ulong start, length}`; `endOffset` -> `end_offset()`,
  `overlapsRange` -> `overlaps_range()`. Added `OffsetRange.equals` as `@operator(==)` (C3 structs have no `==`).
- `MutationKind` -> `enum MutationKind : char { NEW_ASSET, BYTE_RANGES, WHOLE_FILE, UNCHANGED }` (ordinals = Zig u8 values 0..3;
  use `.ordinal` / `MutationKind.from_ordinal(n)` for serialized bytes).
- `ConflictReason` -> `enum ConflictReason : char { OVERLAPPING_RANGES, WHOLE_FILE_REPLACED, SAME_NEW_ASSET }` (0..2).
- `FileMutation{kind, ranges}`; `deinit(allocator)` -> `free(allocator)`.
- `DiffOptions{ulong joined_gap_bytes; sz max_range_count}` (C3 has no field defaults): `DEFAULT_DIFF_OPTIONS` const, or
  `diff_engine::diff_options(joined_gap_bytes: 4)` = Zig `.{ .joined_gap_bytes = 4 }`.
- `computeFileMutation(alloc, ?[]const u8 vanilla, modded, opts)` -> `compute_file_mutation(alloc, char[]* vanilla, modded, opts = DEFAULT)`:
  **vanilla is a pointer**, `null` = no such game file (keeps empty file vs missing apart). Call as `&vanilla_bytes`.
- `rangeListsOverlap` -> `range_lists_overlap`; `rangeListIntersection` -> `range_list_intersection(alloc, a, b)`.
- `MergeLayer{sz mod_index; kind; ranges; char[32] content_digest}`, `LayerConflict{sz first, second; reason}`,
  `LayerPrecedence{sz winner, loser}`, `LayerContent{kind; ranges; char[] content}`.
- `findLayerConflicts` -> `find_layer_conflicts(alloc, layers)`; `orderLayersForMerge(alloc, []const u32, precs)` ->
  `order_layers_for_merge(alloc, uint[] priorities, precs) -> sz[]`; `synthesizeMergedFile(alloc, ?[]const u8, layers)` ->
  `synthesize_merged_file(alloc, char[]* vanilla, layers) -> char[]`.
- No `try`: C3 allocators panic on OOM, so these return plain values. Returned slices belong to the allocator passed in;
  free with `alloc::free(allocator, slice.ptr)` (empty results are `{}` and own nothing, like Zig's `&.{}`).

Gotchas: `sz` is **signed** (long) in 0.8.6 — casting `sz` -> `ulong` needs an explicit cast. Test digests use
`hash::blake3_digest`, same as Zig's `Blake3.hash`.
