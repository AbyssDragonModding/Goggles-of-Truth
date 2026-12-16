# goggles::formats::elink (row 79): notes for the generator/navi_colors thread

`import goggles::formats::elink;` Translated from `src/formats/elink.zig`. Reads the effect-link table
(`ELink2/elink2.Product.110.belnk.zs`, XLNK version 0x24; the romfs file is zstd-compressed, so decompress it with a
`zstd::Context` loaded from `Pack/ZsDic.pack.zs` first) and writes a copy with new asset parameter records appended.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `ElinkError.InvalidData` | `bytes::INVALID_DATA` |
| `ElinkError.OutOfMemory` | none (C3 allocators stop the program) |
| a `null` result (`?usize`, `?u6`, `?[]const u8`) | the fault `elink::NOT_FOUND` |
| `AssetCall{entry_pos, is_container, param_start}` | same fields (`usz entry_pos`, `bool`, `ulong`) |
| `AssetParams{}` / `.has(u6)` / `.set(u6, u32)` | `elink::AssetParams params;` (zeroed) / `has(char)` / `set(char, uint)` (index < 64, contract-checked) |
| `directValueWord(i)` | `elink::direct_value_word(uint) -> uint` |
| `ElinkTable.parse(data)` | `elink::parse(char[]) -> ElinkTable?` (borrows the bytes) |
| `findUser(name) -> ?usize` | `table.find_user(String) -> usz?` |
| `assetParamIndex(name) -> ?u6` | `table.asset_param_index(String) -> char?` |
| `assetCallCount(user_pos)` | `table.asset_call_count(usz) -> usz?` |
| `assetCall(user_pos, i)` | `table.asset_call(usz, usz) -> AssetCall?` |
| `readAssetParams(param_start)` | `table.read_asset_params(ulong) -> AssetParams?` |
| `nameOfValue(word) -> ?[]const u8` | `table.name_of_value(uint) -> char[]?` (a view into the file; NOT_FOUND for a non-name word) |
| `nearestDirectValue(f32)` | `table.nearest_direct_value(float) -> uint?` |
| `ElinkWriter.init(a, &table)` / `deinit` | `elink::ElinkWriter writer; writer.init(a, &table); defer writer.free();` |
| `repointCall(call, &params)` | `writer.repoint_call(AssetCall, AssetParams*) -> void?` |
| `finish() -> []u8` | `writer.finish() -> char[]?` (free with `alloc::free(a, file.ptr)`; the writer is left empty) |

The `ElinkTable` fields keep their Zig names (`user_count`, `user_pos_table_pos`, `asset_param_base`, ...), as `usz`.

Mapping `orelse` in navi_colors: `(try t.assetParamIndex("Red")) orelse return error.InvalidData` becomes
`table.asset_param_index("Red") ?? bytes::INVALID_DATA~`, but `try ... orelse continue` (as for `nameOfValue`) skips only
the null case and still propagates InvalidData: keep that by checking `@catch(...) == elink::NOT_FOUND` before
continuing, and passing any other fault on.

## Differences from Zig

- Positions are `usz` added with C3's wrapping arithmetic, like Zig's release build (ReleaseFast). Zig's Debug build
  would panic on such an overflow instead; it only happens on files with absurd 64-bit fields. A position past
  `sz::max` is INVALID_DATA when read (Zig's read there is out of bounds too).
- `finish` checks the 4 GiB limit before writing the size, so on failure the writer keeps its bytes (freed by `free`),
  as Zig's `deinit` would after its failed cast.
- `ElinkWriter.init` cannot fail (Zig's could only fail with OutOfMemory).

## Parity

`test/formats/elink_test.c3`: Zig's two tests (with its test-file builder ported), plus values printed by a throwaway
Zig program on the frozen `elink.zig`: the test file and its changed copy byte for byte, and on the real game table
(skipped when the romfs is missing) the header fields, parameter indices (RuntimeAssetName 1, Red/Green/Blue/Alpha
20-23, Scale 13), Navi's users (`Npc_Navi`, `Dm_Npc_Navi`, 77 calls each), 13 nearest direct values, a dump of all 23852
calls of all 1267 users (SHA-256) and a Navi tint done the navi_colors way (70 calls, 2422792 bytes, SHA-256). The
harness is in the session notes folder (`elink-parity-harness.zig`).
