// Door of Time: Open. Translated from src/generator/door.zig (Zig reference 0.8.9).
//
// Ported from Clawshot (https://github.com/hiKareeem/Clawshot, src/clawshot/patch/door.py and patch/age.py), MIT
// License, Copyright (c) 2026 Kareem Albaba and the Clawshot contributors.
//
// Setting Market_Child_TimeTempleDoor_Opened alone left the door shut (0.5.0 test seed 4): the door follows the Door of
// Time quest, not that flag. Two edits open it:
// - the door's logic module opens it from quest step Step06 on (after the stones and the Song of Time); its one
//   "Step06" literal becomes "Ready", the quest's first step, so the door is open from the start. Same size, so its
//   resource-size entry is unchanged;
// - the child Master Sword pedestal's AI group (Market_Child_Static) used a module gated on that quest; it gets the
//   ungated module Clawshot uses (from the Spirit Temple prefab), keeping the first-pull request and the sword.
// Nothing is written to the save data.
module goggles::generator::door;
import goggles::generator::patchset;
import goggles::formats::byml;
import goggles::core::hash;
import goggles::core::progress;
import goggles::formats::zstd;

<* The door's logic module (an uncompressed AINB file). *>
const String DOOR_LOGIC_PATH = "Logic/Market_Common_f252.logic.module.ainb";
<* SHA-256 of the game's own door logic module: anything else is left alone. *>
const String DOOR_LOGIC_SHA256 = "5b4152c4e56bf51b7f2400fbdd6a39e4b506f3104cee49a24f6f49e72eb4d6a4";
<* The quest step the door opens at, as the module stores it (with its terminating zero). *>
const String DOOR_OPENING_QUEST_STEP = "Step06\0";
<* The quest's first step, padded to the same size so the file keeps its length. *>
const String QUEST_FIRST_STEP_SAME_SIZE = "Ready\0\0";

<* The child market stage file holding the Master Sword pedestal's AI group. *>
const String PEDESTAL_PLACEMENT_PATH = "Banc/Market/Market_Child_Static.bcett.byml.zs";
<* The `Hash` of the pedestal's AI group in AiGroups. *>
const ulong PEDESTAL_DRAW_GROUP_HASH = 11738513547087641325;
<* The group's logic module in the game: gated on the Door of Time quest. *>
const String GATED_DRAW_LOGIC = "Logic/Module/Market_Child_Prefab/Market_Child_Prefab_e700.logic.module.ain";
<* The ungated module Clawshot gives the group (from the Spirit Temple prefab). *>
const String UNGATED_DRAW_LOGIC = "Logic/Module/SpiritTemple_Prefab/SpiritTemple_Prefab_5299.logic.module.ain";

<* The first-pull event request's reference id in the group (kept, renamed to the ungated module's id). *>
const String FIRST_PULL_REQUEST_ID = "EventRequestActor_7fe2";
<* The gated module's second event request: the ungated module has no binding for it, so it is dropped. *>
const String GATED_ONLY_REQUEST_ID = "EventRequestActor_0b2e";
<* What the ungated module calls the first-pull request and the sword. *>
const String UNGATED_FIRST_PULL_REQUEST_ID = "EventRequestActor_7a32";
const String UNGATED_SWORD_ID = "CheckAttentionActor_8348";
<* The event the first-pull request must start. *>
const String FIRST_PULL_EVENT = "Market_Child_DoorOfTime_Draw";

<* One of the gated module's references: its id, the actor's Hash and the actor's type (Gyaml). Zig: Binding. *>
struct PedestalBinding
{
	String id;
	ulong actor_hash;
	String actor_type;
}

const PedestalBinding[3] PEDESTAL_DRAW_BINDINGS = {
	{ .id = "EventRequestActor_7fe2", .actor_hash = 17385100471140562353, .actor_type = "EventRequestActor" },
	{ .id = "EventRequestActor_0b2e", .actor_hash = 2548516804884289836, .actor_type = "EventRequestActor" },
	{ .id = "Obj_TimeTemple_MasterSword_A_01_e482", .actor_hash = 1016238122178870176, .actor_type = "Obj_TimeTemple_MasterSword_A_01" },
};

<*
 The door logic module with its quest step changed (same size), allocated with `allocator`.
 NOT_AS_EXPECTED (with a Progress failure message) when it isn't the game's own module. Zig: doorLogic.
