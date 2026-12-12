# goggles::formats::restbl (row 50): notes for patches / pickups / hardcore / qol / tunic_colors threads

`import goggles::formats::restbl;` Zig -> C3:

| Zig (`restbl.zig`) | C3 (`src/formats/restbl.c3`) |
| :--- | :--- |
| `Restbl` | `restbl::Restbl { Allocator allocator; uint version; uint name_size; SizeByCrc size_by_crc; SizeByName size_by_name; }` |
| field `crc: AutoHashMap(u32, u32)` | `size_by_crc` (`HashMap{uint, uint}`, alias `restbl::SizeByCrc`) |
| field `names: StringHashMap(u32)` | `size_by_name` (`HashMap{String, uint}`, alias `restbl::SizeByName`; the map copies the keys) |
| `Restbl.parse(alloc, data) !Restbl` | `restbl::parse(Allocator, char[] data) -> Restbl?` (a free function; names copied, `data` may be freed after) |
| `deinit()` | `free()` |
| `get(path) ?u32` | `get_size(char[] path) -> uint?`, fault `restbl::MISSING_ENTRY` when absent |
| `crcTaken(path) bool` | `is_crc_taken(char[] path) -> bool` |
| `set(path, size) !void` | `set_size(char[] path, uint size)` (no fault: Zig's only error was OutOfMemory) |
| `serialize(alloc) ![]u8` | `serialize(Allocator) -> char[]?`, owned by the allocator (`alloc::free(allocator, bytes)`) |
| `error.InvalidData` | `bytes::INVALID_DATA` (reused from core/bytes, as sarc does) |
| `error.OutOfMemory` | none: C3 allocators stop the program when memory runs out |

Caller patterns:
- Zig `if (restbl.get(p)) |old| ...` -> `if (try old = table.get_size(p)) ...`.
- Zig `restbl.get(p) != null` -> `@ok(table.get_size(p))`; `orelse return null` -> `if (catch table.get_size(p)) return ...`.
- Zig `var r = Restbl.parse(a, d) catch ...; defer r.deinit();` -> `restbl::Restbl r = restbl::parse(a, d)!; defer r.free();`.
- The CRC is `hash::crc32_checksum(path)` (Zig `hash.crc32`).

Differences from Zig:
- In `parse`, a name entry's stride is computed as `(sz)name_size + 4`. Zig computes `name_size + 4` in u32, which traps
  (Debug) or wraps (ReleaseFast) for name_size > 0xFFFFFFFB; such a table can't be read by either (its entries are past
  the end), so both return InvalidData for any real file.
- Sorting uses `sort::quicksort` (unstable). Keys are unique in both maps, so the output equals Zig's `std.mem.sort`.
  Names are ordered by raw bytes (shorter prefix first), as Zig's `std.mem.order`.

Parity checked:
- `test/formats/restbl_test.c3` pins a synthetic table (unsorted CRCs, a duplicate CRC, a full-width name, an empty name,
  bytes after a name's zero) and its written bytes before and after edits, against output printed by a throwaway program
  built from the frozen `restbl.zig`; also every malformed-input case and the name-too-long write error.
- The real table `System/Resource/ResourceSizeTable.Product.111.Nin_Ounce_NVN2.rsizetable.zs` (plain zstd, no dictionary;
  1 761 406 bytes decompressed: version 1, name field 160, 219 968 CRC entries, 10 names) writes back byte-identical,
  and after four edits (a name entry, an existing CRC entry, two new CRC entries) matches Zig's SHA-256. That test reads
  a decompressed copy from the `GOGGLES_RESTBL_FILE` environment variable and skips when it is unset (formats/zstd was not
  translated yet); once zstd exists it can read the romfs file directly.
