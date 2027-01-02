// Randomize Enemies and Randomize Enemy Size: the enemies standing around in the stages become other enemies of the
// same kind, and (with the size setting) get a random size.
// Translated from src/generator/enemies.zig (Zig reference 0.8.9).
//
// A new feature of this project (neither OotrR nor Clawshot randomizes enemies), first written in Zig. OotrR's
// game/combat.py was the reference for which enemies a room's logic depends on.
//
// ---------------------------------------------------------------------------------------------- safety rules
//
// Which placements change. Only a "free-standing" enemy: an `Enemy_` placement of a species in `species_table` that
// nothing else in its stage file points at. Checked in the dump (1.1.0 romfs, every Banc stage file but the Demo_
// ones and the BancBasedResource, DreamWorld and SageRoom folders): about 340 of the ~1400 enemy placements are
// free-standing. An enemy is left as it is when
//   - its hash is the Src or Dst of any placement's Links (an Obj_EnemyCounter, a door's shutter, a chest's appear
//     switch, an event's EventProxyRequestActor...): something happens when it dies, or something creates it;
//   - its hash is in an AiGroup's References: a room's logic module watches it (its Dead output opens a door or
//     makes a chest appear: OotrR combat.py's "combat dependencies"), and in the dump that is how every Wolfos,
//     Stalfos, Lizalfos, Dinolfos, Iron Knuckle, mini-boss and boss fight is wired;
//   - its hash is in a SimultaneousGroups list (created together with other actors);
//   - it has Links, Rails (a patrol route), a Presence (it appears only at night, or after a story step: an event or
//     a cutscene), a Name (flows and modules find it by name) or a fixed drop (Drop__DropActor: it may drop
//     something the player needs).
// So an enemy that must be beaten to open a door or a chest, or that takes part in an event, is never changed, and
// the logic never needs a changed enemy beaten: the player may always walk past it.
//
// Boss rooms: no enemy in a room (Dynamic DefaultDungeonRoomIndex) that holds a boss or a mini-boss (an `Enemy_`
// actor with "Boss" in its name) is changed, and a stage file whose boss has no room (Ganon's field, the Gerudo
// Fortress thieves) is left alone entirely. In the dump no boss room holds another enemy of the table, so this only
// guards against a mistake; the bosses themselves are never in `species_table`.
//
// Every changed enemy becomes another species whenever one fits (it is never "randomized" into itself), and it is
// the same placement, so it stands where the old enemy stood: only its actor (Gyaml) and Dynamic parameters change.
//
// Which species are never touched, whatever their placement: Gold Skulltulas (Tokensanity's checks), every boss,
// mini-boss and `_Dictionary` actor, the Deku Scrubs (Business Scrubs sell items, the others come with their own
// leaf actor), the Deku Babas (the natural source of Deku Sticks and Nuts, which the Deku Tree's webs and torches
// need), the Big Poes and the Hyrule Field Poes (the Poe collector), the _Haribote decoys, the _AlwaysRespawn and
// _ClimaxOnly copies, Skull Kid, Gohma's eggs, the flying pots, the Tricky Doors, the Wallmasters and Floormasters'
// "Truth" copies, the Beamos on high places, and every species not in `species_table`.
//
// What a placement can become (`replacement_fits`):
//   - the same habitat: walkers stay walkers, flyers stay flyers, a wall Skullwalltula stays one, an Octorok stays in
//     its water, a Blue Tektite (which walks on water) stays a Blue Tektite. A Skulltula hanging from a ceiling may
//     also become a flyer (a flyer at a ceiling's spot flies off it), but never the other way round;
//   - only species marked `can_replace`: every one of them can be beaten with any sword (the Kokiri Sword or Deku
//     Sticks included), needs no fire (Freezards), light or shield (Blue Bubbles, Like Likes) or Hookshot
//     (Dinolfos, Shell Blades), and isn't invisible. A harder enemy may become an easier one, never the reverse;
//   - memory: the new species' instance heap (RSDB ActorInfo InstanceHeapSize) at most half again the old one's, or
//     the old one's plus 300 KB (MAX_HEAP_GROWTH_*). Each stage file also takes at most MAX_NEW_SPECIES_PER_STAGE
//     species it didn't already place: each new species loads its own model and animations into the area. No actor
//     pack, size table entry or heap size is changed: every species used is the game's own, already loadable
//     anywhere (its ActorInfo row and RESTBL entries stay valid).
//   - a changed placement keeps only the generic DefaultDungeonRoomIndex from its Dynamic parameters: the others
//     (Keese_WaitRandFrameMax, Poe_CustomTerritoryName...) belong to the old species.
//
// Sizes (`size_range_for`, `clamped_size`): a factor drawn evenly on a log scale (as many shrink as grow):
//   - walkers and flyers: 0.25x to 3x since logic version 0.9.2 (WIDE_SIZES), in a dungeon never taller than
//     MAX_DUNGEON_ENEMY_HEIGHT (doorways are about 3 m high). Older seeds keep their ranges so they rebuild the same:
//     0.5x to 2x in the overworld, 0.5x to 1.5x in a dungeon;
//   - wall and ceiling enemies, and enemies of the water: 0.75x to 1.25x (their bodies cling to the surface or float
//     at the water line).
// Only free-standing enemies are resized: an enemy whose death opens something keeps its size, so a room's kill
// trigger or a door's frame never meets a giant.
//
// Placements: none. The choices come from their own random streams ("<seed key>|enemies|<stage file>" and
// "...|enemy_size|..."), never the fill's, so turning either setting on or off moves no item, and the size setting
// doesn't change which enemies are chosen. Not tested in-game yet.
module goggles::generator::enemies;
import goggles::formats::byml;
import goggles::game::world;
import goggles::generator::patchset, goggles::generator::fill;
import goggles::core::progress, goggles::core::rng, goggles::core::fs, goggles::core::bytes, goggles::core::zig_math;
import std::collections::list, std::collections::set;
import std::math;