*>
fn char[]? open_door_logic(Allocator allocator, char[] logic_module, Progress* progress)
{
	char[64] digest = hash::hex_lower(hash::sha256_digest(logic_module));
	if (!mem::equals((String)digest[..], DOOR_LOGIC_SHA256) || count_occurrences(logic_module, DOOR_OPENING_QUEST_STEP) != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the door's logic module is not the expected one")~;
	}
	// one occurrence, same length: a copy with those bytes replaced (Zig: std.mem.replaceOwned)
	char[] opened = alloc::new_array(allocator, char, logic_module.len);
	opened[..] = logic_module[..];
	usz step_at = find_occurrence(logic_module, DOOR_OPENING_QUEST_STEP);
	opened[step_at:QUEST_FIRST_STEP_SAME_SIZE.len] = QUEST_FIRST_STEP_SAME_SIZE[..];
	return opened;
}

<* How many times `needle` occurs in `haystack`, not overlapping (Zig: std.mem.count). *>
fn usz count_occurrences(char[] haystack, char[] needle) @private
{
	usz occurrences = 0;
	usz position = 0;
	while (position + needle.len <= haystack.len)
	{
		if (mem::equals(haystack[position:needle.len], needle))
		{
			occurrences++;
			position += needle.len;
			continue;
		}
		position++;
	}
	return occurrences;
}

<* Where `needle` first occurs in `haystack` (it is known to be there). *>
fn usz find_occurrence(char[] haystack, char[] needle) @private
{
	for (usz position = 0; position + needle.len <= haystack.len; position++)
	{
		if (mem::equals(haystack[position:needle.len], needle)) return position;
	}
	unreachable("checked by count_occurrences");
}

<* The binding with reference id `id`. Zig: bindingOf (null -> NOT_FOUND). *>
fn PedestalBinding? binding_of(String id) @private
{
	foreach (binding : PEDESTAL_DRAW_BINDINGS)
	{
		if (mem::equals(binding.id, id)) return binding;
	}
	return NOT_FOUND~;
}

<* A dictionary's integer field `key` as the 64 bits BYML hashes are (truncated). Zig: asU64 (null -> a fault). *>
fn ulong? hash_field(Dict* dictionary, String key) @private
{
	int128 number = dictionary.get_int(key)!;
	return (ulong)number;
}

<* True when `dictionary` has integer field `key` equal to `expected` (Zig: `asU64(...) == expected`, null never equal). *>
fn bool hash_field_is(Dict* dictionary, String key, ulong expected) @private
{
	if (try number = hash_field(dictionary, key)) return number == expected;
	return false;
}

<*
 The pedestal's stage file with its AI group moved to the ungated module (as BYML bytes, allocated with `allocator`).
 NOT_AS_EXPECTED (with a Progress failure message) when the group, its references or their actors aren't the game's.
 Zig: openPedestal.
