// Tests for goggles::generator::enemies (src/generator/enemies.c3).
//
// The first six tests are the Zig module's own tests. The others compare with a throwaway Zig program built from the
// frozen src/generator/enemies.zig (release 0.8.9; enemies_dump.zig in the thread's notes):
//   - a synthetic stage's written bytes and both random streams' states afterwards (runs anywhere);
//   - the extracted romfs: enemies.patch for seven seed keys and settings (totals, every emitted file's length,
//     FNV-1a, dictionary and original length) and randomize_stage on every stage file on its own (its result, the
//     written bytes and both streams' states afterwards): 259 lines, pinned by their FNV-1a;
//   - the game's .nup with baseline seed 1072's seed key: every emitted file compressed as the mod writer does (its
//     SHA-256), 7 of which are the baseline seed's own files byte for byte (the other 20 also hold item edits made
//     before this step, so only the Zig program's output can be compared for them).
// The romfs and .nup tests return early when the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::enemies;
import goggles::generator::enemies, goggles::generator::patchset;
import goggles::formats::byml, goggles::formats::zstd;
import goggles::game::world;
import goggles::core::rng, goggles::core::progress, goggles::core::fs, goggles::core::hash;
import std::io, std::collections::list, std::collections::set, std::math;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
const String GAME_NUP = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of TIme.nup";

fn void the_species_table_only_lets_sword_beatable_enemies_replace_others() @test
{
	String[*] never_in_the_table = { "Skulltula_Gold", "Boss", "Dictionary", "Scrub", "Dekubaba", "Poe_Big", "Haribote",
		"AlwaysRespawn", "ClimaxOnly", "Dinolfos", "Lizalfos", "Stalfos", "IronKnuckle", "ShellBlade", "Bubble_Blue",
		"Freezard" };
	foreach (usz i, entry : enemies::species_table)
	{
		assert(entry.actor.starts_with("Enemy_"));
		assert(entry.instance_heap_size > 0 && entry.model_height > 0);
		foreach (other : enemies::species_table[i + 1..]) assert(!mem::equals(entry.actor, other.actor));
		foreach (never : never_in_the_table)
		{
			if (!entry.actor.contains(never)) continue;
			// a Freezard may be taken away, never put in
			assert(mem::equals(never, "Freezard") && !entry.can_replace, "%s", entry.actor);
		}
	}
	assert(enemies::species_of("Enemy_Skulltula_Gold") == null);
	assert(enemies::species_of("Enemy_Keese") != null);
}

fn void a_replacement_shares_the_habitat_and_does_not_need_much_more_memory() @test
{
	Species* keese = enemies::species_of("Enemy_Keese");
	Species* wolfos = enemies::species_of("Enemy_Wolfos");
	Species* baby_dodongo = enemies::species_of("Enemy_BabyDodongo");
	Species* redead = enemies::species_of("Enemy_ReDead");
	Species* skulltula = enemies::species_of("Enemy_Skulltula");
	Species* octorok = enemies::species_of("Enemy_Octorok");
	Species* like_like = enemies::species_of("Enemy_LikeLike");
	// walkers stay walkers, flyers stay flyers
	assert(!enemies::replacement_fits(keese, wolfos));
	assert(enemies::replacement_fits(redead, wolfos));
	// a ceiling Skulltula may become a flyer, a flyer never a Skulltula
	assert(enemies::replacement_fits(skulltula, keese));
	assert(!enemies::replacement_fits(keese, skulltula));
	// water enemies stay in the water
	assert(!enemies::replacement_fits(octorok, keese));
	assert(enemies::replacement_fits(octorok, octorok));
	// a Like Like may go, but never comes in
	assert(enemies::replacement_fits(like_like, redead));
	assert(!enemies::replacement_fits(redead, like_like));
	// memory: a Baby Dodongo (0.57 MB) doesn't become a Wolfos (1.1 MB)
	assert(!enemies::replacement_fits(baby_dodongo, wolfos));
	assert(enemies::replacement_fits(baby_dodongo, enemies::species_of("Enemy_TorchSlug")));
}

