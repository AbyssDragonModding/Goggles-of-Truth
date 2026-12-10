//! Edits to the default save data (GameData/GameDataList), applied when a new file is started.
//!
//! GameData entries are keyed by MurmurHash3 (seed 0) of the flag name, e.g.
//! "KokiriForest_Npc_Kokiri_007_Child_Blocker_00". Plain Bool/Int defaults are changed directly; computed BoolExp
//! flags are formulas over other flags ([opcode, hash] lists in reverse Polish order).

const std = @import("std");
const byml = @import("../formats/byml.zig");
const hash = @import("../core/hash.zig");
const settings_mod = @import("../settings/settings.zig");
const world_mod = @import("../game/world.zig");
const logic = @import("../logic/logic.zig");
const patchset = @import("patchset.zig");
const great_fairy_rewards = @import("great_fairy_rewards.zig");
const hardcore = @import("hardcore.zig");
const Progress = @import("../core/Progress.zig");
const Allocator = std.mem.Allocator;
const Settings = settings_mod.Settings;
const PatchError = patchset.PatchError;

const mm3 = hash.mm3;

// ---- opening flags
/// Kokiri boy at the forest exit
pub const forest_exit = "KokiriForest_Npc_Kokiri_007_Child_Blocker_00";
/// Mido in front of the Deku Tree
pub const forest_mido = "KokiriForest_Npc_Kokiri_Mido_Child_Blocker";
/// King Zora reads Ruto's letter and moves
pub const zora_open = [_][]const u8{ "HavePlayedEvent.Dm_Zora_0010", "Get_StoneOfWater_ReadRutoLetter", "Get_StoneOfWater_TalkedZoraAboutRutoLetter" };
/// King Zora's position and talk follow the Zora quest, not those flags: his pack reads
/// Get_StoneOfWater_IsAfter_Step06_Exp, and showing him the letter moves the quest to Step07 before Dm_Zora_0010.
pub const zora_open_quest_exp = "Get_StoneOfWater_IsAfter_Step06_Exp";
pub const zora_open_quest_step = "Step07";
/// Door of Time: Open (door.zig) opens the door from quest step Ready on. A new save starts the quest at NotReady,
/// so the door stayed shut for a player who went straight to the Temple of Time (0.5.0 test seed 5).
pub const door_quest_enum = "Step_DoorOfTime";
pub const door_quest_step = "Ready";
/// The door's own saved flag, set when the Song of Time opens it (DoorOfTime Event53); the door's logic module opens it
/// for this flag OR the quest step (Logic/Market_Common_f252: OperateORFixInputTrue). The quest step alone didn't do:
/// the DoorOfTime quest only runs once Goto_HyruleCastle is complete (RSDB Challenge DependFlagName), so with Zelda not
/// met yet the door stayed shut (0.8.3 test report: "check Zelda, this will allow the door to open"). The adult start
/// already set it.
pub const door_opened_flag = "Market_Child_TimeTempleDoor_Opened";
/// The Kakariko gate soldier sets this when shown Zelda's Letter.
pub const dmt_gate_open = "Npc_Hylia_Soldier_003_GateOpen";
/// Skip Epona Race: a horse is yours when its actor is in OwnedHorseList.ActorName (entry 0, as Ingo's race leaves
/// it). The game reads the list when a save loads, so the new save starts with it.
pub const epona_owned_list = "OwnedHorseList.ActorName";
pub const epona_actor = "Animal_Epona_Adult";

const QuestStep = struct { exp: []const u8, step: []const u8 };

/// Skip Child Zelda: quest progress is an Enum per challenge (found through a computed flag that reads it).
pub const skip_zelda_quests = [_]QuestStep{
    .{ .exp = "Goto_HyruleCastle_IsCompleted_Exp", .step = "Complete" },
    .{ .exp = "DoorOfTime_IsAfter_Step02_Exp", .step = "Step02" },
    .{ .exp = "Get_StoneOfFire_IsCompleted_Exp", .step = "KakarikoVillageNpc" },
};
/// ...and the quest's scenes count as already seen, so none of them (or the step it would set) plays later.
pub const skip_zelda_played = [_][]const u8{
    "Goto_HyruleCastle_EntryMarket", "HyruleCastle_Goto_HyruleCastle_MeetZelda", "Dm_HrlField_0000", "Dm_HrlField_0005",
    "Dm_HrlField_0010",              "Dm_HrlCastle_0005",                        "Dm_HrlCastle_0020", "Dm_HrlCastle_0030",
    "Dm_HrlCastle_0035",             "Dm_HrlCastle_0045",                        "Dm_HrlCastle_0050", "Dm_HrlCastle_0060",
    "Dm_MelodyGet_Zelda",            "Dm_HrlField_0020",
};
/// What Kaepora's flow sets on the way: the quest menu opens, the field entrance counts as reached, and the amiibo
/// pouch entry is handed out.
pub const skip_zelda_flags = [_][]const u8{ "UI_IsFinishChallengeMenuOpenEvent", "HyruleField_ArriveEntrance" };
pub const skip_zelda_items = [_][]const u8{"Pouch_Amiibo"};
/// Skip Kaepora Gaebora: his forced first talks, each started only while HavePlayedEvent.<scene> is False.
pub const kaepora_scenes = [_][]const u8{
    "Dm_LostWood_0000", "Dm_LostWood_0010", "Dm_HrlField_0000", "Dm_HrlField_0005", "Dm_HrlField_0010", "Dm_HrlField_0030",
    "Dm_HrlField_0040", "Dm_HrlField_0050", "Dm_HrlCastle_0000", "Dm_ZoraRiver_0000", "Dm_ZoraRiver_0005",
};
/// His first talk also moves Goto_HyruleCastle to Step02; the Market's entry event only fires at exactly that step.
pub const kaepora_quest = QuestStep{ .exp = "Goto_HyruleCastle_IsCompleted_Exp", .step = "Step02" };
/// Skip Saria's opening scene: her wake-up and walk count as seen, the door and talk flags she sets are on, and
/// the area banner's visit flag is on so the pause map still works.
pub const saria_intro = [_][]const u8{
    "HavePlayedEvent.Dm_Kokiri_0045", "HavePlayedEvent.Dm_Kokiri_0050", "HavePlayedEvent.Dm_Kokiri_0060",
    "KokiriForest_LinkHouseDoor_Open", "HaveTalked.Npc_Kokiri_Saria_Child", "IsVisitLocation.KokiriForest",
};
/// Skip the Great Deku Tree's Talk with Mido gone (Open Forest): the state his arrival talk leaves.
pub const deku_tree_talk_flags = [_][]const u8{ "HavePlayedEvent.Dm_Kokiri_0070", "KokiriForest_Meet_DekuTree_OpenDekuTreeMouth" };
const EnumStep = struct { name: []const u8, value: []const u8 };
pub const deku_tree_talk_steps = [_]EnumStep{
    .{ .name = "Step_Meet_DekuTree", .value = "Complete" },
    .{ .name = "Step_Get_StoneOfForest", .value = "GoInside" },
};

/// Skip Mask Shop Quest: the Happy Mask Shop's quest (Step_SubEvent_MaskSalesman: Ready, UntilRentMaskOfKeaton,
/// Step01 ... Step08, Complete) is complete. The shop owner's flow (Npc_Hylia_023_Shop_Child) only sets Complete
/// after the Bunny Hood is paid for, so Complete means all four masks were sold and paid for. Every shelf spot
/// (HappyMaskShop_HasMask_<mask>) reads "past a step" (Complete is past all of them) and the mask not being in the
/// pouch (PouchData.Armor_Child_Mask_<mask>.StockNum == 0), so a new save with no mask in hand sees every mask; the
/// Keaton Mask's spot reads the Kakariko gate instead (Npc_Hylia_Soldier_003_GateOpen), as in vanilla.
pub const mask_quest_enum = "Step_SubEvent_MaskSalesman";
pub const mask_quest_complete_step = "Complete";
/// What the quest leaves behind besides its step:
/// - HappyMaskShop_FirstTimeTalk: the shop's first talk is over. Not set, the first talk would move the quest to
///   UntilRentMaskOfKeaton again (its step change only skips a completed quest, but the talk would still play).
/// - IsAfterSell_Mask_Bunny: the running man bought the Bunny Hood (Sell_MaskOfBunny); child and adult running man
///   talk as after the sale.
/// The other sale flags are reset to their defaults by the sales themselves (the sellers' FirstTalk flags) or are
/// scene-only (NPC_SkullKid_Delete), and the payment talks are dialogue-only, so they stay as a new save has them.
/// The Skull Kid's Piece of Heart (Saria's Song) doesn't read the quest, so it stays a check.
pub const mask_quest_done_flags = [_][]const u8{ "HappyMaskShop_FirstTimeTalk", "IsAfterSell_Mask_Bunny" };

pub const pouch_struct = "PouchData";

/// Dungeon map / compass ownership: DungeonInfo.<dungeon>.IsGetMap / .IsGetCompass
pub const map_dungeons = [_][]const u8{
    "InsideTheDekuTree", "DodongoCavern", "InsideJabuJabuBelly", "ForestTemple",    "FireTemple",
    "WaterTemple",       "ShadowTemple",  "SpiritTemple",        "BottomOfTheWell", "IceCavern",
};

/// Saria's Song: the meadow trigger normally checks DoorOfTime_IsAfter_Step01_Exp (met Zelda). A new computed flag
/// "owns an ocarina" replaces that check (qol.patchSariaSong).
pub const saria_gate_old = "DoorOfTime_IsAfter_Step01_Exp";
pub const saria_gate_new = "Rando_HasOcarina_Exp";
pub const ocarina_flags = [_][]const u8{ "IsGet.Item_Ocarina_Fairy", "IsGet.Item_Ocarina_Time" };

