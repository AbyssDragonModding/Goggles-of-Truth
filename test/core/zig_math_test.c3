// Tests for goggles::core::zig_math (src/core/zig_math.c3): Zig's own f64 @log and @exp.
//
// The expected values were printed by a throwaway Zig 0.17.1 program (x86_64-windows-gnu, -lc, Debug and ReleaseFast
// alike) running the same loops with @log / @exp and the reference's core/rng.zig. Each pins an FNV-style hash of
// every result's bits (NaNs counted as one value: their sign bit differs between Zig's own Debug and ReleaseFast).
module goggles::tests::core::zig_math;
import goggles::core::zig_math, goggles::core::rng;
const double INFINITY = 1.0 / 0.0;

fn ulong mix_result_bits(ulong acc, double value)
{
	ulong value_bits = value != value ? 0x7ff8000000000000 : bitcast(value, ulong);
	return (acc ^ value_bits) * 0x100000001b3;
}

fn void log_matches_zig_over_the_whole_domain() @test
{
	Rng r = rng::from_seed(777);
	ulong log_acc = 0xcbf29ce484222325;
	ulong exp_acc = 0xcbf29ce484222325;
	for (usz i = 0; i < 1000000; i++)
	{
		// random bit patterns: every exponent, subnormals, negatives, NaNs and infinities; then values near 1
		log_acc = mix_result_bits(log_acc, zig_math::log(bitcast(r.next(), double)));
		log_acc = mix_result_bits(log_acc, zig_math::log(1.0 + (r.fraction() - 0.5) * 0.25));
	}
	double[*] specials = { 0.0, -0.0, 1.0, -1.0, INFINITY, -INFINITY, 5e-324, 2.2250738585072014e-308,
		1.7976931348623157e308, 0.5, 0.75, 1.25, 1.5, 2.0 };
	foreach (special : specials) log_acc = mix_result_bits(log_acc, zig_math::log(special));
	assert(log_acc == 0x4cc6ee0630fa07ae, "log hash %x", log_acc);

	// the same stream goes on into the exp cases, as in the Zig program
	for (usz i = 0; i < 1000000; i++)
	{
		exp_acc = mix_result_bits(exp_acc, zig_math::exp((r.fraction() - 0.5) * 1520.0));
		exp_acc = mix_result_bits(exp_acc, zig_math::exp((r.fraction() - 0.5) * 2.0));
		exp_acc = mix_result_bits(exp_acc, zig_math::exp((r.fraction() - 0.5) * 1e-8));
	}
	double[*] exp_specials = { 0.0, -0.0, 1.0, -1.0, INFINITY, -INFINITY, 709.782712893383973096, 709.79,
		-708.39641853226410622, -708.4, -745.13321910194110842, -745.2, -740.0, 0.34657359027997264,
		1.0397207708399179 };
	foreach (special : exp_specials) exp_acc = mix_result_bits(exp_acc, zig_math::exp(special));
	assert(exp_acc == 0xe02b2ecf68e4cf7b, "exp hash %x", exp_acc);
}

fn void enemy_size_draws_match_zig() @test
{
	// log and exp of the enemy size draws: 2,000,000 draws as Zig's randomSize makes them (Zig: 0x8d25ed20af24bd9b)
	Rng r = rng::from_seed(12345);
	double[2] mins = { 0.5, 0.75 };
	double[3] maxs = { 1.5, 2.0, 1.25 };
	ulong acc = 0;
	for (usz i = 0; i < 2000000; i++)
	{
		double low = zig_math::log(mins[i % 2]);
		double high = zig_math::log(maxs[i % 3]);
		double size = zig_math::exp(low + (high - low) * r.fraction());
		acc = acc * 0x100000001b3 ^ bitcast(size, ulong);
	}
	assert(acc == 0x8d25ed20af24bd9b, "size draws hash %x", acc);
}

fn void ldexp_scales_exactly_and_rounds_subnormals_to_even() @test
{
	assert(zig_math::ldexp(1.5, 4) == 24.0);
	assert(zig_math::ldexp(1.0, -1074) == 5e-324);
	assert(zig_math::ldexp(1.0, -1075) == 0.0); // a tie rounds to even (0)
	assert(zig_math::ldexp(3.0, -1075) == 1e-323); // 1.5 ulp rounds up to 2
	assert(zig_math::ldexp(1.0, 1024) == INFINITY);
	assert(zig_math::ldexp(5e-324, 1074) == 1.0);
}
