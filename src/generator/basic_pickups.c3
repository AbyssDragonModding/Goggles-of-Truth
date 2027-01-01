// Basic items picked up without the item-get scene (every seed, since 0.9.2). New here (not in OotrR or Clawshot).
//
// A world pickup (a freestanding item, a pot's or an enemy's drop, a Gold Skulltula's token) runs the game's item get,
// the resident event Event/EventFlow/Dm_SY_Get, when the game decides it should: always when its pouch settings say
// PlayGetEventManyTimes (tokens, Pieces of Heart, Heart Containers, every randomizer pickup built on the token), else
// only the first time that kind of item is got (the saved HavePlayedGetEvent.<item>: the first rupee, the first nuts);
// after that the game shows only its small count popup and runs no event. The get is the scene the 0.9.2 report asked
// to drop for basic items: Link holds the item up, the camera turns to him, the text box opens and the fanfare plays.
//
// Why not turn the event off instead (PlayGetEventManyTimes false, HavePlayedGetEvent set at the start): the event is
// more than the scene. It adds the item (PouchContentGuestPerformer.EventTriggerAddOwnToPouch), fills the heart meter
// for hearts (Dm_SY_Get:CheckHeart), runs ActionGuide:ActionGuide (where basebags, keyitems and progressive_pickups
// hook in: the first Deku Sticks or Nuts bring their bag there) and ends the pickup, which is when a Gold Skulltula's
// token saves its Skulltula as killed (the token's AI, OneShotGoldTokenDeadAfter; OotrR item_forms.py found the same).
// A token without its event would bring its Skulltula back and leave its check uncounted.
//
// So the event stays and its start chooses: a basic item goes down a quick path, everything else plays as before.
//
//   tag on the pouch item (PouchContentGuestPerformer.EventQueryCheckTagOnPouchActor: 0 Ruto's Letter, 1 Fire Arrows,
//   2 none, 3 Gold Skulltula token, 4 hearts: the cases the game's own Default_Get and Dm_SY_Get_WithoutPlayer list;
//   every item answers one of them, or no item would ever be added there)
//     3 (token) -> quick
//     else -> a fairy? (PouchSystemActor.EventQueryIsFairy)                       yes -> as before (bottle and heal)
//          -> a Piece of Heart? (EventQueryIsHeartPiece)                         yes -> quick, with the heart meter
//          -> a Heart Container? (EventQueryIsMaxLifeUpPouchContent)             yes -> quick, with the heart meter
//          -> a recovery heart or magic jar? (EventQueryIsRecoverHeartOrMpActor) yes -> quick, with the heart meter
//          -> the game's small get? (EventQueryPouchContentGetType 0: no GetType)  yes -> quick
//          -> the got item's name kept (basebags' unsaved String64) and compared with every rupee's, ammo's and
//             token's pouch item and the randomizer's copies of them (basic_item_names_with_copies)   one of them -> quick
//          -> as before
//
//   quick: the pickup vanishes (Disappear_Common, as in Dm_SY_Get_WithoutPlayer) -> [the heart meter: CheckHeart's steps,
//          its refill not awaited]
//          -> the first bag's capacity (EventTriggerGetFirstExpansionMaxNumActor) -> the item added -> the small
//          popup (UISystemActor.EventTriggerRequestOpenPickUpWindow) -> one frame -> the pickup goes offstage ->
//          ActionGuide:ActionGuide -> its death when Link stands on the ground (as Default_Get's) -> the auto-save
//          the item asks for
//
// This is the order of Dm_SY_Get_WithoutPlayer, the game's own get without Link's pose (used when he is in the water or
// in the air), without its fanfare, camera move and text box; the death is Default_Get's. Link takes no part (no
// Player_Event start), so he isn't stopped. Switch cases: 0 = true for the Bool queries (the game's own flows).
//
// Dm_SY_Get_WithoutPlayer gets the same choice (add_quick_get_without_player): the game starts it itself when Link
// can't take his pose (a token caught in a jump), and Dm_SY_Get falls back to it when there is no room for its camera.
// Missing there, the first token, Blue and Purple Rupees and Deku Sticks still played its short get with the fanfare
// and the text box (0.9.2 in-game test).
//
// Chests and gifts give items through their own flows (Dm_SY_Treasurebox, Dm_SY_TreasureboxSmall, Dm_SY_GetInEvent):
// basic_item_scenes leaves their scene steps out for basic items, asking this flow's entry RandoIsBasicItem
// (add_is_basic_item_entry). Shop shelves (Dm_SY_ShopGet) keep theirs. Placements don't change. Not tested in-game yet.
//
// Memory: as in flows, nothing is freed piece by piece; pass the step's scratch allocator (or a file arena).
module goggles::generator::basic_pickups;
import goggles::formats::evfl, goggles::generator::flows, goggles::generator::patchset, goggles::generator::basebags;
import goggles::core::progress;
import std::collections::list;

