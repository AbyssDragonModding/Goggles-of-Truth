// Tests for goggles::overlay::overlay_archipelago (src/overlay/overlay_archipelago.c3): the in-game overlay's own
// Archipelago connection. The network and the game aren't here: the room file, the addresses, the buttons each state
// offers, and the slot's locations by id.
module goggles::tests::overlay::overlay_archipelago_test @feat(GOGGLES_ARCHIPELAGO);
import goggles::overlay::overlay_archipelago, goggles::core::seedchecklist, goggles::platform::archipelago;
import goggles::archipelago::save_checks;

fn void the_room_the_window_remembered_is_read() @test => @pool()
{
	RememberedRoom room = overlay_archipelago::remembered_room_from(tmem,
		"# The last Archipelago room\nserver = \"localhost:38281\"\nslot_name = \"Li\\\"nk\"\n");
	assert(room.server == "localhost:38281");
	assert(room.slot_name == "Li\"nk");
	RememberedRoom broken = overlay_archipelago::remembered_room_from(tmem, "server = [");
	assert(broken.server.len == 0 && broken.slot_name.len == 0);
}

fn void a_room_saved_by_the_overlay_reads_back_the_same() @test => @pool()
{
	RememberedRoom saved = { .server = " archipelago.gg:51234 ", .slot_name = "Li\"nk\\" };
	String text = overlay_archipelago::remembered_room_text(tmem, saved);
	RememberedRoom read_back = overlay_archipelago::remembered_room_from(tmem, text);
	assert(read_back.server == "archipelago.gg:51234");
	assert(read_back.slot_name == "Li\"nk\\");
}

fn void a_server_without_a_port_gets_archipelagos_and_none_is_the_default() @test => @pool()
{
	assert(overlay_archipelago::server_address_of(tmem, " archipelago.gg ") == "archipelago.gg:38281");
	assert(overlay_archipelago::server_address_of(tmem, "localhost:40000") == "localhost:40000");
	assert(overlay_archipelago::server_address_of(tmem, "") == archipelago::DEFAULT_SERVER_ADDRESS);
}

fn void each_state_offers_connect_or_disconnect() @test
{
	foreach (state : (ClientState[]){ IDLE, REFUSED, WINDOW_HAS_SLOT }) assert(overlay_archipelago::can_connect(state));
	foreach (state : (ClientState[]){ UNAVAILABLE, NOT_A_SLOT_SEED, NO_ROOM, CONNECTING, JOINED })
	{
		assert(!overlay_archipelago::can_connect(state));
	}
	assert(overlay_archipelago::can_disconnect(CONNECTING) && overlay_archipelago::can_disconnect(JOINED));
	assert(!overlay_archipelago::can_disconnect(IDLE) && !overlay_archipelago::can_disconnect(WINDOW_HAS_SLOT));
}

fn void the_states_numbers_are_the_views() @test
{
	// overlay_model_api.h's GogglesOverlayArchipelagoState
	assert(ClientState.UNAVAILABLE.ordinal == 0 && ClientState.NOT_A_SLOT_SEED.ordinal == 1 && ClientState.NO_ROOM.ordinal == 2);
	assert(ClientState.IDLE.ordinal == 3 && ClientState.CONNECTING.ordinal == 4 && ClientState.JOINED.ordinal == 5);
	assert(ClientState.REFUSED.ordinal == 6 && ClientState.WINDOW_HAS_SLOT.ordinal == 7);
}

fn void the_connection_gives_the_state_before_anything_else_is_known() @test
{
	assert(overlay_archipelago::state_of_connection(CONNECTED) == CONNECTING);
	assert(overlay_archipelago::state_of_connection(AUTHENTICATED) == JOINED);
	assert(overlay_archipelago::state_of_connection(REFUSED) == REFUSED);
	assert(overlay_archipelago::state_of_connection(IDLE) == IDLE);
}

fn void the_rooms_checked_ids_name_the_slots_locations_only() @test => @pool()
{
	ArchipelagoSlotLocation[] locations = { { .name = "A", .id = 1 }, { .name = "B", .id = 2 } };
	ArchipelagoSlotLocations file = { .seed = "S", .locations = locations };
	String[] names = overlay_archipelago::location_names_of(&file, { 2, 99, 1 });
	assert(names.len == 2 && names[0] == "B" && names[1] == "A");
	TrackedLocation[] tracked = overlay_archipelago::tracked_of(tmem, file);
	assert(tracked.len == 2 && tracked[1].name == "B" && tracked[1].id == 2);
}
