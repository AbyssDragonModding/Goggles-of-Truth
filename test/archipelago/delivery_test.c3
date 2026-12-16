// Tests for goggles::archipelago::delivery (src/archipelago/delivery.c3): which records the room has sent, and the
// courier's signals, against a test game memory laid out as the game's (game_memory_test's TestMemory). Debug builds
// only (GOGGLES_ARCHIPELAGO).
module goggles::tests::archipelago::delivery_test @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::delivery, goggles::archipelago::mailbox;
import goggles::platform::game_memory, goggles::tests::archipelago::game_memory_test;
import std::collections::list;

fn void slot_data_rows_are_read() @test
{
	Incoming[] incoming = delivery::parse_incoming(tmem, "[[2, 100, 7], [3, 200, 8]]")!!;
	assert(incoming.len == 2 && incoming[1].player == 3 && incoming[1].location_id == 200 && incoming[1].item_id == 8);
	OwnItem[] own = delivery::parse_own_items(tmem, "[[5, 7]]")!!;
	assert(own.len == 1 && own[0].location_id == 5 && own[0].item_id == 7);
	assert(@catch(delivery::parse_incoming(tmem, "[[2, 100]]")) == delivery::NOT_A_LIST);
	assert(@catch(delivery::parse_incoming(tmem, "{}")) == delivery::NOT_A_LIST);
	assert(delivery::parse_incoming(tmem, "[]")!!.len == 0);
}

<* Copies found in this world are not records; the rest are, first records of an item first. *>
fn void records_sent_are_the_copies_not_found_here() @test
{
	Incoming[] incoming = {
		{ .player = 2, .location_id = 100, .item_id = 7 },
		{ .player = 3, .location_id = 200, .item_id = 8 },
		{ .player = 2, .location_id = 101, .item_id = 7 },
	};
	OwnItem[] own = { { .location_id = 5, .item_id = 7 }, { .location_id = 6, .item_id = 7 } };
	List{usz} due;
	due.tinit();
	// item 7 given twice: one found here (location 5 checked), so one came from another player
	delivery::sent_records(incoming, { 7, 7 }, { 5 }, own, &due);
	assert(due.len() == 1 && due[0] == 0, "%s", due);
	due.clear();
	// both own copies found, and two more given: both records of 7; 8 not given
	delivery::sent_records(incoming, { 7, 7, 7, 7 }, { 5, 6 }, own, &due);
	assert(due.len() == 2 && due[0] == 0 && due[1] == 2, "%s", due);
	due.clear();
	// more given than records (the server's !getitem): only the records
	delivery::sent_records(incoming, { 8, 8, 8 }, {}, own, &due);
	assert(due.len() == 1 && due[0] == 1, "%s", due);
}

const String[] KEYS = { "aaaaaaaaaaaa", "bbbbbbbbbbbb" };
const long SECOND = 1_000_000_000;

fn void mailbox_game(TestMemory* memory) @local
{
	memory.bytes.tinit();
	String[] names = { game_memory::PROBE_FLAG, mailbox::SIGNAL_FLAG, mailbox::GOAL_FLAG,
		mailbox::received_flag(tmem, KEYS[0]), mailbox::got_flag(tmem, KEYS[0]),
		mailbox::received_flag(tmem, KEYS[1]), mailbox::got_flag(tmem, KEYS[1]) };
	// TestMemory's table has 8 slots: the seven flags fit
	memory.make_game(names, { true, false, false, false, false, false, true });
}

fn void the_courier_signals_one_record_and_waits_for_it() @test
{
	TestMemory memory;
	mailbox_game(&memory);
	GameData data = game_memory::locate(&memory)!!;
	Courier courier;
	courier.init(tmem);
	String[] due = { KEYS[1], KEYS[0] };
	// KEYS[1] is already got: KEYS[0] is signalled (Recv, then Pending)
	CourierStep step = courier.step(&data, due, 0)!!;
	assert(step.news == SIGNALLED && step.key == KEYS[0], "%s %s", step.news, step.key);
	assert(data.flag(mailbox::received_flag(tmem, KEYS[0]))!! && data.flag(mailbox::SIGNAL_FLAG)!!);
	// the game takes Pending (the watcher), not Got yet: wait
	data.set_flag(mailbox::SIGNAL_FLAG, false)!!;
	assert(courier.step(&data, due, 2 * SECOND)!!.news == NOTHING);
	// late: signalled again
	step = courier.step(&data, due, 9 * SECOND)!!;
	assert(step.news == SIGNALLED_AGAIN && data.flag(mailbox::SIGNAL_FLAG)!!, "%s", step.news);
	// the hand-over ends: Got
	data.set_flag(mailbox::got_flag(tmem, KEYS[0]), true)!!;
	step = courier.step(&data, due, 10 * SECOND)!!;
	assert(step.news == ARRIVED && step.key == KEYS[0], "%s", step.news);
	assert(courier.step(&data, due, 11 * SECOND)!!.news == NOTHING);
	// the goal, said once
	data.set_flag(mailbox::GOAL_FLAG, true)!!;
	assert(courier.step(&data, due, 12 * SECOND)!!.news == GOAL_REACHED);
	assert(courier.step(&data, due, 13 * SECOND)!!.news == NOTHING);
}

fn void a_record_that_never_arrives_is_set_aside() @test
{
	TestMemory memory;
	mailbox_game(&memory);
	GameData data = game_memory::locate(&memory)!!;
	Courier courier;
	courier.init(tmem);
	String[] due = { KEYS[0] };
	long now = 0;
	assert(courier.step(&data, due, now)!!.news == SIGNALLED);
	for (usz again = 1; again < delivery::MAX_TRIES; again++)
	{
		now += 9 * SECOND;
		assert(courier.step(&data, due, now)!!.news == SIGNALLED_AGAIN);
	}
	now += 9 * SECOND;
	CourierStep step = courier.step(&data, due, now)!!;
	assert(step.news == SET_ASIDE && step.key == KEYS[0], "%s", step.news);
	assert(courier.step(&data, due, now + 9 * SECOND)!!.news == NOTHING, "set aside: not signalled again");
	courier.reset();
	assert(courier.step(&data, due, now + 10 * SECOND)!!.news == SIGNALLED, "a reconnect tries again");
}

fn void a_game_without_the_mailbox_is_not_a_slot_seed() @test
{
	TestMemory memory;
	memory.bytes.tinit();
	memory.make_game({ game_memory::PROBE_FLAG }, { true });
	GameData data = game_memory::locate(&memory)!!;
	Courier courier;
	courier.init(tmem);
	assert(courier.step(&data, { KEYS[0] }, 0)!!.news == NOT_A_SLOT_SEED);
	assert(memory.writes == 0, "nothing written");
}
