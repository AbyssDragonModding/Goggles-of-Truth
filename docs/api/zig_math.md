# goggles::core::zig_math: Zig's own f64 @log and @exp

`import goggles::core::zig_math;` Added by the enemies thread (row 67). `zig_math::log(x)`, `zig_math::exp(x)`
(Zig `@log` / `@exp` for f64: compiler_rt's ports of musl, Zig 0.17.1) and `zig_math::ldexp(x, n)` (Zig
`std.math.ldexp` / `scalbn` for f64).

Use these wherever a Zig module calls `@log`, `@exp`, `std.math.log`/`exp` on f64 and the result reaches a seed's
output: C3's `math::ln` / `math::exp` call the C runtime (UCRT, glibc...), which rounds some results differently.
Bit-exact against a Zig build over the whole domain (`test/core/zig_math_test.c3`); NaN results are only checked as
NaN (their sign bit differs between Zig's own Debug and ReleaseFast builds). Other functions (`@sin`, `@pow`,
f32 versions...) are not ported.
