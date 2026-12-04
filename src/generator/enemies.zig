//! Randomize Enemies and Randomize Enemy Size: the enemies standing around in the stages become other enemies of the
//! same kind, and (with the size setting) get a random size.
//!
//! A new feature of this project (neither OotrR nor Clawshot randomizes enemies), written straight in Zig. OotrR's
//! game/combat.py was the reference for which enemies a room's logic depends on.
//!
//! ---------------------------------------------------------------------------------------------- safety rules
//!
//! Which placements change. Only a "free-standing" enemy: an `Enemy_` placement of a species in `species_table`
//! that nothing else in its stage file points at. Checked in the dump (1.1.0 romfs, every Banc stage file but the
//! Demo_ ones and the BancBasedResource, DreamWorld and SageRoom folders): about 340 of the ~1400 enemy placements are
//! free-standing. An enemy is left as it is when
//!   - its hash is the Src or Dst of any placement's Links (an Obj_EnemyCounter, a door's shutter, a chest's appear
//!     switch, an event's EventProxyRequestActor...): something happens when it dies, or something creates it;
//!   - its hash is in an AiGroup's References: a room's logic module watches it (its Dead output opens a door or
//!     makes a chest appear: OotrR combat.py's "combat dependencies"), and in the dump that is how every Wolfos,
//!     Stalfos, Lizalfos, Dinolfos, Iron Knuckle, mini-boss and boss fight is wired;
//!   - its hash is in a SimultaneousGroups list (created together with other actors);
//!   - it has Links, Rails (a patrol route), a Presence (it appears only at night, or after a story step: an event or
//!     a cutscene), a Name (flows and modules find it by name) or a fixed drop (Drop__DropActor: it may drop
//!     something the player needs).
//! So an enemy that must be beaten to open a door or a chest, or that takes part in an event, is never changed, and
//! the logic never needs a changed enemy beaten: the player may always walk past it.
//!
//! Boss rooms: no enemy in a room (Dynamic DefaultDungeonRoomIndex) that holds a boss or a mini-boss (an `Enemy_`
//! actor with "Boss" in its name) is changed, and a stage file whose boss has no room (Ganon's field, the Gerudo
//! Fortress thieves) is left alone entirely. In the dump no boss room holds another enemy of the table, so this only
//! guards against a mistake; the bosses themselves are never in `species_table`.
//!
//! Every changed enemy becomes another species whenever one fits (it is never "randomized" into itself), and it is
//! the same placement, so it stands where the old enemy stood: only its actor (Gyaml) and Dynamic parameters change.
//!
//! Which species are never touched, whatever their placement: Gold Skulltulas (Tokensanity's checks), every boss,
//! mini-boss and `_Dictionary` actor, the Deku Scrubs (Business Scrubs sell items, the others come with their own
//! leaf actor), the Deku Babas (the natural source of Deku Sticks and Nuts, which the Deku Tree's webs and torches
//! need), the Big Poes and the Hyrule Field Poes (the Poe collector), the _Haribote decoys, the _AlwaysRespawn and
//! _ClimaxOnly copies, Skull Kid, Gohma's eggs, the flying pots, the Tricky Doors, the Wallmasters and Floormasters'
//! "Truth" copies, the Beamos on high places, and every species not in `species_table`.
//!
//! What a placement can become (`replacementFits`):
//!   - the same habitat: walkers stay walkers, flyers stay flyers, a wall Skullwalltula stays one, an Octorok stays in
//!     its water, a Blue Tektite (which walks on water) stays a Blue Tektite. A Skulltula hanging from a ceiling may
//!     also become a flyer (a flyer at a ceiling's spot flies off it), but never the other way round;
//!   - only species marked `can_replace`: every one of them can be beaten with any sword (the Kokiri Sword or Deku
//!     Sticks included), needs no fire (Freezards), light or shield (Blue Bubbles, Like Likes) or Hookshot
//!     (Dinolfos, Shell Blades), and isn't invisible. A harder enemy may become an easier one, never the reverse;
//!   - memory: the new species' instance heap (RSDB ActorInfo InstanceHeapSize) at most half again the old one's, or
//!     the old one's plus 300 KB (`max_heap_growth_*`). Each stage file also takes at most
//!     `max_new_species_per_stage` species it didn't already place: each new species loads its own model and
//!     animations into the area. No actor pack, size table entry or heap size is changed: every species used is the
//!     game's own, already loadable anywhere (its ActorInfo row and RESTBL entries stay valid).
//!   - a changed placement keeps only the generic DefaultDungeonRoomIndex from its Dynamic parameters: the others
//!     (Keese_WaitRandFrameMax, Poe_CustomTerritoryName...) belong to the old species.
//!
//! Sizes (`sizeRangeFor`, `clampedSize`): a factor drawn evenly on a log scale (as many shrink as grow):
//!   - walkers and flyers in the overworld: 0.5x to 2x;
//!   - walkers and flyers in a dungeon: 0.5x to 1.5x, and never taller than `max_dungeon_enemy_height` (doorways are
//!     about 3 m high);
//!   - wall and ceiling enemies, and enemies of the water: 0.75x to 1.25x (their bodies cling to the surface or float
//!     at the water line).
//! Only free-standing enemies are resized: an enemy whose death opens something keeps its size, so a room's kill
//! trigger or a door's frame never meets a giant.
//!
//! Placements: none. The choices come from their own random streams ("<seed key>|enemies|<stage file>" and
//! "...|enemy_size|..."), never the fill's, so turning either setting on or off moves no item, and the size setting
//! doesn't change which enemies are chosen. Not tested in-game yet.

