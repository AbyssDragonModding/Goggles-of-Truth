// Text recorded from the Zig reference (release 0.8.9) names that release: the version it reports ("you have 0.8.9")
// and the made-up next one its update simulation offers (0.8.10). Since 0.9.0 the C3 program is a newer release, so
// tests compare such text with this release's numbers in their place; everything else stays the Zig program's.
// Settings added since then are not in the Zig program's recordings either: those tests use the settings it had
// (zig_specs) and leave the new ones' lines out (without_new_setting_lines). Settings renamed since then (their label
// only: what they do is the same) are given back their Zig names there too.
module goggles::tests::zig_release_text;
import goggles::version, goggles::platform::updater, goggles::settings::table, goggles::settings::settings;
import goggles::logic::logic, goggles::game::world;
import std::core::string, std::collections::list;

<* The Zig reference's release, as its recorded text names it. *>
const String ZIG_RELEASE = "0.8.9";
<* The next release the Zig reference's update simulation made up from it (its patch number + 1). *>
const String ZIG_SIMULATED_NEXT_RELEASE = "0.8.10";

<*
 `zig_text` with this release (version::RELEASE_VERSION) in place of the Zig reference's, and the next release the
 simulation makes up from it (patch + 1, as launcher_flow's simulation) in place of Zig's. In scratch memory.
*>
fn String for_this_release(String zig_text)
{
	updater::SemanticVersion this_release = updater::parse_semantic_version(version::RELEASE_VERSION)!!;
	String simulated_next = string::tformat("%d.%d.%d", this_release.major, this_release.minor, this_release.patch + 1);
	DString adjusted = dstring::temp(zig_text);
	// the longer one first: "0.8.10" doesn't contain "0.8.9", but it must not be changed twice
	adjusted.replace(ZIG_SIMULATED_NEXT_RELEASE, simulated_next);
	adjusted.replace(ZIG_RELEASE, version::RELEASE_VERSION);
	return adjusted.str_view();
}

<* The settings added since the Zig reference (0.9.0: Swimming Requires Bronze Scale, Climbing Requires the Ladder;
   0.9.2: Ice Traps, Rock Shuffle, Grass Patch Shuffle, Tree Shuffle). *>
const SettingKey[] SETTINGS_NEW_SINCE_ZIG = { HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE, HARDCORE_CLIMBING_REQUIRES_LADDER, ICE_TRAPS,
	SHUFFLE_ROCKS, SHUFFLE_GRASS, SHUFFLE_TREES, SHUFFLE_COWS };

fn bool is_new_since_zig(SettingKey key)
{
	foreach (new_key : SETTINGS_NEW_SINCE_ZIG) if (new_key == key) return true;
	return false;
}

<*
 How many logic items the Zig reference had: the items added since (0.9.0: the Ladder) come after its last one, so
 item ids below this are the same as Zig's.
*>
const usz ZIG_ITEM_COUNT = logic::Item.LADDER.ordinal;

<* Whether item id `item` of a world's item table was added since the Zig reference (the Ladder). *>
fn bool is_item_new_since_zig(usz item) => item >= ZIG_ITEM_COUNT && item < logic::ITEM_COUNT;

<* Item id `item` as the Zig reference numbered it: the world's own items come after the logic's, one place earlier there. *>
fn usz zig_item_id(usz item) => item >= logic::ITEM_COUNT ? item - (logic::ITEM_COUNT - ZIG_ITEM_COUNT) : item;

<* Whether location `location` was added since the Zig reference (0.9.2: Tree Shuffle's trees, after every other
   location, so the ones before keep Zig's numbers). *>
fn bool is_location_new_since_zig(world::Location* location) => location.kind == ROCK || location.kind == GRASS || location.kind == TREE || location.kind == COW;

<* A setting whose label changed since the Zig reference: the label now, and the Zig reference's. *>
struct RenamedLabel
{
	String label;
	String zig_label;
}

<* The labels changed since the Zig reference (0.9.0: Hardcore's Death Erases the Save, named by the user). *>
const RenamedLabel[] LABELS_RENAMED_SINCE_ZIG = {
	{ "Death Resets the Save", "Death Erases the Save" },
};

<* `label` as the Zig reference named it. *>
fn String zig_label(String label)
{
	foreach (renamed : LABELS_RENAMED_SINCE_ZIG) if (renamed.label == label) return renamed.zig_label;
	return label;
}

<* The setting table as the Zig reference had it: table::SPECS without the settings added since, in its order, with
   the Zig reference's labels. In scratch memory. *>
fn SettingSpec[] zig_specs()
{
	List{SettingSpec} specs;
	specs.init(tmem);
	foreach (spec : table::SPECS)
	{
		if (is_new_since_zig(spec.key)) continue;
		SettingSpec zig_spec = spec;
		zig_spec.label = zig_label(spec.label);
		specs.push(zig_spec);
	}
	return specs.array_view();
}

<* Whether `line` names a location added since the Zig reference (0.9.2: the small rocks of Rock Shuffle, named
   "<area> Child Rock <n>" / "<area> Adult Rock <n>"; the spoiler lists them with their vanilla items even when the
   setting is off). *>
fn bool names_location_new_since_zig(String line)
{
	// the rocks, and the 0.9.2 spots merged after them: the grass bushes ("<area> Child Grass <n>", a dungeon's
	// "<dungeon> Grass <n> (room r)"), the trees and the cows (Cowsanity)
	foreach (String label : (String[]){ " Child Rock ", " Adult Rock ", " Child Grass ", " Adult Grass ", " Grass ",
		" Child Tree ", " Adult Tree ", " Child Cow ", " Adult Cow " })
	{
		if (line.contains(label)) return true;
	}
	return false;
}

<* `text` without its lines that name a setting added since the Zig reference (its key or its label) or a location
   added since (names_location_new_since_zig), and with the Zig reference's labels for the settings renamed since. In
   scratch memory. *>
fn String without_new_setting_lines(String text)
{
	DString kept = dstring::temp();
	foreach (line : text.tsplit("\n"))
	{
		bool names_new_setting = false;
		foreach (spec : table::SPECS)
		{
			if (!is_new_since_zig(spec.key)) continue;
			if (line.contains(spec.key.name()) || line.contains(spec.label)) names_new_setting = true;
		}
		if (!names_new_setting && !names_location_new_since_zig(line)) kept.appendf("%s\n", line);
	}
	// every piece got a line break, the last one too ("a\nb" and "a\nb\n" split into 2 and 3 pieces): take it off
	foreach (renamed : LABELS_RENAMED_SINCE_ZIG) kept.replace(renamed.label, renamed.zig_label);
	String result = kept.str_view();
	return result.len == 0 ? result : result[:result.len - 1];
}

<*
 `text` without the lines of spoiler.json's "locations" that name a location added since the Zig reference: Tree
 Shuffle's trees ("<area> Child Tree <n>" / "<area> Adult Tree <n>") and Cowsanity's cows ("<area> Child Cow <n>" /
 "<area> Adult Cow <n>"), which it lists with their own items when they aren't shuffled, as it does every location. In scratch memory.
*>
fn String without_new_location_lines(String text)
{
	DString kept = dstring::temp();
	foreach (line : text.tsplit("\n"))
	{
		if (!names_tree_location(line)) kept.appendf("%s\n", line);
	}
	String result = kept.str_view();
	return result.len == 0 ? result : result[:result.len - 1];
}

<* Does spoiler.json line `line` start with a tree's or a cow's location name: `  "<area> Child|Adult Tree|Cow <n>": `? *>
fn bool names_tree_location(String line) @local
{
	foreach (String age : (String[]){ " Child Tree ", " Adult Tree ", " Child Cow ", " Adult Cow " })
	{
		sz? found = line.index_of(age);
		if (catch found) continue;
		usz digits_start = (usz)found + age.len;
		usz digits_end = digits_start;
		while (digits_end < line.len && line[digits_end] >= '0' && line[digits_end] <= '9') digits_end++;
		if (digits_end > digits_start && line[digits_end..].starts_with("\": ")) return true;
	}
	return false;
}

<* user_settings.toml's theme comment as the Zig reference wrote it, and as it is written since 0.9.0. *>
const String ZIG_THEME_COMMENT @local = "# The window's theme, chosen on the General Settings tab: \"goggles_of_truth\" or one of Raven's looks (\"raven_dark\",\n"
	"# \"raven_light\", \"raven_glass_dark\", \"windows_light\", \"macos_dark\", \"gnome_light\", \"native_dark\"...). Default: \"goggles_of_truth\"\n";
const String THEME_COMMENT @local = "# The window's theme, chosen on the General Settings tab: one of Raven's looks (\"raven_dark\",\n"
	"# \"raven_light\", \"raven_glass_dark\", \"windows_light\", \"macos_dark\", \"gnome_light\", \"native_dark\"...). Default: \"raven_dark\"\n";

<*
 A user_settings.toml text with the Zig reference's default theme: the Goggles of Truth theme was the default up to
 0.8.9, Raven Dark since. Its theme comment becomes Zig's, and the theme Raven Dark becomes "goggles_of_truth" when it
 is there because it is the default (`theme_was_chosen` false: the file loaded named no Raven Dark of its own). In
 scratch memory.
*>
fn String with_zig_default_theme(String text, bool theme_was_chosen)
{
	DString zig_text = dstring::temp(text);
	zig_text.replace(THEME_COMMENT, ZIG_THEME_COMMENT);
	if (!theme_was_chosen) zig_text.replace("\ntheme = \"raven_dark\"\n", "\ntheme = \"goggles_of_truth\"\n");
	return zig_text.str_view();
}
