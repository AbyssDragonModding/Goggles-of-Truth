<*
 The widget styling framework: named themes, built-in themes and hot reload (a C3 extension).

 A `ThemeLibrary` holds named stylesheets (built-in, parsed from text, or loaded from files) and switches the
 Context between them at run time (`select`). Themes loaded from files are reloaded when the file changes
 (`poll_reload`); a reload that fails to parse keeps the previous version and records the error.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list, std::io, std::time;

<* egui's own light theme as a stylesheet (only the base visuals). *>
const String THEME_LIGHT = `@theme "Light";
@base light;
`;

<* egui's own dark theme as a stylesheet (only the base visuals). *>
const String THEME_DARK = `@theme "Dark";
@base dark;
`;

<* A showcase dark theme: gradients, glows, inset shadows, focus rings and transitions. *>
const String THEME_AURORA = `@theme "Aurora";
@base dark;
$accent: #8b5cf6;
$accent2: #22d3ee;
@visuals {
	panel-fill: #111327;
	window-fill: #171a33;
	extreme-bg: #0b0c18;
	faint-bg: #1a1d38;
	selection-bg: #5b3fd1;
	selection-stroke: 1 #e9e4ff;
	hyperlink-color: $accent2;
	inactive-bg-fill: #262a4d;
	inactive-weak-bg-fill: #22264a;
	hovered-bg-fill: #30366a;
	hovered-weak-bg-fill: #30366a;
	active-bg-fill: #3d4386;
	active-weak-bg-fill: #3d4386;
	noninteractive-fg-stroke: 1 #c9cbe8;
	inactive-fg-stroke: 1 #c9cbe8;
	hovered-fg-stroke: 1.5 #ffffff;
	active-fg-stroke: 2 #ffffff;
}
button, selectable, combo_box {
	background: linear-gradient(180deg, #2c3160, #22264a);
	border: 1 #3a4080;
	border-radius: 8;
	transition: 160ms ease-out;
}
button { padding: 4 12; }
button:hover, combo_box:hover, selectable:hover {
	background: linear-gradient(180deg, #3a4185, #2b3062);
	border-color: $accent;
	box-shadow: 0 0 10 0 rgba(139, 92, 246, 0.45);
}
button:active { background: linear-gradient(180deg, #1f2347, #2c3160); box-shadow: inset 0 2 4 0 rgba(0, 0, 0, 0.5); }
button.primary { background: linear-gradient(90deg, $accent, $accent2); color: #ffffff; border: 0 transparent; font-weight: bold; }
button.primary:hover { box-shadow: 0 4 14 0 rgba(34, 211, 238, 0.5); }
button.danger, .danger button { background: linear-gradient(180deg, #ef4444, #b91c1c); color: #ffffff; border: 1 #fca5a5; }
selectable { background: transparent; border: 0 transparent; }
selectable:selected { background: linear-gradient(90deg, #5b3fd1, #2563eb); color: #ffffff; }
checkbox, radio { accent-color: $accent2; transition: 120ms ease-out; }
toggle { background: #262a4d; accent-color: #ffffff; transition: 200ms ease-in-out; }
toggle:selected { background: linear-gradient(90deg, $accent, $accent2); }
slider { accent-color: $accent2; }
text_edit { background: #0b0c18; border: 1 #2c3160; border-radius: 6; transition: 150ms ease; }
text_edit:focus { border-color: $accent2; outline: 2 rgba(34, 211, 238, 0.35); outline-offset: 1; }
progress_bar { accent-color: $accent; }
window {
	background: radial-gradient(at 20% 0%, #262b5e, #14162c);
	border: 1 #3a4080;
	border-radius: 14;
	box-shadow: 0 12 32 0 rgba(0, 0, 0, 0.6), 0 0 0 1 rgba(139, 92, 246, 0.25);
}
menu, popup { background: #171a33; border: 1 #3a4080; border-radius: 10; box-shadow: 0 8 20 0 rgba(0, 0, 0, 0.55); }
tooltip { background: #22264a; border-radius: 6; color: #e9e4ff; }
separator { border-top-color: #2c3160; }
scroll_bar { accent-color: #5b5fa0; }
hyperlink { color: $accent2; }
`;

