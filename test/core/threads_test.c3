// Tests for goggles::core::threads (src/core/threads.c3), ported from the Zig src/core/threads.zig tests.
module goggles::tests::core::threads @test;
import goggles::core::threads;

fn void about_75_percent_of_the_cores_at_least_one()
{
	assert(threads::thread_count_for_cores(0) == 1);
	assert(threads::thread_count_for_cores(1) == 1);
	assert(threads::thread_count_for_cores(2) == 1);
	assert(threads::thread_count_for_cores(4) == 3);
	assert(threads::thread_count_for_cores(8) == 6);
	assert(threads::thread_count_for_cores(16) == 12);
	assert(threads::thread_count_for_cores(64) == 48);
}

fn void this_computer_gets_at_least_one_thread()
{
	assert(threads::target_thread_count() >= 1);
}
