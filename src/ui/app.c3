// The randomizer window, built with Raven from src/ui/main.xml and its pages (src/ui/pages, put together by
// src/ui/layout.c3). Translated from Zig src/ui/App.zig (release 0.8.9).
//
// The window finds the named widgets of the XML layout, fills them in and binds its actions (OnClicked / OnChanged /
// OnActivated names). Scanning the game and generating a seed run on a worker thread; the worker posts its log lines
// and results to a queue that a 0.1 s timer drains on the UI thread (Raven belongs to the thread that started it).
//
// ELM architecture (AGENTS.md section 4), as far as the Zig window had it:
//   Model    the `App` struct: the settings (`st`, `excluded`, `restrictions`, `start_counts`), the paths, the scanned
//            game, the worker's queue; each tab keeps its own model (src/ui/*_tab.c3)
//   Update   the action handlers (`on_*`) and `poll` (the worker's messages): each changes the model, then shows it
//   View     `show_setting`, `fill_*`, `view_bottom_frame`, `verify_game`'s labels: the model put into the XML's widgets
//   Pages    every widget is declared in the XML (main.xml, pages/*.xml, widgets.xml); only the error box and the
//            Auto Detect box are made from their own XML when they open
// The parts that decide what is shown (texts, counts, which preset matches, which setting is greyed out) are plain
// functions without Raven, so test/ui/app_test.c3 runs them without a window.
//
// Differences from Zig (none a player sees; each is said again where it happens):
//   - Owned texts are Strings from the window's allocator; Zig's nulls are null Strings, INVALID_ID widgets or
//     optionals.
//   - A Raven text that can't be shown (Zig: out of memory for its zero-terminated copy) can't happen: C3's allocators
//     stop the program instead.
//   - The worker's own scratch memory (tmem) replaces Zig's fixed 512-byte line buffer (`fmtWorker`), so a long line
//     is no longer cut at 512 bytes.
//   - custom_presets.toml's save failure comes back as Zig's error name ("AccessDenied"); it is turned back into the
//     fs fault here (Zig: errorFromName); user_settings.toml's save gives the fs fault itself.
//   - The window frees the Cosmetics tab too when it closes (Zig never did), and the tabs save before the window's
//     lists are cleared (Zig cleared them first, so a save from a tab would have lost them).
module goggles::ui::app;
import raven;
import goggles::ui::layout, goggles::ui::themes, goggles::ui::search_picker, goggles::ui::tab_bar, goggles::ui::segment_button;
import goggles::ui::error_box, goggles::ui::auto_detect_box, goggles::ui::seed_list;
import goggles::ui::checklist_tab, goggles::ui::cosmetics_tab, goggles::ui::mod_manager_tab, goggles::ui::test_seeds_tab;
// the Archipelago tab: the window's Debug and Release builds (layout::ARCHIPELAGO_TAB; the module is empty in every other build)
import goggles::ui::archipelago_tab;
import goggles::ui::ui_script;
import goggles::core::error_context, goggles::core::error_log, goggles::core::fs, goggles::core::progress;
import goggles::core::rng, goggles::core::seedinfo;
import goggles::settings::settings, goggles::settings::table, goggles::settings::startinventory;
import goggles::settings::randomize, goggles::settings::usersettings, goggles::settings::custompresets;
import goggles::settings::cosmetics;
import goggles::platform::env, goggles::platform::host, goggles::platform::saves, goggles::platform::longshot;
import goggles::platform::modsfolders, goggles::platform::updater, goggles::platform::recycle_bin;
import goggles::platform::launcher;
import goggles::game::gamecheck, goggles::game::gamefiles, goggles::game::world, goggles::game::itemicons, goggles::game::mapimages;
import goggles::generator::generator, goggles::generator::hints, goggles::generator::teststart, goggles::generator::fill;
import goggles::generator::testseed;
import goggles::logic::progressive;
import goggles::version;
import std::collections::list, std::collections::map, std::core::string, std::thread, std::sort, std::math;
import std::os::process;

<* Raven could not start, or the layout could not be loaded (`failure_message` says why). Zig: AppError.WindowFailed. *>
excuse WINDOW_FAILED;
<* custom_presets.toml or user_settings.toml couldn't be saved for a reason fs has no fault for (Zig: SaveFailed). *>
excuse SAVE_FAILED;
<* no saved preset is chosen in the Seed preset list (Zig: null) *>
excuse NO_CUSTOM_PRESET;
<* the chosen action is not a Randomize button's *>
excuse NOT_A_RANDOMIZE_ACTION;
<* Zig: error.UnsupportedVersion / error.GenerationFailed for the error box (error.FileNotFound is gamefiles::FILE_NOT_FOUND) *>
excuse UNSUPPORTED_VERSION, GENERATION_FAILED;

const int MAX_LOG_LINES = 400;

// ------------------------------------------------------------------------------------- settings greyed out

<*
 A setting only used while `other` is `value` (or `also`): its control is greyed out otherwise. A null `also`: none.
 Zig: Dependent.
*>
struct Dependent
{
	SettingKey key;
	SettingKey other;
	String value;
	String also;
}

const Dependent[*] DEPENDENTS = {
	// Rainbow Bridge Random may roll Medallions or Gold Skulltula Tokens, so their counts stay usable
	{ .key = BRIDGE_MEDALLIONS, .other = RAINBOW_BRIDGE, .value = "medallions", .also = "random" },
	{ .key = BRIDGE_MEDALLIONS_RANDOM, .other = RAINBOW_BRIDGE, .value = "medallions", .also = "random" },
	{ .key = BRIDGE_TOKENS, .other = RAINBOW_BRIDGE, .value = "tokens", .also = "random" },
	{ .key = BRIDGE_TOKENS_RANDOM, .other = RAINBOW_BRIDGE, .value = "tokens", .also = "random" },
	{ .key = KEY_RING_FOREST, .other = KEY_RINGS, .value = "choose" },
	{ .key = KEY_RING_FIRE, .other = KEY_RINGS, .value = "choose" },
	{ .key = KEY_RING_WATER, .other = KEY_RINGS, .value = "choose" },
	{ .key = KEY_RING_SHADOW, .other = KEY_RINGS, .value = "choose" },
	{ .key = KEY_RING_SPIRIT, .other = KEY_RINGS, .value = "choose" },
	{ .key = KEY_RING_WELL, .other = KEY_RINGS, .value = "choose" },
	{ .key = KEY_RING_GTG, .other = KEY_RINGS, .value = "choose" },
	{ .key = KEY_RING_GANON, .other = KEY_RINGS, .value = "choose" },
	// a switch: used only while the other switch is on (its value is ignored)
	{ .key = RANDOMIZE_ENEMY_SIZE, .other = RANDOMIZE_ENEMIES, .value = "on" },
	{ .key = ICE_TRAPS_PERCENT_FEWEST, .other = ICE_TRAPS, .value = "custom" },
	{ .key = ICE_TRAPS_PERCENT_MOST, .other = ICE_TRAPS, .value = "custom" },
};

<* Is `dependent`'s control usable with settings `st`? A switch depends on the other switch being on; a choice on its chosen option. *>
fn bool dependent_is_enabled(Settings* st, Dependent dependent)
{
	if (settings::spec(dependent.other).kind == BOOLEAN) return st.flag(dependent.other);
	bool also = dependent.also.ptr != null && st.is(dependent.other, dependent.also);
	return st.is(dependent.other, dependent.value) || also;
}

// ------------------------------------------------------------------------------------------ the worker's queue

enum MessageKind : char
{
	LOG,
	LOCATIONS,
	LOCATION_AREAS,
	ITEMS,
	CATALOG,
	DONE,
	FAILED,
	IDLE,
}

<*
 A message from the worker. Its strings are owned by the queue's allocator. Zig: Message.
   LOG: `text`. LOCATIONS: `list` the location names. LOCATION_AREAS: `list` name, hint area key, object hashes,
   logic rule, name... (location_area_list). ITEMS: `list` the item names (Item Restrictions). CATALOG (Debug builds):
   `catalog`. DONE: `list` seed, mod root, settings string. FAILED: `error_context` (when `has_error_context`), its
   detail `text`, and the error box's `failure_title`.
*>
struct WorkerMessage
{
	MessageKind kind;
	String text;
	String[] list;
	CatalogBox* catalog;
	ErrorContext error_context;
	bool has_error_context;
	<* a constant (not owned) *>
	String failure_title;
}

<* The Test Seeds tab's catalog and the arena that holds it, on its way from the worker. Zig: CatalogBox. *>
struct CatalogBox
{
	alloc::Allocator allocator;
	DynamicArenaAllocator arena;
	Catalog catalog;
}

<* Frees the catalog's arena and the box itself. *>
fn void CatalogBox.free(&self)
{
	alloc::Allocator allocator = self.allocator;
	self.arena.free();
	alloc::free(allocator, self);
}

struct WorkerQueue
{
	alloc::Allocator allocator;
	Mutex lock;
	List{WorkerMessage} items;
}

fn void? WorkerQueue.init(&self, alloc::Allocator allocator)
{
	self.allocator = allocator;
	self.lock.init()!;
	self.items.init(allocator);
}

fn void WorkerQueue.free(&self)
{
	foreach (message : self.items) self.free_message(message);
	self.items.free();
	self.lock.destroy();
}

fn void WorkerQueue.push(&self, WorkerMessage message)
{
	self.lock.lock();
	defer self.lock.unlock();
	self.items.push(message);
}

fn void WorkerQueue.push_text(&self, MessageKind kind, String text)
{
	self.push({ .kind = kind, .text = text.copy(self.allocator) });
}

<*
 A failure on the worker: shown in the error box and written to the error log on the UI thread. `detail` is copied
 (the message's text); `failure_title` must be a constant.
*>
fn void WorkerQueue.push_failure(&self, String failure_title, ErrorContext context, String detail)
{
	self.push({
		.kind = FAILED,
		.text = detail.copy(self.allocator),
		.error_context = context,
		.has_error_context = true,
		.failure_title = failure_title,
	});
}

<* Moves every waiting message to the end of `out` (the caller frees them with free_message). *>
fn void WorkerQueue.take_all(&self, List{WorkerMessage}* out)
{
	self.lock.lock();
	defer self.lock.unlock();
	out.push_all(self.items.array_view());
	self.items.clear();
}

fn void WorkerQueue.free_message(&self, WorkerMessage message)
{
	message.text.free(self.allocator);
	foreach (&text : message.list) text.free(self.allocator);
	if (message.list.ptr) alloc::free(self.allocator, message.list.ptr);
	if (message.catalog) message.catalog.free();
}

<* The worker's Progress: every line goes to the queue. *>
fn void queue_line(void* context, String line) @local
{
	WorkerQueue* queue = context;
	queue.push_text(LOG, line);
}

// ------------------------------------------------------------------------------------------------- the state

<* A setting's status badge (a choice setting's badge follows its option). *>
struct SettingBadge
{
	bool present;
	Border border;
	Label label;
}

<* One bound action: the window and its handler, as Raven's user data. *>
struct ActionBinding @local
{
	App* app;
	ActionHandler handler;
}

alias ActionHandler = fn void(App* self, Widget sender, String action);

struct App
{
	alloc::Allocator allocator;
	ProgramEnvironment* environment;
	<* strings for Raven (zero-terminated), freed on every timer tick *>
	DynamicArenaAllocator frame;

	Window window;
	Widget root;
	TextInput romfs_in;
	TextInput out_in;
	TextInput longshot_in;
	TextInput emulator_in;
	TextInput emulator_game_in;
	TextInput seed_in;
	Label hash_lab;
	Label game_lab;
	Label excl_count;
	ListView excl_list;
	<* the location to exclude, and the location and item of a new Item Restrictions rule *>
	SearchPicker excl_picker;
	SearchPicker restrict_loc_picker;
	SearchPicker restrict_item_picker;
	ListView restrict_list;
	Label restrict_count;
	<* the Starting Inventory's item picker: picking an entry adds a copy *>
	SearchPicker start_item_picker;
	ListView start_chosen_list;
	Label start_count;
	TextInput sstr_in;
	ProgressBar progress_bar;
	ListView log;
	<* the Seed preset picker: "Custom", the built-in presets, then the saved ones *>
	SearchPicker preset_picker;
	<* the window's theme (General Settings; themes.c3), saved to user_settings.toml *>
	SearchPicker theme_picker;
	usz theme_index;
	<* the bottom frame's model: folded down to its header; saved to user_settings.toml. Changed only by update_bottom_frame. *>
	bool bottom_frame_collapsed;
	Widget bottom_frame_body;
	Button bottom_frame_toggle;
	<* the window's tabs and the Randomizer tab's (src/ui/tab_bar.c3) *>
	TabBar main_tabs;
	TabBar randomizer_tabs;
	<* the Debug tab's own tabs: Debug builds only (`has_debug_tabs`) *>
	TabBar debug_tabs;
	bool has_debug_tabs;
	<* the popup every SearchPicker of the window opens *>
	Popup search_popup;
	<* the location and item pickers' labels (zero-terminated copies of `locations` and `item_names`) *>
	DynamicArenaAllocator picker_arena;
	Label preset_lab;
	TextInput preset_name_in;
	Label saves_lab;
	<* the seeds and their saves, one row each with Play, Rebuild and Delete (src/ui/seed_list.c3) *>
	SeedList seed_list;
	<* the title bar's buttons, one control (src/ui/segment_button.c3); Generate Mod is off while a seed is made *>
	SegmentButton open_folder_button;
	SegmentButton launch_game_button;
	SegmentButton generate_button;
	<* per setting: its control (INVALID_ID for the lists) and its badge *>
	Widget[table::KEY_COUNT] controls;
	SettingBadge[table::KEY_COUNT] badges;
	BadgeStyle[layout::STATUS_COUNT] badge_styles;

	Settings st;
	<* the presets the player saved (custom_presets.toml); the drop-down lists them after the built-in ones *>
	CustomPresetList custom_presets;
	<* each saved preset's settings, read once when the drop-down is filled; their lists live in `custom_preset_arena` *>
	List{Settings} custom_preset_settings;
	DynamicArenaAllocator custom_preset_arena;
	<* the excluded location names (owned), in the order they were excluded *>
	List{String} excluded;
	<* Item Restrictions: "Location | Item" entries, in the order they were added (owned) *>
	List{String} restrictions;
	<* the item drop-down's names, index for index (owned; from the last scan) *>
	String[] item_names;
	<* the Test Seeds tab (Debug builds only: in release builds it is never made or used) *>
	TestSeedsTab test_tab;
	<* the Archipelago tab (Debug builds only: no such field in any other build) *>
	ArchipelagoTab archipelago_tab @feat(GOGGLES_ARCHIPELAGO);
	ChecklistTab checklist_tab;
	CosmeticsTab cosmetics_tab;
	ModManagerTab mod_manager_tab;
	<* Starting Inventory: copies per entry of settings/startinventory *>
	StartingInventoryCounts start_counts;
	<* the entry each row of the starting items list shows *>
	sz[startinventory::ENTRY_COUNT] start_chosen_rows;
	sz start_chosen_count;
	<* owned copies of the text fields' paths ("" = Launch Game finds it from the output folder) *>
	String game_path;
	String out_path;
	String longshot_path;
	String emulator_path;
	String emulator_game_path;
	String seed_text;
	String last_seed;

	<* true while the preset drop-down is set from code *>
	bool syncing;
	<* nothing is saved until the window is filled in *>
	bool loaded;
	bool save_warned;
	bool busy;
	<* the next seed job's end shows no "Mod created" box (a seed the Archipelago tab makes: the box is modal, and
	   while it is open the window's timer, which talks to the room, waits) *>
	bool next_seed_without_box;
	float phase;

	<* Auto Detect's model: the mods folders the last scan found, in `auto_detect_arena` *>
	DynamicArenaAllocator auto_detect_arena;
	FoundModsFolder[] auto_detect_found;

	<* the last game check, with the path and modification time it was made for *>
	DynamicArenaAllocator check_arena;
	GameCheck check;
	bool has_check;
	String check_key;
	int128 check_mtime;
	bool check_has_mtime;

	<* the scanned game (used and replaced only by the worker while `busy`; null: none) *>
	World* world;
	String world_path;
	<* all location names from the scan (owned) *>
	String[] locations;

