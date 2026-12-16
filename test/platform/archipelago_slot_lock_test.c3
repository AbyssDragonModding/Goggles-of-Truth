// Tests for goggles::platform::archipelago_slot_lock (src/platform/archipelago_slot_lock.c3): the window and the
// in-game overlay never joined to a room as the same slot at once.
module goggles::tests::platform::archipelago_slot_lock_test;
import goggles::platform::archipelago_slot_lock, goggles::core::fs;
import std::io, std::time;

const SlotHolder WINDOW_HOLDER @local = { .kind = WINDOW, .process_id = 100 };
const SlotHolder OVERLAY_HOLDER @local = { .kind = OVERLAY, .process_id = 200 };
const long NOW @local = 1_000_000;

fn SlotClaim claim_of(SlotHolder holder, String server, String slot_name, long heartbeat_ms) @local
{
	return { .holder = holder, .server = server, .slot_name = slot_name, .heartbeat_ms = heartbeat_ms };
}

fn void another_holders_fresh_claim_on_the_same_slot_blocks() @test
{
	SlotClaim window = claim_of(WINDOW_HOLDER, "Archipelago.gg:38281", "Link", NOW - 1_000);
	assert(archipelago_slot_lock::blocks(window, OVERLAY_HOLDER, " archipelago.gg:38281", "Link ", NOW));
	// another slot, another room, a claim gone stale, or our own claim: no block
	assert(!archipelago_slot_lock::blocks(window, OVERLAY_HOLDER, "archipelago.gg:38281", "Zelda", NOW));
	assert(!archipelago_slot_lock::blocks(window, OVERLAY_HOLDER, "localhost:38281", "Link", NOW));
	assert(!archipelago_slot_lock::blocks(window, OVERLAY_HOLDER, "archipelago.gg:38281", "Link",
		NOW + archipelago_slot_lock::STALE_AFTER_MS));
	assert(!archipelago_slot_lock::blocks(window, WINDOW_HOLDER, "archipelago.gg:38281", "Link", NOW));
	// another running copy of the window is another holder
	SlotHolder second_window = { .kind = WINDOW, .process_id = 101 };
	assert(archipelago_slot_lock::blocks(window, second_window, "archipelago.gg:38281", "Link", NOW));
}

fn void a_claim_written_over_by_another_holder_is_lost() @test
{
	SlotClaim overlay = claim_of(OVERLAY_HOLDER, "localhost:38281", "Link", NOW);
	assert(archipelago_slot_lock::lost_to_other(true, overlay, WINDOW_HOLDER, NOW));
	assert(!archipelago_slot_lock::lost_to_other(true, overlay, OVERLAY_HOLDER, NOW));
	// no file (deleted) or a stale one: the heartbeat writes it again
	assert(!archipelago_slot_lock::lost_to_other(false, {}, WINDOW_HOLDER, NOW));
	assert(!archipelago_slot_lock::lost_to_other(true, overlay, WINDOW_HOLDER, NOW + archipelago_slot_lock::STALE_AFTER_MS));
}

fn void a_claim_is_written_read_back_and_released_only_by_its_holder() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String app_folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_slot_lock_test_%d", (long)time::now()));
	defer (void)fs::delete_tree(app_folder);
	SlotClaim written = claim_of(WINDOW_HOLDER, "localhost:38281", "Li\"nk\\", NOW);
	archipelago_slot_lock::write_claim(app_folder, written)!!;
	SlotClaim read = archipelago_slot_lock::read_claim(tmem, app_folder)!!;
	assert(read.holder.same(WINDOW_HOLDER));
	assert(read.server == "localhost:38281" && read.slot_name == "Li\"nk\\" && read.heartbeat_ms == NOW);
	// the overlay never removes the window's claim; the window does
	archipelago_slot_lock::release(app_folder, OVERLAY_HOLDER);
	assert(@ok(archipelago_slot_lock::read_claim(tmem, app_folder)));
	archipelago_slot_lock::release(app_folder, WINDOW_HOLDER);
	assert(@catch(archipelago_slot_lock::read_claim(tmem, app_folder)) == NOT_FOUND);
}

fn void a_file_without_a_holder_is_not_a_claim() @test => @pool()
{
	assert(@catch(archipelago_slot_lock::claim_from(tmem, "server = \"x\"\nheartbeat_ms = 5\n")) == archipelago_slot_lock::NOT_A_CLAIM);
	assert(@catch(archipelago_slot_lock::claim_from(tmem, "holder = \"someone\"\nheartbeat_ms = 5\n")) == archipelago_slot_lock::NOT_A_CLAIM);
}

fn void this_program_is_told_apart_by_its_process_id() @test
{
	SlotHolder me = archipelago_slot_lock::this_program(OVERLAY);
	assert(me.kind == OVERLAY && me.process_id != 0);
}