const std = @import("std");
const byml = @import("../formats/byml.zig");
const world_mod = @import("../game/world.zig");
const patchset = @import("patchset.zig");
const Progress = @import("../core/Progress.zig");
const Rng = @import("../core/rng.zig").Rng;
const Allocator = std.mem.Allocator;
const PatchError = patchset.PatchError;
const PatchSet = patchset.PatchSet;
const World = world_mod.World;

/// Where an enemy lives, which its replacement must share (`replacementFits`).
pub const Habitat = enum {
    /// walks, crawls or stands on the floor
    ground,
    /// flies or floats in the air
    flying,
    /// hangs from a ceiling (a Skulltula)
    ceiling,
    /// clings to a wall (a Skullwalltula)
    wall,
    /// swims at the water line (an Octorok)
    water_surface,
    /// jumps about on water as well as on land (a Blue Tektite)
    water_walker,
};

/// One enemy species the randomizer may take away or put in another's place.
pub const Species = struct {
    actor: []const u8,
    habitat: Habitat,
    /// may be put in another enemy's place: any sword beats it, and it needs nothing else (see the file's comment)
    can_replace: bool,
    /// RSDB ActorInfo InstanceHeapSize (1.1.0 romfs): the memory one placement of it takes
    instance_heap_size: u32,
    /// RSDB ActorInfo ModelAabbMax.Y - ModelAabbMin.Y (m), for the dungeon size clamp
    model_height: f32,
};

/// The enemy species the randomizer works with, from the dump's ActorInfo rows. Sorted by habitat, then name.
pub const species_table = [_]Species{
    // ---- walkers
    .{ .actor = "Enemy_BabyDodongo", .habitat = .ground, .can_replace = true, .instance_heap_size = 574816, .model_height = 0.69 },
    .{ .actor = "Enemy_Dodongo", .habitat = .ground, .can_replace = true, .instance_heap_size = 750680, .model_height = 1.40 },
    .{ .actor = "Enemy_Gibdo", .habitat = .ground, .can_replace = true, .instance_heap_size = 954584, .model_height = 2.04 },
    .{ .actor = "Enemy_ReDead", .habitat = .ground, .can_replace = true, .instance_heap_size = 971784, .model_height = 1.99 },
    .{ .actor = "Enemy_Tektite_Red", .habitat = .ground, .can_replace = true, .instance_heap_size = 822472, .model_height = 0.66 },
    .{ .actor = "Enemy_TorchSlug", .habitat = .ground, .can_replace = true, .instance_heap_size = 710072, .model_height = 0.50 },
    .{ .actor = "Enemy_Wolfos", .habitat = .ground, .can_replace = true, .instance_heap_size = 1111136, .model_height = 1.84 },
    .{ .actor = "Enemy_Wolfos_White", .habitat = .ground, .can_replace = true, .instance_heap_size = 1112784, .model_height = 1.84 },
    // taken away only: a statue that needs bombs or arrows (Armos, Beamos), a shield eater (Like Like), fire (Freezard),
    // a hand from the floor (Floormaster), a big club-swinger (Moblin), Jabu-Jabu's tail creatures
    .{ .actor = "Enemy_Amos", .habitat = .ground, .can_replace = false, .instance_heap_size = 611128, .model_height = 2.30 },
    .{ .actor = "Enemy_Beamos", .habitat = .ground, .can_replace = false, .instance_heap_size = 399184, .model_height = 1.88 },
    .{ .actor = "Enemy_Floormaster", .habitat = .ground, .can_replace = false, .instance_heap_size = 606448, .model_height = 1.63 },
    .{ .actor = "Enemy_Freezard_Fixed", .habitat = .ground, .can_replace = false, .instance_heap_size = 497832, .model_height = 1.98 },
    .{ .actor = "Enemy_LikeLike", .habitat = .ground, .can_replace = false, .instance_heap_size = 770392, .model_height = 2.51 },
    .{ .actor = "Enemy_Moblin", .habitat = .ground, .can_replace = false, .instance_heap_size = 882648, .model_height = 4.81 },
    .{ .actor = "Enemy_Tailpasaran", .habitat = .ground, .can_replace = false, .instance_heap_size = 536504, .model_height = 0.71 },
    // ---- flyers
    .{ .actor = "Enemy_Biri", .habitat = .flying, .can_replace = true, .instance_heap_size = 693568, .model_height = 1.00 },
    .{ .actor = "Enemy_Bubble_Green", .habitat = .flying, .can_replace = true, .instance_heap_size = 764120, .model_height = 0.76 },
    .{ .actor = "Enemy_Bubble_Red", .habitat = .flying, .can_replace = true, .instance_heap_size = 727680, .model_height = 0.76 },
    .{ .actor = "Enemy_Guay_Fixed", .habitat = .flying, .can_replace = true, .instance_heap_size = 580216, .model_height = 0.56 },
    .{ .actor = "Enemy_Keese", .habitat = .flying, .can_replace = true, .instance_heap_size = 815568, .model_height = 0.25 },
    .{ .actor = "Enemy_Keese_Fire", .habitat = .flying, .can_replace = true, .instance_heap_size = 815864, .model_height = 0.25 },
    .{ .actor = "Enemy_Keese_Ice", .habitat = .flying, .can_replace = true, .instance_heap_size = 815920, .model_height = 0.25 },
    .{ .actor = "Enemy_Stinger", .habitat = .flying, .can_replace = true, .instance_heap_size = 801656, .model_height = 0.97 },
    // taken away only: the big Peahats and their carrier (a spinning plant over Hyrule Field), the Poes of the night
    .{ .actor = "Enemy_Peahat", .habitat = .flying, .can_replace = false, .instance_heap_size = 837528, .model_height = 7.61 },
    .{ .actor = "Enemy_Peahat_AircraftCarrier", .habitat = .flying, .can_replace = false, .instance_heap_size = 837360, .model_height = 7.61 },
    .{ .actor = "Enemy_Poe", .habitat = .flying, .can_replace = false, .instance_heap_size = 928648, .model_height = 1.43 },
    // ---- ceiling, wall, water
    .{ .actor = "Enemy_Skulltula", .habitat = .ceiling, .can_replace = true, .instance_heap_size = 854128, .model_height = 2.63 },
    // the invisible Skulltula (Lens of Truth) only becomes a visible one
    .{ .actor = "Enemy_Skulltula_Truth", .habitat = .ceiling, .can_replace = false, .instance_heap_size = 854192, .model_height = 2.63 },
    .{ .actor = "Enemy_Skullwalltula", .habitat = .wall, .can_replace = true, .instance_heap_size = 509536, .model_height = 0.38 },
    .{ .actor = "Enemy_Octorok", .habitat = .water_surface, .can_replace = true, .instance_heap_size = 613688, .model_height = 2.28 },
    .{ .actor = "Enemy_Tektite_Blue", .habitat = .water_walker, .can_replace = true, .instance_heap_size = 823624, .model_height = 0.65 },
};