const String GET_FLOW_PATH = "Event/EventFlow/Dm_SY_Get.bfevfl.zs";
const String GET_FLOWCHART = "Dm_SY_Get";
<* the entry every world pickup's item get starts at *>
const String GET_ENTRY = "Dm_SY_Get";
<* the get without Link's pose (Dm_SY_Get_WithoutPlayer, add_quick_get_without_player) *>
const String WITHOUT_PLAYER_FLOW_PATH = "Event/EventFlow/Dm_SY_Get_WithoutPlayer.bfevfl.zs";
const String WITHOUT_PLAYER_FLOWCHART = "Dm_SY_Get_WithoutPlayer";
<* the heart meter part of the get (its own entry point) *>
const String CHECK_HEART_ENTRY = "CheckHeart";
<* the prefix of every event added here *>
const String ADDED_PREFIX = "RandoQuickGet";

const String PERFORMER = "PouchContentGuestPerformer";
const String POUCH_SYSTEM = "PouchSystemActor";

<* The tag query's cases: every item answers one of them (see the top of the file). *>
const uint TAG_COUNT = 5;
const uint TAG_GOLD_TOKEN = 3;
<* a Bool query's cases *>
const uint CASE_TRUE = 0;
const uint CASE_FALSE = 1;
<* Player_Event.EventQueryCheckPlayerState {State 0}: Link stands on the ground (Default_Get asks it before the
   pickup's death; in the water or in the air the get ends without it, as Dm_SY_Get_WithoutPlayer's does) *>
const int PLAYER_ON_GROUND_STATE = 0;
<* Default_Get's death reason for a got pickup *>
const int GOT_DEATH_REASON = 10;

<*
 The pouch items of the rupees and the ammo that take the quick get, by name: the names a pickup's get is run under
 (its pouch item: the PouchActor it names, else the pickup itself) as the game's PouchActorInfo rows list them
 (Obj_ the game's own pickups, Item_ and TBox_ the items the randomizer's pickups and chests give, Pouch_ the ammo's
 own pouch items a gift can hand over), and the Gold Skulltula token's. Hearts and magic jars are found by the game's
 own queries instead.
 Silver Rupees (dungeon puzzles) and shop items are left out.
*>
const String[*] BASIC_ITEM_NAMES = {
	// rupees
	"Obj_Rupee_Green", "Obj_Rupee_Blue", "Obj_Rupee_Red", "Obj_Rupee_Purple", "Obj_Rupee_Gold",
	"TBox_Rupee_Green", "TBox_Rupee_Blue", "TBox_Rupee_Red", "TBox_Rupee_Purple", "TBox_Rupee_Gold",
	// arrows and Deku Seeds
	"Item_Arrow_Normal", "Pouch_Arrow_Normal", "Obj_ArrowBundle_Small", "Obj_ArrowBundle_Medium", "Obj_ArrowBundle_Large",
	"TBox_ArrowBundle_Small", "TBox_ArrowBundle_Medium", "TBox_ArrowBundle_Large",
	"Item_DekuSeed", "Obj_DekuSeed", "TBox_DekuSeedBundle", "Shootable_DekuSeed", "NormalArrow",
	// the Business Scrub's seeds (an item of the pool too: "Business Scrub Seed"); missing here, they played the whole
	// scene (0.9.2 in-game test)
	"Item_ScrubBusinessSeed", "Obj_ScrubBusinessSeed", "Pouch_ScrubBusinessSeed",
	// bombs and Bombchus
	"Item_Bomb", "Obj_Bomb", "Pouch_Bomb", "Item_BombBundle_Small",
	"Item_Bombchu", "Obj_Bombchu", "Pouch_Bombchu", "Item_BombchuBundle_Small", "Item_BombchuBundle_Medium", "Item_BombchuBundle_Large",
	// Deku Sticks and Nuts (their first ones still bring their bag: ActionGuide runs on the quick path too)
	"Item_DekuStick", "Obj_DekuStick", "Pouch_DekuStick", "Item_DekuStickBundle_Small", "Weapon_DekuStick",
	"Item_DekuNut", "Obj_DekuNut", "Pouch_DekuNut", "TBox_DekuNutBundle",
	// The base stick and nut bags: never a check's item (basebags gives them without a get, and the bigger bags are
	// the upgrades), but a single stick lying in the world (Obj_DekuStick, a Deku Baba's drop: IsAbleToGetBagIfGet in
	// its pouch row, unlike Obj_DekuNut's) makes the game itself give the base bag when Link has none, through that
	// bag's own item get. It played the whole scene (0.9.2 in-game test: Link held the first sticks up).
	"Item_StickBag_Small", "Item_NutBag_Small",
	// the Gold Skulltula token: a Skulltula's own token answers the tag question (3), but a token placed as an item
	// is one of the randomizer's copies (Obj_RandoAuto_Token_Gold in a bush or a rock, Obj_RandoDrop_Token_Gold from
	// a pot), which answers another tag and names a GetType, so only its name finds it. Missing here, it played the
	// whole scene with the fanfare (0.9.2 in-game test). A chest or a gift holding a token is found by these names too.
	"Item_Token_Gold", "Obj_Token_Gold", "Pouch_Token_Gold",
};

