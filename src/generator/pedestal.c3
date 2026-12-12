// The adult Master Sword pedestal works from Link's first trip to adult on, and Sheik stands aside from it.
// Translated from src/generator/pedestal.zig (Zig reference 0.8.9).
//
// Read with the decrypted dump (Logic/Market_Adult_Prefab_89da.logic.module.ainb.txt, _7f43, Banc/Market/
// Market_Adult_Static, AIScheduleParam/Npc_Hylia_Sheik_Adult):
// - Putting the sword back (Market_Adult_Field_AdultToChild) is the pedestal's attention actor
//   (Obj_TimeTemple_MasterSword_A_01_b347), which its logic module deletes until SageOfForest_IsCompleted_Exp: in the
//   remake, adult Link can't go back to child until the Forest Temple is done. The randomizer's logic counts on
//   changing age whenever Link has been adult (as in the original game and every OoT randomizer), so a seed could
//   need a child check before the Forest Temple. The module's one flag becomes AllSage_IsAfter_Ready_Exp: true from
//   the first arrival as adult on (AllSage:Market_Adult_AllSage_Start moves AllSage to Step01; an adult start sets
//   it too).
// - Sheik stands behind the pedestal with her arms folded (her default schedule) until she teaches the Prelude of
//   Light (Market_Adult_GetLightPrelude deletes her, module _7f43). In the original game she and a working pedestal
//   never meet, as the Prelude scene removes her when the pedestal comes back; with the pedestal working early, her
//   talk prompt would sit on the sword's. She is moved to the doorway of the pedestal room, opposite the spot where
//   Link arrives as adult (DestinationAnchor AdultStartPosition, mirrored across the room's middle, z = -34), with
//   the two anchors she links to (AnchorAction1, AnchorAction2: in front of the pedestal; her schedule walks her
//   back to them, so moving her alone left her there, test report). Nothing else links to them. Her talk (hints)
//   and the Prelude scene are unchanged, so the Forest Temple and the Prelude play as before.
// - Child Link's sword after a trip to adult: every age change swaps the equipped weapon with the other age's
//   (Event/EventFlow/ReplaceEquipmentForEraChange: PlayerStatus.EquipWeapon <-> PlayerStatus.AnotherEraEquipWeapon).
//   Going back to child with the other age's slot empty (child Link had no sword equipped), the flow fills it with
//   the Kokiri Sword first (its Event11, after EventQueryPlayerIsChild says adult), which he always has in the
//   original game. With the Kokiri Sword shuffled he may not, and came back holding it without having it (0.8.4
//   and 0.8.5 test reports, Door of Time open). Emptying the slots after the swap didn't take (0.8.5 test reports),
//   so the fill itself is made to ask first: Kokiri Sword in the pouch -> fill the slot as before; else the slot
//   stays empty and child Link has no sword until he finds it. Every seed: a Kokiri Sword left at its vanilla spot
//   can be skipped too.
//
// Memory: as in flows, nothing is freed piece by piece; everything goes in the step's scratch (`patches.allocator`).
module goggles::generator::pedestal;
import goggles::formats::evfl, goggles::formats::byml, goggles::formats::ainb;
import goggles::generator::flows, goggles::generator::patchset, goggles::game::world;
import goggles::formats::zstd, goggles::core::bytes, goggles::core::progress;

<* The pedestal's logic module (an uncompressed AINB file). *>
const String PEDESTAL_LOGIC_PATH = "Logic/Market_Adult_Prefab_89da.logic.module.ainb";
<* The constant input holding the flag the pedestal waits for. *>
const String PEDESTAL_FLAG_PARAM = "GameDataNameBoolExp";
<* The game's flag: the Forest Temple done. *>
const String PEDESTAL_FLAG_FOREST_TEMPLE_DONE = "SageOfForest_IsCompleted_Exp";
<* The flag it gets: true from Link's first arrival as adult on. *>
const String PEDESTAL_FLAG_ADULT_ONCE = "AllSage_IsAfter_Ready_Exp";

<* The adult Temple of Time stage file holding Sheik and her anchors. *>
const String TEMPLE_PLACEMENT_PATH = "Banc/Market/Market_Adult_Static.bcett.byml.zs";

<* An actor moved aside: its `Hash` in the stage file and its type (Gyaml). Zig: MovedActor. *>
struct MovedActor
{
	ulong actor_hash;
	String actor_type;
}

<* Sheik and the anchors her schedule uses, each with its actor type, all moved to the same spot. Zig:
   sheik_and_anchors. *>
const MovedActor[3] SHEIK_AND_ANCHORS = {
	{ .actor_hash = 0x250B05BD040DD847, .actor_type = "Npc_Hylia_Sheik_Adult" },
	{ .actor_hash = 0x2AC75CE579320040, .actor_type = "AnchorAction1" },
	{ .actor_hash = 0x7DA944BD4DC71802, .actor_type = "AnchorAction2" },
};
<* The pedestal room's doorway, across from AdultStartPosition (120.50, 105.68, -26.70). Stored as BYML floats
   (f32), rounded from these doubles as Zig's @floatCast does. *>