/// The species table's entry for `actor`, or null for an enemy the randomizer leaves alone.
pub fn speciesOf(actor: []const u8) ?*const Species {
    for (&species_table) |*entry| if (std.mem.eql(u8, entry.actor, actor)) return entry;
    return null;
}

/// How much more memory a replacement may take than the enemy it replaces: half again, or this many bytes more,
/// whichever is larger (a Keese's 0.8 MB lets a Wolfos' 1.1 MB in, a Baby Dodongo's 0.57 MB doesn't).
const max_heap_growth_ratio: f64 = 1.5;
const max_heap_growth_bytes: u32 = 300 * 1024;
/// How many species a stage file may get that it didn't already place (each loads its own model and animations).
pub const max_new_species_per_stage: usize = 3;
/// The tallest a resized enemy may be in a dungeon (m): its doorways are about 3 m high.
pub const max_dungeon_enemy_height: f64 = 2.8;

/// May `replacement` take the place of `original`? (Same habitat, or a ceiling's spot for a flyer; a species any sword
/// beats; not much more memory.) An enemy may always stay itself when it can replace others.
pub fn replacementFits(original: *const Species, replacement: *const Species) bool {
    if (!replacement.can_replace) return false;
    const habitat_fits = replacement.habitat == original.habitat or
        (original.habitat == .ceiling and replacement.habitat == .flying);
    if (!habitat_fits) return false;
    const by_ratio: f64 = @as(f64, @floatFromInt(original.instance_heap_size)) * max_heap_growth_ratio;
    const by_bytes: f64 = @floatFromInt(original.instance_heap_size + max_heap_growth_bytes);
    return @as(f64, @floatFromInt(replacement.instance_heap_size)) <= @max(by_ratio, by_bytes);
}

/// The smallest and largest size factor for an enemy of `habitat`, in a dungeon or not.
pub const SizeRange = struct { min: f64, max: f64 };

pub fn sizeRangeFor(habitat: Habitat, in_dungeon: bool) SizeRange {
    return switch (habitat) {
        .ground, .flying => if (in_dungeon) .{ .min = 0.5, .max = 1.5 } else .{ .min = 0.5, .max = 2.0 },
        .ceiling, .wall, .water_surface, .water_walker => .{ .min = 0.75, .max = 1.25 },
    };
}

/// `factor` kept inside `range`, and in a dungeon low enough that the enemy is at most max_dungeon_enemy_height tall
/// (never below the range's own minimum: the dungeon's own enemies all fit at their normal size).
pub fn clampedSize(factor: f64, range: SizeRange, model_height: f64, in_dungeon: bool) f64 {
    var upper = range.max;
    if (in_dungeon and model_height > 0) upper = @min(upper, @max(range.min, max_dungeon_enemy_height / model_height));
    return std.math.clamp(factor, range.min, upper);
}

/// A size factor drawn evenly on a log scale within `range` (as likely to halve as to double).
fn randomSize(rng: *Rng, range: SizeRange) f64 {
    const low = @log(range.min);
    const high = @log(range.max);
    return @exp(low + (high - low) * rng.float());
}

/// What the randomizer does to one stage file.
pub const Options = struct {
    /// Randomize Enemies: free-standing enemies may become other species
    swap_species: bool,
    /// Randomize Enemy Size: free-standing enemies get a random size
    randomize_size: bool,
    /// the stage file belongs to a dungeon folder (smaller sizes)
    in_dungeon: bool,
};