<* A showcase light theme: warm colors, soft shadows, rounded pills. *>
const String THEME_SUNSET = `@theme "Sunset";
@base light;
$accent: #f97316;
$accent2: #ec4899;
@visuals {
	panel-fill: #fff7ed;
	window-fill: #fffaf3;
	faint-bg: #ffedd5;
	extreme-bg: #ffffff;
	selection-bg: #fdba74;
	hyperlink-color: #c2410c;
	inactive-bg-fill: #fde4cc;
	inactive-weak-bg-fill: #fde4cc;
	hovered-bg-fill: #fed7aa;
	hovered-weak-bg-fill: #fed7aa;
	active-bg-fill: #fdba74;
	active-weak-bg-fill: #fdba74;
	noninteractive-fg-stroke: 1 #431407;
	inactive-fg-stroke: 1 #431407;
}
button, selectable, combo_box {
	border-radius: 14;
	border: 1 #fdba74;
	background: #ffffff;
	box-shadow: 0 1 3 0 rgba(124, 45, 18, 0.15);
	transition: 200ms ease;
}
button { padding: 4 14; }
button:hover, combo_box:hover { background: linear-gradient(180deg, #ffffff, #ffedd5); box-shadow: 0 3 10 0 rgba(124, 45, 18, 0.25); }
button:active { background: #fed7aa; box-shadow: inset 0 1 3 0 rgba(124, 45, 18, 0.3); }
button.primary { background: linear-gradient(135deg, $accent, $accent2); color: #ffffff; border: 0 transparent; }
button.danger, .danger button { background: #dc2626; color: #ffffff; border: 1 #991b1b; }
selectable { box-shadow: none; border: 0 transparent; background: transparent; }
selectable:selected { background: #fdba74; }
checkbox, radio, slider, progress_bar { accent-color: $accent; }
toggle { transition: 200ms ease-in-out; }
toggle:selected { background: linear-gradient(90deg, $accent, $accent2); accent-color: #ffffff; }
text_edit { background: #ffffff; border: 1 #fdba74; border-radius: 8; }
text_edit:focus { outline: 2 rgba(249, 115, 22, 0.4); border-color: $accent; }
window { background: linear-gradient(180deg, #fffaf3, #ffedd5); border: 1 #fdba74; border-radius: 16; box-shadow: 0 10 30 0 rgba(124, 45, 18, 0.25); }
menu, popup { background: #fffaf3; border-radius: 10; border: 1 #fdba74; }
label { color: #431407; }
`;

<* The built-in themes, in the order `ThemeLibrary.add_builtin` adds them. *>
const String[4] BUILTIN_THEMES = { THEME_LIGHT, THEME_DARK, THEME_AURORA, THEME_SUNSET };

<* One theme of a library. *>
struct StyleThemeEntry
{
	StyleSheet* sheet;   // heap allocated with the library's allocator
	String path;         // owned; "" when not loaded from a file
	Time mtime;          // modification time of `path` when loaded
}

<* Named themes, switchable at run time, with hot reload of the ones loaded from files. *>
struct ThemeLibrary
{
	Allocator allocator;
	List{StyleThemeEntry} entries;
	sz current;                  // index of the selected theme, -1 for none
	bool has_error;              // did the last load or reload fail (see `last_error`)
	StyleParseError last_error;
	double next_poll;            // input time of the next file check
}

<* Set up an empty library allocated with `allocator`. *>
fn void ThemeLibrary.init(&self, Allocator allocator)
{
	*self = { .allocator = allocator, .current = -1 };
	self.entries.init(allocator);
}

<* Release every theme. Uninstall a selected theme from its Context first (`ctx.set_style_sheet(null)`). *>
fn void ThemeLibrary.free(&self)
{
	foreach (&e : self.entries)
	{
		e.sheet.free();
		alloc::free(self.allocator, e.sheet);
		if (e.path.len) e.path.free(self.allocator);
	}
	self.entries.free();
	self.current = -1;
}

<* Number of themes. *>
fn sz ThemeLibrary.len(&self) => self.entries.len();
<* The stylesheet of theme `i`. *>
fn StyleSheet* ThemeLibrary.get(&self, sz i) => self.entries[i].sheet;
<* The name of theme `i` (its `@theme`, or the file name). *>
fn String ThemeLibrary.name(&self, sz i) => self.entries[i].sheet.name;
<* The selected theme's stylesheet, or null. *>
fn StyleSheet* ThemeLibrary.selected(&self) => self.current >= 0 ? self.entries[self.current].sheet : null;

<* The index of the theme named `name`. @return? NOT_FOUND *>
fn sz? ThemeLibrary.find(&self, String name)
{
	foreach (i, &e : self.entries) if (e.sheet.name == name) return (sz)i;
	return NOT_FOUND~;
}

