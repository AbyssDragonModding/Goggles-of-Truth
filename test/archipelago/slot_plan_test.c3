// Tests for goggles::archipelago::slot_plan (src/archipelago/slot_plan.c3): the slot plan the apworld reads matches the
// randomizer's own Plan, and Archipelago gets as many items as locations. Debug builds only (GOGGLES_ARCHIPELAGO).
module goggles::tests::archipelago::slot_plan_test @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::slot_plan, goggles::archipelago::world_data, goggles::ui::archipelago_tab;
import goggles::game::world, goggles::generator::fill, goggles::settings::settings, goggles::settings::table;
import goggles::logic::logic;
import goggles::core::fs, goggles::core::progress;
import std::encoding::json, std::encoding::base64, std::collections::object, std::io;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

fn void a_bitset_numbers_its_bits_from_the_lowest() @test
{
	@pool()
	{
		bool[10] flags = { true, false, false, true, false, false, false, false, false, true };
		char[] bytes = base64::tdecode(slot_plan::bitset_base64(tmem, &flags))!!;
		assert(bytes.len == 2 && bytes[0] == 0b0000_1001 && bytes[1] == 0b0000_0010);
	};
}

fn usz bits_set(String base64_text) @local
{
	char[] bytes = base64::tdecode(base64_text)!!;
	usz count = 0;
	foreach (byte : bytes) for (usz bit = 0; bit < 8; bit++) if (byte & (1 << bit)) count++;
	return count;
}

<*
 For the default settings and every preset: the plan's shuffled spots, pool and fixed spots, as the Plan has them.
 Each is also left as a player settings file in build/archipelago/players (Preset0.yaml...), for trying them in
 Archipelago (docs/ARCHIPELAGO.md).
*>
fn void a_slot_plan_matches_the_randomizers_plan() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("slot_plan_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	for (usz preset = 0; preset <= table::PRESETS.len; preset++)
	{
		@pool()
		{
			Settings chosen = settings::defaults();
			if (preset < table::PRESETS.len) chosen = settings::apply_preset(chosen, &table::PRESETS[preset]);
			DynamicArenaAllocator arena;
			arena.init(mem, 256 * 1024);
			defer arena.free();
			Plan* plan = slot_plan::make_plan(&arena, game_world, &chosen, "slot-plan-test")!!;
			DString text;
			text.tinit();
			slot_plan::append_plan(&text, plan, "slot-plan-test");
			Object* parsed = json::tparse(text.str_view())!!;

			assert(parsed.get_string("seed")!! == "slot-plan-test");
			assert(parsed.get_string("settings_string")!! == settings::to_string(tmem, &chosen));
			usz shuffled = bits_set(parsed.get_string("shuffled")!!);
			assert(shuffled == (usz)plan.shuffled.len(), "preset %d: %d shuffled bits for %d spots", preset, shuffled, plan.shuffled.len());
			// Archipelago needs one item per location: the pool is as long as the shuffled spots the logic can reach, and
			// the junk set aside covers the rest
			usz unreachable = bits_set(parsed.get_string("unreachable")!!);
			Object* pool = parsed.get("pool")!!;
			long pool_size = 0;
			pool.@each_entry(; String key, Object* count) { pool_size += (long)count.i; };
			assert(pool_size == (long)(shuffled - unreachable), "preset %d: %d items for %d locations", preset, pool_size,
				shuffled - unreachable);
			long set_aside = 0;
			parsed.get("unreachable_junk")!!.@each_entry(; String key, Object* count) { set_aside += (long)count.i; };
			assert(set_aside == (long)unreachable, "preset %d: %d junk for %d unreachable spots", preset, set_aside, unreachable);
			Object* fixed = parsed.get("fixed")!!;
			for (sz i = 0; i < fixed.get_len(); i++)
			{
				Object* entry = fixed.get_at(i);
				usz index = (usz)entry.get_long_at(0)!!;
				assert(!plan.is_shuffled[index] && game_world.items.name(plan.fixed[index]) == entry.get_string_at(1)!!);
			}
			Object* options = parsed.get("options")!!;
			assert(options.get_bool("start_adult")!! == plan.options.start_adult);
			assert(options.get("key_ring")!!.get_len() == 8);
			// the limits: a spot in a forbidden group refuses exactly those items (Plan.allowed), every other reachable spot
			// takes every pool item
			Object* forbidden = parsed.get("forbidden")!!;
			for (sz g = 0; g < forbidden.get_len(); g++)
			{
				Object* group = forbidden.get_at(g);
				char[] spots = base64::tdecode(group.get_string("locations")!!)!!;
				Object* refused = group.get("items")!!;
				for (usz index = 0; index < spots.len * 8; index++)
				{
					if (!(spots[index / 8] & (1 << (index % 8)))) continue;
					for (sz k = 0; k < refused.get_len(); k++)
					{
						ItemId item = game_world.items.lookup(refused.get_string_at(k)!!)!!;
						assert(!plan.allowed(index, item)!!, "preset %d: a forbidden item is allowed", preset);
					}
				}
			}
			String slot_name = string::tformat("Preset%d", preset);
			(void)fs::make_path("build/archipelago/players");
			(void)fs::write_all(string::tformat("build/archipelago/players/%s.yaml", slot_name),
				archipelago_tab::player_settings_yaml(tmem, slot_name, text.str_view()));
		};
	}
}

<* The world data's default plan and location hash, for the apworld's players without a plan of their own. *>
fn void the_world_data_carries_a_default_plan() @test
{
	if (!fs::exists(GAME_ROMFS)) return;
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	String problem;
	String text = world_data::world_data_json(mem, game_world, mem, &problem)!!;
	defer text.free(mem);
	@pool()
	{
		Object* file = json::tparse(text)!!;
		Object* plan = file.get("default_plan")!!;
		assert(plan.get_string("locations_hash")!! == file.get_string("locations_hash")!!);
		// every item a plan names is an item of the file
		Object* items = file.get("items")!!;
		Object* pool = plan.get("pool")!!;
		pool.@each_entry(; String key, Object* count)
		{
			bool found = false;
			for (sz i = 0; i < items.get_len(); i++) if (items.get_at(i).get_string("key")!! == key) found = true;
			assert(found, "the default plan's pool has %s, which isn't an item of the file", key);
		};
	};
}