const double[3] SHEIK_NEW_SPOT = { 120.5, 105.68, -41.3 };

<* The flow every age change plays, and its flowchart. *>
const String ERA_CHANGE_FLOW_PATH = "Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs";
const String ERA_CHANGE_FLOWCHART = "ReplaceEquipmentForEraChange";
const String KOKIRI_SWORD = "Weapon_Sword_Kokiri";
<* The saved slot of the other age's weapon. *>
const String OTHER_AGE_WEAPON_SLOT = "PlayerStatus.AnotherEraEquipWeapon";
<* The name of the added event (also how a second run sees it is already there). *>
const String KOKIRI_SWORD_CHECK_EVENT = "RandoKokiriSwordOwned";
<* The pouch query's cases (dump: MiniGame_BombchuBowling Event76; this flow's own Event12). *>
const uint CASE_OWNED = 0;
const uint CASE_NOT_OWNED = 1;

<*
 All three edits: the pedestal from the first trip to adult on, Sheik aside, the Kokiri Sword's fill asking first.
 Returns false (after a warning line on `progress`) when an edit doesn't match this game, which the generator
 reports; true when all three were made. Faults: bytes::INVALID_DATA when the pedestal's logic module or the temple's
 stage file can't be read as such, and what `patches.read` / `emit` return. Zig: patchAdultPedestal.
*>
fn bool? patch_adult_pedestal(World* game_world, PatchSet* patches, Progress* progress)
{
	bool all_made = true;
	if (!game_world.files.exists(PEDESTAL_LOGIC_PATH))
	{
		progress.log("warning: %s not found; adult Link still can't go back to child before the Forest Temple", PEDESTAL_LOGIC_PATH);
		all_made = false;
	}
	else
	{
		Latest original = patches.read(PEDESTAL_LOGIC_PATH)!;
		ainb::Repointed repointed = ainb::repoint_string_constant(patches.allocator, original.data, PEDESTAL_FLAG_PARAM,
			PEDESTAL_FLAG_FOREST_TEMPLE_DONE, PEDESTAL_FLAG_ADULT_ONCE)!;
		if (repointed.count != 1)
		{
			progress.log("warning: the adult pedestal's check in %s not recognised (%d matches); left as it is",
				PEDESTAL_LOGIC_PATH, repointed.count);
			all_made = false;
		}
		else
		{
			patches.emit(PEDESTAL_LOGIC_PATH, original.data, repointed.data, zstd::NO_DICTIONARY, false)!;
		}
	}
	if (!move_sheik_aside(patches, progress)!) all_made = false;
	if (!patch_kokiri_sword_fill(game_world, patches, progress)!) all_made = false;
	return all_made;
}

<* The age change fills child Link's sword slot with the Kokiri Sword only when he has it (see the top of the file).
   False (after a warning line) when the flow is missing or not as expected. Zig: patchKokiriSwordFill. *>
fn bool? patch_kokiri_sword_fill(World* game_world, PatchSet* patches, Progress* progress) @local
{
	if (!game_world.files.exists(ERA_CHANGE_FLOW_PATH))
	{
		progress.log("warning: %s not found; child Link may hold the Kokiri Sword without having it after a trip to adult",
			ERA_CHANGE_FLOW_PATH);
		return false;
	}
	Latest original = patches.read(ERA_CHANGE_FLOW_PATH)!;
	char[]? changed = ask_before_kokiri_sword_fill(patches.allocator, original.data, progress);
	if (catch failure = changed)
	{
		if (failure != patchset::NOT_AS_EXPECTED) return failure~;
		progress.log("warning: %s: %s; child Link may hold the Kokiri Sword without having it after a trip to adult",
			ERA_CHANGE_FLOW_PATH, progress.failure_message());
		return false;
	}
	patches.emit_zs(ERA_CHANGE_FLOW_PATH, original, changed)!;
	return true;
}