<* The randomizer's own pickups of a basic item (pickups: Obj_Rando_ placed, Obj_RandoAuto_ walked over, Obj_RandoGS_
   a Gold Skulltula's drop, Obj_RandoFall_ falling, Obj_RandoDrop_ a pot's drop) are named after the item's base: a
   Purple Rupee dropped by a pot is Obj_RandoDrop_Rupee_Purple. One whose pouch parameters name no pouch item runs its
   get under its own name, which BASIC_ITEM_NAMES doesn't list, so it played the whole scene (0.9.2 in-game test: a
   Purple Rupee from a pot, and a Gold Skulltula's rupee). Each of BASIC_ITEM_NAMES' Obj_ and Item_ names is also
   asked with these prefixes (basic_item_names_with_copies), and so is each TBox_ name (a pickup of three Deku Nuts is
   Obj_RandoAuto_DekuNutBundle, after TBox_DekuNutBundle). *>
const String[*] PICKUP_COPY_PREFIXES = { "Obj_Rando_", "Obj_RandoAuto_", "Obj_RandoGS_", "Obj_RandoFall_", "Obj_RandoDrop_" };

<*
 BASIC_ITEM_NAMES and the names of the randomizer's copies of them (PICKUP_COPY_PREFIXES before the base, the name
 after its Obj_, Item_ or TBox_), each once, in the list's order.
*>
fn String[] basic_item_names_with_copies(Allocator allocator)
{
	List{String} names;
	names.init(allocator);
	foreach (name : BASIC_ITEM_NAMES) names.push(name);
	foreach (name : BASIC_ITEM_NAMES)
	{
		String base;
		if (name.starts_with("Obj_")) base = name[4..];
		if (name.starts_with("Item_")) base = name[5..];
		if (name.starts_with("TBox_")) base = name[5..];
		if (base.len == 0) continue;
		foreach (prefix : PICKUP_COPY_PREFIXES)
		{
			String copy = string::format(allocator, "%s%s", prefix, base);
			bool listed = false;
			foreach (known : names) if (known == copy) listed = true;
			if (!listed) names.push(copy);
		}
	}
	return names.array_view();
}

<* The entry the chests and gifts ask whether an item is basic (add_is_basic_item_entry): called with { ActorName }
   through a sub flow switch, it returns one of the two values below. *>
const String IS_BASIC_ITEM_ENTRY = "RandoIsBasicItem";
<* What IS_BASIC_ITEM_ENTRY returns: a value of its own, as the game's returns are (they are CRC-32s of a name; these
   are the CRC-32s of "RandoBasicItem" and "RandoNotBasicItem"). *>
const uint BASIC_ITEM_RETURN = 2610444124;
const uint NOT_BASIC_ITEM_RETURN = 1747957753;

<* The actor and action/query index pairs the added events use. *>
struct QuickGetCalls @local
{
	ushort[2] tag;
	ushort[2] is_fairy;
	ushort[2] is_heart_piece;
	ushort[2] is_max_life_up;
	ushort[2] is_recover;
	ushort[2] get_type;
	ushort[2] set_string;
	ushort[2] is_string;
	ushort[2] play_animation;
	ushort[2] first_expansion;
	ushort[2] add_own;
	ushort[2] pickup_window;
	ushort[2] wait;
	ushort[2] offstage;
	ushort[2] player_state;
	ushort[2] reserve_heart_gauge;
	ushort[2] show_heart_gauge;
	ushort[2] recover_by_item;
	ushort[2] start_heart_gauge;
	ushort[2] request_death;
	ushort[2] is_auto_save;
	ushort[2] auto_save;
}

