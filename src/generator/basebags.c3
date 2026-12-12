// The base Deku Seed bag and quiver come with the Slingshot and the Bow (every seed). New here (not in OotrR or
// Clawshot). Translated from src/generator/basebags.zig (Zig reference 0.8.9).
//
// The base bag and quiver are items of their own (Item_BulletBag_Small, Item_Quiver_Small: the ammo's SmallBagActor,
// which sets how much Link can carry), and nothing in the game hands them out with the Slingshot or the Bow (the
// Slingshot's chest event is only a Navi hint): a Slingshot found anywhere came without seeds (test report, 0.7.4).
// From 0.7.4 to 0.8.5 every new save started with both, which showed a seed bag and a quiver in the pause menu before
// Link had anything to use them with. Since 0.8.6 they come with their weapon instead, through the hook
// keyitems.zig and progressive_pickups.zig already use: every item get ends in ActionGuide:ActionGuide (Dm_SY_Get,
// Dm_SY_GetInEvent, the chests), every purchase in ActionGuide:ActionGuideForShop. Both entries now first check,
// for each weapon:
//
//       IsGet.<weapon>?                      (GameDataActor.EventQueryIsGameDataBool, case 0: true)
//         yes -> own the base, bigger or biggest bag? (pouch queries) -> any: on to the next check
//                                                                    -> none: add the base bag, then 30 of its ammo
//                                                                       (the base bag's capacity: the weapon's own
//                                                                       get found no room for its ammo)
//         no  -> on to the next check
//
// A bigger bag found before its weapon does the base bag's job, so the base one is never added over it. A weapon in
// the start items gets its base bag at the start instead (patches.zig), as nothing is "got" there.
//
// Memory: as in flows, nothing is freed piece by piece; pass the step's scratch allocator (or a file arena).
module goggles::generator::basebags;
import goggles::formats::evfl, goggles::generator::flows, goggles::generator::patchset, goggles::core::progress;

<* One weapon and the bags that let it carry ammo, the base one first. Zig: WeaponBags. *>
struct WeaponBags
{
	<* the weapon's item actor (its IsGet.<weapon> flag is saved by the game) *>
	String weapon;
	<* a short name for the added events *>
	String stem;
	<* base, bigger, biggest *>
	String[3] bags;
	<* the ammo the base bag holds, and how much of it (the base bag's capacity) *>
	String ammo;
	int ammo_count;
}

<* Zig: weapon_bags. *>
const WeaponBags[2] WEAPON_BAGS = {
	{ .weapon = "Weapon_Range_SlingShot", .stem = "SlingShot",
	  .bags = { "Item_BulletBag_Small", "Item_BulletBag_Medium", "Item_BulletBag_Large" }, .ammo = "Item_DekuSeed", .ammo_count = 30 },
	{ .weapon = "Weapon_Range_Bow", .stem = "Bow",
	  .bags = { "Item_Quiver_Small", "Item_Quiver_Medium", "Item_Quiver_Large" }, .ammo = "Item_Arrow_Normal", .ammo_count = 30 },
};

<* A null String (`.ptr == null`): no base bag. *>
const String NO_BASE_BAG = {};

<* The base bag of `weapon_actor` when it is the Slingshot or the Bow, else a null String. Zig: baseBagOf (null). *>
fn String base_bag_of(String weapon_actor)
{
	foreach (weapon : WEAPON_BAGS)
	{
		if (weapon.weapon == weapon_actor) return weapon.bags[0];
	}
	return NO_BASE_BAG;
}

const String ACTION_GUIDE_FLOW_PATH = "Event/EventFlow/ActionGuide.bfevfl.zs";
const String ACTION_GUIDE_FLOWCHART @local = "ActionGuide";

<* An entry point the checks go in front of, and the suffix of the event names added there. *>
struct HookedEntry @local
{
	String name;
	String suffix;
}

<* every item get's end, and every purchase's *>
const HookedEntry[2] HOOKED_ENTRIES @local = {
	{ .name = "ActionGuide", .suffix = "" },
	{ .name = "ActionGuideForShop", .suffix = "_Shop" },
};
<* the prefix of every event added here *>
const String ADDED_PREFIX = "RandoBaseBag";
const String POUCH_ACTOR_NAME = "PouchSystemActor";
<* the pouch query's cases (dump: MiniGame_BombchuBowling Event76) *>
const uint CASE_OWNED @local = 0;
const uint CASE_NOT_OWNED @local = 1;
<* a GameData Bool switch takes case 0 when the flag is true (the game's own flows) *>
const uint CASE_TRUE @local = 0;
const uint CASE_FALSE @local = 1;

<* The actor and action/query index pairs the added events use. Zig: HookCalls. *>
struct HookCalls @local
{
	ushort[2] is_bool;
	ushort[2] owns;
	ushort[2] add_or_remove;
}

<*
 ActionGuide `data` with the base bag checks in front of both hooked entries (the top of the file shows them); the
 new flow's bytes are allocated with `allocator`. NOT_AS_EXPECTED (with the reason on `progress`) when the flow isn't
 as expected or already has the checks. Zig: addHook.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? add_hook(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, ACTION_GUIDE_FLOWCHART, progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, ACTION_GUIDE_FLOWCHART, progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with(ADDED_PREFIX))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide already has the base bag checks")~;
		}
	}
	// GameDataActor and PouchSystemActor are already in the flow with their parameters; only missing actions and
	// queries are added (progressive_pickups.addHook)
	HookCalls calls;
	calls.is_bool = flows::require_query(flowchart, allocator, "GameDataActor", "EventQueryIsGameDataBool", progress)!;
	calls.owns = flows::require_query(flowchart, allocator, POUCH_ACTOR_NAME, "EventQueryIsExistInPouch", progress)!;
	calls.add_or_remove = flows::require_action(flowchart, allocator, POUCH_ACTOR_NAME, "EventTriggerAddOrRemovePouchContent", progress)!;
	foreach (hooked : HOOKED_ENTRIES)
	{
		evfl::EntryPoint*? entry = flowchart.entry_point(hooked.name);
		if (catch entry) return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide has no %s entry", hooked.name)~;
		if (entry.main_event == evfl::NONE)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "ActionGuide's %s entry is empty", hooked.name)~;
		}
		// the last weapon's check is made first, so the first weapon's check comes first in the entry
		ushort following = entry.main_event;
		for (usz weapon_index = WEAPON_BAGS.len; weapon_index > 0; weapon_index--)
		{
			following = add_weapon_check(allocator, flowchart, calls, WEAPON_BAGS[weapon_index - 1], hooked.suffix, following);
		}
		// `entry` still points into the entry list: only events were added
		entry.main_event = following;
	}
	return flows::write_back(allocator, &document, "ActionGuide (base bags)", progress);
}