/// Adult Rolling Goron (qol.patchRollingGoronSchedule): the Fire quest's own "past StopDaruniaJr" check, a new
/// "past TalkDaruniaJr" check made the same way, and "he still owes his Goron Tunic although the quest has moved past
/// him" = he exists AND NOT his talk finished AND past TalkDaruniaJr. "Talk finished" is SageOfFire_Step02_DoorOpen,
/// set right after the tunic (SageOfFire:Step02_DoorOpen, Darunia's statue moves). Not his "first talk" flag
/// (SageOfFire_Step02_DaruniaJr_FirstTalked): the first talk's "he keeps crying" answer sets it without the tunic,
/// and with it the stop-and-talk was gone for good (0.8.6 test seed FIX086GORON, second try).
pub const fire_quest_past_stop_exp = "SageOfFire_IsAfter_StopDaruniaJr_Exp";
pub const fire_quest_past_talk_exp = "Rando_SageOfFire_IsAfter_TalkDaruniaJr_Exp";
pub const rolling_goron_pending_exp = "Rando_RollingGoron_StopPending_Exp";
const rolling_goron_exists = "SageOfFire_GenerateDaruniaJr";
const rolling_goron_talk_finished = "SageOfFire_Step02_DoorOpen";
const fire_quest_stop_step = "StopDaruniaJr";
const fire_quest_talk_step = "TalkDaruniaJr";

/// First-arrival intro scenes whose arrival entry does nothing else (no quest step, flag or sub-flow): their "played"
/// flag only feeds the entrance check. (The others are skipped inside their arrival flow: storyskip.zig.)
pub const area_intros = [_][]const u8{
    "Dm_LakeHrl_0000",  "Dm_ZoraFountain_0000", "Dm_GanonCastle_0000", "Dm_LostWood_0010",   "Dm_Kakariko_0000",
    "Dm_Graveyard_0000", "Dm_HrlCastle_0000",   "Dm_Gerudo_0000",      "Dm_GerudoValley_0000", "Goto_ZoraRiver",
    "Goto_KakarikoWells", "Goto_FireTemple",    "Goto_SpritTemple",
};
/// Those intros are also where their areas are first "visited" (each opens its area's name banner), so skipping
/// them marks the areas as visited.
pub const area_intro_visits = [_][]const u8{
    "LakeHylia",    "ZoraFountain", "GanonCastle",  "KakarikoVillage", "Graveyard",  "HyruleCastle",
    "GerudoFortress", "GerudoValley", "ZoraRiver", "BottomOfTheWell", "FireTemple", "SpiritTemple",
};

// ---- Rainbow Bridge Requirement (GameDataPatcher.rainbowBridge)
pub const bridge_medallions = [_][]const u8{
    "IsGet.Item_Medal_Forest", "IsGet.Item_Medal_Fire", "IsGet.Item_Medal_Water",
    "IsGet.Item_Medal_Shadow", "IsGet.Item_Medal_Spirit", "IsGet.Item_Medal_Light",
};
pub const bridge_stones = [_][]const u8{ "IsGet.Item_Stone_Forest", "IsGet.Item_Stone_Fire", "IsGet.Item_Stone_Water" };
pub const bridge_bow = "IsGet.Weapon_Range_Bow";
pub const bridge_light_arrows = "IsGet.Item_Arrow_Light";
pub const token_count = "PouchData.Item_Token_Gold.StockNum";
/// the castle quest's own "past Step01" check
pub const bridge_quest_exp = "Defeat_Ganon_IsAfter_Step01_Exp";
/// the requirement + Bow + Light Arrows
pub const bridge_exp = "Rando_Bridge_Exp";
/// counted into by the altar's status line (bridgetext.zig)
/// the altar's counts: the requirement, the Bow, the Light Arrows, and a second requirement (All Tokens, Medallions &
/// Stones: its tokens)
pub const bridge_status_ints = [_][]const u8{ "Rando_Bridge_Count", "Rando_Bridge_Bow", "Rando_Bridge_LightArrows", "Rando_Bridge_Count2" };

/// What a Rainbow Bridge Requirement asks for (its Random rolled before, settings/randomize.zig): a Medallion count,
/// all three Spiritual Stones, a token count, or several at once (the "All" requirements). Null parts aren't asked.
pub const BridgeNeeds = struct {
    medallions: ?i64 = null,
    stones: bool = false,
    tokens: ?i64 = null,

    pub fn of(mode: []const u8, medallion_count: i64, tokens_needed: i64) BridgeNeeds {
        const all_tokens: i64 = 100;
        if (std.mem.eql(u8, mode, "medallions")) return .{ .medallions = medallion_count };
        if (std.mem.eql(u8, mode, "stones")) return .{ .stones = true };
        if (std.mem.eql(u8, mode, "tokens")) return .{ .tokens = tokens_needed };
        if (std.mem.eql(u8, mode, "all_tokens")) return .{ .tokens = all_tokens };
        if (std.mem.eql(u8, mode, "rewards")) return .{ .medallions = 6, .stones = true };
        if (std.mem.eql(u8, mode, "everything")) return .{ .medallions = 6, .stones = true, .tokens = all_tokens };
        return .{};
    }

    pub fn any(self: BridgeNeeds) bool {
        return self.medallions != null or self.stones or self.tokens != null;
    }
};
/// the longest computed flag in the game
pub const bridge_max_entries = 26;

/// Skip Ganon's Trials: each trial's barrier flag and its scene's played flag.
pub const ganon_trials = [_][]const u8{ "Forest", "Fire", "Water", "Shadow", "Spirit", "Light" };

// ------------------------------------------------------------------------------------------- the patcher

/// A save flag's kind, as GameDataList groups its rows.
pub const RowKind = enum { Bool, BoolExp, Int, Enum, Struct, String64Array, other };

const Row = struct {
    kind: RowKind,
    kind_name: []const u8,
    row: *byml.Dict,
};

fn rowKind(name: []const u8) RowKind {
    return std.meta.stringToEnum(RowKind, name) orelse .other;
}