<*
 Dm_SY_Get `data` with the quick get for basic items in front of its item get (the top of the file shows it); the new
 flow's bytes are allocated with `allocator`. NOT_AS_EXPECTED (with the reason on `progress`) when the flow isn't as
 expected or already has the quick get.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? add_quick_get(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, GET_FLOWCHART, progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, GET_FLOWCHART, progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with(ADDED_PREFIX))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s already has the quick get", GET_FLOWCHART)~;
		}
	}
	EntryPoint*? entry = flowchart.entry_point(GET_ENTRY);
	if (catch entry) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s entry", GET_FLOWCHART, GET_ENTRY)~;
	ushort original_start = entry.main_event;
	if (original_start == evfl::NONE)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s's %s entry is empty", GET_FLOWCHART, GET_ENTRY)~;
	}
	if (!@ok(flowchart.entry_point(CHECK_HEART_ENTRY)))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s entry", GET_FLOWCHART, CHECK_HEART_ENTRY)~;
	}
	// the game's own steps the quick get repeats, each found once: their parameters are copied, so a flow that has
	// changed in an update is refused rather than guessed at
	ushort add_own_template = flows::find_one_action(flowchart, PERFORMER, "EventTriggerAddOwnToPouch", {}, progress)!;
	ushort expansion_template = flows::find_one_action(flowchart, PERFORMER, "EventTriggerGetFirstExpansionMaxNumActor", {}, progress)!;
	ushort window_template = flows::find_one_action(flowchart, "UISystemActor", "EventTriggerRequestOpenPickUpWindow", {}, progress)!;
	ushort death_template = flows::find_one_action(flowchart, PERFORMER, "EventTriggerRequestDeath",
		{ { "DeathReason", evfl::int_param(GOT_DEATH_REASON) } }, progress)!;
	ushort auto_save_template = flows::find_one_action(flowchart, "GameSystemActor", "EventTriggerRequestAutoSave", {}, progress)!;
	ushort turn_template = flows::find_one_action(flowchart, PERFORMER, "EventPlayAS",
		{ { "ASName", evfl::string_param("Rotate_GetDemo") } }, progress)!;

	QuickGetCalls calls = choice_calls(flowchart, allocator, progress)!;
	calls.first_expansion = flows::require_action(flowchart, allocator, PERFORMER, "EventTriggerGetFirstExpansionMaxNumActor", progress)!;
	calls.add_own = flows::require_action(flowchart, allocator, PERFORMER, "EventTriggerAddOwnToPouch", progress)!;
	calls.pickup_window = flows::require_action(flowchart, allocator, "UISystemActor", "EventTriggerRequestOpenPickUpWindow", progress)!;
	calls.wait = flows::require_action(flowchart, allocator, "EventSystemActor", "EventWait", progress)!;
	calls.offstage = flows::require_action(flowchart, allocator, PERFORMER, "EventGoOffstageForUser", progress)!;
	calls.player_state = flows::require_query(flowchart, allocator, "Player_Event", "EventQueryCheckPlayerState", progress)!;
	calls.request_death = flows::require_action(flowchart, allocator, PERFORMER, "EventTriggerRequestDeath", progress)!;
	calls.is_auto_save = flows::require_query(flowchart, allocator, POUCH_SYSTEM, "EventQueryIsAutoSavePouchContent", progress)!;
	calls.auto_save = flows::require_action(flowchart, allocator, "GameSystemActor", "EventTriggerRequestAutoSave", progress)!;

	// the quick get, built from its end
	ushort auto_save = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "AutoSave"), calls.auto_save,
		evfl::NONE, copied_params(allocator, flowchart, auto_save_template)));
	ushort asks_auto_save = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsAutoSave"),
		calls.is_auto_save, actor_name_params(allocator), { { CASE_TRUE, auto_save } }));
	ushort death = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "Death"), calls.request_death,
		asks_auto_save, copied_params(allocator, flowchart, death_template)));
	ushort on_ground = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "OnGround"),
		calls.player_state, evfl::container_from(allocator, { { "State", evfl::int_param(PLAYER_ON_GROUND_STATE) } }),
		{ { CASE_TRUE, death }, { CASE_FALSE, asks_auto_save } }));
	ushort action_guide = flowchart.add_event(allocator, evfl::make_sub_flow(added_name(allocator, "ActionGuide"),
		"ActionGuide", "ActionGuide", on_ground, actor_name_params(allocator)));
	ushort offstage = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "Offstage"), calls.offstage,
		action_guide, evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "IsSleepXLink", evfl::bool_param(true) },
			{ "ExecuteSetSpeedZeroEveryFrame", evfl::bool_param(false) },
			{ "IsRidingTargetGoOffstage", evfl::bool_param(false) },
		})));
	ushort one_frame = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "Wait"), calls.wait,
		offstage, evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "Frames", evfl::int_param(1) },
		})));
	ushort popup = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "Popup"), calls.pickup_window,
		one_frame, copied_params(allocator, flowchart, window_template)));
	ushort add_item = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "AddToPouch"), calls.add_own,
		popup, copied_params(allocator, flowchart, add_own_template)));
	ushort first_bag = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "FirstBag"),
		calls.first_expansion, add_item, copied_params(allocator, flowchart, expansion_template)));
	ushort heart_meter = add_heart_meter(allocator, flowchart, &calls, first_bag);
	ushort quick_start = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "Vanish"),
		calls.play_animation, first_bag, vanish_params(allocator, flowchart, turn_template)));
	ushort quick_heart_start = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "VanishHeart"),
		calls.play_animation, heart_meter, vanish_params(allocator, flowchart, turn_template)));

	ushort tag_check = add_basic_item_choice(allocator, flowchart, &calls, quick_start, quick_heart_start, original_start);

	// `entry` still points into the entry list: only events were added
	entry.main_event = tag_check;
	flows::list_reached_calls(allocator, flowchart, { action_guide });
	// after the item get is in place: adding an entry may move the entry list (and `entry` with it)
	add_is_basic_item_entry(allocator, flowchart, &calls);
	return flows::write_back(allocator, &document, "Dm_SY_Get (quick get)", progress);
}