<* Where an enemy lives, which its replacement must share (`replacement_fits`). *>
enum Habitat : char
{
	// walks, crawls or stands on the floor
	GROUND,
	// flies or floats in the air
	FLYING,
	// hangs from a ceiling (a Skulltula)
	CEILING,
	// clings to a wall (a Skullwalltula)
	WALL,
	// swims at the water line (an Octorok)
	WATER_SURFACE,
	// jumps about on water as well as on land (a Blue Tektite)
	WATER_WALKER,
}

<* One enemy species the randomizer may take away or put in another's place. *>
struct Species
{
	String actor;
	Habitat habitat;
	<* may be put in another enemy's place: any sword beats it, and it needs nothing else (see the file's comment) *>
	bool can_replace;
	<* RSDB ActorInfo InstanceHeapSize (1.1.0 romfs): the memory one placement of it takes *>
	uint instance_heap_size;
	<* RSDB ActorInfo ModelAabbMax.Y - ModelAabbMin.Y (m), for the dungeon size clamp (an f32, as in Zig) *>
	float model_height;
}

<*
 The enemy species the randomizer works with, from the dump's ActorInfo rows. Sorted by habitat, then name.
 A global (not a const) so its entries have addresses: a species is identified by its entry's address, as in Zig.
 Never written to.