pub const GameDataPatcher = struct {
    allocator: Allocator,
    progress: *Progress,
    rel: []const u8,
    original: []const u8,
    dictionary: ?[]const u8,
    version: u16,
    big_endian: bool,
    root: *byml.Dict,
    index: std.AutoHashMap(u64, Row),
    changed: usize = 0,

    const Self = @This();

    /// Reads the save data's defaults (`original`: GameData/GameDataList, decompressed). Allocate with an arena.
    pub fn init(allocator: Allocator, rel: []const u8, original: []const u8, dictionary: ?[]const u8, progress: *Progress) PatchError!Self {
        const doc = try byml.load(allocator, original);
        const root = (doc.root orelse return error.InvalidData).asDict() orelse return error.InvalidData;
        var self = Self{
            .allocator = allocator,
            .progress = progress,
            .rel = rel,
            .original = original,
            .dictionary = dictionary,
            .version = doc.version,
            .big_endian = doc.big_endian,
            .root = root,
            .index = std.AutoHashMap(u64, Row).init(allocator),
        };
        const data = root.getDict("Data") orelse return error.InvalidData;
        for (data.entries.items) |kind_entry| {
            const rows = kind_entry.value.asArray() orelse continue;
            for (rows.items.items) |r| {
                const row = r.asDict() orelse continue;
                const h = row.getInt("Hash") orelse continue;
                self.index.put(@truncate(@as(u128, @bitCast(h))), Row{ .kind = rowKind(kind_entry.key), .kind_name = kind_entry.key, .row = row }) catch return error.OutOfMemory;
            }
        }
        return self;
    }

    fn lookup(self: *const Self, name: []const u8) ?Row {
        return self.index.get(mm3(name));
    }

    /// The row of flag `name` if it is of kind `kind`; a warning otherwise.
    fn get(self: *Self, name: []const u8, kind: RowKind) ?*byml.Dict {
        const hit = self.lookup(name);
        if (hit == null or hit.?.kind != kind) {
            self.progress.log("warning: save flag {s} not found as {s}; skipped", .{ name, @tagName(kind) });
            return null;
        }
        return hit.?.row;
    }

    /// Like get, without the warning.
    fn find(self: *const Self, name: []const u8, kind: RowKind) ?*byml.Dict {
        const hit = self.lookup(name) orelse return null;
        return if (hit.kind == kind) hit.row else null;
    }

    pub fn hasFlag(self: *const Self, name: []const u8) bool {
        return self.lookup(name) != null;
    }

    /// The kind of save flag `name`, or null when the save data has no such flag (test plans check their flags).
    pub fn flagKind(self: *const Self, name: []const u8) ?RowKind {
        const hit = self.lookup(name) orelse return null;
        return hit.kind;
    }

    /// The value names of Enum flag `name` ("NotReady", "Ready", "Step01"... for a quest's Step_<quest>), or null when
    /// there is no such Enum.
    pub fn enumValueNames(self: *const Self, name: []const u8) ?[]const byml.Value {
        const row = self.find(name, .Enum) orelse return null;
        const raw = row.getArray("RawValues") orelse return null;
        return raw.items.items;
    }

    pub fn isBool(self: *const Self, name: []const u8) bool {
        return self.find(name, .Bool) != null;
    }

    pub fn setBool(self: *Self, name: []const u8, value: bool) PatchError!bool {
        const row = self.get(name, .Bool) orelse return false;
        const current = if (row.get("DefaultValue")) |v| v.isTruthy() else false;
        if (current != value) {
            try row.put(self.allocator, "DefaultValue", .{ .bool = value });
            self.changed += 1;
        }
        return true;
    }

    /// Starts String64Array `name` at `value` (an array row has one DefaultValue for all its entries).
    pub fn setStringArray(self: *Self, name: []const u8, value: []const u8) PatchError!bool {
        const row = self.get(name, .String64Array) orelse return false;
        const current = row.getString("DefaultValue") orelse "";
        if (!std.mem.eql(u8, current, value)) {
            try row.put(self.allocator, "DefaultValue", .{ .string = value });
            self.changed += 1;
        }
        return true;
    }

    pub fn setInt(self: *Self, name: []const u8, value: i64) PatchError!bool {
        const row = self.get(name, .Int) orelse return false;
        return self.setIntRowDefault(row, value);
    }

    /// Like setInt, for an Int entry known only by its hash (the save data names some entries by hash alone, such
    /// as Link's max life, hardcore.max_life_flag_hash). False, with a warning, when there is no such Int entry.
    pub fn setIntByHash(self: *Self, flag_hash: u64, value: i64) PatchError!bool {
        const hit = self.index.get(flag_hash);
        if (hit == null or hit.?.kind != .Int) {
            self.progress.log("warning: save entry 0x{x:0>8} not found as Int; skipped", .{flag_hash});
            return false;
        }
        return self.setIntRowDefault(hit.?.row, value);
    }

    fn setIntRowDefault(self: *Self, row: *byml.Dict, value: i64) PatchError!bool {
        const current = row.get("DefaultValue") orelse byml.Value{ .int = 0 };
        if ((current.asInt() orelse 0) != value) {
            try row.put(self.allocator, "DefaultValue", current.sameIntType(value));
            self.changed += 1;
        }
        return true;
    }

    /// The first value pair of a computed flag (its element types are copied for new entries).
    fn template(row: *byml.Dict) ?*byml.Array {
        const values = row.getArray("Values") orelse return null;
        if (values.items.items.len == 0) return null;
        return values.items.items[0].asArray();
    }

    /// One [opcode, value] (or [opcode]) entry, with the element types of the template entry.
    fn entry(self: *Self, tmpl: *byml.Array, op: i64, value: ?byml.Value) PatchError!byml.Value {
        const a = try byml.Array.create(self.allocator);
        const op_type = tmpl.items.items[0];
        try a.append(self.allocator, op_type.sameIntType(op));
        if (value) |v| try a.append(self.allocator, v);
        return byml.Value{ .array = a };
    }

    /// A flag hash as a formula value. The game's formulas use one integer type for opcodes and hashes alike (the
    /// Python version took both from the first opcode), so the opcode's type is used.
    fn hashValue(tmpl: *byml.Array, name: []const u8) byml.Value {
        return tmpl.items.items[0].sameIntType(mm3(name));
    }

    /// Adds (or replaces) computed flag `name` = `values`, shaped like the template row's.
    fn putExp(self: *Self, shape: *byml.Dict, name: []const u8, values: []const byml.Value) PatchError!void {
        if (values.len > bridge_max_entries) return error.NotAsExpected;
        const list = try byml.Array.create(self.allocator);
        for (values) |v| try list.append(self.allocator, v);
        const h = mm3(name);
        if (self.index.get(h)) |hit| {
            try hit.row.put(self.allocator, "Values", .{ .array = list });
            return;
        }
        const row = try byml.Dict.create(self.allocator);
        try row.put(self.allocator, "Hash", (shape.get("Hash") orelse byml.Value{ .uint = 0 }).sameIntType(h));
        if (shape.get("ResetTypeValue")) |v| try row.put(self.allocator, "ResetTypeValue", v);
        if (shape.get("SaveFileIndex")) |v| try row.put(self.allocator, "SaveFileIndex", v);
        try row.put(self.allocator, "Values", .{ .array = list });
        const data = self.root.getDict("Data") orelse return error.InvalidData;
        const rows = data.getArray("BoolExp") orelse return error.InvalidData;
        try rows.append(self.allocator, .{ .dict = row });
        self.index.put(h, Row{ .kind = .BoolExp, .kind_name = "BoolExp", .row = row }) catch return error.OutOfMemory;
    }

    /// Rainbow Bridge Requirement. Logic/GanonCastle_Level_Field_00_Prefab (its multi-input links decoded):
    ///     areas Area_2dac / Area_99ec and the appear point exist while  Ready_Exp AND NOT Step01_Exp
    ///     the bridge scene (GanonCastle_Adult_Field_Rainbow) starts when Link is in both areas
    ///     the bridge exists when that scene has played, or once it sets its EventBoolEX1
    /// "IsAfter_X" means past step X. Zelda's Light Arrows scene (AllSage) sets Step01, so Ready_Exp turns on; the
    /// bridge scene sets Step02, so Step01_Exp turns the areas off again. So the requirement is OR-ed into Ready_Exp
    /// only; Step01_Exp stays the quest's own (0.6.1's first version replaced it: no bridge in-game).
    ///
    /// Computed flags are reverse Polish over [opcode, value]: 0 reads a Bool, 10 reads another computed flag, 3 AND,
    /// 4 OR, 5 NOT, 18 reads an Int and compares it "less than" the next constant (16), so "at least N" is
    /// NOT(Int < N). The game's own computed flags are at most 26 entries long; 0.6.1's first "3 of 6 medallions" was
    /// one flag of 123 entries and never came true in-game. So every flag here stays short, and the count is a
    /// chain of small flags:
    ///     Rando_Bridge_Medals_<k>_<i> = at least k of the first i medallions
    ///                                = <k of i-1> OR (<k-1 of i-1> AND medallion i)          (5 entries)
    ///     Rando_Bridge_Exp            = requirement AND Bow AND Light Arrows
    ///     Defeat_Ganon_IsAfter_Ready_Exp = its old value OR Rando_Bridge_Exp
    /// The bridge appears when every part of `needs` holds (an "All" requirement asks for several: each part's
    /// check, AND-ed together), and the Bow and the Light Arrows.
    pub fn rainbowBridge(self: *Self, needs: BridgeNeeds) PatchError!bool {
        const step01 = self.get("Defeat_Ganon_IsAfter_Step01_Exp", .BoolExp) orelse return false;
        const ready = self.get("Defeat_Ganon_IsAfter_Ready_Exp", .BoolExp) orelse return false;
        if (!needs.any()) return true;
        const tmpl = template(step01) orelse return error.InvalidData;

        // every flag it reads must exist
        var missing: std.ArrayList(u8) = .empty;
        const need_common = [_][]const u8{ bridge_bow, bridge_light_arrows };
        for (need_common) |f| if (self.find(f, .Bool) == null) try appendName(&missing, self.allocator, f);
        if (needs.medallions != null) for (bridge_medallions) |f| if (self.find(f, .Bool) == null) try appendName(&missing, self.allocator, f);
        if (needs.stones) for (bridge_stones) |f| if (self.find(f, .Bool) == null) try appendName(&missing, self.allocator, f);
        if (needs.tokens != null and self.find(token_count, .Int) == null) try appendName(&missing, self.allocator, token_count);
        if (missing.items.len > 0) {
            self.progress.log("warning: Rainbow Bridge: save flags not found ({s}); the bridge is left as it is", .{missing.items});
            return false;
        }

        var cond: std.ArrayList(byml.Value) = .empty;
        var parts: usize = 0;
        if (needs.medallions) |medallions| {
            parts += 1;
            const n: usize = @intCast(std.math.clamp(medallions, 1, 6));
            // ref[k][i]: the computed flag holding "at least k of the first i medallions"
            var ref: [7][7]?byml.Value = @splat(@splat(null));
            var i: usize = 1;
            while (i <= 6) : (i += 1) {
                const m = try self.have(step01, tmpl, bridge_medallions[i - 1]);
                var k: usize = 1;
                while (k <= @min(i, n)) : (k += 1) {
                    const name = std.fmt.allocPrint(self.allocator, "Rando_Bridge_Medals_{d}_{d}", .{ k, i }) catch return error.OutOfMemory;
                    var values: std.ArrayList(byml.Value) = .empty;
                    if (k == i) {
                        // all of the first i
                        if (k > 1) {
                            try appendValue(&values, self.allocator, ref[k - 1][i - 1].?);
                            try appendValue(&values, self.allocator, m);
                            try appendValue(&values, self.allocator, try self.entry(tmpl, 3, null));
                        } else {
                            try appendValue(&values, self.allocator, m);
                        }
                    } else if (k == 1) {
                        // any of the first i
                        try appendValue(&values, self.allocator, ref[1][i - 1].?);
                        try appendValue(&values, self.allocator, m);
                        try appendValue(&values, self.allocator, try self.entry(tmpl, 4, null));
                    } else {
                        try appendValue(&values, self.allocator, ref[k][i - 1].?);
                        try appendValue(&values, self.allocator, ref[k - 1][i - 1].?);
                        try appendValue(&values, self.allocator, m);
                        try appendValue(&values, self.allocator, try self.entry(tmpl, 3, null));
                        try appendValue(&values, self.allocator, try self.entry(tmpl, 4, null));
                    }
                    try self.putExp(step01, name, values.items);
                    ref[k][i] = try self.expRef(tmpl, name);
                }
            }
            try appendValue(&cond, self.allocator, ref[n][6].?);
        }
        if (needs.stones) {
            const a = try self.have(step01, tmpl, bridge_stones[0]);
            const b = try self.have(step01, tmpl, bridge_stones[1]);
            const c = try self.have(step01, tmpl, bridge_stones[2]);
            for ([_]byml.Value{ a, b, try self.entry(tmpl, 3, null), c, try self.entry(tmpl, 3, null) }) |v| try appendValue(&cond, self.allocator, v);
            // AND-ed with the part before (opcode 3), as the Bow and the Light Arrows are below
            if (parts > 0) try appendValue(&cond, self.allocator, try self.entry(tmpl, 3, null));
            parts += 1;
        }
        if (needs.tokens) |tokens| {
            // Opcode 16's number is a plain signed Int in the game's own flags ([16, 100] in ..._Collect100Tokens), not
            // the U64 of the other entries. 0.6.1's token bridge wrote a U64 and the bridge was there with 0 tokens.
            try appendValue(&cond, self.allocator, try self.entry(tmpl, 18, hashValue(tmpl, token_count)));
            try appendValue(&cond, self.allocator, try self.entry(tmpl, 16, .{ .int = @intCast(tokens) }));
            try appendValue(&cond, self.allocator, try self.entry(tmpl, 5, null));
            if (parts > 0) try appendValue(&cond, self.allocator, try self.entry(tmpl, 3, null));
            parts += 1;
        }
        try appendValue(&cond, self.allocator, try self.have(step01, tmpl, bridge_bow));
        try appendValue(&cond, self.allocator, try self.entry(tmpl, 3, null));
        try appendValue(&cond, self.allocator, try self.have(step01, tmpl, bridge_light_arrows));
        try appendValue(&cond, self.allocator, try self.entry(tmpl, 3, null));
        try self.putExp(step01, bridge_exp, cond.items);

        // Ready_Exp = its old value OR the requirement
        const old = ready.getArray("Values") orelse return error.InvalidData;
        const values = try byml.Array.create(self.allocator);
        for (old.items.items) |v| try values.append(self.allocator, try v.clone(self.allocator));
        try values.append(self.allocator, try self.expRef(tmpl, bridge_exp));
        try values.append(self.allocator, try self.entry(tmpl, 4, null));
        try ready.put(self.allocator, "Values", .{ .array = values });

        // the Temple of Time altar's status line counts into these (bridgetext.zig); not saved
        for (bridge_status_ints) |name| try self.addTempInt(name);
        self.changed += 1;
        return true;
    }

    fn expRef(self: *Self, tmpl: *byml.Array, name: []const u8) PatchError!byml.Value {
        return self.entry(tmpl, 10, hashValue(tmpl, name));
    }

    fn flagRef(self: *Self, tmpl: *byml.Array, name: []const u8) PatchError!byml.Value {
        return self.entry(tmpl, 0, hashValue(tmpl, name));
    }

    /// Owning item `IsGet.<item>`: its "got it" flag OR its pouch count above 0 (items given by a debug menu fill the
    /// pouch without the flag; the game's own "at least one" reads are `Int > 0`, opcode 19). One small computed
    /// flag per item, read with opcode 10.
    fn have(self: *Self, shape: *byml.Dict, tmpl: *byml.Array, name: []const u8) PatchError!byml.Value {
        const item = name[(std.mem.indexOfScalar(u8, name, '.') orelse return error.InvalidData) + 1 ..];
        const count = std.fmt.allocPrint(self.allocator, "PouchData.{s}.StockNum", .{item}) catch return error.OutOfMemory;
        if (self.find(count, .Int) == null) return self.flagRef(tmpl, name);
        const helper = std.fmt.allocPrint(self.allocator, "Rando_Have_{s}", .{item}) catch return error.OutOfMemory;
        try self.putExp(shape, helper, &.{
            try self.flagRef(tmpl, name),
            try self.entry(tmpl, 19, hashValue(tmpl, count)),
            try self.entry(tmpl, 16, .{ .int = 0 }),
            try self.entry(tmpl, 4, null),
        });
        return self.expRef(tmpl, helper);
    }

    /// Adds a saved Bool flag `name` starting at `default`, shaped like Bool `like` (or, with null, like the first
    /// Bool of the main save file that resets as the ones in progress.sav do, ResetTypeValue 8). Every saved Bool takes
    /// an eight-byte record in its save file, so that file's size and the offsets after it grow too (MetaData), as
    /// OotrR does (tracking_metadata.add_saved_flags, soul_adapter.build_item_files); without that the game reads the
    /// saves wrong. Returns false (nothing changed) when the flag already exists.
    pub fn addSavedBool(self: *Self, name: []const u8, default: bool, like: ?[]const u8) PatchError!bool {
        const h = mm3(name);
        if (self.index.contains(h)) return false;
        const data = self.root.getDict("Data") orelse return error.InvalidData;
        const rows = data.getArray("Bool") orelse return error.InvalidData;
        const tmpl: *byml.Dict = blk: {
            if (like) |l| break :blk self.get(l, .Bool) orelse return error.NotAsExpected;
            for (rows.items.items) |r| {
                const d = r.asDict() orelse continue;
                if ((d.getInt("SaveFileIndex") orelse -1) == 0 and (d.getInt("ResetTypeValue") orelse -1) == 8) break :blk d;
            }
            return error.NotAsExpected;
        };
        const row = (try (byml.Value{ .dict = tmpl }).clone(self.allocator)).dict;
        try row.put(self.allocator, "Hash", (tmpl.get("Hash") orelse byml.Value{ .uint = 0 }).sameIntType(h));
        try row.put(self.allocator, "DefaultValue", .{ .bool = default });
        try rows.append(self.allocator, .{ .dict = row });
        self.index.put(h, Row{ .kind = .Bool, .kind_name = "Bool", .row = row }) catch return error.OutOfMemory;

        const file: usize = @intCast(@max(0, tmpl.getInt("SaveFileIndex") orelse 0));
        const meta = self.root.getDict("MetaData") orelse return error.InvalidData;
        try growIndexed(meta, "SaveDataSize", file, 8);
        try growIndexed(meta, "SaveDataOffsetPos", file, 8);
        try growScalar(self.allocator, meta, "AllDataSaveSize", 8);
        try growScalar(self.allocator, meta, "AllDataSaveOffset", 8);
        self.changed += 1;
        return true;
    }

    /// Adds saved Int flag `name` (default 0) to save file `save_file_index` (MetaData.SaveDirectory: 0 the slot's
    /// progress.sav, 1 the account's option.sav), shaped like that file's first Int. False when it's already there.
    pub fn addSavedIntInFile(self: *Self, name: []const u8, save_file_index: usize) PatchError!bool {
        const flag_hash = mm3(name);
        if (self.index.contains(flag_hash)) return false;
        const data = self.root.getDict("Data") orelse return error.InvalidData;
        const rows = data.getArray("Int") orelse return error.InvalidData;
        const int_template: *byml.Dict = blk: {
            for (rows.items.items) |candidate| {
                const row = candidate.asDict() orelse continue;
                if ((row.getInt("SaveFileIndex") orelse -1) == @as(i128, save_file_index)) break :blk row;
            }
            return error.NotAsExpected;
        };
        const row = (try (byml.Value{ .dict = int_template }).clone(self.allocator)).dict;
        try row.put(self.allocator, "Hash", (int_template.get("Hash") orelse byml.Value{ .uint = 0 }).sameIntType(flag_hash));
        try row.put(self.allocator, "DefaultValue", (int_template.get("DefaultValue") orelse byml.Value{ .int = 0 }).sameIntType(0));
        try rows.append(self.allocator, .{ .dict = row });
        self.index.put(flag_hash, Row{ .kind = .Int, .kind_name = "Int", .row = row }) catch return error.OutOfMemory;

        // one more (hash, value) pair in that file, as addSavedBool
        const meta = self.root.getDict("MetaData") orelse return error.InvalidData;
        try growIndexed(meta, "SaveDataSize", save_file_index, 8);
        try growIndexed(meta, "SaveDataOffsetPos", save_file_index, 8);
        try growScalar(self.allocator, meta, "AllDataSaveSize", 8);
        try growScalar(self.allocator, meta, "AllDataSaveOffset", 8);
        self.changed += 1;
        return true;
    }

    /// Lists `actor` in the IsGet structure, so the game writes IsGet.<actor> whenever the item reaches the pouch
    /// (chests, pickups and gifts alike). Why: the native pouch code only records the names the structure holds (member
    /// murmur3(name) -> flag murmur3("IsGet." + name)); a new item missing from it is silently never recorded (OotrR,
    /// soul_adapter.build_item_files). The IsGet.<actor> flag itself must be added first (addSavedBool).
    pub fn addIsGetMember(self: *Self, actor: []const u8) PatchError!bool {
        const s = self.get("IsGet", .Struct) orelse return error.NotAsExpected;
        const members = s.getArray("DefaultValue") orelse return error.NotAsExpected;
        const h = mm3(actor);
        var shape: ?*byml.Dict = null;
        for (members.items.items) |m| {
            const d = m.asDict() orelse continue;
            if ((d.getInt("Hash") orelse -1) == h) return false;
            if (shape == null) shape = d;
        }
        const tmpl = shape orelse return error.NotAsExpected;
        var buf: [256]u8 = undefined;
        const flag = std.fmt.bufPrint(&buf, "IsGet.{s}", .{actor}) catch return error.NotAsExpected;
        const member = try byml.Dict.create(self.allocator);
        try member.put(self.allocator, "Hash", (tmpl.get("Hash") orelse byml.Value{ .uint = 0 }).sameIntType(h));
        try member.put(self.allocator, "Value", (tmpl.get("Value") orelse byml.Value{ .uint = 0 }).sameIntType(mm3(flag)));
        try members.append(self.allocator, .{ .dict = member });
        self.changed += 1;
        return true;
    }

    /// Adds Int flag `name` (0, not saved), shaped like the game's UI_TokenGoldNumAfterGetting.
    pub fn addTempInt(self: *Self, name: []const u8) PatchError!void {
        const h = mm3(name);
        if (self.index.contains(h)) return;
        const tmpl = self.get("UI_TokenGoldNumAfterGetting", .Int) orelse return error.NotAsExpected;
        const row = try byml.Dict.create(self.allocator);
        try row.put(self.allocator, "Hash", (tmpl.get("Hash") orelse byml.Value{ .uint = 0 }).sameIntType(h));
        try row.put(self.allocator, "DefaultValue", (tmpl.get("DefaultValue") orelse byml.Value{ .int = 0 }).sameIntType(0));
        if (tmpl.get("ResetTypeValue")) |v| try row.put(self.allocator, "ResetTypeValue", v);
        if (tmpl.get("SaveFileIndex")) |v| try row.put(self.allocator, "SaveFileIndex", v);
        const data = self.root.getDict("Data") orelse return error.InvalidData;
        const rows = data.getArray("Int") orelse return error.InvalidData;
        try rows.append(self.allocator, .{ .dict = row });
        self.index.put(h, Row{ .kind = .Int, .kind_name = "Int", .row = row }) catch return error.OutOfMemory;
        self.changed += 1;
    }

    /// Adds a new computed flag `name` = flag1 OR flag2 OR ... (plain Bools). Computed flags are not saved.
    pub fn addBoolExpAny(self: *Self, name: []const u8, flags: []const []const u8) PatchError!bool {
        const h = mm3(name);
        if (self.index.contains(h)) return false;
        for (flags) |f| if (self.get(f, .Bool) == null) return false;
        const shape = self.firstBoolExp() orelse return error.InvalidData;
        const tmpl = template(shape) orelse return error.InvalidData;
        var values: std.ArrayList(byml.Value) = .empty;
        try appendValue(&values, self.allocator, try self.flagRef(tmpl, flags[0]));
        for (flags[1..]) |f| {
            try appendValue(&values, self.allocator, try self.flagRef(tmpl, f));
            try appendValue(&values, self.allocator, try self.entry(tmpl, 4, null)); // 0 = read Bool, 4 = OR
        }
        try self.putExp(shape, name, values.items);
        self.changed += 1;
        return true;
    }

    /// The Adult Rolling Goron's computed flags (see fire_quest_past_talk_exp). The "past TalkDaruniaJr" check is the
    /// game's "past StopDaruniaJr" one with its step name changed ([12, quest] [2, step]: the quest's step is past
    /// it). Returns false, changing nothing, when the game's flags are not as expected.
    pub fn addRollingGoronFlags(self: *Self) PatchError!bool {
        if (!self.rollingGoronFlagsPossible()) return false;
        const past_stop = self.get(fire_quest_past_stop_exp, .BoolExp).?;
        const tmpl = template(past_stop) orelse return false;
        const past_talk_values = try byml.Array.create(self.allocator);
        for (past_stop.getArray("Values").?.items.items) |value| {
            const copy = try value.clone(self.allocator);
            if (copy.asArray()) |pair| {
                for (pair.items.items) |*part| {
                    if (isStepName(part.*, fire_quest_stop_step)) part.* = renamedStep(part.*, fire_quest_talk_step);
                }
            }
            try past_talk_values.append(self.allocator, copy);
        }
        try self.putExp(past_stop, fire_quest_past_talk_exp, past_talk_values.items.items);
        try self.putExp(past_stop, rolling_goron_pending_exp, &.{
            try self.flagRef(tmpl, rolling_goron_exists),
            try self.flagRef(tmpl, rolling_goron_talk_finished),
            try self.entry(tmpl, 5, null), // NOT
            try self.entry(tmpl, 3, null), // AND
            try self.expRef(tmpl, fire_quest_past_talk_exp),
            try self.entry(tmpl, 3, null), // AND
        });
        self.changed += 1;
        return true;
    }

    /// Are the flags the Adult Rolling Goron fix reads there, shaped as expected (the quest check names its step)?
    pub fn rollingGoronFlagsPossible(self: *Self) bool {
        if (self.find(rolling_goron_exists, .Bool) == null or self.find(rolling_goron_talk_finished, .Bool) == null) return false;
        const past_stop = self.find(fire_quest_past_stop_exp, .BoolExp) orelse return false;
        const values = past_stop.getArray("Values") orelse return false;
        var names_its_step = false;
        for (values.items.items) |value| {
            const pair = value.asArray() orelse continue;
            for (pair.items.items) |part| if (isStepName(part, fire_quest_stop_step)) {
                names_its_step = true;
            };
        }
        if (!names_its_step) return false;
        // the quest (its Enum, which [12, hash] reads) has a TalkDaruniaJr step to compare with
        const first = template(past_stop) orelse return false;
        if (first.items.items.len < 2) return false;
        const enum_hash = first.items.items[1].asInt() orelse return false;
        const quest = self.index.get(@truncate(@as(u128, @bitCast(enum_hash)))) orelse return false;
        return quest.kind == .Enum and hasRawValue(quest.row, fire_quest_talk_step);
    }

    /// Is formula part `part` the step `step` (its name, or the murmur3 hash the game stores)?
    fn isStepName(part: byml.Value, step: []const u8) bool {
        if (part.asString()) |text| return std.mem.eql(u8, text, step);
        const number = part.asInt() orelse return false;
        return number == mm3(step);
    }

    /// Formula part `part` naming `step` instead, in the same form (name or hash, same number type).
    fn renamedStep(part: byml.Value, step: []const u8) byml.Value {
        if (part.asString() != null) return .{ .string = step };
        return part.sameIntType(mm3(step));
    }

    fn firstBoolExp(self: *Self) ?*byml.Dict {
        const data = self.root.getDict("Data") orelse return null;
        const rows = data.getArray("BoolExp") orelse return null;
        if (rows.items.items.len == 0) return null;
        return rows.items.items[0].asDict();
    }

    /// Adds computed flag `name` = (story condition `cond`, NOT-ed if `negate`) AND NOT `owned` (an IsGet flag): the
    /// Presence of a shuffled shop shelf that already had a story condition of its own (the Kokiri Shop's stock
    /// before / after the Deku Tree). `cond` may be a Bool (opcode 0) or a computed flag (opcode 10).
    pub fn addShopPresence(self: *Self, name: []const u8, cond: []const u8, negate: bool, owned: []const u8) PatchError!bool {
        const hit = self.lookup(cond);
        if (hit == null or (hit.?.kind != .Bool and hit.?.kind != .BoolExp) or self.get(owned, .Bool) == null) {
            self.progress.log("warning: shop shelf condition {s} or {s} not found", .{ cond, owned });
            return false;
        }
        const shape = self.firstBoolExp() orelse return error.InvalidData;
        const tmpl = template(shape) orelse return error.InvalidData;
        var values: std.ArrayList(byml.Value) = .empty;
        try appendValue(&values, self.allocator, try self.entry(tmpl, if (hit.?.kind == .BoolExp) 10 else 0, hashValue(tmpl, cond)));
        if (negate) try appendValue(&values, self.allocator, try self.entry(tmpl, 5, null));
        try appendValue(&values, self.allocator, try self.flagRef(tmpl, owned));
        try appendValue(&values, self.allocator, try self.entry(tmpl, 5, null));
        try appendValue(&values, self.allocator, try self.entry(tmpl, 3, null));
        try self.putExp(shape, name, values.items);
        self.changed += 1;
        return true;
    }

    /// Starts challenge (quest) `exp_name` reads at `step`; the Enum is the one the computed flag reads.
    pub fn setQuestStep(self: *Self, exp_name: []const u8, step: []const u8) PatchError!bool {
        const exp = self.get(exp_name, .BoolExp) orelse return false;
        const first = template(exp) orelse return false;
        if (first.items.items.len < 2) return false;
        const enum_hash = first.items.items[1].asInt() orelse return false;
        const hit = self.index.get(@truncate(@as(u128, @bitCast(enum_hash))));
        if (hit == null or hit.?.kind != .Enum or !hasRawValue(hit.?.row, step)) {
            self.progress.log("warning: quest for {s} not recognised; skipped", .{exp_name});
            return false;
        }
        return self.setEnumRow(hit.?.row, step);
    }

    fn setEnumRow(self: *Self, row: *byml.Dict, value: []const u8) PatchError!bool {
        const current = row.get("DefaultValue") orelse byml.Value{ .uint = 0 };
        const new = current.sameIntType(mm3(value));
        if (!byml.Value.exactEql(current, new)) {
            try row.put(self.allocator, "DefaultValue", new);
            self.changed += 1;
        }
        return true;
    }

    /// Starts Enum `name` (a challenge's Step_<name>) at `value`.
    pub fn setEnum(self: *Self, name: []const u8, value: []const u8) PatchError!bool {
        const row = self.get(name, .Enum) orelse return false;
        if (!hasRawValue(row, value)) {
            self.progress.log("warning: {s} has no value {s}; skipped", .{ name, value });
            return false;
        }
        return self.setEnumRow(row, value);
    }

    fn hasRawValue(row: *byml.Dict, value: []const u8) bool {
        const raw = row.getArray("RawValues") orelse return false;
        for (raw.items.items) |v| {
            if (v.asString()) |s| if (std.mem.eql(u8, s, value)) return true;
        }
        return false;
    }

    /// The Int holding how many of `actor` the player has (PouchData.<actor>), or null.
    pub fn pouchCountRow(self: *const Self, actor: []const u8) ?*byml.Dict {
        const hit = self.lookup(pouch_struct) orelse return null;
        if (hit.kind != .Struct) return null;
        const members = hit.row.getArray("DefaultValue") orelse return null;
        const actor_hash = mm3(actor);
        var member_value: ?i128 = null;
        for (members.items.items) |m| {
            const md = m.asDict() orelse continue;
            if ((md.getInt("Hash") orelse -1) == actor_hash) {
                member_value = md.getInt("Value");
                break;
            }
        }
        const inner_hash = member_value orelse return null;
        const inner = self.index.get(@truncate(@as(u128, @bitCast(inner_hash)))) orelse return null;
        if (inner.kind != .Struct) return null;
        const inner_members = inner.row.getArray("DefaultValue") orelse return null;
        if (inner_members.items.items.len != 1) return null;
        const first = inner_members.items.items[0].asDict() orelse return null;
        const count_hash = first.getInt("Value") orelse return null;
        const count = self.index.get(@truncate(@as(u128, @bitCast(count_hash)))) orelse return null;
        return if (count.kind == .Int) count.row else null;
    }

    /// A new save already owns one `actor`: its IsGet flag, plus its pouch count for pouch items.
    pub fn grantItem(self: *Self, actor: []const u8) PatchError!bool {
        const flag = std.fmt.allocPrint(self.allocator, "IsGet.{s}", .{actor}) catch return error.OutOfMemory;
        const ok = try self.setBool(flag, true);
        if (self.pouchCountRow(actor)) |row| {
            const current = row.get("DefaultValue") orelse byml.Value{ .int = 0 };
            if ((current.asInt() orelse 0) < 1) {
                try row.put(self.allocator, "DefaultValue", current.sameIntType(1));
                self.changed += 1;
            }
        }
        return ok;
    }

    /// Emits the changed save data (nothing when nothing changed).
    pub fn finish(self: *Self, patches: *patchset.PatchSet) PatchError!void {
        if (self.changed == 0) return;
        const data = try byml.dump(self.allocator, .{ .dict = self.root }, self.version, self.big_endian);
        try patches.emit(self.rel, self.original, data, self.dictionary, true);
    }
};

