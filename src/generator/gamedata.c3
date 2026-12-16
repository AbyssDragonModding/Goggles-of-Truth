// Edits to the default save data (GameData/GameDataList), applied when a new file is started. Translated from
// src/generator/gamedata.zig (frozen Zig reference 0.8.9).
//
// GameData entries are keyed by MurmurHash3 (seed 0) of the flag name, e.g.
// "KokiriForest_Npc_Kokiri_007_Child_Blocker_00". Plain Bool/Int defaults are changed directly; computed BoolExp
// flags are formulas over other flags ([opcode, hash] lists in reverse Polish order).
//
// Every file this module emits, and every warning and failure message, are Zig's byte for byte
// (test/generator/gamedata_test.c3).
module goggles::generator::gamedata;
import goggles::formats::byml, goggles::formats::zstd;
import goggles::game::world, goggles::game::event_locations;
import goggles::logic::logic;
import goggles::settings::settings, goggles::settings::table;
import goggles::generator::patchset, goggles::generator::great_fairy_rewards, goggles::generator::hardcore;
import goggles::core::progress, goggles::core::hash, goggles::core::bytes;
import std::collections::list, std::collections::map, std::math;

<* The save data has no flag of that name (or not of the kind asked for). Zig: null. *>
excuse NO_SUCH_FLAG;

// ------------------------------------------------------------------------------------------- opening flags

<* Kokiri boy at the forest exit *>
const String FOREST_EXIT = "KokiriForest_Npc_Kokiri_007_Child_Blocker_00";
<* Mido in front of the Deku Tree *>
const String FOREST_MIDO = "KokiriForest_Npc_Kokiri_Mido_Child_Blocker";
<* King Zora reads Ruto's letter and moves *>
const String[3] ZORA_OPEN = { "HavePlayedEvent.Dm_Zora_0010", "Get_StoneOfWater_ReadRutoLetter", "Get_StoneOfWater_TalkedZoraAboutRutoLetter" };
<*
 King Zora's position and talk follow the Zora quest, not those flags: his pack reads
 Get_StoneOfWater_IsAfter_Step06_Exp, and showing him the letter moves the quest to Step07 before Dm_Zora_0010.
*>
const String ZORA_OPEN_QUEST_EXP = "Get_StoneOfWater_IsAfter_Step06_Exp";
const String ZORA_OPEN_QUEST_STEP = "Step07";
<*
 Door of Time: Open (door) opens the door from quest step Ready on. A new save starts the quest at NotReady, so the
 door stayed shut for a player who went straight to the Temple of Time (0.5.0 test seed 5).
*>
const String DOOR_QUEST_ENUM = "Step_DoorOfTime";
const String DOOR_QUEST_STEP = "Ready";
<*
 The door's own saved flag, set when the Song of Time opens it (DoorOfTime Event53); the door's logic module opens it
 for this flag OR the quest step (Logic/Market_Common_f252: OperateORFixInputTrue). The quest step alone didn't do: the
 DoorOfTime quest only runs once Goto_HyruleCastle is complete (RSDB Challenge DependFlagName), so with Zelda not met
 yet the door stayed shut (0.8.3 test report: "check Zelda, this will allow the door to open"). The adult start
 already set it.
*>
const String DOOR_OPENED_FLAG = "Market_Child_TimeTempleDoor_Opened";
<* The Kakariko gate soldier sets this when shown Zelda's Letter. *>
const String DMT_GATE_OPEN = "Npc_Hylia_Soldier_003_GateOpen";
<*
 Skip Epona Race: a horse is yours when its actor is in OwnedHorseList.ActorName (entry 0, as Ingo's race leaves it).
 The game reads the list when a save loads, so the new save starts with it.
*>
const String EPONA_OWNED_LIST = "OwnedHorseList.ActorName";
const String EPONA_ACTOR = "Animal_Epona_Adult";

<* A challenge (quest), by the computed flag that reads its Enum, and the step to start it at. *>
struct QuestStep
{
	String exp;
	String step;
}

<* Skip Child Zelda: quest progress is an Enum per challenge (found through a computed flag that reads it). *>
const QuestStep[3] SKIP_ZELDA_QUESTS = {
	{ .exp = "Goto_HyruleCastle_IsCompleted_Exp", .step = "Complete" },
	{ .exp = "DoorOfTime_IsAfter_Step02_Exp", .step = "Step02" },
	{ .exp = "Get_StoneOfFire_IsCompleted_Exp", .step = "KakarikoVillageNpc" },
};
<* ...and the quest's scenes count as already seen, so none of them (or the step it would set) plays later. *>
const String[14] SKIP_ZELDA_PLAYED = {
	"Goto_HyruleCastle_EntryMarket", "HyruleCastle_Goto_HyruleCastle_MeetZelda", "Dm_HrlField_0000", "Dm_HrlField_0005",
	"Dm_HrlField_0010", "Dm_HrlCastle_0005", "Dm_HrlCastle_0020", "Dm_HrlCastle_0030",
	"Dm_HrlCastle_0035", "Dm_HrlCastle_0045", "Dm_HrlCastle_0050", "Dm_HrlCastle_0060",
	"Dm_MelodyGet_Zelda", "Dm_HrlField_0020",
};
<*
 What Kaepora's flow sets on the way: the quest menu opens, the field entrance counts as reached, and the amiibo pouch
 entry is handed out.
*>
const String[2] SKIP_ZELDA_FLAGS = { "UI_IsFinishChallengeMenuOpenEvent", "HyruleField_ArriveEntrance" };
const String[1] SKIP_ZELDA_ITEMS = { "Pouch_Amiibo" };
<* Skip Kaepora Gaebora: his forced first talks, each started only while HavePlayedEvent.<scene> is False. *>
const String[11] KAEPORA_SCENES = {
	"Dm_LostWood_0000", "Dm_LostWood_0010", "Dm_HrlField_0000", "Dm_HrlField_0005", "Dm_HrlField_0010", "Dm_HrlField_0030",
	"Dm_HrlField_0040", "Dm_HrlField_0050", "Dm_HrlCastle_0000", "Dm_ZoraRiver_0000", "Dm_ZoraRiver_0005",
};
<* His first talk also moves Goto_HyruleCastle to Step02; the Market's entry event only fires at exactly that step. *>
const QuestStep KAEPORA_QUEST = { .exp = "Goto_HyruleCastle_IsCompleted_Exp", .step = "Step02" };
<*
 Skip Saria's opening scene: her wake-up and walk count as seen, the door and talk flags she sets are on, and the area
 banner's visit flag is on so the pause map still works.
*>
const String[6] SARIA_INTRO = {
	"HavePlayedEvent.Dm_Kokiri_0045", "HavePlayedEvent.Dm_Kokiri_0050", "HavePlayedEvent.Dm_Kokiri_0060",
	"KokiriForest_LinkHouseDoor_Open", "HaveTalked.Npc_Kokiri_Saria_Child", "IsVisitLocation.KokiriForest",
};
<* Skip the Great Deku Tree's Talk with Mido gone (Open Forest): the state his arrival talk leaves. *>
const String[2] DEKU_TREE_TALK_FLAGS = { "HavePlayedEvent.Dm_Kokiri_0070", "KokiriForest_Meet_DekuTree_OpenDekuTreeMouth" };

<* An Enum flag and the value to start it at. *>
struct EnumStep
{
	String name;
	String value;
}

const EnumStep[2] DEKU_TREE_TALK_STEPS = {
	{ .name = "Step_Meet_DekuTree", .value = "Complete" },
	{ .name = "Step_Get_StoneOfForest", .value = "GoInside" },
};

<*
 Skip Mask Shop Quest: the Happy Mask Shop's quest (Step_SubEvent_MaskSalesman: Ready, UntilRentMaskOfKeaton, Step01
 ... Step08, Complete) is complete. The shop owner's flow (Npc_Hylia_023_Shop_Child) only sets Complete after the
 Bunny Hood is paid for, so Complete means all four masks were sold and paid for. Every shelf spot
 (HappyMaskShop_HasMask_<mask>) reads "past a step" (Complete is past all of them) and the mask not being in the pouch
 (PouchData.Armor_Child_Mask_<mask>.StockNum == 0), so a new save with no mask in hand sees every mask; the Keaton
 Mask's spot reads the Kakariko gate instead (Npc_Hylia_Soldier_003_GateOpen), as in vanilla.
*>
const String MASK_QUEST_ENUM = "Step_SubEvent_MaskSalesman";
const String MASK_QUEST_COMPLETE_STEP = "Complete";
<*
 What the quest leaves behind besides its step:
 - HappyMaskShop_FirstTimeTalk: the shop's first talk is over. Not set, the first talk would move the quest to
   UntilRentMaskOfKeaton again (its step change only skips a completed quest, but the talk would still play).
 - IsAfterSell_Mask_Bunny: the running man bought the Bunny Hood (Sell_MaskOfBunny); child and adult running man talk
   as after the sale.
 The other sale flags are reset to their defaults by the sales themselves (the sellers' FirstTalk flags) or are
 scene-only (NPC_SkullKid_Delete), and the payment talks are dialogue-only, so they stay as a new save has them. The
 Skull Kid's Piece of Heart (Saria's Song) doesn't read the quest, so it stays a check.
*>
const String[2] MASK_QUEST_DONE_FLAGS = { "HappyMaskShop_FirstTimeTalk", "IsAfterSell_Mask_Bunny" };

const String POUCH_STRUCT = "PouchData";

<* Dungeon map / compass ownership: DungeonInfo.<dungeon>.IsGetMap / .IsGetCompass *>
const String[10] MAP_DUNGEONS = {
	"InsideTheDekuTree", "DodongoCavern", "InsideJabuJabuBelly", "ForestTemple", "FireTemple",
	"WaterTemple", "ShadowTemple", "SpiritTemple", "BottomOfTheWell", "IceCavern",
};

<*
 Saria's Song: the meadow trigger normally checks DoorOfTime_IsAfter_Step01_Exp (met Zelda). A new computed flag "owns
 an ocarina" replaces that check (qol.patch_saria_song).
*>
const String SARIA_GATE_OLD = "DoorOfTime_IsAfter_Step01_Exp";
const String SARIA_GATE_NEW = "Rando_HasOcarina_Exp";
const String[2] OCARINA_FLAGS = { "IsGet.Item_Ocarina_Fairy", "IsGet.Item_Ocarina_Time" };