*>
Species[31] species_table = {
	// ---- walkers
	{ "Enemy_BabyDodongo", GROUND, true, 574816, 0.69f },
	{ "Enemy_Dodongo", GROUND, true, 750680, 1.40f },
	{ "Enemy_Gibdo", GROUND, true, 954584, 2.04f },
	{ "Enemy_ReDead", GROUND, true, 971784, 1.99f },
	{ "Enemy_Tektite_Red", GROUND, true, 822472, 0.66f },
	{ "Enemy_TorchSlug", GROUND, true, 710072, 0.50f },
	{ "Enemy_Wolfos", GROUND, true, 1111136, 1.84f },
	{ "Enemy_Wolfos_White", GROUND, true, 1112784, 1.84f },
	// taken away only: a statue that needs bombs or arrows (Armos, Beamos), a shield eater (Like Like), fire
	// (Freezard), a hand from the floor (Floormaster), a big club-swinger (Moblin), Jabu-Jabu's tail creatures
	{ "Enemy_Amos", GROUND, false, 611128, 2.30f },
	{ "Enemy_Beamos", GROUND, false, 399184, 1.88f },
	{ "Enemy_Floormaster", GROUND, false, 606448, 1.63f },
	{ "Enemy_Freezard_Fixed", GROUND, false, 497832, 1.98f },
	{ "Enemy_LikeLike", GROUND, false, 770392, 2.51f },
	{ "Enemy_Moblin", GROUND, false, 882648, 4.81f },
	{ "Enemy_Tailpasaran", GROUND, false, 536504, 0.71f },
	// ---- flyers
	{ "Enemy_Biri", FLYING, true, 693568, 1.00f },
	{ "Enemy_Bubble_Green", FLYING, true, 764120, 0.76f },
	{ "Enemy_Bubble_Red", FLYING, true, 727680, 0.76f },
	{ "Enemy_Guay_Fixed", FLYING, true, 580216, 0.56f },
	{ "Enemy_Keese", FLYING, true, 815568, 0.25f },
	{ "Enemy_Keese_Fire", FLYING, true, 815864, 0.25f },
	{ "Enemy_Keese_Ice", FLYING, true, 815920, 0.25f },
	{ "Enemy_Stinger", FLYING, true, 801656, 0.97f },
	// taken away only: the big Peahats and their carrier (a spinning plant over Hyrule Field), the Poes of the night
	{ "Enemy_Peahat", FLYING, false, 837528, 7.61f },
	{ "Enemy_Peahat_AircraftCarrier", FLYING, false, 837360, 7.61f },
	{ "Enemy_Poe", FLYING, false, 928648, 1.43f },
	// ---- ceiling, wall, water
	{ "Enemy_Skulltula", CEILING, true, 854128, 2.63f },
	// the invisible Skulltula (Lens of Truth) only becomes a visible one
	{ "Enemy_Skulltula_Truth", CEILING, false, 854192, 2.63f },
	{ "Enemy_Skullwalltula", WALL, true, 509536, 0.38f },
	{ "Enemy_Octorok", WATER_SURFACE, true, 613688, 2.28f },
	{ "Enemy_Tektite_Blue", WATER_WALKER, true, 823624, 0.65f },
};

<* The species table's entry for `actor`, or null for an enemy the randomizer leaves alone. Zig: speciesOf. *>
fn Species* species_of(String actor)
{
	foreach (&entry : species_table)
	{
		if (mem::equals(entry.actor, actor)) return entry;
	}
	return null;
}

<*
 How much more memory a replacement may take than the enemy it replaces: half again, or this many bytes more,
 whichever is larger (a Keese's 0.8 MB lets a Wolfos' 1.1 MB in, a Baby Dodongo's 0.57 MB doesn't).
*>
const double MAX_HEAP_GROWTH_RATIO @private = 1.5;
const uint MAX_HEAP_GROWTH_BYTES @private = 300 * 1024;
<* How many species a stage file may get that it didn't already place (each loads its own model and animations). *>
const usz MAX_NEW_SPECIES_PER_STAGE = 3;
<* The tallest a resized enemy may be in a dungeon (m): its doorways are about 3 m high. *>
const double MAX_DUNGEON_ENEMY_HEIGHT = 2.8;

<*
 May `replacement` take the place of `original`? (Same habitat, or a ceiling's spot for a flyer; a species any sword
 beats; not much more memory.) An enemy may always stay itself when it can replace others. Zig: replacementFits.
*>
fn bool replacement_fits(Species* original, Species* replacement)
{
	if (!replacement.can_replace) return false;
	bool habitat_fits = replacement.habitat == original.habitat
		|| (original.habitat == CEILING && replacement.habitat == FLYING);
	if (!habitat_fits) return false;
	double allowed_by_ratio = (double)original.instance_heap_size * MAX_HEAP_GROWTH_RATIO;
	// a u32 sum in Zig (trapping on overflow); every heap size in the table is far below the limit
	double allowed_by_bytes = (double)(original.instance_heap_size + MAX_HEAP_GROWTH_BYTES);
	return (double)replacement.instance_heap_size <= math::max(allowed_by_ratio, allowed_by_bytes);
}

<* The smallest and largest size factor for an enemy of a habitat, in a dungeon or not. *>
struct SizeRange
{
	double min;
	double max;
}

<* Walkers' and flyers' sizes since logic version 0.9.2: anywhere from a quarter to three times their size. *>
const SizeRange WIDE_SIZES = { .min = 0.25, .max = 3.0 };