/// meta[key][index] += by (an array of sizes, one per save file).
fn growIndexed(meta: *byml.Dict, key: []const u8, index: usize, by: i128) PatchError!void {
    const arr = meta.getArray(key) orelse return error.InvalidData;
    if (index >= arr.items.items.len) return error.InvalidData;
    const v = arr.items.items[index];
    arr.items.items[index] = v.sameIntType((v.asInt() orelse return error.InvalidData) + by);
}

/// meta[key] += by.
fn growScalar(allocator: Allocator, meta: *byml.Dict, key: []const u8, by: i128) PatchError!void {
    const v = meta.get(key) orelse return error.InvalidData;
    try meta.put(allocator, key, v.sameIntType((v.asInt() orelse return error.InvalidData) + by));
}

fn appendValue(list: *std.ArrayList(byml.Value), allocator: Allocator, v: byml.Value) PatchError!void {
    list.append(allocator, v) catch return error.OutOfMemory;
}

fn appendName(list: *std.ArrayList(u8), allocator: Allocator, name: []const u8) PatchError!void {
    if (list.items.len > 0) list.appendSlice(allocator, ", ") catch return error.OutOfMemory;
    list.appendSlice(allocator, name) catch return error.OutOfMemory;
}

// ------------------------------------------------------------------------------------- probes of the save data

