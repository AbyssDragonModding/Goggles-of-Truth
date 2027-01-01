// Scans the user's game files and builds the list of items and item locations (Zig src/game/world.zig, release 0.8.9).
//
// Nothing here is bundled game data: actor names, IDs, positions and English text are all read from the romfs the
// user points the program at.
//
// The world must come out exactly as Zig's (the same locations in the same order, the same names, ids and item ids):
// the fill, the hints and the spoiler log follow that order.
//
// Faults (Zig WorldError): GAME_FILES (the game files could not be opened or read; the Progress failure message says
// why), bytes::INVALID_DATA (a game file isn't as expected) and mem::OUT_OF_MEMORY (only when gamefiles reports it;
// C3 allocators stop the program instead).
//
// Where Zig returned null for "none", C3 returns a null String (test with `.ptr == null`) for text and the fault
// NOT_LISTED for other values.
module goggles::game::world;
import goggles::game::gamefiles;
import goggles::game::event_locations;
import goggles::game::tree_spots;
import goggles::game::cow_spots;
import goggles::formats::zstd;
import goggles::formats::sarc;
import goggles::formats::byml;
import goggles::formats::msbt;
import goggles::formats::evfl_view;
import goggles::logic::logic;
import goggles::logic::progressive;
import goggles::core::progress;
import goggles::core::bytes;
import std::collections::list, std::collections::map, std::collections::set, std::math, std::sort;
import goggles::archipelago::archipelago_item;

// --------------------------------------------------------------------------------------------------------- faults

<* The game files could not be opened or read (the Progress failure message says why). Zig: error.GameFiles. *>
excuse GAME_FILES;
<* The name or folder is not in the table asked (Zig: a null result). *>
excuse NOT_LISTED;

<* "No text": what Zig's null string results are here. *>
const String NO_TEXT = {};

// ----------------------------------------------------------------------------------------------------- folders

<* Which age(s) of Link visit a place. *>
struct Ages
{
	bool child;
	bool adult;
}

fn bool Ages.only(self, bool child, bool adult) => self.child == child && self.adult == adult;

<* A dungeon stage folder and the age(s) Link visits it at. *>
struct Dungeon
{
	String name;
	Ages ages;
}

const Dungeon[13] DUNGEONS = {
	{ .name = "InsideTheDekuTree", .ages = { .child = true } },
	{ .name = "DodongoCavern", .ages = { .child = true } },
	{ .name = "InsideJabuJabuBelly", .ages = { .child = true } },
	{ .name = "BottomOfTheWell", .ages = { .child = true } },
	{ .name = "ForestTemple", .ages = { .adult = true } },
	{ .name = "FireTemple", .ages = { .adult = true } },
	{ .name = "WaterTemple", .ages = { .adult = true } },
	{ .name = "ShadowTemple", .ages = { .adult = true } },
	{ .name = "SpiritTemple", .ages = { .child = true, .adult = true } },
	{ .name = "IceCavern", .ages = { .adult = true } },
	{ .name = "GerudoTrainingGround", .ages = { .adult = true } },
	{ .name = "InsideGanonCastle", .ages = { .adult = true } },
	{ .name = "GanonCastle", .ages = { .adult = true } },
};

<* The ages of dungeon folder `folder`, or NOT_LISTED when it is no dungeon. Zig: dungeonAges. *>
fn Ages? dungeon_ages(String folder)
{
	foreach (dungeon : DUNGEONS)
	{
		if (dungeon.name == folder) return dungeon.ages;
	}
	return NOT_LISTED~;
}

<*
 The age of an overworld stage folder whose map files don't say it (no _Child / _Adult in their names), or
 NOT_LISTED. HyruleCastle holds only the child castle (child Zelda, Impa, Malon and Talon are in it); adult Link's
 castle grounds are the GanonCastle folder. Without this, its pots and Gold Skulltulas counted for adult Link too
 (0.8.8 logic audit, as OotrR's "Hyrule Castle Grounds" is child Link's). Zig: overworldFolderAges.
*>
fn Ages? overworld_folder_ages(String folder)
{
	if (folder == "HyruleCastle") return { .child = true };
	return NOT_LISTED~;
}

fn bool is_dungeon(String folder) => @ok(dungeon_ages(folder));

<*
 Stage spots that are never checks: nobody can collect what they would hold (OotrR remake_world.BROKEN_SOURCES, the
 ones that are kinds of ours).
 * Zora's Fountain: the two child pots in the hidden cave behind the silver boulders, which child Link can't lift.
 * Spirit Temple lobby: the four refill pots stacked on its pots. Only the plain pot appears; once it breaks the spot
   stays empty (seen in the game by OotrR's team).
*>
const ulong[6] UNREACHABLE_SPOTS = {
	14131098108744088630, 18012345028628492631,
	103563951645462556, 14639467075158265290,
	5871571106450718234, 16244368682301461195,
};

fn bool is_unreachable_spot(ulong hash)
{
	foreach (spot : UNREACHABLE_SPOTS)
	{
		if (spot == hash) return true;
	}
	return false;
}

<*
 One chest in the game that two map spots show (OotrR remake_world.SAME_CHESTS): the copy's actor gets the same item
 as the original's and the two are one location, so no placed item is lost to a spot that is the other's.
*>
struct SameChest
{
	String copy_folder;
	ulong copy_hash;
	String original_folder;
	ulong original_hash;
	<* who opens it (the Lost Woods ledge is adult Link's, reached from the magic bean platform) *>
	Ages ages;
}

const SameChest[1] SAME_CHESTS = {
	// the Lost Woods bean ledge chest, also placed in the Kokiri Forest map
	{ .copy_folder = "KokiriForest", .copy_hash = 4349272251343787229, .original_folder = "LostWood", .original_hash = 17479747339356189279, .ages = { .adult = true } },
	// (OotrR's other pair, the Kakariko windmill top chest before and after the village burns, is no location here:
	// its two copies stand at the same spot, so scan_stages leaves them out as stacked prize chests.)
};

const String[3] SKIP_FOLDERS @private = { "BancBasedResource", "DreamWorld", "SageRoom" };

const String[7] ITEM_PREFIXES @private = { "Item_", "Obj_", "TBox_", "Tbox_", "Weapon_", "Shop_", "Pouch_" };

<* Items that are never worth anything (rupees, refills, hearts, basic shields). Zig: junk. *>
const String[21] JUNK = {
	"Rupee_Green", "Rupee_Blue", "Rupee_Red", "Rupee_Purple", "Rupee_Gold",
	"Heart", "MagicJar_Small", "MagicJar_Large", "ArrowBundle_Small", "ArrowBundle_Medium",
	"ArrowBundle_Large", "DekuNutBundle", "DekuSeedBundle", "BombBundle_Small", "BombchuBundle_Small",
	"BombchuBundle_Medium", "BombchuBundle_Large", "DekuStickBundle_Small", "ScrubBusinessSeed", "Shield_Deku",
	"Shield_Hylian",
};

fn bool is_junk_name(String name) => equals_any(name, JUNK);

<* "TBox_Rupee_Red" / "Obj_Rupee_Red" -> "Rupee_Red"; "Item_Hookshot" -> "Hookshot". A view into `actor`. *>
fn String canon(String actor)
{
	String name = actor;
	foreach (prefix : ITEM_PREFIXES)
	{
		if (name.starts_with(prefix))
		{
			name = name[prefix.len..];
			break;
		}
	}
	if (name == "GerudoValley_Heart_Piece") return "Heart_Piece";
	return name;
}

// ----------------------------------------------------------------------------------------------- the item table

alias ItemIdMap = HashMap{String, ItemId};

<*
 Every item key the seed uses, interned to a small id. The logic's `Item` enum comes first (its values are ids), then
 every other key as it is first seen.
*>
struct ItemTable
{
	Allocator allocator;
	List{String} names;
	ItemIdMap ids;
}

<* An empty table with the logic's items, keys copied with `allocator` (`free` releases it; or pass an arena). *>
fn void ItemTable.init(&self, Allocator allocator)
{
	*self = { .allocator = allocator };
	self.names.init(allocator);
	self.ids.init(allocator);
	foreach (key : logic::ITEM_KEYS) self.intern(key);
}

fn void ItemTable.free(&self)
{
	foreach (name : self.names) alloc::free(self.allocator, name.ptr);
	self.names.free();
	self.ids.free();
}

<* The id of `key`, added when it is new (`key` is copied). *>
fn ItemId ItemTable.intern(&self, String key)
{
	if (try existing = self.ids.get(key)) return existing;
	// why: Zig's @intCast traps past the 16-bit id range; no game has that many item keys
	assert(self.names.len() <= 0xFFFF, "item table full");
	ItemId id = (ItemId)self.names.len();
	String copy = key.copy(self.allocator);
	self.names.push(copy);
	self.ids.set(copy, id);
	return id;
}

<* The id of `key`, or NOT_LISTED. *>
fn ItemId? ItemTable.lookup(&self, String key)
{
	ItemId? id = self.ids.get(key);
	if (catch id) return NOT_LISTED~;
	return id;
}

fn String ItemTable.name(&self, ItemId id) => self.names[id];

fn sz ItemTable.count(&self) => self.names.len();

<* True when item `id` is named `name`. *>
fn bool ItemTable.is(&self, ItemId id, String name) => self.name(id) == name;

fn bool ItemTable.is_junk(&self, ItemId id) => is_junk_name(self.name(id));

// ------------------------------------------------------------------------------------------------- locations

enum Kind : char
{
	CHEST,
	FREESTANDING,
	HEART_CONTAINER,
	GS,
	RUPEE,
	POT,
	EVENT,
	SHOP,
	FAIRY,
	<* a small rock Link can lift (Rock Shuffle) *>
	ROCK,
	<* a cuttable grass bush (Grass Patch Shuffle, 0.9.2: written in C3, not in the Zig reference); last, so the other
	   kinds keep their numbers *>
	GRASS,
	<* a tree Link rolls into to shake its item loose (Tree Shuffle, game/tree_spots) *>
	TREE,
	<* a cow that gives its item the first time Link plays Epona's Song to it (Cowsanity, game/cow_spots) *>
	COW,
}

<* The Zig tag names, which the stage spots are sorted by (lessMerged); "rock", "grass", "tree" and "cow" are the C3 rewrite's own (0.9.2). *>
const String[13] KIND_NAMES = { "chest", "freestanding", "heart_container", "gs", "rupee", "pot", "event", "shop", "fairy", "rock", "grass", "tree", "cow" };

fn String Kind.tag_name(self) => KIND_NAMES[self.ordinal];

enum Category : char
{
	CHEST,
	FREESTANDING,
	HEART_CONTAINER,
	GS,
	RUPEE,
	EVENT,
	SHOP,
	SONG,
	REWARD,
	NPC,
	FAIRY,
	HOUSE,
	QUEST,
	SCRUB,
	EGG,
	OCARINA,
	<* a breakable pot (Potsanity) *>
	POT,
	<* one of Dampé's gravedigging tour dig spots (Shuffle Dampe's Dig Spots) *>
	DIG,
	<* a small fairy of a fairy fountain (Shuffle Fountain Fairies; the Great Fairies' gifts are FAIRY) *>
	FOUNTAIN_FAIRY,
	<* a small rock Link can lift (Rock Shuffle) *>
	ROCK,
	<* a cuttable grass bush (Grass Patch Shuffle) *>
	GRASS,
	<* a tree Link rolls into (Tree Shuffle) *>
	TREE,
	<* a cow Link plays Epona's Song to (Cowsanity) *>
	COW,
}

const String[23] CATEGORY_NAMES = {
	"chest", "freestanding", "heart_container", "gs", "rupee", "event", "shop", "song", "reward", "npc", "fairy",
	"house", "quest", "scrub", "egg", "ocarina", "pot", "dig", "fountain_fairy", "rock", "grass", "tree", "cow",
};

fn String Category.tag_name(self) => CATEGORY_NAMES[self.ordinal];

<* An actor placement in a stage file. *>
struct StageRef
{
	String rel;
	ulong hash;
}

<* The file offset of an item parameter in an event flow. *>
struct EventRef
{
	String rel;
	sz offset;
	<* the item is handed over by a call of the game's hand-over flows (a sub-flow: GetInEvent, GetPouchContent...),
	   which creates the named actor in Link's hands; false for a silent add (AddOrRemovePouchContent) *>
	bool held_up;
	<* the node only shows the item window of an item handed over just before (EventTriggerSetForGetWindow, a
	   GetPouchContent<Display...> call): a progressive item there shows the highest tier the player now owns, not the
	   next one (generator/progressive_flows) *>
	bool shows_item_only;
}

<* A Business Scrub's Price parameter. *>
struct PriceRef
{
	String rel;
	sz offset;
	long price;
}

<*
 A chest's size, for Chest Size Matches Contents: the small chests (Obj_TBox_A_01, its _NoBake and the game's checking
 Obj_TBox_A_06) and the big ones (Obj_TBox_A_02 and its _NoBake). Every other chest (invisible chests, the shop and
 pedestal chests, the rare variants) keeps its look: NONE.
*>
enum ChestSize : char
{
	NONE,
	SMALL,
	BIG,
}

const String[3] CHEST_SIZE_NAMES = { "none", "small", "big" };

fn String ChestSize.tag_name(self) => CHEST_SIZE_NAMES[self.ordinal];

<*
 One item location. Zig's optional fields: `region`, `dungeon` and `shop` are null Strings when absent,
 `room` has `has_room`, `rule_key` has `has_rule_key`. A zeroed Location has Zig's defaults.
*>
struct Location
{
	<* stable ID (survives regeneration) *>
	String id;
	<* readable name for the spoiler log and the exclusion list *>
	String name;
	<* Banc folder (logic region), or null for events *>
	String region;
	<* dungeon folder, or null *>
	String dungeon;
	Kind kind;
	Category category;
	Ages ages;
	<* canonical item key (dungeon items get @Dungeon) *>
	ItemId vanilla;
	String vanilla_actor;
	<* the placement's own actor (its Gyaml), for the cows (Cowsanity): a cow gives its item by its actor's event; a
	   null String for every other location *>
	String stage_actor;
	StageRef[] stage_refs;
	EventRef[] event_refs;
	String presence;
	String get_event;
	bool conditional;
	<* a chest the game has a conditional version of (conditional_chest_actor), so it can give one item or another by
	   what the player owns: a progressive item's next tier, a refill only with its container *>
	bool can_check_owned;
	<* a chest's size (chest_size_of) when every copy of it is a small or a big chest; Chest Size Matches Contents
	   changes it by what it holds *>
	ChestSize chest_size;
	bool has_room;
	int128 room;
	<* a stage spot's position (its first copy's Translate; the child and adult copies of one spot share it), for the
	   logic's rules by place (fill.location_rule_for); zero for events and shops *>
	double[3] pos;
	<* explicit logic rule for events and special spots *>
	bool has_rule_key;
	Special rule_key;
	<* an upgrade-giving location that may still be shuffled *>
	bool upgrade_ok;
	PriceRef[] price_refs;
	<* shop shelves: the shop's name *>
	String shop;
	<* a fountain fairy whose placement has a save key of its own (GameDataList Bool64bitKey): the item put there can
	   be made to stay gone once taken (patches, the FAIRY case). False for the fairies that always come back
	   (Obj_Fairy_HidingHole_FairyFountain), which only hold what may come back (Plan.allowed). *>
	bool has_save_key;
}