<* Zig: sizeRangeFor (`wide_sizes` false). *>
fn SizeRange size_range_for(Habitat habitat, bool in_dungeon, bool wide_sizes = false)
{
	switch (habitat)
	{
		case GROUND:
		case FLYING:
			if (wide_sizes) return WIDE_SIZES;
			return in_dungeon ? { .min = 0.5, .max = 1.5 } : { .min = 0.5, .max = 2.0 };
		case CEILING:
		case WALL:
		case WATER_SURFACE:
		case WATER_WALKER:
			return { .min = 0.75, .max = 1.25 };
	}
}

<*
 `factor` kept inside `range`, and in a dungeon low enough that the enemy is at most MAX_DUNGEON_ENEMY_HEIGHT tall
 (never below the range's own minimum: the dungeon's own enemies all fit at their normal size). Zig: clampedSize.
*>
fn double clamped_size(double factor, SizeRange range, double model_height, bool in_dungeon)
{
	double upper = range.max;
	if (in_dungeon && model_height > 0)
	{
		upper = math::min(upper, math::max(range.min, MAX_DUNGEON_ENEMY_HEIGHT / model_height));
	}
	// Zig std.math.clamp: @max(lower, @min(value, upper))
	return math::max(range.min, math::min(factor, upper));
}

<*
 A size factor drawn evenly on a log scale within `range` (as likely to halve as to double): one `fraction` draw.
 Zig: randomSize. @log / @exp are Zig's own (core/zig_math: the C runtime's round some results differently).
*>
fn double random_size(Rng* size_rng, SizeRange range)
{
	double low = zig_math::log(range.min);
	double high = zig_math::log(range.max);
	return zig_math::exp(low + (high - low) * size_rng.fraction());
}

<* What the randomizer does to one stage file. Zig: Options. *>
struct StageOptions
{
	<* Randomize Enemies: free-standing enemies may become other species *>
	bool swap_species;
	<* Randomize Enemy Size: free-standing enemies get a random size *>
	bool randomize_size;
	<* the stage file belongs to a dungeon folder (smaller sizes) *>
	bool in_dungeon;
	<* logic version 0.9.2 or later: walkers and flyers get WIDE_SIZES *>
	bool wide_sizes;
}