pub const StageResult = struct {
    swapped: usize = 0,
    resized: usize = 0,
    /// the free-standing enemies found (whether changed or not)
    free_standing: usize = 0,
};

/// The placement hashes something in the stage points at: Links (both ends), AiGroups' References and
/// SimultaneousGroups (the file's comment says why each one counts).
fn collectTiedHashes(a: Allocator, root: *const byml.Dict, actors: *const byml.Array) PatchError!std.AutoHashMap(u64, void) {
    var tied = std.AutoHashMap(u64, void).init(a);
    for (actors.items.items) |value| {
        const actor = value.asDict() orelse continue;
        const links = actor.getArray("Links") orelse continue;
        for (links.items.items) |link_value| {
            const link = link_value.asDict() orelse continue;
            for ([_][]const u8{ "Src", "Dst" }) |end| {
                if (link.getInt(end)) |h| tied.put(hashOf(h), {}) catch return error.OutOfMemory;
            }
        }
    }
    if (root.getArray("AiGroups")) |groups| for (groups.items.items) |group_value| {
        const group = group_value.asDict() orelse continue;
        const references = group.getArray("References") orelse continue;
        for (references.items.items) |reference_value| {
            const reference = reference_value.asDict() orelse continue;
            if (reference.getInt("Reference")) |h| tied.put(hashOf(h), {}) catch return error.OutOfMemory;
        }
    };
    if (root.getArray("SimultaneousGroups")) |groups| for (groups.items.items) |group_value| {
        const group = group_value.asArray() orelse continue;
        for (group.items.items) |member| {
            if (member.asInt()) |h| tied.put(hashOf(h), {}) catch return error.OutOfMemory;
        }
    };
    return tied;
}

/// A placement hash as the u64 it is (BYML keeps it as U64; a signed read is masked).
fn hashOf(value: i128) u64 {
    return @truncate(@as(u128, @bitCast(value)));
}

/// Is this enemy placement free-standing (nothing depends on it; the file's comment)?
fn isFreeStanding(actor: *const byml.Dict, tied: *const std.AutoHashMap(u64, void)) bool {
    const hash = hashOf(actor.getInt("Hash") orelse return false);
    if (tied.contains(hash)) return false;
    for ([_][]const u8{ "Links", "Rails", "Presence", "Name" }) |key| if (actor.contains(key)) return false;
    if (actor.getDict("Dynamic")) |dynamic| {
        if (dynamic.contains("Drop__DropActor")) return false;
    }
    return true;
}

/// Is `gyaml` a dungeon boss or a mini-boss (or one of their parts)?
fn isBossActor(gyaml: []const u8) bool {
    // an enemy only: boss doors and boss keys are Obj_ actors
    return std.mem.startsWith(u8, gyaml, "Enemy_") and std.mem.indexOf(u8, gyaml, "Boss") != null;
}

/// A placement's dungeon room (Dynamic DefaultDungeonRoomIndex), if it has one.
fn roomOf(actor: *const byml.Dict) ?i128 {
    const dynamic = actor.getDict("Dynamic") orelse return null;
    return dynamic.getInt("DefaultDungeonRoomIndex");
}

/// The rooms of a stage file that hold a boss or a mini-boss: no enemy in them is changed, so a boss fight's arena
/// stays as the game made it. `boss_without_room`: a boss placement has no room (Ganon's field, the Gerudo Fortress
/// thieves), and then the whole stage file is left alone.
const BossRooms = struct {
    rooms: std.AutoHashMap(i128, void),
    boss_without_room: bool,
};

fn collectBossRooms(a: Allocator, actors: *const byml.Array) PatchError!BossRooms {
    var boss_rooms = BossRooms{ .rooms = std.AutoHashMap(i128, void).init(a), .boss_without_room = false };
    for (actors.items.items) |value| {
        const actor = value.asDict() orelse continue;
        const gyaml = actor.getString("Gyaml") orelse continue;
        if (!isBossActor(gyaml)) continue;
        if (roomOf(actor)) |room| {
            boss_rooms.rooms.put(room, {}) catch return error.OutOfMemory;
        } else {
            boss_rooms.boss_without_room = true;
        }
    }
    return boss_rooms;
}

/// A free-standing enemy of the stage and its species.
const Candidate = struct {
    actor: *byml.Dict,
    species: *const Species,
};