fn bool Location.has_region(&self) => self.region.ptr != null;
fn bool Location.has_dungeon(&self) => self.dungeon.ptr != null;
fn bool Location.has_shop(&self) => self.shop.ptr != null;

// -------------------------------------------------------------------------------------------- event specs

struct NamedEvent
{
	String event;
	String actor;
	<* Zig `price: ?i64` *>
	bool has_price;
	long price;
}

<* A curated reward event (event_locations). `via` is a null String when absent; `events` empty when absent. *>
struct EventLocation
{
	String name;
	String[] flows;
	String vanilla;
	Category category;
	Special rule;
	bool upgrade_ok;
	String via;
	NamedEvent[] events;
	<*
	 The game's Bool save flags that are set once this gift was given (any one of them): the Checklist tab's Track save
	 marks the check done by them. Empty: the save can't tell (the check stays the player's to mark). Found in the
	 gift's event flows, next to its hand-over (a minigame's or NPC's own "done" flag, a Business Scrub's sold flag),
	 or the cutscene's own HavePlayedEvent.<flow> flag, which Skip Cutscenes also sets when it hands the item over
	 directly (generator/storyskip). Checked to exist in a Longshot save.
	*>
	String[] done_flags;
}

<* Zig: `events != null`. Every listed entry that names events names at least one, so "none" is an empty list. *>
fn bool EventLocation.has_named_events(&self) => self.events.len > 0;

<* The item parameters a gift event may hand its item over with. *>
const String[6] GIFT_ITEM_KEYS @private = { "ActorName", "ReveiveItem", "ReceiveItem", "TakenRewardActor", "DropActorName", "Actor" };

<* Sub-flows / actions that hand an item to the player (rando/world.py _GIFT_SUB). *>
fn bool is_gift_sub_flow(String name) @private
{
	const String[4] EXACT = { "Dm_SY_GetInEvent", "GetPouchContent", "GetInEvent_EggHatche", "Dm_SY_Get" };
	if (equals_any(name, EXACT)) return true;
	const String[4] ANYWHERE = { "HandOver_NpcToPlayer", "TakenReward", "GetInEvent", "MushiToriGame" };
	foreach (part : ANYWHERE)
	{
		if (name.contains(part)) return true;
	}
	return name.ends_with("DiggingHoleTour_Demo");
}

// ---------------------------------------------------------------------------------------------- stage kinds