	WorkerQueue queue;
	Thread worker;
	bool has_worker;

	List{ActionBinding*} action_bindings;
}

// ---------------------------------------------------------------------------------------------- helpers

<* `text` zero-terminated for Raven (valid until the next timer tick). *>
fn ZString App.z(&self, String text) => text.zstr_copy(&self.frame);

<* A formatted text, zero-terminated for Raven (valid until the next timer tick). Zig: fmtZ. *>
fn ZString App.fmt_z(&self, String format, args...) @format(1)
{
	DString text;
	text.init(&self.frame, format.len + 16);
	text.appendf(format, ...args);
	return text.zstr_view();
}

<* The frame arena (strings for Raven, valid until the next timer tick). *>
fn alloc::Allocator App.frame_allocator(&self) => &self.frame;

<* The window's settings as a settings string, allocated with `allocator`. *>
fn String App.settings_string(&self, alloc::Allocator allocator)
{
	Settings current = self.current_settings(allocator);
	return settings::to_string(allocator, &current);
}

<* Replaces an owned string. *>
fn void App.set_owned(&self, String* slot, String text)
{
	String copy = text.copy(self.allocator);
	slot.free(self.allocator);
	*slot = copy;
}

<* Adds a line to the log list (the oldest go once there are too many). *>
fn void App.write(&self, String line)
{
	self.log.add_item(self.z(line));
	CInt count = self.log.get_item_count();
	if (count > MAX_LOG_LINES)
	{
		self.log.remove_item(0);
		count -= 1;
	}
	self.log.scroll_to_item(count - 1);
}

fn void App.write_fmt(&self, String format, args...) @format(1)
{
	self.write(self.fmt_z(format, ...args).str_view());
}

fn void App.message_box(&self, String title, String text)
{
	raven::message_box(self.window, self.z(title), self.z(text), MessageButtons.OK);
}

<*
 An error the player should see: written to the error log (core/error_log), then shown in the error box
 (ui/error_box) under `title` (what was being done). Every error the window catches goes through here or `log_error`.
*>
fn void App.report_error(&self, String title, ErrorContext context)
{
	LogOutcome log_outcome = self.write_error_log(context);
	alloc::Allocator frame_memory = &self.frame;
	ErrorBoxView view = error_box::error_box_view(frame_memory, title, context, log_outcome);
	error_box::show(frame_memory, self.window, view);
}

<* An error only written down (the error log; the window's log list or a tab says it too). *>
fn void App.log_error(&self, ErrorContext context)
{
	self.write_error_log(context);
}

<* Adds `context` to logs/goggles_error_log.txt next to the program. Best-effort: the box says when it couldn't. *>
fn LogOutcome App.write_error_log(&self, ErrorContext context)
{
	alloc::Allocator frame_memory = &self.frame;
	if (!error_log::append_entry(frame_memory, self.environment.app_dir, context)) return error_box::LOG_NOT_WRITTEN;
	return error_box::log_written(error_log::log_file_path(frame_memory, self.environment.app_dir));
}

fn void on_error_box_ok(App* self, Widget sender, String action) @local
{
	error_box::on_ok(sender);
}

fn void on_error_box_copy(App* self, Widget sender, String action) @local
{
	if (error_box::on_copy_details(&self.frame, sender)) self.write("Error details copied to clipboard.");
}

<* A SearchPicker of widgets.xml: its field is `base`, the text in it `base`_label. *>
fn void? init_search_picker(SearchPicker* picker, alloc::Allocator allocator, Widget root, String base, ZString placeholder) @local => @pool()
{
	Widget face = find_widget(root, base.zstr_tcopy())!;
	Label label = (Label)find(root, string::tformat_zstr("%s_label", base), LABEL)!;
	picker.init(allocator, face, label, placeholder, null, false);
}

<* The widget named `name` below `root`; WINDOW_FAILED (with `failure_message` set) when there is none. *>
fn Widget? find_widget(Widget root, ZString name)
{
	Widget found = root.find(name);
	if (!found.is_valid()) return fail("src/ui/main.xml has no widget named %s", name)~;
	return found;
}

<*
 The widget named `name` below `root` when it is a `kind` (cast it: `(Label)app::find(root, "x", LABEL)!`);
 WINDOW_FAILED (with `failure_message` set) when there is none or it is another kind. Zig: find(root, T, name).
*>
fn Widget? find(Widget root, ZString name, WidgetType kind)
{
	Widget found = find_widget(root, name)!;
	if (found.get_type() != kind) return fail("the widget %s in src/ui/main.xml is not a %s", name, widget_type_name(kind))~;
	return found;
}

<*
 Opens the tab that shows `page` (or a widget on it), and the tabs around it: a page of a grouped tab (Randomizer,
 Debug) is a page of that tab's own Switcher, itself a page of the window's, so each tab bar holding it opens the tab
 it is in. False when no tab bar holds it.
*>
fn bool App.show_page(&self, Widget page)
{
	bool shown = false;
	Widget child = page;
	for (Widget parent = page.get_parent(); parent.is_valid(); parent = parent.get_parent())
	{
		if (parent.get_type() == SWITCHER)
		{
			TabBar* bar = self.tab_bar_of(parent) ?? null;
			if (!bar) return false;
			usz? index = bar.index_of_page(child);
			if (catch index) return false;
			bar.select(index);
			shown = true;
		}
		child = parent;
	}
	return shown;
}

<* The tab bar whose Switcher `pages` is; TAB_BAR_NOT_FOUND for a Switcher of no tab bar. *>
fn TabBar*? App.tab_bar_of(&self, Widget pages)
{
	if (self.main_tabs.pages == pages) return &self.main_tabs;
	if (self.randomizer_tabs.pages == pages) return &self.randomizer_tabs;
	if (self.has_debug_tabs && self.debug_tabs.pages == pages) return &self.debug_tabs;
	return tab_bar::TAB_BAR_NOT_FOUND~;
}

<* The Raven type's name for `find`'s message (Zig: @typeName). *>
fn String widget_type_name(WidgetType kind)
{
	switch (kind)
	{
		case LABEL: return "raven.Label";
		case BUTTON: return "raven.Button";
		case CHECKBOX: return "raven.Checkbox";
		case PROGRESSBAR: return "raven.ProgressBar";
		case TEXT_INPUT: return "raven.TextInput";
		case SPIN_BOX: return "raven.SpinBox";
		case COMBO_BOX: return "raven.ComboBox";
		case LIST_VIEW: return "raven.ListView";
		case BORDER: return "raven.Border";
		case TAB_VIEW: return "raven.TabView";
		case HEADER_BAR: return "raven.HeaderBar";
		case MENU_ITEM: return "raven.MenuItem";
		default: return "widget of another kind";
	}
}

char[1024] fail_text @local;
sz fail_len @local;

<*
 Keeps the reason a window step failed (shown in a message box by main) and returns WINDOW_FAILED, for
 `return app::fail("...", ...)~;`. A reason longer than 1024 bytes is cut.
*>
fn fault fail(String format, args...) @format(0) => @pool()
{
	String text = string::tformat(format, ...args);
	sz length = min(text.len, fail_text.len);
	fail_text[:length] = text[:length];
	fail_len = length;
	return WINDOW_FAILED;
}

<* The reason the window couldn't open (for the message box `main` shows); "" when none was kept. *>
fn String failure_message() => (String)fail_text[:fail_len];

<* Raven's last error, as Zig's ravenError: its detail, else the error's name. *>
fn String raven_error_text() @local
{
	ZString detail;
	Severity severity;
	Error code = raven::error_get_last(&detail, &severity);
	if (code == Error.NO_ERROR) return "unknown error";
	if (detail && detail.len() > 0) return detail.str_view();
	return raven::error_to_string(code).str_view();
}

// ----------------------------------------------------------------------------------------- start and stop

<*
 Opens the window and runs it until it is closed. `environment` outlives the window. WINDOW_FAILED (the reason in
 `failure_message`) when Raven can't start or the layout can't be loaded.
*>
fn void? run(alloc::Allocator allocator, ProgramEnvironment* environment)
{
	if (catch raven::init(Backend.VULKAN)) return fail("Raven could not start (a Vulkan driver is required).")~;
	defer raven::shutdown();
	// the default theme until user_settings.toml is read (bind applies the saved one)
	themes::apply_theme(themes::THEMES[0]);
	// the widgets main.xml uses (status badges): declared once in src/ui/widgets.xml
	if (raven::xml_register_widgets((ZString)layout::WIDGETS_XML.ptr, layout::WIDGETS_XML.len) < 1)
	{
		return fail("src/ui/widgets.xml could not be loaded: %s", raven_error_text())~;
	}

	String? xml = layout::window_xml(allocator);
	if (catch failure = xml)
	{
		// (Zig: out of memory went up as it was, without this text)
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return fail("A page of the window layout (src/ui/pages) could not be put into src/ui/main.xml: %s", zig_layout_error_name(failure))~;
	}
	defer xml.free(allocator);
	// (raven::window_create_from_xml clears Raven's error before the message could read it: the C call keeps it)
	Window window = (Window)raven::c::r_window_create_from_xml((char*)xml.ptr, xml.len);
	if (window == (Window)raven::INVALID_ID) return fail("The window layout (src/ui/main.xml) could not be loaded: %s", raven_error_text())~;
	Widget root = window.get_content();
	if (!root.is_valid()) return fail("The window layout (src/ui/main.xml) has no content.")~;
	// Raven sets a window icon on Windows and X11 (elsewhere this does nothing). A missing icon isn't worth stopping
	// for: the window keeps the default one.
	CInt icon_width;
	CInt icon_height;
	char* icon_pixels = raven::image_decode((void*)layout::APP_ICON_PNG.ptr, layout::APP_ICON_PNG.len, &icon_width, &icon_height);
	if (icon_pixels)
	{
		window.set_icon(icon_pixels, icon_width, icon_height);
		raven::pixels_free(icon_pixels);
	}

	App* app = alloc::new(allocator, App);
	defer alloc::free(allocator, app);
	app.init(allocator, environment, window, root)!;
	defer app.free();
	// why: bind already starts the game scan on the worker (apply_window_theme -> verify_game), and the worker writes
	// to app.queue. Waiting for it here (this defer runs before free) keeps a failing bind, or the window closing
	// mid-scan, from freeing the app under the running worker.
	defer if (app.has_worker) (void)app.worker.join();
	app.bind()!;
	window.show();
	raven::timer_create(0.1, true, &on_poll_timer, app);
	while (raven::wait_frame(-1.0)) {}
}

<* Zig's @errorName for layout::window_xml's faults (the start message says it). *>
fn String zig_layout_error_name(fault failure) @local
{
	if (failure == layout::PAGE_MARKER_MISSING) return "PageMarkerMissing";
	if (failure == mem::OUT_OF_MEMORY) return "OutOfMemory";
	return failure.short_name();
}

<* Finds the window's widgets and makes its pickers and tabs (Zig: the `App{...}` of run). *>
fn void? App.init(&self, alloc::Allocator allocator, ProgramEnvironment* environment, Window window, Widget root)
{
	*self = {
		.allocator = allocator,
		.environment = environment,
		.window = window,
		.root = root,
		.badge_styles = layout::badge_styles(),
		.st = settings::defaults(),
	};
	self.frame.init(allocator, 64 * 1024);
	self.picker_arena.init(allocator, 64 * 1024);
	self.custom_preset_arena.init(allocator, 16 * 1024);
	self.check_arena.init(allocator, 4 * 1024);
	self.auto_detect_arena.init(allocator, 4 * 1024);
	self.custom_presets.init(allocator);
	self.custom_preset_settings.init(allocator);
	self.excluded.init(allocator);
	self.restrictions.init(allocator);
	self.seed_list.init(allocator);
	self.action_bindings.init(allocator);
	foreach (&control : self.controls) *control = (Widget)raven::INVALID_ID;
	self.queue.init(allocator)!;

	self.romfs_in = (TextInput)find(root, "romfs_in", TEXT_INPUT)!;
	self.out_in = (TextInput)find(root, "out_in", TEXT_INPUT)!;
	self.longshot_in = (TextInput)find(root, "longshot_in", TEXT_INPUT)!;
	self.emulator_in = (TextInput)find(root, "emulator_in", TEXT_INPUT)!;
	self.emulator_game_in = (TextInput)find(root, "emulator_game_in", TEXT_INPUT)!;
	self.seed_in = (TextInput)find(root, "seed_in", TEXT_INPUT)!;
	self.hash_lab = (Label)find(root, "hash_lab", LABEL)!;
	self.game_lab = (Label)find(root, "game_lab", LABEL)!;
	self.excl_count = (Label)find(root, "excl_count", LABEL)!;
	self.excl_list = (ListView)find(root, "excl_list", LIST_VIEW)!;
	init_search_picker(&self.excl_picker, allocator, root, "excl_loc", "Pick a location to exclude...")!;
	init_search_picker(&self.restrict_loc_picker, allocator, root, "restrict_loc", "Pick a location...")!;
	init_search_picker(&self.restrict_item_picker, allocator, root, "restrict_item", "Pick an item...")!;
	self.restrict_list = (ListView)find(root, "restrict_list", LIST_VIEW)!;
	self.restrict_count = (Label)find(root, "restrict_count", LABEL)!;
	init_search_picker(&self.start_item_picker, allocator, root, "start_item_pick", "Pick an item to add...")!;
	self.start_chosen_list = (ListView)find(root, "start_chosen_list", LIST_VIEW)!;
	self.start_count = (Label)find(root, "start_count", LABEL)!;
	self.sstr_in = (TextInput)find(root, "sstr_in", TEXT_INPUT)!;
	self.progress_bar = (ProgressBar)find(root, "progress", PROGRESSBAR)!;
	self.log = (ListView)find(root, "log", LIST_VIEW)!;
	init_search_picker(&self.preset_picker, allocator, root, "preset_in", "Custom")!;
	init_search_picker(&self.theme_picker, allocator, root, "theme_in", themes::THEMES[0].label)!;
	self.bottom_frame_body = find_widget(root, "bottom_frame_body")!;
	self.bottom_frame_toggle = (Button)find(root, "bottom_frame_toggle", BUTTON)!;
	if (catch self.search_popup.init(allocator, window)) return fail("widgets.xml's SearchPopup couldn't be made")~;
	self.preset_lab = (Label)find(root, "preset_lab", LABEL)!;
	self.preset_name_in = (TextInput)find(root, "preset_name_in", TEXT_INPUT)!;
	self.saves_lab = (Label)find(root, "saves_lab", LABEL)!;
	if (catch self.seed_list.bind_view(root)) return fail("src/ui/pages/general_settings.xml has no seed_rows / seed_rows_empty")~;
	$if layout::DEBUG_BUILD:
		self.test_tab.init(allocator, root)!;
	$endif
	$if layout::ARCHIPELAGO_TAB:
		self.archipelago_tab.init(allocator, root)!;
	$endif
	if (catch self.open_folder_button.init(root, "open_folder")) return fail("src/ui/main.xml has no SegmentButton open_folder")~;
	if (catch self.launch_game_button.init(root, "launch_game")) return fail("src/ui/main.xml has no SegmentButton launch_game")~;
	if (catch self.generate_button.init(root, "generate")) return fail("src/ui/main.xml has no SegmentButton generate")~;
	if (catch self.main_tabs.init(root, "tabs_bar", "tabs", ROUND_TOP)) return fail("src/ui/main.xml has no tabs_bar over the tabs Switcher")~;
	if (catch self.randomizer_tabs.init(root, "randomizer_tabs_bar", "randomizer_tabs", ROUND_BOTTOM))
	{
		return fail("src/ui/main.xml has no randomizer_tabs_bar over the randomizer_tabs Switcher")~;
	}
	// a release build has no Debug tab
	self.has_debug_tabs = @ok(self.debug_tabs.init(root, "debug_tabs_bar", "debug_tabs", ROUND_BOTTOM));
	self.checklist_tab.init(allocator, root)!;
	self.cosmetics_tab.init(allocator, window, root)!;
	self.mod_manager_tab.init(allocator, environment, root)!;
}

fn void App.free(&self)
{
	// why first (Zig cleared the lists before): a tab's save_before_closing may call `save`, which writes the
	// excluded locations and Item Restrictions too
	checklist_tab::save_before_closing(self);
	cosmetics_tab::save_before_closing(self);
	self.clear_excluded();
	self.excluded.free();
	self.clear_restrictions();
	self.restrictions.free();
	$if layout::DEBUG_BUILD:
		self.test_tab.free();
	$endif
	$if layout::ARCHIPELAGO_TAB:
		self.archipelago_tab.free();
	$endif
	self.checklist_tab.free();
	self.cosmetics_tab.free();
	self.mod_manager_tab.free();
	self.free_item_names();
	self.game_path.free(self.allocator);
	self.out_path.free(self.allocator);
	self.longshot_path.free(self.allocator);
	self.emulator_path.free(self.allocator);
	self.emulator_game_path.free(self.allocator);
	self.seed_text.free(self.allocator);
	self.last_seed.free(self.allocator);
	self.check_key.free(self.allocator);
	self.world_path.free(self.allocator);
	self.free_locations();
	foreach (picker : self.all_pickers()) picker.free();
	self.search_popup.free();
	self.picker_arena.free();
	self.seed_list.free();
	if (self.world) self.world.free();
	self.queue.free();
	self.check_arena.free();
	self.auto_detect_arena.free();
	self.custom_presets.free();
	self.custom_preset_settings.free();
	self.custom_preset_arena.free();
	foreach (binding : self.action_bindings) alloc::free(self.allocator, binding);
	self.action_bindings.free();
	self.frame.free();
}

<* The window's own pickers (not the Test Seeds tab's). *>
fn SearchPicker*[6] App.all_pickers(&self)
{
	return { &self.excl_picker, &self.restrict_loc_picker, &self.restrict_item_picker, &self.preset_picker,
		&self.start_item_picker, &self.theme_picker };
}