<*
 The quick get's calls both item gets share (the choice, the vanishing pickup and the heart meter), each added to its
 actor when missing. NOT_AS_EXPECTED when one of the actors isn't in the flow.

 @return? patchset::NOT_AS_EXPECTED
*>
fn QuickGetCalls? choice_calls(Flowchart* flowchart, Allocator allocator, Progress* progress) @local
{
	QuickGetCalls calls;
	calls.tag = flows::require_query(flowchart, allocator, PERFORMER, "EventQueryCheckTagOnPouchActor", progress)!;
	calls.is_fairy = flows::require_query(flowchart, allocator, POUCH_SYSTEM, "EventQueryIsFairy", progress)!;
	calls.is_heart_piece = flows::require_query(flowchart, allocator, POUCH_SYSTEM, "EventQueryIsHeartPiece", progress)!;
	calls.is_max_life_up = flows::require_query(flowchart, allocator, POUCH_SYSTEM, "EventQueryIsMaxLifeUpPouchContent", progress)!;
	calls.is_recover = flows::require_query(flowchart, allocator, POUCH_SYSTEM, "EventQueryIsRecoverHeartOrMpActor", progress)!;
	calls.get_type = flows::require_query(flowchart, allocator, POUCH_SYSTEM, "EventQueryPouchContentGetType", progress)!;
	calls.set_string = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataString64", progress)!;
	calls.is_string = flows::require_query(flowchart, allocator, "GameDataActor", "EventQueryIsGameDataString64", progress)!;
	calls.play_animation = flows::require_action(flowchart, allocator, PERFORMER, "EventPlayAS", progress)!;
	calls.reserve_heart_gauge = flows::require_action(flowchart, allocator, "UISystemActor", "EventTriggerReserveRecoverOrAddHeartGauge", progress)!;
	calls.show_heart_gauge = flows::require_action(flowchart, allocator, "UISystemActor", "EventTriggerSetDisplayHeartGauge", progress)!;
	calls.recover_by_item = flows::require_action(flowchart, allocator, POUCH_SYSTEM, "EventTriggerRecoverByCureItem", progress)!;
	calls.start_heart_gauge = flows::require_action(flowchart, allocator, "UISystemActor", "EventStartRecoverOrAddHeartGauge", progress)!;
	return calls;
}

<*
 The heart meter for the hearts' quick get, going on to `next`; returns its first event. CheckHeart's steps without
 its waits: CheckHeart waits for the meter to fill (and two more seconds after a Heart Container), and Link can't move
 while the get runs (0.9.2 in-game test: stuck during the red refill of a Piece of Heart or a Heart Container). Here
 the refill is started and not awaited, so the get ends and the meter fills while Link moves on.
*>
fn ushort add_heart_meter(Allocator allocator, Flowchart* flowchart, QuickGetCalls* calls, ushort next) @local
{
	ushort start_meter = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "HeartMeterStart"),
		calls.start_heart_gauge, next, evfl::container_from(allocator, { { "IsWaitEnd", evfl::bool_param(false) } })));
	ushort recover = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "HeartRecover"),
		calls.recover_by_item, start_meter, actor_name_params(allocator)));
	ushort show_meter = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "HeartMeterShow"),
		calls.show_heart_gauge, recover, evfl::container_from(allocator, { { "IsDisplayHeartGauge", evfl::bool_param(true) } })));
	return flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "HeartMeterReserve"),
		calls.reserve_heart_gauge, show_meter, null));
}

