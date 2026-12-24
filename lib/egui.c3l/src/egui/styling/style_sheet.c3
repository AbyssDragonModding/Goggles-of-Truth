<*
 The widget styling framework: selectors, rules and the `StyleSheet` (a C3 extension).

 A selector is a chain of compound selectors joined by descendant (` `) or child (`>`) combinators, read
 right to left like CSS: the last compound is the subject (the widget or container being styled), the ones
 before it must match `Ui`s it is nested in (its `UiStack`). A compound is a widget kind (or `*`), classes
 (`.primary`), an id (`#name`, matching `id::new("name")`) and states (`:hover`).

 Specificity is CSS's: ids, then classes and states, then kinds. Rules of equal specificity apply in source
 order. The sheet keeps its rules sorted by (specificity, order) so cascading is a single pass.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list, std::io, std::sort;

// ---------------------------------------------------------------------------
// Selectors

<* How a compound relates to the compound before it. *>
enum StyleCombinator : char
{
	<* `a b`: `b` is somewhere inside `a`. *>
	DESCENDANT,
	<* `a > b`: `b` is directly inside `a`. *>
	CHILD,
}

<* Most compounds in a selector. *>
const STYLE_MAX_COMPOUNDS = 6;
<* Most classes in one compound. *>
const STYLE_MAX_SELECTOR_CLASSES = 4;

<* One compound selector: `kind.class1.class2#id:state`. Class and id names are borrowed from the sheet. *>
struct StyleCompound
{
	WidgetKind kind;              // ANY for `*` or no kind
	StyleCombinator combinator;   // relation to the previous compound (unused for the first)
	bool has_id;
	Id id;                        // `id::new(id_name)`
	String id_name;
	String[STYLE_MAX_SELECTOR_CLASSES] classes;
	char class_count;
	StyleStates states;
}

<* A complex selector; `parts[len - 1]` is the subject. *>
struct StyleSelector
{
	StyleCompound[STYLE_MAX_COMPOUNDS] parts;
	char len;
}

<* What a compound is matched against: a widget, or a `Ui` of the stack. Classes are borrowed. *>
struct StyleNode
{
	WidgetKind kind;
	bool is_ui;              // a `Ui` (matches `ui`) rather than a widget
	Id id;
	ClassName[] classes;     // its own classes
	bool scope;              // a style-class scope (`Ui.@with_class`): its classes apply to everything inside
	bool menu_bar;           // a `MenuBar`'s Ui (kind MENU): also matched by `menu_bar`
}

<*
 CSS specificity: 10000 per id, 100 per class or state, 1 per kind plus 1 per sub-kind level (2 for `menu_item`,
 so it beats its base kind `button`; 3 for `radial_menu_item`, which beats `menu_item`).
*>
fn uint StyleSelector.specificity(&self)
{
	uint s;
	foreach (&c : self.parts[:self.len])
	{
		if (c.has_id) s += 10000;
		s += 100 * ((uint)c.class_count + (uint)c.states.count());
		if (c.kind != ANY) s += 1 + (uint)c.kind.sub_kind_depth();
	}
	return s;
}

<* The subject compound. *>
fn StyleCompound* StyleSelector.subject(&self) => &self.parts[self.len - 1];

<* Does compound `c` match `node`, with `extra_classes` counting as its classes and in `states`? *>
fn bool StyleCompound.matches(&self, StyleNode* node, ClassName[] extra_classes, StyleStates states)
{
	if (self.kind == UI)
	{
		if (!node.is_ui) return false;
	}
	else if (!self.kind.matches(node.kind) && !(self.kind == MENU_BAR && node.menu_bar))
	{
		return false;
	}
	if (self.has_id && node.id != self.id) return false;
	if (!self.states.subset_of(states)) return false;
	foreach (cls : self.classes[:self.class_count])
	{
		if (!class_in(cls, node.classes) && !class_in(cls, extra_classes)) return false;
	}
	return true;
}

fn bool class_in(String cls, ClassName[] list) @private
{
	foreach (c : list) if (c == cls) return true;
	return false;
}

<*
 Does the selector match `subject` (in `states`, with the scope classes `extra_classes`) whose enclosing `Ui`s
 are `ancestors`, nearest first?