<* Add a parsed sheet; a theme with the same name is replaced. *>
fn sz ThemeLibrary.add_sheet(&self, StyleSheet sheet, String fallback_name, String path, Time mtime) @private
{
	if (!sheet.name.len) sheet.set_name(fallback_name);
	if (try i = self.find(sheet.name))
	{
		StyleThemeEntry* e = &self.entries[i];
		sheet.generation += e.sheet.generation + 1; // never reuse a generation the engine cached
		e.sheet.free();
		*e.sheet = sheet;
		if (e.path.len) e.path.free(self.allocator);
		e.path = path.len ? path.copy(self.allocator) : "";
		e.mtime = mtime;
		return i;
	}
	StyleSheet* p = alloc::new(self.allocator, StyleSheet);
	*p = sheet;
	self.entries.push({ p, path.len ? path.copy(self.allocator) : "", mtime });
	return self.entries.len() - 1;
}

<*
 Parse `text` and add it as a theme named by its `@theme` (else `fallback_name`); returns its index.
 @return? STYLE_SYNTAX_ERROR, STYLE_UNKNOWN_PROPERTY, STYLE_BAD_VALUE, STYLE_UNKNOWN_SELECTOR, STYLE_UNKNOWN_VARIABLE, STYLE_TOO_MANY
*>
fn sz? ThemeLibrary.add_text(&self, String text, String fallback_name = "Untitled", StyleParseError* error = null)
{
	StyleParseError err;
	StyleSheet? s = style_sheet::parse(self.allocator, text, &err);
	if (catch f = s)
	{
		self.has_error = true;
		self.last_error = err;
		if (error) *error = err;
		return f~;
	}
	return self.add_sheet(s, fallback_name, "", (Time)0);
}

<* Add the built-in themes: Light, Dark (egui's own), Aurora and Sunset (showcases). *>
fn void ThemeLibrary.add_builtin(&self)
{
	foreach (t : BUILTIN_THEMES) (void)self.add_text(t);
}

<*
 Load a theme from the file at `path` (watched by `poll_reload`); returns its index.
 @return? io::FILE_NOT_FOUND, STYLE_SYNTAX_ERROR, STYLE_UNKNOWN_PROPERTY, STYLE_BAD_VALUE, STYLE_UNKNOWN_SELECTOR, STYLE_UNKNOWN_VARIABLE, STYLE_TOO_MANY
*>
fn sz? ThemeLibrary.add_file(&self, String path, StyleParseError* error = null)
{
	Time mtime = file::last_modified(path) ?? (Time)0;
	StyleParseError err;
	StyleSheet? s = style_sheet::load_file(self.allocator, path, &err);
	if (catch f = s)
	{
		self.has_error = true;
		self.last_error = err;
		if (error) *error = err;
		return f~;
	}
	return self.add_sheet(s, path, path, mtime);
}

<* Switch `ctx` to theme `i` (its visuals and its stylesheet); -1 turns the stylesheet off. *>
fn void ThemeLibrary.select(&self, Context* ctx, sz i)
{
	self.current = i;
	ctx.use_theme(i >= 0 ? self.entries[i].sheet : null);
}

<* Switch `ctx` to the theme named `name`. @return? NOT_FOUND *>
fn void? ThemeLibrary.select_name(&self, Context* ctx, String name)
{
	self.select(ctx, self.find(name)!);
}

<*
 Reload the themes whose file changed since they were loaded (checked at most every `interval` seconds of
 input time; a repaint is requested so the check keeps running). Returns true if any theme was reloaded; a
 selected theme is re-applied. A file that fails to parse keeps the old theme and sets `has_error` /
 `last_error`.
*>
fn bool ThemeLibrary.poll_reload(&self, Context* ctx, double interval = 0.5)
{
	double now = ctx.input_.time;
	ctx.request_repaint_after((float)interval);
	if (now < self.next_poll) return false;
	self.next_poll = now + interval;
	bool reloaded = false;
	foreach (i, &e : self.entries)
	{
		if (!e.path.len) continue;
		Time? m = file::last_modified(e.path);
		if (catch m) continue;
		if (m == e.mtime) continue;
		e.mtime = m;
		StyleParseError err;
		StyleSheet? s = style_sheet::load_file(self.allocator, e.path, &err);
		if (catch s)
		{
			self.has_error = true;
			self.last_error = err;
			continue;
		}
		self.has_error = false;
		@pool()
		{
			String path = e.path.copy(tmem);
			(void)self.add_sheet(s, path, path, m);
		};
		if ((sz)i == self.current) ctx.use_theme(self.entries[i].sheet);
		reloaded = true;
	}
	return reloaded;
}