/// The unchanged save data, read once per world, for questions the generator asks before patching
/// (does a flag exist, can a new save own an item). Kept in the World (`probe`).
pub const Probe = struct {
    arena: std.heap.ArenaAllocator,
    progress: Progress,
    patcher: GameDataPatcher,

    fn deinitOpaque(p: *anyopaque) void {
        const self: *Probe = @ptrCast(@alignCast(p));
        const gpa = self.arena.child_allocator;
        self.arena.deinit();
        gpa.destroy(self);
    }
};

/// The world's save-data probe (read on first use).
pub fn probeOf(world: *world_mod.World) PatchError!*GameDataPatcher {
    if (world.probe) |p| {
        const probe: *Probe = @ptrCast(@alignCast(p));
        return &probe.patcher;
    }
    const probe = world.gpa.create(Probe) catch return error.OutOfMemory;
    probe.arena = std.heap.ArenaAllocator.init(world.gpa);
    probe.progress = Progress.silent();
    errdefer {
        probe.arena.deinit();
        world.gpa.destroy(probe);
    }
    const a = probe.arena.allocator();
    const rel = try world.find(a, "GameData", "GameDataList");
    const d = try world.readZs(a, rel);
    probe.patcher = try GameDataPatcher.init(a, rel, d.data, d.dictionary, &probe.progress);
    world.probe = probe;
    world.probe_deinit = Probe.deinitOpaque;
    return &probe.patcher;
}