fn void App.free_locations(&self)
{
	foreach (&name : self.locations) name.free(self.allocator);
	if (self.locations.ptr) alloc::free(self.allocator, self.locations.ptr);
	self.locations = {};
}

<*
 The window's title, in its title bar and the task bar: the name and version, and "Debug Build" for a Debug build (the
 Debug tab, not in the GitHub releases).
*>
fn String window_title_text(alloc::Allocator allocator, bool debug_build)
{
	return string::format(allocator, "Goggles of Truth Randomizer  ·  v%s%s", version::RELEASE_VERSION,
		debug_build ? "  ·  Debug Build" : "");
}

<* Binds `handler` to action `name` (Raven copies the name). *>
fn void App.bind_action(&self, ZString name, ActionHandler handler)
{
	ActionBinding* binding = alloc::new(self.allocator, ActionBinding, { .app = self, .handler = handler });
	self.action_bindings.push(binding);
	raven::action_bind(name, &dispatch_action, binding);
}

fn void dispatch_action(Id sender, ZString action, void* user_data) @local
{
	ActionBinding* binding = user_data;
	binding.handler(binding.app, (Widget)sender, action.str_view());
}

struct NamedAction @local
{
	ZString name;
	ActionHandler handler;
}

<* Finds the setting controls, fills everything in and binds the actions. *>
fn void? App.bind(&self)
{
	ZString title = window_title_text(&self.frame, layout::DEBUG_BUILD).zstr_copy(&self.frame);
	((HeaderBar)find(self.root, "title_bar", HEADER_BAR)!).set_title(title);
	self.window.set_title(title);

	DynamicArenaAllocator load_arena;
	load_arena.init(self.allocator, 64 * 1024);
	defer load_arena.free();
	alloc::Allocator load_memory = &load_arena;
	// user_settings.toml
	usersettings::Loaded loaded = usersettings::load(load_memory, self.environment);
	self.st = loaded.settings;
	foreach (name : loaded.settings.excluded()) self.add_excluded(name);
	self.st.set(EXCLUDED_LOCATIONS, settings::list_value({}));
	self.take_restrictions(&loaded.settings);
	self.take_starting_inventory(&loaded.settings);
	self.set_owned(&self.game_path, loaded.paths.game);
	self.set_owned(&self.out_path, loaded.paths.output);
	self.romfs_in.set_text(self.z(self.game_path));
	self.out_in.set_text(self.z(self.out_path));
	self.set_owned(&self.longshot_path, loaded.paths.longshot);
	self.set_owned(&self.emulator_path, loaded.paths.emulator);
	self.set_owned(&self.emulator_game_path, loaded.paths.emulator_game);
	self.longshot_in.set_text(self.z(self.longshot_path));
	self.emulator_in.set_text(self.z(self.emulator_path));
	self.emulator_game_in.set_text(self.z(self.emulator_game_path));

	// custom_presets.toml
	List{String} preset_messages;
	preset_messages.init(load_memory);
	CustomPresetList saved_presets = custompresets::load(self.allocator, load_memory, self.environment, &preset_messages);
	self.custom_presets.free();
	self.custom_presets = saved_presets;
	self.fill_preset_combo();

	NamedAction[*] actions = {
		{ "rando.open_folder", &on_open_folder },
		{ "rando.generate", &on_generate },
		{ "rando.scan", &on_scan },
		{ "rando.random_seed", &on_random_seed },
		{ "rando.clear_excluded", &on_clear_excluded },
		{ "rando.import_string", &on_import_string },
		{ "rando.copy_string", &on_copy_string },
		{ "rando.reset", &on_reset },
		{ "rando.browse.nup", &on_browse_nup },
		{ "rando.auto_detect", &on_auto_detect },
		{ auto_detect_box::USE_ACTION, &on_auto_detect_use },
		{ auto_detect_box::CANCEL_ACTION, &on_auto_detect_cancel },
		{ "rando.browse.romfs", &on_browse_folder },
		{ "rando.browse.out", &on_browse_folder },
		{ "rando.browse.longshot", &on_browse_launch_path },
		{ "rando.browse.emulator", &on_browse_launch_path },
		{ "rando.browse.emugame", &on_browse_launch_path },
		{ "rando.path.longshot", &on_path_changed },
		{ "rando.path.emulator", &on_path_changed },
		{ "rando.path.emugame", &on_path_changed },
		{ "rando.launch_game", &on_launch_game },
		{ "rando.path.romfs", &on_path_changed },
		{ "rando.path.out", &on_path_changed },
		{ "rando.path.seed", &on_path_changed },
		{ "rando.save_preset", &on_save_preset },
		{ "rando.delete_preset", &on_delete_preset },
		{ "rando.refresh_seeds", &on_refresh_seeds },
		{ "seeds.row.play", &on_seed_row_button },
		{ "seeds.row.rebuild", &on_seed_row_button },
		{ "seeds.row.delete", &on_seed_row_button },
		{ "rando.toggle_excluded", &on_toggle_excluded },
		{ "rando.restrict_add", &on_restrict_add },
		{ "rando.restrict_remove", &on_restrict_remove },
		{ "rando.restrict_clear", &on_restrict_clear },
		{ "rando.start_remove", &on_start_remove },
		{ "rando.start_clear", &on_start_clear },
		{ error_box::OK_ACTION, &on_error_box_ok },
		{ error_box::COPY_ACTION, &on_error_box_copy },
		{ "rando.bottom_frame.toggle", &on_bottom_frame_toggle_pressed },
	};
	foreach (action : actions) self.bind_action(action.name, action.handler);
	// the Randomize buttons: everything, each tab, each card (a setting group); bound from the setting table
	self.bind_action(RANDOMIZE_ALL_ACTION, &on_randomize);
	foreach (&spec : table::SPECS)
	{
		self.bind_action(self.fmt_z("%s%s", RANDOMIZE_TAB_PREFIX, spec.tab), &on_randomize);
		self.bind_action(self.fmt_z("%s%s/%s", RANDOMIZE_GROUP_PREFIX, spec.tab, spec.group), &on_randomize);
	}
	self.search_popup.bind();
	self.excl_picker.bind(&self.search_popup, self, &on_exclude_picked);
	self.restrict_loc_picker.bind(&self.search_popup, self, null);
	self.restrict_item_picker.bind(&self.search_popup, self, null);
	self.preset_picker.bind(&self.search_popup, self, &on_preset_picked);
	self.start_item_picker.bind(&self.search_popup, self, &on_start_item_picked);
	self.start_item_picker.set_items(&start_picker_labels, &start_picker_values);
	self.theme_picker.bind(&self.search_popup, self, &on_theme_picked);
	self.theme_picker.set_items(&theme_labels, &theme_values);
	if (try index = themes::index_of_theme(loaded.app.theme))
	{
		self.theme_index = index;
	}
	else
	{
		self.write_fmt("user_settings.toml: unknown theme \"%s\"; using %s.", loaded.app.theme, themes::THEMES[0].label);
	}
	self.theme_picker.pick(self.theme_index);
	self.apply_window_theme();
	self.update_bottom_frame({ .kind = COLLAPSED_STATE_LOADED, .collapsed = loaded.app.bottom_frame_collapsed });
	$if layout::DEBUG_BUILD:
		test_seeds_tab::bind_actions(self);
	$endif
	$if layout::ARCHIPELAGO_TAB:
		archipelago_tab::bind_actions(self);
	$endif
	checklist_tab::bind_actions(self);
	cosmetics_tab::bind_actions(self, loaded.app.cosmetics, loaded.app.new_navi_and_tunic_colors_each_seed);
	mod_manager_tab::bind_actions(self);

	foreach (&spec : table::SPECS)
	{
		if (spec.kind == LIST) continue;
		String key = spec.key.name();
		ZString name = self.fmt_z("set_%s", key);
		Widget control = root_find_or_fail(self.root, name)!;
		self.controls[spec.key.ordinal] = control;
		// a setting without a badge of its own (SettingSpec.has_own_status_badge) has none: show_setting skips it
		if (spec.has_own_status_badge)
		{
			Border border = (Border)find(self.root, self.fmt_z("badge_%s", key), BORDER)!;
			Label label = (Label)find(self.root, self.fmt_z("badgelab_%s", key), LABEL)!;
			self.badges[spec.key.ordinal] = { .present = true, .border = border, .label = label };
		}
		// one function for every setting: the action's name says which (set.<key>)
		self.bind_action(self.fmt_z("set.%s", key), &on_setting);
		self.show_setting(spec)!;
	}
	self.update_dependent();
	self.update_excluded_count();
	self.fill_restrictions();
	self.fill_starting_inventory();
	self.loaded = true;
	self.refresh_string();
	self.write("Ready. Pick your romfs and an output folder, then Generate.");
	foreach (message : loaded.messages) self.write(message);
	foreach (message : preset_messages) self.write(message);
	// what the launcher's last update left behind (the replaced files), or an interrupted one put back
	updater::remove_leftovers(self.environment.app_dir);
	if (self.out_path.trim(" \t").len == 0)
	{
		self.use_longshot(true); // first start with Longshot installed: use its mods folder
	}
	else
	{
		@pool()
		{
			if (try newer = longshot::newer_build(tmem, self.environment, self.out_path))
			{
				// Longshot was updated into a new version folder: follow it
				self.write_fmt("Longshot was updated to %s, so seeds now go to its mods folder. Seeds in the old folder (%s) aren't loaded by the new version.", newer.name, self.out_path);
				self.use_longshot(false);
			}
		};
	}
	self.verify_game();
	self.fill_seeds();
	$if layout::DEBUG_BUILD:
		ui_script::start(self);
	$endif
}

<* Zig: `self.root.find(name) orelse return fail("src/ui/main.xml has no widget named {s}", .{name})`. *>
fn Widget? root_find_or_fail(Widget root, ZString name) @local => find_widget(root, name);

<* Shows a setting's value in its control. *>
fn void? App.show_setting(&self, SettingSpec* spec)
{
	Widget control = self.controls[spec.key.ordinal];
	if (!control.is_valid()) return;
	switch (spec.kind)
	{
		case BOOLEAN:
			if (control.get_type() != CHECKBOX) return fail("set_%s is not a switch", spec.key.name())~;
			((Checkbox)control).set_checked(self.st.flag(spec.key));
		case INT:
			if (control.get_type() != SPIN_BOX) return fail("set_%s is not a spin box", spec.key.name())~;
			SpinBox spin = (SpinBox)control;
			spin.set_range((double)spec.min, (double)spec.max);
			spin.set_step(1);
			spin.set_decimals(0);
			spin.set_value((double)self.st.integer(spec.key));
		case CHOICE:
			if (control.get_type() != COMBO_BOX) return fail("set_%s is not a drop-down", spec.key.name())~;
			((ComboBox)control).set_selected((CInt)(spec.option_index(self.st.choice(spec.key)) ?? 0));
			self.update_badge(spec.key);
		case LIST:
			break;
	}
}

// ------------------------------------------------------------------------------------------------ settings

fn void on_setting(App* self, Widget sender, String action) @local
{
	String name = action["set.".len..];
	SettingKey? key = settings::key_by_name(name);
	if (catch key) return;
	SettingSpec* spec = settings::spec(key);
	if (!sender.is_valid()) return;
	switch (spec.kind)
	{
		case BOOLEAN:
			if (sender.get_type() != CHECKBOX) return;
			self.st.set(key, settings::boolean_value(((Checkbox)sender).is_checked()));
		case INT:
			if (sender.get_type() != SPIN_BOX) return;
			self.st.set(key, settings::int_value(spin_box_setting_value(((SpinBox)sender).get_value(), spec)));
		case CHOICE:
			if (sender.get_type() != COMBO_BOX) return;
			CInt index = ((ComboBox)sender).get_selected();
			if (index < 0 || index >= spec.options.len) return;
			self.st.set(key, settings::choice_value(spec.options[index].value));
		case LIST:
			return;
	}
	self.update_badge(key);
	self.update_dependent();
	self.refresh_string();
}

<* A spin box's value as the setting's: rounded (halves away from zero, Zig @round), within the setting's range. *>
fn long spin_box_setting_value(double shown, SettingSpec* spec)
{
	long value = (long)math::round(shown);
	return math::clamp(value, spec.min, spec.max);
}

fn void App.update_dependent(&self)
{
	foreach (dependent : DEPENDENTS)
	{
		Widget control = self.controls[dependent.key.ordinal];
		if (!control.is_valid()) continue;
		control.set_enabled(dependent_is_enabled(&self.st, dependent));
	}
}

<* A choice setting's badge follows its chosen option ("Scarce" is Experimental, "Balanced" Stable). *>
fn void App.update_badge(&self, SettingKey key)
{
	if (settings::spec(key).kind != CHOICE) return;
	SettingBadge badge = self.badges[key.ordinal];
	if (!badge.present) return;
	BadgeStyle style = self.badge_styles[settings::setting_option_status(key, self.st.choice(key)).ordinal];
	float[4] background = layout::rgba(style.background);
	float[4] foreground = layout::rgba(style.foreground);
	badge.border.set_background(background[0], background[1], background[2], 1.0f);
	badge.label.set_text(self.z(style.text));
	badge.label.set_color(foreground[0], foreground[1], foreground[2], 1.0f);
}

<* The settings with the excluded locations (sorted), the restrictions and the starting items, allocated with `allocator`. *>
fn Settings App.current_settings(&self, alloc::Allocator allocator)
{
	return settings_with_lists(allocator, self.st, self.excluded.array_view(), self.restrictions.array_view(),
		&self.start_counts);
}

<*
 `st` with the window's lists put back: the excluded locations sorted by bytes (Zig std.mem.order), the Item
 Restrictions in their order, the Starting Inventory from its copies. Every name is copied with `allocator`.
*>
fn Settings settings_with_lists(alloc::Allocator allocator, Settings st, String[] excluded, String[] restrictions,
	StartingInventoryCounts* start_counts)
{
	String[] names = alloc::new_array(allocator, String, excluded.len);
	foreach (index, name : excluded) names[index] = name.copy(allocator);
	fs::sort_names(names);
	st.set(EXCLUDED_LOCATIONS, settings::list_value(names));
	String[] restriction_entries = alloc::new_array(allocator, String, restrictions.len);
	foreach (index, entry : restrictions) restriction_entries[index] = entry.copy(allocator);
	st.set(ITEM_RESTRICTIONS, settings::list_value(restriction_entries));
	st.set(STARTING_INVENTORY, settings::list_value(startinventory::list_of(allocator, start_counts)));
	return st;
}

