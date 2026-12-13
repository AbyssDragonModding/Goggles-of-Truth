// The window's Test Seeds tab (Debug builds only; src/ui/pages/test_seeds.xml): a test plan as a form.
// Zig: src/ui/TestSeedsTab.zig.
//
// The form is the model: the text fields and drop-downs are read when the plan is written (`plan_form` takes them
// into a PlanForm), and the lists (setting changes, placed and forbidden items, start items, quests, flags, cutscenes)
// are kept here (PlanLists). `plan_text` writes the plan as test_plans/TEMPLATE.test.toml describes it; the Plan list
// shows it after every change; Save Plan writes it to a .test.toml file and Load Plan fills the form from one
// (core/testplan.c3 reads it, so a file the command line accepts loads). Generate Test Seed hands the text to the
// window's worker, which makes the seed with generator/testseed.c3, as `goggles_cli test` does.
//
// The drop-downs come from the game scan: the worker builds teststart's Catalog after scanning and sends it here
// (`take_catalog`). Each long or changing list is a SearchPicker (src/ui/search_picker.c3): a drop-down whose popup
// has a search field, so typing narrows the list. A flag the scan didn't find, or a number, is typed in (Enter).
//
// ELM: PlanForm + PlanLists are the model, the PlanLists methods and `plan_text` (and the label makers) are pure and
// tested without a window (test/ui/test_seeds_tab_test.c3); the handlers read the widgets, change the model through
// them and show it again (`refresh_lists`, `refresh_plan`).
//
// The window makes and uses this tab only in Debug builds (layout::DEBUG_BUILD: its page is in the Debug window only).
module goggles::ui::test_seeds_tab;
import raven, goggles::ui::app, goggles::ui::search_picker;
import goggles::core::testplan, goggles::core::fs, goggles::core::error_context;
import goggles::formats::toml;
import goggles::generator::teststart, goggles::generator::generator;
import goggles::settings::settings, goggles::settings::table;
import goggles::platform::overlay_settings, goggles::launcher_splash_model;
import std::collections::list, std::math;

// ------------------------------------------------------------------------------------------------- the model