<*
 Adult Rolling Goron (qol.patch_rolling_goron_schedule): the Fire quest's own "past StopDaruniaJr" check, a new "past
 TalkDaruniaJr" check made the same way, and "he still owes his Goron Tunic although the quest has moved past him" =
 he exists AND NOT his talk finished AND past TalkDaruniaJr. "Talk finished" is SageOfFire_Step02_DoorOpen, set right
 after the tunic (SageOfFire:Step02_DoorOpen, Darunia's statue moves). Not his "first talk" flag
 (SageOfFire_Step02_DaruniaJr_FirstTalked): the first talk's "he keeps crying" answer sets it without the tunic, and
 with it the stop-and-talk was gone for good (0.8.6 test seed FIX086GORON, second try).
*>
const String FIRE_QUEST_PAST_STOP_EXP = "SageOfFire_IsAfter_StopDaruniaJr_Exp";
const String FIRE_QUEST_PAST_TALK_EXP = "Rando_SageOfFire_IsAfter_TalkDaruniaJr_Exp";
const String ROLLING_GORON_PENDING_EXP = "Rando_RollingGoron_StopPending_Exp";
const String ROLLING_GORON_EXISTS @private = "SageOfFire_GenerateDaruniaJr";
const String ROLLING_GORON_TALK_FINISHED @private = "SageOfFire_Step02_DoorOpen";
const String FIRE_QUEST_STOP_STEP @private = "StopDaruniaJr";
const String FIRE_QUEST_TALK_STEP @private = "TalkDaruniaJr";

<*
 First-arrival intro scenes whose arrival entry does nothing else (no quest step, flag or sub-flow): their "played"
 flag only feeds the entrance check. (The others are skipped inside their arrival flow: storyskip.)
*>
const String[13] AREA_INTROS = {
	"Dm_LakeHrl_0000", "Dm_ZoraFountain_0000", "Dm_GanonCastle_0000", "Dm_LostWood_0010", "Dm_Kakariko_0000",
	"Dm_Graveyard_0000", "Dm_HrlCastle_0000", "Dm_Gerudo_0000", "Dm_GerudoValley_0000", "Goto_ZoraRiver",
	"Goto_KakarikoWells", "Goto_FireTemple", "Goto_SpritTemple",
};
<*
 Those intros are also where their areas are first "visited" (each opens its area's name banner), so skipping them
 marks the areas as visited.
*>
const String[12] AREA_INTRO_VISITS = {
	"LakeHylia", "ZoraFountain", "GanonCastle", "KakarikoVillage", "Graveyard", "HyruleCastle",
	"GerudoFortress", "GerudoValley", "ZoraRiver", "BottomOfTheWell", "FireTemple", "SpiritTemple",
};

// ---------------------------------------------------------- Rainbow Bridge Requirement (GameDataPatcher.rainbow_bridge)

const String[6] BRIDGE_MEDALLIONS = {
	"IsGet.Item_Medal_Forest", "IsGet.Item_Medal_Fire", "IsGet.Item_Medal_Water",
	"IsGet.Item_Medal_Shadow", "IsGet.Item_Medal_Spirit", "IsGet.Item_Medal_Light",
};
const String[3] BRIDGE_STONES = { "IsGet.Item_Stone_Forest", "IsGet.Item_Stone_Fire", "IsGet.Item_Stone_Water" };
const String BRIDGE_BOW = "IsGet.Weapon_Range_Bow";
const String BRIDGE_LIGHT_ARROWS = "IsGet.Item_Arrow_Light";
const String TOKEN_COUNT = "PouchData.Item_Token_Gold.StockNum";
<* the castle quest's own "past Step01" check *>
const String BRIDGE_QUEST_EXP = "Defeat_Ganon_IsAfter_Step01_Exp";
<* the requirement + Bow + Light Arrows *>
const String BRIDGE_EXP = "Rando_Bridge_Exp";
<*
 The Temple of Time altar's counts (its status line counts into them, bridgetext): the requirement, the Bow, the Light
 Arrows, and a second requirement (All Tokens, Medallions & Stones: its tokens).
*>
const String[4] BRIDGE_STATUS_INTS = { "Rando_Bridge_Count", "Rando_Bridge_Bow", "Rando_Bridge_LightArrows", "Rando_Bridge_Count2" };

<*
 What a Rainbow Bridge Requirement asks for (its Random rolled before, settings/randomize): a Medallion count, all
 three Spiritual Stones, a token count, or several at once (the "All" requirements). Parts not asked for have their
 `has_` false. Zig's `?i64` fields are `has_medallions` + `medallions` and `has_tokens` + `tokens`; zeroed asks
 for nothing (Zig's defaults).
*>
struct BridgeNeeds
{
	bool has_medallions;
	long medallions;
	bool stones;
	bool has_tokens;
	long tokens;
}

<* The needs of Rainbow Bridge Requirement `mode` ("medallions", "stones", ...). Zig: BridgeNeeds.of. *>
fn BridgeNeeds bridge_needs_of(String mode, long medallion_count, long tokens_needed)
{
	const long ALL_TOKENS = 100;
	if (mode == "medallions") return { .has_medallions = true, .medallions = medallion_count };
	if (mode == "stones") return { .stones = true };
	if (mode == "tokens") return { .has_tokens = true, .tokens = tokens_needed };
	if (mode == "all_tokens") return { .has_tokens = true, .tokens = ALL_TOKENS };
	if (mode == "rewards") return { .has_medallions = true, .medallions = 6, .stones = true };
	if (mode == "everything") return { .has_medallions = true, .medallions = 6, .stones = true, .has_tokens = true, .tokens = ALL_TOKENS };
	return {};
}

<* Does the requirement ask for anything? *>
fn bool BridgeNeeds.asks_anything(self) => self.has_medallions || self.stones || self.has_tokens;

<* the longest computed flag in the game *>
const usz BRIDGE_MAX_ENTRIES = 26;

<* Skip Ganon's Trials: each trial's barrier flag and its scene's played flag. *>
const String[6] GANON_TRIALS = { "Forest", "Fire", "Water", "Shadow", "Spirit", "Light" };

// ------------------------------------------------------------------------------------------------- the patcher

<* A save flag's kind, as GameDataList groups its rows. Zig: RowKind (.Bool, .BoolExp, ..., .other). *>
enum RowKind : char
{
	BOOL,
	BOOL_EXP,
	INT,
	ENUM,
	STRUCT,
	STRING64_ARRAY,
	OTHER,
}

const String[7] ROW_KIND_NAMES @private = { "Bool", "BoolExp", "Int", "Enum", "Struct", "String64Array", "other" };

<* Zig's tag name of the kind ("Bool", "BoolExp", ... "other"), as the warnings print it. *>
fn String RowKind.tag_name(self) => ROW_KIND_NAMES[self.ordinal];

<* The kind of a GameDataList group named `name` (OTHER for the groups this module doesn't handle by kind). *>
fn RowKind row_kind_of(String name)
{
	foreach (index, kind_name : ROW_KIND_NAMES)
	{
		if (name == kind_name) return RowKind::from_ordinal(index);
	}
	return OTHER;
}

<* One save data row, with the group it is in. Zig: Row. *>
struct SaveDataRow
{
	RowKind kind;
	<* the group's name as GameDataList has it ("Bool64bitKey" for kind OTHER, ...) *>
	String kind_name;
	byml::Dict* row;
}

<* The rows by their hash. Zig: std.AutoHashMap(u64, Row). *>
alias SaveDataRowIndex = HashMap{ulong, SaveDataRow};

<*
 The save data's defaults, read once, edited by the methods below and emitted by `finish`.
 Allocate everything with an arena (or `tmem` inside a `@pool`): the rows, the new formulas and the index are never
 freed one by one, as in Zig.
*>
struct GameDataPatcher
{
	Allocator allocator;
	Progress* progress;
	String rel;
	char[] original;
	<* the dictionary's name, or zstd::NO_DICTIONARY *>
	String dictionary;
	ushort version;
	bool big_endian;
	byml::Dict* root;
	SaveDataRowIndex index;
	usz changed;
}

<*
 Reads the save data's defaults (`original`: GameData/GameDataList, decompressed). Allocate with an arena.
 Zig: GameDataPatcher.init.
*>
fn GameDataPatcher? patcher_init(Allocator allocator, String rel, char[] original, String dictionary, Progress* progress)
{
	byml::Document document = byml::load(allocator, original)!;
	if (!document.has_root) return bytes::INVALID_DATA~;
	byml::Dict* root = document.root.as_dict() ?? bytes::INVALID_DATA~!;
	GameDataPatcher self = {
		.allocator = allocator,
		.progress = progress,
		.rel = rel,
		.original = original,
		.dictionary = dictionary,
		.version = document.version,
		.big_endian = document.big_endian,
		.root = root,
	};
	self.index.init(allocator);
	byml::Dict* data = root.get_dict("Data") ?? bytes::INVALID_DATA~!;
	foreach (kind_entry : data.entries)
	{
		byml::Array*? rows = kind_entry.value.as_array();
		if (catch rows) continue;
		foreach (row_value : rows.items)
		{
			byml::Dict*? row = row_value.as_dict();
			if (catch row) continue;
			int128? row_hash = row.get_int("Hash");
			if (catch row_hash) continue;
			self.index.set((ulong)row_hash, { .kind = row_kind_of(kind_entry.key), .kind_name = kind_entry.key, .row = row });
		}
	}
	return self;
}

fn SaveDataRow? GameDataPatcher.lookup(&self, String name)
	=> self.index.get(hash::murmur3_flag_hash(name)) ?? NO_SUCH_FLAG~;

<* The row of flag `name` if it is of kind `kind`; a warning (and null) otherwise. *>
fn byml::Dict* GameDataPatcher.get(&self, String name, RowKind kind)
{
	SaveDataRow? hit = self.lookup(name);
	if (catch hit)
	{
		self.progress.log("warning: save flag %s not found as %s; skipped", name, kind.tag_name());
		return null;
	}
	if (hit.kind != kind)
	{
		self.progress.log("warning: save flag %s not found as %s; skipped", name, kind.tag_name());
		return null;
	}
	return hit.row;
}

<* Like get, without the warning. *>
fn byml::Dict* GameDataPatcher.find(&self, String name, RowKind kind)
{
	SaveDataRow? hit = self.lookup(name);
	if (catch hit) return null;
	return hit.kind == kind ? hit.row : null;
}

fn bool GameDataPatcher.has_flag(&self, String name) => @ok(self.lookup(name));

<* The kind of save flag `name`, or NO_SUCH_FLAG when the save data has no such flag (test plans check their flags). *>
fn RowKind? GameDataPatcher.flag_kind(&self, String name)
{
	SaveDataRow hit = self.lookup(name)!;
	return hit.kind;
}

<*
 The value names of Enum flag `name` ("NotReady", "Ready", "Step01"... for a quest's Step_<quest>), or NO_SUCH_FLAG
 when there is no such Enum (or it has no value names).
*>
fn byml::Value[]? GameDataPatcher.enum_value_names(&self, String name)
{
	byml::Dict* row = self.find(name, ENUM);
	if (!row) return NO_SUCH_FLAG~;
	byml::Array* raw = row.get_array("RawValues") ?? NO_SUCH_FLAG~!;
	return raw.items.array_view();
}

fn bool GameDataPatcher.is_bool(&self, String name) => self.find(name, BOOL) != null;

fn bool? GameDataPatcher.set_bool(&self, String name, bool value)
{
	byml::Dict* row = self.get(name, BOOL);
	if (!row) return false;
	byml::Value? current_value = row.get("DefaultValue");
	bool current = false;
	if (try current_value) current = current_value.is_truthy();
	if (current != value)
	{
		row.put("DefaultValue", byml::bool_value(value));
		self.changed += 1;
	}
	return true;
}

<* Starts String64Array `name` at `value` (an array row has one DefaultValue for all its entries). *>
fn bool? GameDataPatcher.set_string_array(&self, String name, String value)
{
	byml::Dict* row = self.get(name, STRING64_ARRAY);
	if (!row) return false;
	String current = row.get_string("DefaultValue") ?? "";
	if (current != value)
	{
		row.put("DefaultValue", byml::string_value(value));
		self.changed += 1;
	}
	return true;
}

fn bool? GameDataPatcher.set_int(&self, String name, long value)
{
	byml::Dict* row = self.get(name, INT);
	if (!row) return false;
	return self.set_int_row_default(row, value);
}

<*
 Like set_int, for an Int entry known only by its hash (the save data names some entries by hash alone, such as
 Link's max life, hardcore::MAX_LIFE_FLAG_HASH). False, with a warning, when there is no such Int entry.
*>
fn bool? GameDataPatcher.set_int_by_hash(&self, ulong flag_hash, long value)
{
	SaveDataRow? hit = self.index.get(flag_hash);
	if (catch hit)
	{
		self.progress.log("warning: save entry 0x%08x not found as Int; skipped", flag_hash);
		return false;
	}
	if (hit.kind != INT)
	{
		self.progress.log("warning: save entry 0x%08x not found as Int; skipped", flag_hash);
		return false;
	}
	return self.set_int_row_default(hit.row, value);
}

fn bool? GameDataPatcher.set_int_row_default(&self, byml::Dict* row, long value)
{
	byml::Value current = row.get("DefaultValue") ?? byml::int_value(0);
	if ((current.as_int() ?? 0) != value)
	{
		row.put("DefaultValue", current.same_int_type(value));
		self.changed += 1;
	}
	return true;
}

<* The first value pair of a computed flag (its element types are copied for new entries), or null. *>
fn byml::Array* formula_template(byml::Dict* row) @private
{
	byml::Array*? values = row.get_array("Values");
	if (catch values) return null;
	if (values.items.len() == 0) return null;
	byml::Array*? first = values.items[0].as_array();
	if (catch first) return null;
	return first;
}

<* One [opcode] entry, with the element types of the template entry. Zig: entry(tmpl, op, null). *>
fn byml::Value GameDataPatcher.operator_entry(&self, byml::Array* formula_shape, long op)
{
	byml::Array* pair = byml::array_create(self.allocator);
	pair.append(formula_shape.items[0].same_int_type(op));
	return byml::array_value(pair);
}

<* One [opcode, value] entry, with the element types of the template entry. Zig: entry(tmpl, op, value). *>
fn byml::Value GameDataPatcher.operand_entry(&self, byml::Array* formula_shape, long op, byml::Value value)
{
	byml::Array* pair = byml::array_create(self.allocator);
	pair.append(formula_shape.items[0].same_int_type(op));
	pair.append(value);
	return byml::array_value(pair);
}

<*
 A flag hash as a formula value. The game's formulas use one integer type for opcodes and hashes alike (the Python
 version took both from the first opcode), so the opcode's type is used.
*>
fn byml::Value formula_hash_value(byml::Array* formula_shape, String name) @private
	=> formula_shape.items[0].same_int_type(hash::murmur3_flag_hash(name));

<* Adds (or replaces) computed flag `name` = `values`, shaped like the template row's. *>
fn void? GameDataPatcher.put_exp(&self, byml::Dict* shape, String name, byml::Value[] values)
{
	if (values.len > BRIDGE_MAX_ENTRIES) return patchset::NOT_AS_EXPECTED~;
	byml::Array* list = byml::array_create(self.allocator);
	foreach (value : values) list.append(value);
	ulong flag_hash = hash::murmur3_flag_hash(name);
	if (try hit = self.index.get(flag_hash))
	{
		hit.row.put("Values", byml::array_value(list));
		return;
	}
	byml::Dict* row = byml::dict_create(self.allocator);
	row.put("Hash", (shape.get("Hash") ?? byml::uint_value(0)).same_int_type(flag_hash));
	if (try reset = shape.get("ResetTypeValue")) row.put("ResetTypeValue", reset);
	if (try save_file = shape.get("SaveFileIndex")) row.put("SaveFileIndex", save_file);
	row.put("Values", byml::array_value(list));
	byml::Dict* data = self.root.get_dict("Data") ?? bytes::INVALID_DATA~!;
	byml::Array* rows = data.get_array("BoolExp") ?? bytes::INVALID_DATA~!;
	rows.append(byml::dict_value(row));
	self.index.set(flag_hash, { .kind = BOOL_EXP, .kind_name = "BoolExp", .row = row });
}

<*
 Rainbow Bridge Requirement. Logic/GanonCastle_Level_Field_00_Prefab (its multi-input links decoded):
     areas Area_2dac / Area_99ec and the appear point exist while  Ready_Exp AND NOT Step01_Exp
     the bridge scene (GanonCastle_Adult_Field_Rainbow) starts when Link is in both areas
     the bridge exists when that scene has played, or once it sets its EventBoolEX1
 "IsAfter_X" means past step X. Zelda's Light Arrows scene (AllSage) sets Step01, so Ready_Exp turns on; the bridge
 scene sets Step02, so Step01_Exp turns the areas off again. So the requirement is OR-ed into Ready_Exp only;
 Step01_Exp stays the quest's own (0.6.1's first version replaced it: no bridge in-game).

 Computed flags are reverse Polish over [opcode, value]: 0 reads a Bool, 10 reads another computed flag, 3 AND, 4 OR,
 5 NOT, 18 reads an Int and compares it "less than" the next constant (16), so "at least N" is NOT(Int < N). The
 game's own computed flags are at most 26 entries long; 0.6.1's first "3 of 6 medallions" was one flag of 123 entries
 and never came true in-game. So every flag here stays short, and the count is a chain of small flags:
     Rando_Bridge_Medals_<k>_<i> = at least k of the first i medallions
                                 = <k of i-1> OR (<k-1 of i-1> AND medallion i)          (5 entries)
     Rando_Bridge_Exp            = requirement AND Bow AND Light Arrows
     Defeat_Ganon_IsAfter_Ready_Exp = its old value OR Rando_Bridge_Exp
 The bridge appears when every part of `needs` holds (an "All" requirement asks for several: each part's check,
 AND-ed together), and the Bow and the Light Arrows.
*>
fn bool? GameDataPatcher.rainbow_bridge(&self, BridgeNeeds needs)
{
	byml::Dict* step01 = self.get("Defeat_Ganon_IsAfter_Step01_Exp", BOOL_EXP);
	if (!step01) return false;
	byml::Dict* ready = self.get("Defeat_Ganon_IsAfter_Ready_Exp", BOOL_EXP);
	if (!ready) return false;
	if (!needs.asks_anything()) return true;
	byml::Array* formula_shape = formula_template(step01);
	if (!formula_shape) return bytes::INVALID_DATA~;

	// every flag it reads must exist
	DString missing;
	missing.init(self.allocator);
	String[2] need_common = { BRIDGE_BOW, BRIDGE_LIGHT_ARROWS };
	foreach (flag : need_common) if (!self.find(flag, BOOL)) append_name(&missing, flag);
	if (needs.has_medallions)
	{
		foreach (flag : BRIDGE_MEDALLIONS) if (!self.find(flag, BOOL)) append_name(&missing, flag);
	}
	if (needs.stones)
	{
		foreach (flag : BRIDGE_STONES) if (!self.find(flag, BOOL)) append_name(&missing, flag);
	}
	if (needs.has_tokens && !self.find(TOKEN_COUNT, INT)) append_name(&missing, TOKEN_COUNT);
	if (missing.len() > 0)
	{
		self.progress.log("warning: Rainbow Bridge: save flags not found (%s); the bridge is left as it is", missing.str_view());
		return false;
	}

	byml::ValueList condition;
	condition.init(self.allocator);
	usz parts = 0;
	if (needs.has_medallions)
	{
		parts += 1;
		usz needed = (usz)math::clamp(needs.medallions, 1, 6);
		// reference_of[k][i]: the computed flag holding "at least k of the first i medallions" (made[k][i] once made)
		byml::Value[7][7] reference_of;
		bool[7][7] made;
		for (usz i = 1; i <= 6; i++)
		{
			byml::Value medallion = self.have(step01, formula_shape, BRIDGE_MEDALLIONS[i - 1])!;
			for (usz k = 1; k <= min(i, needed); k++)
			{
				String name = string::format(self.allocator, "Rando_Bridge_Medals_%d_%d", k, i);
				byml::ValueList values;
				values.init(self.allocator);
				if (k == i)
				{
					// all of the first i
					if (k > 1)
					{
						assert(made[k - 1][i - 1]);
						values.push(reference_of[k - 1][i - 1]);
						values.push(medallion);
						values.push(self.operator_entry(formula_shape, 3));
					}
					else
					{
						values.push(medallion);
					}
				}
				else if (k == 1)
				{
					// any of the first i
					assert(made[1][i - 1]);
					values.push(reference_of[1][i - 1]);
					values.push(medallion);
					values.push(self.operator_entry(formula_shape, 4));
				}
				else
				{
					assert(made[k][i - 1] && made[k - 1][i - 1]);
					values.push(reference_of[k][i - 1]);
					values.push(reference_of[k - 1][i - 1]);
					values.push(medallion);
					values.push(self.operator_entry(formula_shape, 3));
					values.push(self.operator_entry(formula_shape, 4));
				}
				self.put_exp(step01, name, values.array_view())!;
				reference_of[k][i] = self.exp_reference(formula_shape, name);
				made[k][i] = true;
			}
		}
		assert(made[needed][6]);
		condition.push(reference_of[needed][6]);
	}
	if (needs.stones)
	{
		byml::Value first_stone = self.have(step01, formula_shape, BRIDGE_STONES[0])!;
		byml::Value second_stone = self.have(step01, formula_shape, BRIDGE_STONES[1])!;
		byml::Value third_stone = self.have(step01, formula_shape, BRIDGE_STONES[2])!;
		condition.push(first_stone);
		condition.push(second_stone);
		condition.push(self.operator_entry(formula_shape, 3));
		condition.push(third_stone);
		condition.push(self.operator_entry(formula_shape, 3));
		// AND-ed with the part before (opcode 3), as the Bow and the Light Arrows are below
		if (parts > 0) condition.push(self.operator_entry(formula_shape, 3));
		parts += 1;
	}
	if (needs.has_tokens)
	{
		// Opcode 16's number is a plain signed Int in the game's own flags ([16, 100] in ..._Collect100Tokens), not the
		// U64 of the other entries. 0.6.1's token bridge wrote a U64 and the bridge was there with 0 tokens.
		condition.push(self.operand_entry(formula_shape, 18, formula_hash_value(formula_shape, TOKEN_COUNT)));
		condition.push(self.operand_entry(formula_shape, 16, byml::int_value((int)needs.tokens)));
		condition.push(self.operator_entry(formula_shape, 5));
		if (parts > 0) condition.push(self.operator_entry(formula_shape, 3));
		parts += 1;
	}
	condition.push(self.have(step01, formula_shape, BRIDGE_BOW)!);
	condition.push(self.operator_entry(formula_shape, 3));
	condition.push(self.have(step01, formula_shape, BRIDGE_LIGHT_ARROWS)!);
	condition.push(self.operator_entry(formula_shape, 3));
	self.put_exp(step01, BRIDGE_EXP, condition.array_view())!;

	// Ready_Exp = its old value OR the requirement
	byml::Array* old = ready.get_array("Values") ?? bytes::INVALID_DATA~!;
	byml::Array* values = byml::array_create(self.allocator);
	foreach (value : old.items) values.append(value.clone(self.allocator));
	values.append(self.exp_reference(formula_shape, BRIDGE_EXP));
	values.append(self.operator_entry(formula_shape, 4));
	ready.put("Values", byml::array_value(values));

	// the Temple of Time altar's status line counts into these (bridgetext); not saved
	foreach (name : BRIDGE_STATUS_INTS) self.add_temp_int(name)!;
	self.changed += 1;
	return true;
}

<* [10, hash]: reads computed flag `name`. *>
fn byml::Value GameDataPatcher.exp_reference(&self, byml::Array* formula_shape, String name)
	=> self.operand_entry(formula_shape, 10, formula_hash_value(formula_shape, name));

<* [0, hash]: reads Bool `name`. *>
fn byml::Value GameDataPatcher.flag_reference(&self, byml::Array* formula_shape, String name)
	=> self.operand_entry(formula_shape, 0, formula_hash_value(formula_shape, name));

<*
 Owning item `IsGet.<item>`: its "got it" flag OR its pouch count above 0 (items given by a debug menu fill the pouch
 without the flag; the game's own "at least one" reads are `Int > 0`, opcode 19). One small computed flag per item,
 read with opcode 10.
*>
fn byml::Value? GameDataPatcher.have(&self, byml::Dict* shape, byml::Array* formula_shape, String name)
{
	sz dot = name.index_of_char('.') ?? bytes::INVALID_DATA~!;
	String item = name[dot + 1..];
	String count = string::format(self.allocator, "PouchData.%s.StockNum", item);
	if (!self.find(count, INT)) return self.flag_reference(formula_shape, name);
	String helper = string::format(self.allocator, "Rando_Have_%s", item);
	byml::Value[4] helper_values = {
		self.flag_reference(formula_shape, name),
		self.operand_entry(formula_shape, 19, formula_hash_value(formula_shape, count)),
		self.operand_entry(formula_shape, 16, byml::int_value(0)),
		self.operator_entry(formula_shape, 4),
	};
	self.put_exp(shape, helper, &helper_values)!;
	return self.exp_reference(formula_shape, helper);
}

<*
 Adds a saved Bool flag `name` starting at `default_value`, shaped like Bool `like` (or, with a null `like`, like the
 first Bool of the main save file that resets as the ones in progress.sav do, ResetTypeValue 8). Every saved Bool takes
 an eight-byte record in its save file, so that file's size and the offsets after it grow too (MetaData), as OotrR
 does (tracking_metadata.add_saved_flags, soul_adapter.build_item_files); without that the game reads the saves wrong.
 Returns false (nothing changed) when the flag already exists. `name` is kept (not copied) by the new row's index only.
*>
fn bool? GameDataPatcher.add_saved_bool(&self, String name, bool default_value, String like = {})
{
	ulong flag_hash = hash::murmur3_flag_hash(name);
	if (self.index.has_key(flag_hash)) return false;
	byml::Dict* data = self.root.get_dict("Data") ?? bytes::INVALID_DATA~!;
	byml::Array* rows = data.get_array("Bool") ?? bytes::INVALID_DATA~!;
	byml::Dict* shape_row = null;
	if (like.ptr != null)
	{
		shape_row = self.get(like, BOOL);
		if (!shape_row) return patchset::NOT_AS_EXPECTED~;
	}
	else
	{
		foreach (row_value : rows.items)
		{
			byml::Dict*? candidate = row_value.as_dict();
			if (catch candidate) continue;
			if ((candidate.get_int("SaveFileIndex") ?? -1) == 0 && (candidate.get_int("ResetTypeValue") ?? -1) == 8)
			{
				shape_row = candidate;
				break;
			}
		}
		if (!shape_row) return patchset::NOT_AS_EXPECTED~;
	}
	byml::Dict* row = byml::dict_value(shape_row).clone(self.allocator).dict;
	row.put("Hash", (shape_row.get("Hash") ?? byml::uint_value(0)).same_int_type(flag_hash));
	row.put("DefaultValue", byml::bool_value(default_value));
	rows.append(byml::dict_value(row));
	self.index.set(flag_hash, { .kind = BOOL, .kind_name = "Bool", .row = row });

	sz save_file = (sz)max((int128)0, shape_row.get_int("SaveFileIndex") ?? 0);
	byml::Dict* meta = self.root.get_dict("MetaData") ?? bytes::INVALID_DATA~!;
	grow_indexed(meta, "SaveDataSize", save_file, 8)!;
	grow_indexed(meta, "SaveDataOffsetPos", save_file, 8)!;
	grow_scalar(meta, "AllDataSaveSize", 8)!;
	grow_scalar(meta, "AllDataSaveOffset", 8)!;
	self.changed += 1;
	return true;
}

<*
 Adds saved Int flag `name` (default 0) to save file `save_file_index` (MetaData.SaveDirectory: 0 the slot's
 progress.sav, 1 the account's option.sav), shaped like that file's first Int. False when it's already there.
*>
fn bool? GameDataPatcher.add_saved_int_in_file(&self, String name, usz save_file_index)
{
	ulong flag_hash = hash::murmur3_flag_hash(name);
	if (self.index.has_key(flag_hash)) return false;
	byml::Dict* data = self.root.get_dict("Data") ?? bytes::INVALID_DATA~!;
	byml::Array* rows = data.get_array("Int") ?? bytes::INVALID_DATA~!;
	byml::Dict* int_template = null;
	foreach (candidate_value : rows.items)
	{
		byml::Dict*? candidate = candidate_value.as_dict();
		if (catch candidate) continue;
		if ((candidate.get_int("SaveFileIndex") ?? -1) == (int128)save_file_index)
		{
			int_template = candidate;
			break;
		}
	}
	if (!int_template) return patchset::NOT_AS_EXPECTED~;
	byml::Dict* row = byml::dict_value(int_template).clone(self.allocator).dict;
	row.put("Hash", (int_template.get("Hash") ?? byml::uint_value(0)).same_int_type(flag_hash));
	row.put("DefaultValue", (int_template.get("DefaultValue") ?? byml::int_value(0)).same_int_type(0));
	rows.append(byml::dict_value(row));
	self.index.set(flag_hash, { .kind = INT, .kind_name = "Int", .row = row });

	// one more (hash, value) pair in that file, as add_saved_bool
	byml::Dict* meta = self.root.get_dict("MetaData") ?? bytes::INVALID_DATA~!;
	grow_indexed(meta, "SaveDataSize", (sz)save_file_index, 8)!;
	grow_indexed(meta, "SaveDataOffsetPos", (sz)save_file_index, 8)!;
	grow_scalar(meta, "AllDataSaveSize", 8)!;
	grow_scalar(meta, "AllDataSaveOffset", 8)!;
	self.changed += 1;
	return true;
}

<*
 Lists `actor` in the IsGet structure, so the game writes IsGet.<actor> whenever the item reaches the pouch (chests,
 pickups and gifts alike). Why: the native pouch code only records the names the structure holds (member
 murmur3(name) -> flag murmur3("IsGet." + name)); a new item missing from it is silently never recorded (OotrR,
 soul_adapter.build_item_files). The IsGet.<actor> flag itself must be added first (add_saved_bool).
*>
fn bool? GameDataPatcher.add_is_get_member(&self, String actor)
{
	byml::Dict* is_get = self.get("IsGet", STRUCT);
	if (!is_get) return patchset::NOT_AS_EXPECTED~;
	byml::Array* members = is_get.get_array("DefaultValue") ?? patchset::NOT_AS_EXPECTED~!;
	uint actor_hash = hash::murmur3_flag_hash(actor);
	byml::Dict* shape = null;
	foreach (member_value : members.items)
	{
		byml::Dict*? member = member_value.as_dict();
		if (catch member) continue;
		if ((member.get_int("Hash") ?? -1) == actor_hash) return false;
		if (!shape) shape = member;
	}
	if (!shape) return patchset::NOT_AS_EXPECTED~;
	// Zig formats "IsGet.<actor>" into a 256-byte buffer and refuses a longer name
	char[FLAG_NAME_BUFFER_SIZE] flag_buffer;
	String flag = is_get_flag_name(&flag_buffer, actor);
	if (flag.ptr == null) return patchset::NOT_AS_EXPECTED~;
	byml::Dict* member = byml::dict_create(self.allocator);
	member.put("Hash", (shape.get("Hash") ?? byml::uint_value(0)).same_int_type(actor_hash));
	member.put("Value", (shape.get("Value") ?? byml::uint_value(0)).same_int_type(hash::murmur3_flag_hash(flag)));
	members.append(byml::dict_value(member));
	self.changed += 1;
	return true;
}

const String IS_GET_PREFIX @private = "IsGet.";
<* Zig's bufPrint buffer for "IsGet.<actor>" names: a longer name is refused. *>
const usz FLAG_NAME_BUFFER_SIZE @private = 256;

<* Adds Int flag `name` (0, not saved), shaped like the game's UI_TokenGoldNumAfterGetting. *>
fn void? GameDataPatcher.add_temp_int(&self, String name)
{
	ulong flag_hash = hash::murmur3_flag_hash(name);
	if (self.index.has_key(flag_hash)) return;
	byml::Dict* int_template = self.get("UI_TokenGoldNumAfterGetting", INT);
	if (!int_template) return patchset::NOT_AS_EXPECTED~;
	byml::Dict* row = byml::dict_create(self.allocator);
	row.put("Hash", (int_template.get("Hash") ?? byml::uint_value(0)).same_int_type(flag_hash));
	row.put("DefaultValue", (int_template.get("DefaultValue") ?? byml::int_value(0)).same_int_type(0));
	if (try reset = int_template.get("ResetTypeValue")) row.put("ResetTypeValue", reset);
	if (try save_file = int_template.get("SaveFileIndex")) row.put("SaveFileIndex", save_file);
	byml::Dict* data = self.root.get_dict("Data") ?? bytes::INVALID_DATA~!;
	byml::Array* rows = data.get_array("Int") ?? bytes::INVALID_DATA~!;
	rows.append(byml::dict_value(row));
	self.index.set(flag_hash, { .kind = INT, .kind_name = "Int", .row = row });
	self.changed += 1;
}

<*
 Adds String64 `name` ('', not saved), shaped like the game's Shop_SelectItemName (the item a shop's shelf offers, also
 a scratch value). False when it's already there; NOT_AS_EXPECTED when Shop_SelectItemName isn't an unsaved String64.
*>
fn bool? GameDataPatcher.add_temp_string64(&self, String name)
{
	ulong flag_hash = hash::murmur3_flag_hash(name);
	if (self.index.has_key(flag_hash)) return false;
	SaveDataRow? shape = self.lookup(TEMP_STRING64_SHAPE);
	if (catch shape) return patchset::NOT_AS_EXPECTED~;
	// why: a saved String64 would take room in a save file (its size and offsets, as add_saved_bool grows them)
	if (shape.kind_name != "String64" || (shape.row.get_int("SaveFileIndex") ?? 0) != -1) return patchset::NOT_AS_EXPECTED~;
	byml::Dict* row = byml::dict_value(shape.row).clone(self.allocator).dict;
	row.put("Hash", (shape.row.get("Hash") ?? byml::uint_value(0)).same_int_type(flag_hash));
	byml::Dict* data = self.root.get_dict("Data") ?? bytes::INVALID_DATA~!;
	byml::Array* rows = data.get_array("String64") ?? bytes::INVALID_DATA~!;
	rows.append(byml::dict_value(row));
	self.index.set(flag_hash, { .kind = OTHER, .kind_name = "String64", .row = row });
	self.changed += 1;
	return true;
}

const String TEMP_STRING64_SHAPE @private = "Shop_SelectItemName";

<* Adds a new computed flag `name` = flag1 OR flag2 OR ... (plain Bools). Computed flags are not saved. *>
fn bool? GameDataPatcher.add_bool_exp_any(&self, String name, String[] flags)
{
	ulong flag_hash = hash::murmur3_flag_hash(name);
	if (self.index.has_key(flag_hash)) return false;
	foreach (flag : flags) if (!self.get(flag, BOOL)) return false;
	byml::Dict* shape = self.first_bool_exp();
	if (!shape) return bytes::INVALID_DATA~;
	byml::Array* formula_shape = formula_template(shape);
	if (!formula_shape) return bytes::INVALID_DATA~;
	byml::ValueList values;
	values.init(self.allocator);
	values.push(self.flag_reference(formula_shape, flags[0]));
	foreach (flag : flags[1..])
	{
		values.push(self.flag_reference(formula_shape, flag));
		values.push(self.operator_entry(formula_shape, 4)); // 0 = read Bool, 4 = OR
	}
	self.put_exp(shape, name, values.array_view())!;
	self.changed += 1;
	return true;
}

<*
 The Adult Rolling Goron's computed flags (see FIRE_QUEST_PAST_TALK_EXP). The "past TalkDaruniaJr" check is the game's
 "past StopDaruniaJr" one with its step name changed ([12, quest] [2, step]: the quest's step is past it). Returns
 false, changing nothing, when the game's flags are not as expected.
*>
fn bool? GameDataPatcher.add_rolling_goron_flags(&self)
{
	if (!self.rolling_goron_flags_possible()) return false;
	byml::Dict* past_stop = self.get(FIRE_QUEST_PAST_STOP_EXP, BOOL_EXP);
	assert(past_stop != null, "rolling_goron_flags_possible found it");
	byml::Array* formula_shape = formula_template(past_stop);
	if (!formula_shape) return false;
	byml::Array* past_talk_values = byml::array_create(self.allocator);
	byml::Array* past_stop_values = past_stop.get_array("Values")!!; // rolling_goron_flags_possible read it
	foreach (value : past_stop_values.items)
	{
		byml::Value copy = value.clone(self.allocator);
		if (try pair = copy.as_array())
		{
			foreach (&part : pair.items)
			{
				if (is_step_name(*part, FIRE_QUEST_STOP_STEP)) *part = renamed_step(*part, FIRE_QUEST_TALK_STEP);
			}
		}
		past_talk_values.append(copy);
	}
	self.put_exp(past_stop, FIRE_QUEST_PAST_TALK_EXP, past_talk_values.items.array_view())!;
	byml::Value[6] pending_values = {
		self.flag_reference(formula_shape, ROLLING_GORON_EXISTS),
		self.flag_reference(formula_shape, ROLLING_GORON_TALK_FINISHED),
		self.operator_entry(formula_shape, 5), // NOT
		self.operator_entry(formula_shape, 3), // AND
		self.exp_reference(formula_shape, FIRE_QUEST_PAST_TALK_EXP),
		self.operator_entry(formula_shape, 3), // AND
	};
	self.put_exp(past_stop, ROLLING_GORON_PENDING_EXP, &pending_values)!;
	self.changed += 1;
	return true;
}

<* Are the flags the Adult Rolling Goron fix reads there, shaped as expected (the quest check names its step)? *>
fn bool GameDataPatcher.rolling_goron_flags_possible(&self)
{
	if (!self.find(ROLLING_GORON_EXISTS, BOOL) || !self.find(ROLLING_GORON_TALK_FINISHED, BOOL)) return false;
	byml::Dict* past_stop = self.find(FIRE_QUEST_PAST_STOP_EXP, BOOL_EXP);
	if (!past_stop) return false;
	byml::Array*? values = past_stop.get_array("Values");
	if (catch values) return false;
	bool names_its_step = false;
	foreach (value : values.items)
	{
		byml::Array*? pair = value.as_array();
		if (catch pair) continue;
		foreach (part : pair.items) if (is_step_name(part, FIRE_QUEST_STOP_STEP)) names_its_step = true;
	}
	if (!names_its_step) return false;
	// the quest (its Enum, which [12, hash] reads) has a TalkDaruniaJr step to compare with
	byml::Array* first = formula_template(past_stop);
	if (!first) return false;
	if (first.items.len() < 2) return false;
	int128? enum_hash = first.items[1].as_int();
	if (catch enum_hash) return false;
	SaveDataRow? quest = self.index.get((ulong)enum_hash);
	if (catch quest) return false;
	return quest.kind == ENUM && has_raw_value(quest.row, FIRE_QUEST_TALK_STEP);
}

<* Is formula part `part` the step `step` (its name, or the murmur3 hash the game stores)? *>
fn bool is_step_name(byml::Value part, String step) @private
{
	if (try text = part.as_string()) return text == step;
	int128? number = part.as_int();
	if (catch number) return false;
	return number == hash::murmur3_flag_hash(step);
}

<* Formula part `part` naming `step` instead, in the same form (name or hash, same number type). *>
fn byml::Value renamed_step(byml::Value part, String step) @private
{
	if (@ok(part.as_string())) return byml::string_value(step);
	return part.same_int_type(hash::murmur3_flag_hash(step));
}

fn byml::Dict* GameDataPatcher.first_bool_exp(&self)
{
	byml::Dict*? data = self.root.get_dict("Data");
	if (catch data) return null;
	byml::Array*? rows = data.get_array("BoolExp");
	if (catch rows) return null;
	if (rows.items.len() == 0) return null;
	byml::Dict*? first = rows.items[0].as_dict();
	if (catch first) return null;
	return first;
}

<*
 Adds computed flag `name` = (story condition `condition`, NOT-ed if `negate`) AND NOT `owned` (an IsGet flag): the
 Presence of a shuffled shop shelf that already had a story condition of its own (the Kokiri Shop's stock before /
 after the Deku Tree). `condition` may be a Bool (opcode 0) or a computed flag (opcode 10).
*>
fn bool? GameDataPatcher.add_shop_presence(&self, String name, String condition, bool negate, String owned)
{
	// Zig's `hit == null or (kind not Bool/BoolExp) or self.get(owned, .Bool) == null`: get (and its warning) only
	// runs when the condition is fine
	bool condition_usable = false;
	RowKind condition_kind = OTHER;
	if (try hit = self.lookup(condition))
	{
		condition_kind = hit.kind;
		condition_usable = condition_kind == BOOL || condition_kind == BOOL_EXP;
	}
	if (!condition_usable || !self.get(owned, BOOL))
	{
		self.progress.log("warning: shop shelf condition %s or %s not found", condition, owned);
		return false;
	}
	byml::Dict* shape = self.first_bool_exp();
	if (!shape) return bytes::INVALID_DATA~;
	byml::Array* formula_shape = formula_template(shape);
	if (!formula_shape) return bytes::INVALID_DATA~;
	byml::ValueList values;
	values.init(self.allocator);
	values.push(self.operand_entry(formula_shape, condition_kind == BOOL_EXP ? 10 : 0, formula_hash_value(formula_shape, condition)));
	if (negate) values.push(self.operator_entry(formula_shape, 5));
	values.push(self.flag_reference(formula_shape, owned));
	values.push(self.operator_entry(formula_shape, 5));
	values.push(self.operator_entry(formula_shape, 3));
	self.put_exp(shape, name, values.array_view())!;
	self.changed += 1;
	return true;
}

<* Starts challenge (quest) `exp_name` reads at `step`; the Enum is the one the computed flag reads. *>
fn bool? GameDataPatcher.set_quest_step(&self, String exp_name, String step)
{
	byml::Dict* exp = self.get(exp_name, BOOL_EXP);
	if (!exp) return false;
	byml::Array* first = formula_template(exp);
	if (!first) return false;
	if (first.items.len() < 2) return false;
	int128? enum_hash = first.items[1].as_int();
	if (catch enum_hash) return false;
	SaveDataRow? hit = self.index.get((ulong)enum_hash);
	if (catch hit)
	{
		self.progress.log("warning: quest for %s not recognised; skipped", exp_name);
		return false;
	}
	if (hit.kind != ENUM || !has_raw_value(hit.row, step))
	{
		self.progress.log("warning: quest for %s not recognised; skipped", exp_name);
		return false;
	}
	return self.set_enum_row(hit.row, step);
}

fn bool? GameDataPatcher.set_enum_row(&self, byml::Dict* row, String value)
{
	byml::Value current = row.get("DefaultValue") ?? byml::uint_value(0);
	byml::Value new_value = current.same_int_type(hash::murmur3_flag_hash(value));
	if (!current.exact_equals(new_value))
	{
		row.put("DefaultValue", new_value);
		self.changed += 1;
	}
	return true;
}

<* Starts Enum `name` (a challenge's Step_<name>) at `value`. *>
fn bool? GameDataPatcher.set_enum(&self, String name, String value)
{
	byml::Dict* row = self.get(name, ENUM);
	if (!row) return false;
	if (!has_raw_value(row, value))
	{
		self.progress.log("warning: %s has no value %s; skipped", name, value);
		return false;
	}
	return self.set_enum_row(row, value);
}

fn bool has_raw_value(byml::Dict* row, String value) @private
{
	byml::Array*? raw = row.get_array("RawValues");
	if (catch raw) return false;
	foreach (raw_value : raw.items)
	{
		if (try text = raw_value.as_string()) if (text == value) return true;
	}
	return false;
}

<* The Int holding how many of `actor` the player has (PouchData.<actor>), or null. *>
fn byml::Dict* GameDataPatcher.pouch_count_row(&self, String actor)
{
	SaveDataRow? hit = self.lookup(POUCH_STRUCT);
	if (catch hit) return null;
	if (hit.kind != STRUCT) return null;
	byml::Array*? members = hit.row.get_array("DefaultValue");
	if (catch members) return null;
	uint actor_hash = hash::murmur3_flag_hash(actor);
	// Zig: `member_value: ?i128`, set from the first member with the actor's hash (still null when it has no Value)
	int128? member_value = NO_SUCH_FLAG~;
	foreach (member_entry : members.items)
	{
		byml::Dict*? member = member_entry.as_dict();
		if (catch member) continue;
		if ((member.get_int("Hash") ?? -1) == actor_hash)
		{
			member_value = member.get_int("Value");
			break;
		}
	}
	if (catch member_value) return null;
	SaveDataRow? inner = self.index.get((ulong)member_value);
	if (catch inner) return null;
	if (inner.kind != STRUCT) return null;
	byml::Array*? inner_members = inner.row.get_array("DefaultValue");
	if (catch inner_members) return null;
	if (inner_members.items.len() != 1) return null;
	byml::Dict*? first = inner_members.items[0].as_dict();
	if (catch first) return null;
	int128? count_hash = first.get_int("Value");
	if (catch count_hash) return null;
	SaveDataRow? count = self.index.get((ulong)count_hash);
	if (catch count) return null;
	return count.kind == INT ? count.row : null;
}

<* A new save already owns one `actor`: its IsGet flag, plus its pouch count for pouch items. *>
fn bool? GameDataPatcher.grant_item(&self, String actor)
{
	String flag = string::format(self.allocator, "IsGet.%s", actor);
	bool ok = self.set_bool(flag, true)!;
	byml::Dict* row = self.pouch_count_row(actor);
	if (row)
	{
		byml::Value current = row.get("DefaultValue") ?? byml::int_value(0);
		if ((current.as_int() ?? 0) < 1)
		{
			row.put("DefaultValue", current.same_int_type(1));
			self.changed += 1;
		}
	}
	return ok;
}

<* Emits the changed save data (nothing when nothing changed). *>
fn void? GameDataPatcher.finish(&self, PatchSet* patches)
{
	if (self.changed == 0) return;
	byml::Value root_value = byml::dict_value(self.root);
	char[] data = byml::dump(self.allocator, &root_value, self.version, self.big_endian)!;
	patches.emit(self.rel, self.original, data, self.dictionary, true)!;
}

<* meta[key][index] += by (an array of sizes, one per save file). *>
fn void? grow_indexed(byml::Dict* meta, String key, sz index, int128 by) @private
{
	byml::Array* sizes = meta.get_array(key) ?? bytes::INVALID_DATA~!;
	if (index >= sizes.items.len()) return bytes::INVALID_DATA~;
	byml::Value size = sizes.items[index];
	int128 current = size.as_int() ?? bytes::INVALID_DATA~!;
	sizes.items[index] = size.same_int_type(current + by);
}

<* meta[key] += by. *>
fn void? grow_scalar(byml::Dict* meta, String key, int128 by) @private
{
	byml::Value size = meta.get(key) ?? bytes::INVALID_DATA~!;
	int128 current = size.as_int() ?? bytes::INVALID_DATA~!;
	meta.put(key, size.same_int_type(current + by));
}

fn void append_name(DString* list, String name) @private
{
	if (list.len() > 0) list.append(", ");
	list.append(name);
}

// ------------------------------------------------------------------------------------- probes of the save data

<* Pages of a probe's arena (Zig's ArenaAllocator grows by itself; DynamicArenaAllocator needs a page size). *>
const usz PROBE_ARENA_PAGE_SIZE @private = 1024 * 1024;

<*
 The unchanged save data, read once per world, for questions the generator asks before patching (does a flag exist,
 can a new save own an item). Kept in the World (`probe`).
*>
struct Probe
{
	Allocator gpa;
	DynamicArenaAllocator arena;
	Progress progress;
	GameDataPatcher patcher;
}

fn void free_probe(void* opaque) @private
{
	Probe* probe = opaque;
	Allocator gpa = probe.gpa;
	probe.arena.free();
	alloc::free(gpa, probe);
}

<* The world's save-data probe (read on first use). Zig: probeOf. *>
fn GameDataPatcher*? probe_of(World* game_world)
{
	if (game_world.probe)
	{
		Probe* existing = game_world.probe;
		return &existing.patcher;
	}
	Probe* probe = alloc::new(game_world.gpa, Probe);
	probe.gpa = game_world.gpa;
	probe.arena.init(game_world.gpa, PROBE_ARENA_PAGE_SIZE);
	probe.progress = progress::silent();
	defer catch free_probe(probe);
	Allocator arena = &probe.arena;
	String rel = game_world.find(arena, "GameData", "GameDataList")!;
	zstd::Decompressed decompressed = game_world.read_zs(arena, rel)!;
	probe.patcher = patcher_init(arena, rel, decompressed.data, decompressed.dictionary, &probe.progress)!;
	game_world.probe = probe;
	game_world.probe_deinit = &free_probe;
	return &probe.patcher;
}

<*
 The ResetTypeValue bit of a placed object's save key (Bool64bitKey) that lets the supply objects' reset system clear
 it, so the object comes back: the pots', grass' and lifted rocks' keys have it (88), the rupees' and chests' don't
 (24). Who clears it is the area's SupplyItemResetSystemActor (its Links name the pots it resets; its own key is set
 when one of them breaks), and not on entering the area again: a Longshot save after leaving Kakariko twice still had
 the broken pot's and its reset actor's keys (0.8.7 test, FIX087POTLOST).
*>
const int128 OBJECT_KEY_RESETS_BIT @private = 64;

<*
 The ResetTypeValue bit of the enemies' save keys (280 = 256 + 24: Tektites, Keese, Octoroks, Skulltulas...), whom the
 game brings back each time their area is entered again.
*>
const int128 OBJECT_KEY_RESETS_ON_AREA_ENTRY_BIT @private = 256;

<* Potsanity: how the save keys of the pots holding items were changed (change_pot_key_resets). *>
struct PotKeyResets
{
	<* keys that now stay set for good (an item lying in a pot's place) *>
	usz made_permanent;
	<* keys that now reset each time their area is entered again (a pot holding junk, or waiting for its item to be
	   owned) *>
	usz made_area_entry;
}

<*
 Potsanity: the save keys (Bool64bitKey, placement hashes) of the pots holding items, in one pass over the save data:
 - `permanent_keys` (an item lying in its pot's place) stay set for good once set: the resetting bit is cleared and the
   key leaves its area's reset group (AREA_RESET_GROUP_FIELD), so its row is a rupee's and the item stays gone once
   taken;
 - `area_entry_keys` (a pot holding junk or waiting for its item to be owned) reset each time their area is entered
   again, as an enemy's: the supply reset bit is swapped for the enemies' one. Why: a pot thrown into water, lava or
   off the map took its item with it, and the supply reset brings pots back only much later; such a pot now comes
   back with its item on the next visit (confirmed in-game, 0.8.7 test FIX087POTLOST).
 A key the save data doesn't list is skipped with a warning.
*>
fn PotKeyResets? change_pot_key_resets(World* game_world, PatchSet* patches, ulong[] permanent_keys, ulong[] area_entry_keys, Progress* progress)
{
	Allocator allocator = patches.allocator;
	String rel = game_world.find(allocator, "GameData", "GameDataList")!;
	Latest original = patches.read(rel)!;
	GameDataPatcher save_data = patcher_init(allocator, rel, original.data, original.dictionary, progress)!;
	PotKeyResets counts;
	foreach (key : permanent_keys)
	{
		if (change_supply_object_key_reset(&save_data, key, &permanent_reset_of, LEAVE_AREA_RESET_GROUP, progress)!) counts.made_permanent += 1;
	}
	foreach (key : area_entry_keys)
	{
		if (change_supply_object_key_reset(&save_data, key, &area_entry_reset_of, STAY_IN_AREA_RESET_GROUP, progress)!) counts.made_area_entry += 1;
	}
	save_data.finish(patches)!;
	return counts;
}

<*
 The save data row's field naming the area reset group a supply object's key is in (Bool64bitKey ExtraByte: 23 for the
 child Castle Town, 22 for the adult one...). Every pot, crate and grass key has one; nothing that stays gone for good
 does (chests, rupees, Gold Skulltulas, freestanding Pieces of Heart). The game clears a whole group's keys at once,
 whatever their ResetTypeValue: 0.8.9 test FIX089MKTTOKEN, a save had every child Castle Town pot, crate and pot reset
 key cleared together, the token spots' (made 24) with them, and only the keys without a group kept.
*>
const String AREA_RESET_GROUP_FIELD @private = "ExtraByte";

<* Whether a changed supply object key stays in its area's reset group (AREA_RESET_GROUP_FIELD). *>
enum AreaResetGroup @private
{
	STAY_IN_AREA_RESET_GROUP,
	LEAVE_AREA_RESET_GROUP,
}

<* A new ResetTypeValue made of an old one. *>
alias ResetTypeChange @private = fn int128(int128 reset_type_value);

<*
 Gives save key `key` the ResetTypeValue `new_value_of` makes of its own, when it has the supply reset bit, and takes
 it out of its area's reset group when asked. Whether it was changed.
*>
fn bool? change_supply_object_key_reset(GameDataPatcher* save_data, ulong key, ResetTypeChange new_value_of, AreaResetGroup area_reset_group, Progress* progress) @private
{
	SaveDataRow? hit = save_data.index.get(key);
	if (catch hit)
	{
		progress.log("warning: the save data has no key %d; that pot keeps the game's own coming back", key);
		return false;
	}
	if (hit.kind_name != OBJECT_KEY_KIND) return false;
	byml::Value? reset = hit.row.get("ResetTypeValue");
	if (catch reset) return false;
	int128? value = reset.as_int();
	if (catch value) return false;
	if ((value & OBJECT_KEY_RESETS_BIT) == 0) return false;
	hit.row.put("ResetTypeValue", reset.same_int_type(new_value_of(value)));
	if (area_reset_group == LEAVE_AREA_RESET_GROUP) hit.row.remove(AREA_RESET_GROUP_FIELD);
	save_data.changed += 1;
	return true;
}

<*
 The ResetTypeValue bit of the fountain fairies' save keys (25 = 24 + 1: the Obj_Fairy of the Graveyard's Shield grave
 and the Desert Colossus oasis), whom the game brings back. Without it the key is a rupee's (24).
*>
const int128 FOUNTAIN_FAIRY_KEY_COMES_BACK_BIT @private = 1;

<* What fountain_fairy_keys_kept_for_good did. *>
struct FountainFairyKeys
{
	<* fairies with a save key of their own that came back (the Graveyard's and the Colossus's), now kept for good *>
	usz made_permanent;
	<* fairies with no save key (the grottos' and Ganon's Castle's, which always come back), given one *>
	usz added;
}

<*
 Shuffle Fountain Fairies: every fountain fairy's item stays gone once taken, and its taking is in the save (so the
 Checklist's Track save sees it), by the save key of its placement (`keys`, placement hashes), which the item
 (pickups.fairy_actor, saved as a world item is) sets when taken:
   - a fairy with a key of its own (the Graveyard's and the Colossus's Obj_Fairy, ResetTypeValue 25) has the key's
     coming-back bit cleared: kept for good, as a freestanding rupee's (24);
   - a fairy without one (the grottos' and Ganon's Castle's, AlwaysRespawn: the game kept nothing of them, so their
     items were never in the save and came back every visit) gets a new Bool64bitKey row, a rupee's, put in hash
     order with the others. Why a row is enough: the save keeps only the keys that are set (a list ended by zero, not
     a slot per row), so no save size changes (MetaData stays).
 Not tested in-game yet.
*>
fn FountainFairyKeys? fountain_fairy_keys_kept_for_good(World* game_world, PatchSet* patches, ulong[] keys, Progress* progress)
{
	Allocator allocator = patches.allocator;
	String rel = game_world.find(allocator, "GameData", "GameDataList")!;
	Latest original = patches.read(rel)!;
	GameDataPatcher save_data = patcher_init(allocator, rel, original.data, original.dictionary, progress)!;
	FountainFairyKeys result;
	byml::Dict* data = save_data.root.get_dict("Data") ?? bytes::INVALID_DATA~!;
	byml::Array* key_rows = data.get_array(OBJECT_KEY_KIND) ?? bytes::INVALID_DATA~!;
	byml::Dict* kept_for_good_row = null;
	foreach (value : key_rows.items)
	{
		byml::Dict*? row = value.as_dict();
		if (catch row) continue;
		if ((row.get_int("ResetTypeValue") ?? -1) == OBJECT_KEY_KEPT_FOR_GOOD && !row.contains("ExtraByte"))
		{
			kept_for_good_row = row;
			break;
		}
	}
	if (!kept_for_good_row)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the save data has no placed object kept for good to copy")~;
	}
	foreach (key : keys)
	{
		if (try hit = save_data.index.get(key))
		{
			if (hit.kind_name != OBJECT_KEY_KIND)
			{
				progress.log("warning: the fountain fairy key %d is a %s in the save data; that fairy's item comes back", key, hit.kind_name);
				continue;
			}
			byml::Value? reset = hit.row.get("ResetTypeValue");
			if (catch reset) continue;
			int128? value = reset.as_int();
			if (catch value) continue;
			if ((value & FOUNTAIN_FAIRY_KEY_COMES_BACK_BIT) == 0) continue;
			hit.row.put("ResetTypeValue", reset.same_int_type(fountain_fairy_kept_gone_reset_of(value)));
			save_data.changed += 1;
			result.made_permanent += 1;
			continue;
		}
		byml::Dict* row = byml::dict_value(kept_for_good_row).clone(allocator).dict;
		row.put("Hash", (kept_for_good_row.get("Hash") ?? byml::uint64_value(0)).same_int_type(key));
		key_rows.items.insert_at(object_key_row_index_for(key_rows, key), byml::dict_value(row));
		save_data.index.set(key, { .kind = OTHER, .kind_name = OBJECT_KEY_KIND, .row = row });
		save_data.changed += 1;
		result.added += 1;
	}
	save_data.finish(patches)!;
	return result;
}

<* The save data's kind of the placed objects' keys, and the ResetTypeValue of one kept for good (a rupee's). *>
const String OBJECT_KEY_KIND @private = "Bool64bitKey";
const int128 OBJECT_KEY_KEPT_FOR_GOOD @private = 24;

<*
 Where a row with key `key` goes among the placed objects' rows, which the game lists by key, smallest first.
 Public for the tests.
*>
fn sz object_key_row_index_for(byml::Array* rows, ulong key)
{
	foreach (index, value : rows.items)
	{
		byml::Dict*? row = value.as_dict();
		if (catch row) continue;
		ulong row_key = (ulong)(row.get_int("Hash") ?? 0);
		if (row_key > key) return index;
	}
	return rows.items.len();
}

<* A fountain fairy's ResetTypeValue without its coming back: set for good once set. Public for the tests. *>
fn int128 fountain_fairy_kept_gone_reset_of(int128 value) => value & ~FOUNTAIN_FAIRY_KEY_COMES_BACK_BIT;

<* A supply object's ResetTypeValue without the supply reset: set for good once set, as a rupee's. Public for the tests. *>
fn int128 permanent_reset_of(int128 value) => value & ~OBJECT_KEY_RESETS_BIT;

<*
 A supply object's ResetTypeValue with the enemies' reset on entering the area instead of the supply reset. Public for
 the tests.
*>
fn int128 area_entry_reset_of(int128 value) => (value & ~OBJECT_KEY_RESETS_BIT) | OBJECT_KEY_RESETS_ON_AREA_ENTRY_BIT;

<*
 "IsGet.<actor>" in `buffer`, or a null String when it doesn't fit (Zig's 256-byte buffer (Zig's bufPrint
 failing, which these probes answer with false).
*>
fn String is_get_flag_name(char[] buffer, String actor) @private
{
	usz length = IS_GET_PREFIX.len + actor.len;
	if (length > buffer.len) return {};
	buffer[:IS_GET_PREFIX.len] = IS_GET_PREFIX[..];
	buffer[IS_GET_PREFIX.len:actor.len] = actor[..];
	return (String)buffer[:length];
}

<* Does the save data have an IsGet.<actor> flag (set the first time the item is owned)? *>
fn bool? is_get_exists(World* game_world, String actor)
{
	GameDataPatcher* probe = probe_of(game_world)!;
	char[FLAG_NAME_BUFFER_SIZE] flag_buffer;
	String flag = is_get_flag_name(&flag_buffer, actor);
	if (flag.ptr == null) return false;
	return probe.has_flag(flag);
}

<* Can the Adult Rolling Goron's flags be made (GameDataPatcher.add_rolling_goron_flags)? *>
fn bool? rolling_goron_fix_possible(World* game_world)
{
	GameDataPatcher* probe = probe_of(game_world)!;
	return probe.rolling_goron_flags_possible();
}

<* Is `name` a plain Bool save flag? *>
fn bool? bool_exists(World* game_world, String name)
{
	GameDataPatcher* probe = probe_of(game_world)!;
	return probe.is_bool(name);
}

<* Can a new save own `actor` through its IsGet flag and a PouchData count (GameDataPatcher.grant_item)? *>
fn bool? pouch_entry_exists(World* game_world, String actor)
{
	GameDataPatcher* probe = probe_of(game_world)!;
	char[FLAG_NAME_BUFFER_SIZE] flag_buffer;
	String flag = is_get_flag_name(&flag_buffer, actor);
	if (flag.ptr == null) return false;
	return probe.has_flag(flag) && probe.pouch_count_row(actor) != null;
}

// ----------------------------------------------------------------------------------------- the planned changes

enum ChangeKind : char
{
	BOOL_FLAG,
	INT_FLAG,
	QUEST,
	ENUM_VALUE,
	STRING_ARRAY,
	ITEM,
	NEW_EXP,
}

<*
 One save-data edit for the seed's settings.
 NOTE: Zig's defaults were `bool_value = true`; C3 structs have no field defaults, so a zeroed Change has
 `bool_value = false`. Build changes with the `*_change` functions below (or set `bool_value` yourself).
*>
struct Change
{
	ChangeKind kind;
	String flag;
	bool bool_value;
	long int_value;
	String text;
	String[] flags;
}

<* Bool `flag` starts at `value` (Zig: `.{ .kind = .bool_flag, .flag = flag }`, `true` by default). *>
fn Change bool_change(String flag, bool value = true) => { .kind = BOOL_FLAG, .flag = flag, .bool_value = value };
<* Int `flag` starts at `value`. *>
fn Change int_change(String flag, long value) => { .kind = INT_FLAG, .flag = flag, .bool_value = true, .int_value = value };
<* The quest read by computed flag `exp` starts at `step`. *>
fn Change quest_change(String exp, String step) => { .kind = QUEST, .flag = exp, .bool_value = true, .text = step };
<* Enum `name` starts at `value`. *>
fn Change enum_change(String name, String value) => { .kind = ENUM_VALUE, .flag = name, .bool_value = true, .text = value };
<* String64Array `name` starts at `value`. *>
fn Change string_array_change(String name, String value) => { .kind = STRING_ARRAY, .flag = name, .bool_value = true, .text = value };
<* A new save owns one `actor`. *>
fn Change item_change(String actor) => { .kind = ITEM, .flag = actor, .bool_value = true };
<* New computed flag `name` = any of the Bools `flags`. *>
fn Change new_exp_change(String name, String[] flags) => { .kind = NEW_EXP, .flag = name, .bool_value = true, .flags = flags };

alias ChangeList = List{Change};

fn String played(Allocator allocator, String scene) @private => string::format(allocator, "HavePlayedEvent.%s", scene);

<*
 The save-data edits for these settings, in the order they are applied. The array and the flag names it makes belong
 to `allocator` and are never freed one by one: pass an arena (or `tmem`).
*>
fn Change[] planned_changes(Allocator allocator, Settings* seed_settings, bool ocarina_bridge_patched)
{
	ChangeList out;
	out.init(allocator);
	bool forest_open_exit = seed_settings.is(OPEN_FOREST, "closed_deku") || seed_settings.is(OPEN_FOREST, "open");
	// Kokiri boy / invisible wall at the forest exit is gone
	if (forest_open_exit) out.push(bool_change(FOREST_EXIT, false));
	// Mido no longer blocks the path to the Deku Tree
	if (seed_settings.is(OPEN_FOREST, "open")) out.push(bool_change(FOREST_MIDO, false));
	if (seed_settings.is(OPEN_ZORA, "open"))
	{
		// King Zora has already read Ruto's letter and moved aside
		foreach (flag : ZORA_OPEN) out.push(bool_change(flag));
		out.push(quest_change(ZORA_OPEN_QUEST_EXP, ZORA_OPEN_QUEST_STEP));
	}
	// Door of Time quest starts at the step the open door follows
	if (seed_settings.is(OPEN_DOOR, "open") && !seed_settings.flag(SKIP_CHILD_ZELDA)) out.push(enum_change(DOOR_QUEST_ENUM, DOOR_QUEST_STEP));
	// and the door's own opened flag, so it is open before Zelda is met too
	if (seed_settings.is(OPEN_DOOR, "open")) out.push(bool_change(DOOR_OPENED_FLAG));
	// Kakariko's Death Mountain gate starts open
	if (seed_settings.is(OPEN_DMT, "open")) out.push(bool_change(DMT_GATE_OPEN));
	// a new save owns Epona (the horse list the race fills); Epona's Song calls her
	if (seed_settings.flag(SKIP_EPONA_RACE)) out.push(string_array_change(EPONA_OWNED_LIST, EPONA_ACTOR));
	// the Happy Mask Shop's quest is done: every mask sold and paid for, the shop lends them all
	if (seed_settings.flag(SKIP_MASK_QUEST))
	{
		out.push(enum_change(MASK_QUEST_ENUM, MASK_QUEST_COMPLETE_STEP));
		foreach (flag_name : MASK_QUEST_DONE_FLAGS) out.push(bool_change(flag_name));
	}
	if (seed_settings.flag(SKIP_STORY_SCENES))
	{
		foreach (scene : AREA_INTROS) out.push(bool_change(played(allocator, scene)));
		// the Lake Hylia intros are what put Kaepora on the lake for his optional ride
		out.push(bool_change("Npc_Kaepora_LakeHrl_Appeared_FromValley"));
		foreach (location : AREA_INTRO_VISITS)
		{
			out.push(bool_change(string::format(allocator, "IsVisitLocation.%s", location)));
		}
	}
	if (seed_settings.is(MAPS_COMPASSES, "start_with"))
	{
		String[2] map_and_compass = { "IsGetMap", "IsGetCompass" };
		foreach (dungeon : MAP_DUNGEONS)
		{
			foreach (field : map_and_compass)
			{
				out.push(bool_change(string::format(allocator, "DungeonInfo.%s.%s", dungeon, field)));
			}
		}
	}
	// Small Keys: Removed / Boss Keys: Removed. A dungeon's keys are in its DungeonInfo save entry: SmallKeyNum (held,
	// what the locked doors use), SmallKeyTotalNum (found) and IsGetBossKey. A new save starts with all of them, so
	// every door opens as if the keys were found (an extra key is harmless). As OotrR does
	// (key_adapter.start_dungeon_values).
	if (seed_settings.is(SMALL_KEYS, "remove"))
	{
		String[2] key_counts = { "SmallKeyNum", "SmallKeyTotalNum" };
		foreach (dungeon : logic::KEY_DUNGEONS)
		{
			foreach (field : key_counts)
			{
				out.push(int_change(string::format(allocator, "DungeonInfo.%s.%s", dungeon.folder, field), dungeon.keys));
			}
		}
	}
	if (seed_settings.is(BOSS_KEYS, "remove"))
	{
		foreach (dungeon : logic::KEY_DUNGEONS)
		{
			if (!dungeon.has_boss_key) continue;
			out.push(bool_change(string::format(allocator, "DungeonInfo.%s.IsGetBossKey", dungeon.folder)));
		}
	}
	if (seed_settings.flag(SHUFFLE_OCARINAS) && !ocarina_bridge_patched)
	{
		// Fallback when the bridge trigger couldn't be patched (qol.patch_ocarina_bridge): mark Saria's goodbye as seen
		// so the trigger never fires. Side effect: Saria's forest schedule treats her as gone from the start.
		String[2] goodbye_scenes = { "Dm_Kokiri_0150", "Dm_Kokiri_0155" };
		foreach (scene : goodbye_scenes) out.push(bool_change(played(allocator, scene)));
	}
	if (seed_settings.flag(SKIP_CHILD_ZELDA))
	{
		foreach (quest : SKIP_ZELDA_QUESTS) out.push(quest_change(quest.exp, quest.step));
		foreach (scene : SKIP_ZELDA_PLAYED) out.push(bool_change(played(allocator, scene)));
		foreach (flag : SKIP_ZELDA_FLAGS) out.push(bool_change(flag));
		foreach (actor : SKIP_ZELDA_ITEMS) out.push(item_change(actor));
	}
	if (seed_settings.flag(SKIP_KAEPORA))
	{
		foreach (scene : KAEPORA_SCENES) out.push(bool_change(played(allocator, scene)));
		foreach (flag : SKIP_ZELDA_FLAGS) out.push(bool_change(flag));
		foreach (actor : SKIP_ZELDA_ITEMS) out.push(item_change(actor));
		if (!seed_settings.flag(SKIP_CHILD_ZELDA)) out.push(quest_change(KAEPORA_QUEST.exp, KAEPORA_QUEST.step));
	}
	// Hyrule Field uses a "first visit" light table (the sun pinned at one angle) until this flag is set, which vanilla
	// does in Saria's bridge goodbye after the Deku Tree. Leaving the forest early kept the sun frozen.
	if (forest_open_exit || seed_settings.flag(SHUFFLE_OCARINAS) || seed_settings.flag(SKIP_CHILD_ZELDA))
	{
		out.push(bool_change("HyruleField_ChangeENV"));
	}
	// every seed: a new game starts outside the shop (faststart.start_outside), Saria's wake-up already done
	foreach (flag : SARIA_INTRO) out.push(bool_change(flag));
	out.push(bool_change("HavePlayedEvent.Dm_Kokiri_0030"));
	if (seed_settings.flag(SKIP_DEKU_TALK) && seed_settings.is(OPEN_FOREST, "open"))
	{
		foreach (flag : DEKU_TREE_TALK_FLAGS) out.push(bool_change(flag));
		foreach (step : DEKU_TREE_TALK_STEPS) out.push(enum_change(step.name, step.value));
	}
	if (seed_settings.flag(SKIP_GANON_TRIALS))
	{
		foreach (trial : GANON_TRIALS)
		{
			out.push(bool_change(string::format(allocator, "InsideGanonCastle_Dungeon_BarrierRemove_%s", trial)));
			out.push(bool_change(string::format(allocator, "HavePlayedEvent.InsideGanonCastle_Dungeon_BarrierRemove_%s", trial)));
		}
		// no trial barriers left; the tower barrier is gone
		out.push(int_change("InsideGanonCastle_Dungeon_Barrier_Count", 0));
		out.push(bool_change("InsideGanonCastle_IsAllBarrierClear"));
		// the barrier-dispel scene that follows the last trial: the tower's lift only works once it has played
		out.push(bool_change("HavePlayedEvent.Dm_InsideGanonCastle_0090"));
	}
	// true when you own the Fairy Ocarina or the Ocarina of Time (replaces the met-Zelda check)
	if (seed_settings.flag(SARIA_SONG_OCARINA)) out.push(new_exp_change(SARIA_GATE_NEW, &ocarina_flags_storage));
	return out.array_view();
}

<* OCARINA_FLAGS as a global, so a Change can point at it (a constant array has no address). *>
String[2] ocarina_flags_storage @private = OCARINA_FLAGS;

<* A computed flag for a shuffled shop shelf with a story condition (GameDataPatcher.add_shop_presence). *>
struct ShopPresence
{
	String name;
	String condition;
	bool negated;
	String owned;
}

<*
 Applies the seed's save-data edits. `start_items`: actors a new save already owns (Skip Child Zelda);
 `shop_presences`: computed flags for shuffled shelves with a story condition; `test_changes`: a test plan's quest
 steps, flags and cutscenes (applied last). Returns false when the Saria gate flag or the bridge could not be made
 (the caller warns). `allocator` should be an arena (or the patch set's scratch): the save data tree is built in it.
*>
fn bool? apply(Allocator allocator, World* game_world, PatchSet* patches, Settings* seed_settings, Progress* progress,
	bool ocarina_bridge_patched, String[] start_items, ShopPresence[] shop_presences, Change[] test_changes)
{
	String rel = game_world.find(allocator, "GameData", "GameDataList")!;
	Latest original = patches.read(rel)!;
	GameDataPatcher save_data = patcher_init(allocator, rel, original.data, original.dictionary, progress)!;
	bool ok = true;
	foreach (presence : shop_presences)
	{
		// the shelf's Presence already names this flag: without it the shelf would be broken
		if (!save_data.add_shop_presence(presence.name, presence.condition, presence.negated, presence.owned)!)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "shop shelf condition %s could not be made", presence.name)~;
		}
	}
	foreach (actor : start_items)
	{
		if (!save_data.grant_item(actor)!) progress.log("warning: could not give %s at the start", actor);
	}
	// a test plan's changes come last, so they win over what the settings set (teststart checked each one)
	Change[] settings_changes = planned_changes(allocator, seed_settings, ocarina_bridge_patched);
	Change[][2] change_groups = { settings_changes, test_changes };
	foreach (changes : change_groups)
	{
		foreach (change : changes)
		{
			switch (change.kind)
			{
				case BOOL_FLAG: save_data.set_bool(change.flag, change.bool_value)!;
				case INT_FLAG: save_data.set_int(change.flag, change.int_value)!;
				case QUEST: save_data.set_quest_step(change.flag, change.text)!;
				case ENUM_VALUE: save_data.set_enum(change.flag, change.text)!;
				case STRING_ARRAY: save_data.set_string_array(change.flag, change.text)!;
				case ITEM: save_data.grant_item(change.flag)!;
				case NEW_EXP: ok = save_data.add_bool_exp_any(change.flag, change.flags)! || save_data.has_flag(change.flag);
			}
		}
	}
	// Hardcore: Start With One Heart. Both the life and the max life a new save starts with (hardcore says which
	// entries); a test plan's own flags above may still set the life
	if (seed_settings.flag(HARDCORE_ONE_HEART_START))
	{
		bool max_life_set = save_data.set_int_by_hash(hardcore::MAX_LIFE_FLAG_HASH, hardcore::ONE_HEART_START_LIFE)!;
		bool life_set = save_data.set_int(hardcore::CURRENT_LIFE_FLAG, hardcore::ONE_HEART_START_LIFE)!;
		if (!max_life_set || !life_set)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "Start With One Heart: the save data's life entries aren't as expected")~;
		}
	}
	// Hardcore: Death Erases the Save marks a dead save with a saved flag of its own (hardcore)
	if (seed_settings.flag(HARDCORE_DELETE_SAVE_ON_DEATH))
	{
		if (!save_data.add_saved_bool(hardcore::SAVE_IS_DEAD_FLAG, false)!)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", hardcore::SAVE_IS_DEAD_FLAG)~;
		}
		// and counts the deaths in the account's option.sav, the file the game writes on the way to the title screen
		if (!save_data.add_saved_int_in_file(hardcore::DEATH_COUNT_FLAG, hardcore::DEATH_COUNT_SAVE_FILE_INDEX)!)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", hardcore::DEATH_COUNT_FLAG)~;
		}
	}
	if (!seed_settings.is(RAINBOW_BRIDGE, "vanilla"))
	{
		BridgeNeeds needs = bridge_needs_of(seed_settings.choice(RAINBOW_BRIDGE), seed_settings.integer(BRIDGE_MEDALLIONS), seed_settings.integer(BRIDGE_TOKENS));
		if (!save_data.rainbow_bridge(needs)!) ok = false;
	}
	// every seed: the adult Rolling Goron can still be stopped after the Fire quest moved past him
	// (qol.patch_rolling_goron_schedule, which only runs when rolling_goron_fix_possible says these can be made)
	if (!save_data.add_rolling_goron_flags()!)
	{
		progress.log("warning: Rolling Goron: Fire quest flags not as expected; he can't be stopped after the quest moves on");
	}
	// Shuffle Dampe's Dig Spots: a saved flag per dig spot, set by its first dig (qol.dampe_prize_at_shield_grave)
	if (seed_settings.flag(SHUFFLE_DAMPE_DIG_SPOTS))
	{
		foreach (spot : event_locations::dampe_dig_spots)
		{
			if (!save_data.add_saved_bool(spot.dug_flag, false)!)
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", spot.dug_flag)~;
			}
		}
	}
	// every seed: each Great Fairy fountain remembers its own reward (great_fairy_rewards)
	foreach (fountain : great_fairy_rewards::FOUNTAINS)
	{
		if (!save_data.add_saved_bool(fountain.reward_given_flag, false)!)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", fountain.reward_given_flag)~;
		}
	}
	save_data.finish(patches)!;
	return ok;
}
