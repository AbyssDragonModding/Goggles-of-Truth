// Tests for qol::windmill_teaches_until_its_song_is_given (src/generator/qol.c3): the Song from Windmill check is not
// shut by owning the Song of Storms from somewhere else (0.9.0 bug report, two seeds). The romfs test returns early
// when the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::windmill_song_test;
import goggles::generator::qol, goggles::generator::patchset;
import goggles::game::event_locations;
import goggles::formats::evfl, goggles::formats::zstd;
import goggles::core::progress, goggles::core::fs;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
<* A bool check (EventQueryIsGameDataBool) answers case 0 for true. *>
const uint CASE_TRUE = 0;
const String SONG_SCENE = "Dm_MelodyGet_Storm";

<* The windmill man's flow from the extracted romfs, decompressed with `allocator`; false when it's missing. *>
fn bool read_windmill_flow(Allocator allocator, char[]* found) @local
{
	if (!fs::exists(GAME_ROMFS)) return false;
	char[] dictionary_pack = fs::read_all(allocator, GAME_ROMFS +++ "/Pack/ZsDic.pack.zs")!!;
	zstd::Context zs;
	zs.init(allocator, dictionary_pack)!!;
	defer zs.free();
	char[] compressed = fs::read_all(allocator, GAME_ROMFS +++ "/" +++ qol::WINDMILL_MAN_FLOW)!!;
	*found = zs.decompress(allocator, compressed)!!.data;
	return true;
}

<* Does an event reachable from `entry_name` start the song scene, when every bool check of `flag` answers `flag_is_true`?
   Follows this flowchart's own sub-flow calls, forks and joins. *>
fn bool song_scene_reached(Allocator allocator, evfl::Flowchart* flowchart, String entry_name, String flag, bool flag_is_true) @local
{
	List{ushort} to_visit;
	to_visit.init(allocator);
	bool[] seen = alloc::new_array(allocator, bool, flowchart.events.len());
	to_visit.push(flowchart.entry_point(entry_name)!!.main_event);
	while (to_visit.len() > 0)
	{
		ushort index = to_visit.pop()!!;
		if (index == evfl::NONE || index >= flowchart.events.len() || seen[index]) continue;
		seen[index] = true;
		evfl::Event* event = flowchart.events.get_ref(index);
		switch (event.kind)
		{
			case ACTION:
				evfl::Container* params = event.action.params;
				if (params != null && params.is_string("EventName", SONG_SCENE)) return true;
				to_visit.push(event.action.next);
			case SWITCH:
				evfl::Container* params = event.switch_event.params;
				bool checks_flag = flowchart.is_query(event, "GameDataActor", "EventQueryIsGameDataBool")
					&& params != null && params.is_string("GameDataName", flag);
				foreach (one_case : event.switch_event.cases)
				{
					if (checks_flag && (one_case.value == CASE_TRUE) != flag_is_true) continue;
					to_visit.push(one_case.event);
				}
			case SUB_FLOW:
				if (event.sub_flow.flowchart.len == 0)
				{
					if (try called = flowchart.entry_point(event.sub_flow.entry_point)) to_visit.push(called.main_event);
				}
				to_visit.push(event.sub_flow.next);
			case FORK:
				foreach (branch : event.fork.forks) to_visit.push(branch);
				to_visit.push(event.fork.join);
			case JOIN:
				to_visit.push(event.join.next);
			default:
		}
	}
	return false;
}

<* How many bool checks of `flag` the flow has. *>
fn usz bool_checks_of(evfl::Flowchart* flowchart, String flag) @local
{
	usz found = 0;
	foreach (&event : flowchart.events)
	{
		if (!flowchart.is_query(event, "GameDataActor", "EventQueryIsGameDataBool")) continue;
		evfl::Container* params = event.switch_event.params;
		if (params != null && params.is_string("GameDataName", flag)) found++;
	}
	return found;
}

fn void the_windmill_man_still_teaches_when_the_song_of_storms_came_from_elsewhere() @test
{
	// why: 0.9.0 report; with the Song of Storms from Malon or Impa first, playing the ocarina for the adult windmill
	// man no longer started his song scene (the check)
	@pool()
	{
		char[] original;
		if (!read_windmill_flow(tmem, &original))
		{
			io::printn("windmill_song_test: extracted romfs not found, skipped");
			return;
		}
		Progress quiet = progress::silent();
		evfl::Flowchart* before = evfl::read(tmem, original)!!.flowchart;
		// the base game: owning the song (its flag true) is what shuts the scene from the ocarina entries
		assert(bool_checks_of(before, qol::STORMS_OWNED_FLAG) > 0);
		assert(bool_checks_of(before, qol::WINDMILL_SONG_GIVEN_FLAG) == 0);

		char[] patched = qol::windmill_teaches_until_its_song_is_given(tmem, original, &quiet)!!;
		evfl::Flowchart* after = evfl::read(tmem, patched)!!.flowchart;
		assert(bool_checks_of(after, qol::STORMS_OWNED_FLAG) == 0);
		assert(bool_checks_of(after, qol::WINDMILL_SONG_GIVEN_FLAG) == bool_checks_of(before, qol::STORMS_OWNED_FLAG));
		assert(after.events.len() == before.events.len());
		// before the song scene has played, playing the ocarina in front of him or behind him starts it, whatever
		// Link owns (the owned flag isn't read on the way any more)
		foreach (entry_name : (String[2]){ "PlayStormSong_Adult", "PlayStormSong_Back_Adult" })
		{
			assert(song_scene_reached(tmem, after, entry_name, qol::WINDMILL_SONG_GIVEN_FLAG, false), "%s", entry_name);
			// and once it has, he is done
			assert(!song_scene_reached(tmem, after, entry_name, qol::WINDMILL_SONG_GIVEN_FLAG, true), "%s", entry_name);
			// the bug: in the base flow, owning the song shut the scene
			assert(!song_scene_reached(tmem, before, entry_name, qol::STORMS_OWNED_FLAG, true), "%s", entry_name);
		}

		// a flow without the check (already patched) is refused
		assert(@catch(qol::windmill_teaches_until_its_song_is_given(tmem, patched, &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Npc_Hylia_009_Adult: no check of IsGet.Item_Melody_StormSong found");
	};
}

fn void the_windmill_flag_is_the_checklists_done_flag_for_the_windmill_check() @test
{
	foreach (location : event_locations::event_locations)
	{
		if (location.name != "Song from Windmill") continue;
		assert(location.flows[0] == SONG_SCENE);
		assert(location.done_flags[0] == qol::WINDMILL_SONG_GIVEN_FLAG);
		return;
	}
	assert(false, "no Song from Windmill event location");
}