fn void App.apply_settings(&self, Settings st)
{
	self.st = st;
	self.clear_excluded();
	foreach (name : st.excluded()) self.add_excluded(name);
	self.st.set(EXCLUDED_LOCATIONS, settings::list_value({}));
	self.take_restrictions(&st);
	self.take_starting_inventory(&st);
	foreach (&spec : table::SPECS) (void)self.show_setting(spec);
	self.update_dependent();
	self.fill_exclusions();
	self.fill_restrictions();
	self.fill_starting_inventory();
	self.refresh_string();
}

<* Every settings change ends here: the settings string, the preset and the saved file follow it. *>
fn void App.refresh_string(&self)
{
	alloc::Allocator frame_memory = &self.frame;
	Settings current = self.current_settings(frame_memory);
	String text = settings::to_string(frame_memory, &current);
	self.sstr_in.set_text(self.z(text));
	self.reroll_used_seed();
	self.settings_changed(&current);
}

<* After any change: show which preset matches and save user_settings.toml. *>
fn void App.settings_changed(&self, Settings* st)
{
	if (!self.loaded) return;
	self.syncing = true;
	self.preset_picker.pick(self.preset_index_for(st));
	self.syncing = false;
	self.preset_lab.set_text(self.save() ? "Saved to user_settings.toml" : "Couldn't save user_settings.toml");
}

<*
 The preset drop-down: "Custom", the built-in presets, then the saved ones (with a star). Each saved preset's
 settings are read here once, so matching them on every change doesn't parse a settings string.
*>
fn void App.fill_preset_combo(&self)
{
	self.custom_preset_arena.reset();
	self.custom_preset_settings.clear();
	self.syncing = true;
	defer self.syncing = false;
	alloc::Allocator arena = &self.custom_preset_arena;
	String[layout::PRESET_ITEM_COUNT] built_in = layout::preset_items();
	sz count = built_in.len + self.custom_presets.presets.len();
	ZString[] labels = alloc::new_array(arena, ZString, count);
	String[] values = alloc::new_array(arena, String, count);
	foreach (index, name : built_in)
	{
		labels[index] = name.zstr_copy(arena);
		values[index] = labels[index].str_view();
	}
	usz shown = built_in.len;
	foreach (preset : self.custom_presets.presets)
	{
		// custompresets::load and on_save_preset only keep settings strings that read, so the fallback is never used
		Settings saved_settings = settings::from_string(arena, preset.settings_string) ?? settings::defaults();
		// why: the picker's rows and this list must stay index for index
		self.custom_preset_settings.push(saved_settings);
		labels[shown] = custom_preset_label(arena, preset.name);
		values[shown] = labels[shown].str_view();
		shown++;
	}
	self.preset_picker.set_items(labels[:shown], values[:shown]);
	self.preset_picker.pick(0);
}

<* A saved preset's row in the drop-down: a star, then its name. *>
fn ZString custom_preset_label(alloc::Allocator allocator, String name)
{
	return string::format(allocator, "★ %s", name).zstr_copy(allocator);
}

<* The drop-down index for `st`: a built-in preset it matches, else a saved one, else 0 ("Custom"). *>
fn usz App.preset_index_for(&self, Settings* st)
{
	return preset_index_for_settings(st, self.custom_preset_settings.array_view());
}

<* `App.preset_index_for` without the window: `saved` are the saved presets' settings, in the drop-down's order. *>
fn usz preset_index_for_settings(Settings* st, Settings[] saved)
{
	String[layout::PRESET_ITEM_COUNT] built_in = layout::preset_items();
	if (try name = settings::matching_preset(st))
	{
		foreach (index, item : built_in)
		{
			if (item == name) return (usz)index;
		}
	}
	foreach (custom_index, &saved_settings : saved)
	{
		if (settings::same_gameplay_settings(st, saved_settings)) return (usz)(built_in.len + custom_index);
	}
	return 0;
}

<* The saved preset chosen in the drop-down; NO_CUSTOM_PRESET for Custom or a built-in preset. *>
fn sz? App.selected_custom_preset_index(&self)
{
	usz index = self.preset_picker.chosen_index();
	if (index == search_picker::NOTHING_CHOSEN) return NO_CUSTOM_PRESET~;
	if (index < layout::PRESET_ITEM_COUNT) return NO_CUSTOM_PRESET~;
	sz custom_index = (sz)(index - layout::PRESET_ITEM_COUNT);
	if (custom_index >= self.custom_preset_settings.len()) return NO_CUSTOM_PRESET~;
	return custom_index;
}

fn void on_preset_picked(void* context) @local
{
	App* self = context;
	usz index = self.preset_picker.chosen_index();
	if (index == search_picker::NOTHING_CHOSEN) return;
	// "Custom", or set from code
	if (self.syncing || index == 0) return;
	alloc::Allocator frame_memory = &self.frame;
	Settings current = self.current_settings(frame_memory);
	if (index < layout::PRESET_ITEM_COUNT)
	{
		String name = layout::preset_items()[index];
		Preset*? preset = settings::find_preset(name);
		if (catch preset) return;
		// before apply_settings, which saves user_settings.toml with the switch
		if (preset.new_navi_and_tunic_colors_each_seed) cosmetics_tab::turn_on_new_colors_each_seed(self);
		self.apply_settings(settings::apply_preset(current, preset));
		self.write_fmt("Preset %s applied.", name);
		return;
	}
	sz? custom_index = self.selected_custom_preset_index();
	if (catch custom_index) return;
	CustomPreset saved = self.custom_presets.presets[custom_index];
	// the name box shows it, so Save Preset updates this preset
	self.preset_name_in.set_text(self.z(saved.name));
	self.apply_settings(settings::apply_gameplay_settings(current, self.custom_preset_settings.get_ref(custom_index)));
	self.write_fmt("Your preset %s applied.", saved.name);
}

fn void on_save_preset(App* self, Widget sender, String action) @local
{
	String name = self.preset_name_in.get_text().str_view().trim(" \t");
	if (catch custompresets::validate_preset_name(name))
	{
		self.message_box("Save preset", "Type a name for your preset first (up to 40 characters, without |). It can't be Custom or the name of a built-in preset (Beginner, Standard, Expert, Hell, Race).");
		return;
	}
	// (the name is Raven's text: copied before the field changes)
	name = name.copy(&self.frame);
	alloc::Allocator frame_memory = &self.frame;
	Settings current = self.current_settings(frame_memory);
	String settings_string = settings::to_string(frame_memory, &current);
	bool existed = @ok(self.custom_presets.index_of_name(name));
	if (catch failure = self.custom_presets.save_preset(name, settings_string))
	{
		self.report_error("Save preset", error_context::make(failure, "Custom presets").with_detail(name));
		return;
	}
	self.store_custom_presets();
	self.fill_preset_combo();
	self.settings_changed(&current);
	if (existed)
	{
		self.write_fmt("Your preset %s updated.", name);
	}
	else
	{
		self.write_fmt("Your preset %s saved.", name);
	}
}

fn void on_delete_preset(App* self, Widget sender, String action) @local
{
	sz? custom_index = self.selected_custom_preset_index();
	if (catch custom_index)
	{
		self.message_box("Delete preset", "Choose one of your saved presets (marked with a star) in the Seed preset list first. The built-in presets can't be deleted.");
		return;
	}
	String name = self.custom_presets.presets[custom_index].name.copy(&self.frame);
	self.custom_presets.remove_preset(custom_index);
	self.store_custom_presets();
	self.fill_preset_combo();
	self.preset_name_in.set_text("");
	Settings current = self.current_settings(&self.frame);
	self.settings_changed(&current);
	self.write_fmt("Your preset %s deleted.", name);
}

<* Writes custom_presets.toml (the error box says when it can't). *>
fn void App.store_custom_presets(&self)
{
	String failure_name = custompresets::save(&self.frame, self.environment, &self.custom_presets);
	if (failure_name.len == 0) return;
	// why: custompresets::save gives the file error back as Zig's name for it
	self.report_error("Couldn't save your presets", error_context::make(fs_fault_of_zig_name(failure_name), "Custom presets").with_detail("custom_presets.toml"));
}

<* The fs fault custompresets::save named in Zig's words (Zig: errorFromName(FsError, name) orelse SaveFailed). *>
fn fault fs_fault_of_zig_name(String name)
{
	switch (name)
	{
		case "NotFound": return fs::NOT_FOUND;
		case "AccessDenied": return fs::ACCESS_DENIED;
		case "AlreadyExists": return fs::ALREADY_EXISTS;
		case "IoFailed": return fs::IO_FAILED;
		case "OutOfMemory": return fs::OUT_OF_MEMORY;
		default: return SAVE_FAILED;
	}
}

const ZString RANDOMIZE_ALL_ACTION = "rando.randomize.all";
<* + a tab's name (SettingSpec.tab): its Randomize This Tab button *>
const String RANDOMIZE_TAB_PREFIX = "rando.randomize.tab.";
<* + "<tab>/<group>": a card's Randomize button *>
const String RANDOMIZE_GROUP_PREFIX = "rando.randomize.group.";

<* What a Randomize button's action covers; NOT_A_RANDOMIZE_ACTION for another action. The texts point into `action`. *>
fn RandomizeScope? randomize_scope_of_action(String action)
{
	if (action == RANDOMIZE_ALL_ACTION.str_view()) return randomize::scope_all();
	if (action.starts_with(RANDOMIZE_GROUP_PREFIX))
	{
		String rest = action[RANDOMIZE_GROUP_PREFIX.len..];
		sz? slash = rest.index_of_char('/');
		if (catch slash) return NOT_A_RANDOMIZE_ACTION~;
		return randomize::scope_group(rest[:slash], rest[slash + 1..]);
	}
	if (action.starts_with(RANDOMIZE_TAB_PREFIX)) return randomize::scope_tab(action[RANDOMIZE_TAB_PREFIX.len..]);
	return NOT_A_RANDOMIZE_ACTION~;
}

<* The log's line after a Randomize button changed `changed` settings of `scope`. *>
fn String randomized_line(alloc::Allocator allocator, RandomizeScope scope, usz changed)
{
	String what;
	switch (scope.kind)
	{
		case ALL: what = "every gameplay setting";
		case TAB: what = string::format(allocator, "the %s tab", scope.tab);
		case GROUP: what = scope.group;
	}
	return string::format(allocator, "Randomized %s: %d settings changed (Experimental options and Logic Rules are left alone).", what, changed);
}

<*
 A Randomize button: random values for every setting it covers that the buttons may change (settings/randomize:
 Stable and In Testing only, never the lists, General Settings or Logic Rules).
*>
fn void on_randomize(App* self, Widget sender, String action) @local
{
	RandomizeScope? scope = randomize_scope_of_action(action);
	if (catch scope) return;
	// 8 bytes of the system's random source, as Zig
	Rng stream = rng::from_seed(rng::os_random_seed_number());
	alloc::Allocator frame_memory = &self.frame;
	Settings current = self.current_settings(frame_memory);
	usz changed = randomize::randomize_settings(&current, &stream, scope);
	// (the scope's texts point into Raven's action name: copied before the window changes)
	String line = randomized_line(frame_memory, scope, changed);
	self.apply_settings(current);
	self.write(line);
}

fn void on_reset(App* self, Widget sender, String action) @local
{
	self.apply_settings(settings::defaults());
}

<* Has a seed already been written with this seed number (this session, or a folder in the output folder)? *>
fn bool App.seed_used(&self, String seed) => @pool()
{
	if (seed == self.last_seed) return true;
	String out = self.out_in.get_text().str_view().trim(" \t");
	// GoT_<seed> or a legacy GogglesOfTruth_<seed>; switched-off seeds are "_<name>" or "_<name> (2)"
	String off = fs::join(tmem, out, saves::EMULATOR_OFF_FOLDER);
	foreach (folder : (String[]){ out, off })
	{
		String[]? names = fs::list_dir(tmem, folder);
		if (catch names) continue;
		foreach (entry : names)
		{
			if (longshot::is_folder_of_seed(saves::seed_name(entry), seed)) return true;
		}
	}
	return false;
}

<* Changed settings with an already-used seed number would overwrite that seed: roll a new number. *>
fn void App.reroll_used_seed(&self)
{
	if (!self.loaded) return;
	String seed = self.seed_in.get_text().str_view().trim(" \t");
	if (seed.len == 0 || !self.seed_used(seed)) return;
	ZString old = self.z(seed);
	self.random_seed();
	self.write_fmt("Settings changed: new seed number %s (seed %s is already made).", self.seed_text, old);
}

fn void on_import_string(App* self, Widget sender, String action) @local => @pool()
{
	Settings? imported = settings::from_string(tmem, self.sstr_in.get_text().str_view());
	if (catch imported)
	{
		self.message_box("Invalid settings string", "That settings string couldn't be read.");
		return;
	}
	self.apply_settings(imported);
	self.write("Settings imported.");
}

fn void on_copy_string(App* self, Widget sender, String action) @local
{
	self.refresh_string();
	raven::clipboard_set_text(self.z(self.sstr_in.get_text().str_view()));
	self.write("Settings string copied to clipboard.");
}

// ---------------------------------------------------------------------------------------------- exclusions

fn bool App.is_excluded(&self, String name)
{
	foreach (entry : self.excluded)
	{
		if (entry == name) return true;
	}
	return false;
}

fn void App.add_excluded(&self, String name)
{
	if (self.is_excluded(name)) return;
	self.excluded.push(name.copy(self.allocator));
}

fn void App.remove_excluded_at(&self, sz index)
{
	String name = self.excluded[index];
	self.excluded.remove_at(index);
	name.free(self.allocator);
}

fn void App.clear_excluded(&self)
{
	foreach (&name : self.excluded) name.free(self.allocator);
	self.excluded.clear();
}

<* The excluded locations, in the order they were excluded (double-click one to include it again). *>
fn void App.fill_exclusions(&self)
{
	self.excl_list.clear_items();
	foreach (name : self.excluded) self.excl_list.add_item(self.z(name));
	self.update_excluded_count();
}

<* Picking a location excludes it; the picker is cleared for the next one. *>
fn void on_exclude_picked(void* context) @local
{
	App* self = context;
	String? name = self.excl_picker.selected();
	if (catch name) return;
	if (self.is_excluded(name))
	{
		self.write_fmt("%s is already excluded.", name);
	}
	else
	{
		self.add_excluded(name);
		self.fill_exclusions();
		self.refresh_string();
	}
	self.excl_picker.clear();
}

fn void on_toggle_excluded(App* self, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != LIST_VIEW) return;
	CInt index = ((ListView)sender).get_selected();
	if (index < 0 || index >= self.excluded.len()) return;
	self.remove_excluded_at(index);
	self.fill_exclusions();
	self.refresh_string();
}

fn void on_clear_excluded(App* self, Widget sender, String action) @local
{
	self.clear_excluded();
	self.fill_exclusions();
	self.refresh_string();
}

fn void App.update_excluded_count(&self)
{
	self.excl_count.set_text(self.fmt_z("%d excluded", self.excluded.len()));
}

// ------------------------------------------------------------------------------------- item restrictions

<* Moves the Item Restrictions of `st` into `restrictions` (the setting itself stays empty in `self.st`). *>
fn void App.take_restrictions(&self, Settings* st)
{
	self.clear_restrictions();
	foreach (entry : st.item_restrictions()) self.add_restriction(entry);
	self.st.set(ITEM_RESTRICTIONS, settings::list_value({}));
}

fn void App.add_restriction(&self, String entry)
{
	foreach (existing : self.restrictions)
	{
		if (existing == entry) return;
	}
	self.restrictions.push(entry.copy(self.allocator));
}

fn void App.clear_restrictions(&self)
{
	foreach (&entry : self.restrictions) entry.free(self.allocator);
	self.restrictions.clear();
}

fn void App.free_item_names(&self)
{
	foreach (&name : self.item_names) name.free(self.allocator);
	if (self.item_names.ptr) alloc::free(self.allocator, self.item_names.ptr);
	self.item_names = {};
}

<* "No rules", "1 rule", "3 rules". *>
fn String restriction_count_text(alloc::Allocator allocator, sz count)
{
	if (count == 0) return "No rules";
	return string::format(allocator, "%d rule%s", count, count == 1 ? "" : "s");
}

fn void App.fill_restrictions(&self)
{
	self.restrict_list.clear_items();
	foreach (entry : self.restrictions) self.restrict_list.add_item(self.z(entry));
	self.restrict_count.set_text(self.z(restriction_count_text(&self.frame, self.restrictions.len())));
}