<*
 The ReplaceEquipmentForEraChange flow `data` with "owns the Kokiri Sword?" in front of the one action filling the
 other age's weapon slot with it: owned -> that action, else on to what follows it. The new flow's bytes are
 allocated with `allocator`. NOT_AS_EXPECTED (with the reason on `progress`) when the flow isn't as expected.
 Zig: askBeforeKokiriSwordFill.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? ask_before_kokiri_sword_fill(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, ERA_CHANGE_FLOWCHART, progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, ERA_CHANGE_FLOWCHART, progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name == KOKIRI_SWORD_CHECK_EVENT)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the Kokiri Sword check is already there")~;
		}
	}
	// the one action putting the Kokiri Sword in the other age's slot
	ushort fill = evfl::NONE;
	bool fill_found = false;
	foreach (event_index, &event : flowchart.events)
	{
		if (!flowchart.is_action(event, "GameDataActor", "EventTriggerSetGameDataString64")) continue;
		evfl::Container* params = event.action.params;
		if (params == null) continue;
		if (!params.is_string("GameDataName", OTHER_AGE_WEAPON_SLOT) || !params.is_string("Value", KOKIRI_SWORD)) continue;
		if (fill_found)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the Kokiri Sword is put in %s more than once", OTHER_AGE_WEAPON_SLOT)~;
		}
		fill = (ushort)event_index;
		fill_found = true;
	}
	if (!fill_found) return progress.fail(patchset::NOT_AS_EXPECTED, "the Kokiri Sword is never put in %s", OTHER_AGE_WEAPON_SLOT)~;
	ushort after_fill = flowchart.events[fill].action.next;
	ushort[] leading_in = flowchart.predecessors(allocator, fill);
	if (leading_in.len == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "nothing leads to the Kokiri Sword's fill")~;
	foreach (entry : flowchart.entry_points)
	{
		if (entry.main_event == fill) return progress.fail(patchset::NOT_AS_EXPECTED, "an entry starts at the Kokiri Sword's fill")~;
	}

	ushort[2] owns_query = flows::require_query(flowchart, allocator, "PouchSystemActor", "EventQueryIsExistInPouch", progress)!;
	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = CASE_OWNED, .event = fill });
	// a case leading nowhere is left out, as the game's own flows do (the flow ends there)
	if (after_fill != evfl::NONE) cases.push({ .value = CASE_NOT_OWNED, .event = after_fill });
	ushort check = flowchart.add_event(allocator, {
		.name = KOKIRI_SWORD_CHECK_EVENT,
		.kind = SWITCH,
		.switch_event = {
			.actor = owns_query[0],
			.query = owns_query[1],
			.cases = cases,
			.params = evfl::container_from(allocator, {
				{ "Actor", evfl::string_param(KOKIRI_SWORD) },
				{ "Num", evfl::int_param(1) },
			}),
		},
	});
	// what led to the fill now leads to the check (`fill` itself is only reached from the check)
	foreach (from : leading_in) redirect_links(flowchart.events.get_ref(from), fill, check);
	return flows::write_back(allocator, &document, "ReplaceEquipmentForEraChange (Kokiri Sword)", progress);
}

<* Every link of `event` to event `old_target` now goes to `new_target`. Zig: redirect. *>
fn void redirect_links(evfl::Event* event, ushort old_target, ushort new_target) @local
{
	ushort* next = event.next_ref();
	if (next != null && *next == old_target) *next = new_target;
	switch (event.kind)
	{
		case SWITCH:
			foreach (&link : event.switch_event.cases)
			{
				if (link.event == old_target) link.event = new_target;
			}
		case SUB_FLOW_SWITCH:
			foreach (&link : event.sub_flow_switch.cases)
			{
				if (link.event == old_target) link.event = new_target;
			}
		default:
			break;
	}
}

<* Sheik and her two anchors moved to the pedestal room's doorway, all three or none. False (after a warning line)
   when they aren't all found. bytes::INVALID_DATA when the stage file isn't a BYML dictionary with an Actors array.
   Zig: moveSheikAside. *>
fn bool? move_sheik_aside(PatchSet* patches, Progress* progress) @local
{
	Allocator allocator = patches.allocator;
	Latest original = patches.read(TEMPLE_PLACEMENT_PATH)!;
	Dict*? root = byml::load_dict(allocator, original.data);
	if (catch root) return bytes::INVALID_DATA~;
	Array*? actors = root.get_array("Actors");
	if (catch actors) return bytes::INVALID_DATA~;
	usz moved = 0;
	foreach (actor_value : actors.items)
	{
		Dict*? actor = actor_value.as_dict();
		if (catch actor) continue;
		int128? stored_hash = actor.get_int("Hash");
		if (catch stored_hash) continue;
		// Zig: @truncate(@as(u128, @bitCast(hash))), the low 64 bits
		ulong actor_hash = (ulong)stored_hash;
		foreach (wanted : SHEIK_AND_ANCHORS)
		{
			if (actor_hash != wanted.actor_hash) continue;
			if (!mem::equals(actor.get_string("Gyaml") ?? "", wanted.actor_type)) continue;
			Array*? translate = actor.get_array("Translate");
			if (catch translate) continue;
			if (translate.len() != 3) continue;
			foreach (axis, coordinate : SHEIK_NEW_SPOT) translate.items[axis] = byml::float_value((float)coordinate);
			moved++;
		}
	}
	// all three or none: Sheik moved without her anchors walks back to the pedestal
	if (moved != SHEIK_AND_ANCHORS.len)
	{
		progress.log("warning: Sheik's place in the Temple of Time not recognised; she stays by the pedestal");
		return false;
	}
	patches.emit_zs(TEMPLE_PLACEMENT_PATH, original, byml::dump_default(allocator, byml::dict_value(root))!)!;
	return true;
}