fn void enemy_sizes_stay_in_their_range_and_fit_a_dungeons_doorways() @test
{
	SizeRange overworld = enemies::size_range_for(GROUND, false);
	assert(overworld.min == 0.5);
	assert(overworld.max == 2.0);
	SizeRange wall = enemies::size_range_for(WALL, true);
	assert(enemies::clamped_size(3.0, wall, 0.38f, true) == 1.25);
	SizeRange dungeon = enemies::size_range_for(GROUND, true);
	// a 2 m ReDead at most 1.4x in a dungeon (2.8 m), 2x outside
	double redead_in_dungeon = enemies::clamped_size(1.5, dungeon, 2.0, true);
	assert(redead_in_dungeon > 1.4 - 1e-9 && redead_in_dungeon < 1.4 + 1e-9);
	assert(enemies::clamped_size(2.0, overworld, 2.0, false) == 2.0);
	assert(enemies::clamped_size(0.1, overworld, 2.0, false) == 0.5);
	Rng size_rng = rng::from_seed(7);
	for (int i = 0; i < 200; i++)
	{
		double factor = enemies::random_size(&size_rng, overworld);
		assert(factor >= 0.5 && factor <= 2.0);
	}
}

fn void since_0_9_2_walkers_and_flyers_go_from_a_quarter_to_three_times_their_size() @test
{
	foreach (habitat : (Habitat[]){ GROUND, FLYING })
	{
		foreach (in_dungeon : (bool[]){ false, true })
		{
			SizeRange wide = enemies::size_range_for(habitat, in_dungeon, true);
			assert(wide.min == 0.25 && wide.max == 3.0);
		}
	}
	// walls, ceilings and water keep their narrow range
	SizeRange wall = enemies::size_range_for(WALL, false, true);
	assert(wall.min == 0.75 && wall.max == 1.25);
	// a dungeon still caps the height: a 2 m ReDead at most 1.4x
	double redead = enemies::clamped_size(3.0, enemies::size_range_for(GROUND, true, true), 2.0, true);
	assert(redead > 1.4 - 1e-9 && redead < 1.4 + 1e-9);
	// a 0.5 m Keese in the overworld may reach 3x and shrink to a quarter
	SizeRange overworld = enemies::size_range_for(FLYING, false, true);
	assert(enemies::clamped_size(3.0, overworld, 0.5, false) == 3.0);
	assert(enemies::clamped_size(0.1, overworld, 0.5, false) == 0.25);
	Rng size_rng = rng::from_seed(7);
	double smallest = 10;
	double largest = 0;
	for (int i = 0; i < 400; i++)
	{
		double factor = enemies::random_size(&size_rng, overworld);
		assert(factor >= 0.25 && factor <= 3.0);
		smallest = math::min(smallest, factor);
		largest = math::max(largest, factor);
	}
	assert(smallest < 0.35 && largest > 2.5);
}

<* A test stage: an enemy placement (hash, actor, Dynamic room) appended to `actors`. Zig: addTestEnemy. *>
fn byml::Dict* add_test_enemy(Allocator allocator, byml::Array* actors, ulong placement_hash, String actor_name, bool with_dynamic)
{
	byml::Dict* actor = byml::dict_create(allocator);
	actor.put("Gyaml", byml::string_value(actor_name));
	actor.put("Hash", byml::uint64_value(placement_hash));
	if (with_dynamic)
	{
		byml::Dict* dynamic = byml::dict_create(allocator);
		dynamic.put("DefaultDungeonRoomIndex", byml::int_value(4));
		dynamic.put("Keese_WaitRandFrameMax", byml::int_value(30));
		actor.put("Dynamic", byml::dict_value(dynamic));
	}
	actors.append(byml::dict_value(actor));
	return actor;
}

<*
 Zig's first stage test: 40 free Keese, a watched one (AiGroups), a linked one (an enemy counter), one with a
 Presence and a Gold Skulltula. Returns the root; the placements in the out parameters.