<* The location and item pickers from the last scan's names. *>
fn void App.fill_location_pickers(&self)
{
	alloc::Allocator arena = &self.picker_arena;
	ZString[] labels = alloc::new_array(arena, ZString, self.locations.len);
	foreach (index, name : self.locations) labels[index] = name.zstr_copy(arena);
	self.excl_picker.set_items(labels, self.locations);
	self.restrict_loc_picker.set_items(labels, self.locations);
}

fn void App.fill_restriction_items(&self)
{
	alloc::Allocator arena = &self.picker_arena;
	ZString[] labels = alloc::new_array(arena, ZString, self.item_names.len);
	foreach (index, name : self.item_names) labels[index] = name.zstr_copy(arena);
	self.restrict_item_picker.set_items(labels, self.item_names);
}

<* Forbid: the picked item at the picked location. *>
fn void on_restrict_add(App* self, Widget sender, String action) @local
{
	String? location = self.restrict_loc_picker.selected();
	if (catch location)
	{
		self.write("Item restrictions: pick a location first (scan the game on the General Settings tab to fill the list).");
		return;
	}
	String? item = self.restrict_item_picker.selected();
	if (catch item)
	{
		self.write("Item restrictions: pick an item first.");
		return;
	}
	ItemRestriction restriction = { .location = location, .item = item };
	String entry = settings::format_item_restriction(&self.frame, restriction);
	self.add_restriction(entry);
	self.fill_restrictions();
	self.refresh_string();
}

fn void on_restrict_remove(App* self, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != LIST_VIEW) return;
	CInt index = ((ListView)sender).get_selected();
	if (index < 0 || index >= self.restrictions.len()) return;
	String removed = self.restrictions[index];
	self.restrictions.remove_at(index);
	removed.free(self.allocator);
	self.fill_restrictions();
	self.refresh_string();
}

fn void on_restrict_clear(App* self, Widget sender, String action) @local
{
	self.clear_restrictions();
	self.fill_restrictions();
	self.refresh_string();
}

// ------------------------------------------------------------------------------------- starting inventory

const String[5] START_GROUP_HEADINGS = { "Equipment", "Items", "Upgrades", "Songs", "Hearts" };

fn String start_group_heading(StartingInventoryGroup group) => START_GROUP_HEADINGS[group.ordinal];

<* Moves the Starting Inventory of `st` into `start_counts` (the setting itself stays empty in `self.st`). *>
fn void App.take_starting_inventory(&self, Settings* st)
{
	self.start_counts = startinventory::counts_of(st.starting_inventory());
	self.st.set(STARTING_INVENTORY, settings::list_value({}));
}

<*
 A row of the starting items list: "Hookshot / Longshot  (1 of 2: Hookshot)" for a tiered entry, "Empty Bottle  x2"
 for a repeated one, the label alone for a single one, the label indented for none. Allocated with `allocator`.
*>
fn String start_entry_text(alloc::Allocator allocator, sz entry_index, sz copies)
{
	StartingInventoryEntry* entry = &startinventory::ENTRIES[entry_index];
	if (copies == 0) return string::format(allocator, "      %s", entry.label);
	if (entry.tiers.len > 1)
	{
		String tier = tier_label(entry, copies - 1);
		return string::format(allocator, "%s  (%d of %d: %s)", entry.label, copies, entry.max_copies, tier);
	}
	if (entry.max_copies > 1) return string::format(allocator, "%s  x%d", entry.label, copies);
	return entry.label.copy(allocator);
}

<*
 Tier `tier_index` of a tiered entry as the window names it: that part of the entry's label, which names the tiers
 in order, separated by " / " ("Hookshot / Longshot": 1 -> "Longshot"); the tier's item key when the label has fewer
 parts.
*>
fn String tier_label(StartingInventoryEntry* entry, sz tier_index)
{
	String rest = entry.label;
	sz at = 0;
	while (true)
	{
		sz? separator = rest.index_of(" / ");
		String part = @ok(separator) ? rest[:separator!!] : rest;
		if (at == tier_index) return part;
		if (catch separator) break;
		rest = rest[separator + 3..];
		at++;
	}
	return entry.item_of_copy((usz)tier_index);
}

<* The item picker's rows: every Starting Inventory entry with its group, so typing "songs" finds the songs. *>
const ZString[startinventory::ENTRY_COUNT] START_PICKER_LABELS = @start_picker_labels();

macro @start_picker_labels() @local
{
	var $labels = (ZString[]){};
	$for var $i = 0; $i < startinventory::ENTRY_COUNT; $i++:
		$labels = $labels +++ (ZString)(startinventory::ENTRIES[$i].label +++ "   (" +++ START_GROUP_HEADINGS[startinventory::ENTRIES[$i].group.ordinal] +++ ")");
	$endfor
	return $labels;
}

<* Writable copies for the picker (its set_items takes slices): the labels, and the same texts as its values. *>
ZString[startinventory::ENTRY_COUNT] start_picker_labels @local = START_PICKER_LABELS;
String[startinventory::ENTRY_COUNT] start_picker_values @local = @start_picker_values();
ZString[themes::THEMES.len] theme_labels @local = themes::THEME_LABELS;
String[themes::THEMES.len] theme_values @local = themes::THEME_VALUES;

macro @start_picker_values() @local
{
	var $values = (String[]){};
	$for var $i = 0; $i < startinventory::ENTRY_COUNT; $i++:
		$values = $values +++ (startinventory::ENTRIES[$i].label +++ "   (" +++ START_GROUP_HEADINGS[startinventory::ENTRIES[$i].group.ordinal] +++ ")");
	$endfor
	return $values;
}

<* "Nothing chosen", "1 item at the start", "4 items at the start". *>
fn String start_count_text(alloc::Allocator allocator, sz copies)
{
	if (copies == 0) return "Nothing chosen";
	return string::format(allocator, "%d item%s at the start", copies, copies == 1 ? "" : "s");
}

<* The starting items list (what is chosen) and its count. *>
fn void App.fill_starting_inventory(&self)
{
	self.start_chosen_list.clear_items();
	self.start_chosen_count = 0;
	sz copies = 0;
	foreach (index, count : self.start_counts)
	{
		if (count == 0) continue;
		copies += count;
		self.start_chosen_rows[self.start_chosen_count] = index;
		self.start_chosen_count++;
		self.start_chosen_list.add_item(self.z(start_entry_text(&self.frame, index, count)));
	}
	self.start_count.set_text(self.z(start_count_text(&self.frame, copies)));
}

<* Picking an item adds a copy (a tiered item its next tier); the picker is cleared for the next one. *>
fn void on_start_item_picked(void* context) @local
{
	App* self = context;
	usz entry_index = self.start_item_picker.chosen_index();
	if (entry_index == search_picker::NOTHING_CHOSEN) return;
	self.start_item_picker.clear();
	StartingInventoryEntry* entry = &startinventory::ENTRIES[entry_index];
	if (self.start_counts[entry_index] >= entry.max_copies)
	{
		self.write_fmt("Starting Inventory: %s is already at its most (%d).", entry.label, entry.max_copies);
		return;
	}
	self.start_counts[entry_index]++;
	self.fill_starting_inventory();
	self.refresh_string();
}

fn void on_start_remove(App* self, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != LIST_VIEW) return;
	CInt row = ((ListView)sender).get_selected();
	if (row < 0 || row >= self.start_chosen_count) return;
	sz entry_index = self.start_chosen_rows[row];
	if (self.start_counts[entry_index] == 0) return;
	self.start_counts[entry_index]--;
	self.fill_starting_inventory();
	self.refresh_string();
}

fn void on_start_clear(App* self, Widget sender, String action) @local
{
	self.start_counts = {};
	self.fill_starting_inventory();
	self.refresh_string();
}

// ------------------------------------------------------------------------------------------------- paths

<* A file dialog's answer as a String ("" for none: the dialog was cancelled). *>
fn String dialog_answer(ZString answer) @local => answer ? answer.str_view() : "";

fn void on_browse_folder(App* self, Widget sender, String action) @local
{
	bool is_romfs = action.ends_with(".romfs");
	String current = is_romfs ? self.game_path : self.out_path;
	alloc::Allocator frame_memory = &self.frame;
	FileDialogDesc dialog = {
		.parent = self.window,
		.title = is_romfs ? "Select the extracted romfs folder" : "Select the output folder",
		.directory = fs::is_dir(current) ? self.z(current) : null,
	};
	String path = dialog_answer(raven::file_dialog_select_folder(&dialog));
	String chosen = gamefiles::clean_path(frame_memory, path);
	if (chosen.len > 0 && is_romfs)
	{
		// e.g. romfs/Banc chosen, or the game folder
		if (try found = gamefiles::find_romfs(frame_memory, chosen)) chosen = found;
	}
	if (chosen.len == 0) return;
	if (is_romfs)
	{
		self.romfs_in.set_text(self.z(chosen));
	}
	else
	{
		self.out_in.set_text(self.z(chosen));
	}
	self.path_changed(is_romfs ? PathField.GAME : PathField.OUTPUT, chosen);
}

fn void on_browse_nup(App* self, Widget sender, String action) @local
{
	String current = self.game_path.trim(" \t");
	String folder = fs::is_dir(current) ? current : fs::dirname(current);
	FileFilter[2] filters = {
		{ .name = "Game package (*.nup)", .patterns = "*.nup" },
		{ .name = "All files", .patterns = "*" },
	};
	FileDialogDesc dialog = {
		.parent = self.window,
		.title = "Select your game's .nup file",
		.directory = folder.len > 0 && fs::is_dir(folder) ? self.z(folder) : null,
		.filters = &filters,
		.filter_count = filters.len,
	};
	ZString answer = raven::file_dialog_open(&dialog);
	if (!answer) return;
	String path = answer.str_view().copy(&self.frame);
	if (path.len == 0) return;
	self.romfs_in.set_text(self.z(path));
	self.path_changed(GAME, path);
}

enum PathField : char
{
	GAME,
	OUTPUT,
	SEED,
	LONGSHOT,
	EMULATOR,
	EMULATOR_GAME,
}

<* The field a path action (rando.path.<field>) is about. *>
fn PathField path_field_of_action(String action)
{
	if (action.ends_with(".romfs")) return GAME;
	if (action.ends_with(".out")) return OUTPUT;
	if (action.ends_with(".longshot")) return LONGSHOT;
	if (action.ends_with(".emulator")) return EMULATOR;
	if (action.ends_with(".emugame")) return EMULATOR_GAME;
	return SEED; // rando.path.seed
}

fn void on_path_changed(App* self, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != TEXT_INPUT) return;
	self.path_changed(path_field_of_action(action), ((TextInput)sender).get_text().str_view());
}

fn void App.path_changed(&self, PathField field, String text)
{
	switch (field)
	{
		case GAME: self.set_owned(&self.game_path, text);
		case OUTPUT: self.set_owned(&self.out_path, text);
		case SEED: self.set_owned(&self.seed_text, text);
		case LONGSHOT: self.set_owned(&self.longshot_path, text);
		case EMULATOR: self.set_owned(&self.emulator_path, text);
		case EMULATOR_GAME: self.set_owned(&self.emulator_game_path, text);
	}
	if (field == OUTPUT) self.fill_seeds();
	if (field == GAME) self.verify_game();
	bool is_saved_path = field != SEED;
	if (is_saved_path && self.loaded) self.save();
}

<* Browse buttons of the Launch Game card: the Longshot game folder, the emulator program, the emulator's game file. *>
fn void on_browse_launch_path(App* self, Widget sender, String action) @local
{
	alloc::Allocator frame_memory = &self.frame;
	if (action.ends_with(".longshot"))
	{
		String current = self.longshot_path.trim(" \t");
		FileDialogDesc dialog = {
			.parent = self.window,
			.title = "Select the Longshot game folder (with longshot.exe and the mods folder)",
			.directory = fs::is_dir(current) ? self.z(current) : null,
		};
		String chosen = gamefiles::clean_path(frame_memory, dialog_answer(raven::file_dialog_select_folder(&dialog)));
		if (chosen.len == 0) return;
		self.longshot_in.set_text(self.z(chosen));
		self.path_changed(LONGSHOT, chosen);
		return;
	}
	bool is_emulator = action.ends_with(".emulator");
	String current = (is_emulator ? self.emulator_path : self.emulator_game_path).trim(" \t");
	String folder = fs::is_dir(current) ? current : fs::dirname(current);
	FileFilter[2] program_filters = {
		{ .name = "Programs", .patterns = host::PROGRAM_FILE_PATTERNS },
		{ .name = "All files", .patterns = "*" },
	};
	FileFilter[2] game_filters = {
		{ .name = "Switch games (*.nsp, *.xci, *.nca)", .patterns = "*.nsp;*.xci;*.nca" },
		{ .name = "All files", .patterns = "*" },
	};
	FileDialogDesc dialog = {
		.parent = self.window,
		.title = is_emulator ? "Select the emulator program" : "Select the game file the emulator starts",
		.directory = folder.len > 0 && fs::is_dir(folder) ? self.z(folder) : null,
		.filters = is_emulator ? &program_filters : &game_filters,
		.filter_count = 2,
	};
	ZString answer = raven::file_dialog_open(&dialog);
	if (!answer) return;
	String path = answer.str_view().copy(frame_memory);
	if (path.len == 0) return;
	if (is_emulator)
	{
		self.emulator_in.set_text(self.z(path));
		self.path_changed(EMULATOR, path);
	}
	else
	{
		self.emulator_game_in.set_text(self.z(path));
		self.path_changed(EMULATOR_GAME, path);
	}
}

<* Launch Game: starts Longshot or the emulator the output folder belongs to (platform/launcher). *>
fn void on_launch_game(App* self, Widget sender, String action) @local => @pool()
{
	String out = self.out_path.trim(" \t");
	LaunchPaths paths = { .longshot = self.longshot_path, .emulator = self.emulator_path, .emulator_game = self.emulator_game_path };
	PlanResult result = launcher::plan_launch(tmem, self.environment, out, paths);
	if (result.outcome == PROBLEM)
	{
		self.message_box("Launch Game", result.problem);
		return;
	}
	LaunchPlan plan = result.ready;
	if (try target = saves::target_for(tmem, self.environment, out))
	{
		if (try running = saves::game_running(tmem, target))
		{
			if (running.len > 0)
			{
				self.message_box("Launch Game", self.fmt_z("%s is already running.", running).str_view());
				return;
			}
		}
	}
	if (plan.note.len > 0) self.write(plan.note);
	if (catch failure = launcher::launch(self.environment, plan))
	{
		self.report_error("Launch Game", error_context::make(failure, "Launch Game").with_detail(self.fmt_z("%s couldn't be started.", plan.program).str_view()));
		return;
	}
	self.write_fmt("Launch Game: started %s (%s).", plan.program, plan.kind.label());
}

<* Points the output folder at the Longshot game's mods folder. `quiet` (the first start): say nothing when Longshot isn't found. *>
fn void App.use_longshot(&self, bool quiet) => @pool()
{
	GameBuild[] builds = longshot::find_builds(tmem, self.environment);
	if (builds.len == 0)
	{
		if (!quiet) self.message_box("Longshot", "No Longshot game was found.\n\nBuild the game with the Longshot launcher first, or choose its mods folder with Browse (the mods folder goes next to longshot.exe in the game folder).");
		return;
	}
	GameBuild build = builds[0];
	String mods = build.mods_folder(tmem);
	if (catch failure = fs::make_path(mods))
	{
		self.write_fmt("Longshot: couldn't create %s: %s", mods, generator::zig_error_name(failure));
		ErrorContext context = error_context::make(failure, "Longshot").with_detail(self.fmt_z("Couldn't create %s", mods).str_view());
		// the first start looks for Longshot by itself: no box then, only the log
		if (quiet)
		{
			self.log_error(context);
		}
		else
		{
			self.report_error("Longshot", context);
		}
		return;
	}
	self.out_in.set_text(self.z(mods));
	self.path_changed(OUTPUT, mods);
	self.write_fmt("Longshot: seeds go to %s (game %s). Older randomizer seeds there are switched off when you generate a new one.", mods, build.name);
	if (builds.len > 1)
	{
		DString others;
		others.init(tmem);
		foreach (index, other : builds[1..])
		{
			if (index > 0) others.append("; ");
			others.append(other.folder);
		}
		self.write_fmt("  Other Longshot games found (choose their mods folder with Browse to use one): %s", others.str_view());
	}
	if (self.game_path.trim(" \t").len == 0)
	{
		String nup = build.nup.len > 0 && fs::is_file(build.nup) ? build.nup : longshot::launcher_nup(tmem, self.environment);
		if (nup.len > 0)
		{
			self.romfs_in.set_text(self.z(nup));
			self.path_changed(GAME, nup);
			self.write_fmt("Longshot: game file taken from the Longshot launcher: %s", nup);
		}
	}
}

