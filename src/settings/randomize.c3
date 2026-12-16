// goggles::settings::randomize (from src/settings/randomize.zig, Zig 0.8.9).
//
// More randomness: the Random options a seed rolls when it's made, and the window's Randomize buttons.
//
// Random options (roll_random_choices): Kokiri Forest, Door of Time, Zora's Fountain, Death Mountain and Rainbow
// Bridge can be Random; the bridge's Medallion and token counts can be Random (from 1 up to the number set); and
// Random Starting Items adds 1 to 5 items to the starting inventory. The generator rolls them from the seed, each from
// a stream of its own, into a copy of the settings that the fill and every patch read. The settings string
// (settings.txt, the spoiler's top) keeps "Random", so Rebuild Seed rolls the same again; the spoiler log lists what
// this seed got. Starting Age, Key Rings and Barren Dungeons keep rolling in the fill, as before.
//
// Randomize buttons (randomize_settings): a whole tab, one card (a setting group), or every gameplay setting at once.
// They pick real values the window shows. Only Stable and In Testing settings and options are picked from: never an
// Experimental one, never the lists (exclusions, item restrictions, the chosen starting items), never the General
// Settings tab, and never Logic Rules (No Logic makes seeds that can't be finished).
module goggles::settings::randomize;
import goggles::settings::settings;
import goggles::settings::table;
import goggles::settings::startinventory;
import goggles::core::rng;
import std::collections::list;

<* What a seed rolled for one Random setting, for the spoiler log. *>
struct Roll
{
	String label;
	String value;
}

struct Rolled
{
	Settings settings;
	Roll[] rolls;
}

<* The choice settings whose Random option the seed rolls here. *>
const SettingKey[5] ROLLED_CHOICES @private = { OPEN_FOREST, OPEN_DOOR, OPEN_ZORA, OPEN_DMT, RAINBOW_BRIDGE };

<*
 What Rainbow Bridge's Random picks from: every requirement but the two that need all 100 Gold Skulltula Tokens (a
 seed needing all of them by chance would take far longer than any other).
*>
const String[5] RANDOM_BRIDGES @private = { "vanilla", "medallions", "stones", "tokens", "rewards" };

<* Random Starting Items "random": 1 to this many. *>
const usz MAX_RANDOM_START_ITEMS = 5;

<*
 `settings` with every Random option rolled from `seed_key`, and what was rolled. Settings without a Random option
 chosen are returned as they are, so seeds without one keep their placements. Everything returned (the rolls, their
 text, the new starting inventory list) is allocated with `allocator` and not freed one by one (use `tmem` or an
 arena). Zig: rollRandomChoices.
*>
fn Rolled roll_random_choices(Allocator allocator, Settings* settings_in, String seed_key)
{
	Settings out = *settings_in;
	List{Roll} rolls;
	rolls.init(allocator);

	foreach (key : ROLLED_CHOICES)
	{
		if (!out.is(key, "random")) continue;
		Rng stream = stream_for(key.name(), seed_key);
		SettingSpec* setting = settings::spec(key);
		String picked;
		if (key == RAINBOW_BRIDGE)
		{
			picked = RANDOM_BRIDGES[stream.below(RANDOM_BRIDGES.len)];
		}
		else
		{
			List{String} choices;
			choices.init(allocator);
			foreach (option : setting.options)
			{
				if (!mem::equals(option.value, "random")) choices.push(option.value);
			}
			picked = choices[(sz)stream.below((usz)choices.len())];
		}
		SettingOption? option = setting.option(picked);
		if (catch option) continue;
		out.set(key, settings::choice_value(option.value));
		rolls.push({ .label = plain_label(allocator, setting.label), .value = plain_label(allocator, option.label) });
	}

	// The bridge's counts, when its requirement (as rolled) uses them.
	if (out.flag(BRIDGE_MEDALLIONS_RANDOM) && out.is(RAINBOW_BRIDGE, "medallions"))
	{
		Rng stream = stream_for("bridge_medallions", seed_key);
		long count = roll_count(&stream, out.integer(BRIDGE_MEDALLIONS));
		out.set(BRIDGE_MEDALLIONS, settings::int_value(count));
		rolls.push({ .label = settings::spec(BRIDGE_MEDALLIONS).label, .value = string::format(allocator, "%d", count) });
	}
	if (out.flag(BRIDGE_TOKENS_RANDOM) && out.is(RAINBOW_BRIDGE, "tokens"))
	{
		Rng stream = stream_for("bridge_tokens", seed_key);
		long count = roll_count(&stream, out.integer(BRIDGE_TOKENS));
		out.set(BRIDGE_TOKENS, settings::int_value(count));
		rolls.push({ .label = settings::spec(BRIDGE_TOKENS).label, .value = string::format(allocator, "%d", count) });
	}

	// Random Starting Items: one copy at a time of an entry the start can still hold more of (an upgrade already
	// chosen gives its next tier).
	String mode = out.choice(RANDOM_START_ITEMS);
	if (!mem::equals(mode, "off"))
	{
		Rng stream = stream_for("random_start_items", seed_key);
		usz wanted = mem::equals(mode, "random") ? 1 + stream.below(MAX_RANDOM_START_ITEMS) : parse_count(mode);
		StartingInventoryCounts counts = startinventory::counts_of(out.starting_inventory());
		List{String} names;
		names.init(allocator);
		List{usz} open;
		open.init(allocator);
		for (usz copy = 0; copy < wanted; copy++)
		{
			open.clear();
			foreach (usz index, entry : startinventory::ENTRIES)
			{
				if (counts[index] < entry.max_copies) open.push(index);
			}
			if (open.len() == 0) break;
			usz index = open[(sz)stream.below((usz)open.len())];
			counts[index]++;
			names.push(startinventory::ENTRIES[index].label);
		}
		out.set(STARTING_INVENTORY, settings::list_value(startinventory::list_of(allocator, &counts)));
		rolls.push({
			.label = plain_label(allocator, settings::spec(RANDOM_START_ITEMS).label),
			.value = join_names(allocator, names.array_view()),
		});
	}
	return { .settings = out, .rolls = rolls.array_view() };
}