*>
fn bool StyleSelector.matches(&self, StyleNode* subject, ClassName[] extra_classes, StyleStates states, StyleNode[] ancestors)
{
	if (self.len == 0) return false;
	StyleCompound* last = self.subject();
	if (!last.matches(subject, extra_classes, states)) return false;
	return self.match_ancestors((int)self.len - 2, ancestors, 0, last.combinator);
}

<* Match parts `0..=part` against `ancestors[from..]`, where `comb` relates `parts[part]` to the part after it. *>
fn bool StyleSelector.match_ancestors(&self, int part, StyleNode[] ancestors, usz from, StyleCombinator comb) @private
{
	if (part < 0) return true;
	StyleCompound* c = &self.parts[part];
	if (comb == CHILD)
	{
		if (from >= ancestors.len) return false;
		if (!c.matches(&ancestors[from], {}, {})) return false;
		return self.match_ancestors(part - 1, ancestors, from + 1, c.combinator);
	}
	for (usz i = from; i < ancestors.len; i++)
	{
		if (c.matches(&ancestors[i], {}, {}) && self.match_ancestors(part - 1, ancestors, i + 1, c.combinator)) return true;
	}
	return false;
}

<* Write the selector as text (`window .toolbar > button.primary:hover`). *>
fn void StyleSelector.write(&self, DString* out)
{
	foreach (i, &c : self.parts[:self.len])
	{
		if (i > 0) out.append(c.combinator == CHILD ? " > " : " ");
		bool found_any = false;
		if (c.kind != ANY)
		{
			out.append(c.kind.css);
			found_any = true;
		}
		if (c.has_id)
		{
			out.append_char('#');
			out.append(c.id_name);
			found_any = true;
		}
		foreach (cls : c.classes[:c.class_count])
		{
			out.append_char('.');
			out.append(cls);
			found_any = true;
		}
		foreach (b, name : STYLE_STATE_NAMES)
		{
			if (((char)c.states >> b) & 1)
			{
				out.append_char(':');
				out.append(name);
				found_any = true;
			}
		}
		if (!found_any) out.append_char('*');
	}
}

// ---------------------------------------------------------------------------
// Visuals settings (the `@visuals { ... }` block)

<* A `Visuals` field a theme can set, and how its value is written: 0 color, 1 stroke (`width color`), 2 number, 3 bool. *>
enum VisualsField : char (String css, char value_type, bool per_state)
{
	PANEL_FILL { "panel-fill", 0, false },
	WINDOW_FILL { "window-fill", 0, false },
	WINDOW_STROKE { "window-stroke", 1, false },
	WINDOW_RADIUS { "window-radius", 2, false },
	MENU_RADIUS { "menu-radius", 2, false },
	EXTREME_BG { "extreme-bg", 0, false },
	FAINT_BG { "faint-bg", 0, false },
	CODE_BG { "code-bg", 0, false },
	TEXT_COLOR { "text-color", 0, false },
	HYPERLINK { "hyperlink-color", 0, false },
	SELECTION_BG { "selection-bg", 0, false },
	SELECTION_STROKE { "selection-stroke", 1, false },
	WARN { "warn-color", 0, false },
	ERROR { "error-color", 0, false },
	BUTTON_FRAME { "button-frame", 3, false },
	STRIPED { "striped", 3, false },
	BG_FILL { "bg-fill", 0, true },
	WEAK_BG_FILL { "weak-bg-fill", 0, true },
	BG_STROKE { "bg-stroke", 1, true },
	FG_STROKE { "fg-stroke", 1, true },
	RADIUS { "radius", 2, true },
	EXPANSION { "expansion", 2, true },
}

<* The widget states of `Widgets`, as prefixes of the per-state `@visuals` keys (`hovered-bg-fill`). *>
const String[5] VISUALS_STATE_NAMES = { "noninteractive", "inactive", "hovered", "active", "open" };

<* One `@visuals` declaration. *>
struct VisualsSetting
{
	VisualsField field;
	char state;          // index into VISUALS_STATE_NAMES, for per-state fields
	Color32 color;
	Stroke stroke;
	float value;
	bool flag;
}

<* The `WidgetVisuals` of `Widgets` for state index `state`. *>
fn WidgetVisuals* Widgets.by_state_index(&self, char state) @private
{
	switch (state)
	{
		case 0: return &self.noninteractive;
		case 1: return &self.inactive;
		case 2: return &self.hovered;
		case 3: return &self.active;
		default: return &self.open;
	}
}

