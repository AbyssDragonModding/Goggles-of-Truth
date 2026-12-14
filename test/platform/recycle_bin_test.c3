// Tests for goggles::platform::recycle_bin (src/platform/recycle_bin.c3). Moving a real folder to the Recycle Bin
// would fill the player's Recycle Bin on every test run, so only what happens without one is checked here; the
// window's check deletes a seed in a scratch mods folder.
module goggles::tests::platform::recycle_bin;
import goggles::platform::recycle_bin;

fn void a_missing_path_is_reported_and_nothing_is_touched() @test
{
	assert(@catch(recycle_bin::move_to_recycle_bin("this folder does not exist 7f3a9c")) == recycle_bin::RECYCLE_PATH_MISSING);
}

fn void every_failure_says_nothing_was_deleted() @test
{
	foreach (failure : (fault[]){ recycle_bin::RECYCLE_CANCELLED, recycle_bin::RECYCLE_BIN_UNAVAILABLE })
	{
		assert(recycle_bin::failure_text(failure).contains("Nothing was deleted"));
	}
}