/// Randomizes the free-standing enemies of one stage file's tree (`root`, edited in place) by `options`, with species
/// choices from `species_rng` and sizes from `size_rng`. Allocations (new Dynamic and Scale values, scratch lists)
/// go to `a`, which must live as long as the tree.
pub fn randomizeStage(a: Allocator, root: *byml.Dict, options: Options, species_rng: *Rng, size_rng: *Rng) PatchError!StageResult {
    var result = StageResult{};
    const actors = root.getArray("Actors") orelse return result;
    var tied = try collectTiedHashes(a, root, actors);
    defer tied.deinit();

    // the species the stage places already (any placement, free-standing or not): free to use, nothing new to load
    var placed_species = std.StringHashMap(void).init(a);
    defer placed_species.deinit();
    var boss_rooms = try collectBossRooms(a, actors);
    defer boss_rooms.rooms.deinit();
    if (boss_rooms.boss_without_room) return result;
    var candidates: std.ArrayList(Candidate) = .empty;
    defer candidates.deinit(a);
    for (actors.items.items) |value| {
        const actor = value.asDict() orelse continue;
        const gyaml = actor.getString("Gyaml") orelse continue;
        if (!std.mem.startsWith(u8, gyaml, "Enemy_")) continue;
        placed_species.put(gyaml, {}) catch return error.OutOfMemory;
        const species = speciesOf(gyaml) orelse continue;
        if (!isFreeStanding(actor, &tied)) continue;
        if (roomOf(actor)) |room| if (boss_rooms.rooms.contains(room)) continue;
        candidates.append(a, .{ .actor = actor, .species = species }) catch return error.OutOfMemory;
    }
    result.free_standing = candidates.items.len;
    if (candidates.items.len == 0) return result;

    // the replacements this stage may use: the ones it already places, and up to max_new_species_per_stage new ones
    // that fit at least one of its free-standing enemies
    var usable: std.ArrayList(*const Species) = .empty;
    defer usable.deinit(a);
    if (options.swap_species) {
        // null once taken into `usable`
        var new_species: std.ArrayList(?*const Species) = .empty;
        defer new_species.deinit(a);
        for (&species_table) |*replacement| {
            if (!replacement.can_replace) continue;
            const fits_one = for (candidates.items) |candidate| {
                if (replacementFits(candidate.species, replacement)) break true;
            } else false;
            if (!fits_one) continue;
            if (placed_species.contains(replacement.actor)) {
                usable.append(a, replacement) catch return error.OutOfMemory;
            } else {
                new_species.append(a, replacement) catch return error.OutOfMemory;
            }
        }
        species_rng.shuffle(?*const Species, new_species.items);
        // first the new species an enemy needs (nothing the stage places already may take its place), then the rest
        // of the shuffled ones, up to max_new_species_per_stage
        var new_taken: usize = 0;
        for (candidates.items) |candidate| {
            if (new_taken == max_new_species_per_stage) break;
            if (hasOtherSpecies(candidate.species, usable.items)) continue;
            for (new_species.items) |*slot| {
                const replacement = slot.* orelse continue;
                if (replacement == candidate.species or !replacementFits(candidate.species, replacement)) continue;
                usable.append(a, replacement) catch return error.OutOfMemory;
                slot.* = null;
                new_taken += 1;
                break;
            }
        }
        for (new_species.items) |maybe_replacement| {
            if (new_taken == max_new_species_per_stage) break;
            const replacement = maybe_replacement orelse continue;
            usable.append(a, replacement) catch return error.OutOfMemory;
            new_taken += 1;
        }
    }

    var options_for_one: std.ArrayList(*const Species) = .empty;
    defer options_for_one.deinit(a);
    for (candidates.items) |candidate| {
        var final_species = candidate.species;
        if (options.swap_species) {
            // another species whenever one fits: an enemy keeps its own species only when nothing else may take its
            // place (an Octorok in its water, a Skullwalltula on its wall), so the area's enemies all change
            options_for_one.clearRetainingCapacity();
            for (usable.items) |replacement| {
                if (replacement == candidate.species) continue;
                if (replacementFits(candidate.species, replacement)) options_for_one.append(a, replacement) catch return error.OutOfMemory;
            }
            if (options_for_one.items.len > 0) {
                const chosen = options_for_one.items[species_rng.below(options_for_one.items.len)];
                if (chosen != candidate.species) {
                    try becomeSpecies(a, candidate.actor, chosen);
                    final_species = chosen;
                    result.swapped += 1;
                }
            }
        }
        if (options.randomize_size) {
            const range = sizeRangeFor(final_species.habitat, options.in_dungeon);
            const factor = clampedSize(randomSize(size_rng, range), range, final_species.model_height, options.in_dungeon);
            try scaleBy(a, candidate.actor, factor);
            result.resized += 1;
        }
    }
    return result;
}

/// Does `usable` hold a species other than `original` that may take its place?
fn hasOtherSpecies(original: *const Species, usable: []const *const Species) bool {
    for (usable) |replacement| {
        if (replacement != original and replacementFits(original, replacement)) return true;
    }
    return false;
}

/// Turns an enemy placement into `species`: its actor, and only the generic DefaultDungeonRoomIndex of its Dynamic
/// parameters (the others are the old species').
fn becomeSpecies(a: Allocator, actor: *byml.Dict, species: *const Species) PatchError!void {
    try actor.put(a, "Gyaml", .{ .string = species.actor });
    const old_dynamic = actor.getDict("Dynamic") orelse return;
    const kept = try byml.Dict.create(a);
    if (old_dynamic.get("DefaultDungeonRoomIndex")) |room| try kept.put(a, "DefaultDungeonRoomIndex", room);
    if (kept.entries.items.len == 0) {
        _ = actor.remove("Dynamic");
    } else {
        try actor.put(a, "Dynamic", .{ .dict = kept });
    }
}

/// Multiplies a placement's Scale by `factor` (a placement without one is 1x).
fn scaleBy(a: Allocator, actor: *byml.Dict, factor: f64) PatchError!void {
    var old = [3]f64{ 1.0, 1.0, 1.0 };
    if (actor.getArray("Scale")) |scale| {
        for (scale.items.items, 0..) |axis, i| {
            if (i < 3) old[i] = axis.asFloat() orelse 1.0;
        }
    }
    const scale = try byml.Array.create(a);
    for (old) |axis| try scale.append(a, .{ .float = @floatCast(axis * factor) });
    try actor.put(a, "Scale", .{ .array = scale });
}