<* Apply this setting to `v`. *>
fn void VisualsSetting.apply(&self, Visuals* v)
{
	WidgetVisuals* w = v.widgets.by_state_index(self.state);
	char r = (char)math::clamp(math::round(self.value), 0.0f, 255.0f);
	switch (self.field)
	{
		case PANEL_FILL: v.panel_fill = self.color;
		case WINDOW_FILL: v.window_fill = self.color;
		case WINDOW_STROKE: v.window_stroke = self.stroke;
		case WINDOW_RADIUS: v.window_corner_radius = corner_radius::same(r);
		case MENU_RADIUS: v.menu_corner_radius = corner_radius::same(r);
		case EXTREME_BG: v.extreme_bg_color = self.color;
		case FAINT_BG: v.faint_bg_color = self.color;
		case CODE_BG: v.code_bg_color = self.color;
		case TEXT_COLOR:
			v.has_override_text_color = true;
			v.override_text_color = self.color;
		case HYPERLINK: v.hyperlink_color = self.color;
		case SELECTION_BG: v.selection.bg_fill = self.color;
		case SELECTION_STROKE: v.selection.stroke = self.stroke;
		case WARN: v.warn_fg_color = self.color;
		case ERROR: v.error_fg_color = self.color;
		case BUTTON_FRAME: v.button_frame = self.flag;
		case STRIPED: v.striped = self.flag;
		case BG_FILL: w.bg_fill = self.color;
		case WEAK_BG_FILL: w.weak_bg_fill = self.color;
		case BG_STROKE: w.bg_stroke = self.stroke;
		case FG_STROKE: w.fg_stroke = self.stroke;
		case RADIUS: w.corner_radius = corner_radius::same(r);
		case EXPANSION: w.expansion = self.value;
	}
}

// ---------------------------------------------------------------------------
// Rules and the sheet

<* One rule: a selector and the properties it declares. *>
struct StyleRule
{
	StyleSelector selector;
	StyleProps props;
	uint specificity;   // see `StyleSelector.specificity`
	uint order;         // source order
	bool has_inherited; // declares an inherited property (consulted for ancestors)
}

<* A `$name: value;` variable, kept to write the sheet back out. *>
struct StyleVar
{
	String name;   // without the `$`
	String value;  // the raw value text
}

<*
 A stylesheet: rules, variables, an optional name, base theme and `@visuals` overrides.

 Parse one from text with `style_sheet::parse`, or start empty with `style_sheet::new` and add rules with
 `add_rules` / `add_rule`. The sheet owns its rules and strings (allocated with `allocator`); release them with
 `free`. Install it with `Context.set_style_sheet` (or `Context.use_theme`, which also applies its visuals); it
 must outlive its installation.
*>
struct StyleSheet
{
	Allocator allocator;
	List{StyleRule} rules;            // sorted by (specificity, order)
	List{String} strings;             // owned copies of class names, ids, uris, families
	List{StyleVar} vars;
	List{VisualsSetting} visuals_settings;
	String name;                      // `@theme "name"` (owned; "" if none)
	bool has_base;                    // is `base` set (`@base dark|light`)
	Theme base;
	bool uses_ids;                    // does any selector use an id (then ids are part of the cache key)
	uint generation;                  // bumped on every change; invalidates resolution caches
	uint next_order;
}

<* Set up an empty sheet whose data is allocated with `allocator`. *>
fn void StyleSheet.init(&self, Allocator allocator)
{
	*self = { .allocator = allocator, .name = "", .generation = 1 };
	self.rules.init(allocator);
	self.strings.init(allocator);
	self.vars.init(allocator);
	self.visuals_settings.init(allocator);
}

<* Release everything the sheet owns. *>
fn void StyleSheet.free(&self)
{
	if (!self.allocator.ptr) return;
	foreach (s : self.strings) s.free(self.allocator);
	self.strings.free();
	foreach (v : self.vars)
	{
		v.name.free(self.allocator);
		v.value.free(self.allocator);
	}
	self.vars.free();
	self.rules.free();
	self.visuals_settings.free();
	if (self.name.len) self.name.free(self.allocator);
	self.name = "";
}

<* Remove every rule, variable and setting (the sheet stays usable). *>
fn void StyleSheet.clear(&self)
{
	Allocator a = self.allocator;
	uint gen = self.generation;
	self.free();
	self.init(a);
	self.generation = gen + 1;
}