<* A row of the "Place and forbid items" list (strings owned by the PlanLists' allocator). *>
struct ItemRow
{
	bool forbid;
	String location;
	String item;
}

enum StoryRowKind : char
{
	<* `first` the quest, `second` its step *>
	QUEST,
	<* `first` the flag's name, `second` its value as the plan writes it: true, false, a whole number or a quoted value name *>
	FLAG,
	<* `first` the cutscene *>
	SEEN,
	UNSEEN,
}

<* A row of the "Story" list (strings owned by the PlanLists' allocator). Zig: StoryRow (a tagged union). *>
struct StoryRow
{
	StoryRowKind kind;
	String first;
	String second;
}

<* What the "base settings" drop-down offers, by row. Zig: Base. *>
enum Base : char
{
	WINDOW,
	SETTINGS_STRING,
	BEGINNER,
	STANDARD,
	EXPERT,
	RACE,
	HELL,
}

<* The drop-down's row as a Base (an unknown row is the window's settings, as Zig's `fromInt orelse .window`). *>
fn Base base_of_row(CInt row) => row >= 0 && row < Base::len ? Base::from_ordinal(row) : WINDOW;

<* The built-in preset a base names ("" for none). *>
fn String preset_of_base(Base base)
{
	switch (base)
	{
		case BEGINNER: return "Beginner";
		case STANDARD: return "Standard";
		case EXPERT: return "Expert";
		case RACE: return "Race";
		case HELL: return "Hell";
		default: return "";
	}
}

<*
 The form's lists: [settings] lines, [place] / [forbid] rows, start items and the story ([quests], [flags],
 [cutscenes]). Every string is a copy owned by `allocator`. Zig: the tab's overrides, item_rows, start_item_rows and
 story_rows.
*>
struct PlanLists
{
	alloc::Allocator allocator;
	List{String} overrides;
	List{ItemRow} item_rows;
	List{String} start_item_rows;
	List{StoryRow} story_rows;
}

fn void PlanLists.init(&self, alloc::Allocator allocator)
{
	self.allocator = allocator;
	self.overrides.init(allocator);
	self.item_rows.init(allocator);
	self.start_item_rows.init(allocator);
	self.story_rows.init(allocator);
}

fn void PlanLists.free(&self)
{
	self.clear();
	self.overrides.free();
	self.item_rows.free();
	self.start_item_rows.free();
	self.story_rows.free();
}

<* Every row gone. Zig: clearLists. *>
fn void PlanLists.clear(&self)
{
	foreach (&line : self.overrides) line.free(self.allocator);
	self.overrides.clear();
	foreach (&row : self.item_rows) free_item_row(self.allocator, row);
	self.item_rows.clear();
	foreach (&item : self.start_item_rows) item.free(self.allocator);
	self.start_item_rows.clear();
	foreach (&row : self.story_rows) free_story_row(self.allocator, row);
	self.story_rows.clear();
}

fn void free_item_row(alloc::Allocator allocator, ItemRow* row) @local
{
	row.location.free(allocator);
	row.item.free(allocator);
}

fn void free_story_row(alloc::Allocator allocator, StoryRow* row) @local
{
	row.first.free(allocator);
	row.second.free(allocator);
}

<*
 Adds "<key> = <value>" to [settings]; a setting changed again: its newer line replaces the older one (every line
 starting "<key> ="). Zig: onOverrideAdd's list part.
*>
fn void PlanLists.set_override(&self, String key_name, String value)
{
	@pool()
	{
		String prefix = string::tformat("%s =", key_name);
		sz index = 0;
		while (index < self.overrides.len())
		{
			if (self.overrides[index].starts_with(prefix))
			{
				String removed = self.overrides[index];
				self.overrides.remove_at(index);
				removed.free(self.allocator);
			}
			else
			{
				index++;
			}
		}
	};
	self.overrides.push(string::format(self.allocator, "%s = %s", key_name, value));
}

<* A [settings] line as a loaded plan has it (kept as it is, no replacing). Zig: fillFromPlan's appendOwned. *>
fn void PlanLists.append_override_line(&self, String line)
{
	self.overrides.push(line.copy(self.allocator));
}

<*
 Place Item (`forbid` false) or Forbid Item: [place] holds one item per location, so a new placement replaces the
 location's old one. Zig: addItemRow's list part.
*>
fn void PlanLists.add_item_row(&self, bool forbid, String location, String item)
{
	if (!forbid)
	{
		foreach (index, &row : self.item_rows)
		{
			if (!row.forbid && row.location == location)
			{
				free_item_row(self.allocator, row);
				self.item_rows.remove_at(index);
				break;
			}
		}
	}
	self.add_item_row_named(forbid, location, item);
}

<* Appends a row as it is (a loaded plan's rows). Zig: addItemRowNamed. *>
fn void PlanLists.add_item_row_named(&self, bool forbid, String location, String item)
{
	self.item_rows.push({ .forbid = forbid, .location = location.copy(self.allocator), .item = item.copy(self.allocator) });
}

fn void PlanLists.add_start_item(&self, String item)
{
	self.start_item_rows.push(item.copy(self.allocator));
}

<* One step per quest: setting a quest again replaces its step. Zig: setQuest. *>
fn void PlanLists.set_quest(&self, String quest, String step)
{
	foreach (index, &row : self.story_rows)
	{
		if (row.kind == QUEST && row.first == quest)
		{
			self.remove_story_row(index);
			break;
		}
	}
	self.story_rows.push({ .kind = QUEST, .first = quest.copy(self.allocator), .second = step.copy(self.allocator) });
}

<*
 Sets flag `name` (replacing its older row) to `value` as typed: true/false and whole numbers stay as they are,
 anything else is a value name (quoted). Quotes around the value are dropped first. Zig: setFlag.
*>
fn void PlanLists.set_flag(&self, String name, String value)
{
	foreach (index, &row : self.story_rows)
	{
		if (row.kind == FLAG && row.first == name)
		{
			self.remove_story_row(index);
			break;
		}
	}
	String unquoted = value.trim("\"");
	bool literal = unquoted == "true" || unquoted == "false" || parses_as_zig_i64(unquoted);
	String value_text = literal ? unquoted.copy(self.allocator) : quoted(self.allocator, unquoted);
	self.story_rows.push({ .kind = FLAG, .first = name.copy(self.allocator), .second = value_text });
}

<* A cutscene is seen or unseen, never both: setting it again replaces it. Zig: setCutscene. *>
fn void PlanLists.set_cutscene(&self, String id, bool seen)
{
	foreach (index, &row : self.story_rows)
	{
		if (row.kind != SEEN && row.kind != UNSEEN) continue;
		if (row.first == id)
		{
			self.remove_story_row(index);
			break;
		}
	}
	self.story_rows.push({ .kind = seen ? SEEN : UNSEEN, .first = id.copy(self.allocator) });
}

fn void PlanLists.remove_override(&self, sz row)
{
	String removed = self.overrides[row];
	self.overrides.remove_at(row);
	removed.free(self.allocator);
}

fn void PlanLists.remove_item_row(&self, sz row)
{
	free_item_row(self.allocator, &self.item_rows[row]);
	self.item_rows.remove_at(row);
}

fn void PlanLists.remove_start_item(&self, sz row)
{
	String removed = self.start_item_rows[row];
	self.start_item_rows.remove_at(row);
	removed.free(self.allocator);
}

fn void PlanLists.remove_story_row(&self, sz row)
{
	free_story_row(self.allocator, &self.story_rows[row]);
	self.story_rows.remove_at(row);
}

<*
 The lists of a plan core/testplan read (Zig: fillFromPlan's list part): its [settings] lines as user_settings.toml
 writes them, [place] and [forbid] rows (a [forbid] entry that isn't "Location | Item" is left out), start items,
 quests, flags and cutscenes. Names the scanned game doesn't list are kept (the lists hold text).
*>
fn void PlanLists.fill_from_plan(&self, TestPlan* plan)
{
	@pool()
	{
		foreach (entry : plan.setting_overrides)
		{
			self.append_override_line(string::tformat("%s = %s", entry.key, toml_value_text(tmem, entry.value)));
		}
	};
	foreach (placement : plan.placements) self.add_item_row_named(false, placement.location, placement.item);
	foreach (entry : plan.item_restrictions)
	{
		ItemRestriction? restriction = settings::parse_item_restriction(entry);
		if (catch restriction) continue;
		self.add_item_row_named(true, restriction.location, restriction.item);
	}
	foreach (item : plan.start.items) self.add_start_item(item);
	foreach (quest : plan.start.quests) self.set_quest(quest.quest, quest.step);
	foreach (flag : plan.start.flags)
	{
		@pool()
		{
			String value;
			switch (flag.value.kind)
			{
				case BOOLEAN: value = flag.value.boolean ? "true" : "false";
				case INTEGER: value = string::tformat("%d", flag.value.integer);
				case ENUM_VALUE: value = flag.value.enum_value;
			}
			self.set_flag(flag.name, value);
		};
	}
	foreach (id : plan.start.seen_cutscenes) self.set_cutscene(id, true);
	foreach (id : plan.start.unseen_cutscenes) self.set_cutscene(id, false);
}

<* The base a loaded plan's preset or settings string names (Zig: fillFromPlan's `base`). *>
fn Base base_of_plan(TestPlan* plan)
{
	switch (plan.preset)
	{
		case "Beginner": return BEGINNER;
		case "Standard": return STANDARD;
		case "Expert": return EXPERT;
		case "Race": return RACE;
		case "Hell": return HELL;
	}
	return plan.settings_string.len > 0 ? SETTINGS_STRING : WINDOW;
}

<* The Age drop-down's row for a plan: 0 unchanged, 1 child, 2 adult. *>
fn CInt age_row_of_plan(TestPlan* plan) => plan.start.has_age ? (plan.start.age == CHILD ? 1 : 2) : 0;

<* The Time drop-down's row for a plan: 0 unchanged, else the hour + 1. *>
fn CInt time_row_of_plan(TestPlan* plan) => plan.start.has_time_hour ? (CInt)plan.start.time_hour + 1 : 0;

<*
 The form's fields as `plan_text` reads them (the widgets' texts and choices at that moment; the strings are views).
 Zig read the widgets inside planText.
*>
struct PlanForm
{
	<* the Name, Seed and settings string fields as typed (trimmed by plan_text) *>
	String name;
	String seed;
	<* the base settings drop-down's row (base_of_row) *>
	CInt base_row;
	String typed_settings_string;
	<* the window's own settings as a settings string: used when the base is WINDOW *>
	String window_settings_string;
	<* the Age and Time drop-downs' rows *>
	CInt age_row;
	CInt time_row;
	<* the scene picked (`has_scene`) and its start spots *>
	bool has_scene;
	String scene_name;
	StartSpot[] spots;
	<* the start spot picker's chosen row (search_picker::NOTHING_CHOSEN: the scene's entrance); row 0 is "the exact
	   position below", row i + 1 is spots[i] *>
	usz spot_choice;
	<* the position and facing fields as typed *>
	String[3] position;
	String facing;
	<* the boot event picked (`has_boot_event`) *>
	bool has_boot_event;
	String boot_event;
	PlanLists* lists;
}

<* the start spot picker's first row (after "the scene's entrance"): the position typed below *>
const usz SPOT_POSITION_INDEX = 0;

<* The start spot picked; NO_SPOT for the entrance, the exact position, or a row past the spots. Zig: chosenSpot. *>
fn StartSpot? chosen_spot(usz spot_choice, StartSpot[] spots)
{
	if (spot_choice == search_picker::NOTHING_CHOSEN) return NO_SPOT~;
	if (spot_choice == SPOT_POSITION_INDEX || spot_choice - 1 >= spots.len) return NO_SPOT~;
	return spots[spot_choice - 1];
}

<* no start spot is picked (chosen_spot) *>
excuse NO_SPOT;

const String SPACE_AND_TAB @local = " \t";

<* The plan the form says, as test_plans/TEMPLATE.test.toml describes it. Pure. Zig: planText. *>
fn String plan_text(alloc::Allocator allocator, PlanForm* form)
{
	DString out;
	out.init(allocator);
	String name = form.name.trim(SPACE_AND_TAB);
	out.appendf("# Made in the Test Seeds tab of the randomizer window.\nname = %s\n", quoted(allocator, name.len > 0 ? name : "TEST1"));
	String seed = form.seed.trim(SPACE_AND_TAB);
	if (seed.len > 0) out.appendf("seed = %s\n", quoted(allocator, seed));

	Base base = base_of_row(form.base_row);
	String typed_string = form.typed_settings_string.trim(SPACE_AND_TAB);
	// the window's settings go in as their settings string, so the plan makes the same seed anywhere
	String settings_string = base == WINDOW ? form.window_settings_string : typed_string;
	if (settings_string.len > 0) out.appendf("settings_string = %s\n", quoted(allocator, settings_string));
	String preset = preset_of_base(base);
	if (preset.len > 0) out.appendf("preset = \"%s\"\n", preset);

	PlanLists* lists = form.lists;
	if (lists.overrides.len() > 0)
	{
		out.append("\n[settings]\n");
		foreach (line : lists.overrides) out.appendf("%s\n", line);
	}

	bool placed = false;
	foreach (row : lists.item_rows)
	{
		if (row.forbid) continue;
		if (!placed) out.append("\n[place]\n");
		placed = true;
		out.appendf("%s = %s\n", quoted(allocator, row.location), quoted(allocator, row.item));
	}
	// [forbid]: one line per location, its items as a list
	bool forbid_written = false;
	ItemRow[] rows = lists.item_rows.array_view();
	foreach (index, row : rows)
	{
		if (!row.forbid) continue;
		bool earlier = false;
		foreach (other : rows[:index])
		{
			if (other.forbid && other.location == row.location) earlier = true;
		}
		if (earlier) continue;
		if (!forbid_written) out.append("\n[forbid]\n");
		forbid_written = true;
		out.appendf("%s = [", quoted(allocator, row.location));
		bool first = true;
		foreach (other : rows[index..])
		{
			if (!other.forbid || other.location != row.location) continue;
			out.appendf("%s%s", first ? "" : ", ", quoted(allocator, other.item));
			first = false;
		}
		out.append("]\n");
	}

	DString start;
	start.init(allocator);
	switch (form.age_row)
	{
		case 1: start.append("age = \"child\"\n");
		case 2: start.append("age = \"adult\"\n");
		default: break;
	}
	if (form.has_scene)
	{
		start.appendf("scene = %s\n", quoted(allocator, form.scene_name));
		StartSpot? spot = chosen_spot(form.spot_choice, form.spots);
		if (try spot && spot.name.len > 0)
		{
			start.appendf("start_spot = %s\n", quoted(allocator, spot.name));
		}
		else if (form.spot_choice != search_picker::NOTHING_CHOSEN)
		{
			// the exact position (an unnamed spot fills the fields in)
			String[3] xyz;
			bool complete = true;
			foreach (axis, text : form.position)
			{
				xyz[axis] = text.trim(SPACE_AND_TAB);
				if (!parses_as_zig_f64(xyz[axis])) complete = false;
			}
			if (complete)
			{
				start.appendf("position = [%s, %s, %s]\n", xyz[0], xyz[1], xyz[2]);
				String facing = form.facing.trim(SPACE_AND_TAB);
				if (parses_as_zig_f64(facing)) start.appendf("facing = %s\n", facing);
			}
			else
			{
				start.append("# position: fill in x, y and z\n");
			}
		}
		if (form.has_boot_event) start.appendf("boot_event = %s\n", quoted(allocator, form.boot_event));
	}
	else if (form.has_boot_event)
	{
		start.append("# boot_event needs a scene\n");
	}
	CInt time_row = form.time_row;
	if (time_row >= 1 && time_row <= 24) start.appendf("time = %d\n", time_row - 1);
	if (lists.start_item_rows.len() > 0)
	{
		start.append("items = [");
		foreach (index, item : lists.start_item_rows) start.appendf("%s%s", index > 0 ? ", " : "", quoted(allocator, item));
		start.append("]\n");
	}
	if (start.len() > 0) out.appendf("\n[start]\n%s", start.str_view());

	bool quests_written = false;
	foreach (row : lists.story_rows)
	{
		if (row.kind != QUEST) continue;
		if (!quests_written) out.append("\n[quests]\n");
		quests_written = true;
		out.appendf("%s = %s\n", quoted(allocator, row.first), quoted(allocator, row.second));
	}
	bool flags_written = false;
	foreach (row : lists.story_rows)
	{
		if (row.kind != FLAG) continue;
		if (!flags_written) out.append("\n[flags]\n");
		flags_written = true;
		out.appendf("%s = %s\n", quoted(allocator, row.first), row.second);
	}
	DString seen;
	seen.init(allocator);
	DString unseen;
	unseen.init(allocator);
	foreach (row : lists.story_rows)
	{
		switch (row.kind)
		{
			case SEEN: seen.appendf("%s%s", seen.len() > 0 ? ", " : "", quoted(allocator, row.first));
			case UNSEEN: unseen.appendf("%s%s", unseen.len() > 0 ? ", " : "", quoted(allocator, row.first));
			default: break;
		}
	}
	if (seen.len() > 0 || unseen.len() > 0)
	{
		out.append("\n[cutscenes]\n");
		if (seen.len() > 0) out.appendf("seen = [%s]\n", seen.str_view());
		if (unseen.len() > 0) out.appendf("unseen = [%s]\n", unseen.str_view());
	}
	return out.str_view();
}

<* `text` as a TOML string: in quotes, with '"', '\' and a line break escaped. Zig: quoted. *>
fn String quoted(alloc::Allocator allocator, String text)
{
	DString out;
	out.init(allocator, text.len + 2);
	out.append_char('"');
	foreach (c : text)
	{
		switch (c)
		{
			case '"': out.append("\\\"");
			case '\\': out.append("\\\\");
			case '\n': out.append("\\n");
			default: out.append_char(c);
		}
	}
	out.append_char('"');
	return out.str_view();
}

<* A [settings] value as user_settings.toml writes it. Zig: tomlValueText (`{d}` for the numbers). *>
fn String toml_value_text(alloc::Allocator allocator, toml::Value value)
{
	switch (value.kind)
	{
		case STRING: return quoted(allocator, value.string);
		case INT: return string::format(allocator, "%d", value.integer);
		case FLOAT:
			DString out;
			out.init(allocator);
			launcher_splash_model::append_zig_f64_decimal(&out, value.decimal, -1);
			return out.str_view();
		case BOOL: return value.boolean ? "true" : "false";
		case ARRAY:
			DString out;
			out.init(allocator);
			out.append_char('[');
			foreach (index, item : value.array)
			{
				if (index > 0) out.append(", ");
				out.append(toml_value_text(allocator, item));
			}
			out.append_char(']');
			return out.str_view();
		case OTHER: return "\"\"";
	}
}

// ---------------------------------------------------------------------------------- Zig's number readers

<* An ASCII digit of `base` (10 or 16). Zig: parse_float's common.isDigit. *>
fn bool is_digit_of_base(char c, int base) @local
{
	if (c >= '0' && c <= '9') return true;
	return base == 16 && ((c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'));
}

<*
 Zig's `std.fmt.parseFloat(f64, text)` succeeds (only whether, not the value: plan_text checks that a position or a
 facing is a number). An optional sign, then "inf", "infinity" or "nan" in any case, or a number: decimal digits
 with an optional '.' and 'e' exponent, or "0x" and hex digits with an optional '.' and 'p' exponent; at least one
 digit before the exponent, nothing after the number. '_' may stand between two digits (Zig's validUnderscores).
*>
fn bool parses_as_zig_f64(String text)
{
	if (text.len == 0) return false;
	usz sign_length = text[0] == '-' || text[0] == '+' ? 1 : 0;
	if (text.len == sign_length) return false;
	String rest = text[sign_length..];
	if (number_text_like_zig(rest)) return true;
	// Zig's parseInfOrNan: the whole rest
	return rest.len == 3 && (equals_ignore_case(rest, "inf") || equals_ignore_case(rest, "nan"))
		|| rest.len == 8 && equals_ignore_case(rest, "infinity");
}

fn bool equals_ignore_case(String text, String lower_case) @local
{
	if (text.len != lower_case.len) return false;
	foreach (index, c : text)
	{
		char lowered = c >= 'A' && c <= 'Z' ? c + 32 : c;
		if (lowered != lower_case[index]) return false;
	}
	return true;
}

<* Zig's parse_float parseNumber (decimal or "0x" hex) consuming all of `text`, validUnderscores included. *>
fn bool number_text_like_zig(String text) @local
{
	bool is_hex = text.len >= 2 && text[0] == '0' && (text[1] | 0x20) == 'x';
	String body = is_hex ? text[2..] : text;
	int base = is_hex ? 16 : 10;
	char exponent_letter = is_hex ? 'p' : 'e';
	usz position = 0;
	usz digit_count = 0;
	usz underscore_count = 0;
	// Zig's scanDigit: digits of the base, skipping '_' (counted)
	while (position < body.len && (is_digit_of_base(body[position], base) || body[position] == '_'))
	{
		if (body[position] == '_') { underscore_count++; } else { digit_count++; }
		position++;
	}
	if (position < body.len && body[position] == '.')
	{
		position++;
		while (position < body.len && (is_digit_of_base(body[position], base) || body[position] == '_'))
		{
			if (body[position] == '_') { underscore_count++; } else { digit_count++; }
			position++;
		}
	}
	if (digit_count == 0) return false;
	if (position < body.len && (body[position] | 0x20) == exponent_letter)
	{
		position++;
		if (position < body.len && (body[position] == '-' || body[position] == '+')) position++;
		// Zig's parseScientific: a decimal digit first, then decimal digits and '_'
		if (position >= body.len || !is_digit_of_base(body[position], 10)) return false;
		while (position < body.len && (is_digit_of_base(body[position], 10) || body[position] == '_'))
		{
			if (body[position] == '_') underscore_count++;
			position++;
		}
	}
	if (position != body.len) return false;
	if (underscore_count > 0 && !valid_underscores(body, base)) return false;
	return true;
}

<* Zig's parse_float validUnderscores: each '_' between two digits of the base. *>
fn bool valid_underscores(String text, int base) @local
{
	for (usz index = 0; index < text.len; index++)
	{
		if (text[index] != '_') continue;
		if (index == 0 || index + 1 == text.len) return false;
		if (!is_digit_of_base(text[index - 1], base) || !is_digit_of_base(text[index + 1], base)) return false;
		index++;
	}
	return true;
}

<*
 Zig's `std.fmt.parseInt(i64, text, 10)` succeeds: an optional '+' or '-', then decimal digits with '_' allowed
 between them (not first or last), within the i64 range.
*>
fn bool parses_as_zig_i64(String text)
{
	if (text.len == 0) return false;
	bool negative = text[0] == '-';
	String body = text[0] == '-' || text[0] == '+' ? text[1..] : text;
	if (body.len == 0) return false;
	if (body[0] == '_' || body[^1] == '_') return false;
	long accumulated = 0;
	foreach (c : body)
	{
		if (c == '_') continue;
		if (c < '0' || c > '9') return false;
		long? multiplied = accumulated.overflow_mul(10);
		if (catch multiplied) return false;
		long? next = negative ? multiplied.overflow_sub((long)(c - '0')) : multiplied.overflow_add((long)(c - '0'));
		if (catch next) return false;
		accumulated = next;
	}
	return true;
}

// ------------------------------------------------------------------------------------ the pickers' rows (pure)

<* A scene's row: its name, and "(<age> only)" when Link takes one age in it. *>
fn ZString scene_label(alloc::Allocator allocator, CatalogScene* scene)
{
	if (scene.has_forced_age) return string::format(allocator, "%s   (%s only)", scene.name, teststart::age_name(scene.forced_age)).zstr_copy(allocator);
	return scene.name.zstr_copy(allocator);
}

<* A boot event's or cutscene's row: "<id>   (<flow>)". *>
fn ZString event_label(alloc::Allocator allocator, EventRow row)
{
	return string::format(allocator, "%s   (%s)", row.id, row.flow).zstr_copy(allocator);
}

<* A flag's row: its name and what it takes. *>
fn ZString flag_label(alloc::Allocator allocator, CatalogFlag* flag)
{
	switch (flag.kind)
	{
		case BOOLEAN: return string::format(allocator, "%s   (true/false)", flag.name).zstr_copy(allocator);
		case INTEGER: return string::format(allocator, "%s   (number)", flag.name).zstr_copy(allocator);
		case ENUMERATION: return string::format(allocator, "%s   (%d values)", flag.name, flag.values.len).zstr_copy(allocator);
	}
}

<* A start spot's row: its name (or that it has none) and its position, each to two decimals as Zig's `{d:.2}`. *>
fn ZString spot_label(alloc::Allocator allocator, StartSpot spot)
{
	DString out;
	out.init(allocator);
	out.append(spot.name.len > 0 ? spot.name : "(unnamed spot: written as its position)");
	out.append("   [");
	foreach (axis, coordinate : spot.position)
	{
		if (axis > 0) out.append(", ");
		overlay_settings::append_zig_f32_decimal(&out, coordinate, 2);
	}
	out.append("]");
	return out.str_view().zstr_copy(allocator);
}

<* `value` as Zig's `{d:.<precision>}` (`precision` < 0: `{d}`) prints an f32. *>
fn String zig_f32_text(alloc::Allocator allocator, float value, int precision)
{
	DString out;
	out.init(allocator);
	overlay_settings::append_zig_f32_decimal(&out, value, precision);
	return out.str_view();
}

<* Degrees from radians, as Zig's std.math.radiansToDegrees on an f32. *>
fn float radians_to_degrees(float radians) => radians * (float)(180.0 / math::PI);

<* The rows of the start spot picker: "the exact position below", then the spots (values: "" then their names). *>
fn void spot_rows(alloc::Allocator allocator, StartSpot[] spots, ZString[]* labels, String[]* values)
{
	*labels = alloc::new_array(allocator, ZString, spots.len + 1);
	*values = alloc::new_array(allocator, String, spots.len + 1);
	(*labels)[SPOT_POSITION_INDEX] = "(the exact position below)";
	(*values)[SPOT_POSITION_INDEX] = "";
	foreach (index, spot : spots)
	{
		(*labels)[index + 1] = spot_label(allocator, spot);
		(*values)[index + 1] = spot.name;
	}
}

<*
 The value rows of setting `spec` as [settings] writes them: On / Off, its options (quoted), its numbers. Nothing for
 a list. Zig: fillSettingValues' rows.
*>
fn void setting_value_rows(alloc::Allocator allocator, SettingSpec* spec, ZString[]* labels, String[]* values)
{
	List{ZString} label_list;
	label_list.init(allocator);
	List{String} value_list;
	value_list.init(allocator);
	switch (spec.kind)
	{
		case BOOLEAN:
			label_list.push("On (true)");
			label_list.push("Off (false)");
			value_list.push("true");
			value_list.push("false");
		case CHOICE:
			foreach (option : spec.options)
			{
				label_list.push(string::format(allocator, "%s   (%s)", option.label, option.value).zstr_copy(allocator));
				value_list.push(quoted(allocator, option.value));
			}
		case INT:
			for (long number = spec.min; number <= spec.max; number++)
			{
				String text = string::format(allocator, "%d", number);
				label_list.push(text.zstr_copy(allocator));
				value_list.push(text);
			}
		case LIST:
			break;
	}
	*labels = label_list.array_view();
	*values = value_list.array_view();
}

<*
 The settings a test plan's [settings] can change (every one but the lists: their own parts of the form, or a
 user_settings.toml line typed into a plan by hand), as "<tab>: <label>" and their keys. Zig: changeable_settings.
*>
fn void changeable_setting_rows(alloc::Allocator allocator, ZString[]* labels, String[]* keys)
{
	sz count = 0;
	foreach (&spec : table::SPECS) if (spec.kind != LIST) count++;
	*labels = alloc::new_array(allocator, ZString, count);
	*keys = alloc::new_array(allocator, String, count);
	sz index = 0;
	foreach (&spec : table::SPECS)
	{
		if (spec.kind == LIST) continue;
		(*labels)[index] = string::format(allocator, "%s: %s", spec.tab, spec.label).zstr_copy(allocator);
		(*keys)[index] = spec.key.name();
		index++;
	}
}

<* A "Story" list row as the list shows it. *>
fn String story_row_text(alloc::Allocator allocator, StoryRow row)
{
	switch (row.kind)
	{
		case QUEST: return string::format(allocator, "Quest     %s = %s", row.first, row.second);
		case FLAG: return string::format(allocator, "Flag      %s = %s", row.first, row.second);
		case SEEN: return string::format(allocator, "Seen      %s", row.first);
		case UNSEEN: return string::format(allocator, "Unseen    %s", row.first);
	}
}

<* A "Place and forbid items" list row as the list shows it. *>
fn String item_row_text(alloc::Allocator allocator, ItemRow row)
{
	return string::format(allocator, "%s  %s  at  %s", row.forbid ? "Forbid" : "Place ", row.item, row.location);
}

// ------------------------------------------------------------------------------------------------- the tab

struct TestSeedsTab
{
	alloc::Allocator allocator;
	// widgets (test_seeds.xml)
	TextInput name_in;
	TextInput seed_in;
	ComboBox base_in;
	TextInput settings_string_in;
	ListView override_list;
	ListView item_list;
	ComboBox age_in;
	ComboBox time_in;
	TextInput[3] pos_in;
	TextInput facing_in;
	ListView start_item_list;
	ListView story_list;
	ListView plan_list;
	Widget generate_btn;

	// the search pickers (SearchPicker widgets; they share the window's popup)
	SearchPicker locations;
	SearchPicker items;
	SearchPicker scenes_picker;
	<* "the exact position below" first, then the chosen scene's start spots (none: the scene's entrance) *>
	SearchPicker spots_picker;
	SearchPicker boots;
	SearchPicker start_items;
	SearchPicker quests_picker;
	SearchPicker steps_picker;
	SearchPicker flags;
	<* the picked flag's values (true/false, or an Enum's value names); a number is typed in *>
	SearchPicker flag_values;
	SearchPicker cutscenes;
	<*
	 Change settings: every setting of the randomizer (changeable_setting_rows), then the picked one's values
	 (setting_value_rows; a number can be typed in)
	*>
	SearchPicker settings_picker;
	SearchPicker setting_values;
	<* setting_values' rows (rebuilt when another setting is picked) *>
	DynamicArenaAllocator setting_value_arena;
	<* settings_picker's rows (made once) *>
	DynamicArenaAllocator fixed_arena;

	<* the lists (owned) *>
	PlanLists lists;

	<* the scanned game's catalog and the arena of its strings (null until a scan); the pickers' labels are in label_arena *>
	CatalogBox* catalog_box;
	DynamicArenaAllocator label_arena;
	<* the start spots of the chosen scene (spots_picker's rows after its first) *>
	StartSpot[] spots;
	<* set while the form is filled in from code (a loaded plan), so the change handlers don't rewrite the plan *>
	bool filling;
}

fn void? init_picker(SearchPicker* picker, alloc::Allocator allocator, Widget root, String base, ZString placeholder,
	ZString none_label, bool editable) @local => @pool()
{
	Widget face = app::find_widget(root, base.zstr_tcopy())!;
	Label label = (Label)app::find(root, string::tformat_zstr("%s_label", base), LABEL)!;
	picker.init(allocator, face, label, placeholder, none_label, editable);
}

<* Zig: init(gpa, root) App.AppError!TestSeedsTab. A fault is app::WINDOW_FAILED (made with app::fail). *>
fn void? TestSeedsTab.init(&self, alloc::Allocator allocator, Widget root)
{
	*self = { .allocator = allocator };
	self.name_in = (TextInput)app::find(root, "ts_name", TEXT_INPUT)!;
	self.seed_in = (TextInput)app::find(root, "ts_seed", TEXT_INPUT)!;
	self.base_in = (ComboBox)app::find(root, "ts_base", COMBO_BOX)!;
	self.settings_string_in = (TextInput)app::find(root, "ts_settings_string", TEXT_INPUT)!;
	self.override_list = (ListView)app::find(root, "ts_override_list", LIST_VIEW)!;
	self.item_list = (ListView)app::find(root, "ts_item_list", LIST_VIEW)!;
	self.age_in = (ComboBox)app::find(root, "ts_age", COMBO_BOX)!;
	self.time_in = (ComboBox)app::find(root, "ts_time", COMBO_BOX)!;
	self.pos_in[0] = (TextInput)app::find(root, "ts_pos_x", TEXT_INPUT)!;
	self.pos_in[1] = (TextInput)app::find(root, "ts_pos_y", TEXT_INPUT)!;
	self.pos_in[2] = (TextInput)app::find(root, "ts_pos_z", TEXT_INPUT)!;
	self.facing_in = (TextInput)app::find(root, "ts_facing", TEXT_INPUT)!;
	self.start_item_list = (ListView)app::find(root, "ts_start_item_list", LIST_VIEW)!;
	self.story_list = (ListView)app::find(root, "ts_story_list", LIST_VIEW)!;
	self.plan_list = (ListView)app::find(root, "ts_plan_list", LIST_VIEW)!;
	self.generate_btn = app::find_widget(root, "ts_generate")!;
	init_picker(&self.locations, allocator, root, "ts_loc", "Pick a location...", null, false)!;
	init_picker(&self.items, allocator, root, "ts_item", "Pick an item...", null, false)!;
	init_picker(&self.scenes_picker, allocator, root, "ts_scene", "Pick a scene...", "(normal start, outside the Kokiri Shop)", false)!;
	init_picker(&self.spots_picker, allocator, root, "ts_spot", "Pick a start spot...", "(the scene's entrance)", false)!;
	init_picker(&self.boots, allocator, root, "ts_boot", "Pick a boot event...", "(no boot event)", false)!;
	init_picker(&self.start_items, allocator, root, "ts_start_item", "Pick an item...", null, false)!;
	init_picker(&self.quests_picker, allocator, root, "ts_quest", "Pick a quest...", null, false)!;
	init_picker(&self.steps_picker, allocator, root, "ts_step", "Its step...", null, false)!;
	init_picker(&self.flags, allocator, root, "ts_flag", "Pick a flag (or type any name and press Enter)...", null, true)!;
	init_picker(&self.flag_values, allocator, root, "ts_flag_value", "Its value (or type a number)...", null, true)!;
	init_picker(&self.cutscenes, allocator, root, "ts_cut", "Pick a cutscene...", null, false)!;
	init_picker(&self.settings_picker, allocator, root, "ts_setting", "Pick a setting...", null, false)!;
	init_picker(&self.setting_values, allocator, root, "ts_setting_value", "Its value (or type a number)...", null, true)!;
	self.setting_value_arena.init(allocator, 16 * 1024);
	self.fixed_arena.init(allocator, 16 * 1024);
	self.label_arena.init(allocator, 64 * 1024);
	self.lists.init(allocator);
}

fn SearchPicker*[13] TestSeedsTab.all_pickers(&self)
{
	return { &self.locations, &self.items, &self.scenes_picker, &self.spots_picker, &self.boots, &self.start_items,
		&self.quests_picker, &self.steps_picker, &self.flags, &self.flag_values, &self.cutscenes, &self.settings_picker,
		&self.setting_values };
}

<* Zig: deinit. *>
fn void TestSeedsTab.free(&self)
{
	self.lists.free();
	foreach (picker : self.all_pickers()) picker.free();
	self.setting_value_arena.free();
	self.fixed_arena.free();
	self.label_arena.free();
	if (self.catalog_box) self.catalog_box.free();
	self.catalog_box = null;
}

<* The actions of test_seeds.xml, and the pickers' callbacks. *>
fn void bind_actions(App* app)
{
	NamedAction[*] actions = {
		{ "ts.changed", &on_changed },
		{ "ts.override_add", &on_override_add },
		{ "ts.override_remove", &on_override_remove },
		{ "ts.place_add", &on_place_add },
		{ "ts.forbid_add", &on_forbid_add },
		{ "ts.item_remove", &on_item_remove },
		{ "ts.start_item_add", &on_start_item_add },
		{ "ts.start_item_remove", &on_start_item_remove },
		{ "ts.quest_add", &on_quest_add },
		{ "ts.flag_add", &on_flag_add },
		{ "ts.cut_seen", &on_cut_seen },
		{ "ts.cut_unseen", &on_cut_unseen },
		{ "ts.story_remove", &on_story_remove },
		{ "ts.load", &on_load },
		{ "ts.save", &on_save },
		{ "ts.clear", &on_clear },
		{ "ts.generate", &on_generate },
	};
	foreach (action : actions) app.bind_action(action.name, action.handler);
	TestSeedsTab* self = &app.test_tab;
	self.base_in.set_selected((CInt)Base.WINDOW.ordinal);
	self.age_in.set_selected(0);
	self.time_in.set_selected(0);
	Popup* popup = &app.search_popup;
	self.locations.bind(popup, app, null);
	self.items.bind(popup, app, null);
	self.scenes_picker.bind(popup, app, &on_scene_picked);
	self.spots_picker.bind(popup, app, &on_spot_picked);
	self.boots.bind(popup, app, &on_plan_picked);
	self.start_items.bind(popup, app, null);
	self.quests_picker.bind(popup, app, &on_quest_picked);
	self.steps_picker.bind(popup, app, null);
	self.flags.bind(popup, app, &on_flag_picked);
	self.flag_values.bind(popup, app, null);
	self.cutscenes.bind(popup, app, null);
	self.settings_picker.bind(popup, app, &on_setting_picked);
	self.setting_values.bind(popup, app, null);
	ZString[] setting_labels;
	String[] setting_keys;
	changeable_setting_rows(&self.fixed_arena, &setting_labels, &setting_keys);
	self.settings_picker.set_items(setting_labels, setting_keys);
	self.fill_setting_values();
	self.fill_spots();
	self.refresh_plan(app);
}

struct NamedAction @local
{
	ZString name;
	ActionHandler handler;
}

// ------------------------------------------------------------------------------------------------ the catalog

<*
 Zig: takeCatalog(app, catalog_arena, catalog). The scanned game's names (built on the worker): the pickers are
 filled from them. The tab takes the box (its arena holds every string of `box.catalog`) and frees it with
 `box.free()` when it replaces or drops the catalog.
*>
fn void TestSeedsTab.take_catalog(&self, App* app, CatalogBox* box)
{
	if (self.catalog_box) self.catalog_box.free();
	self.catalog_box = box;
	// the pickers' old labels go with the old catalog (every picker gets new rows below)
	self.label_arena.reset();
	alloc::Allocator labels = &self.label_arena;
	Catalog* catalog = &box.catalog;

	self.locations.set_items(z_list(labels, catalog.locations), catalog.locations);
	String[] item_names = alloc::new_array(labels, String, catalog.items.len);
	foreach (index, item : catalog.items) item_names[index] = item.name;
	ZString[] item_labels = z_list(labels, item_names);
	self.items.set_items(item_labels, item_names);
	self.start_items.set_items(item_labels, item_names);
	self.boots.set_items(event_labels(labels, catalog.events), event_ids(labels, catalog.events));
	self.cutscenes.set_items(event_labels(labels, catalog.cutscenes), event_ids(labels, catalog.cutscenes));

	String[] quest_names = alloc::new_array(labels, String, catalog.quests.len);
	foreach (index, quest : catalog.quests) quest_names[index] = quest.name;
	self.quests_picker.set_items(z_list(labels, quest_names), quest_names);
	self.fill_steps();

	ZString[] scene_labels = alloc::new_array(labels, ZString, catalog.scenes.len);
	String[] scene_names = alloc::new_array(labels, String, catalog.scenes.len);
	foreach (index, &scene : catalog.scenes)
	{
		scene_names[index] = scene.name;
		scene_labels[index] = scene_label(labels, scene);
	}
	self.scenes_picker.set_items(scene_labels, scene_names);
	self.fill_spots();

	ZString[] flag_labels = alloc::new_array(labels, ZString, catalog.flags.len);
	String[] flag_names = alloc::new_array(labels, String, catalog.flags.len);
	foreach (index, &flag : catalog.flags)
	{
		flag_names[index] = flag.name;
		flag_labels[index] = flag_label(labels, flag);
	}
	self.flags.set_items(flag_labels, flag_names);
	self.fill_flag_values();
	self.refresh_plan(app);
	app.write_fmt("Test Seeds: %d scenes, %d boot events, %d quests, %d flags and %d cutscenes from the game.",
		catalog.scenes.len, catalog.events.len, catalog.quests.len, catalog.flags.len, catalog.cutscenes.len);
}

<* `names` zero-terminated for Raven (in `allocator`). Zig: zList. *>
fn ZString[] z_list(alloc::Allocator allocator, String[] names)
{
	ZString[] out = alloc::new_array(allocator, ZString, names.len);
	foreach (index, name : names) out[index] = name.zstr_copy(allocator);
	return out;
}

fn ZString[] event_labels(alloc::Allocator allocator, EventRow[] rows)
{
	ZString[] out = alloc::new_array(allocator, ZString, rows.len);
	foreach (index, row : rows) out[index] = event_label(allocator, row);
	return out;
}

fn String[] event_ids(alloc::Allocator allocator, EventRow[] rows)
{
	String[] out = alloc::new_array(allocator, String, rows.len);
	foreach (index, row : rows) out[index] = row.id;
	return out;
}

fn CatalogScene[] TestSeedsTab.scenes(&self) => self.catalog_box ? self.catalog_box.catalog.scenes : {};

<* The scene picked; NO_SCENE when none is. Zig: chosenScene. *>
fn CatalogScene*? TestSeedsTab.chosen_scene(&self)
{
	usz index = self.scenes_picker.chosen_index();
	if (index == search_picker::NOTHING_CHOSEN) return NO_SCENE~;
	return &self.scenes()[index];
}

<* no scene is picked (TestSeedsTab.chosen_scene) *>
excuse NO_SCENE;

<* spots_picker: the scene's entrance (none), the exact position, then the chosen scene's start spots. Zig: fillSpots. *>
fn void TestSeedsTab.fill_spots(&self)
{
	CatalogScene*? scene = self.chosen_scene();
	self.spots = @ok(scene) ? scene!!.spots : {};
	ZString[] labels;
	String[] values;
	spot_rows(&self.label_arena, self.spots, &labels, &values);
	self.spots_picker.set_items(labels, values);
}

fn void TestSeedsTab.fill_steps(&self)
{
	CatalogQuest*? quest = self.chosen_quest();
	if (catch quest)
	{
		self.steps_picker.set_items({}, {});
		return;
	}
	self.steps_picker.set_items(z_list(&self.label_arena, quest.steps), quest.steps);
	if (quest.steps.len > 0) self.steps_picker.pick(0);
}

<* The quest picked; NO_QUEST when none is (or there is no catalog). Zig: chosenQuest. *>
fn CatalogQuest*? TestSeedsTab.chosen_quest(&self)
{
	if (!self.catalog_box) return NO_QUEST~;
	usz index = self.quests_picker.chosen_index();
	if (index == search_picker::NOTHING_CHOSEN) return NO_QUEST~;
	return &self.catalog_box.catalog.quests[index];
}

<* no quest is picked (TestSeedsTab.chosen_quest) *>
excuse NO_QUEST;

// ---------------------------------------------------------------------------------------- the pickers' changes

fn void on_scene_picked(void* context) @local
{
	App* app = context;
	TestSeedsTab* self = &app.test_tab;
	if (self.filling) return;
	self.fill_spots();
	self.refresh_plan(app);
}

<* Picking a start spot fills in its position and facing (shown for reference; the plan names a named spot). *>
fn void on_spot_picked(void* context) @local
{
	App* app = context;
	TestSeedsTab* self = &app.test_tab;
	if (self.filling) return;
	if (try spot = chosen_spot(self.spots_picker.chosen_index(), self.spots))
	{
		alloc::Allocator frame_memory = app.frame_allocator();
		foreach (axis, input : self.pos_in) input.set_text(app.z(zig_f32_text(frame_memory, spot.position[axis], 3)));
		self.facing_in.set_text(app.z(zig_f32_text(frame_memory, radians_to_degrees(spot.facing_radians), 1)));
	}
	self.refresh_plan(app);
}

fn void on_plan_picked(void* context) @local
{
	App* app = context;
	if (!app.test_tab.filling) app.test_tab.refresh_plan(app);
}

fn void on_quest_picked(void* context) @local
{
	App* app = context;
	app.test_tab.fill_steps();
}

fn void on_flag_picked(void* context) @local
{
	App* app = context;
	app.test_tab.fill_flag_values();
}

fn void on_setting_picked(void* context) @local
{
	App* app = context;
	app.test_tab.fill_setting_values();
}

<* The picked setting (Change settings); NO_SETTING when none is. Zig: pickedSetting. *>
fn SettingSpec*? TestSeedsTab.picked_setting(&self)
{
	String? key_name = self.settings_picker.selected();
	if (catch key_name) return NO_SETTING~;
	SettingKey? key = settings::key_by_name(key_name);
	if (catch key) return NO_SETTING~;
	return &table::SPECS[key.ordinal];
}

<* no setting is picked (TestSeedsTab.picked_setting) *>
excuse NO_SETTING;

<* setting_values: the picked setting's values as [settings] writes them (On / Off, its options, its numbers). *>
fn void TestSeedsTab.fill_setting_values(&self)
{
	self.setting_value_arena.reset();
	SettingSpec*? spec = self.picked_setting();
	if (catch spec)
	{
		self.setting_values.set_items({}, {});
		return;
	}
	ZString[] labels;
	String[] values;
	setting_value_rows(&self.setting_value_arena, spec, &labels, &values);
	self.setting_values.set_items(labels, values);
}

// ------------------------------------------------------------------------------------------------- the handlers

fn void on_changed(App* app, Widget sender, String action) @local
{
	app.test_tab.refresh_plan(app);
}

fn void on_override_add(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	SettingSpec*? spec = self.picked_setting();
	if (catch spec)
	{
		app.write("Test Seeds: pick a setting to change, then its value");
		return;
	}
	String typed = self.setting_values.typed_text();
	String value;
	if (try picked = self.setting_values.selected())
	{
		value = picked;
	}
	else if (typed.len > 0)
	{
		value = typed;
	}
	else
	{
		app.write("Test Seeds: pick the setting's value (or type a number)");
		return;
	}
	@pool()
	{
		// (the value may be the picker's typed text, which `clear` below empties: the list keeps its own copy)
		self.lists.set_override(spec.key.name(), value);
	};
	self.setting_values.clear();
	self.refresh_lists(app);
}

fn void on_override_remove(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	if (try row = removed_row(sender, self.lists.overrides.len())) self.lists.remove_override(row);
	self.refresh_lists(app);
}

fn void on_place_add(App* app, Widget sender, String action) @local
{
	app.test_tab.add_item_row(app, false);
}

fn void on_forbid_add(App* app, Widget sender, String action) @local
{
	app.test_tab.add_item_row(app, true);
}

fn void TestSeedsTab.add_item_row(&self, App* app, bool forbid)
{
	String? location = self.locations.selected();
	if (catch location)
	{
		app.write("Test Seeds: pick a location first (scan the game to fill the list).");
		return;
	}
	String? item = self.items.selected();
	if (catch item)
	{
		app.write("Test Seeds: pick an item first.");
		return;
	}
	self.lists.add_item_row(forbid, location, item);
	self.refresh_lists(app);
}

fn void on_item_remove(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	if (try row = removed_row(sender, self.lists.item_rows.len())) self.lists.remove_item_row(row);
	self.refresh_lists(app);
}

fn void on_start_item_add(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	String? item = self.start_items.selected();
	if (catch item)
	{
		app.write("Test Seeds: pick an item first (scan the game to fill the list).");
		return;
	}
	self.lists.add_start_item(item);
	self.refresh_lists(app);
}

fn void on_start_item_remove(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	if (try row = removed_row(sender, self.lists.start_item_rows.len())) self.lists.remove_start_item(row);
	self.refresh_lists(app);
}

fn void on_quest_add(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	CatalogQuest*? quest = self.chosen_quest();
	if (catch quest)
	{
		app.write("Test Seeds: pick a quest first (scan the game to fill the list).");
		return;
	}
	String? step = self.steps_picker.selected();
	if (catch step)
	{
		app.write("Test Seeds: pick the quest's step.");
		return;
	}
	self.lists.set_quest(quest.name, step);
	self.refresh_lists(app);
}

<* The flag picked in the list; NO_FLAG for "the flag typed below" (or no catalog). Zig: pickedFlag. *>
fn CatalogFlag*? TestSeedsTab.picked_flag(&self)
{
	String? name = self.flags.selected();
	if (catch name) return NO_FLAG~;
	if (!self.catalog_box) return NO_FLAG~;
	foreach (&flag : self.catalog_box.catalog.flags)
	{
		if (flag.name == name) return flag;
	}
	return NO_FLAG~;
}

<* no flag of the catalog is picked (TestSeedsTab.picked_flag) *>
excuse NO_FLAG;

const ZString[2] BOOL_LABELS @local = { "true", "false" };
const String[2] BOOL_NAMES @local = { "true", "false" };

<* flag_values: true/false or the picked Enum flag's value names; nothing for a number or a typed flag. *>
fn void TestSeedsTab.fill_flag_values(&self)
{
	CatalogFlag*? flag = self.picked_flag();
	if (catch flag)
	{
		self.flag_values.set_items({}, {});
		return;
	}
	switch (flag.kind)
	{
		case BOOLEAN:
			self.flag_values.set_items(&BOOL_LABELS, &BOOL_NAMES);
			self.flag_values.pick(0);
		case ENUMERATION:
			self.flag_values.set_items(z_list(&self.label_arena, flag.values), flag.values);
			if (flag.values.len > 0) self.flag_values.pick(0);
		case INTEGER:
			// typed in
			self.flag_values.set_items({}, {});
	}
}

<* Set: the flag picked (or typed) with the value picked (or typed). *>
fn void on_flag_add(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	String value = self.flag_values.selected() ?? self.flag_values.typed_text();
	if (try flag = self.picked_flag())
	{
		if (flag.kind == INTEGER && !parses_as_zig_i64(value))
		{
			app.write_fmt("Test Seeds: %s takes a whole number (type it as its value).", flag.name);
			return;
		}
		if (value.len == 0)
		{
			app.write("Test Seeds: pick or type the flag's value.");
			return;
		}
		self.lists.set_flag(flag.name, value);
	}
	else
	{
		// a flag the scan didn't find, typed in
		String name = self.flags.typed_text().trim("\"");
		if (name.len == 0 || value.len == 0)
		{
			app.write("Test Seeds: pick or type a flag, and its value (true/false, a whole number or a value name).");
			return;
		}
		self.lists.set_flag(name, value);
	}
	self.refresh_lists(app);
}

fn void on_cut_seen(App* app, Widget sender, String action) @local
{
	app.test_tab.add_cutscene(app, true);
}

fn void on_cut_unseen(App* app, Widget sender, String action) @local
{
	app.test_tab.add_cutscene(app, false);
}

fn void TestSeedsTab.add_cutscene(&self, App* app, bool seen)
{
	String? id = self.cutscenes.selected();
	if (catch id)
	{
		app.write("Test Seeds: pick a cutscene first (scan the game to fill the list).");
		return;
	}
	self.lists.set_cutscene(id, seen);
	self.refresh_lists(app);
}

fn void on_story_remove(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	if (try row = removed_row(sender, self.lists.story_rows.len())) self.lists.remove_story_row(row);
	self.refresh_lists(app);
}

fn void on_clear(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	self.clear_form();
	self.refresh_lists(app);
}

fn void TestSeedsTab.clear_form(&self)
{
	self.filling = true;
	defer self.filling = false;
	self.lists.clear();
	TextInput[*] inputs = { self.name_in, self.seed_in, self.settings_string_in, self.facing_in, self.pos_in[0], self.pos_in[1], self.pos_in[2] };
	foreach (input : inputs) input.set_text("");
	self.base_in.set_selected((CInt)Base.WINDOW.ordinal);
	self.age_in.set_selected(0);
	self.time_in.set_selected(0);
	foreach (picker : self.all_pickers()) picker.clear();
	self.fill_spots();
	self.fill_steps();
	self.fill_flag_values();
	self.fill_setting_values();
}

// ----------------------------------------------------------------------------------------------- lists and plan

<* The lists' rows from the model, then the plan. *>
fn void TestSeedsTab.refresh_lists(&self, App* app)
{
	alloc::Allocator frame_memory = app.frame_allocator();
	self.override_list.clear_items();
	foreach (line : self.lists.overrides) self.override_list.add_item(app.z(line));
	self.item_list.clear_items();
	foreach (row : self.lists.item_rows) self.item_list.add_item(app.z(item_row_text(frame_memory, row)));
	self.start_item_list.clear_items();
	foreach (item : self.lists.start_item_rows) self.start_item_list.add_item(app.z(item));
	self.story_list.clear_items();
	foreach (row : self.lists.story_rows) self.story_list.add_item(app.z(story_row_text(frame_memory, row)));
	self.refresh_plan(app);
}

fn void TestSeedsTab.refresh_plan(&self, App* app)
{
	if (self.filling) return;
	self.plan_list.clear_items();
	String text = self.plan_text(app, app.frame_allocator());
	foreach (line : text.tsplit("\n")) self.plan_list.add_item(app.z(line));
}

<* The form's fields now (views into the widgets and the frame memory). *>
fn PlanForm TestSeedsTab.plan_form(&self, App* app, alloc::Allocator allocator)
{
	CInt base_row = self.base_in.get_selected();
	CatalogScene*? scene = self.chosen_scene();
	String? boot_event = self.boots.selected();
	PlanForm form = {
		.name = self.name_in.get_text().str_view(),
		.seed = self.seed_in.get_text().str_view(),
		.base_row = base_row,
		.typed_settings_string = self.settings_string_in.get_text().str_view(),
		// the window's settings string is made only when the plan uses it (Zig: inside planText's switch)
		.window_settings_string = base_of_row(base_row) == WINDOW ? app.settings_string(allocator) : "",
		.age_row = self.age_in.get_selected(),
		.time_row = self.time_in.get_selected(),
		.has_scene = @ok(scene),
		.spots = self.spots,
		.spot_choice = self.spots_picker.chosen_index(),
		.facing = self.facing_in.get_text().str_view(),
		.has_boot_event = @ok(boot_event),
		.lists = &self.lists,
	};
	if (try scene) form.scene_name = scene.name;
	if (try boot_event) form.boot_event = boot_event;
	foreach (axis, input : self.pos_in) form.position[axis] = input.get_text().str_view();
	return form;
}

<* The plan the form says (Zig: planText). *>
fn String TestSeedsTab.plan_text(&self, App* app, alloc::Allocator allocator)
{
	PlanForm form = self.plan_form(app, allocator);
	return plan_text(allocator, &form);
}

// ----------------------------------------------------------------------------------------------- load and save

fn void on_save(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	alloc::Allocator frame_memory = app.frame_allocator();
	String text = self.plan_text(app, frame_memory);
	String name = self.name_in.get_text().str_view().trim(SPACE_AND_TAB);
	FileFilter[3] filters = plan_filters();
	FileDialogDesc dialog = {
		.parent = app.window,
		.title = "Save the test plan",
		.file_name = app.fmt_z("%s.test.toml", name.len > 0 ? name : "TEST1"),
		.filters = &filters,
		.filter_count = filters.len,
		.default_extension = "toml",
	};
	ZString answer = raven::file_dialog_save(&dialog);
	if (!answer) return;
	String path = answer.str_view().copy(frame_memory);
	if (path.len == 0) return;
	if (catch failure = fs::write_all(path, text))
	{
		app.log_error(error_context::make(failure, "Test Seeds").with_detail(path));
		app.write_fmt("ERROR: the plan couldn't be saved to %s (%s)", path, generator::zig_error_name(failure));
		return;
	}
	app.write_fmt("Test plan saved: %s", path);
}

fn FileFilter[3] plan_filters() @local
{
	return {
		{ .name = "Test plans (*.test.toml)", .patterns = "*.test.toml" },
		{ .name = "TOML files (*.toml)", .patterns = "*.toml" },
		{ .name = "All files", .patterns = "*" },
	};
}

fn void on_load(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	FileFilter[3] filters = plan_filters();
	FileDialogDesc dialog = {
		.parent = app.window,
		.title = "Load a test plan",
		.filters = &filters,
		.filter_count = filters.len,
	};
	ZString answer = raven::file_dialog_open(&dialog);
	if (!answer) return;
	alloc::Allocator frame_memory = app.frame_allocator();
	String path = answer.str_view().copy(frame_memory);
	if (path.len == 0) return;
	char[]? read = fs::read_all(frame_memory, path);
	if (catch failure = read)
	{
		app.log_error(error_context::make(failure, "Test Seeds").with_detail(path));
		app.write_fmt("ERROR: %s can't be read (%s)", path, generator::zig_error_name(failure));
		return;
	}
	testplan::Problem problem;
	TestPlan? plan = testplan::parse(frame_memory, (String)read, &problem);
	if (catch plan)
	{
		app.write_fmt("ERROR: %s: %s", path, problem.message);
		return;
	}
	self.fill_from_plan(app, &plan);
	self.refresh_lists(app);
	app.write_fmt("Test plan loaded: %s", path);
}

<*
 The form from a plan that core/testplan read. Names the scanned game doesn't list are still kept (the lists hold
 text); a scene or boot event it doesn't list is left out with a note. Zig: fillFromPlan.