/// The ResetTypeValue bit of a placed object's save key (Bool64bitKey) that lets the supply objects' reset system
/// clear it, so the object comes back: the pots', grass' and lifted rocks' keys have it (88), the rupees' and chests'
/// don't (24). Who clears it is the area's SupplyItemResetSystemActor (its Links name the pots it resets; its own key
/// is set when one of them breaks), and not on entering the area again: a Longshot save after leaving Kakariko twice
/// still had the broken pot's and its reset actor's keys (0.8.7 test, FIX087POTLOST).
const object_key_resets_bit: i64 = 64;

/// The ResetTypeValue bit of the enemies' save keys (280 = 256 + 24: Tektites, Keese, Octoroks, Skulltulas...), whom
/// the game brings back each time their area is entered again.
const object_key_resets_on_area_entry_bit: i64 = 256;

/// Potsanity: how the save keys of the pots holding items were changed (changePotKeyResets).
pub const PotKeyResets = struct {
    /// keys that now stay set for good (an item lying in a pot's place)
    made_permanent: usize = 0,
    /// keys that now reset each time their area is entered again (a pot holding junk, or waiting for its item to be
    /// owned)
    made_area_entry: usize = 0,
};

/// Potsanity: the save keys (Bool64bitKey, placement hashes) of the pots holding items, in one pass over the save data:
/// - `permanent_keys` (an item lying in its pot's place) stay set for good once set: the resetting bit is cleared and
///   the key leaves its area's reset group (area_reset_group_field), so its row is a rupee's and the item stays gone
///   once taken;
/// - `area_entry_keys` (a pot holding junk or waiting for its item to be owned) reset each time their area is entered
///   again, as an enemy's: the supply reset bit is swapped for the enemies' one. Why: a pot thrown into water, lava or
///   off the map took its item with it, and the supply reset brings pots back only much later; such a pot now comes
///   back with its item on the next visit (confirmed in-game, 0.8.7 test FIX087POTLOST).
/// A key the save data doesn't list is skipped with a warning.
pub fn changePotKeyResets(world: *world_mod.World, patches: *patchset.PatchSet, permanent_keys: []const u64, area_entry_keys: []const u64, progress: *Progress) PatchError!PotKeyResets {
    const a = patches.allocator;
    const rel = try world.find(a, "GameData", "GameDataList");
    const original = try patches.read(rel);
    var gd = try GameDataPatcher.init(a, rel, original.data, original.dictionary, progress);
    var counts = PotKeyResets{};
    for (permanent_keys) |key| {
        if (try changeSupplyObjectKeyReset(&gd, key, permanentResetOf, .leave_area_reset_group, progress)) counts.made_permanent += 1;
    }
    for (area_entry_keys) |key| {
        if (try changeSupplyObjectKeyReset(&gd, key, areaEntryResetOf, .stay_in_area_reset_group, progress)) counts.made_area_entry += 1;
    }
    try gd.finish(patches);
    return counts;
}

/// The save data row's field naming the area reset group a supply object's key is in (Bool64bitKey ExtraByte: 23 for
/// the child Castle Town, 22 for the adult one...). Every pot, crate and grass key has one; nothing that stays gone for
/// good does (chests, rupees, Gold Skulltulas, freestanding Pieces of Heart). The game clears a whole group's keys at
/// once, whatever their ResetTypeValue: 0.8.9 test FIX089MKTTOKEN, a save had every child Castle Town pot, crate and
/// pot reset key cleared together, the token spots' (made 24) with them, and only the keys without a group kept.
const area_reset_group_field = "ExtraByte";

/// Whether a changed supply object key stays in its area's reset group (area_reset_group_field).
const AreaResetGroup = enum { stay_in_area_reset_group, leave_area_reset_group };

/// Gives save key `key` the ResetTypeValue `newValue` makes of its own, when it has the supply reset bit, and takes it
/// out of its area's reset group when asked. Whether it was changed.
fn changeSupplyObjectKeyReset(gd: *GameDataPatcher, key: u64, comptime newValue: fn (i128) i128, area_reset_group: AreaResetGroup, progress: *Progress) PatchError!bool {
    const hit = gd.index.get(key) orelse {
        progress.log("warning: the save data has no key {d}; that pot keeps the game's own coming back", .{key});
        return false;
    };
    if (!std.mem.eql(u8, hit.kind_name, "Bool64bitKey")) return false;
    const reset = hit.row.get("ResetTypeValue") orelse return false;
    const value = reset.asInt() orelse return false;
    if (value & object_key_resets_bit == 0) return false;
    try hit.row.put(gd.allocator, "ResetTypeValue", reset.sameIntType(newValue(value)));
    if (area_reset_group == .leave_area_reset_group) _ = hit.row.remove(area_reset_group_field);
    gd.changed += 1;
    return true;
}

/// The ResetTypeValue bit of the fountain fairies' save keys (25 = 24 + 1: the Obj_Fairy of the Graveyard's Shield
/// grave and the Desert Colossus oasis), whom the game brings back. Without it the key is a rupee's (24).
const fountain_fairy_key_comes_back_bit: i64 = 1;

/// What fountainFairyKeysKeptForGood did.
pub const FountainFairyKeys = struct {
    /// fairies with a save key of their own that came back (the Graveyard's and the Colossus's), now kept for good
    made_permanent: usize = 0,
    /// fairies with no save key (the grottos' and Ganon's Castle's, which always come back), given one
    added: usize = 0,
};

/// Shuffle Fountain Fairies: every fountain fairy's item stays gone once taken, and its taking is in the save (so the
/// Checklist's Track save sees it), by the save key of its placement (`keys`, placement hashes), which the item
/// (pickups.fairyActor, saved as a world item is) sets when taken:
///   - a fairy with a key of its own (the Graveyard's and the Colossus's Obj_Fairy, ResetTypeValue 25) has the key's
///     coming-back bit cleared: kept for good, as a freestanding rupee's (24);
///   - a fairy without one (the grottos' and Ganon's Castle's, AlwaysRespawn: the game kept nothing of them, so their
///     items were never in the save and came back every visit) gets a new Bool64bitKey row, a rupee's, put in hash
///     order with the others. Why a row is enough: the save keeps only the keys that are set (a list ended by zero,
///     not a slot per row), so no save size changes (MetaData stays).
/// Not tested in-game yet.
pub fn fountainFairyKeysKeptForGood(world: *world_mod.World, patches: *patchset.PatchSet, keys: []const u64, progress: *Progress) PatchError!FountainFairyKeys {
    const a = patches.allocator;
    const rel = try world.find(a, "GameData", "GameDataList");
    const original = try patches.read(rel);
    var gd = try GameDataPatcher.init(a, rel, original.data, original.dictionary, progress);
    var result = FountainFairyKeys{};
    const data = gd.root.getDict("Data") orelse return error.InvalidData;
    const key_rows = data.getArray(object_key_kind) orelse return error.InvalidData;
    const kept_for_good_row = for (key_rows.items.items) |value| {
        const row = value.asDict() orelse continue;
        if ((row.getInt("ResetTypeValue") orelse -1) == object_key_kept_for_good and !row.contains("ExtraByte")) break row;
    } else return progress.fail(error.NotAsExpected, "the save data has no placed object kept for good to copy", .{});
    for (keys) |key| {
        if (gd.index.get(key)) |hit| {
            if (!std.mem.eql(u8, hit.kind_name, object_key_kind)) {
                progress.log("warning: the fountain fairy key {d} is a {s} in the save data; that fairy's item comes back", .{ key, hit.kind_name });
                continue;
            }
            const reset = hit.row.get("ResetTypeValue") orelse continue;
            const value = reset.asInt() orelse continue;
            if (value & fountain_fairy_key_comes_back_bit == 0) continue;
            try hit.row.put(a, "ResetTypeValue", reset.sameIntType(fountainFairyKeptGoneResetOf(value)));
            gd.changed += 1;
            result.made_permanent += 1;
            continue;
        }
        const row = (try (byml.Value{ .dict = kept_for_good_row }).clone(a)).dict;
        try row.put(a, "Hash", (kept_for_good_row.get("Hash") orelse byml.Value{ .uint64 = 0 }).sameIntType(key));
        key_rows.items.insert(a, objectKeyRowIndexFor(key_rows, key), .{ .dict = row }) catch return error.OutOfMemory;
        gd.index.put(key, Row{ .kind = .other, .kind_name = object_key_kind, .row = row }) catch return error.OutOfMemory;
        gd.changed += 1;
        result.added += 1;
    }
    try gd.finish(patches);
    return result;
}