<*
 The choice at the start of an item get (the top of the file shows it), built from its end; returns its first event
 (the tag question). A basic item goes on to `quick_start`, a heart or a magic jar to `quick_heart_start`, anything
 else (and a fairy) to `as_before`.
*>
fn ushort add_basic_item_choice(Allocator allocator, Flowchart* flowchart, QuickGetCalls* calls, ushort quick_start,
	ushort quick_heart_start, ushort as_before) @local
{
	// the names' last "no" plays the get as before
	ushort name_check = as_before;
	String[] basic_names = basic_item_names_with_copies(allocator);
	for (usz name_index = basic_names.len; name_index > 0; name_index--)
	{
		String name = basic_names[name_index - 1];
		name_check = flowchart.add_event(allocator, switch_event(allocator,
			string::format(allocator, "%sIs_%s", ADDED_PREFIX, name), calls.is_string,
			evfl::container_from(allocator, {
				{ "GameDataName", evfl::string_param(basebags::GOT_ACTOR_NAME) },
				{ "Index", evfl::int_param(-1) },
				{ "Value", evfl::string_param(name) },
			}),
			{ { CASE_TRUE, quick_start }, { CASE_FALSE, name_check } }));
	}
	ushort keep_name_only = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "KeepGotName"),
		calls.set_string, name_check, evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param(basebags::GOT_ACTOR_NAME) },
			{ "Index", evfl::int_param(-1) },
			{ "Value", evfl::argument_param("ActorName") },
		})));
	ushort keep_name = clear_kept_name(allocator, flowchart, calls, "ClearGotName", keep_name_only);
	ushort small_get = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsSmallGet"),
		calls.get_type, get_type_params(allocator), {
			{ GET_TYPE_SMALL, quick_start }, { 1, keep_name }, { 2, keep_name }, { 3, keep_name },
		}));
	ushort is_recover = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsRecoverHeartOrMagic"),
		calls.is_recover, actor_name_params(allocator), { { CASE_TRUE, quick_heart_start }, { CASE_FALSE, small_get } }));
	ushort max_life_up = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsHeartContainer"),
		calls.is_max_life_up, actor_name_params(allocator), { { CASE_TRUE, quick_heart_start }, { CASE_FALSE, is_recover } }));
	ushort heart_piece = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsHeartPiece"),
		calls.is_heart_piece, actor_name_params(allocator), { { CASE_TRUE, quick_heart_start }, { CASE_FALSE, max_life_up } }));
	ushort fairy = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsFairy"),
		calls.is_fairy, actor_name_params(allocator), { { CASE_TRUE, as_before }, { CASE_FALSE, heart_piece } }));
	Case[TAG_COUNT] tag_cases;
	for (uint tag = 0; tag < TAG_COUNT; tag++)
	{
		tag_cases[tag] = { .value = tag, .event = tag == TAG_GOLD_TOKEN ? quick_start : fairy };
	}
	return flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "Tag"), calls.tag, null, tag_cases[..]));
}

<*
 Dm_SY_Get_WithoutPlayer `data` with the same choice in front of it; the new flow's bytes are allocated with
 `allocator`. The game runs this get instead of Dm_SY_Get when Link can't take his pose: in the air or in the water
 (the game starts it itself: a Gold Skulltula's token caught in a jump), or when Dm_SY_Get finds no room for its
 camera (Dm_SY_Get's IsCameraHit and IsSpace). It has no pose but its fanfare, its camera move and its text box
 (0.9.2 in-game test: the first token, a Blue and a Purple Rupee and Deku Sticks still played a short get). A basic
 item skips those three: the pickup vanishes -> [the heart meter] -> the get's own steps from the first bag's capacity
 on (the item added, the small popup, offstage, ActionGuide, the auto-save). Everything else plays as before.
 NOT_AS_EXPECTED (with the reason on `progress`) when the flow isn't as expected or already has the quick get.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? add_quick_get_without_player(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, WITHOUT_PLAYER_FLOWCHART, progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, WITHOUT_PLAYER_FLOWCHART, progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with(ADDED_PREFIX))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s already has the quick get", WITHOUT_PLAYER_FLOWCHART)~;
		}
	}
	EntryPoint*? entry = flowchart.entry_point(WITHOUT_PLAYER_FLOWCHART);
	if (catch entry)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s entry", WITHOUT_PLAYER_FLOWCHART, WITHOUT_PLAYER_FLOWCHART)~;
	}
	ushort original_start = entry.main_event;
	if (original_start == evfl::NONE)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s's entry is empty", WITHOUT_PLAYER_FLOWCHART)~;
	}
	// the get's own steps: the first bag's capacity (and the item added and the rest after it) is where the quick get
	// joins them; the vanishing is copied from the get's own
	ushort first_bag = flows::find_one_action(flowchart, PERFORMER, "EventTriggerGetFirstExpansionMaxNumActor", {}, progress)!;
	ushort vanish_template = flows::find_one_action(flowchart, PERFORMER, "EventPlayAS",
		{ { "ASName", evfl::string_param("Disappear_Common") } }, progress)!;
	// the kept name is game data: the flow has no GameDataActor of its own
	flows::ensure_system_actor(flowchart, allocator, "GameDataActor", WITHOUT_PLAYER_FLOW_PATH, progress)!;
	QuickGetCalls calls = choice_calls(flowchart, allocator, progress)!;

	ushort quick_start = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "Vanish"),
		calls.play_animation, first_bag, copied_params(allocator, flowchart, vanish_template)));
	ushort heart_meter = add_heart_meter(allocator, flowchart, &calls, first_bag);
	ushort quick_heart_start = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "VanishHeart"),
		calls.play_animation, heart_meter, copied_params(allocator, flowchart, vanish_template)));
	ushort tag_check = add_basic_item_choice(allocator, flowchart, &calls, quick_start, quick_heart_start, original_start);
	// `entry` still points into the entry list: only events were added
	entry.main_event = tag_check;
	return flows::write_back(allocator, &document, "Dm_SY_Get_WithoutPlayer (quick get)", progress);
}