*>
fn byml::Dict* build_keese_stage(Allocator allocator, byml::Dict*[40]* free_keese, byml::Dict*[4]* untouched)
{
	byml::Dict* root = byml::dict_create(allocator);
	byml::Array* actors = byml::array_create(allocator);
	root.put("Actors", byml::array_value(actors));
	for (usz i = 0; i < 40; i++) (*free_keese)[i] = add_test_enemy(allocator, actors, 1000 + i, "Enemy_Keese", true);
	// a Keese a room's logic watches (AiGroups), one an enemy counter links to, one with a Presence, a Gold Skulltula
	(*untouched)[0] = add_test_enemy(allocator, actors, 1, "Enemy_Keese", false);
	(*untouched)[1] = add_test_enemy(allocator, actors, 2, "Enemy_Keese", false);
	byml::Dict* at_night = add_test_enemy(allocator, actors, 3, "Enemy_Keese", false);
	at_night.put("Presence", byml::dict_value(byml::dict_create(allocator)));
	(*untouched)[2] = at_night;
	(*untouched)[3] = add_test_enemy(allocator, actors, 4, "Enemy_Skulltula_Gold", false);
	byml::Dict* counter = byml::dict_create(allocator);
	counter.put("Gyaml", byml::string_value("Obj_EnemyCounter"));
	byml::Array* links = byml::array_create(allocator);
	byml::Dict* link = byml::dict_create(allocator);
	link.put("Src", byml::uint64_value(99));
	link.put("Dst", byml::uint64_value(2));
	links.append(byml::dict_value(link));
	counter.put("Links", byml::array_value(links));
	actors.append(byml::dict_value(counter));
	byml::Array* groups = byml::array_create(allocator);
	byml::Dict* group = byml::dict_create(allocator);
	byml::Array* references = byml::array_create(allocator);
	byml::Dict* reference = byml::dict_create(allocator);
	reference.put("Reference", byml::uint64_value(1));
	references.append(byml::dict_value(reference));
	group.put("References", byml::array_value(references));
	groups.append(byml::dict_value(group));
	root.put("AiGroups", byml::array_value(groups));
	return root;
}

fn void only_free_standing_enemies_change_within_their_habitat() @test
{
	DynamicArenaAllocator arena;
	arena.init(mem, 64 * 1024);
	defer arena.free();
	Allocator a = &arena;
	byml::Dict*[40] free_keese;
	byml::Dict*[4] untouched;
	byml::Dict* root = build_keese_stage(a, &free_keese, &untouched);

	Rng species_rng = rng::from_text("test|enemies");
	Rng size_rng = rng::from_text("test|enemy_size");
	StageResult result = enemies::randomize_stage(a, root, { .swap_species = true, .randomize_size = true, .in_dungeon = true }, &species_rng, &size_rng);
	assert(result.free_standing == 40);
	assert(result.swapped > 0);
	assert(result.resized == 40);

	HashSet{String} new_species;
	new_species.init(a);
	foreach (actor : free_keese)
	{
		Species* species = enemies::species_of(actor.get_string("Gyaml")!!);
		assert(species != null && species.habitat == FLYING);
		if (!mem::equals(species.actor, "Enemy_Keese"))
		{
			new_species.add(species.actor);
			// the room stays, the Keese's own parameter goes
			byml::Dict* dynamic = actor.get_dict("Dynamic")!!;
			assert(dynamic.get_int("DefaultDungeonRoomIndex")!! == 4);
			assert(!dynamic.contains("Keese_WaitRandFrameMax"));
		}
		double scale = actor.get_array("Scale")!!.items[0].as_float()!!;
		assert(scale >= 0.5 - 1e-6 && scale <= 1.5 + 1e-6);
	}
	assert((usz)new_species.count <= enemies::MAX_NEW_SPECIES_PER_STAGE);
	for (usz i = 0; i < 3; i++)
	{
		assert(mem::equals(untouched[i].get_string("Gyaml")!!, "Enemy_Keese"));
		assert(!untouched[i].contains("Scale"));
	}
	assert(mem::equals(untouched[3].get_string("Gyaml")!!, "Enemy_Skulltula_Gold"));
}