<* Zig: StageResult (zeroed = Zig's defaults). *>
struct StageResult
{
	usz swapped;
	usz resized;
	<* the free-standing enemies found (whether changed or not) *>
	usz free_standing;
}

alias PlacementHashSet @private = HashSet{ulong};
alias RoomSet @private = HashSet{int128};
alias ActorNameSet @private = HashSet{String};

<* A placement hash as the u64 it is (BYML keeps it as U64; a signed read is masked). Zig: hashOf. *>
fn ulong hash_of(int128 value) @private => (ulong)value;

<*
 The placement hashes something in the stage points at: Links (both ends), AiGroups' References and
 SimultaneousGroups (the file's comment says why each one counts). The set uses `allocator`. Zig: collectTiedHashes.
*>
fn PlacementHashSet collect_tied_hashes(Allocator allocator, byml::Dict* root, byml::Array* actors) @private
{
	PlacementHashSet tied;
	tied.init(allocator);
	foreach (value : actors.items)
	{
		byml::Dict*? actor = value.as_dict();
		if (catch actor) continue;
		byml::Array*? links = actor.get_array("Links");
		if (catch links) continue;
		foreach (link_value : links.items)
		{
			byml::Dict*? link = link_value.as_dict();
			if (catch link) continue;
			if (try source_hash = link.get_int("Src")) tied.add(hash_of(source_hash));
			if (try destination_hash = link.get_int("Dst")) tied.add(hash_of(destination_hash));
		}
	}
	if (try groups = root.get_array("AiGroups"))
	{
		foreach (group_value : groups.items)
		{
			byml::Dict*? group = group_value.as_dict();
			if (catch group) continue;
			byml::Array*? references = group.get_array("References");
			if (catch references) continue;
			foreach (reference_value : references.items)
			{
				byml::Dict*? reference = reference_value.as_dict();
				if (catch reference) continue;
				if (try watched_hash = reference.get_int("Reference")) tied.add(hash_of(watched_hash));
			}
		}
	}
	if (try groups = root.get_array("SimultaneousGroups"))
	{
		foreach (group_value : groups.items)
		{
			byml::Array*? group = group_value.as_array();
			if (catch group) continue;
			foreach (member : group.items)
			{
				if (try member_hash = member.as_int()) tied.add(hash_of(member_hash));
			}
		}
	}
	return tied;
}

<* Is this enemy placement free-standing (nothing depends on it; the file's comment)? Zig: isFreeStanding. *>
fn bool is_free_standing(byml::Dict* actor, PlacementHashSet* tied) @private
{
	int128? placement_hash = actor.get_int("Hash");
	if (catch placement_hash) return false;
	if (tied.contains(hash_of(placement_hash))) return false;
	foreach (key : (String[]){ "Links", "Rails", "Presence", "Name" })
	{
		if (actor.contains(key)) return false;
	}
	if (try dynamic = actor.get_dict("Dynamic"))
	{
		if (dynamic.contains("Drop__DropActor")) return false;
	}
	return true;
}

<* Is `gyaml` a dungeon boss or a mini-boss (or one of their parts)? Zig: isBossActor. *>
fn bool is_boss_actor(String gyaml) @private
{
	// an enemy only: boss doors and boss keys are Obj_ actors
	return gyaml.starts_with("Enemy_") && gyaml.contains("Boss");
}

<* A placement's dungeon room (Dynamic DefaultDungeonRoomIndex), if it has one. Zig: roomOf (null = a fault). *>
fn int128? room_of(byml::Dict* actor) @private
{
	byml::Dict* dynamic = actor.get_dict("Dynamic")!;
	return dynamic.get_int("DefaultDungeonRoomIndex");
}

<*
 The rooms of a stage file that hold a boss or a mini-boss: no enemy in them is changed, so a boss fight's arena
 stays as the game made it. `boss_without_room`: a boss placement has no room (Ganon's field, the Gerudo Fortress
 thieves), and then the whole stage file is left alone. Zig: BossRooms.
*>
struct BossRooms @private
{
	RoomSet rooms;
	bool boss_without_room;
}

<* Zig: collectBossRooms. The set uses `allocator`. *>
fn BossRooms collect_boss_rooms(Allocator allocator, byml::Array* actors) @private
{
	BossRooms boss_rooms;
	boss_rooms.rooms.init(allocator);
	foreach (value : actors.items)
	{
		byml::Dict*? actor = value.as_dict();
		if (catch actor) continue;
		String? gyaml = actor.get_string("Gyaml");
		if (catch gyaml) continue;
		if (!is_boss_actor(gyaml)) continue;
		if (try room = room_of(actor))
		{
			boss_rooms.rooms.add(room);
		}
		else
		{
			boss_rooms.boss_without_room = true;
		}
	}
	return boss_rooms;
}

<* A free-standing enemy of the stage and its species. Zig: Candidate. *>
struct Candidate @private
{
	byml::Dict* actor;
	Species* species;
}

<*
 Randomizes the free-standing enemies of one stage file's tree (`root`, edited in place) by `options`, with species
 choices from `species_rng` and sizes from `size_rng`. Allocations (new Dynamic and Scale values, scratch lists)
 go to `allocator`, which must live as long as the tree (an arena: the scratch lists are freed, the tree's new
 values are not). Zig: randomizeStage.
*>
fn StageResult randomize_stage(Allocator allocator, byml::Dict* root, StageOptions options, Rng* species_rng, Rng* size_rng)
{
	StageResult result;
	byml::Array*? actors = root.get_array("Actors");
	if (catch actors) return result;
	PlacementHashSet tied = collect_tied_hashes(allocator, root, actors);
	defer tied.free();

	// the species the stage places already (any placement, free-standing or not): free to use, nothing new to load
	ActorNameSet placed_species;
	placed_species.init(allocator);
	defer placed_species.free();
	BossRooms boss_rooms = collect_boss_rooms(allocator, actors);
	defer boss_rooms.rooms.free();
	if (boss_rooms.boss_without_room) return result;
	List{Candidate} candidates;
	candidates.init(allocator);
	defer candidates.free();
	foreach (value : actors.items)
	{
		byml::Dict*? actor = value.as_dict();
		if (catch actor) continue;
		String? gyaml = actor.get_string("Gyaml");
		if (catch gyaml) continue;
		if (!gyaml.starts_with("Enemy_")) continue;
		placed_species.add(gyaml);
		Species* species = species_of(gyaml);
		if (!species) continue;
		if (!is_free_standing(actor, &tied)) continue;
		if (try room = room_of(actor))
		{
			if (boss_rooms.rooms.contains(room)) continue;
		}
		candidates.push({ .actor = actor, .species = species });
	}
	result.free_standing = (usz)candidates.len();
	if (candidates.len() == 0) return result;

	// the replacements this stage may use: the ones it already places, and up to MAX_NEW_SPECIES_PER_STAGE new ones
	// that fit at least one of its free-standing enemies
	List{Species*} usable;
	usable.init(allocator);
	defer usable.free();
	if (options.swap_species)
	{
		// null once taken into `usable`
		List{Species*} new_species;
		new_species.init(allocator);
		defer new_species.free();
		foreach (&replacement : species_table)
		{
			if (!replacement.can_replace) continue;
			bool fits_one = false;
			foreach (candidate : candidates)
			{
				if (replacement_fits(candidate.species, replacement))
				{
					fits_one = true;
					break;
				}
			}
			if (!fits_one) continue;
			if (placed_species.contains(replacement.actor))
			{
				usable.push(replacement);
			}
			else
			{
				new_species.push(replacement);
			}
		}
		species_rng.shuffle(new_species.array_view());
		// first the new species an enemy needs (nothing the stage places already may take its place), then the rest
		// of the shuffled ones, up to MAX_NEW_SPECIES_PER_STAGE
		usz new_taken = 0;
		foreach (candidate : candidates)
		{
			if (new_taken == MAX_NEW_SPECIES_PER_STAGE) break;
			if (has_other_species(candidate.species, usable.array_view())) continue;
			foreach (&slot : new_species)
			{
				Species* replacement = *slot;
				if (!replacement) continue;
				if (replacement == candidate.species || !replacement_fits(candidate.species, replacement)) continue;
				usable.push(replacement);
				*slot = null;
				new_taken++;
				break;
			}
		}
		foreach (replacement : new_species)
		{
			if (new_taken == MAX_NEW_SPECIES_PER_STAGE) break;
			if (!replacement) continue;
			usable.push(replacement);
			new_taken++;
		}
	}

	List{Species*} options_for_one;
	options_for_one.init(allocator);
	defer options_for_one.free();
	foreach (candidate : candidates)
	{
		Species* final_species = candidate.species;
		if (options.swap_species)
		{
			// another species whenever one fits: an enemy keeps its own species only when nothing else may take its
			// place (an Octorok in its water, a Skullwalltula on its wall), so the area's enemies all change
			options_for_one.clear();
			foreach (replacement : usable)
			{
				if (replacement == candidate.species) continue;
				if (replacement_fits(candidate.species, replacement)) options_for_one.push(replacement);
			}
			if (options_for_one.len() > 0)
			{
				Species* chosen = options_for_one[(sz)species_rng.below((usz)options_for_one.len())];
				if (chosen != candidate.species)
				{
					become_species(allocator, candidate.actor, chosen);
					final_species = chosen;
					result.swapped++;
				}
			}
		}
		if (options.randomize_size)
		{
			SizeRange range = size_range_for(final_species.habitat, options.in_dungeon, options.wide_sizes);
			double factor = clamped_size(random_size(size_rng, range), range, final_species.model_height, options.in_dungeon);
			scale_by(allocator, candidate.actor, factor);
			result.resized++;
		}
	}
	return result;
}

<* Does `usable` hold a species other than `original` that may take its place? Zig: hasOtherSpecies. *>
fn bool has_other_species(Species* original, Species*[] usable) @private
{
	foreach (replacement : usable)
	{
		if (replacement != original && replacement_fits(original, replacement)) return true;
	}
	return false;
}

<*
 Turns an enemy placement into `species`: its actor, and only the generic DefaultDungeonRoomIndex of its Dynamic
 parameters (the others are the old species'). The new Dynamic goes to `allocator`. Zig: becomeSpecies.
*>
fn void become_species(Allocator allocator, byml::Dict* actor, Species* species) @private
{
	actor.put("Gyaml", byml::string_value(species.actor));
	byml::Dict*? old_dynamic = actor.get_dict("Dynamic");
	if (catch old_dynamic) return;
	byml::Dict* kept = byml::dict_create(allocator);
	if (try room = old_dynamic.get("DefaultDungeonRoomIndex")) kept.put("DefaultDungeonRoomIndex", room);
	if (kept.entries.len() == 0)
	{
		actor.remove("Dynamic");
	}
	else
	{
		actor.put("Dynamic", byml::dict_value(kept));
	}
}

<* Multiplies a placement's Scale by `factor` (a placement without one is 1x). Zig: scaleBy. *>
fn void scale_by(Allocator allocator, byml::Dict* actor, double factor) @private
{
	double[3] old = { 1.0, 1.0, 1.0 };
	if (try scale = actor.get_array("Scale"))
	{
		foreach (usz axis_index, axis : scale.items)
		{
			if (axis_index < 3) old[axis_index] = axis.as_float() ?? 1.0;
		}
	}
	byml::Array* new_scale = byml::array_create(allocator);
	// Zig @floatCast(f64 -> f32): round to nearest, as C3's cast
	foreach (axis : old) new_scale.append(byml::float_value((float)(axis * factor)));
	actor.put("Scale", byml::array_value(new_scale));
}

<* The stage folders never changed (as world's scan: the shared resources, the boss rush and the sages' room). *>
const String[*] SKIPPED_FOLDERS @private = { "BancBasedResource", "DreamWorld", "SageRoom" };

<* Zig: Totals (zeroed = Zig's defaults). *>
struct Totals
{
	usz stage_files;
	usz swapped;
	usz resized;
	usz free_standing;
}

<*
 Randomizes every stage file's free-standing enemies by the settings (`swap_species`, `randomize_size`), each file
 with its own random streams from `seed_key`. Reads each file's latest version (patches.read), so the item edits
 made before stay; one file per patch step. Faults: patchset::NOT_AS_EXPECTED (Banc can't be listed),
 bytes::INVALID_DATA (a stage file isn't BYML), and what patches.read / emit_zs report. Zig: patch.
*>
fn Totals? patch(World* game_world, PatchSet* patches, String seed_key, bool swap_species, bool randomize_size, Progress* progress)
{
	Totals totals;
	if (!swap_species && !randomize_size) return totals;
	// 0.9.2 widened the sizes; an older seed keeps its own so it rebuilds the same. A key without a version (the Zig
	// comparisons' bare "seedA") is an old one here: every seed the generator makes starts with its version.
	bool wide_sizes = seed_key.contains("|") && fill::logic_version_at_least(seed_key, 0, 9, 2);
	DynamicArenaAllocator list_arena;
	list_arena.init(game_world.gpa, 64 * 1024);
	defer list_arena.free();
	Allocator lists = &list_arena;
	String[]? folders = game_world.files.list_dir(lists, "Banc");
	if (catch folders) return progress.fail(patchset::NOT_AS_EXPECTED, "the stage folders (Banc) couldn't be listed")~;
	fs::sort_names(folders);
	foreach (folder : folders)
	{
		if (is_skipped_folder(folder)) continue;
		String sub = string::format(lists, "Banc/%s", folder);
		if (!game_world.files.is_dir(sub)) continue;
		String[]? names = game_world.files.list_dir(lists, sub);
		if (catch names) continue;
		fs::sort_names(names);
		foreach (file_name : names)
		{
			if (!file_name.ends_with(".bcett.byml.zs") || file_name.starts_with("Demo_")) continue;
			String rel = string::format(lists, "Banc/%s/%s", folder, file_name);
			Allocator step = patches.allocator;
			patchset::Latest original = patches.read(rel)!;
			byml::Dict*? root = byml::load_dict(step, original.data);
			if (catch root) return progress.fail(bytes::INVALID_DATA, "%s is not as expected", rel)~;
			Rng species_rng = rng::from_text(string::format(step, "%s|enemies|%s", seed_key, rel));
			Rng size_rng = rng::from_text(string::format(step, "%s|enemy_size|%s", seed_key, rel));
			StageResult result = randomize_stage(step, root, {
				.swap_species = swap_species,
				.randomize_size = randomize_size,
				.in_dungeon = world::is_dungeon(folder),
				.wide_sizes = wide_sizes,
			}, &species_rng, &size_rng);
			totals.free_standing += result.free_standing;
			if (result.swapped > 0 || result.resized > 0)
			{
				char[] new_bytes = byml::dump_default(step, byml::dict_value(root))!;
				patches.emit_zs(rel, original, new_bytes)!;
				totals.stage_files++;
				totals.swapped += result.swapped;
				totals.resized += result.resized;
			}
			patches.end_step();
		}
	}
	return totals;
}

fn bool is_skipped_folder(String folder) @private
{
	foreach (skipped : SKIPPED_FOLDERS)
	{
		if (mem::equals(skipped, folder)) return true;
	}
	return false;
}
