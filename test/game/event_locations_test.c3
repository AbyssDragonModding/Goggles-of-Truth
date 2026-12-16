// Tests for goggles::game::event_locations (src/game/event_locations.c3): the Zig module's two tests
// (src/game/event_locations.zig, release 0.8.9), and checks that the table kept Zig's entries and order.
module goggles::tests::game::event_locations;
import goggles::game::event_locations;
import goggles::game::world;

fn void dampes_dig_spots_ten_named_apart_none_the_piece_of_heart_spot() @test
{
	assert(event_locations::dampe_dig_spots.len == 10);
	foreach (index, spot : event_locations::dampe_dig_spots)
	{
		assert(spot.soil != "Soil_BigHit_B");
		assert(spot.dug_flag.ends_with(spot.soil));
		foreach (other : event_locations::dampe_dig_spots[index + 1..]) assert(spot.name != other.name);
	}
	assert(event_locations::dampe_dig_spot_named("Graveyard Dampe Dig Spot H").soil == "Soil_H");
	assert(event_locations::dampe_dig_spot_named(event_locations::DAMPE_TOUR_LOCATION) == null);
}

struct FairyFlow @local
{
	String location;
	String flow;
}

fn void each_great_fairy_location_plays_the_flow_of_the_fairy_found_at_that_fountain() @test
{
	// the game's own text: Navi sends Link to the Death Mountain summit fairy first, and she gives Din's Fire
	FairyFlow[6] expected = {
		{ "DMT Great Fairy Reward", "Dm_FairyFountain_Din" },
		{ "HC Great Fairy Reward", "Dm_FairyFountain_Power" },
		{ "DMC Great Fairy Reward", "Dm_FairyFountain_Wisdom" },
		{ "OGC Great Fairy Reward", "Dm_FairyFountain_Courage" },
		{ "ZF Great Fairy Reward", "Dm_FairyFountain_Frore" },
		{ "Colossus Great Fairy Reward", "Dm_FairyFountain_Nayru" },
	};
	foreach (pair : expected)
	{
		EventLocation* location = null;
		foreach (&candidate : event_locations::event_locations)
		{
			if (candidate.name == pair.location)
			{
				location = candidate;
				break;
			}
		}
		assert(location != null, "no location %s", pair.location);
		assert(location.flows.len == 1);
		assert(location.flows[0] == pair.flow);
	}
}

fn void the_table_keeps_zigs_entries_in_order() @test
{
	assert(event_locations::event_locations.len == 67);
	EventLocation* first = &event_locations::event_locations[0];
	assert(first.name == "Song from Impa");
	assert(first.vanilla == "Item_Melody_ZeldaLullaby");
	assert(first.category == SONG && first.rule == SONG_IMPA);
	assert(!first.has_named_events() && first.via.ptr == null);
	assert(first.done_flags.len == 1 && first.done_flags[0] == "HavePlayedEvent.Dm_MelodyGet_Zelda");

	EventLocation* last = &event_locations::event_locations[66];
	assert(last.name == "Kak 50 Gold Skulltula Reward");
	assert(last.events.len == 1 && last.events[0].event == "Event219" && last.events[0].actor == "Obj_Heart_Piece");

	foreach (&spec : event_locations::event_locations)
	{
		if (spec.name == "ZR Frogs Bug Game")
		{
			assert(spec.via == "MushiToriGame");
			assert(!spec.has_named_events() && spec.done_flags.len == 0);
		}
		if (spec.name == "LW Deku Scrub Stick Upgrade")
		{
			assert(spec.upgrade_ok && spec.category == SCRUB && spec.rule == SCRUB_LW_BRIDGE);
			assert(spec.events.len == 3);
			assert(spec.events[1].event == "Event317" && spec.events[1].actor == "Item_StickBag_Large");
			assert(spec.events[1].has_price && spec.events[1].price == 40);
		}
		if (spec.name == event_locations::DAMPE_TOUR_LOCATION)
		{
			assert(spec.events.len == 1 && spec.events[0].event == "Event628" && !spec.events[0].has_price);
		}
		if (spec.name == "Barinade (Zora Sapphire)")
		{
			assert(spec.flows.len == 2 && spec.flows[1] == "Dm_InsideJabu_Jabu_0030");
			assert(spec.done_flags.len == 2);
		}
	}
}