<*
 The entry IS_BASIC_ITEM_ENTRY, for the chests and gifts (basic_item_scenes): given { ActorName }, it returns
 BASIC_ITEM_RETURN for a basic item and NOT_BASIC_ITEM_RETURN for anything else, through the same questions as the
 quick get's choice (a fairy is not basic; Pieces of Heart, Heart Containers, recovery hearts and magic jars are; then
 the item's name against BASIC_ITEM_NAMES and their copies, the token's among them). The token's tag question isn't
 asked here: it is about the pickup in the world, and a chest or a gift has none, so a token is found by its name.
*>
fn void add_is_basic_item_entry(Allocator allocator, Flowchart* flowchart, QuickGetCalls* calls) @local
{
	ushort basic = flowchart.add_event(allocator, return_event(added_name(allocator, "IsBasic_Yes"), BASIC_ITEM_RETURN));
	ushort not_basic = flowchart.add_event(allocator, return_event(added_name(allocator, "IsBasic_No"), NOT_BASIC_ITEM_RETURN));

	// the names, built from their end: the last "no" answers "not basic"
	ushort name_check = not_basic;
	String[][1] name_lists = { basic_item_names_with_copies(allocator) };
	for (usz list_index = name_lists.len; list_index > 0; list_index--)
	{
		String[] names = name_lists[list_index - 1];
		for (usz name_index = names.len; name_index > 0; name_index--)
		{
			String name = names[name_index - 1];
			name_check = flowchart.add_event(allocator, switch_event(allocator,
				string::format(allocator, "%s_IsBasic_%s", ADDED_PREFIX, name), calls.is_string,
				evfl::container_from(allocator, {
					{ "GameDataName", evfl::string_param(basebags::GOT_ACTOR_NAME) },
					{ "Index", evfl::int_param(-1) },
					{ "Value", evfl::string_param(name) },
				}),
				{ { CASE_TRUE, basic }, { CASE_FALSE, name_check } }));
		}
	}
	ushort keep_name_only = flowchart.add_event(allocator, evfl::make_action(added_name(allocator, "IsBasic_KeepName"),
		calls.set_string, name_check, evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param(basebags::GOT_ACTOR_NAME) },
			{ "Index", evfl::int_param(-1) },
			{ "Value", evfl::argument_param("ActorName") },
		})));
	ushort keep_name = clear_kept_name(allocator, flowchart, calls, "IsBasic_ClearName", keep_name_only);
	ushort small_get = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsBasic_SmallGet"),
		calls.get_type, get_type_params(allocator), {
			{ GET_TYPE_SMALL, basic }, { 1, keep_name }, { 2, keep_name }, { 3, keep_name },
		}));
	ushort recover = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsBasic_Recover"),
		calls.is_recover, actor_name_params(allocator), { { CASE_TRUE, basic }, { CASE_FALSE, small_get } }));
	ushort max_life_up = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsBasic_HeartContainer"),
		calls.is_max_life_up, actor_name_params(allocator), { { CASE_TRUE, basic }, { CASE_FALSE, recover } }));
	ushort heart_piece = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsBasic_HeartPiece"),
		calls.is_heart_piece, actor_name_params(allocator), { { CASE_TRUE, basic }, { CASE_FALSE, max_life_up } }));
	ushort fairy = flowchart.add_event(allocator, switch_event(allocator, added_name(allocator, "IsBasic_Fairy"),
		calls.is_fairy, actor_name_params(allocator), { { CASE_TRUE, not_basic }, { CASE_FALSE, heart_piece } }));

	EntryPoint is_basic_entry = evfl::new_entry_point(IS_BASIC_ITEM_ENTRY);
	is_basic_entry.main_event = fairy;
	is_basic_entry.sub_flow_events.init(allocator, initial_capacity: 0);
	is_basic_entry.variables.init(allocator, initial_capacity: 0);
	flowchart.entry_points.push(is_basic_entry);
}