<* An owned copy of `s` that lives as long as the sheet. *>
fn String StyleSheet.intern(&self, String s)
{
	foreach (e : self.strings) if (e == s) return e;
	String c = s.copy(self.allocator);
	self.strings.push(c);
	return c;
}

<* Add a rule (the selector's strings must already be interned, e.g. from the parser). *>
fn void StyleSheet.push_rule(&self, StyleSelector selector, StyleProps props)
{
	StyleRule r = {
		.selector = selector,
		.props = props,
		.specificity = selector.specificity(),
		.order = self.next_order++,
		.has_inherited = (props.set & inherited_prop_mask()) != 0,
	};
	if (selector.len > 0)
	{
		foreach (&c : selector.parts[:selector.len]) if (c.has_id) self.uses_ids = true;
	}
	// Insert keeping the list sorted by (specificity, order): after every rule of lower or equal specificity.
	sz i = self.rules.len();
	while (i > 0 && self.rules[i - 1].specificity > r.specificity) i--;
	self.rules.insert_at(i, r);
	self.generation++;
}

<* The value of variable `name` (without `$`). @return? STYLE_UNKNOWN_VARIABLE *>
fn String? StyleSheet.get_var(&self, String name)
{
	foreach (v : self.vars) if (v.name == name) return v.value;
	return STYLE_UNKNOWN_VARIABLE~;
}

<* Set variable `name` (affects rules parsed afterwards). *>
fn void StyleSheet.set_var(&self, String name, String value)
{
	foreach (&v : self.vars)
	{
		if (v.name == name)
		{
			v.value.free(self.allocator);
			v.value = value.copy(self.allocator);
			return;
		}
	}
	self.vars.push({ name.copy(self.allocator), value.copy(self.allocator) });
}

<* Set the theme name (`@theme`). *>
fn void StyleSheet.set_name(&self, String name)
{
	if (self.name.len) self.name.free(self.allocator);
	self.name = name.len ? name.copy(self.allocator) : "";
}

<* The visuals of this theme: its base theme's (or `fallback`'s dark mode's) default visuals with its `@visuals` settings applied. *>
fn Visuals StyleSheet.visuals(&self, bool fallback_dark = true)
{
	Visuals v = self.has_base ? self.base.default_visuals() : (fallback_dark ? visuals::dark() : visuals::light());
	foreach (&s : self.visuals_settings) s.apply(&v);
	return v;
}

<* Does the sheet change egui's `Visuals` (a base theme or `@visuals` settings)? *>
fn bool StyleSheet.has_visuals(&self) => self.has_base || self.visuals_settings.len() > 0;

<* Number of rules. *>
fn sz StyleSheet.rule_count(&self) => self.rules.len();

<* Constructors of `StyleSheet`. *>
module egui::style_sheet;
import egui, emath, ecolor, epaint, std::io;

<* An empty sheet allocated with `allocator`. *>
fn StyleSheet new(Allocator allocator)
{
	StyleSheet s;
	s.init(allocator);
	return s;
}

<*
 Parse a sheet from CSS-like `text` (see the README's "Styling framework" for the format). On failure the fault
 says what went wrong and `error` (if given) where: line, column and a message.

 @return? egui::STYLE_SYNTAX_ERROR, egui::STYLE_UNKNOWN_PROPERTY, egui::STYLE_BAD_VALUE, egui::STYLE_UNKNOWN_SELECTOR, egui::STYLE_UNKNOWN_VARIABLE, egui::STYLE_TOO_MANY
*>
fn StyleSheet? parse(Allocator allocator, String text, StyleParseError* error = null)
{
	StyleSheet s = new(allocator);
	if (catch f = s.add_rules(text, error))
	{
		s.free();
		return f~;
	}
	return s;
}

<*
 Load and parse a sheet from the file at `path`.
 @return? io::FILE_NOT_FOUND, egui::STYLE_SYNTAX_ERROR, egui::STYLE_UNKNOWN_PROPERTY, egui::STYLE_BAD_VALUE, egui::STYLE_UNKNOWN_SELECTOR, egui::STYLE_UNKNOWN_VARIABLE, egui::STYLE_TOO_MANY
*>
fn StyleSheet? load_file(Allocator allocator, String path, StyleParseError* error = null)
{
	char[] data = file::load(allocator, path)!;
	defer free(allocator, data.ptr);
	return parse(allocator, (String)data, error);
}

<* Free with a given allocator (helper for `load_file`). *>
fn void free(Allocator allocator, void* p) @private => alloc::free(allocator, p);