/// The save data's kind of the placed objects' keys, and the ResetTypeValue of one kept for good (a rupee's).
const object_key_kind = "Bool64bitKey";
const object_key_kept_for_good: i128 = 24;

/// Where a row with key `key` goes among the placed objects' rows, which the game lists by key, smallest first.
fn objectKeyRowIndexFor(rows: *const byml.Array, key: u64) usize {
    for (rows.items.items, 0..) |value, index| {
        const row = value.asDict() orelse continue;
        const row_key: u64 = @truncate(@as(u128, @bitCast(row.getInt("Hash") orelse 0)));
        if (row_key > key) return index;
    }
    return rows.items.items.len;
}

test "a new placed object key goes in key order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rows = try byml.Array.create(a);
    for ([_]u64{ 10, 20, 30 }) |key| {
        const row = try byml.Dict.create(a);
        try row.put(a, "Hash", .{ .uint64 = key });
        try rows.append(a, .{ .dict = row });
    }
    try std.testing.expectEqual(@as(usize, 0), objectKeyRowIndexFor(rows, 5));
    try std.testing.expectEqual(@as(usize, 2), objectKeyRowIndexFor(rows, 25));
    try std.testing.expectEqual(@as(usize, 3), objectKeyRowIndexFor(rows, 99));
}

/// A fountain fairy's ResetTypeValue without its coming back: set for good once set.
fn fountainFairyKeptGoneResetOf(value: i128) i128 {
    return value & ~@as(i128, fountain_fairy_key_comes_back_bit);
}

test "a fountain fairy's key: set for good as a rupee's" {
    try std.testing.expectEqual(@as(i128, 24), fountainFairyKeptGoneResetOf(25));
}

/// A supply object's ResetTypeValue without the supply reset: set for good once set, as a rupee's.
fn permanentResetOf(value: i128) i128 {
    return value & ~@as(i128, object_key_resets_bit);
}

/// A supply object's ResetTypeValue with the enemies' reset on entering the area instead of the supply reset.
fn areaEntryResetOf(value: i128) i128 {
    return (value & ~@as(i128, object_key_resets_bit)) | object_key_resets_on_area_entry_bit;
}

test "a pot's key: reset on entering its area again as an enemy's, or set for good as a rupee's" {
    // a pot's own value -> the enemies' own value
    try std.testing.expectEqual(@as(i128, 280), areaEntryResetOf(88));
    // a pot's own value -> the rupees' own value
    try std.testing.expectEqual(@as(i128, 24), permanentResetOf(88));
}

/// Does the save data have an IsGet.<actor> flag (set the first time the item is owned)?
pub fn isGetExists(world: *world_mod.World, actor: []const u8) PatchError!bool {
    const p = try probeOf(world);
    var buf: [256]u8 = undefined;
    const flag = std.fmt.bufPrint(&buf, "IsGet.{s}", .{actor}) catch return false;
    return p.hasFlag(flag);
}

/// Can the Adult Rolling Goron's flags be made (GameDataPatcher.addRollingGoronFlags)?
pub fn rollingGoronFixPossible(world: *world_mod.World) PatchError!bool {
    const p = try probeOf(world);
    return p.rollingGoronFlagsPossible();
}

/// Is `name` a plain Bool save flag?
pub fn boolExists(world: *world_mod.World, name: []const u8) PatchError!bool {
    const p = try probeOf(world);
    return p.isBool(name);
}

/// Can a new save own `actor` through its IsGet flag and a PouchData count (GameDataPatcher.grantItem)?
pub fn pouchEntryExists(world: *world_mod.World, actor: []const u8) PatchError!bool {
    const p = try probeOf(world);
    var buf: [256]u8 = undefined;
    const flag = std.fmt.bufPrint(&buf, "IsGet.{s}", .{actor}) catch return false;
    return p.hasFlag(flag) and p.pouchCountRow(actor) != null;
}

// --------------------------------------------------------------------------------------- the planned changes

pub const ChangeKind = enum { bool_flag, int_flag, quest, enum_value, string_array, item, new_exp };

/// One save-data edit for the seed's settings.
pub const Change = struct {
    kind: ChangeKind,
    flag: []const u8,
    bool_value: bool = true,
    int_value: i64 = 0,
    text: []const u8 = "",
    flags: []const []const u8 = &.{},
};

fn addChange(list: *std.ArrayList(Change), allocator: Allocator, change: Change) error{OutOfMemory}!void {
    try list.append(allocator, change);
}

fn played(allocator: Allocator, scene: []const u8) error{OutOfMemory}![]const u8 {
    return std.fmt.allocPrint(allocator, "HavePlayedEvent.{s}", .{scene});
}

/// The save-data edits for these settings, in the order they are applied.
pub fn plannedChanges(allocator: Allocator, st: *const Settings, ocarina_bridge_patched: bool) error{OutOfMemory}![]Change {
    var out: std.ArrayList(Change) = .empty;
    const forest_open_exit = st.is(.open_forest, "closed_deku") or st.is(.open_forest, "open");
    // Kokiri boy / invisible wall at the forest exit is gone
    if (forest_open_exit) try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = forest_exit, .bool_value = false });
    // Mido no longer blocks the path to the Deku Tree
    if (st.is(.open_forest, "open")) try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = forest_mido, .bool_value = false });
    if (st.is(.open_zora, "open")) {
        // King Zora has already read Ruto's letter and moved aside
        for (zora_open) |f| try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = f });
        try addChange(&out, allocator, .{ .kind = .quest, .flag = zora_open_quest_exp, .text = zora_open_quest_step });
    }
    // Door of Time quest starts at the step the open door follows
    if (st.is(.open_door, "open") and !st.flag(.skip_child_zelda))
        try addChange(&out, allocator, .{ .kind = .enum_value, .flag = door_quest_enum, .text = door_quest_step });
    // and the door's own opened flag, so it is open before Zelda is met too
    if (st.is(.open_door, "open")) try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = door_opened_flag });
    // Kakariko's Death Mountain gate starts open
    if (st.is(.open_dmt, "open")) try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = dmt_gate_open });
    // a new save owns Epona (the horse list the race fills); Epona's Song calls her
    if (st.flag(.skip_epona_race)) try addChange(&out, allocator, .{ .kind = .string_array, .flag = epona_owned_list, .text = epona_actor });
    // the Happy Mask Shop's quest is done: every mask sold and paid for, the shop lends them all
    if (st.flag(.skip_mask_quest)) {
        try addChange(&out, allocator, .{ .kind = .enum_value, .flag = mask_quest_enum, .text = mask_quest_complete_step });
        for (mask_quest_done_flags) |flag_name| try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = flag_name });
    }
    if (st.flag(.skip_story_scenes)) {
        for (area_intros) |ev| try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = try played(allocator, ev) });
        // the Lake Hylia intros are what put Kaepora on the lake for his optional ride
        try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = "Npc_Kaepora_LakeHrl_Appeared_FromValley" });
        for (area_intro_visits) |loc| {
            try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = try std.fmt.allocPrint(allocator, "IsVisitLocation.{s}", .{loc}) });
        }
    }
    if (st.is(.maps_compasses, "start_with")) {
        for (map_dungeons) |d| {
            for ([_][]const u8{ "IsGetMap", "IsGetCompass" }) |f| {
                try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = try std.fmt.allocPrint(allocator, "DungeonInfo.{s}.{s}", .{ d, f }) });
            }
        }
    }
    // Small Keys: Removed / Boss Keys: Removed. A dungeon's keys are in its DungeonInfo save entry: SmallKeyNum (held,
    // what the locked doors use), SmallKeyTotalNum (found) and IsGetBossKey. A new save starts with all of them, so
    // every door opens as if the keys were found (an extra key is harmless). As OotrR does
    // (key_adapter.start_dungeon_values).
    if (st.is(.small_keys, "remove")) {
        for (logic.key_dungeons) |d| {
            for ([_][]const u8{ "SmallKeyNum", "SmallKeyTotalNum" }) |f| {
                try addChange(&out, allocator, .{ .kind = .int_flag, .flag = try std.fmt.allocPrint(allocator, "DungeonInfo.{s}.{s}", .{ d.folder, f }), .int_value = d.keys });
            }
        }
    }
    if (st.is(.boss_keys, "remove")) {
        for (logic.key_dungeons) |d| {
            if (d.boss == null) continue;
            try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = try std.fmt.allocPrint(allocator, "DungeonInfo.{s}.IsGetBossKey", .{d.folder}) });
        }
    }
    if (st.flag(.shuffle_ocarinas) and !ocarina_bridge_patched) {
        // Fallback when the bridge trigger couldn't be patched (qol.patchOcarinaBridge): mark Saria's goodbye as
        // seen so the trigger never fires. Side effect: Saria's forest schedule treats her as gone from the start.
        for ([_][]const u8{ "Dm_Kokiri_0150", "Dm_Kokiri_0155" }) |ev| try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = try played(allocator, ev) });
    }
    if (st.flag(.skip_child_zelda)) {
        for (skip_zelda_quests) |q| try addChange(&out, allocator, .{ .kind = .quest, .flag = q.exp, .text = q.step });
        for (skip_zelda_played) |ev| try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = try played(allocator, ev) });
        for (skip_zelda_flags) |f| try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = f });
        for (skip_zelda_items) |actor| try addChange(&out, allocator, .{ .kind = .item, .flag = actor });
    }
    if (st.flag(.skip_kaepora)) {
        for (kaepora_scenes) |ev| try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = try played(allocator, ev) });
        for (skip_zelda_flags) |f| try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = f });
        for (skip_zelda_items) |actor| try addChange(&out, allocator, .{ .kind = .item, .flag = actor });
        if (!st.flag(.skip_child_zelda)) try addChange(&out, allocator, .{ .kind = .quest, .flag = kaepora_quest.exp, .text = kaepora_quest.step });
    }
    // Hyrule Field uses a "first visit" light table (the sun pinned at one angle) until this flag is set, which
    // vanilla does in Saria's bridge goodbye after the Deku Tree. Leaving the forest early kept the sun frozen.
    if (forest_open_exit or st.flag(.shuffle_ocarinas) or st.flag(.skip_child_zelda))
        try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = "HyruleField_ChangeENV" });
    // every seed: a new game starts outside the shop (faststart.startOutside), Saria's wake-up already done
    for (saria_intro) |f| try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = f });
    try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = "HavePlayedEvent.Dm_Kokiri_0030" });
    if (st.flag(.skip_deku_talk) and st.is(.open_forest, "open")) {
        for (deku_tree_talk_flags) |f| try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = f });
        for (deku_tree_talk_steps) |s| try addChange(&out, allocator, .{ .kind = .enum_value, .flag = s.name, .text = s.value });
    }
    if (st.flag(.skip_ganon_trials)) {
        for (ganon_trials) |t| {
            try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = try std.fmt.allocPrint(allocator, "InsideGanonCastle_Dungeon_BarrierRemove_{s}", .{t}) });
            try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = try std.fmt.allocPrint(allocator, "HavePlayedEvent.InsideGanonCastle_Dungeon_BarrierRemove_{s}", .{t}) });
        }
        // no trial barriers left; the tower barrier is gone
        try addChange(&out, allocator, .{ .kind = .int_flag, .flag = "InsideGanonCastle_Dungeon_Barrier_Count", .int_value = 0 });
        try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = "InsideGanonCastle_IsAllBarrierClear" });
        // the barrier-dispel scene that follows the last trial: the tower's lift only works once it has played
        try addChange(&out, allocator, .{ .kind = .bool_flag, .flag = "HavePlayedEvent.Dm_InsideGanonCastle_0090" });
    }
    // true when you own the Fairy Ocarina or the Ocarina of Time (replaces the met-Zelda check)
    if (st.flag(.saria_song_ocarina)) try addChange(&out, allocator, .{ .kind = .new_exp, .flag = saria_gate_new, .flags = &ocarina_flags });
    return out.toOwnedSlice(allocator);
}

