// Tests for goggles::core::threads (src/core/threads.c3), ported from the Zig src/core/threads.zig tests.
module goggles::tests::core::threads @test;
import goggles::core::threads;

fn void every_core_at_least_one()
{
	assert(threads::thread_count_for_cores(0) == 1);
	assert(threads::thread_count_for_cores(1) == 1);
	assert(threads::thread_count_for_cores(2) == 2);
	assert(threads::thread_count_for_cores(4) == 4);
	assert(threads::thread_count_for_cores(8) == 8);
	assert(threads::thread_count_for_cores(16) == 16);
	assert(threads::thread_count_for_cores(32) == 32);
	assert(threads::thread_count_for_cores(64) == 64);
}

fn void this_computer_gets_at_least_one_thread()
{
	assert(threads::target_thread_count() >= 1);
}