/// The stage folders never changed (as world.zig's scan: the shared resources, the boss rush and the sages' room).
const skipped_folders = [_][]const u8{ "BancBasedResource", "DreamWorld", "SageRoom" };

pub const Totals = struct {
    stage_files: usize = 0,
    swapped: usize = 0,
    resized: usize = 0,
    free_standing: usize = 0,
};

/// Randomizes every stage file's free-standing enemies by the settings (`swap_species`, `randomize_size`), each file
/// with its own random streams from `seed_key`. Reads each file's latest version (patches.read), so the item edits
/// made before stay; one file per patch step.
pub fn patch(world: *World, patches: *PatchSet, seed_key: []const u8, swap_species: bool, randomize_size: bool, progress: *Progress) PatchError!Totals {
    var totals = Totals{};
    if (!swap_species and !randomize_size) return totals;
    var list_arena = std.heap.ArenaAllocator.init(world.gpa);
    defer list_arena.deinit();
    const l = list_arena.allocator();
    const folders = world.files.listDir(l, "Banc") catch return progress.fail(error.NotAsExpected, "the stage folders (Banc) couldn't be listed", .{});
    std.mem.sort([]const u8, folders, {}, lessString);
    for (folders) |folder| {
        if (isSkippedFolder(folder)) continue;
        const sub = std.fmt.allocPrint(l, "Banc/{s}", .{folder}) catch return error.OutOfMemory;
        if (!world.files.isDir(sub)) continue;
        const names = world.files.listDir(l, sub) catch continue;
        std.mem.sort([]const u8, names, {}, lessString);
        for (names) |file_name| {
            if (!std.mem.endsWith(u8, file_name, ".bcett.byml.zs") or std.mem.startsWith(u8, file_name, "Demo_")) continue;
            const rel = std.fmt.allocPrint(l, "Banc/{s}/{s}", .{ folder, file_name }) catch return error.OutOfMemory;
            const a = patches.allocator;
            const orig = try patches.read(rel);
            const root = byml.loadDict(a, orig.data) catch return progress.fail(error.InvalidData, "{s} is not as expected", .{rel});
            var species_rng = Rng.fromText(std.fmt.allocPrint(a, "{s}|enemies|{s}", .{ seed_key, rel }) catch return error.OutOfMemory);
            var size_rng = Rng.fromText(std.fmt.allocPrint(a, "{s}|enemy_size|{s}", .{ seed_key, rel }) catch return error.OutOfMemory);
            const result = try randomizeStage(a, root, .{
                .swap_species = swap_species,
                .randomize_size = randomize_size,
                .in_dungeon = world_mod.isDungeon(folder),
            }, &species_rng, &size_rng);
            totals.free_standing += result.free_standing;
            if (result.swapped > 0 or result.resized > 0) {
                try patches.emitZs(rel, orig, try byml.dumpDefault(a, .{ .dict = root }));
                totals.stage_files += 1;
                totals.swapped += result.swapped;
                totals.resized += result.resized;
            }
            patches.endStep();
        }
    }
    return totals;
}

fn isSkippedFolder(folder: []const u8) bool {
    for (skipped_folders) |skipped| if (std.mem.eql(u8, skipped, folder)) return true;
    return false;
}