fn void the_same_seed_makes_the_same_enemies_whatever_the_size_setting() @test
{
	DynamicArenaAllocator arena;
	arena.init(mem, 64 * 1024);
	defer arena.free();
	Allocator a = &arena;
	String[20][2] chosen;
	for (usz run = 0; run < 2; run++)
	{
		byml::Dict* root = byml::dict_create(a);
		byml::Array* actors = byml::array_create(a);
		root.put("Actors", byml::array_value(actors));
		byml::Dict*[20] placed;
		foreach (usz i, &actor : placed)
		{
			*actor = add_test_enemy(a, actors, 500 + i, i % 2 == 0 ? "Enemy_ReDead" : "Enemy_Keese_Fire", false);
		}
		Rng species_rng = rng::from_text("same|enemies");
		Rng size_rng = rng::from_text("same|enemy_size");
		enemies::randomize_stage(a, root, { .swap_species = true, .randomize_size = run == 1, .in_dungeon = false }, &species_rng, &size_rng);
		foreach (usz i, actor : placed) chosen[run][i] = actor.get_string("Gyaml")!!;
	}
	for (usz i = 0; i < 20; i++) assert(mem::equals(chosen[0][i], chosen[1][i]));
}

<* Zig's last stage test: twelve ReDeads in room 4, a Keese in the boss's room 9, the boss. *>
fn byml::Dict* build_market_stage(Allocator allocator, byml::Dict*[12]* redeads, byml::Dict** keese_in_boss_room, byml::Dict** boss)
{
	byml::Dict* root = byml::dict_create(allocator);
	byml::Array* actors = byml::array_create(allocator);
	root.put("Actors", byml::array_value(actors));
	for (usz i = 0; i < 12; i++) (*redeads)[i] = add_test_enemy(allocator, actors, 700 + i, "Enemy_ReDead", true);
	*keese_in_boss_room = add_test_enemy(allocator, actors, 800, "Enemy_Keese", false);
	*boss = add_test_enemy(allocator, actors, 801, "Enemy_DungeonBoss_Gohma", false);
	foreach (actor : (byml::Dict*[]){ *keese_in_boss_room, *boss })
	{
		byml::Dict* dynamic = byml::dict_create(allocator);
		dynamic.put("DefaultDungeonRoomIndex", byml::int_value(9));
		actor.put("Dynamic", byml::dict_value(dynamic));
	}
	return root;
}

fn void every_free_enemy_changes_species_and_a_boss_room_is_left_alone() @test
{
	DynamicArenaAllocator arena;
	arena.init(mem, 64 * 1024);
	defer arena.free();
	Allocator a = &arena;
	byml::Dict*[12] redeads;
	byml::Dict* keese_in_boss_room;
	byml::Dict* boss;
	byml::Dict* root = build_market_stage(a, &redeads, &keese_in_boss_room, &boss);

	Rng species_rng = rng::from_text("market|enemies");
	Rng size_rng = rng::from_text("market|enemy_size");
	StageResult result = enemies::randomize_stage(a, root, { .swap_species = true, .randomize_size = true, .in_dungeon = false }, &species_rng, &size_rng);
	assert(result.free_standing == 12);
	assert(result.swapped == 12);
	foreach (actor : redeads) assert(!mem::equals("Enemy_ReDead", actor.get_string("Gyaml")!!));
	assert(mem::equals(keese_in_boss_room.get_string("Gyaml")!!, "Enemy_Keese"));
	assert(!keese_in_boss_room.contains("Scale"));
	assert(mem::equals(boss.get_string("Gyaml")!!, "Enemy_DungeonBoss_Gohma"));
	assert(!boss.contains("Scale"));

	// a boss without a room (Ganon's field): nothing in the file changes
	byml::Dict* field = byml::dict_create(a);
	byml::Array* field_actors = byml::array_create(a);
	field.put("Actors", byml::array_value(field_actors));
	byml::Dict* keese_on_field = add_test_enemy(a, field_actors, 900, "Enemy_Keese", false);
	add_test_enemy(a, field_actors, 901, "Enemy_DungeonBoss_Ganon", false);
	StageResult field_result = enemies::randomize_stage(a, field, { .swap_species = true, .randomize_size = true, .in_dungeon = false }, &species_rng, &size_rng);
	assert(field_result.swapped + field_result.resized == 0);
	assert(mem::equals(keese_on_field.get_string("Gyaml")!!, "Enemy_Keese"));
}

// ---------------------------------------------------------------------------------------------------------------------
// Parity with the Zig reference
// ---------------------------------------------------------------------------------------------------------------------

fn ulong fnv1a(char[] data)
{
	ulong running_hash = 0xcbf29ce484222325;
	foreach (byte : data) running_hash = (running_hash ^ byte) * 0x100000001b3;
	return running_hash;
}

