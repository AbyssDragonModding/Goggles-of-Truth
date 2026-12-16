# goggles::formats::byml (row 33): notes for every thread that reads or patches BYML (patches, world, actors, ...)

`import goggles::formats::byml;` (imports core/bytes). Zig -> C3:

- `error.InvalidData` -> `bytes::INVALID_DATA` (reused from core/bytes, not a new excuse). No OutOfMemory (C3
  allocators panic), so builders that only allocate (`put`, `append`, `clone`, `ensure_*`, `*_create`) return plain values.
- `Value` (tagged union) -> `struct Value { ValueKind kind; union { String string; char[] binary; bool boolean;
  int int32; float float32; uint uint32; long int64; ulong uint64; double float64; Array* array; Dict* dict; } }`
  - `ValueKind { STRING, BINARY, BOOL, INT, FLOAT, UINT, INT64, UINT64, DOUBLE, NULL, ARRAY, DICT }`.
  - Field renames (C3 keywords/type names): `.bool` -> `boolean`, `.int` -> `int32`, `.float` -> `float32`,
    `.uint` -> `uint32`, `.double` -> `float64`. Zig `switch (v)` -> `switch (v.kind)`; `v == .dict` -> `v.kind == DICT`.
  - Literals: Zig `.{ .uint = 3 }` -> `byml::uint_value(3)`; also `string_value`, `binary_value`, `bool_value`,
    `int_value`, `float_value`, `int64_value`, `uint64_value`, `double_value`, `array_value(Array*)`,
    `dict_value(Dict*)`, const `byml::NULL_VALUE` (Zig `.null`).
  - `asInt() ?i128` -> `as_int()` returning `int128?`; `asFloat` -> `as_float()` (`double?`); `asString` -> `as_string()`
    (`String?`); `asDict`/`asArray` -> `as_dict()`/`as_array()`. Zig's null is the fault `TYPE_MISMATCH`.
    Zig `if (v.asInt()) |n|` -> `if (try n = v.as_int())`; `orelse 0` -> `?? 0`.
  - `isTruthy` -> `is_truthy()`; `looseEql(a, b)` -> `a.loose_equals(b)`; `exactEql(a, b)` -> `a.exact_equals(b)`;
    `clone(allocator)` -> `clone(allocator)`; `sameIntType(n)` -> `same_int_type(int128 n)`.
- `Array { ValueList items; }` (`List{Value}`). `Array.create(a)` -> `byml::array_create(a)`; `append(a, v)` ->
  `append(v)` (no allocator: the array grows with the allocator it was created with); `len()`.
  Zig `arr.items.items` -> `arr.items.array_view()` / `foreach (item : arr.items)` / `arr.items[i]`.
- `Entry { String key; Value value; }`.
- `Dict { EntryList entries; }` (`List{Entry}`, keeps read/insert order). `Dict.create(a)` -> `byml::dict_create(a)`.
  - `get(key)` -> `Value?` (NOT_FOUND); `getPtr` -> `get_ref` (`Value*?`); `contains`; `getString/getInt/getDict/getArray`
    -> `get_string/get_int/get_dict/get_array` (NOT_FOUND when missing, TYPE_MISMATCH when another type; Zig null for both).
  - `put(a, key, v)` -> `put(key, v)`; `remove(key)` -> `bool`; `ensureDict(a, key)` / `ensureArray(a, key)` ->
    `ensure_dict(key)` / `ensure_array(key)` (new containers use the dictionary's own allocator).
  - Keys are not copied (same as Zig): a key built in scratch memory must outlive the tree.
- `Document { root: ?Value, version, big_endian }` -> `Document { bool has_root; Value root; ushort version; bool big_endian; }`
  (`root` is NULL_VALUE when there is none). Zig `doc.root.?` -> `doc.root` after checking `doc.has_root`.
- `load(a, data)` -> `byml::load(allocator, data)` returning `Document?`; `loadDict` -> `load_dict` returning `Dict*?`.
  Strings and binary data point into `data`: keep it alive as long as the tree.
- `patchRootU32(a, data, key, v)` -> `patch_root_u32(allocator, data, key, v)` returning a patched copy (`char[]?`).
- `dump(a, ?Value root, version, big_endian)` -> `dump(allocator, Value* root, ushort version, bool big_endian)`:
  **root is a pointer**, `null` = write a file without a root. `dumpDefault(a, root)` -> `dump_default(allocator, root)`
  (little-endian version 7). The result belongs to `allocator` (`alloc::free(allocator, bytes)` if it isn't an arena).

Memory: like Zig, a tree is freed all at once. Pass an arena or `tmem` inside your `@pool()` to `load`/`*_create`; don't
open an inner `@pool` between building a tree and using it. `dump` and `patch_root_u32` keep their scratch memory in
their own arena on top of the given allocator, so passing `tmem` (or `mem`) is fine.

Differences from Zig (none change output):
- Sub-tree de-duplication groups candidates with FNV-1a instead of Wyhash. The hash only picks candidates;
  `exact_equals` decides, so written bytes are the same (checked below).
- `as_float` converts the 128-bit integer through long/ulong (every BYML integer fits one), rounding as Zig's
  @floatFromInt does, so no compiler-rt 128-bit float conversion is needed.
- `patch_root_u32`: where Zig indexes `data[entry_at + 3]` unchecked (a crash on a file cut off right there), C3 returns
  INVALID_DATA.

Parity checked: all 4617 plain .bgyml files in the romfs and 3600 corrupted copies of 300 of them went through the Zig
reference and this module. The parse trees, little- and big-endian writes, big-endian re-reads, an edited copy,
`patch_root_u32`, the equality results and the faults were all identical. 13 romfs files are rejected by both (INVALID_DATA),
and 3625 write back byte-identical. `test/formats/byml_test.c3` pins Zig's bytes for synthetic edge cases (shared
sub-trees, shared 64-bit values, byte-ordered tables, a repeated key, big-endian, no root). It also re-checks 8 real
files and the whole-romfs counts when the romfs is present (they skip when it isn't).

Gotchas found:
- C3 has no `long.min`/`ulong.max`: write the literal.
- `bswap` needs `import std::bits;`.
- `uint + sz` in an offset sum is an error ("widening may be done in more than one way"): cast the uint to `sz` first.
- A `String` HashMap key compares by content (`char[]` would compare pointers): the writer's key/string index maps
  use `HashMap{String, uint}`.