// ------------------------------------------------------------------------------------------------- Auto Detect

<* What Auto Detect does with what it found: nothing to use, one folder to use right away, or several to choose from. *>
enum AutoDetectOutcome : char
{
	NONE_FOUND,
	USE_THE_ONLY_ONE,
	LET_THE_PLAYER_CHOOSE,
}

fn AutoDetectOutcome auto_detect_outcome_for(usz found_count)
{
	switch (found_count)
	{
		case 0: return NONE_FOUND;
		case 1: return USE_THE_ONLY_ONE;
		default: return LET_THE_PLAYER_CHOOSE;
	}
}

<*
 Auto Detect (next to the output folder's Browse): looks for every supported game and emulator mods folder
 (platform/modsfolders). One found is used; several are listed in the Auto Detect box to choose from.
*>
fn void on_auto_detect(App* self, Widget sender, String action) @local
{
	self.auto_detect_arena.reset();
	FoundModsFolder[] found = modsfolders::find_mods_folders(&self.auto_detect_arena, self.environment);
	self.auto_detect_found = found;
	switch (auto_detect_outcome_for(found.len))
	{
		case NONE_FOUND:
			self.write("Auto Detect: no game or emulator mods folder was found.");
			self.message_box("Auto Detect", "No game or emulator was found on this computer.\n\nAuto Detect looks for Longshot (stable and Nightly), Triforce, Fritchii and Lichii where they install by default. Build or run the game once first, or choose the mods folder yourself with Browse:\n  - Longshot or Triforce: the mods folder next to the game's program\n  - an emulator: its load/0400486024DEC000 folder");
		case USE_THE_ONLY_ONE:
			self.use_found_mods_folder(found[0]);
		case LET_THE_PLAYER_CHOOSE:
			self.write_fmt("Auto Detect: found %d places seeds can go; choose one in the box.", found.len);
			if (catch failure = auto_detect_box::show(&self.frame, self.window, found))
			{
				self.report_error("Auto Detect", error_context::make(failure, "Auto Detect").with_detail("The list of folders found couldn't be shown (src/ui/pages/auto_detect.xml)"));
			}
	}
}

<* The Auto Detect box's Use This Folder (or a double-click on a row): uses the chosen folder and closes the box. *>
fn void on_auto_detect_use(App* self, Widget sender, String action) @local
{
	usz? row = auto_detect_box::selected_row(sender);
	if (catch row) return;
	if (row >= self.auto_detect_found.len) return;
	auto_detect_box::close(sender);
	self.use_found_mods_folder(self.auto_detect_found[row]);
}

fn void on_auto_detect_cancel(App* self, Widget sender, String action) @local
{
	auto_detect_box::close(sender);
}

<*
 Writes seeds to `found`'s mods folder: makes the folder if the launcher hasn't yet, puts it in the output folder
 field, and fills an empty game field with the launcher's game file.
*>
fn void App.use_found_mods_folder(&self, FoundModsFolder found)
{
	alloc::Allocator frame_memory = &self.frame;
	String description = auto_detect_box::row_text(frame_memory, found).str_view();
	if (catch failure = fs::make_path(found.mods_folder))
	{
		self.write_fmt("Auto Detect: couldn't create %s: %s", found.mods_folder, generator::zig_error_name(failure));
		self.report_error("Auto Detect", error_context::make(failure, "Auto Detect").with_detail(self.fmt_z("Couldn't create the mods folder of %s", description).str_view()));
		return;
	}
	self.out_in.set_text(self.z(found.mods_folder));
	self.path_changed(OUTPUT, found.mods_folder);
	self.write_fmt("Auto Detect: seeds go to %s.", description);
	if (modsfolders::switches_mods_off_by_renaming(frame_memory, found.mods_folder))
	{
		self.write("  Older randomizer seeds there are switched off (renamed with _ in front) when you generate a new one.");
	}
	if (self.game_path.trim(" \t").len > 0) return;
	String game_file = found.game_file;
	if (found.launcher == LONGSHOT_STABLE && !fs::is_file(game_file))
	{
		game_file = longshot::launcher_nup(frame_memory, self.environment);
	}
	if (game_file.len == 0 || !fs::is_file(game_file)) return;
	self.romfs_in.set_text(self.z(game_file));
	self.path_changed(GAME, game_file);
	self.write_fmt("Auto Detect: game file taken from %s: %s", found.launcher.display_name(), game_file);
}

<* The colour roles of the game check's labels (themes::code_colors). *>
enum GameLabelColor : char
{
	SUCCESS,
	MUTED,
	DANGER,
}

<* What the game check shows: its line and the SHA-256 line, and their colours. *>
struct GameCheckView
{
	String text;
	GameLabelColor color;
	String hash_text;
	GameLabelColor hash_color;
}

<* The view of game check `check` (`is_nup`: the game is a .nup file). Texts allocated with `allocator`. *>
fn GameCheckView game_check_view(alloc::Allocator allocator, GameCheck check, bool is_nup)
{
	GameCheckView view;
	if (check.ok)
	{
		String where = is_nup ? "  (from the .nup)" : "  (exefs found next to the romfs folder)";
		view.text = string::format(allocator, "%s%s", check.message, where);
		view.color = SUCCESS;
	}
	else if (check.status == MISSING)
	{
		view.text = check.message;
		view.color = MUTED;
	}
	else
	{
		view.text = check.message[:check.message.index_of_char('\n') ?? check.message.len];
		view.color = DANGER;
	}
	view.hash_text = string::format(allocator, "exefs/main SHA-256: %s", check.sha256.len > 0 ? check.sha256 : "-");
	view.hash_color = check.sha256.len > 0 ? view.color : MUTED;
	return view;
}

fn void set_label_color(Label label, GameLabelColor role) @local
{
	themes::CodeColors colors = themes::code_colors();
	themes::Color color;
	switch (role)
	{
		case SUCCESS: color = colors.success;
		case MUTED: color = colors.muted;
		case DANGER: color = colors.danger;
	}
	label.set_color(color.r, color.g, color.b, color.a);
}

<*
 Hashes exefs/main (in the .nup, or next to the romfs folder) and shows the result (green = supported). The result
 is kept for the same path and modification time, so typing in the field doesn't hash the file again and again.
*>
fn GameCheck App.verify_game(&self)
{
	alloc::Allocator frame_memory = &self.frame;
	String romfs = gamefiles::clean_path(frame_memory, self.romfs_in.get_text().str_view());
	int128? mtime = fs::modified_time(romfs);
	bool has_mtime = @ok(mtime);
	int128 mtime_value = has_mtime ? mtime!! : 0;
	if (!self.has_check || self.check_key != romfs || self.check_has_mtime != has_mtime || self.check_mtime != mtime_value)
	{
		self.check_arena.reset();
		GameCheck? check = gamecheck::check(&self.check_arena, "", romfs);
		if (catch check)
		{
			self.check = { .ok = false, .status = MISSING, .message = "Couldn't read the exefs." };
		}
		else
		{
			self.check = check;
		}
		self.has_check = true;
		self.set_owned(&self.check_key, romfs);
		self.check_mtime = mtime_value;
		self.check_has_mtime = has_mtime;
	}
	GameCheck check = self.check;
	GameCheckView view = game_check_view(frame_memory, check, gamefiles::is_nup(romfs));
	self.game_lab.set_text(self.z(view.text));
	set_label_color(self.game_lab, view.color);
	self.hash_lab.set_text(self.z(view.hash_text));
	set_label_color(self.hash_lab, view.hash_color);
	return check;
}

fn bool App.require_game(&self)
{
	GameCheck check = self.verify_game();
	if (!check.ok)
	{
		// a game that isn't there, or isn't the version the randomizer supports
		fault failure = check.status == MISSING ? gamefiles::FILE_NOT_FOUND : UNSUPPORTED_VERSION;
		self.report_error(check.status != MISSING ? "Game version not supported" : "exefs not found", error_context::make(failure, "Game check").with_detail(check.message));
	}
	return check.ok;
}

fn void on_open_folder(App* self, Widget sender, String action) @local
{
	String out = self.out_in.get_text().str_view().trim(" \t").copy(&self.frame);
	if (out.len == 0 || !fs::is_dir(out))
	{
		self.message_box("Output", "The output folder doesn't exist yet.\nChoose one on the General Settings tab, or generate a seed first.");
		return;
	}
	// started and let go, as Zig's std.process.spawn (nothing waits for the folder window)
	Process? opener = process::spawn({ host::FOLDER_OPENER_COMMAND, out }, process::SpawnOptions.INHERIT_ENV);
	if (catch failure = opener)
	{
		self.report_error("Couldn't open the folder", error_context::make(failure, "Open Folder").with_detail(out));
		return;
	}
	(void)opener.destroy();
}

fn void App.random_seed(&self)
{
	char[10] buffer;
	String seed = generator::random_seed(&buffer);
	self.seed_in.set_text(self.z(seed));
	self.set_owned(&self.seed_text, seed);
}

fn void on_random_seed(App* self, Widget sender, String action) @local
{
	self.random_seed();
}

struct CheckedPaths
{
	String game;
	String out;
}

<* The game and output paths if they are usable (a message box says what is wrong otherwise). *>
fn CheckedPaths? App.check_paths(&self, bool need_out)
{
	alloc::Allocator frame_memory = &self.frame;
	String romfs = gamefiles::clean_path(frame_memory, self.romfs_in.get_text().str_view());
	String out = self.out_in.get_text().str_view().trim(" \t").copy(frame_memory);
	bool is_nup = gamefiles::is_nup(romfs);
	String? found = gamefiles::find_romfs(frame_memory, romfs);
	if (!is_nup && (romfs.len == 0 || !fs::is_dir(romfs) || !@ok(found)))
	{
		String why;
		if (romfs.len == 0)
		{
			why = "No game is chosen yet.";
		}
		else if (!fs::exists(romfs))
		{
			why = self.fmt_z("%s doesn't exist.", romfs).str_view();
		}
		else
		{
			why = self.fmt_z("%s is not the game's .nup file or romfs folder.", romfs).str_view();
		}
		self.report_error("Game", error_context::make(gamefiles::FILE_NOT_FOUND, "Game files").with_detail(self.fmt_z("%s\nChoose your game's .nup file or its extracted romfs folder (a romfs folder holds Pack/ZsDic.pack.zs and a Banc folder).", why).str_view()));
		return NOT_FOUND~;
	}
	if (need_out)
	{
		if (out.len == 0)
		{
			self.message_box("Output", "Choose an output folder.");
			return NOT_FOUND~;
		}
		if (!is_nup)
		{
			String game_absolute = fs::absolute(frame_memory, found!!)!;
			String out_absolute = fs::absolute(frame_memory, out)!;
			if (fs::is_inside(game_absolute, out_absolute))
			{
				self.message_box("Output", "The output folder must not be inside the romfs folder.");
				return NOT_FOUND~;
			}
		}
	}
	return { .game = romfs, .out = out };
}

// --------------------------------------------------------------------------------------------- background

enum JobKind : char
{
	SCAN,
	GENERATE,
	TEST_SEED,
}

struct Job
{
	App* app;
	DynamicArenaAllocator arena;
	JobKind kind;
	String game;
	Request request;
	<* TEST_SEED: the plan's text (in the job's arena); `request` then holds the base settings and the folders *>
	String plan_text;
}

<*
 The Test Seeds tab's Generate Test Seed: the plan made into GoT_<name> on the worker, with the window's
 settings standing in for a plan without a settings string (generator/testseed, as `goggles_cli test` does with
 user_settings.toml).
*>
fn void App.start_test_seed(&self, String plan_text)
{
	CheckedPaths? paths = self.check_paths(true);
	if (catch paths) return;
	if (!self.require_game()) return;
	Settings current = self.current_settings(&self.frame);
	self.set_owned(&self.game_path, paths.game);
	self.set_owned(&self.out_path, paths.out);
	self.save();
	Request request = { .game_path = paths.game, .out_dir = paths.out, .settings = current };
	self.start_job(TEST_SEED, paths.game, &request, plan_text);
}

<* Starts `kind` on the worker (nothing when it is busy). `request`: null for a scan. Everything is copied. *>
fn void App.start_job(&self, JobKind kind, String game, Request* request, String plan_text = "")
{
	if (self.busy) return;
	if (self.has_worker)
	{
		(void)self.worker.join();
		self.has_worker = false;
	}
	Job* job = alloc::new(self.allocator, Job, { .app = self, .kind = kind });
	job.arena.init(self.allocator, 64 * 1024);
	alloc::Allocator arena = &job.arena;
	job.game = game.copy(arena);
	job.plan_text = plan_text.copy(arena);
	if (request) job.request = copy_request(arena, *request, job.game);
	self.busy = true;
	self.generate_button.set_enabled(false);
	$if layout::DEBUG_BUILD:
		self.test_tab.set_busy(true);
	$endif
	if (catch failure = self.worker.create(&worker_thread_main, job))
	{
		self.busy = false;
		self.generate_button.set_enabled(true);
		$if layout::DEBUG_BUILD:
			self.test_tab.set_busy(false);
		$endif
		self.write("ERROR: the worker thread could not be started");
		self.report_error(job_failure_title(job), error_context::make(failure, job_component(job)).with_detail("The worker thread could not be started."));
		free_job(job);
		return;
	}
	self.has_worker = true;
}

