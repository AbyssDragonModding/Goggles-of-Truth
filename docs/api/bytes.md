# goggles::core::bytes (row 2, commit 6127952): notes for sarc/nup/byml/... threads

Zig -> C3 names (`import goggles::core::bytes;`):
- `error.InvalidData` -> `bytes::INVALID_DATA` (an `excuse`). Reads return optionals: `bytes::u32_at(data, off)!`.
- u8At/u16At/u32At/i32At/u64At/f32At/u24At -> u8_at/u16_at/u32_at/i32_at/u64_at/f32_at/u24_at (char/ushort/uint/int/ulong/float/uint).
- sliceAt(data, start, end) -> slice_at (end exclusive, as Zig). cStringAt -> c_string_at.
- putU16/putU32/putI32/putU64 -> put_u16/... (no fault; safe mode panics out of range, like Zig slices).
- alignUp -> align_up.
- Buffer: `Buffer b; b.init(allocator); defer b.free();` (Zig deinit -> free). Methods: len, bytes, append, append_byte,
  append_zeros, append_u16/u32/u64, align_with, align_to, reserve, put_u16/u32/u64, to_owned_slice.
  Appends return void (C3 allocators panic on OOM), so drop Zig's `try` there.

Gotchas found:
- In C3 0.8.6 the size type is `sz`, optionals are `T?`, faults are returned as `NAME~`.
- `==` on two `char[]` slices compares pointer+len, NOT contents. Compare arrays by value, `(String)` casts, or `mem::equals`.
- Bounds checks use `data.len - offset < size`, same answer as Zig's `offset + size > data.len` but never wraps.