fn lessString(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

// ------------------------------------------------------------------------------------------------------ tests

test "the species table: only sword-beatable enemies replace others, and the untouchable ones aren't in it" {
    for (species_table, 0..) |entry, i| {
        try std.testing.expect(std.mem.startsWith(u8, entry.actor, "Enemy_"));
        try std.testing.expect(entry.instance_heap_size > 0 and entry.model_height > 0);
        for (species_table[i + 1 ..]) |other| try std.testing.expect(!std.mem.eql(u8, entry.actor, other.actor));
        for ([_][]const u8{ "Skulltula_Gold", "Boss", "Dictionary", "Scrub", "Dekubaba", "Poe_Big", "Haribote", "AlwaysRespawn", "ClimaxOnly", "Dinolfos", "Lizalfos", "Stalfos", "IronKnuckle", "ShellBlade", "Bubble_Blue", "Freezard" }) |never| {
            if (std.mem.indexOf(u8, entry.actor, never) == null) continue;
            // a Freezard may be taken away, never put in
            try std.testing.expect(std.mem.eql(u8, never, "Freezard") and !entry.can_replace);
        }
    }
    try std.testing.expect(speciesOf("Enemy_Skulltula_Gold") == null);
    try std.testing.expect(speciesOf("Enemy_Keese") != null);
}

test "a replacement shares the habitat and doesn't need much more memory" {
    const keese = speciesOf("Enemy_Keese").?;
    const wolfos = speciesOf("Enemy_Wolfos").?;
    const baby_dodongo = speciesOf("Enemy_BabyDodongo").?;
    const redead = speciesOf("Enemy_ReDead").?;
    const skulltula = speciesOf("Enemy_Skulltula").?;
    const octorok = speciesOf("Enemy_Octorok").?;
    const like_like = speciesOf("Enemy_LikeLike").?;
    // walkers stay walkers, flyers stay flyers
    try std.testing.expect(!replacementFits(keese, wolfos));
    try std.testing.expect(replacementFits(redead, wolfos));
    // a ceiling Skulltula may become a flyer, a flyer never a Skulltula
    try std.testing.expect(replacementFits(skulltula, keese));
    try std.testing.expect(!replacementFits(keese, skulltula));
    // water enemies stay in the water
    try std.testing.expect(!replacementFits(octorok, keese));
    try std.testing.expect(replacementFits(octorok, octorok));
    // a Like Like may go, but never comes in
    try std.testing.expect(replacementFits(like_like, redead));
    try std.testing.expect(!replacementFits(redead, like_like));
    // memory: a Baby Dodongo (0.57 MB) doesn't become a Wolfos (1.1 MB)
    try std.testing.expect(!replacementFits(baby_dodongo, wolfos));
    try std.testing.expect(replacementFits(baby_dodongo, speciesOf("Enemy_TorchSlug").?));
}

test "enemy sizes stay in their range, and fit a dungeon's doorways" {
    const overworld = sizeRangeFor(.ground, false);
    try std.testing.expectEqual(@as(f64, 0.5), overworld.min);
    try std.testing.expectEqual(@as(f64, 2.0), overworld.max);
    const wall = sizeRangeFor(.wall, true);
    try std.testing.expectEqual(@as(f64, 1.25), clampedSize(3.0, wall, 0.38, true));
    const dungeon = sizeRangeFor(.ground, true);
    // a 2 m ReDead at most 1.4x in a dungeon (2.8 m), 2x outside
    try std.testing.expectApproxEqAbs(@as(f64, 1.4), clampedSize(1.5, dungeon, 2.0, true), 1e-9);
    try std.testing.expectEqual(@as(f64, 2.0), clampedSize(2.0, overworld, 2.0, false));
    try std.testing.expectEqual(@as(f64, 0.5), clampedSize(0.1, overworld, 2.0, false));
    var rng = Rng.init(7);
    for (0..200) |_| {
        const factor = randomSize(&rng, overworld);
        try std.testing.expect(factor >= 0.5 and factor <= 2.0);
    }
}

/// A test stage: an enemy placement (hash, actor, Dynamic room) appended to `actors`.
fn addTestEnemy(a: Allocator, actors: *byml.Array, hash: u64, actor_name: []const u8, with_dynamic: bool) !*byml.Dict {
    const actor = try byml.Dict.create(a);
    try actor.put(a, "Gyaml", .{ .string = actor_name });
    try actor.put(a, "Hash", .{ .uint64 = hash });
    if (with_dynamic) {
        const dynamic = try byml.Dict.create(a);
        try dynamic.put(a, "DefaultDungeonRoomIndex", .{ .int = 4 });
        try dynamic.put(a, "Keese_WaitRandFrameMax", .{ .int = 30 });
        try actor.put(a, "Dynamic", .{ .dict = dynamic });
    }
    try actors.append(a, .{ .dict = actor });
    return actor;
}

test "only free-standing enemies change, within their habitat, with the old species' parameters dropped" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try byml.Dict.create(a);
    const actors = try byml.Array.create(a);
    try root.put(a, "Actors", .{ .array = actors });

    var free_keese: std.ArrayList(*byml.Dict) = .empty;
    for (0..40) |i| try free_keese.append(a, try addTestEnemy(a, actors, 1000 + i, "Enemy_Keese", true));
    // a Keese a room's logic watches (AiGroups), one an enemy counter links to, one with a Presence, a Gold Skulltula
    const watched = try addTestEnemy(a, actors, 1, "Enemy_Keese", false);
    const linked = try addTestEnemy(a, actors, 2, "Enemy_Keese", false);
    const at_night = try addTestEnemy(a, actors, 3, "Enemy_Keese", false);
    try at_night.put(a, "Presence", .{ .dict = try byml.Dict.create(a) });
    const gold = try addTestEnemy(a, actors, 4, "Enemy_Skulltula_Gold", false);
    const counter = try byml.Dict.create(a);
    try counter.put(a, "Gyaml", .{ .string = "Obj_EnemyCounter" });
    const links = try byml.Array.create(a);
    const link = try byml.Dict.create(a);
    try link.put(a, "Src", .{ .uint64 = 99 });
    try link.put(a, "Dst", .{ .uint64 = 2 });
    try links.append(a, .{ .dict = link });
    try counter.put(a, "Links", .{ .array = links });
    try actors.append(a, .{ .dict = counter });
    const groups = try byml.Array.create(a);
    const group = try byml.Dict.create(a);
    const references = try byml.Array.create(a);
    const reference = try byml.Dict.create(a);
    try reference.put(a, "Reference", .{ .uint64 = 1 });
    try references.append(a, .{ .dict = reference });
    try group.put(a, "References", .{ .array = references });
    try groups.append(a, .{ .dict = group });
    try root.put(a, "AiGroups", .{ .array = groups });

    var species_rng = Rng.fromText("test|enemies");
    var size_rng = Rng.fromText("test|enemy_size");
    const result = try randomizeStage(a, root, .{ .swap_species = true, .randomize_size = true, .in_dungeon = true }, &species_rng, &size_rng);
    try std.testing.expectEqual(@as(usize, 40), result.free_standing);
    try std.testing.expect(result.swapped > 0);
    try std.testing.expectEqual(@as(usize, 40), result.resized);

    var new_species = std.StringHashMap(void).init(a);
    for (free_keese.items) |actor| {
        const species = speciesOf(actor.getString("Gyaml").?).?;
        try std.testing.expectEqual(Habitat.flying, species.habitat);
        if (!std.mem.eql(u8, species.actor, "Enemy_Keese")) {
            try new_species.put(species.actor, {});
            // the room stays, the Keese's own parameter goes
            const dynamic = actor.getDict("Dynamic").?;
            try std.testing.expectEqual(@as(?i128, 4), dynamic.getInt("DefaultDungeonRoomIndex"));
            try std.testing.expect(!dynamic.contains("Keese_WaitRandFrameMax"));
        }
        const scale = actor.getArray("Scale").?.items.items[0].asFloat().?;
        try std.testing.expect(scale >= 0.5 - 1e-6 and scale <= 1.5 + 1e-6);
    }
    try std.testing.expect(new_species.count() <= max_new_species_per_stage);
    for ([_]*byml.Dict{ watched, linked, at_night }) |actor| {
        try std.testing.expectEqualStrings("Enemy_Keese", actor.getString("Gyaml").?);
        try std.testing.expect(!actor.contains("Scale"));
    }
    try std.testing.expectEqualStrings("Enemy_Skulltula_Gold", gold.getString("Gyaml").?);
}