<*
 `request` with every text it holds copied into `arena` (the job's), and `game` as its game path: the excluded
 names, restrictions, starting items and a rebuilt test seed's placements. Null Strings stay null.
*>
fn Request copy_request(alloc::Allocator arena, Request request, String game)
{
	Request copy = request;
	copy.game_path = game;
	copy.out_dir = request.out_dir.copy(arena);
	if (request.seed.ptr) copy.seed = request.seed.copy(arena);
	if (request.mod_name.ptr) copy.mod_name = request.mod_name.copy(arena);
	copy.settings.set(EXCLUDED_LOCATIONS, settings::list_value(copy_texts(arena, request.settings.excluded())));
	copy.settings.set(ITEM_RESTRICTIONS, settings::list_value(copy_texts(arena, request.settings.item_restrictions())));
	copy.settings.set(STARTING_INVENTORY, settings::list_value(copy_texts(arena, request.settings.starting_inventory())));
	TestPlacement[] placements = alloc::new_array(arena, TestPlacement, request.test_placements.len);
	foreach (index, placement : request.test_placements)
	{
		placements[index] = { .location = placement.location.copy(arena), .item = placement.item.copy(arena) };
	}
	copy.test_placements = placements;
	copy.given_placements = alloc::clone_slice(arena, request.given_placements);
	if (request.given_placements_note.ptr) copy.given_placements_note = request.given_placements_note.copy(arena);
	copy.remote_items = alloc::clone_slice(arena, request.remote_items);
	foreach (&remote : copy.remote_items) remote.key = remote.key.copy(arena);
	return copy;
}

fn String[] copy_texts(alloc::Allocator allocator, String[] texts) @local
{
	String[] copies = alloc::new_array(allocator, String, texts.len);
	foreach (index, text : texts) copies[index] = text.copy(allocator);
	return copies;
}

<* The part of the randomizer a job is (the error box and the error log). *>
fn String job_component(Job* job)
{
	switch (job.kind)
	{
		case SCAN: return "Game scan";
		case GENERATE: return job.request.rebuild ? "Seed rebuild" : "Seed generation";
		case TEST_SEED: return "Test seed";
	}
}

<* The error box's title when a job fails. *>
fn String job_failure_title(Job* job)
{
	switch (job.kind)
	{
		case SCAN: return "The game couldn't be read";
		case GENERATE: return job.request.rebuild ? "Rebuild failed" : "Generation failed";
		case TEST_SEED: return "Test seed failed";
	}
}

fn void free_job(Job* job) @local
{
	alloc::Allocator allocator = job.app.allocator;
	job.arena.free();
	alloc::free(allocator, job);
}

<* Opens (or re-uses) the scanned game. Runs on the worker. *>
fn bool App.ensure_world(&self, Job* job, Progress* progress)
{
	String game = job.game;
	if (self.world && self.world_path == game) return true;
	if (self.world)
	{
		self.world.free(); // release the previous .nup
		self.world = null;
	}
	if (gamefiles::is_nup(game)) self.queue.push_text(LOG, string::tformat("Reading the game from %s", game));
	World*? opened = world::init(self.allocator, game, progress);
	if (catch failure = opened)
	{
		// every job scans the game first: a failure here is the game's, whatever the job was
		String failure_text = progress.failure_message();
		self.queue.push_failure("The game couldn't be read", error_context::make(failure, "Game scan"), failure_text.len > 0 ? failure_text : game);
		return false;
	}
	self.world = opened;
	self.set_owned(&self.world_path, game);

	World* scanned = opened;
	self.extract_item_icons_once(scanned);
	self.extract_map_images_once(scanned);
	// the location names, sorted, for the exclusion list
	String[] names = alloc::new_array(self.allocator, String, scanned.locations.len());
	foreach (index, &location : scanned.locations) names[index] = location.name.copy(self.allocator);
	fs::sort_names(names);
	self.queue.push({ .kind = LOCATIONS, .list = names });
	self.queue.push({ .kind = LOCATION_AREAS, .list = location_area_list(self.allocator, scanned) });
	self.queue.push({ .kind = ITEMS, .list = item_names_for_restrictions(self.allocator, scanned) });
	$if layout::DEBUG_BUILD:
		// the Test Seeds tab's drop-downs: every string copied, so they outlive this game (teststart::build_catalog)
		CatalogBox* box = alloc::new(self.allocator, CatalogBox, { .allocator = self.allocator });
		box.arena.init(self.allocator, 256 * 1024);
		Catalog? catalog = teststart::build_catalog(&box.arena, scanned);
		if (catch failure = catalog)
		{
			box.free();
			self.queue.push_text(LOG, string::tformat("Test Seeds: the game's names couldn't be read (%s)", generator::zig_error_name(failure)));
		}
		else
		{
			box.catalog = catalog;
			self.queue.push({ .kind = CATALOG, .catalog = box });
		}
	$endif
	self.queue.push_text(LOG, string::tformat("Found %d item locations.", scanned.locations.len()));
	return true;
}

<*
 The Checklist tab's item icons, taken from the scanned game into the cache folder the first time (game/itemicons;
 later scans find them there). Runs on the worker, before the location areas are sent, so the tab finds the icons
 when it hears of the scan. A failure only leaves the tab with its text buttons, so it is said in the log.
*>
fn void App.extract_item_icons_once(&self, World* scanned) => @pool()
{
	String folder = itemicons::cache_folder(tmem, self.environment.app_dir);
	if (itemicons::icons_ready(folder)) return;
	Progress quiet = progress::silent();
	// the workers allocate their pictures at the same time: the program's heap is thread-safe
	usz? written = itemicons::extract_item_icons(self.allocator, scanned, folder, itemicons::MAX_ICON_SIDE, &quiet);
	if (catch failure = written)
	{
		self.queue.push_text(LOG, string::tformat("Checklist: the item icons couldn't be taken from the game (%s); the tracker shows names instead.", generator::zig_error_name(failure)));
		return;
	}
	self.queue.push_text(LOG, string::tformat("Checklist: %d item icons taken from the game.", written));
}

<*
 The in-game overlay's map pictures (its Map window, in development), taken from the scanned game into the cache
 folder the first time (game/mapimages; later scans find them there). A failure only leaves the Map window without
 pictures, so it is said in the log.
*>
fn void App.extract_map_images_once(&self, World* scanned) => @pool()
{
	String folder = mapimages::cache_folder(tmem, self.environment.app_dir);
	if (mapimages::maps_ready(folder)) return;
	Progress quiet = progress::silent();
	// the workers allocate their pictures at the same time: the program's heap is thread-safe
	usz? written = mapimages::extract_map_images(self.allocator, scanned, folder, mapimages::MAX_MAP_SIDE, &quiet);
	if (catch failure = written)
	{
		self.queue.push_text(LOG, string::tformat("Overlay map: the maps couldn't be taken from the game (%s).", generator::zig_error_name(failure)));
		return;
	}
	self.queue.push_text(LOG, string::tformat("Overlay map: %d maps taken from the game.", written));
}