*>
fn void TestSeedsTab.fill_from_plan(&self, App* app, TestPlan* plan)
{
	self.clear_form();
	self.filling = true;
	defer self.filling = false;
	self.name_in.set_text(app.z(plan.name));
	self.seed_in.set_text(app.z(plan.seed));
	self.settings_string_in.set_text(app.z(plan.settings_string));
	self.base_in.set_selected((CInt)base_of_plan(plan).ordinal);
	self.lists.fill_from_plan(plan);
	self.age_in.set_selected(age_row_of_plan(plan));
	self.time_in.set_selected(time_row_of_plan(plan));
	if (plan.start.has_spawn)
	{
		Spawn spawn = plan.start.spawn;
		if (self.scenes_picker.select(spawn.scene))
		{
			self.fill_spots();
			if (spawn.start_spot.len > 0)
			{
				(void)self.spots_picker.select(spawn.start_spot);
			}
			else if (spawn.has_position)
			{
				alloc::Allocator frame_memory = app.frame_allocator();
				self.spots_picker.pick(SPOT_POSITION_INDEX);
				foreach (axis, input : self.pos_in) input.set_text(app.z(zig_f32_text(frame_memory, spawn.position[axis], -1)));
				self.facing_in.set_text(app.z(zig_f32_text(frame_memory, spawn.facing_degrees, -1)));
			}
			if (spawn.boot_event.len > 0 && !self.boots.select(spawn.boot_event))
			{
				app.write_fmt("Test Seeds: boot event %s isn't in the scanned game's list (scan the game, then load again)", spawn.boot_event);
			}
		}
		else
		{
			app.write_fmt("Test Seeds: scene %s isn't in the scanned game's list (scan the game, then load again)", spawn.scene);
		}
	}
}

