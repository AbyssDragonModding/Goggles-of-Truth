// Parity of goggles::settings::settings and ::randomize with the Zig reference beyond the baseline: a Zig harness
// (Zig 0.17.1, ReleaseFast, importing the reference's settings.zig/randomize.zig/rng.zig) generated 600 random settings
// combinations (some on top of a preset; lists of names with quotes, backslashes, control characters, accents, CJK,
// astral characters), and wrote for each its settings string, whether it reads back, what roll_random_choices rolls
// for it, what a Randomize button does to it, and the preset it matches; then from_string's result for 121 edge cases
// (strict JSON, numbers, escapes, legacy and merged settings, base64 padding and garbage), and every label's status.
// settings_zig_values.c3 holds the FNV-1a of each of those texts; these tests rebuild the same texts and compare.
module goggles::tests::settings::zig_parity;
import goggles::settings::settings;
import goggles::settings::table;
import goggles::settings::randomize;
import goggles::core::rng;
import goggles::formats::flate;
import goggles::tests::settings::zig_values, goggles::tests::zig_release_text;
import std::encoding::hex;
import std::encoding::base64;

// The harness's generator (SplitMix64), identical in the Zig harness.
struct HarnessGenerator
{
	ulong state;
}

fn ulong HarnessGenerator.next(&self)
{
	self.state += 0x9E3779B97F4A7C15;
	ulong z = self.state;
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
	return z ^ (z >> 31);
}

fn ulong HarnessGenerator.below(&self, ulong n) => self.next() % n;

const String[20] NAME_POOL = {
	"KF Chest 1", "Zelda é", "quote\"back\\slash", "tab\tnl\ncr\r", "\x01\x1f\x7f\x08\x0c", "emoji \U0001F600",
	"日本", "", "LW Deku Scrub Nut Upgrade | Bomb Bag", "Hookshot", "Bottle", "Melody_ZeldaLullaby", "a/b",
	"￿", "\U0010FFFF", "ࠀ", "߿", "\u0080", "Longshot", "Heart_Piece",
};

fn ulong fnv1a(char[] bytes)
{
	ulong hash = 0xcbf29ce484222325;
	foreach (b : bytes) hash = (hash ^ b) * 0x100000001b3;
	return hash;
}

fn String bool_text(bool value) => value ? "true" : "false";

fn void random_settings_match_zig() @test
{
	foreach (ulong case_index, expected_hash : zig_values::FUZZ_CASE_HASHES)
	{
		@pool()
		{
			SettingSpec[] zig_specs = zig_release_text::zig_specs();
			HarnessGenerator generator = { .state = case_index * 104729 + 7 };
			Settings st = settings::defaults();
			if (generator.below(4) == 1)
			{
				// the Zig reference's presets: it recorded these cases with them
				st = settings::apply_preset(st, &zig_release_text::ZIG_PRESETS[generator.below(zig_release_text::ZIG_PRESETS.len)]);
			}
			ulong[5] percentages = { 3, 10, 30, 70, 100 };
			ulong percentage = percentages[generator.below(5)];
			foreach (setting : zig_specs)
			{
				if (generator.below(100) >= percentage) continue;
				switch (setting.kind)
				{
					case BOOLEAN:
						st.set(setting.key, settings::boolean_value(generator.below(2) == 1));
					case CHOICE:
						st.set(setting.key, settings::choice_value(setting.options[generator.below(setting.options.len)].value));
					case INT:
						ulong span = (ulong)(setting.max - setting.min + 1);
						st.set(setting.key, settings::int_value(setting.min + (long)generator.below(span)));
					case LIST:
						String[] list = mem::temp_array(String, (sz)generator.below(6));
						foreach (&item : list) *item = NAME_POOL[generator.below(NAME_POOL.len)];
						st.set(setting.key, settings::list_value(list));
				}
			}

			DString text = dstring::temp();
			String settings_string = settings::to_string(tmem, &st);
			text.appendf("case %d %s\n", case_index, settings_string);
			Settings back = settings::from_string(tmem, settings_string)!!;
			bool same = true;
			foreach (setting : zig_specs)
			{
				if (setting.key == TITLE_SUBTITLE) continue;
				if (!back.get(setting.key).equals(st.get(setting.key))) same = false;
			}
			text.appendf("rt %s\n", bool_text(same));

			Rolled rolled = randomize::roll_random_choices(tmem, &st, string::tformat("seed %d", case_index));
			text.appendf("rolled %s", settings::to_string(tmem, &rolled.settings));
			foreach (roll : rolled.rolls) text.appendf(" |%s=%s", roll.label, roll.value);
			text.append("\n");

			Rng stream = rng::from_seed(case_index);
			SettingSpec pick = zig_specs[generator.below(zig_specs.len)];
			RandomizeScope scope;
			switch (generator.below(3))
			{
				case 0: scope = randomize::scope_all();
				case 1: scope = randomize::scope_tab(pick.tab);
				default: scope = randomize::scope_group(pick.tab, pick.group);
			}
			Settings randomized = st;
			usz changed = randomize::randomize_settings(&randomized, &stream, scope, zig_specs);
			text.appendf("buttons %d %s %s\n", changed, bool_text(randomize::has_randomizable(scope, zig_specs)),
				settings::to_string(tmem, &randomized));
			text.appendf("match %s\n", zig_release_text::zig_matching_preset(&st) ?? "-");

			assert(fnv1a(text.str_view()) == expected_hash, "case %d differs from Zig:\n%s", case_index, text.str_view());
		};
	}
}