*>
fn char[]? open_pedestal(Allocator allocator, char[] placement_data, Progress* progress)
{
	String unexpected_group = "the child pedestal group is not as expected";
	String unexpected_references = "the child pedestal references are not as expected";
	Dict* root = byml::load_dict(allocator, placement_data)!;

	// the pedestal's group: exactly one with its Hash, still on the gated module
	Dict* draw_group = null;
	usz groups_found = 0;
	if (try groups = root.get_array("AiGroups"))
	{
		foreach (group_value : groups.items)
		{
			Dict*? group = group_value.as_dict();
			if (catch group) continue;
			if (hash_field_is(group, "Hash", PEDESTAL_DRAW_GROUP_HASH))
			{
				draw_group = group;
				groups_found++;
			}
		}
	}
	if (groups_found != 1 || !mem::equals(draw_group.get_string("Logic") ?? "", GATED_DRAW_LOGIC))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s", unexpected_group)~;
	}

	// its references: exactly the three bindings
	Array*? references = draw_group.get_array("References");
	if (catch references) return progress.fail(patchset::NOT_AS_EXPECTED, "%s", unexpected_references)~;
	if (references.len() != PEDESTAL_DRAW_BINDINGS.len)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s", unexpected_references)~;
	}
	foreach (binding : PEDESTAL_DRAW_BINDINGS)
	{
		bool present = false;
		foreach (reference_value : references.items)
		{
			if (try reference = reference_value.as_dict())
			{
				if (mem::equals(reference.get_string("Id") ?? "", binding.id)) present = true;
			}
		}
		if (!present) return progress.fail(patchset::NOT_AS_EXPECTED, "%s", unexpected_references)~;
	}

	// each reference points at its actor: one actor with the binding's Hash and type
	Array*? actors = root.get_array("Actors");
	if (catch actors) return progress.fail(patchset::NOT_AS_EXPECTED, "%s", unexpected_group)~;
	foreach (reference_value : references.items)
	{
		Dict*? reference = reference_value.as_dict();
		if (catch reference) return progress.fail(patchset::NOT_AS_EXPECTED, "%s", unexpected_group)~;
		// Zig unwraps this Id with `.?` (a reference without one would be undefined behaviour in a release build):
		// here it reads as "" and fails the binding lookup below
		String id = reference.get_string("Id") ?? "";
		PedestalBinding? binding = binding_of(id);
		if (catch binding) return progress.fail(patchset::NOT_AS_EXPECTED, "%s", unexpected_group)~;
		Dict* actor = null;
		usz actors_found = 0;
		foreach (actor_value : actors.items)
		{
			Dict*? candidate = actor_value.as_dict();
			if (catch candidate) continue;
			if ((hash_field(candidate, "Hash") ?? 0) == binding.actor_hash)
			{
				actor = candidate;
				actors_found++;
			}
		}
		if (!mem::equals(reference.get_string("Path") ?? "", id) || !hash_field_is(reference, "Reference", binding.actor_hash)
			|| actors_found != 1 || !mem::equals(actor.get_string("Gyaml") ?? "", binding.actor_type))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the child pedestal actor %s is not as expected", id)~;
		}
		if (mem::equals(id, FIRST_PULL_REQUEST_ID))
		{
			String requested_event = "";
			if (try dynamic = actor.get_dict("Dynamic")) requested_event = dynamic.get_string("RequestEventName") ?? "";
			if (!mem::equals(requested_event, FIRST_PULL_EVENT))
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "the first-pull request is not as expected")~;
			}
		}
	}

	// the ungated module: the first-pull request and the sword, under that module's ids (copies of the references)
	draw_group.put("Logic", byml::string_value(UNGATED_DRAW_LOGIC));
	Array* ungated_references = byml::array_create(allocator);
	foreach (reference_value : references.items)
	{
		String id = reference_value.dict.get_string("Id")!!; // checked above: every reference has a binding's id
		if (mem::equals(id, GATED_ONLY_REQUEST_ID)) continue;
		Dict* reference_copy = reference_value.clone(allocator).dict;
		String ungated_id = mem::equals(id, FIRST_PULL_REQUEST_ID) ? UNGATED_FIRST_PULL_REQUEST_ID : UNGATED_SWORD_ID;
		reference_copy.put("Id", byml::string_value(ungated_id));
		ungated_references.append(byml::dict_value(reference_copy));
	}
	draw_group.put("References", byml::array_value(ungated_references));
	return byml::dump_default(allocator, byml::dict_value(root));
}

<*
 Opens the Door of Time: changes the door's logic module and the Master Sword pedestal's group. True when both edits
 were made; false (with a warning line on `progress`) when a file can't be read or isn't the game's own, and nothing
 is emitted then. Zig: patchOpenDoor.
*>
fn bool? patch_open_door(PatchSet* patches, Progress* progress)
{
	Allocator allocator = patches.allocator;
	Latest? logic_file = patches.read(DOOR_LOGIC_PATH);
	if (catch read_failure = logic_file)
	{
		if (read_failure == mem::OUT_OF_MEMORY) return read_failure~;
		progress.log("warning: Door of Time not opened (%s couldn't be read)", DOOR_LOGIC_PATH);
		return false;
	}
	char[]? opened_logic = open_door_logic(allocator, logic_file.data, progress);
	if (catch logic_failure = opened_logic)
	{
		if (logic_failure != patchset::NOT_AS_EXPECTED) return logic_failure~;
		progress.log("warning: Door of Time not opened (%s)", progress.failure_message());
		return false;
	}
	Latest original_placement = patches.read(PEDESTAL_PLACEMENT_PATH)!;
	char[]? opened_placement = open_pedestal(allocator, original_placement.data, progress);
	if (catch placement_failure = opened_placement)
	{
		if (placement_failure != patchset::NOT_AS_EXPECTED) return placement_failure~;
		progress.log("warning: Door of Time not opened (%s)", progress.failure_message());
		return false;
	}
	patches.emit(DOOR_LOGIC_PATH, logic_file.data, opened_logic, zstd::NO_DICTIONARY, false)!;
	patches.emit_zs(PEDESTAL_PLACEMENT_PATH, original_placement, opened_placement)!;
	progress.log("Door of Time: Open (door logic and Master Sword pedestal changed)");
	return true;
}