<*
 For the Checklist tab, four strings per location (checklist_tab::LOCATION_FIELD_COUNT): its name, its hint area key
 (generator/hints; "" for none), the actor hashes of its placed object in the stages, in decimal, separated by ","
 ("" for an event, shop or NPC check; Track save looks for them among the save's removed objects), and its logic rule
 as text (logic/rule_text.c3; Reachable only asks it). Allocated with `allocator` (each string and the list).
*>
fn String[] location_area_list(alloc::Allocator allocator, World* scanned)
{
	String[] list = alloc::new_array(allocator, String, scanned.locations.len() * (sz)checklist_tab::LOCATION_FIELD_COUNT);
	usz filled = 0;
	foreach (&location : scanned.locations)
	{
		list[filled++] = location.name.copy(allocator);
		String area = hints::area_of(location);
		list[filled++] = (area.ptr ? area : "").copy(allocator);
		@pool()
		{
			DString object_keys;
			object_keys.init(tmem);
			foreach (stage_ref : location.stage_refs)
			{
				if (object_keys.len() > 0) object_keys.append_char(',');
				object_keys.appendf("%d", stage_ref.hash);
			}
			list[filled++] = object_keys.str_view().copy(allocator);
		};
		list[filled++] = fill::location_rule_for(location, &scanned.items).to_text(allocator);
	}
	return list;
}

<*
 The drop-down's items for Item Restrictions: every check's own item except junk, and the Progressive lines, by the
 names the spoiler log uses, sorted ignoring letter case (a stable sort, as Zig's std.mem.sort), each once.
 Allocated with `allocator`.
*>
fn String[] item_names_for_restrictions(alloc::Allocator allocator, World* scanned) => @pool()
{
	List{String} names;
	names.init(tmem);
	HashMap{String, bool} seen;
	seen.init(tmem);
	foreach (&location : scanned.locations)
	{
		String key = scanned.items.name(location.vanilla);
		if (world::is_junk_name(key)) continue;
		String display_name = scanned.item_name_by_id(tmem, location.vanilla);
		if (seen.has_key(display_name)) continue;
		seen.set(display_name, true);
		names.push(display_name);
	}
	foreach (&chain : progressive::chains)
	{
		if (seen.has_key(chain.display_name)) continue;
		seen.set(chain.display_name, true);
		names.push(chain.display_name);
	}
	String[] sorted = names.array_view();
	sort::mergesort(sorted, &compare_ignoring_case, buffer_allocator: tmem);
	String[] result = alloc::new_array(allocator, String, sorted.len);
	foreach (index, name : sorted) result[index] = name.copy(allocator);
	return result;
}

fn int compare_ignoring_case(String first, String second) @local => teststart::order_ignoring_case(first, second);

fn int worker_thread_main(void* context) @local
{
	Job* job = context;
	// why: C3 makes scratch memory (tmem) only on the main thread, and the scan and the generator use it
	@pool_init(mem, 64 * 1024)
	{
		worker_main(job);
	};
	return 0;
}

fn void worker_main(Job* job) @local
{
	App* self = job.app;
	defer
	{
		self.queue.push({ .kind = IDLE });
		free_job(job);
	}
	Progress progress = { .context = &self.queue, .write_fn = &queue_line };
	if (!self.ensure_world(job, &progress)) return;
	switch (job.kind)
	{
		case SCAN:
			self.queue.push_text(LOG, "Scan complete.");
		case TEST_SEED:
			alloc::Allocator arena = &job.arena;
			Problem problem;
			Prepared? prepared = testseed::prepare(arena, job.plan_text, job.request.settings, job.request.game_path, job.request.out_dir, &problem);
			if (catch failure = prepared)
			{
				String detail = failure == testseed::INVALID_PLAN ? string::tformat("test plan: %s", problem.message) : "";
				self.queue.push_failure(job_failure_title(job), error_context::make(failure, "Test seed"), detail);
				return;
			}
			foreach (note : prepared.notes) self.queue.push_text(LOG, note);
			Result? made = generator::generate(self.allocator, arena, self.environment, prepared.request, self.world, &progress);
			if (catch failure = made)
			{
				self.queue.push_failure(job_failure_title(job), error_context::make(failure, "Test seed"), progress.failure_message());
				return;
			}
			self.queue.push_text(LOG, string::tformat("Test seed %s written to %s. Start a NEW game in it to get the test start.", made.seed, made.mod_root));
			self.push_done(made);
		case GENERATE:
			Result? made = generator::generate(self.allocator, &job.arena, self.environment, job.request, self.world, &progress);
			if (catch failure = made)
			{
				self.queue.push_failure(job_failure_title(job), error_context::make(failure, job_component(job)), progress.failure_message());
				return;
			}
			self.push_done(made);
	}
}

<* The DONE message for a made seed: its seed, mod root and settings string (copied). *>
fn void App.push_done(&self, Result made)
{
	String[] list = alloc::new_array(self.allocator, String, 3);
	list[0] = made.seed.copy(self.allocator);
	list[1] = made.mod_root.copy(self.allocator);
	list[2] = made.settings_string.copy(self.allocator);
	self.queue.push({ .kind = DONE, .list = list });
}

<*
 Scans the game without asking anything (the Checklist tab's areas): true when the scan started. Nothing happens
 while the worker is busy, when the game was scanned already, or when the game's path isn't usable.
*>
fn bool App.start_quiet_scan(&self)
{
	if (self.busy || self.world) return false;
	if (!self.verify_game().ok) return false;
	String romfs = gamefiles::clean_path(&self.frame, self.romfs_in.get_text().str_view());
	if (romfs.len == 0) return false;
	self.start_job(SCAN, romfs, null);
	return self.busy;
}

fn void on_scan(App* self, Widget sender, String action) @local
{
	CheckedPaths? paths = self.check_paths(false);
	if (catch paths) return;
	if (!self.require_game()) return;
	self.start_job(SCAN, paths.game, null);
}

fn void on_generate(App* self, Widget sender, String action) @local
{
	CheckedPaths? paths = self.check_paths(true);
	if (catch paths) return;
	if (!self.require_game()) return;
	// mods switched on in the Mod Manager that conflict stop the seed here (the resolver opens)
	if (!mod_manager_tab::allows_generation(self)) return;
	alloc::Allocator frame_memory = &self.frame;
	Settings current = self.current_settings(frame_memory);
	// why: every Generate makes a new seed. A seed number that was already made (this session, or a seed folder in
	// the output folder) gets a new random number instead, so the earlier seed's mod is never overwritten. A number
	// typed in that wasn't made yet (someone else's seed, say) is used as it is.
	String typed_seed = self.seed_in.get_text().str_view().trim(" \t");
	if (typed_seed.len > 0 && self.seed_used(typed_seed))
	{
		ZString old_seed = self.z(typed_seed);
		self.random_seed();
		self.write_fmt("New seed number %s (seed %s is already made).", self.seed_text, old_seed);
	}
	String seed = self.seed_in.get_text().str_view().trim(" \t").copy(frame_memory);
	// the folder is always GoT_<seed> (the generator names it): the seed number is new, so it is never taken
	self.set_owned(&self.game_path, paths.game);
	self.set_owned(&self.out_path, paths.out);
	// the Cosmetics section's "New Navi and tunic colors for every seed": rolled before the save, so
	// user_settings.toml and the swatches keep this seed's colors
	cosmetics_tab::colors_for_new_seed(self);
	self.save();
	Request request = {
		.game_path = paths.game,
		.out_dir = paths.out,
		.settings = current,
		.seed = seed.len > 0 ? seed : (String){},
		.exefs = "",
		.cosmetics = self.cosmetics_tab.cosmetics,
		.has_cosmetics = true,
	};
	self.start_job(GENERATE, paths.game, &request);
}

<* The log's line for a failed job: its detail's first line, else the part and the fault (Zig's error name). *>
fn String failure_log_line(alloc::Allocator allocator, ErrorContext context, String detail)
{
	String first_line = detail[:detail.index_of_char('\n') ?? detail.len];
	if (first_line.len > 0) return string::format(allocator, "ERROR: %s", first_line);
	DString error_name;
	error_name.init(allocator);
	error_log::append_zig_error_name(&error_name, context.failure);
	return string::format(allocator, "ERROR: %s (%s)", context.component, error_name.str_view());
}

<* The timer on the UI thread. *>
fn void on_poll_timer(Id timer, void* context) @local
{
	App* self = context;
	self.poll();
}

<* The UI thread's pump: the tabs' timers, the working bar, and the worker's messages. *>
fn void App.poll(&self)
{
	self.frame.reset();
	checklist_tab::update(self, { .kind = TIMER_TICKED });
	cosmetics_tab::update(self, { .kind = TIMER_TICKED });
	mod_manager_tab::update(self, { .kind = TIMER_TICKED });
	self.seed_list.view();
	$if layout::ARCHIPELAGO_TAB:
		archipelago_tab::update(self, { .kind = TIMER_TICKED });
	$endif
	$if layout::DEBUG_BUILD:
		ui_script::tick(self);
	$endif
	if (self.busy)
	{
		// a gentle back-and-forth "working" bar
		self.phase += 0.08f;
		self.progress_bar.set_value(0.5f + 0.5f * math::sin(self.phase));
	}
	List{WorkerMessage} messages;
	messages.init(self.allocator);
	defer messages.free();
	self.queue.take_all(&messages);
	foreach (&message : messages)
	{
		defer self.queue.free_message(*message);
		self.take_message(message);
	}
}

<* One message from the worker (it is freed after). *>
fn void App.take_message(&self, WorkerMessage* message)
{
	switch (message.kind)
	{
		case LOG:
			self.write(message.text);
		case LOCATIONS:
			// the pickers drop their rows first: the old names and labels go
			self.excl_picker.set_items({}, {});
			self.restrict_loc_picker.set_items({}, {});
			self.restrict_item_picker.set_items({}, {});
			self.picker_arena.reset();
			self.free_locations();
			// the names now belong to the window: the message must not free them
			self.locations = message.list;
			message.list = {};
			self.fill_location_pickers();
			self.fill_restriction_items();
			self.fill_exclusions();
		case LOCATION_AREAS:
			checklist_tab::take_location_areas(self, message.list);
		case CATALOG:
			$if layout::DEBUG_BUILD:
				if (message.catalog)
				{
					// the box now belongs to the tab
					self.test_tab.take_catalog(self, message.catalog);
					message.catalog = null;
				}
			$endif
		case ITEMS:
			self.free_item_names();
			// the names now belong to the window: the message must not free them
			self.item_names = message.list;
			message.list = {};
			self.fill_restriction_items();
		case DONE:
			String seed = message.list[0];
			self.seed_in.set_text(self.z(seed));
			self.set_owned(&self.last_seed, seed);
			self.set_owned(&self.seed_text, seed);
			self.progress_bar.set_value(1.0f);
			self.write_fmt("Seed %s written to %s", seed, message.list[1]);
			if (self.next_seed_without_box)
			{
				self.next_seed_without_box = false;
			}
			else
			{
				self.message_box("Mod created", self.fmt_z("%s\n\nSettings string:\n%s", message.list[1], message.list[2]).str_view());
			}
			self.fill_seeds();
			// the new seed joins the Mod Manager's list (merged with the mods switched on there)
			mod_manager_tab::adopt_new_seed(self, message.list[1]);
		case FAILED:
			self.next_seed_without_box = false;
			ErrorContext context = message.has_error_context ? message.error_context : error_context::make(GENERATION_FAILED, "Seed generation");
			context = context.with_detail(message.text);
			self.write(failure_log_line(&self.frame, context, message.text));
			self.progress_bar.set_value(0.0f);
			self.report_error(message.failure_title.len > 0 ? message.failure_title : "Generation failed", context);
		case IDLE:
			self.busy = false;
			self.generate_button.set_enabled(true);
			$if layout::DEBUG_BUILD:
				self.test_tab.set_busy(false);
			$endif
	}
}

// --------------------------------------------------------------------------------------- seeds and saves

<* The label over the seed list for `target` (seeds in `out`; `save_dirs_text` the game's save folders, joined). *>
fn String saves_label_text(alloc::Allocator allocator, SaveTarget target, String out)
{
	String where = target.save_dirs.len > 0 ? join_texts(allocator, ", ", target.save_dirs) : "none yet (the game hasn't saved)";
	String text = string::format(allocator, "%s seeds in %s.  Game saves: %s", target.kind.label(), out, where);
	if (target.note.len > 0) return string::format(allocator, "WARNING: %s.  %s", target.note, text);
	return text;
}

<* `texts` joined with `separator` (Zig: std.mem.join). *>
fn String join_texts(alloc::Allocator allocator, String separator, String[] texts)
{
	DString joined;
	joined.init(allocator);
	foreach (index, text : texts)
	{
		if (index > 0) joined.append(separator);
		joined.append(text);
	}
	return joined.str_view();
}

const ZString NO_SEED_TARGET_TEXT = "Choose a Longshot or Triforce mods folder or an emulator's load/0400486024DEC000 folder as the output folder to see its seeds (Auto Detect, next to Browse, finds them).";

fn void App.fill_seeds(&self) => @pool()
{
	// the seed list changes when a seed is made, played, rebuilt or deleted: the Checklist follows the seed switched
	// on, and the Mod Manager the seeds' folders (they are renamed when switched)
	defer checklist_tab::update(self, { .kind = ACTIVE_SEED_MAY_HAVE_CHANGED });
	defer mod_manager_tab::seeds_may_have_changed(self);
	String out = self.out_path.trim(" \t");
	SaveTarget? target = out.len > 0 ? saves::target_for(tmem, self.environment, out) : NOT_FOUND~;
	if (catch target)
	{
		self.saves_lab.set_text(NO_SEED_TARGET_TEXT);
		self.seed_list.update({ .kind = SEEDS_LOADED });
		return;
	}
	self.saves_lab.set_text(self.z(saves_label_text(tmem, target, out)));
	self.seed_list.update({ .kind = SEEDS_LOADED, .rows = seed_list_rows(tmem, target) });
}

<* The seed list's rows for `target`: every seed folder, newest first, with whether the game's saves are its own. *>
fn SeedListRow[] seed_list_rows(alloc::Allocator allocator, SaveTarget target)
{
	String[] owners = save_owners(allocator, target);
	SaveTargetSeed[] seeds = saves::seeds(allocator, target);
	List{SeedListRow} rows;
	rows.init(allocator, seeds.len);
	foreach (seed : seeds)
	{
		bool saves_in_game = false;
		foreach (owner : owners) if (owner == seed.name) saves_in_game = true;
		rows.push({ .seed_name = seed.name, .folder = seed.folder, .switched_on = seed.on, .saves_in_game = saves_in_game });
	}
	return rows.array_view();
}

<* The seeds the game's save folders belong to now (their markers). *>
fn String[] save_owners(alloc::Allocator allocator, SaveTarget target)
{
	List{String} owners;
	owners.init(allocator);
	foreach (save_dir : target.save_dirs)
	{
		if (try owner = saves::owner(allocator, save_dir)) owners.push(owner);
	}
	return owners.array_view();
}

fn void on_refresh_seeds(App* self, Widget sender, String action) @local
{
	self.fill_seeds();
}

<* A seed row's Play, Rebuild or Delete button (seeds.row.*: the row rides on the button). *>
fn void on_seed_row_button(App* self, Widget sender, String action) @local
{
	usz row;
	if (!sender.is_valid() || !seed_list::row_index_of_button(sender, &row)) return;
	SeedListMessageKind kind;
	switch (action)
	{
		case "seeds.row.play": kind = PLAY_PRESSED;
		case "seeds.row.rebuild": kind = REBUILD_PRESSED;
		case "seeds.row.delete": kind = DELETE_PRESSED;
		default: return;
	}
	self.run_seed_list_command(self.seed_list.update({ .kind = kind, .row = row }));
}

<* Does what the seed list's update asked for. *>
fn void App.run_seed_list_command(&self, SeedListCommand command)
{
	if (command.kind == NOTHING) return;
	// why copies: playing, rebuilding or deleting reads the seeds again, which replaces the rows the command points into
	alloc::Allocator frame_memory = &self.frame;
	String seed_name = command.seed_name.copy(frame_memory);
	String folder = command.folder.copy(frame_memory);
	switch (command.kind)
	{
		case NOTHING:
			return;
		case PLAY_SEED:
			self.play_seed_named(seed_name);
		case REBUILD_SEED:
			self.rebuild_seed_named(seed_name);
		case ASK_TO_DELETE:
			if (self.busy) return;
			SeedListRow* row = self.seed_list.row_of_folder(folder);
			String question = seed_list::delete_question_text(frame_memory, seed_name, row != null && row.switched_on,
				row != null && row.saves_in_game);
			bool confirmed = self.seed_list.auto_confirm
				|| raven::message_box(self.window, "Remove Seed", self.z(question), MessageButtons.YES_NO) == MessageResult.YES;
			self.run_seed_list_command(self.seed_list.update({ .kind = DELETE_ANSWERED, .confirmed = confirmed }));
		case DELETE_SEED:
			self.delete_seed_folder(seed_name, folder);
	}
}

<*
 Remove Seed, after the player said yes: seed `seed_name` (its folder `folder`) is removed safely (saves::remove_seed):
 its save slots in the game, when they are its own, are copied into its folder and leave the game; the folder goes to
 the Recycle Bin; Longshot Nightly's mod list forgets it. Everything is checked again there first, since the disk may
 have changed since the list was read (the folder still one of the target's seeds, the game closed).
*>
fn void App.delete_seed_folder(&self, String seed_name, String folder) => @pool()
{
	if (self.busy) return;
	SaveTarget? target = saves::target_for(tmem, self.environment, self.out_path.trim(" \t"));
	if (catch target) return;
	SaveMessages messages;
	messages.init(tmem);
	defer self.fill_seeds();
	if (catch failure = saves::remove_seed(tmem, target, seed_name, folder, &recycle_bin::move_to_recycle_bin, &messages))
	{
		foreach (line : messages.lines) self.write(line);
		String detail = failure == saves::SAVE_FAILED ? messages.failure : recycle_bin::failure_text(failure);
		self.report_error("Remove Seed", error_context::make(failure, "Seed remove").with_detail(detail));
		return;
	}
	foreach (line : messages.lines) self.write(line);
	self.write(seed_list::deleted_log_text(tmem, seed_name));
	self.seed_list.update({ .kind = SEED_DELETED, .folder = folder });
}

<*
 Rebuild Seed (a seed row's circle of arrows): makes seed `name` again with this release (its own seed number,
 settings string and folder), so a fix reaches a seed already being played: the items stay where they were and its
 saves still fit. The window's own settings aren't used, except those kept outside the settings string.
*>
fn void App.rebuild_seed_named(&self, String name)
{
	if (self.busy) return;
	CheckedPaths? paths = self.check_paths(true);
	if (catch paths) return;
	if (!self.require_game()) return;
	alloc::Allocator frame_memory = &self.frame;
	SaveTarget? target = saves::target_for(frame_memory, self.environment, paths.out);
	if (catch target) return;
	String seed_name = name.copy(frame_memory);
	String? folder = saves::seed_folder(frame_memory, target, seed_name);
	if (catch folder)
	{
		self.message_box("Rebuild Seed", "That seed's folder wasn't found; click Refresh.");
		return;
	}
	RebuildCheck? check = generator::check_rebuild(frame_memory, folder);
	if (catch failure = check)
	{
		self.report_error("Rebuild Seed", error_context::make(failure, "Seed rebuild").with_detail(folder));
		return;
	}
	switch (check.state)
	{
		case READY:
			break;
		case NOT_A_SEED:
			self.message_box("Rebuild Seed", self.fmt_z("%s has no readable settings.txt, so it can't be made again.", folder).str_view());
			return;
		case OTHER_PLACEMENTS:
			self.message_box("Rebuild Seed", generator::placement_mismatch_message(frame_memory, seed_name, check.info));
			return;
	}
	SeedInfo info = check.info;
	Settings? read_settings = settings::from_string(frame_memory, info.settings_string);
	if (catch failure = read_settings)
	{
		self.report_error("Rebuild Seed", error_context::make(failure, "Seed rebuild").with_detail("That seed's settings string can't be read by this version."));
		return;
	}
	Settings rebuilt_settings = read_settings;
	settings::keep_settings_outside_string(&rebuilt_settings, &self.st);
	TestPlacement[]? test_placements = seedinfo::parse_test_placements(frame_memory, info.test_placements);
	if (catch failure = test_placements)
	{
		self.report_error("Rebuild Seed", error_context::make(failure, "Seed rebuild").with_detail("That seed's test placements can't be read."));
		return;
	}
	// why: a switched-off seed is switched on first, so the rebuild goes into its own folder (with its stored saves)
	// and not into a new one next to it
	SaveMessages messages;
	messages.init(frame_memory);
	String? active_folder = saves::switch_on(frame_memory, target, seed_name, &messages);
	if (catch failure = active_folder)
	{
		self.report_error("Rebuild Seed", error_context::make(failure, "Seed saves").with_detail(messages.failure.len > 0 ? messages.failure : "The seed couldn't be switched on."));
		self.fill_seeds();
		return;
	}
	self.write_fmt("Rebuilding %s (seed %s, made by %s) with %s: same items and places, this version's fixes.", seed_name, info.seed, info.release, version::RELEASE_VERSION);
	self.set_owned(&self.game_path, paths.game);
	self.set_owned(&self.out_path, paths.out);
	self.save();
	Request request = {
		.game_path = paths.game,
		.out_dir = fs::dirname(active_folder),
		.settings = rebuilt_settings,
		.seed = info.seed,
		.mod_name = fs::basename(active_folder),
		.exefs = "",
		.test_placements = test_placements,
		.rebuild = true,
		// why the window's colors and not the seed's cosmetics.toml: Rebuild Seed is how an existing seed gets new
		// colors (same items); the seed folder's cosmetics.toml is written again with them
		.cosmetics = self.cosmetics_tab.cosmetics,
		.has_cosmetics = true,
	};
	self.start_job(GENERATE, paths.game, &request);
}

<*
 Play This Seed for seed `seed_name` (GoT_<seed>, or a legacy GogglesOfTruth_<seed>): the only seed switched on, its saves switched to (a
 seed row's Play arrow, and a seed ticked on the Mod Manager tab).
*>
fn void App.play_seed_named(&self, String seed_name) => @pool()
{
	if (self.busy) return;
	SaveTarget? target = saves::target_for(tmem, self.environment, self.out_path.trim(" \t"));
	if (catch target) return;
	String name = seed_name.copy(tmem);
	SaveMessages messages;
	messages.init(tmem);
	// every seed keeps its own save slots (Per-Seed Saves was a setting until 0.8.6)
	if (catch failure = saves::play(tmem, self.environment, target, name, &messages))
	{
		self.report_error("Play This Seed", error_context::make(failure, "Seed saves").with_detail(messages.failure.len > 0 ? messages.failure : "The seed couldn't be switched on."));
		self.fill_seeds();
		return;
	}
	self.write_fmt("Playing %s (every other seed switched off)", name);
	foreach (line : messages.lines) self.write_fmt("Per-seed saves: %s", line);
	self.fill_seeds();
	String joined = join_texts(tmem, "\n", messages.lines.array_view());
	self.message_box("Play This Seed", self.fmt_z("%s is switched on.\n\n%s", name, joined).str_view());
}

// ------------------------------------------------------------------------------------------------- theme

fn void on_theme_picked(void* context) @local
{
	App* self = context;
	usz index = self.theme_picker.chosen_index();
	if (index == search_picker::NOTHING_CHOSEN) return;
	if (index == self.theme_index) return;
	self.theme_index = index;
	self.apply_window_theme();
	if (self.loaded) self.save();
}

<* Applies the chosen theme, then sets again what the code colours itself with the theme's colours. *>
fn void App.apply_window_theme(&self)
{
	themes::apply_theme(themes::THEMES[self.theme_index]);
	foreach (picker : self.all_pickers()) picker.refresh_colors();
	// another look has other button heights
	foreach (button : (SegmentButton*[]){ &self.open_folder_button, &self.launch_game_button, &self.generate_button })
	{
		button.apply_shape();
	}
	$if layout::DEBUG_BUILD:
		self.test_tab.refresh_picker_colors();
	$endif
	self.verify_game();
}

// ------------------------------------------------------------------------------------------------- bottom frame

<* What can happen to the bottom frame (presets, settings string, progress and log). Zig: BottomFrameMessage. *>
enum BottomFrameMessageKind : char
{
	<* the Hide/Show button in the frame's header was pressed *>
	TOGGLE_PRESSED,
	<* user_settings.toml was read: `collapsed` says whether the frame was folded when the window was last used *>
	COLLAPSED_STATE_LOADED,
}

struct BottomFrameMessage
{
	BottomFrameMessageKind kind;
	bool collapsed;
}

<* Update (pure): the frame's folded state after `message`. *>
fn bool bottom_frame_collapsed_after(bool collapsed, BottomFrameMessage message)
{
	switch (message.kind)
	{
		case TOGGLE_PRESSED: return !collapsed;
		case COLLAPSED_STATE_LOADED: return message.collapsed;
	}
}

<* The Hide/Show button's text: ▸ folded (Show opens it), ▾ open (Hide folds it), like the Checklist's areas. *>
fn ZString bottom_frame_toggle_text(bool collapsed) => collapsed ? "▸ Show" : "▾ Hide";

fn void on_bottom_frame_toggle_pressed(App* self, Widget sender, String action) @local
{
	self.update_bottom_frame({ .kind = TOGGLE_PRESSED });
}

<* Update: changes the frame's model for `message`, saves a change the player made, then shows the frame again. *>
fn void App.update_bottom_frame(&self, BottomFrameMessage message)
{
	self.bottom_frame_collapsed = bottom_frame_collapsed_after(self.bottom_frame_collapsed, message);
	if (message.kind == TOGGLE_PRESSED && self.loaded) self.save();
	self.view_bottom_frame();
}

<* View: the frame's rows shown or folded away, and the button saying what pressing it does next. *>
fn void App.view_bottom_frame(&self)
{
	self.bottom_frame_body.set_visibility(self.bottom_frame_collapsed ? Visibility.COLLAPSED : Visibility.VISIBLE);
	self.bottom_frame_toggle.set_text(bottom_frame_toggle_text(self.bottom_frame_collapsed));
}

// ---------------------------------------------------------------------------------------- user_settings.toml

<* Writes user_settings.toml. True when it was saved. *>
fn bool App.save(&self) => @pool()
{
	Settings current = self.current_settings(tmem);
	Paths paths = {
		.game = self.game_path,
		.output = self.out_path,
		.longshot = self.longshot_path,
		.emulator = self.emulator_path,
		.emulator_game = self.emulator_game_path,
	};
	usersettings::App options = {
		.theme = themes::THEMES[self.theme_index].value,
		.bottom_frame_collapsed = self.bottom_frame_collapsed,
		.cosmetics = self.cosmetics_tab.cosmetics,
		.new_navi_and_tunic_colors_each_seed = self.cosmetics_tab.new_navi_and_tunic_colors_each_seed,
	};
	if (catch failure = usersettings::save(self.environment, &current, paths, options))
	{
		self.warn_settings_not_saved(error_context::make(failure, "Settings"));
		return false;
	}
	return true;
}

<* The settings are saved on every change: a file that can't be written is shown once, then only logged. *>
fn void App.warn_settings_not_saved(&self, ErrorContext context)
{
	ErrorContext with_file = context.with_detail("user_settings.toml (next to the program) couldn't be saved: your settings will be lost when the window closes.");
	if (self.save_warned)
	{
		self.log_error(with_file);
		return;
	}
	self.save_warned = true;
	DString error_name;
	error_name.init(&self.frame);
	error_log::append_zig_error_name(&error_name, context.failure);
	self.write_fmt("Couldn't save user_settings.toml: %s", error_name.str_view());
	self.report_error("Couldn't save your settings", with_file);
}