fn void from_string_edge_cases_match_zig() @test
{
	foreach (usz index, edge : zig_values::EDGE_CASES)
	{
		@pool()
		{
			SettingSpec[] zig_specs = zig_release_text::zig_specs();
			char[] bytes = hex::decode(tmem, edge.hex_input)!!;
			String input = (String)bytes;
			if (edge.kind == 'J')
			{
				// The JSON text as a settings string: compressed as to_string does, URL-safe base64 without padding.
				char[] compressed = flate::zlib_compress_best(tmem, bytes);
				input = base64::encode(tmem, compressed, '=', &base64::URL).trim_right("=");
			}
			DString text = dstring::temp();
			text.appendf("edge %d:", index);
			Settings? read = settings::from_string(tmem, input);
			if (catch read)
			{
				text.append(" InvalidString\n");
			}
			else
			{
				foreach (setting : zig_specs)
				{
					SettingValue value = read.get(setting.key);
					switch (value.kind)
					{
						case BOOLEAN: text.appendf(" %s=%s", setting.key.name(), bool_text(value.boolean));
						case INT: text.appendf(" %s=%d", setting.key.name(), value.integer);
						case CHOICE: text.appendf(" %s=%s", setting.key.name(), value.choice);
						case LIST:
							text.appendf(" %s=[", setting.key.name());
							foreach (item : value.list)
							{
								foreach (c : item) text.appendf("%02x", c);
								text.append(",");
							}
							text.append("]");
					}
				}
				text.append("\n");
			}
			assert(fnv1a(text.str_view()) == edge.expected_hash, "edge case %d differs from Zig:\n%s", index, text.str_view());
		};
	}
}

fn String status_name(SettingStatus status)
{
	switch (status)
	{
		case STABLE: return "stable";
		case TESTING: return "testing";
		case EXPERIMENTAL: return "experimental";
	}
}

fn void statuses_match_zig() @test => @pool()
{
	SettingSpec[] zig_specs = zig_release_text::zig_specs();
	assert(zig_values::STATUS_LINE_HASHES.len == zig_specs.len);
	foreach (usz index, &setting : zig_specs)
	{
		char[512] buffer;
		DString text = dstring::temp();
		SplitStatus own = settings::split_status(&buffer, setting.label);
		text.appendf("status %s %s %s %s", setting.key.name(), own.text, status_name(own.status),
			bool_text(randomize::is_randomizable(setting)));
		foreach (option : setting.options)
		{
			SplitStatus split = settings::split_status(&buffer, option.label);
			text.appendf(" |%s:%s:%s", split.text, status_name(split.status),
				status_name(settings::setting_option_status(setting.key, option.value)));
		}
		text.append("\n");
		assert(fnv1a(text.str_view()) == zig_values::STATUS_LINE_HASHES[index], "%s", text.str_view());
	}
}

fn void settings_new_since_zig_have_the_status_of_their_in_game_tests() @test
{
	// not in the Zig recordings above (zig_release_text). Swimming Requires Bronze Scale and Climbing Requires the
	// Ladder were both confirmed in-game
	assert(settings::setting_status(HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE) == STABLE);
	assert(settings::setting_status(HARDCORE_CLIMBING_REQUIRES_LADDER) == STABLE);
	foreach (key : zig_release_text::SETTINGS_NEW_SINCE_ZIG) assert(settings::setting_status(key) != TESTING);
}
