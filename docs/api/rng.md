# goggles::core::rng (row 32): src/core/rng.zig -> src/core/rng.c3

The seed's random stream. Every placement depends on it, so every draw must match Zig bit for bit.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `Rng` (struct wrapping `std.Random.DefaultPrng`) | `Rng` { `Xoshiro256 prng;` } |
| `Rng.init(seed)` | `rng::from_seed(ulong seed) -> Rng` |
| `Rng.fromText(text)` | `rng::from_text(char[] text) -> Rng` |
| `rng.next()` | `rng.next() -> ulong` |
| `rng.float()` | `rng.fraction() -> double` (`float` is a C3 type keyword, so it cannot be a method name) |
| `rng.below(n)` | `rng.below(usz n) -> usz` |
| `rng.intRange(lo, hi)` | `rng.int_range(long lo, long hi) -> long` |
| `rng.shuffle(T, items)` | `rng.shuffle(items)` (macro: any slice, no type argument) |
| `rng.weighted(weights)` | `rng.weighted(double[] weights) -> usz` |
| `rng.random()` (a `std.Random`) | `rng.prng` (the `Xoshiro256`, with std.Random's helpers as methods) |

`Xoshiro256` (Zig's `std.Random.DefaultPrng` / `Xoshiro256` plus the `std.Random` helpers, bit-exact to Zig 0.17.1):

| Zig | C3 |
| :-- | :-- |
| `std.Random.DefaultPrng.init(seed)` | `rng::xoshiro256_from_seed(ulong seed) -> Xoshiro256` |
| `prng.s` | `prng.state` (`ulong[4]`) |
| `prng.next()` / `random.int(u64)` | `prng.next()` / `prng.random_u64()` (the same draw) |
| `random.int(u8)` | `prng.random_byte()` (one whole draw, low byte) |
| `random.bytes(buf)` | `prng.fill_bytes(char[] buffer)` |
| `random.uintLessThan(u64/usize, n)` | `prng.uint_less_than(ulong n)` |
| `random.uintAtMost(u64, n)` | `prng.uint_at_most(ulong n)` |
| `random.intRangeAtMost(i64, lo, hi)` | `prng.int_range_at_most(long lo, long hi)` |
| `random.intRangeLessThan(usize, lo, hi)` | `prng.uint_range_less_than(ulong lo, ulong hi)` |
| `random.float(f64)` | `prng.float64()` |
| `random.float(f32)` | `prng.float32()` (for the cosmetics colors and CosmeticsTab, which use DefaultPrng directly) |
| `random.shuffle(T, items)` | `prng.shuffle(items)` (macro) |
| `std.Random.SplitMix64` | `SplitMix64` { `ulong state;` } with `.next()` |

Not ported (nothing calls them): `jump`, `boolean`, `enumValue`, the `*Biased` variants, `floatNorm`, `floatExp`,
`weightedIndex`, `int` for other widths. Port them from `lib/std/Random.zig` (Zig 0.17.1) if a later module needs one.

## Differences from Zig

- None in output. `test/core/rng_test.c3` pins 6 seeds x 300 draws of every function above (next, float64, float32,
  bytes/fill, below over 16 limits including rejection-heavy ones like 2^63+1 and 2^64-1, int_range over 10 ranges
  including the full i64 range, shuffle of 0..33 items three times plus the stream position afterwards, weighted over 7
  weight lists, and all of them interleaved on one stream), 5 text seeds, hand-set states for the float exponent
  top-up paths, and seeds whose first draw has 12+ leading zeros. The values come from a Zig program importing the
  reference's own `rng.zig`/`hash.zig`, run in Debug and ReleaseFast (identical). Mutating the rejection loop or the
  float exponent threshold makes these tests fail.
- Zig's asserts (`n > 0`, `lo <= hi`) are C3 `@require` contracts, checked in safe (Debug) builds. As in a Zig
  ReleaseFast build, the release build does not check them.
- `Rng.weighted` on an empty list underflows `weights.len - 1` in Zig; the C3 version has a contract against it.

## Gotchas for later threads

- Shuffle uses `usize` indices (64 bits on every target we build), so it matches Zig on all of them.
- `shuffle` is a macro method: pass a slice (`list.array_view()`, `items[..]`, `buf[:n]`), not an array by value.
- Draw counts matter as much as values: `below(n)` can take several draws (rejection), `fraction()` takes two when the
  first draw starts with 12+ zero bits, `random_byte()` takes a whole draw, and `fill_bytes` of a partial 8-byte tail
  takes a whole draw. Call exactly the C3 function that matches the Zig call.
- Callers that used `std.Random.DefaultPrng.init(n)` directly (settings/cosmetics.zig, formats/zstd.zig tests,
  ui/CosmeticsTab.zig) should use `rng::xoshiro256_from_seed(n)` and its methods.
- In C3 0.8.6: `ulong.max` does not exist (this module uses `~(ulong)0`), `.clz()` returns a signed value (cast it),
  `foreach (i, x : slice)` gives a signed index unless you write `usz i`.