<*
 An event that empties the kept name (basebags::GOT_ACTOR_NAME) and goes on to `next`, the event that keeps the got
 item's name. Why: the name is kept between gets, so a get whose name wasn't kept would be judged by the item got
 before it; a song got right after a rupee lost its scene (0.9.2 in-game test). Emptied first, an unkept name is
 nobody's and the get plays as before.
*>
fn ushort clear_kept_name(Allocator allocator, Flowchart* flowchart, QuickGetCalls* calls, String what, ushort next) @local
{
	return flowchart.add_event(allocator, evfl::make_action(added_name(allocator, what), calls.set_string, next,
		evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param(basebags::GOT_ACTOR_NAME) },
			{ "Index", evfl::int_param(-1) },
			{ "Value", evfl::string_param("") },
		})));
}

<* An event that ends its entry point, giving `value` to the sub flow switch that called it. *>
fn Event return_event(String name, uint value) @local
{
	return { .name = name, .kind = RETURN, .return_event = { .value = value } };
}

<* "RandoQuickGet_<what>". *>
fn String added_name(Allocator allocator, String what) @local => string::format(allocator, "%s_%s", ADDED_PREFIX, what);

<*
 The get type (PouchSystemActor.EventQueryPouchContentGetType: the pouch item's GetType) of the items the game itself
 gets the small way: Dm_SY_Get sends type 0 to EventNaviTreasureboxSmall and 1-3 to the big get. Rupees, Deku Sticks,
 Nuts and Seeds, bombs, arrows and the Business Scrub's seeds have no GetType (0); equipment, bags, bottles, songs'
 instruments, Pieces of Heart and tokens all name one. Why ask it before the names: the names alone never matched in
 the game (0.9.2 in-game test: Deku Sticks and Blue and Purple Rupees, from pots too, still had the whole get).
*>
const uint GET_TYPE_SMALL @local = 0;

<* { GameDataName: "", ActorName: the get's own ActorName argument }, as Dm_SY_Get asks the get type. *>
fn evfl::Container* get_type_params(Allocator allocator) @local
{
	return evfl::container_from(allocator, {
		{ "GameDataName", evfl::string_param("") },
		{ "ActorName", evfl::argument_param("ActorName") },
	});
}

<* { ActorName: the get's own ActorName argument }, as the game's own queries and calls in Dm_SY_Get pass it. *>
fn evfl::Container* actor_name_params(Allocator allocator) @local
{
	return evfl::container_from(allocator, { { "ActorName", evfl::argument_param("ActorName") } });
}

<* A copy of event `template`'s parameters (null when it has none). *>
fn evfl::Container* copied_params(Allocator allocator, Flowchart* flowchart, ushort template) @local
{
	evfl::Container* params = flowchart.events[template].action.params;
	return params ? params.clone(allocator) : null;
}

<* The turning item's animation parameters (Default_Get's Rotate_GetDemo) playing Disappear_Common instead, not
   awaited: what Dm_SY_Get_WithoutPlayer plays on the pickup. *>
fn evfl::Container* vanish_params(Allocator allocator, Flowchart* flowchart, ushort turn_template) @local
{
	evfl::Container* params = copied_params(allocator, flowchart, turn_template);
	if (params == null) params = evfl::new_container(allocator);
	params.put(allocator, "ASName", evfl::string_param("Disappear_Common"));
	params.put(allocator, "IsWaitEnd", evfl::bool_param(false));
	return params;
}

<* A switch event asking `query` with `params`, going to each case's event. *>
fn Event switch_event(Allocator allocator, String name, ushort[2] query, evfl::Container* params, Case[] cases) @local
{
	evfl::CaseList case_list;
	case_list.init(allocator);
	foreach (one_case : cases) case_list.push(one_case);
	return {
		.name = name,
		.kind = SWITCH,
		.switch_event = { .actor = query[0], .query = query[1], .cases = case_list, .params = params },
	};
}