pub const ShopPresence = struct {
    name: []const u8,
    condition: []const u8,
    negated: bool,
    owned: []const u8,
};

/// Applies the seed's save-data edits. `start_items`: actors a new save already owns (Skip Child Zelda);
/// `shop_presences`: computed flags for shuffled shelves with a story condition; `test_changes`: a test plan's quest
/// steps, flags and cutscenes (applied last). Returns false when the Saria gate
/// flag or the bridge could not be made (the caller warns).
pub fn apply(allocator: Allocator, world: *world_mod.World, patches: *patchset.PatchSet, st: *const Settings, progress: *Progress, ocarina_bridge_patched: bool, start_items: []const []const u8, shop_presences: []const ShopPresence, test_changes: []const Change) PatchError!bool {
    const rel = try world.find(allocator, "GameData", "GameDataList");
    const original = try patches.read(rel);
    var gd = try GameDataPatcher.init(allocator, rel, original.data, original.dictionary, progress);
    var ok = true;
    for (shop_presences) |p| {
        // the shelf's Presence already names this flag: without it the shelf would be broken
        if (!try gd.addShopPresence(p.name, p.condition, p.negated, p.owned)) {
            return progress.fail(error.NotAsExpected, "shop shelf condition {s} could not be made", .{p.name});
        }
    }
    for (start_items) |actor| {
        if (!try gd.grantItem(actor)) progress.log("warning: could not give {s} at the start", .{actor});
    }
    // a test plan's changes come last, so they win over what the settings set (teststart.zig checked each one)
    const settings_changes = try plannedChanges(allocator, st, ocarina_bridge_patched);
    const all_changes = std.mem.concat(allocator, Change, &.{ settings_changes, test_changes }) catch return error.OutOfMemory;
    for (all_changes) |c| {
        switch (c.kind) {
            .bool_flag => _ = try gd.setBool(c.flag, c.bool_value),
            .int_flag => _ = try gd.setInt(c.flag, c.int_value),
            .quest => _ = try gd.setQuestStep(c.flag, c.text),
            .enum_value => _ = try gd.setEnum(c.flag, c.text),
            .string_array => _ = try gd.setStringArray(c.flag, c.text),
            .item => _ = try gd.grantItem(c.flag),
            .new_exp => ok = (try gd.addBoolExpAny(c.flag, c.flags)) or gd.hasFlag(c.flag),
        }
    }
    // Hardcore: Start With One Heart. Both the life and the max life a new save starts with (hardcore.zig says which
    // entries); a test plan's own flags above may still set the life
    if (st.flag(.hardcore_one_heart_start)) {
        const max_life_set = try gd.setIntByHash(hardcore.max_life_flag_hash, hardcore.one_heart_start_life);
        const life_set = try gd.setInt(hardcore.current_life_flag, hardcore.one_heart_start_life);
        if (!max_life_set or !life_set) return progress.fail(error.NotAsExpected, "Start With One Heart: the save data's life entries aren't as expected", .{});
    }
    // Hardcore: Death Erases the Save marks a dead save with a saved flag of its own (hardcore.zig)
    if (st.flag(.hardcore_delete_save_on_death)) {
        if (!try gd.addSavedBool(hardcore.save_is_dead_flag, false, null)) return progress.fail(error.NotAsExpected, "the save data already has {s}", .{hardcore.save_is_dead_flag});
        // and counts the deaths in the account's option.sav, the file the game writes on the way to the title screen
        if (!try gd.addSavedIntInFile(hardcore.death_count_flag, hardcore.death_count_save_file_index)) return progress.fail(error.NotAsExpected, "the save data already has {s}", .{hardcore.death_count_flag});
    }
    if (!st.is(.rainbow_bridge, "vanilla")) {
        if (!try gd.rainbowBridge(BridgeNeeds.of(st.choice(.rainbow_bridge), st.int(.bridge_medallions), st.int(.bridge_tokens)))) ok = false;
    }
    // every seed: the adult Rolling Goron can still be stopped after the Fire quest moved past him
    // (qol.patchRollingGoronSchedule, which only runs when rollingGoronFixPossible says these can be made)
    if (!try gd.addRollingGoronFlags()) progress.log("warning: Rolling Goron: Fire quest flags not as expected; he can't be stopped after the quest moves on", .{});
    // Shuffle Dampe's Dig Spots: a saved flag per dig spot, set by its first dig (qol.dampePrizeAtShieldGrave)
    if (st.flag(.shuffle_dampe_dig_spots)) {
        for (world_mod.dampe_dig_spots) |spot| {
            if (!try gd.addSavedBool(spot.dug_flag, false, null)) return progress.fail(error.NotAsExpected, "the save data already has {s}", .{spot.dug_flag});
        }
    }
    // every seed: each Great Fairy fountain remembers its own reward (great_fairy_rewards.zig)
    for (great_fairy_rewards.fountains) |fountain| {
        if (!try gd.addSavedBool(fountain.reward_given_flag, false, null)) return progress.fail(error.NotAsExpected, "the save data already has {s}", .{fountain.reward_given_flag});
    }
    try gd.finish(patches);
    return ok;
}

test "Skip Mask Shop Quest completes the mask quest in the new save, and only with the setting on" {
    // why: a completed quest is what makes the shop lend every mask; without the first-talk flag the shop's first
    // talk would still play, and without the setting nothing about the quest may change
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const isMaskQuestChange = struct {
        fn check(change: Change) bool {
            if (std.mem.eql(u8, change.flag, mask_quest_enum)) return true;
            for (mask_quest_done_flags) |flag_name| if (std.mem.eql(u8, change.flag, flag_name)) return true;
            return false;
        }
    }.check;

    var settings_without_skip = Settings.defaults();
    for (try plannedChanges(allocator, &settings_without_skip, true)) |change| {
        try std.testing.expect(!isMaskQuestChange(change));
    }

    var settings_with_skip = Settings.defaults();
    settings_with_skip.set(.skip_mask_quest, .{ .boolean = true });
    const changes = try plannedChanges(allocator, &settings_with_skip, true);
    var quest_completed = false;
    var flags_set: usize = 0;
    for (changes) |change| {
        if (change.kind == .enum_value and std.mem.eql(u8, change.flag, mask_quest_enum)) {
            try std.testing.expectEqualStrings(mask_quest_complete_step, change.text);
            quest_completed = true;
        }
        for (mask_quest_done_flags) |flag_name| {
            if (change.kind == .bool_flag and std.mem.eql(u8, change.flag, flag_name) and change.bool_value) flags_set += 1;
        }
    }
    try std.testing.expect(quest_completed);
    try std.testing.expectEqual(mask_quest_done_flags.len, flags_set);
    // the quest enum's hash, as the save data lists it (game_data_flags.yml: Enum 0xea010310, ..., Complete)
    try std.testing.expectEqual(@as(u32, 0xea010310), mm3(mask_quest_enum));
}
