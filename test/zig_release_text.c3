// Text recorded from the Zig reference (release 0.8.9) names that release: the version it reports ("you have 0.8.9")
// and the made-up next one its update simulation offers (0.8.10). Since 0.9.0 the C3 program is a newer release, so
// tests compare such text with this release's numbers in their place; everything else stays the Zig program's.
// Settings added since then are not in the Zig program's recordings either: those tests use the settings it had
// (zig_specs) and leave the new ones' lines out (without_new_setting_lines).
module goggles::tests::zig_release_text;
import goggles::version, goggles::platform::updater, goggles::settings::table, goggles::settings::settings;
import goggles::logic::logic;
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

<* The settings added since the Zig reference (0.9.0: Swimming Requires Bronze Scale, Climbing Requires the Ladder). *>
const SettingKey[] SETTINGS_NEW_SINCE_ZIG = { HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE, HARDCORE_CLIMBING_REQUIRES_LADDER };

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

<* The setting table as the Zig reference had it: table::SPECS without the settings added since, in its order. In
   scratch memory. *>
fn SettingSpec[] zig_specs()
{
	List{SettingSpec} specs;
	specs.init(tmem);
	foreach (spec : table::SPECS)
	{
		if (!is_new_since_zig(spec.key)) specs.push(spec);
	}
	return specs.array_view();
}

<* `text` without its lines that name a setting added since the Zig reference (its key or its label). In scratch
   memory. *>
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
		if (!names_new_setting) kept.appendf("%s\n", line);
	}
	// every piece got a line break, the last one too ("a\nb" and "a\nb\n" split into 2 and 3 pieces): take it off
	String result = kept.str_view();
	return result.len == 0 ? result : result[:result.len - 1];
}
