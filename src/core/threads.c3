// goggles::core::threads: how many threads the randomizer's parallel work uses.
// Translated from the Zig src/core/threads.zig (release 0.8.9).
//
// AGENTS.md: use about 75% of the CPU cores and leave about 25% free, so the computer stays responsive while a seed
// is made. There is no fixed upper limit: a bigger computer gets more threads. Every parallel step asks here instead
// of choosing its own number.
module goggles::core::threads;
import std::os;

<* The share of the CPU cores the randomizer's parallel work may use. *>
const float CORE_SHARE = 0.75f;

<*
 About 75% of the CPU cores, at least 1. One core (or a count the system can't report) gives 1.

 Zig asked std.Thread.getCpuCount() and fell back to 1 when it failed; C3's os::num_cpu() cannot fail, so a count
 below 1 stands in for that failure and also gives 1.
*>
fn usz target_thread_count()
{
	int reported_core_count = os::num_cpu();
	usz cpu_core_count = reported_core_count < 1 ? 1 : (usz)reported_core_count;
	return thread_count_for_cores(cpu_core_count);
}

<*
 The thread count for `cpu_core_count` cores: max(1, floor(cores * 0.75)). Kept apart from the core query so the
 formula can be tested. As in Zig, the multiplication is done in f32 and the float-to-integer conversion truncates.
*>
fn usz thread_count_for_cores(usz cpu_core_count)
{
	float share_of_cores = (float)cpu_core_count * CORE_SHARE;
	usz whole_threads = (usz)share_of_cores;
	return max((usz)1, whole_threads);
}