test "the same seed and stage make the same enemies, and the size setting doesn't change the species" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var chosen: [2][20][]const u8 = undefined;
    for (0..2) |run| {
        const root = try byml.Dict.create(a);
        const actors = try byml.Array.create(a);
        try root.put(a, "Actors", .{ .array = actors });
        var placed: [20]*byml.Dict = undefined;
        for (&placed, 0..) |*actor, i| actor.* = try addTestEnemy(a, actors, 500 + i, if (i % 2 == 0) "Enemy_ReDead" else "Enemy_Keese_Fire", false);
        var species_rng = Rng.fromText("same|enemies");
        var size_rng = Rng.fromText("same|enemy_size");
        _ = try randomizeStage(a, root, .{ .swap_species = true, .randomize_size = run == 1, .in_dungeon = false }, &species_rng, &size_rng);
        for (placed, 0..) |actor, i| chosen[run][i] = actor.getString("Gyaml").?;
    }
    for (chosen[0], chosen[1]) |first, second| try std.testing.expectEqualStrings(first, second);
}

test "every free-standing enemy changes species when another fits, and a boss's room is left alone" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try byml.Dict.create(a);
    const actors = try byml.Array.create(a);
    try root.put(a, "Actors", .{ .array = actors });

    // twelve ReDeads in room 4 (as in the adult Market), a Keese in the boss's room 9, the boss
    var redeads: [12]*byml.Dict = undefined;
    for (&redeads, 0..) |*actor, i| actor.* = try addTestEnemy(a, actors, 700 + i, "Enemy_ReDead", true);
    const keese_in_boss_room = try addTestEnemy(a, actors, 800, "Enemy_Keese", false);
    const boss = try addTestEnemy(a, actors, 801, "Enemy_DungeonBoss_Gohma", false);
    for ([_]*byml.Dict{ keese_in_boss_room, boss }) |actor| {
        const dynamic = try byml.Dict.create(a);
        try dynamic.put(a, "DefaultDungeonRoomIndex", .{ .int = 9 });
        try actor.put(a, "Dynamic", .{ .dict = dynamic });
    }

    var species_rng = Rng.fromText("market|enemies");
    var size_rng = Rng.fromText("market|enemy_size");
    const result = try randomizeStage(a, root, .{ .swap_species = true, .randomize_size = true, .in_dungeon = false }, &species_rng, &size_rng);
    try std.testing.expectEqual(@as(usize, 12), result.free_standing);
    try std.testing.expectEqual(@as(usize, 12), result.swapped);
    for (redeads) |actor| try std.testing.expect(!std.mem.eql(u8, "Enemy_ReDead", actor.getString("Gyaml").?));
    try std.testing.expectEqualStrings("Enemy_Keese", keese_in_boss_room.getString("Gyaml").?);
    try std.testing.expect(!keese_in_boss_room.contains("Scale"));
    try std.testing.expectEqualStrings("Enemy_DungeonBoss_Gohma", boss.getString("Gyaml").?);
    try std.testing.expect(!boss.contains("Scale"));

    // a boss without a room (Ganon's field): nothing in the file changes
    const field = try byml.Dict.create(a);
    const field_actors = try byml.Array.create(a);
    try field.put(a, "Actors", .{ .array = field_actors });
    const keese_on_field = try addTestEnemy(a, field_actors, 900, "Enemy_Keese", false);
    _ = try addTestEnemy(a, field_actors, 901, "Enemy_DungeonBoss_Ganon", false);
    const field_result = try randomizeStage(a, field, .{ .swap_species = true, .randomize_size = true, .in_dungeon = false }, &species_rng, &size_rng);
    try std.testing.expectEqual(@as(usize, 0), field_result.swapped + field_result.resized);
    try std.testing.expectEqualStrings("Enemy_Keese", keese_on_field.getString("Gyaml").?);
}