<* What a stage gave: the written file's FNV-1a and both streams' states afterwards (the Zig program's "S" line). *>
fn String stage_outcome(Allocator allocator, byml::Dict* root, StageResult result, Rng* species_rng, Rng* size_rng)
{
	char[] written = byml::dump_default(allocator, byml::dict_value(root))!!;
	ulong[4] s1 = species_rng.prng.state;
	ulong[4] s2 = size_rng.prng.state;
	return string::format(allocator, "free=%d swapped=%d resized=%d out=%x species=%x.%x.%x.%x size=%x.%x.%x.%x",
		result.free_standing, result.swapped, result.resized, fnv1a(written), s1[0], s1[1], s1[2], s1[3], s2[0], s2[1],
		s2[2], s2[3]);
}

fn void synthetic_stages_come_out_as_zigs() @test
{
	DynamicArenaAllocator arena;
	arena.init(mem, 64 * 1024);
	defer arena.free();
	Allocator a = &arena;

	byml::Dict*[40] free_keese;
	byml::Dict*[4] untouched;
	byml::Dict* keese_stage = build_keese_stage(a, &free_keese, &untouched);
	Rng species_rng = rng::from_text("test|enemies");
	Rng size_rng = rng::from_text("test|enemy_size");
	StageResult result = enemies::randomize_stage(a, keese_stage, { .swap_species = true, .randomize_size = true, .in_dungeon = true }, &species_rng, &size_rng);
	String keese_outcome = stage_outcome(a, keese_stage, result, &species_rng, &size_rng);
	assert(mem::equals(keese_outcome, ZIG_KEESE_STAGE_OUTCOME), "%s", keese_outcome);

	byml::Dict*[12] redeads;
	byml::Dict* keese_in_boss_room;
	byml::Dict* boss;
	byml::Dict* market = build_market_stage(a, &redeads, &keese_in_boss_room, &boss);
	species_rng = rng::from_text("market|enemies");
	size_rng = rng::from_text("market|enemy_size");
	result = enemies::randomize_stage(a, market, { .swap_species = true, .randomize_size = true, .in_dungeon = false }, &species_rng, &size_rng);
	String market_outcome = stage_outcome(a, market, result, &species_rng, &size_rng);
	assert(mem::equals(market_outcome, ZIG_MARKET_STAGE_OUTCOME), "%s", market_outcome);
}

<* The Zig program's lines for the two synthetic stages above. *>
const String ZIG_KEESE_STAGE_OUTCOME = "free=40 swapped=40 resized=40 out=4dff1b062e380185 species=effea451f2b631ba.456746bb96143fc2.5005eb2c999beb23.3b83ac7c0ef934f8 size=22c7a2b61b238977.37661a4b9a5f87ab.e8ec69821f16491c.efd05c964d92b4f7";
const String ZIG_MARKET_STAGE_OUTCOME = "free=12 swapped=12 resized=12 out=16948e9d2e303b62 species=6d35bf1af489e5f.86976caaa231ad89.20c492f4c42283b8.35a0209d7afec7e3 size=aa030c26d7785ecc.2ba2fcd9763df50d.1b945704fd33b220.63cb5a0bb92b7789";

<* The settings combos of the romfs scenario: seed key, Randomize Enemies, Randomize Enemy Size. *>
struct ScenarioCombo
{
	String seed_key;
	bool swap_species;
	bool randomize_size;
}

const String SEED_1072_KEY = "0.8.8|1072|eJyrVipKzEvJz82sSo1PzUvNzUwtVrIqKSpN1UGTqIwvBjIhcrUAPz8VDw";

const ScenarioCombo[*] SCENARIO_COMBOS = {
	{ "seedA", true, true },
	{ "seedA", true, false },
	{ "seedA", false, true },
	{ "seedA", false, false },
	{ "0.8.8|12345|eJyrrgUAAXUA-Q", true, true },
	{ "0.8.8|K7QMZ2XRWD|eJyrrgUAAXUA-Q", true, false },
	{ SEED_1072_KEY, true, true },
};

<*
 Runs enemies.patch for each combo (or only seed 1072's, `with_compressed`) on a fresh patch set, appending the
 Zig program's lines to `out`; then, unless `with_compressed`, randomize_stage on every stage file on its own.
*>
fn void run_scenario(World* game_world, DString* out, bool with_compressed)
{
	Progress quiet = progress::silent();
	foreach (combo : SCENARIO_COMBOS)
	{
		if (with_compressed && !mem::equals(combo.seed_key, SEED_1072_KEY)) continue;
		DynamicArenaAllocator keep_arena;
		keep_arena.init(mem, 1024 * 1024);
		defer keep_arena.free();
		Allocator keep = &keep_arena;
		ScratchArena scratch;
		scratch.init(mem);
		defer scratch.free();
		PatchSet patches;
		patches.init(keep, &scratch, game_world);
		defer patches.free();
		Totals totals = enemies::patch(game_world, &patches, combo.seed_key, combo.swap_species, combo.randomize_size, &quiet)!!;
		out.appendf("COMBO %s swap=%s size=%s files=%d swapped=%d resized=%d free=%d\n", combo.seed_key, combo.swap_species,
			combo.randomize_size, totals.stage_files, totals.swapped, totals.resized, totals.free_standing);
		foreach (rel : patches.sorted_paths(keep))
		{
			Patched patched = patches.current.get(rel)!!;
			String dictionary = patched.dictionary.ptr ? patched.dictionary : "-null-";
			out.appendf("P %s len=%d fnv=%x dict=%s original=%d\n", rel, patched.data.len, fnv1a(patched.data), dictionary,
				patches.original_length.get(rel)!!);
			if (with_compressed)
			{
				char[] compressed = game_world.zs.compress(keep, patched.data, patched.dictionary)!!;
				out.appendf("Z romfs/%s %s\n", rel, (String)&&hash::hex_lower(hash::sha256_digest(compressed)));
			}
		}
	}
	if (with_compressed) return;

	// every stage file on its own: the result, the written bytes and both streams' states afterwards
	DynamicArenaAllocator list_arena;
	list_arena.init(mem, 64 * 1024);
	defer list_arena.free();
	Allocator lists = &list_arena;
	String[] folders = game_world.files.list_dir(lists, "Banc")!!;
	fs::sort_names(folders);
	foreach (folder : folders)
	{
		if (mem::equals(folder, "BancBasedResource") || mem::equals(folder, "DreamWorld") || mem::equals(folder, "SageRoom")) continue;
		String sub = string::format(lists, "Banc/%s", folder);
		if (!game_world.files.is_dir(sub)) continue;
		String[]? names = game_world.files.list_dir(lists, sub);
		if (catch names) continue;
		fs::sort_names(names);
		foreach (file_name : names)
		{
			if (!file_name.ends_with(".bcett.byml.zs") || file_name.starts_with("Demo_")) continue;
			String rel = string::format(lists, "Banc/%s/%s", folder, file_name);
			DynamicArenaAllocator file_arena;
			file_arena.init(mem, 1024 * 1024);
			defer file_arena.free();
			Allocator file_allocator = &file_arena;
			zstd::Decompressed decompressed = game_world.read_zs(file_allocator, rel)!!;
			byml::Dict* root = byml::load_dict(file_allocator, decompressed.data)!!;
			Rng species_rng = rng::from_text(string::format(file_allocator, "rng-check|enemies|%s", rel));
			Rng size_rng = rng::from_text(string::format(file_allocator, "rng-check|enemy_size|%s", rel));
			bool in_dungeon = world::is_dungeon(folder);
			StageResult result = enemies::randomize_stage(file_allocator, root,
				{ .swap_species = true, .randomize_size = true, .in_dungeon = in_dungeon }, &species_rng, &size_rng);
			out.appendf("S %s dungeon=%s %s\n", rel, in_dungeon, stage_outcome(file_allocator, root, result, &species_rng, &size_rng));
		}
	}
}

<* The Zig program's totals lines for the romfs (the whole output, 259 lines, is pinned by its FNV-1a below). *>
const String[*] ZIG_ROMFS_COMBO_LINES = {
	"COMBO seedA swap=true size=true files=27 swapped=212 resized=280 free=280",
	"COMBO seedA swap=true size=false files=21 swapped=212 resized=0 free=280",
	"COMBO seedA swap=false size=true files=27 swapped=0 resized=280 free=280",
	"COMBO seedA swap=false size=false files=0 swapped=0 resized=0 free=0",
	"COMBO 0.8.8|12345|eJyrrgUAAXUA-Q swap=true size=true files=27 swapped=212 resized=280 free=280",
	"COMBO 0.8.8|K7QMZ2XRWD|eJyrrgUAAXUA-Q swap=true size=false files=21 swapped=212 resized=0 free=280",
	"COMBO 0.8.8|1072|eJyrVipKzEvJz82sSo1PzUvNzUwtVrIqKSpN1UGTqIwvBjIhcrUAPz8VDw swap=true size=true files=27 swapped=212 resized=280 free=280",
};
const ulong ZIG_ROMFS_OUTPUT_FNV = 0x2c8386132cc12e14;
const usz ZIG_ROMFS_OUTPUT_LENGTH = 47640;

fn void the_romfs_scenario_comes_out_as_zigs() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("enemies_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	run_scenario(game_world, &out, false);
	foreach (combo_line : ZIG_ROMFS_COMBO_LINES)
	{
		assert(out.str_view().contains(combo_line), "missing: %s", combo_line);
	}
	assert((usz)out.len() == ZIG_ROMFS_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_ROMFS_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}

<* The Zig program's output for the .nup with seed 1072's key (55 lines), pinned by its FNV-1a. *>
const ulong ZIG_NUP_SEED_1072_OUTPUT_FNV = 0x7194a84f49eb1e55;
const usz ZIG_NUP_SEED_1072_OUTPUT_LENGTH = 7151;

<*
 The emitted files of seed 1072 that only this step changes: their SHA-256 in the baseline seed's manifest
 (seed-baseline/zig/manifest.json), equal to the Zig program's.
*>
const String[*] BASELINE_SEED_1072_FILES = {
	"Z romfs/Banc/DesertColossus/DesertColossus_Adult_Dynamic.bcett.byml.zs 1de0a0755d1422ff8f196a3f4d639ed4e412e81d1b7359b95b6cdc4f5b809a8c",
	"Z romfs/Banc/DesertColossus/DesertColossus_Child_Dynamic.bcett.byml.zs 15cc464cbbc4f8dcb2e61656833195a90181c5a3fd51f9d365293972db4cecf4",
	"Z romfs/Banc/HyruleCastle/HyruleCastle_Dynamic.bcett.byml.zs de1044eb42611d05ef77349662e01473471d27cb89b0fedc35147c3f01ac79f9",
	"Z romfs/Banc/InsideJabuJabuBelly/InsideJabuJabuBelly_Dynamic.bcett.byml.zs 2e79fc8c4cdf23994afb772eb8d4146d5dd5e61d44b5aabf3a9d6f89cd4177ef",
	"Z romfs/Banc/Market/Market_Adult_Dynamic.bcett.byml.zs 1062636d75a1c54d92c57b84c1608f7a5d2c13a372cfdc5f9f1882f67e8f21e1",
	"Z romfs/Banc/WaterTemple/WaterTemple_Dynamic.bcett.byml.zs 46ccaf0ec72faa94a7d938afa4c6d43188e410ba122909b2a90e993f5b9977db",
	"Z romfs/Banc/ZoraFountain/ZoraFountain_Child_Dynamic.bcett.byml.zs ff055b860041f9c27c39b2e405cb96f86bd4cf146020b767bb93c6d954947278",
};

fn void seed_1072_stage_files_come_out_as_the_baseline() @test
{
	if (!fs::exists(GAME_NUP))
	{
		io::printn("enemies_test: the game's .nup not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_NUP, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	run_scenario(game_world, &out, true);
	foreach (baseline_line : BASELINE_SEED_1072_FILES)
	{
		assert(out.str_view().contains(baseline_line), "differs from the baseline: %s", baseline_line);
	}
	assert((usz)out.len() == ZIG_NUP_SEED_1072_OUTPUT_LENGTH, "output length %d", out.len());
	assert(fnv1a(out.str_view()) == ZIG_NUP_SEED_1072_OUTPUT_FNV, "output FNV-1a %x", fnv1a(out.str_view()));
}