// --------------------------------------------------------------------------------------------------- generate

fn void on_generate(App* app, Widget sender, String action) @local
{
	TestSeedsTab* self = &app.test_tab;
	String text = self.plan_text(app, app.frame_allocator());
	if (self.name_in.get_text().str_view().trim(SPACE_AND_TAB).len == 0)
	{
		app.write("Test Seeds: give the test seed a name first.");
		return;
	}
	app.start_test_seed(text);
}

<* Zig: setBusy(busy). The Generate Test Seed button follows the window's own (off while the worker runs). *>
fn void TestSeedsTab.set_busy(&self, bool busy)
{
	self.generate_btn.set_enabled(!busy);
}

<* Zig: `for (self.test_tab.allPickers()) |p| p.refreshColors();` (the window's theme changed). *>
fn void TestSeedsTab.refresh_picker_colors(&self)
{
	foreach (picker : self.all_pickers()) picker.refresh_colors();
}

// ------------------------------------------------------------------------------------------------------ helpers

<* The double-clicked row of a list with `count` rows; NO_ROW when none. Zig: removedRow. *>
fn sz? removed_row(Widget sender, sz count) @local
{
	if (!sender.is_valid() || sender.get_type() != LIST_VIEW) return NO_ROW~;
	CInt row = ((ListView)sender).get_selected();
	if (row < 0 || (sz)row >= count) return NO_ROW~;
	return (sz)row;
}

<* no list row is picked (removed_row) *>
excuse NO_ROW;