<*
 The game's conditional chest for chest actor `chest_actor`, or a null String when it has none. Only Obj_TBox_A_06
 reads Drop__CheckActor (its own AI asks the pouch for it: owned -> Drop__DropActor_Substitute, else Drop__DropActor);
 every other chest ignores those fields and always gives Drop__DropActor (test report, PROGKOKIRI1: two Progressive
 Hookshots in Mido's plain chests gave two Hookshots). Obj_TBox_A_06 uses the small chest's model (Obj_TBox_A_01),
 so only the small chests have one; big and invisible chests have none (dump: Pack/Actor/Obj_TBox_A_06.pack).
*>
fn String conditional_chest_actor(String chest_actor)
{
	if (chest_actor == "Obj_TBox_A_01" || chest_actor == "Obj_TBox_A_06") return "Obj_TBox_A_06";
	if (chest_actor == "Obj_TBox_A_01_NoBake" || chest_actor == "Obj_TBox_A_06_NoBake") return "Obj_TBox_A_06_NoBake";
	return NO_TEXT;
}

fn ChestSize chest_size_of(String chest_actor)
{
	const String[4] SMALL_CHESTS = { "Obj_TBox_A_01", "Obj_TBox_A_01_NoBake", "Obj_TBox_A_06", "Obj_TBox_A_06_NoBake" };
	const String[2] BIG_CHESTS = { "Obj_TBox_A_02", "Obj_TBox_A_02_NoBake" };
	if (equals_any(chest_actor, SMALL_CHESTS)) return SMALL;
	if (equals_any(chest_actor, BIG_CHESTS)) return BIG;
	return NONE;
}

<*
 The plain chest of size `size` in the lighting of `chest_actor` (a _NoBake chest stays _NoBake), or a null String
 for a chest without sizes. A small chest that is already the game's checking chest keeps being it.
*>
fn String chest_of_size(String chest_actor, ChestSize size)
{
	ChestSize current = chest_size_of(chest_actor);
	if (current == NONE || size == NONE) return NO_TEXT;
	if (current == size) return chest_actor;
	bool no_bake = chest_actor.ends_with("_NoBake");
	switch (size)
	{
		case SMALL: return no_bake ? "Obj_TBox_A_01_NoBake" : "Obj_TBox_A_01";
		case BIG: return no_bake ? "Obj_TBox_A_02_NoBake" : "Obj_TBox_A_02";
		case NONE: return NO_TEXT;
	}
}

<*
 Can this chest give one item or another by what the player owns (a progressive item's next tier, a refill only with
 its container)? The small chests always (as the game's Obj_TBox_A_06); with Chest Size Matches Contents the big ones
 too, as the big chest the generator makes for it (pickups.big_tier_chest).
*>
fn bool chest_can_check_owned(Location* location, bool chest_size_matches)
{
	if (location.kind != Kind.CHEST) return false;
	return location.can_check_owned || (chest_size_matches && location.chest_size == BIG);
}

struct StageKind @private
{
	Kind kind;
	String label;
}

<* What kind of item location an actor is (rando/world.py STAGE_KINDS), or NOT_LISTED. *>
fn StageKind? stage_kind(String actor) @private
{
	if (actor.starts_with("Obj_TBox_GlassTruth")) return { .kind = CHEST, .label = "Invisible Chest" };
	if (actor.starts_with("Obj_TBox_A_06")) return { .kind = CHEST, .label = "Chest" };
	if (actor.starts_with("Obj_TBox_A_0") && actor.len > 12 && @ok(((String)"1235").index_of_char(actor[12])))
	{
		return { .kind = CHEST, .label = "Chest" };
	}
	if (actor == "Obj_Arrow_Fire" || actor == "Obj_Bottle_Letter") return { .kind = FREESTANDING, .label = "Freestanding" };
	if (actor == "Obj_Heart_Container") return { .kind = HEART_CONTAINER, .label = "Heart Container" };
	if (actor == "Obj_Heart_Piece" || actor == "Obj_GerudoValley_Heart_Piece") return { .kind = FREESTANDING, .label = "Freestanding Heart Piece" };
	if (actor == "Obj_Dungeon_SmallKey") return { .kind = FREESTANDING, .label = "Freestanding Small Key" };
	// green/blue/red/purple rupees lying in the world; each has its own save flag (Bool64bitKey), so an item placed
	// there is collected once. Silver rupees are puzzle pieces and stay vanilla.
	const String[4] RUPEES = { "Obj_Rupee_Green", "Obj_Rupee_Blue", "Obj_Rupee_Red", "Obj_Rupee_Purple" };
	if (equals_any(actor, RUPEES)) return { .kind = RUPEE, .label = "Freestanding Rupee" };
	if (actor == "Enemy_Skulltula_Gold") return { .kind = GS, .label = "Gold Skulltula" };
	if (is_breakable_pot(actor)) return { .kind = POT, .label = "Pot" };
	if (is_fountain_fairy(actor)) return { .kind = FAIRY, .label = "Fountain Fairy" };
	if (is_small_lift_rock(actor)) return { .kind = ROCK, .label = "Rock" };
	if (is_cuttable_grass(actor)) return { .kind = GRASS, .label = "Grass" };
	if (tree_spots::is_shuffled_tree(actor)) return { .kind = TREE, .label = "Tree" };
	if (cow_spots::is_shuffled_cow(actor)) return { .kind = COW, .label = "Cow" };
	return NOT_LISTED~;
}

<*
 The cuttable grass bushes that can hold an item (Grass Patch Shuffle). Checked in the dump (0.9.2): Obj_Plant_Grass_A_01
 (the plain bush: cut, burnt, blown up or lifted, it breaks and drops what its placement names) and Obj_Plant_Grass_A_03
 (the same bush with a bug in it: its ActorParam is A_01's with another AI and drop) stand in Kokiri Forest, the Lost
 Woods, Sacred Forest Meadow, Hyrule Field, Kakariko, Death Mountain Trail, Zora's River, the Deku Tree and the Bottom of
 the Well, each placement with a save key of its own (ResetTypeValue 88: the pots' supply reset). Left out: the
 _Respawn copies (no save key: the Deku Tree's and the Well's bushes that always grow back, and the boss-rush
 DreamWorld's), Obj_Plant_Grass_A_04 (the stump a bush leaves, linked from each bush) and the fields' foliage grass
 (Obj_Plant_DestructibleGrass_Base and the Land_*_Foliage patches: no placements of their own).
*>
fn bool is_cuttable_grass(String actor) => actor == "Obj_Plant_Grass_A_01" || actor == "Obj_Plant_Grass_A_03";

<*
 The small fairies of the fairy fountains (Shuffle Fountain Fairies). Checked in the dump: `Obj_Fairy` is placed only
 in the Desert Colossus oasis (7 per age's file) and the Graveyard's Shield grave fountain (8 per age's file), each
 with a save key of its own (ResetTypeValue 25: it comes back); `Obj_Fairy_HidingHole_FairyFountain` (an Obj_Fairy
 that always respawns and has no save key) fills the Hyrule Field, Sacred Forest Meadow and Zora's River grottos and
 the Inside Ganon's Castle fountain (8 each). Left out: the gossip stones' and the songs' fairies (Obj_FairySpirit),
 the butterflies that turn into fairies, and the bottled fairy on sale.
*>
fn bool is_fountain_fairy(String actor) => actor == "Obj_Fairy" || actor == "Obj_Fairy_HidingHole_FairyFountain";

<*
 The small rocks Link lifts and throws (Rock Shuffle; 0.9.2, written in C3: not in the Zig reference, OotrR or
 Clawshot). Checked in the dump: Obj_LiftRock_A_01 is the only one, placed 154 times in 11 overworld areas (Kokiri
 Forest, Hyrule Field, Zora's River, Gerudo Valley, Death Mountain Trail and Crater, Desert Colossus), each placement
 with a save key of its own (ResetTypeValue 88), and it drops its placement's Drop__DropActor / Drop__DropTable when
 broken, as a pot does. Left out: Obj_LiftRock_A_03, the same rock dropping a bug (13 placements: the logic counts on
 those bugs for the Gold Skulltulas in magic bean soil), Obj_LiftRock_A_02 (one rock that can't be lifted), the
 silver boulders (Obj_LiftRock_B_01, NoRespawn, Silver Gauntlets), the huge rocks (Obj_LiftRock_C_*) and the bomb
 flower rocks.
*>
fn bool is_small_lift_rock(String actor) => actor == "Obj_LiftRock_A_01";

<* The item a fountain fairy counts as in the item pool: what it does for Link (it fills his hearts). *>
const String FOUNTAIN_FAIRY_VANILLA = "Heart";

<*
 The game's breakable pots, Obj_Pot_A_01 to Obj_Pot_A_08 (Potsanity). Left out: the _Respawn copies (pots that come
 back at once, e.g. the bomb pots before bosses), the _Dream copies (the boss-rush DreamWorld), the Shadow Temple's
 skull pots and the Kakariko cooking pots, which aren't plain breakable pots.
*>
fn bool is_breakable_pot(String actor)
{
	const String PREFIX = "Obj_Pot_A_0";
	if (actor.len != PREFIX.len + 1 || !actor.starts_with(PREFIX)) return false;
	return actor[PREFIX.len] >= '1' && actor[PREFIX.len] <= '8';
}

<*
 A location's label; for an overworld pot its age's ("Child Pot", "Adult Pot"). Why: the child and adult stage files
 place the same pot apart (another hash, another drop key), so each age's pot is a check of its own.
*>
fn String pot_label(StageKind stage, String folder, Ages ages) @private
{
	if (is_dungeon(folder)) return stage.label;
	switch (stage.kind)
	{
		case POT:
			if (ages.only(true, false)) return "Child Pot";
			if (ages.only(false, true)) return "Adult Pot";
			return stage.label;
		// the same for rocks and fountain fairies: each age's stage file places them with hashes of their own
		case ROCK:
			if (ages.only(true, false)) return "Child Rock";
			if (ages.only(false, true)) return "Adult Rock";
			return stage.label;
		// the same for the bushes (Grass Patch Shuffle)
		case GRASS:
			if (ages.only(true, false)) return "Child Grass";
			if (ages.only(false, true)) return "Adult Grass";
			return stage.label;
		// the same: each age's stage file places the fountain's fairies with hashes of their own
		case FAIRY:
			if (ages.only(true, false)) return "Child Fountain Fairy";
			if (ages.only(false, true)) return "Adult Fountain Fairy";
			return stage.label;
		// and its trees
		case TREE:
			if (ages.only(true, false)) return "Child Tree";
			if (ages.only(false, true)) return "Adult Tree";
			return stage.label;
		// and its cows
		case COW:
			if (ages.only(true, false)) return "Child Cow";
			if (ages.only(false, true)) return "Adult Cow";
			return stage.label;
		default:
			return stage.label;
	}
}

struct ActorItem @private
{
	String actor;
	String item;
}

<*
 The item a pot drops in the unchanged game, from its placement's Drop__DropActor or Drop__DropTable (an actor name
 or a drop table name; "" when it has neither): the vanilla item of its check. A random drop table counts as its
 typical drop; a pot without one (most of them drop nothing or a few rupees from the pot's own table) as a Green
 Rupee. Only what goes into the item pool depends on this, all of it junk.
*>
fn String pot_vanilla_item(String drop_actor, String drop_table)
{
	const ActorItem[9] ACTOR_ITEMS = {
		{ "Obj_Rupee_Green", "Rupee_Green" }, { "Obj_Rupee_Blue", "Rupee_Blue" },
		{ "Obj_Rupee_Red", "Rupee_Red" }, { "Obj_Heart", "Heart" },
		{ "Obj_Fairy", "Heart" }, { "Obj_MagicJar_Small", "MagicJar_Small" },
		{ "Obj_Bomb", "BombBundle_Small" }, { "Obj_ArrowBundle_Small", "ArrowBundle_Small" },
		{ "Obj_DekuStick", "DekuStickBundle_Small" },
	};
	foreach (entry : ACTOR_ITEMS)
	{
		if (entry.actor == drop_actor) return entry.item;
	}
	// .actor here is the part of the table name
	const ActorItem[5] TABLE_ITEMS = {
		{ "Heart", "Heart" }, { "MagicJar", "MagicJar_Small" },
		{ "Bomb", "BombBundle_Small" }, { "DekuStick", "DekuStickBundle_Small" },
		{ "RangeWeapon", "ArrowBundle_Small" },
	};
	foreach (entry : TABLE_ITEMS)
	{
		if (drop_table.contains(entry.actor)) return entry.item;
	}
	return "Rupee_Green";
}

<* True when `text` is one of `options` (an array or slice of String; a macro, so constant arrays work). *>
macro bool equals_any(String text, options) @private
{
	foreach (option : options)
	{
		if (text == option) return true;
	}
	return false;
}

<* True when `text` starts with one of `prefixes` (an array or slice of String). *>
macro bool starts_with_any(String text, prefixes) @private
{
	foreach (prefix : prefixes)
	{
		if (text.starts_with(prefix)) return true;
	}
	return false;
}

<* The three Deku Tree scrub-drop rupees appear inside the beaten scrub's flower; an item there can't be picked up
   (0.4.2 report), so they stay vanilla. *>
const String SCRUB_DROP_FLAG @private = "Enemy_Scrub_Deku_ItemDrop";

<* The rule of a freestanding item with its own (Zig: specialRule; NOT_LISTED for the rest). *>
fn Special? special_rule(String actor) @private
{
	if (actor == "Obj_Arrow_Fire") return FIRE_ARROWS;
	if (actor == "Obj_Bottle_Letter") return RUTOS_LETTER;
	return NOT_LISTED~;
}

// --------------------------------------------------------------------------------------------------- shops
// Shops (OotrR's "items shuffled per shop"): every shelf placement (Shop_*, not masks, signs or swords) is a slot.
// A shuffled slot's placement gets a new Shop_Rando_<item> actor (pickups) instead of its shelf, so a shelf type sold
// in several shops can be shuffled in one only. Shops are told apart by where their shelves stand: the Market holds
// the bazaar, the potion shop and the Bombchu shop, Kakariko the bazaar and the potion shop.

const String[4] SHOP_EXCLUDED_PREFIXES @private = { "Shop_Mask_", "Shop_Board_", "Shop_Item_Base", "Shop_Sword_" };
const String[5] SHOP_FOLDERS @private = { "KokiriForest", "GoronCity", "ZoraDomain", "Market", "KakarikoVillage" };
<* metres: the shelves of one shop stand within this of each other *>
const double SHOP_RADIUS @private = 6.0;
<* what a shuffled shelf adds to the item pool *>
const String SHOP_SLOT_VANILLA = "Rupee_Blue";

fn Special shop_rule(String folder) @private
{
	if (folder == "KokiriForest") return SHOP_KOKIRI;
	if (folder == "GoronCity") return SHOP_GORON;
	if (folder == "ZoraDomain") return SHOP_ZORA;
	if (folder == "Market") return SHOP_MARKET;
	return SHOP_KAKARIKO;
}

fn String town_name(String folder) @private
{
	if (folder == "Market") return "Market";
	if (folder == "KakarikoVillage") return "Kakariko";
	return folder;
}

struct ShelfCondition
{
	String flag;
	bool negated;
}

<* One shop shelf placement (Zig `condition: ?ShelfCondition` is `has_condition` + `condition`). *>
struct Shelf
{
	String folder;
	String actor;
	String rel;
	ulong hash;
	int128 index;
	bool has_condition;
	ShelfCondition condition;
	double[3] pos;
}

// -------------------------------------------------------------------------------------------------- helpers

<* Python's round() of a float: to nearest, ties to even. *>
fn double round_half_even(double x)
{
	double rounded = math::round(x);
	if (math::abs(x - math::trunc(x)) == 0.5)
	{
		// a tie: take the even neighbour (Zig: @mod(lower, 2) == 0; exact for every whole double)
		double lower = math::floor(x);
		return math::floor(lower / 2) * 2 == lower ? lower : lower + 1;
	}
	return rounded;
}

fn double round2(double x) @private => round_half_even(x * 100) / 100;

fn double[3] translate_of(Dict* actor) @private
{
	double[3] position;
	Array*? list = actor.get_array("Translate");
	if (catch list) return position;
	foreach (index, value : list.items)
	{
		if (index >= 3) break;
		position[index] = value.as_float() ?? 0;
	}
	return position;
}

<* `first` + `second` in `buffer`, or NOT_LISTED when it doesn't fit (Zig's bufPrint into a 256-byte stack buffer). *>
fn String? join_in_buffer(char[] buffer, String first, String second) @private
{
	if (first.len + second.len > buffer.len) return NOT_LISTED~;
	buffer[:first.len] = first[..];
	buffer[first.len:second.len] = second[..];
	return (String)buffer[:first.len + second.len];
}

fn Category kind_category(Kind kind) @private
{
	switch (kind)
	{
		case CHEST: return Category.CHEST;
		case FREESTANDING: return Category.FREESTANDING;
		case HEART_CONTAINER: return Category.HEART_CONTAINER;
		case GS: return Category.GS;
		case RUPEE: return Category.RUPEE;
		case POT: return Category.POT;
		case FAIRY: return Category.FOUNTAIN_FAIRY;
		case ROCK: return Category.ROCK;
		case GRASS: return Category.GRASS;
		case TREE: return Category.TREE;
		case COW: return Category.COW;
		case EVENT: return Category.EVENT;
		case SHOP: return Category.SHOP;
	}
}

fn bool same_rounded_pos(double[3] first, double[3] second) @private
{
	for (sz axis = 0; axis < 3; axis++)
	{
		if (round_half_even(first[axis]) != round_half_even(second[axis])) return false;
	}
	return true;
}

fn double distance(double[3] first, double[3] second) @private
{
	double sum = 0;
	for (sz axis = 0; axis < 3; axis++) sum += (first[axis] - second[axis]) * (first[axis] - second[axis]);
	return math::sqrt(sum);
}

<* True when the file name's first age marker is "_Child" (Python's re.search(r"_(Adult|Child)") takes the first). *>
fn bool has_earlier_child(String file_name) @private
{
	sz? child = file_name.index_of("_Child");
	if (catch child) return false;
	sz? adult = file_name.index_of("_Adult");
	if (catch adult) return true;
	return child < adult;
}

<* Byte order, a prefix first (Zig std.mem.order). *>
fn int compare_bytes(String first, String second) @private
{
	sz shorter = min(first.len, second.len);
	for (sz index = 0; index < shorter; index++)
	{
		if (first[index] != second[index]) return first[index] < second[index] ? -1 : 1;
	}
	if (first.len == second.len) return 0;
	return first.len < second.len ? -1 : 1;
}

<* Zig: @errorName of a WorldError, for the text warning. *>
fn String zig_error_name(fault failure) @private
{
	if (failure == GAME_FILES) return "GameFiles";
	if (failure == bytes::INVALID_DATA) return "InvalidData";
	return "OutOfMemory";
}

// ----------------------------------------------------------------------------------------------- the world

<* Releases a save-data probe (generator/gamedata). *>
alias ProbeFreeFn = fn void(void* probe);

alias StringSet = HashSet{String};
alias TextMap = HashMap{String, String};

<* Which placement an actor is looked up for (Zig: World.Context). *>
enum ActorContext : char
{
	CHEST,
	EVENT,
	WORLD,
}

struct World
{
	<* owns every string, list and location of the world *>
	DynamicArenaAllocator arena;
	Allocator gpa;
	GameFiles* files;
	zstd::Context zs;
	ItemTable items;
	StringSet actor_packs;
	StringSet pouch_rows;
	TextMap item_text;
	TextMap region_text;
	List{Location} locations;
	<* shop slots that may be missing under a story condition the logic doesn't know (never shuffled) *>
	StringSet shop_conditional;
	List{Shelf} shelves;
	<* the fountain fairies scan_stages found, until append_fountain_fairies adds them after every other location *>
	List{Location} pending_fountain_fairies;
	<* the small rocks scan_stages found (Rock Shuffle), until append_rocks adds them after the fountain fairies *>
	List{Location} pending_rocks;
	<* the grass bushes scan_stages found, until append_grass_patches adds them after the fountain fairies *>
	List{Location} pending_grass_patches;
	<* the trees scan_stages found (Tree Shuffle), until append_trees adds them after the fountain fairies *>
	List{Location} pending_trees;
	<* the cows scan_stages found (Cowsanity), until append_cows adds them after the trees *>
	List{Location} pending_cows;
	<* save-data probes (generator/gamedata), filled on first use *>
	void* probe;
	ProbeFreeFn probe_deinit;
	<* The seed being made has Swimming Requires Bronze Scale on: its scale line has three tiers (Bronze, Silver,
	   Gold; progressive.lines). The generator sets it for every seed (the window keeps one World for all its seeds),
	   before anything asks progressive_lines. *>
	bool bronze_scale_line;
}

<* The Bronze Scale's name in the spoiler log, the hints and its item-get text. *>
const String BRONZE_SCALE_NAME = "Bronze Scale";
<* The Ladder of Climbing Requires the Ladder (logic::Item.LADDER): its name, and the actor generator/ladder makes. *>
const String LADDER_NAME = "Ladder";
const String LADDER_ACTOR = "Item_Ladder";
<*
 Ice Traps (settings ICE_TRAPS): the item key of a trap in the item pool, and its name. A trap is junk to the logic
 (fill Plan.is_junk); each placed copy looks like another item of the seed (fill Plan.ice_trap_looks), and freezes
 Link when he gets it (generator/ice_traps). Not in JUNK: a trap on a shop shelf is sold there, and the spoiler log
 names it.
*>
const String ICE_TRAP_KEY = "IceTrap";
const String ICE_TRAP_NAME = "Ice Trap";

fn bool is_ice_trap_key(String key) => key == ICE_TRAP_KEY;

<* The progressive lines of the seed being made (progressive.lines). *>
fn Chain[] World.progressive_lines(&self) => progressive::lines(self.bronze_scale_line);

<* The seed's line whose progressive item is `key`, or null. *>
fn Chain* World.chain_of_progressive_item(&self, String key)
	=> progressive::chain_of_progressive_item_in(self.progressive_lines(), key);

<* The seed's line that item `key` is a tier of, or null. *>
fn Chain* World.chain_of_tier_item(&self, String key) => progressive::chain_of_tier_item_in(self.progressive_lines(), key);

<* The seed's line whose ground pickup item is actor `actor`, or null. *>
fn Chain* World.chain_of_ground_pickup_item(&self, String actor)
	=> progressive::chain_of_ground_pickup_item_in(self.progressive_lines(), actor);

<* Size of the world arena's pages. *>
const sz WORLD_ARENA_PAGE_SIZE @private = 1024 * 1024;
<* Pages of the stage scan's per-file memory: the largest stage file and its tree fit in a few. *>
const sz STAGE_FILE_MEMORY_PAGE_SIZE @private = 4 * 1024 * 1024;

<*
 Opens the game and scans it. `progress` gets what is being scanned and, on failure, why. Release with `free`.
 Zig: World.init.
*>
fn World*? init(Allocator gpa, String game_path, Progress* progress)
{
	GameFiles*? files = gamefiles::open(gpa, game_path, progress);
	if (catch failure = files)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return GAME_FILES~;
	}
	defer catch files.free();

	World* self = alloc::new(gpa, World, { .gpa = gpa, .files = files });
	defer catch alloc::free(gpa, self);
	self.arena.init(gpa, WORLD_ARENA_PAGE_SIZE);
	defer catch self.arena.free();
	Allocator arena = &self.arena;
	self.items.init(arena);
	self.actor_packs.init(arena);
	self.pouch_rows.init(arena);
	self.item_text.init(arena);
	self.region_text.init(arena);
	self.locations.init(arena);
	self.shop_conditional.init(arena);
	self.shelves.init(arena);
	self.pending_fountain_fairies.init(arena);
	self.pending_rocks.init(arena);
	self.pending_grass_patches.init(arena);
	self.pending_trees.init(arena);
	self.pending_cows.init(arena);

	char[]? dictionary_pack = files.read(gpa, "Pack/ZsDic.pack.zs");
	if (catch dictionary_pack) return progress.fail(GAME_FILES, "Pack/ZsDic.pack.zs couldn't be read from %s.", files.path)~;
	defer alloc::free(gpa, dictionary_pack.ptr);
	if (catch failure = self.zs.init(gpa, dictionary_pack))
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return progress.fail(bytes::INVALID_DATA, "Pack/ZsDic.pack.zs is not as expected.")~;
	}
	defer catch self.zs.free();

	self.scan_actor_packs(progress)!;
	self.load_pouch(progress)!;
	self.load_text(progress);
	self.scan_stages(progress)!;
	self.scan_events(progress)!;
	self.add_dampe_dig_spots();
	self.scan_shops();
	self.intern_constants();
	self.append_fountain_fairies();
	self.append_rocks();
	self.append_grass_patches();
	self.append_trees();
	self.append_cows();

	// why: placements and patches find locations by id
	StringSet seen;
	seen.init(gpa);
	defer seen.free();
	foreach (&location : self.locations)
	{
		if (!seen.add(location.id)) return progress.fail(bytes::INVALID_DATA, "duplicate location id %s", location.id)~;
	}
	return self;
}

<* Releases the probe, the game files and everything the world holds, then the World itself. Zig: deinit. *>
fn void World.free(&self)
{
	if (self.probe_deinit) self.probe_deinit(self.probe);
	self.zs.free();
	self.files.free();
	Allocator gpa = self.gpa;
	self.arena.free();
	alloc::free(gpa, self);
}

<* The decompressed bytes of a .zs file and its dictionary name. Allocated with `allocator`. Zig: readZs. *>
fn zstd::Decompressed? World.read_zs(&self, Allocator allocator, String rel)
{
	char[]? raw = self.files.read(allocator, rel);
	if (catch failure = raw)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return GAME_FILES~;
	}
	defer alloc::free(allocator, raw.ptr);
	zstd::Decompressed? decompressed = self.zs.decompress(allocator, raw);
	if (catch failure = decompressed)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return bytes::INVALID_DATA~;
	}
	return decompressed;
}

<* "folder/name" of the first file in `folder` starting with `prefix`, allocated with `allocator`. *>
fn String? World.find(&self, Allocator allocator, String folder, String prefix)
{
	String? found = self.files.find(allocator, folder, prefix);
	if (catch failure = found)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return GAME_FILES~;
	}
	return found;
}

<* The English name of region folder `folder`, or the folder itself. *>
fn String World.region_name(&self, String folder) => self.region_text.get(folder) ?? folder;

const String[8] ITEM_NAME_PREFIXES = { "Item_", "Obj_", "Weapon_", "TBox_", "Shop_", "Armor_", "Armor_Adult_", "Armor_Child_" };

<*
 The English name of item key `key` ("Dungeon_SmallKey@ForestTemple" -> "Small Key (Forest Temple)"), allocated
 with `allocator`. Zig: itemName.
*>
fn String World.item_name(&self, Allocator allocator, String key)
{
	// the key rings and dungeon boss keys are made by the generator: the game has no name for them
	if (try key_item = logic::key_item_of(key))
	{
		return string::format(allocator, "%s (%s)", key_item.ring ? "Key Ring" : "Boss Key", logic::KEY_DUNGEONS[key_item.dungeon].name);
	}
	if (try map_item = logic::map_item_of(key))
	{
		return string::format(allocator, "%s (%s)", map_item.compass ? "Compass" : "Map", logic::MAP_DUNGEONS[map_item.dungeon].name);
	}
	// the Bronze Scale and the Ladder are the generator's too (generator/bronze_scale, generator/ladder)
	if (key == progressive::BRONZE_SCALE_KEY) return BRONZE_SCALE_NAME.copy(allocator);
	if (key == logic::Item.LADDER.key()) return LADDER_NAME.copy(allocator);
	if (key == ICE_TRAP_KEY) return ICE_TRAP_NAME.copy(allocator);
	// the Archipelago item standing in for another player's (archipelago/archipelago_item; Debug builds only)
	$if $feat(GOGGLES_ARCHIPELAGO):
		if (key == archipelago_item::ITEM_KEY) return archipelago_item::ITEM_NAME.copy(allocator);
	$endif
	// a progressive item is the generator's too: which tier it gives depends on what the player owns
	Chain* chain = self.chain_of_progressive_item(key);
	if (chain) return chain.display_name.copy(allocator);
	sz? at = key.index_of_char('@');
	String base = key;
	if (try at) base = key[:at];
	String text = NO_TEXT;
	char[256] buffer;
	foreach (prefix : ITEM_NAME_PREFIXES)
	{
		String? full = join_in_buffer(&buffer, prefix, base);
		if (catch full) continue;
		String? found = self.item_text.get(full);
		if (try found)
		{
			if (found.len > 0)
			{
				text = found;
				break;
			}
		}
	}
	String plain;
	if (text.ptr != null)
	{
		plain = text;
	}
	else
	{
		char[] spaced = (char[])base.copy(allocator);
		foreach (&character : spaced)
		{
			if (*character == '_') *character = ' ';
		}
		plain = (String)spaced;
	}
	if (try at) return string::format(allocator, "%s (%s)", plain, self.region_name(key[at + 1..]));
	// why a copy: Zig handed back the world's own text here, C3 always gives the caller its own string
	return text.ptr != null ? plain.copy(allocator) : plain;
}

fn String World.item_name_by_id(&self, Allocator allocator, ItemId id) => self.item_name(allocator, self.items.name(id));

fn bool World.actor_exists(&self, String name) => self.actor_packs.contains(name);

<* The actor prefixes actor_for tries, in order, per context (globals so they can be sliced). *>
String[5] chest_actor_prefixes @private = { "TBox_", "Item_", "Obj_", "Tbox_", "Weapon_" };
String[4] event_actor_prefixes @private = { "Item_", "Obj_", "Weapon_", "TBox_" };
String[4] world_actor_prefixes @private = { "Obj_", "Item_", "TBox_", "Weapon_" };

<* Items whose Item_ actor is equipment Link wears; a chest shows their Pouch_ actor instead (actor_for). *>
const String[2] EQUIPMENT_SHOWN_BY_POUCH_ACTOR @private = { "Ocarina_Fairy", "Ocarina_Time" };

<*
 The item key's base ("Ocarina_Time") when its Item_ actor is equipment Link wears, which can't be held up
 (EQUIPMENT_SHOWN_BY_POUCH_ACTOR); a null String for every other item. A view into `key`. Zig: World.wornEquipmentBase.
*>
fn String worn_equipment_base(String key)
{
	String base = key;
	if (try at = key.index_of_char('@')) base = key[:at];
	return equals_any(base, EQUIPMENT_SHOWN_BY_POUCH_ACTOR) ? base : NO_TEXT;
}

<*
 The actor to write for item `key` in a placement context ("Hookshot" -> "Item_Hookshot"), or a null String when the
 game has none. Allocated with `allocator`. Zig: actorFor.
*>
fn String World.actor_for(&self, Allocator allocator, String key, ActorContext context)
{
	// a key ring or dungeon boss key: the actor the generator makes for it (keyitems), in every context
	if (@ok(logic::key_item_of(key))) return string::format(allocator, "Item_%s", key);
	// a map or compass item of Maps & Compasses Anywhere: made by the generator too (generator/keyitems)
	if (@ok(logic::map_item_of(key))) return string::format(allocator, "Item_%s", key);
	// the Bronze Scale of Swimming Requires Bronze Scale: made by the generator too (generator/bronze_scale)
	if (key == progressive::BRONZE_SCALE_KEY) return progressive::BRONZE_SCALE_ACTOR.copy(allocator);
	// the Ladder of Climbing Requires the Ladder: made by the generator too (generator/ladder)
	if (key == logic::Item.LADDER.key()) return LADDER_ACTOR.copy(allocator);
	// the Archipelago item: made by the generator too (archipelago/archipelago_item; Debug builds only)
	$if $feat(GOGGLES_ARCHIPELAGO):
		if (key == archipelago_item::ITEM_KEY) return archipelago_item::ITEM_ACTOR.copy(allocator);
	$endif
	// a progressive item: its first tier's actor. Why: that is the model a gift shows and what a location that can't
	// branch would give; the hand-overs that branch pick each tier's own actor (generator/patches)
	Chain* chain = self.chain_of_progressive_item(key);
	if (chain) return self.actor_for(allocator, chain.tiers[0].key, context);
	String base = key;
	if (try at = key.index_of_char('@')) base = key[:at];
	char[256] buffer;
	// why: the Ocarinas' Item_ actors are the equipment Link wears (accessory, equipment death and blackboard, no
	// item-get animation set), so held up out of a chest they were invisible. Their Pouch_ actors are the shown item:
	// the same model with the item-get set, and named Item_Ocarina_* so the same item is given (dump:
	// Pack/Actor/Pouch_Ocarina_*.pack). Only chests: a shop shelf's sold flag is named after its actor.
	if (context == ActorContext.CHEST && equals_any(base, EQUIPMENT_SHOWN_BY_POUCH_ACTOR))
	{
		String pouch_actor = join_in_buffer(&buffer, "Pouch_", base) ?? base;
		if (self.actor_exists(pouch_actor)) return pouch_actor.copy(allocator);
	}
	String[] order;
	switch (context)
	{
		case ActorContext.CHEST: order = &chest_actor_prefixes;
		case ActorContext.EVENT: order = &event_actor_prefixes;
		case ActorContext.WORLD: order = &world_actor_prefixes;
	}
	// an actor with a PouchActorInfo row first (a real item), then any actor of that name
	foreach (prefix : order)
	{
		String? name = join_in_buffer(&buffer, prefix, base);
		if (catch name) continue;
		if (self.pouch_rows.contains(name) && self.actor_exists(name)) return name.copy(allocator);
	}
	foreach (prefix : order)
	{
		String? name = join_in_buffer(&buffer, prefix, base);
		if (catch name) continue;
		if (self.actor_exists(name)) return name.copy(allocator);
	}
	return NO_TEXT;
}

struct HandedOutAs @private
{
	String item;
	String given;
}

<*
 Items the randomizer hands out as another item than the one the logic and the spoiler log name: the Weird Egg as the
 Cucco that hatches from it. Why: the egg only hatches at one moment of the Hyrule Castle quest
 (Goto_HyruleCastle:Step03_01_Npc_Navi_StepStart runs :EggHatch, which swaps Item_WeirdEgg for Item_AlarmCucco), so
 an egg found after that moment never hatched (test report, seed FBRZU9NLY4: the egg at King Dodongo). Handing out
 the hatched Cucco straight away is what the egg would have become; Talon wakes up when the Cucco is used near him,
 whatever the quest's step. Malon's own egg, when her check isn't shuffled, is the game's and still hatches as usual.
*>
const HandedOutAs[1] HANDED_OUT_AS @private = {
	{ .item = "WeirdEgg", .given = "AlarmCucco" },
};

<*
 The actor the randomizer writes to hand item `id` out in a placement context: actor_for, but for an item of
 HANDED_OUT_AS, the actor of what it is given as. Only for writing patches: the fill and the logic go on using the item
 itself, so placements don't change. Zig: handedOutActorForId.
*>
fn String World.handed_out_actor_for_id(&self, Allocator allocator, ItemId id, ActorContext context)
{
	String key = self.items.name(id);
	if (handed_out_key(key) != key)
	{
		String given_actor = self.actor_for(allocator, handed_out_key(key), context);
		if (given_actor.ptr != null) return given_actor;
	}
	return self.actor_for(allocator, key, context);
}

<*
 The item key item `key` is handed out as (HANDED_OUT_AS): "WeirdEgg" -> "AlarmCucco", any other key itself. For the
 patches that look an actor up by key (a chest's shown actor) rather than by item id. Zig: World.handedOutKey.
*>
fn String handed_out_key(String key)
{
	foreach (entry : HANDED_OUT_AS)
	{
		if (entry.item == key) return entry.given;
	}
	return key;
}

<* The location with id `id`, or null. *>
fn Location* World.location(&self, String id)
{
	foreach (&location : self.locations)
	{
		if (location.id == id) return location;
	}
	return null;
}

// ------------------------------------------------------------------------------------------- scanning

fn void? World.scan_actor_packs(&self, Progress* progress) => @pool()
{
	Allocator arena = &self.arena;
	String[]? names = self.files.list_dir(tmem, "Pack/Actor");
	if (catch names) return progress.fail(GAME_FILES, "Pack/Actor couldn't be listed in %s.", self.files.path)~;
	foreach (name : names)
	{
		if (!name.ends_with(".pack.zs")) continue;
		String actor = name[:name.len - ".pack.zs".len];
		if (!self.actor_packs.contains(actor)) self.actor_packs.add(actor.copy(arena));
	}
}

fn void? World.load_pouch(&self, Progress* progress) => @pool()
{
	Allocator arena = &self.arena;
	const String PREFERRED = "RSDB/PouchActorInfo.Product.111.rstbl.byml.zs";
	String rel = PREFERRED;
	if (!self.files.exists(PREFERRED)) rel = self.find(tmem, "RSDB", "PouchActorInfo")!;
	zstd::Decompressed? decompressed = self.read_zs(tmem, rel);
	if (catch decompressed) return progress.fail(bytes::INVALID_DATA, "%s couldn't be read.", rel)~;
	byml::Document? document = byml::load(tmem, decompressed.data);
	if (catch document) return progress.fail(bytes::INVALID_DATA, "%s is not as expected.", rel)~;
	if (!document.has_root) return bytes::INVALID_DATA~;
	Array*? rows = document.root.as_array();
	if (catch rows) return bytes::INVALID_DATA~;
	foreach (row_value : rows.items)
	{
		Dict*? row = row_value.as_dict();
		if (catch row) continue;
		String? row_id = row.get_string("__RowId");
		if (catch row_id) continue;
		if (!self.pouch_rows.contains(row_id)) self.pouch_rows.add(row_id.copy(arena));
	}
}

<* English item and region names (cosmetic: a failure only logs a warning). *>
fn void World.load_text(&self, Progress* progress)
{
	if (catch failure = self.load_text_or_fail())
	{
		progress.log("warning: could not read English text (%s)", zig_error_name(failure));
	}
}

<* Zig std.ascii.isWhitespace. *>
fn bool is_ascii_whitespace(char character)
{
	switch (character)
	{
		case ' ':
		case '\t':
		case '\n':
		case '\r':
		case 0x0B:
		case 0x0C:
			return true;
		default:
			return false;
	}
}

fn void? World.load_text_or_fail(&self) => @pool()
{
	Allocator arena = &self.arena;
	String mals = self.find(tmem, "Mals", "USen")!;
	zstd::Decompressed decompressed = self.read_zs(tmem, mals)!;
	// (Zig kept the archive's bytes for the texts that pointed into them; msbt::parse copies its texts)
	char[] archive = decompressed.data;
	sarc::Entry pouch;
	bool? has_pouch = sarc::find_file(tmem, archive, "ActorMsg/PouchContent.msbt", &pouch);
	if (catch has_pouch) return bytes::INVALID_DATA~;
	if (!has_pouch) return bytes::INVALID_DATA~;
	msbt::PlainTexts? names = msbt::parse(tmem, pouch.data);
	if (catch names) return bytes::INVALID_DATA~;
	foreach (entry : names.iter())
	{
		String label = entry.key;
		if (!label.ends_with("_Name")) continue;
		// collapse runs of whitespace (names can hold line breaks)
		DString collapsed;
		collapsed.init(arena, entry.value.len + 1);
		bool space = false;
		foreach (character : entry.value)
		{
			if (is_ascii_whitespace(character))
			{
				if (!space) collapsed.append(' ');
				space = true;
			}
			else
			{
				collapsed.append(character);
				space = false;
			}
		}
		self.item_text.set(label[:label.len - "_Name".len], collapsed.str_view());
	}
	sarc::Entry location_message;
	bool? has_location_message = sarc::find_file(tmem, archive, "LocationMsg/Location.msbt", &location_message);
	if (catch has_location_message) return bytes::INVALID_DATA~;
	if (!has_location_message) return bytes::INVALID_DATA~;
	msbt::PlainTexts? region_text = msbt::parse(arena, location_message.data);
	if (catch region_text) return bytes::INVALID_DATA~;
	self.region_text = region_text;
}

<* A stage spot while scan_stages merges its copies. *>
struct Merged @private
{
	String region;
	ulong hash;
	Kind kind;
	String label;
	String actor;
	String vanilla_actor;
	Ages ages;
	List{StageRef} refs;
	String presence;
	String get_event;
	bool conditional;
	bool can_check_owned;
	ChestSize chest_size;
	double[3] pos;
	bool has_room;
	int128 room;
	bool skip;
	bool has_save_key;
}

alias MergedList @private = List{Merged*};

<* Zig lessMerged as a three-way comparison (a stable merge sort keeps equal spots in the order found). *>
fn bool less_merged(Merged* x, Merged* y) @private
{
	int region_order = compare_bytes(x.region, y.region);
	if (region_order != 0) return region_order < 0;
	int kind_order = compare_bytes(x.kind.tag_name(), y.kind.tag_name());
	if (kind_order != 0) return kind_order < 0;
	int128 x_room = x.has_room ? x.room : 0;
	int128 y_room = y.has_room ? y.room : 0;
	if (x_room != y_room) return x_room < y_room;
	for (sz axis = 0; axis < 3; axis++)
	{
		if (x.pos[axis] != y.pos[axis]) return x.pos[axis] < y.pos[axis];
	}
	return false;
}

fn int compare_merged(Merged* x, Merged* y) @private
{
	if (less_merged(x, y)) return -1;
	if (less_merged(y, x)) return 1;
	return 0;
}

alias SavedKeySet @private = HashSet{ulong};

<*
 Every per-object save key the game's save data has (GameDataList's Bool64bitKey rows): the objects whose state a
 save can keep. Allocated with `allocator` (not tmem).
*>
fn SavedKeySet? World.saved_object_keys(&self, Allocator allocator, Progress* progress) => @pool()
{
	SavedKeySet keys;
	keys.init(allocator);
	String rel = self.find(tmem, "GameData", "GameDataList")!;
	zstd::Decompressed? decompressed = self.read_zs(tmem, rel);
	if (catch decompressed) return progress.fail(bytes::INVALID_DATA, "%s couldn't be read.", rel)~;
	Dict*? root = byml::load_dict(tmem, decompressed.data);
	if (catch root) return progress.fail(bytes::INVALID_DATA, "%s is not as expected.", rel)~;
	Dict*? data = root.get_dict("Data");
	if (catch data) return progress.fail(bytes::INVALID_DATA, "%s has no Data.", rel)~;
	Array*? rows = data.get_array("Bool64bitKey");
	if (catch rows) return keys;
	foreach (row_value : rows.items)
	{
		Dict*? row = row_value.as_dict();
		if (catch row) continue;
		int128? key = row.get_int("Hash");
		if (catch key) continue;
		// Zig: @truncate(@as(u128, @bitCast(key)))
		keys.add((ulong)key);
	}
	return keys;
}

alias MergedByHash @private = HashMap{ulong, MergedList};

<* The stage spot of `folder` with actor hash `hash` scan_stages found, or null. *>
fn Merged* find_merged(MergedByHash* merged, String folder, ulong hash) @private
{
	MergedList*? list = merged.get_ref(hash);
	if (catch list) return null;
	foreach (spot : *list)
	{
		if (spot.region == folder) return spot;
	}
	return null;
}

<* What scan_stages keeps while it reads the stage files (Zig: its locals). *>
struct StageScan @private
{
	<* scan_stages' own arena (Zig: keep) *>
	Allocator keep;
	MergedByHash merged;
	MergedList all;
	<* the fountain fairies, kept apart so they go after every other location (append_fountain_fairies says why) *>
	MergedList fountain_fairies;
	<* the small rocks (Rock Shuffle), kept apart for the same reason (append_rocks) *>
	MergedList rocks;
	<* the grass bushes, kept apart the same way (append_grass_patches) *>
	MergedList grass_patches;
	<* the cows, kept apart so they go after the trees (append_cows) *>
	MergedList cows;
	<* the trees, kept apart so they go after the fountain fairies (append_trees) *>
	MergedList trees;
	SavedKeySet saved_object_keys;
	<*
	 One stage file's decompressed bytes and parsed tree, emptied after each file. Why one arena for every file: its
	 pages are reused, where fresh memory for each of the ~100 files (scratch memory or a new arena) took three times as
	 long as the parsing itself (~80 ms of the scan, now ~25 ms).
	*>
	DynamicArenaAllocator* stage_file_memory;
}

fn void? World.scan_stages(&self, Progress* progress)
{
	Allocator arena = &self.arena;
	DynamicArenaAllocator keep_arena;
	keep_arena.init(self.gpa, WORLD_ARENA_PAGE_SIZE);
	defer keep_arena.free();
	Allocator keep = &keep_arena;

	DynamicArenaAllocator stage_file_memory;
	stage_file_memory.init(self.gpa, STAGE_FILE_MEMORY_PAGE_SIZE);
	defer stage_file_memory.free();
	StageScan scan = { .keep = keep, .stage_file_memory = &stage_file_memory };
	scan.merged.init(keep);
	scan.all.init(keep);
	scan.fountain_fairies.init(keep);
	scan.rocks.init(keep);
	scan.grass_patches.init(keep);
	scan.trees.init(keep);
	scan.cows.init(keep);
	scan.saved_object_keys = self.saved_object_keys(keep, progress)!;

	String[]? banc = self.files.list_dir(keep, "Banc");
	if (catch banc) return progress.fail(GAME_FILES, "Banc couldn't be listed.")~;
	List{String} folders;
	folders.init(keep);
	foreach (folder : banc)
	{
		if (equals_any(folder, SKIP_FOLDERS)) continue;
		String sub = string::format(keep, "Banc/%s", folder);
		if (self.files.is_dir(sub)) folders.push(folder);
	}

	foreach (folder_index, folder : folders)
	{
		progress.log("Scanning stages: %s (%d/%d)", folder, folder_index + 1, folders.len());
		String sub = string::format(keep, "Banc/%s", folder);
		String[]? names = self.files.list_dir(keep, sub);
		if (catch names) return GAME_FILES~;
		String folder_copy = folder.copy(arena);
		// a stage with another version for adult Link (Kakariko, Zora's Domain: "_Adult_Alternative", loaded once a
		// later quest step changes the area): its adult pots each have their own placement in each version, and the
		// logic doesn't know which version is loaded, so neither version's adult pots are checks
		bool has_adult_alternative = false;
		foreach (file_name : names)
		{
			if (file_name.contains("_Adult_Alternative")) has_adult_alternative = true;
		}
		foreach (file_name : names)
		{
			if (!file_name.ends_with(".bcett.byml.zs") || file_name.starts_with("Demo_")) continue;
			self.scan_stage_file(&scan, folder, folder_copy, file_name, has_adult_alternative, progress)!;
		}
	}

	// one chest shown by two map spots: the copy's actors join the original's location
	foreach (pair : SAME_CHESTS)
	{
		Merged* copy = find_merged(&scan.merged, pair.copy_folder, pair.copy_hash);
		if (!copy) continue;
		Merged* original = find_merged(&scan.merged, pair.original_folder, pair.original_hash);
		if (!original) continue;
		original.refs.push_all(copy.refs.array_view());
		original.ages = pair.ages;
		copy.skip = true;
	}

	// stacked minigame prize chests (e.g. the Dampe race goal): keep only the non-junk members
	foreach (index, spot : scan.all)
	{
		if (spot.kind != Kind.CHEST) continue;
		bool stacked = false;
		foreach (other_index, other : scan.all)
		{
			if (index == other_index || other.kind != Kind.CHEST || spot.region != other.region) continue;
			if (same_rounded_pos(spot.pos, other.pos)) stacked = true;
		}
		if (stacked && is_junk_name(canon(spot.vanilla_actor))) spot.skip = true;
	}

	mergesort(scan.all.array_view(), &compare_merged, buffer_allocator: keep);
	HashMap{String, sz} counters;
	counters.init(keep);
	foreach (spot : scan.all)
	{
		if (spot.skip) continue;
		String dungeon = is_dungeon(spot.region) ? spot.region : NO_TEXT;
		String vanilla_name = canon(spot.vanilla_actor);
		String vanilla = vanilla_name;
		if (vanilla_name.starts_with("Dungeon_") && dungeon.ptr != null) vanilla = string::format(keep, "%s@%s", vanilla_name, dungeon);
		String name = self.next_stage_spot_name(&counters, spot);
		self.locations.push({
			.id = string::format(arena, "stage:%s:%d", spot.region, spot.hash),
			.name = name,
			.region = spot.region,
			.dungeon = dungeon,
			.kind = spot.kind,
			.category = kind_category(spot.kind),
			.ages = spot.ages,
			.vanilla = self.items.intern(vanilla),
			.vanilla_actor = spot.vanilla_actor,
			.stage_refs = spot.refs.array_view(),
			.presence = spot.presence,
			.get_event = spot.get_event,
			.conditional = spot.conditional,
			.can_check_owned = spot.can_check_owned,
			.chest_size = spot.chest_size,
			.has_room = spot.has_room,
			.room = spot.room,
			.pos = spot.pos,
			.has_rule_key = @ok(special_rule(spot.actor)),
			.rule_key = special_rule(spot.actor) ?? SONG_IMPA,
		});
	}

	// the fountain fairies: named the same way, added after every other location (append_fountain_fairies)
	mergesort(scan.fountain_fairies.array_view(), &compare_merged, buffer_allocator: keep);
	foreach (spot : scan.fountain_fairies)
	{
		String dungeon = is_dungeon(spot.region) ? spot.region : NO_TEXT;
		String name = self.next_stage_spot_name(&counters, spot);
		self.pending_fountain_fairies.push({
			.id = string::format(arena, "stage:%s:%d", spot.region, spot.hash),
			.name = name,
			.region = spot.region,
			.dungeon = dungeon,
			.kind = spot.kind,
			.category = kind_category(spot.kind),
			.ages = spot.ages,
			// the item id is given in append_fountain_fairies
			.vanilla = 0,
			.vanilla_actor = spot.vanilla_actor,
			.stage_refs = spot.refs.array_view(),
			.presence = spot.presence,
			.has_room = spot.has_room,
			.room = spot.room,
			.has_save_key = spot.has_save_key,
		});
	}

	// the small rocks (Rock Shuffle): named the same way, added after the fountain fairies (append_rocks)
	mergesort(scan.rocks.array_view(), &compare_merged, buffer_allocator: keep);
	foreach (spot : scan.rocks)
	{
		String name = self.next_stage_spot_name(&counters, spot);
		self.pending_rocks.push({
			.id = string::format(arena, "stage:%s:%d", spot.region, spot.hash),
			.name = name,
			.region = spot.region,
			.dungeon = is_dungeon(spot.region) ? spot.region : NO_TEXT,
			.kind = spot.kind,
			.category = kind_category(spot.kind),
			.ages = spot.ages,
			// the item id is given in append_rocks
			.vanilla = 0,
			.vanilla_actor = spot.vanilla_actor,
			.stage_refs = spot.refs.array_view(),
			.presence = spot.presence,
			.has_room = spot.has_room,
			.room = spot.room,
			.pos = spot.pos,
			.has_save_key = spot.has_save_key,
		});
	}
	// the grass bushes: named the same way, added after the fountain fairies (append_grass_patches)
	mergesort(scan.grass_patches.array_view(), &compare_merged, buffer_allocator: keep);
	foreach (spot : scan.grass_patches)
	{
		String dungeon = is_dungeon(spot.region) ? spot.region : NO_TEXT;
		self.pending_grass_patches.push({
			.id = string::format(arena, "stage:%s:%d", spot.region, spot.hash),
			.name = self.next_stage_spot_name(&counters, spot),
			.region = spot.region,
			.dungeon = dungeon,
			.kind = spot.kind,
			.category = kind_category(spot.kind),
			.ages = spot.ages,
			// the item id is given in append_grass_patches
			.vanilla = 0,
			.vanilla_actor = spot.vanilla_actor,
			.stage_refs = spot.refs.array_view(),
			.presence = spot.presence,
			.has_room = spot.has_room,
			.room = spot.room,
			.pos = spot.pos,
			.has_save_key = spot.has_save_key,
		});
	}
	// the trees: named the same way, added after the fountain fairies (append_trees)
	mergesort(scan.trees.array_view(), &compare_merged, buffer_allocator: keep);
	foreach (spot : scan.trees)
	{
		String name = self.next_stage_spot_name(&counters, spot);
		self.pending_trees.push({
			.id = string::format(arena, "stage:%s:%d", spot.region, spot.hash),
			.name = name,
			.region = spot.region,
			.dungeon = NO_TEXT,
			.kind = spot.kind,
			.category = kind_category(spot.kind),
			.ages = spot.ages,
			// the item id is given in append_trees
			.vanilla = 0,
			.vanilla_actor = spot.vanilla_actor,
			.stage_refs = spot.refs.array_view(),
			.presence = spot.presence,
			.has_room = spot.has_room,
			.room = spot.room,
			.pos = spot.pos,
		});
	}
	// the cows: named the same way, added after the trees (append_cows)
	mergesort(scan.cows.array_view(), &compare_merged, buffer_allocator: keep);
	foreach (spot : scan.cows)
	{
		String name = self.next_stage_spot_name(&counters, spot);
		self.pending_cows.push({
			.id = string::format(arena, "stage:%s:%d", spot.region, spot.hash),
			.name = name,
			.region = spot.region,
			.dungeon = NO_TEXT,
			.kind = spot.kind,
			.category = kind_category(spot.kind),
			.ages = spot.ages,
			// the item id is given in append_cows
			.vanilla = 0,
			.vanilla_actor = spot.vanilla_actor,
			.stage_actor = spot.actor,
			.stage_refs = spot.refs.array_view(),
			.presence = spot.presence,
			.pos = spot.pos,
		});
	}
}

<* "<region name> <label> <n>[ (room r)]": n counts the spots of one region and label in order. *>
fn String World.next_stage_spot_name(&self, HashMap{String, sz}* counters, Merged* spot) => @pool()
{
	String counter_key = string::tformat("%s|%s", spot.region, spot.label);
	sz count = (counters.get(counter_key) ?? 0) + 1;
	counters.set(counter_key, count);
	String room_text = spot.has_room ? string::tformat(" (room %d)", spot.room) : "";
	return string::format(&self.arena, "%s %s %d%s", self.region_name(spot.region), spot.label, count, room_text);
}

<* One stage file of scan_stages: its shop shelves and item spots. *>
fn void? World.scan_stage_file(&self, StageScan* scan, String folder, String folder_copy, String file_name,
	bool has_adult_alternative, Progress* progress) => @pool()
{
	Allocator arena = &self.arena;
	String rel = string::format(arena, "Banc/%s/%s", folder, file_name);

	Ages ages;
	Ages? folder_ages = dungeon_ages(folder);
	if (catch folder_ages) folder_ages = overworld_folder_ages(folder);
	if (try folder_ages)
	{
		ages = folder_ages;
	}
	else if (file_name.contains("_Adult") && !has_earlier_child(file_name))
	{
		ages.adult = true;
	}
	else if (file_name.contains("_Child"))
	{
		ages.child = true;
	}
	else
	{
		ages = { .child = true, .adult = true };
	}

	// the file and its tree are gone after this file (the strings kept below are copied to the world's arena)
	Allocator stage_file_memory = scan.stage_file_memory;
	defer scan.stage_file_memory.reset();
	zstd::Decompressed? decompressed = self.read_zs(stage_file_memory, rel);
	if (catch decompressed) return progress.fail(bytes::INVALID_DATA, "%s couldn't be read.", rel)~;
	Dict*? root = byml::load_dict(stage_file_memory, decompressed.data);
	if (catch root) return progress.fail(bytes::INVALID_DATA, "%s is not as expected.", rel)~;
	Array*? actors = root.get_array("Actors");
	if (catch actors) return;
	foreach (actor_value : actors.items)
	{
		Dict*? actor = actor_value.as_dict();
		if (catch actor) continue;
		String? gyaml = actor.get_string("Gyaml");
		if (catch gyaml) continue;
		ulong hash = (ulong)(actor.get_int("Hash") ?? 0);
		Dict* dynamic = actor.get_dict("Dynamic") ?? null;
		Dict* presence = actor.get_dict("Presence") ?? null;

		if (gyaml.starts_with("Shop_") && equals_any(folder, SHOP_FOLDERS) && !starts_with_any(gyaml, SHOP_EXCLUDED_PREFIXES))
		{
			Shelf shelf = {
				.folder = folder_copy,
				.actor = gyaml.copy(arena),
				.rel = rel,
				.hash = hash,
				.index = dynamic ? dynamic.get_int("ShopItemIndex") ?? 0 : 0,
				.pos = translate_of(actor),
			};
			if (presence)
			{
				shelf.has_condition = true;
				shelf.condition.flag = (presence.get_string("FlagName") ?? "").copy(arena);
				if (try negation = presence.get("IsNegation")) shelf.condition.negated = negation.is_truthy();
			}
			self.shelves.push(shelf);
		}

		StageKind? stage = stage_kind(gyaml);
		if (catch stage) continue;
		String flag_name = presence ? presence.get_string("FlagName") ?? "" : "";
		if (stage.kind == RUPEE && flag_name.starts_with(SCRUB_DROP_FLAG)) continue;

		// a pot is a check only when the save data keeps its own key: the pot holding an item comes back by it, or
		// the item lying in its place stays gone by it (generator/gamedata change_pot_key_resets); a rock (Rock Shuffle)
		// and a grass bush the same way, by their own keys, and for the same reason left out of the stages with an
		// adult version
		bool is_supply_object = stage.kind == POT || stage.kind == ROCK || stage.kind == GRASS;
		if (is_supply_object && !scan.saved_object_keys.contains(hash)) continue;
		if (is_unreachable_spot(hash)) continue;
		if (is_supply_object && has_adult_alternative && ages.adult) continue;
		if (stage.kind == TREE && !is_tree_check(dynamic, presence, has_adult_alternative && ages.adult)) continue;
		// a cow of adult Kakariko, as its pots (game/cow_spots)
		if (stage.kind == COW && has_adult_alternative && ages.adult) continue;

		String vanilla_actor;
		switch (stage.kind)
		{
			case CHEST:
				String drop = dynamic ? dynamic.get_string("Drop__DropActor") ?? "" : "";
				vanilla_actor = drop.len > 0 ? drop : "Obj_Rupee_Green";
			case GS:
				vanilla_actor = "Obj_Token_Gold";
			// the item key itself (canon leaves it as it is); a bush's drop names its bug (Animal_Insect) or nothing,
			// so it counts as a Green Rupee as most pots do
			case POT:
			case ROCK:
			case GRASS:
				vanilla_actor = pot_vanilla_item(
					dynamic ? dynamic.get_string("Drop__DropActor") ?? "" : "",
					dynamic ? dynamic.get_string("Drop__DropTable") ?? "" : "");
			case FAIRY:
				vanilla_actor = FOUNTAIN_FAIRY_VANILLA;
			// the item key itself, as a pot's: its placement's own drop, else its drop table's usual rupee
			case TREE:
				String tree_drop = dynamic ? dynamic.get_string("Drop__DropActor") ?? "" : "";
				vanilla_actor = tree_drop.len > 0 ? pot_vanilla_item(tree_drop, "") : tree_spots::TREE_VANILLA_ITEM;
			case COW:
				vanilla_actor = cow_spots::COW_VANILLA_ITEM;
			default:
				vanilla_actor = gyaml;
		}

		// one location per (folder, hash): the same placement in the child and adult files is one spot
		if (!scan.merged.has_key(hash))
		{
			MergedList empty;
			empty.init(scan.keep);
			scan.merged.set(hash, empty);
		}
		MergedList* slot = scan.merged.get_ref(hash)!!;
		Merged* spot = null;
		foreach (candidate : *slot)
		{
			if (candidate.region == folder_copy) spot = candidate;
		}
		if (!spot)
		{
			double[3] position = translate_of(actor);
			spot = alloc::new(scan.keep, Merged, {
				.region = folder_copy,
				.hash = hash,
				.kind = stage.kind,
				.label = pot_label(stage, folder, ages),
				.actor = gyaml.copy(arena),
				.vanilla_actor = vanilla_actor.copy(arena),
				.presence = flag_name.copy(arena),
				.get_event = (dynamic ? dynamic.get_string("GetEventName") ?? "" : "").copy(arena),
				.conditional = dynamic ? dynamic.contains("Drop__CheckActor") : false,
				.can_check_owned = stage.kind == CHEST && conditional_chest_actor(gyaml).ptr != null,
				.chest_size = stage.kind == CHEST ? chest_size_of(gyaml) : NONE,
				.pos = { round2(position[0]), round2(position[1]), round2(position[2]) },
				.has_room = dynamic != null && @ok(dynamic.get_int("DefaultDungeonRoomIndex")),
				.room = dynamic ? dynamic.get_int("DefaultDungeonRoomIndex") ?? 0 : 0,
				.has_save_key = scan.saved_object_keys.contains(hash),
			});
			spot.refs.init(arena);
			slot.push(spot);
			if (stage.kind == FAIRY)
			{
				scan.fountain_fairies.push(spot);
			}
			else if (stage.kind == ROCK)
			{
				scan.rocks.push(spot);
			}
			else if (stage.kind == GRASS)
			{
				scan.grass_patches.push(spot);
			}
			else if (stage.kind == TREE)
			{
				scan.trees.push(spot);
			}
			else if (stage.kind == COW)
			{
				scan.cows.push(spot);
			}
			else
			{
				scan.all.push(spot);
			}
		}
		spot.ages.child = spot.ages.child || ages.child;
		spot.ages.adult = spot.ages.adult || ages.adult;
		// every copy of the chest (child and adult files) must have a conditional version
		if (conditional_chest_actor(gyaml).ptr == null) spot.can_check_owned = false;
		if (spot.chest_size != chest_size_of(gyaml)) spot.chest_size = NONE;
		spot.refs.push({ .rel = rel, .hash = hash });
	}
}

<*
 Adds the fountain fairies scanned by scan_stages after every other location, with their vanilla item's id. Why last:
 the fill, the hints and the item ids follow the order of the locations and of the items first named by them, so a
 seed made with Shuffle Fountain Fairies off places every item as it did before the fairies were scanned (no new
 logic version for a setting that is off).
*>
fn void World.append_fountain_fairies(&self)
{
	ItemId vanilla = self.items.intern(FOUNTAIN_FAIRY_VANILLA);
	foreach (pending : self.pending_fountain_fairies)
	{
		Location fountain_fairy = pending;
		fountain_fairy.vanilla = vanilla;
		self.locations.push(fountain_fairy);
	}
	self.pending_fountain_fairies.clear();
}

<*
 Adds the small rocks scanned by scan_stages (Rock Shuffle) after the fountain fairies, with their vanilla item's id
 (what the rock drops: pot_vanilla_item). Why last: as append_fountain_fairies, so a seed made with Rock Shuffle off
 places every item as it did before the rocks were scanned.
*>
fn void World.append_rocks(&self)
{
	foreach (pending : self.pending_rocks)
	{
		Location rock = pending;
		rock.vanilla = self.items.intern(canon(rock.vanilla_actor));
		self.locations.push(rock);
	}
	self.pending_rocks.clear();
}

<*
 Adds the grass bushes scanned by scan_stages after the fountain fairies, with their vanilla item's id, for the same
 reason (append_fountain_fairies): a seed made with Grass Patch Shuffle off places every item as it did before the
 bushes were scanned.
*>
fn void World.append_grass_patches(&self)
{
	foreach (pending : self.pending_grass_patches)
	{
		Location grass_patch = pending;
		grass_patch.vanilla = self.items.intern(canon(grass_patch.vanilla_actor));
		self.locations.push(grass_patch);
	}
	self.pending_grass_patches.clear();
}

<*
 Adds the trees scanned by scan_stages after the fountain fairies, with their vanilla item's id. Why last: as for the
 fountain fairies (append_fountain_fairies), a seed made with Tree Shuffle off places every item as it did before the
 trees were scanned.
*>
fn void World.append_trees(&self)
{
	foreach (pending : self.pending_trees)
	{
		Location tree = pending;
		tree.vanilla = self.items.intern(tree.vanilla_actor);
		self.locations.push(tree);
	}
	self.pending_trees.clear();
}

<*
 Adds the cows scanned by scan_stages after the trees, with their vanilla item's id. Why last: as for the trees
 (append_trees), a seed made with Cowsanity off places every item as it did before the cows were scanned.
*>
fn void World.append_cows(&self)
{
	foreach (pending : self.pending_cows)
	{
		Location cow = pending;
		cow.vanilla = self.items.intern(cow.vanilla_actor);
		self.locations.push(cow);
	}
	self.pending_cows.clear();
}

<*
 Is a tree placement (one of game/tree_spots' trees) a check? Not when it drops nothing (its Drop__DropTable is None),
 when it only shows under a story condition of its own (a Presence: none in the game, but the generator's own green
 copy reads one), or when it is in an adult area with a second version (`in_adult_alternative_area`: the logic doesn't
 know which version is loaded, as for the pots).
*>
fn bool is_tree_check(Dict* dynamic, Dict* presence, bool in_adult_alternative_area) @private
{
	if (presence || in_adult_alternative_area) return false;
	if (!dynamic) return true;
	return (dynamic.get_string("Drop__DropTable") ?? "") != tree_spots::NO_DROP_TABLE;
}

alias EventViewCache @private = HashMap{String, View*};

fn void? World.scan_events(&self, Progress* progress) => @pool()
{
	Allocator arena = &self.arena;
	EventViewCache cache;
	cache.init(self.gpa);
	defer
	{
		foreach (view : cache.value_iter())
		{
			view.free();
			alloc::free(self.gpa, view);
		}
		cache.free();
	}
	List{NamedFound} found;
	found.init(self.gpa);
	defer found.free();
	List{GiftNode} nodes;
	nodes.init(self.gpa);
	defer nodes.free();
	const String[2] SUFFIXES = { "", ".110" };

	foreach (&spec : event_locations::event_locations)
	{
		progress.log("Scanning events: %s", spec.name);
		List{EventRef} refs;
		refs.init(arena);
		List{PriceRef} price_refs;
		price_refs.init(arena);
		foreach (flow : spec.flows)
		{
			foreach (suffix : SUFFIXES)
			{
				String rel = string::format(arena, "Event/EventFlow/%s%s.bfevfl.zs", flow, suffix);
				if (!self.files.exists(rel)) continue;
				View* view = cache.get(rel) ?? null;
				if (!view)
				{
					zstd::Decompressed? decompressed = self.read_zs(self.gpa, rel);
					if (catch decompressed) return progress.fail(bytes::INVALID_DATA, "%s couldn't be read.", rel)~;
					defer alloc::free(self.gpa, decompressed.data.ptr);
					view = alloc::new(self.gpa, View);
					if (catch view.init(self.gpa, decompressed.data))
					{
						alloc::free(self.gpa, view);
						return progress.fail(bytes::INVALID_DATA, "%s is not as expected.", rel)~;
					}
					cache.set(rel, view);
				}
				if (spec.has_named_events())
				{
					if (!named_gift_nodes(view, spec.events, &found))
					{
						// the .110 update may drop an event: only the base file counts
						if (suffix.len > 0) continue;
						refs.clear();
						price_refs.clear();
						break;
					}
					foreach (named : found)
					{
						refs.push({ .rel = rel, .offset = named.item_offset, .held_up = named.held_up, .shows_item_only = named.shows_item_only });
						if (named.has_price_offset) price_refs.push({ .rel = rel, .offset = named.price_offset, .price = named.price });
					}
					continue;
				}
				gift_nodes(view, spec.vanilla, spec.via, &nodes);
				foreach (node : nodes)
				{
					refs.push({ .rel = rel, .offset = node.offset, .held_up = node.held_up, .shows_item_only = node.shows_item_only });
				}
			}
		}
		if (refs.len() == 0)
		{
			progress.log("warning: event location '%s' not found; skipped", spec.name);
			continue;
		}
		self.locations.push({
			.id = string::format(arena, "event:%s", spec.name),
			.name = spec.name,
			.kind = EVENT,
			.category = spec.category,
			.vanilla = self.items.intern(canon(spec.vanilla)),
			.vanilla_actor = spec.vanilla,
			.event_refs = refs.array_view(),
			.has_rule_key = true,
			.rule_key = spec.rule,
			.upgrade_ok = spec.upgrade_ok,
			.price_refs = price_refs.array_view(),
		});
	}
}

<*
 Dampé's gravedigging tour's other dig spots (event_locations::dampe_dig_spots): checks with no item node of their own
 in a flow; the tour's flow edit hands their items over (generator/qol dampe_prize_at_shield_grave).
*>
fn void World.add_dampe_dig_spots(&self)
{
	Allocator arena = &self.arena;
	foreach (&spot : event_locations::dampe_dig_spots)
	{
		self.locations.push({
			.id = string::format(arena, "dig:%s", spot.soil),
			.name = spot.name,
			.kind = EVENT,
			.category = DIG,
			.ages = { .child = true },
			.vanilla = self.items.intern(event_locations::DAMPE_DIG_SPOT_VANILLA),
			.vanilla_actor = "Obj_Rupee_Blue",
			// the tour itself: child Link at the Graveyard at night, as for its Piece of Heart
			.has_rule_key = true,
			.rule_key = GRAVEYARD_CHILD,
		});
	}
}

struct NamedFound @private
{
	sz item_offset;
	bool held_up;
	bool shows_item_only;
	bool has_price_offset;
	sz price_offset;
	long price;
}

<*
 The item field offsets (and Price offsets) of the named events into `out` (emptied first); false when one is missing
 or doesn't hand over its expected item (Zig: null).
*>
fn bool named_gift_nodes(View* view, NamedEvent[] named, List{NamedFound}* out) @private
{
	out.clear();
	foreach (spec : named)
	{
		// the last event of that name (over every flowchart) wins, as a Python dict built in order did
		Event* event = null;
		foreach (&flowchart : view.flowcharts)
		{
			foreach (&candidate : flowchart.events)
			{
				if (candidate.name == spec.event) event = candidate;
			}
		}
		if (!event) return false;
		Params* parameters = event.params;
		if (!parameters) return false;
		sz found_key;
		sz hits = 0;
		foreach (key : GIFT_ITEM_KEYS)
		{
			if (parameters.is_string(key, spec.actor))
			{
				if (try offset = parameters.string_offset(key))
				{
					found_key = offset;
					hits++;
				}
			}
		}
		if (hits != 1) return false;
		NamedFound found = {
			.item_offset = found_key,
			.held_up = event.type == SUB_FLOW,
			.shows_item_only = shows_item_only(event),
		};
		if (spec.has_price)
		{
			long? actual = parameters.get_int("Price");
			if (catch actual) return false;
			sz? offset = parameters.int_offset("Price");
			if (catch offset) return false;
			if (actual != spec.price) return false;
			found.has_price_offset = true;
			found.price_offset = offset;
			found.price = spec.price;
		}
		out.push(found);
	}
	return true;
}

struct GiftNode @private
{
	sz offset;
	bool held_up;
	bool shows_item_only;
}

<* An event that only shows the item window of an item already handed over (EventRef.shows_item_only). *>
fn bool shows_item_only(Event* event) @private
{
	if (event.type == ACTION) return event.action == "EventTriggerSetForGetWindow";
	if (event.type == SUB_FLOW) return event.entry.starts_with("Display");
	return false;
}

<*
 The item field offsets of every gift node handing over `item` (only through sub-flow `via` when it isn't a null
 String) into `out` (emptied first).
*>
fn void gift_nodes(View* view, String item, String via, List{GiftNode}* out) @private
{
	out.clear();
	foreach (&flowchart : view.flowcharts)
	{
		foreach (&event : flowchart.events)
		{
			Params* parameters = event.params;
			if (!parameters) continue;
			foreach (key : GIFT_ITEM_KEYS)
			{
				if (!parameters.is_string(key, item)) continue;
				sz? offset = parameters.string_offset(key);
				if (catch offset) continue;
				bool ok = false;
				if (event.type == SUB_FLOW)
				{
					String flowchart_name = evfl_view::is_present(event.flowchart) ? event.flowchart : "";
					String entry_name = evfl_view::is_present(event.entry) ? event.entry : "";
					ok = is_gift_sub_flow(flowchart_name) || is_gift_sub_flow(entry_name);
					// "flowchart:entry" must contain `via`
					if (via.ptr != null && !string::tformat("%s:%s", flowchart_name, entry_name).contains(via)) ok = false;
				}
				else if (event.type == ACTION && via.ptr == null)
				{
					if (event.action == "EventTriggerAddOrRemovePouchContent")
					{
						ok = (parameters.get_int("Num") ?? 0) > 0;
					}
					else if (event.action == "EventTriggerSetForGetWindow")
					{
						ok = true;
					}
				}
				if (ok) out.push({ .offset = offset, .held_up = event.type == SUB_FLOW, .shows_item_only = shows_item_only(event) });
			}
		}
	}
}

struct Shop @private
{
	String folder;
	double[3] centre;
	List{Shelf*} members;
}

struct Slot @private
{
	int128 index;
	String actor;
	List{Shelf*} placed;
}

<* Zig lessSlot as a three-way comparison: by index, then by actor name. *>
fn int compare_slot(Slot* x, Slot* y) @private
{
	if (x.index != y.index) return x.index < y.index ? -1 : 1;
	return compare_bytes(x.actor, y.actor);
}

fn int compare_stage_ref(StageRef* x, StageRef* y) @private
{
	int order = compare_bytes(x.rel, y.rel);
	if (order != 0) return order;
	if (x.hash == y.hash) return 0;
	return x.hash < y.hash ? -1 : 1;
}

<* One location per shop shelf: its placements in the child and adult files are one slot. *>
fn void World.scan_shops(&self) => @pool()
{
	Allocator arena = &self.arena;
	List{Shop} shops;
	shops.tinit();
	foreach (&shelf : self.shelves)
	{
		bool placed = false;
		foreach (&shop : shops)
		{
			if (shop.folder == shelf.folder && distance(shop.centre, shelf.pos) <= SHOP_RADIUS)
			{
				shop.members.push(shelf);
				placed = true;
				break;
			}
		}
		if (!placed)
		{
			Shop shop = { .folder = shelf.folder, .centre = shelf.pos };
			shop.members.tinit();
			shop.members.push(shelf);
			shops.push(shop);
		}
	}

	foreach (&shop : shops)
	{
		String name = shop_name(arena, shop.folder, shop.members.array_view());
		List{Slot} slots;
		slots.tinit();
		foreach (member : shop.members)
		{
			bool found = false;
			foreach (&slot : slots)
			{
				if (slot.index == member.index && slot.actor == member.actor)
				{
					slot.placed.push(member);
					found = true;
					break;
				}
			}
			if (!found)
			{
				Slot slot = { .index = member.index, .actor = member.actor };
				slot.placed.tinit();
				slot.placed.push(member);
				slots.push(slot);
			}
		}
		mergesort(slots.array_view(), &compare_slot, buffer_allocator: tmem);

		DString compact;
		compact.tinit(name.len);
		foreach (character : name)
		{
			if (character != ' ') compact.append(character);
		}
		foreach (&slot : slots)
		{
			String location_id = string::format(arena, "shop:%s:%s:%d", compact.str_view(), slot.actor, slot.index);
			// a slot that may be missing under a story condition: never shuffled. A file holding one copy for a
			// condition and one for its negation (the Kokiri Shop before / after the Deku Tree) is always there.
			if (slot_is_conditional(slot.placed.array_view())) self.shop_conditional.add(location_id);

			List{StageRef} refs;
			refs.init(arena);
			foreach (member : slot.placed)
			{
				bool duplicate = false;
				foreach (ref : refs)
				{
					if (ref.rel == member.rel && ref.hash == member.hash) duplicate = true;
				}
				if (!duplicate) refs.push({ .rel = member.rel, .hash = member.hash });
			}
			mergesort(refs.array_view(), &compare_stage_ref, buffer_allocator: tmem);
			self.locations.push({
				.id = location_id,
				.name = string::format(arena, "%s Item %d", name, slot.index + 1),
				.region = shop.folder,
				.kind = SHOP,
				.category = Category.SHOP,
				.vanilla = self.items.intern(SHOP_SLOT_VANILLA),
				.vanilla_actor = slot.actor,
				.has_rule_key = true,
				.rule_key = shop_rule(shop.folder),
				.stage_refs = refs.array_view(),
				.shop = name,
			});
		}
	}
}

<* Items the generator uses that may not be any location's vanilla item. *>
fn void World.intern_constants(&self)
{
	const String[15] CONSTANTS = {
		"Bottle", "Rupee_Red", "Rupee_Blue", "Rupee_Purple", "Rupee_Gold",
		"Wallet_Medium", "Ocarina_Fairy", "Token_Gold", "BombchuBundle_Medium", "ArrowBundle_Large",
		"DekuNutBundle", "Heart_Piece", "Heart_Container", "Shield_Deku", "Shield_Hylian",
	};
	foreach (constant : CONSTANTS) self.items.intern(constant);
}

fn bool slot_is_conditional(Shelf*[] placed) @private
{
	// per file: the set of conditions its copies have (no condition = always there)
	foreach (index, shelf : placed)
	{
		// first copy of this file only
		bool first = true;
		foreach (previous : placed[:index])
		{
			if (previous.rel == shelf.rel) first = false;
		}
		if (!first) continue;
		bool unconditional = false;
		bool complemented = false;
		foreach (copy : placed)
		{
			if (copy.rel != shelf.rel) continue;
			if (!copy.has_condition)
			{
				unconditional = true;
				continue;
			}
			foreach (other : placed)
			{
				if (other.rel != shelf.rel || !other.has_condition) continue;
				if (copy.condition.flag == other.condition.flag && copy.condition.negated != other.condition.negated) complemented = true;
			}
		}
		if (!unconditional && !complemented) return true;
	}
	return false;
}

fn String shop_name(Allocator allocator, String folder, Shelf*[] members) @private
{
	if (folder == "KokiriForest") return "Kokiri Shop";
	if (folder == "GoronCity") return "Goron Shop";
	if (folder == "ZoraDomain") return "Zora Shop";
	bool bombchu = false;
	bool potion = false;
	bool shield = false;
	foreach (member : members)
	{
		if (member.actor.starts_with("Shop_BombchuBundle")) bombchu = true;
		if (member.actor.starts_with("Shop_Bottle_RedPotion")) potion = true;
		if (member.actor.contains("Shield")) shield = true;
	}
	if (bombchu) return "Bombchu Shop";
	if (potion && !shield) return string::format(allocator, "%s Potion Shop", town_name(folder));
	return string::format(allocator, "%s Bazaar", town_name(folder));
}