<*
 A Random Starting Items count option ("1" to "5"): Zig's std.fmt.parseInt(usize, mode, 10) catch 0 (with '+', '_'
 between digits; anything else 0). The table's options are plain digits.
*>
fn usz parse_count(String text) @private
{
	String digits = text;
	if (digits.len > 0 && digits[0] == '+') digits = digits[1..];
	if (digits.len == 0 || digits[0] == '_' || digits[^1] == '_') return 0;
	usz value = 0;
	foreach (c : digits)
	{
		if (c == '_') continue;
		if (c < '0' || c > '9') return 0;
		// Overflow is Zig's error.Overflow, also 0.
		usz digit = (usz)(c - '0');
		if (value > (~(usz)0 - digit) / 10) return 0;
		value = value * 10 + digit;
	}
	return value;
}

fn String join_names(Allocator allocator, String[] names) @private
{
	DString joined = dstring::new_with_capacity(allocator, 64);
	foreach (usz index, name : names)
	{
		if (index > 0) joined.append(", ");
		joined.append(name);
	}
	return joined.str_view();
}

<* A setting's label for the spoiler log, without its status note ("Random Starting Items (needs further testing)"). *>
fn String plain_label(Allocator allocator, String label) @private
{
	char[512] buffer;
	return settings::split_status(&buffer, label).text.copy(allocator);
}

<* A count from 1 up to `max` (at least 1). *>
fn long roll_count(Rng* stream, long max) @private
{
	usz top = max > 1 ? (usz)max : 1;
	return (long)(1 + stream.below(top));
}

fn Rng stream_for(String what, String seed_key) @private => @pool()
{
	return rng::from_text(string::tformat("random|%s|%s", what, seed_key));
}

// --------------------------------------------------------------------------------------------- the buttons

enum RandomizeScopeKind : char
{
	ALL,
	TAB,
	GROUP,
}

<*
 What a Randomize button changes: every gameplay setting, one tab's, or one card's (a tab and setting group).
 Zig: the union Scope; `tab` is used by TAB and GROUP, `group` by GROUP.
*>
struct RandomizeScope
{
	RandomizeScopeKind kind;
	String tab;
	String group;
}

fn RandomizeScope scope_all() => { .kind = ALL };
fn RandomizeScope scope_tab(String tab) => { .kind = TAB, .tab = tab };
fn RandomizeScope scope_group(String tab, String group) => { .kind = GROUP, .tab = tab, .group = group };

<* Settings the buttons never change. *>
const SettingKey[1] NEVER_RANDOMIZED @private = { LOGIC_RULES };
<* Tabs the buttons never change (paths and output options; the exclusion lists). *>
const String[2] FIXED_TABS @private = { "General Settings", "Exclusions" };

<* Can the Randomize buttons change setting `setting`? *>
fn bool is_randomizable(SettingSpec* setting)
{
	if (setting.kind == LIST) return false;
	foreach (key : NEVER_RANDOMIZED) if (key == setting.key) return false;
	foreach (tab : FIXED_TABS) if (mem::equals(tab, setting.tab)) return false;
	return settings::setting_status(setting.key) != EXPERIMENTAL;
}

fn bool in_scope(SettingSpec* setting, RandomizeScope scope) @private
{
	switch (scope.kind)
	{
		case ALL: return true;
		case TAB: return mem::equals(setting.tab, scope.tab);
		case GROUP: return mem::equals(setting.tab, scope.tab) && mem::equals(setting.group, scope.group);
	}
}

<*
 Gives every setting of `scope` the buttons may change a random value (a choice: one of its options that isn't
 Experimental). Returns how many settings it changed. Zig: randomizeSettings.
 `specs` is the setting table to walk; only tests pass another (an older release's list, to compare with it).
*>
fn usz randomize_settings(Settings* settings_out, Rng* stream, RandomizeScope scope, SettingSpec[] specs = table::SPECS[..])
{
	usz changed = 0;
	foreach (&setting : specs)
	{
		if (!in_scope(setting, scope) || !is_randomizable(setting)) continue;
		switch (setting.kind)
		{
			case BOOLEAN:
				settings_out.set(setting.key, settings::boolean_value(stream.below(2) == 1));
			case INT:
				usz span = (usz)(setting.max - setting.min + 1);
				settings_out.set(setting.key, settings::int_value(setting.min + (long)stream.below(span)));
			case CHOICE:
				usz[32] allowed;
				usz allowed_count = 0;
				foreach (usz index, option : setting.options)
				{
					if (allowed_count == allowed.len) break;
					if (settings::setting_option_status(setting.key, option.value) == EXPERIMENTAL) continue;
					allowed[allowed_count++] = index;
				}
				if (allowed_count == 0) continue;
				settings_out.set(setting.key,
					settings::choice_value(setting.options[allowed[stream.below(allowed_count)]].value));
			case LIST:
				continue;
		}
		changed++;
	}
	return changed;
}

<* Does `scope` hold a setting the buttons may change (a tab or card worth a Randomize button)? `specs` as above. *>
fn bool has_randomizable(RandomizeScope scope, SettingSpec[] specs = table::SPECS[..])
{
	foreach (&setting : specs)
	{
		if (in_scope(setting, scope) && is_randomizable(setting)) return true;
	}
	return false;
}