<* One weapon's check in one entry (event names end in `suffix`), leading to `following` either way; returns its
   first event. Zig: addWeaponCheck. *>
fn ushort add_weapon_check(Allocator allocator, Flowchart* flowchart, HookCalls calls, WeaponBags weapon, String suffix,
	ushort following) @local
{
	ushort add_ammo = flowchart.add_event(allocator, evfl::make_action(
		string::format(allocator, "%sAmmo_%s%s", ADDED_PREFIX, weapon.stem, suffix), calls.add_or_remove, following,
		silent_add_params(allocator, weapon.ammo, weapon.ammo_count)));
	ushort add_bag = flowchart.add_event(allocator, evfl::make_action(
		string::format(allocator, "%sGive_%s%s", ADDED_PREFIX, weapon.stem, suffix), calls.add_or_remove, add_ammo,
		silent_add_params(allocator, weapon.bags[0], 1)));
	// own any of the bags -> nothing to do; checked base bag first, the last "not owned" adds the base bag
	ushort bag_check = add_bag;
	for (usz bag_index = weapon.bags.len; bag_index > 0; bag_index--)
	{
		bag_check = pouch_switch(allocator, flowchart, calls.owns,
			string::format(allocator, "%sOwns_%s%d%s", ADDED_PREFIX, weapon.stem, bag_index, suffix),
			weapon.bags[bag_index - 1], following, bag_check);
	}
	String got_flag = string::format(allocator, "IsGet.%s", weapon.weapon);
	return bool_switch(allocator, flowchart, calls.is_bool, string::format(allocator, "%sGot_%s%s", ADDED_PREFIX, weapon.stem, suffix),
		got_flag, bag_check, following);
}

<* The parameters of the game's own silent add (Dm_Kokiri_0155 Event68), for `count` of `actor`. Zig: addParams. *>
fn evfl::Container* silent_add_params(Allocator allocator, String actor, int count) @local
{
	return evfl::container_from(allocator, {
		{ "Num", evfl::int_param(count) },
		{ "IsSetMessageTargetActorName", evfl::bool_param(true) },
		{ "Actor", evfl::string_param(actor) },
	});
}

<* A switch on the pouch query: owns `pouch_actor` -> `when_owned`, else `when_not`. Zig: pouchSwitch. *>
fn ushort pouch_switch(Allocator allocator, Flowchart* flowchart, ushort[2] query, String name, String pouch_actor,
	ushort when_owned, ushort when_not) @local
{
	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = CASE_OWNED, .event = when_owned });
	cases.push({ .value = CASE_NOT_OWNED, .event = when_not });
	return flowchart.add_event(allocator, {
		.name = name,
		.kind = SWITCH,
		.switch_event = {
			.actor = query[0],
			.query = query[1],
			.cases = cases,
			.params = evfl::container_from(allocator, {
				{ "Actor", evfl::string_param(pouch_actor) },
				{ "Num", evfl::int_param(1) },
			}),
		},
	});
}

<* A switch on saved Bool `flag`: `when_true` (case 0) or `when_false` (case 1). Zig: boolSwitch. *>
fn ushort bool_switch(Allocator allocator, Flowchart* flowchart, ushort[2] query, String name, String flag,
	ushort when_true, ushort when_false) @local
{
	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = CASE_TRUE, .event = when_true });
	cases.push({ .value = CASE_FALSE, .event = when_false });
	return flowchart.add_event(allocator, {
		.name = name,
		.kind = SWITCH,
		.switch_event = {
			.actor = query[0],
			.query = query[1],
			.cases = cases,
			.params = evfl::container_from(allocator, {
				{ "GameDataName", evfl::string_param(flag) },
				{ "Index", evfl::int_param(-1) },
			}),
		},
	});
}
