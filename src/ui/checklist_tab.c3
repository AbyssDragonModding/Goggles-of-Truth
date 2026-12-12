// STUB: replaced by the ChecklistTab translation (row 116, Zig src/ui/ChecklistTab.zig).
//
// Only the API the window (src/ui/app.c3) calls, so the window builds and runs while the tab is translated. Every
// function body is a placeholder that does nothing. The API and the Zig -> C3 call shapes are written down in the
// shared notes (app-notes.md); the tab's translation keeps these names and parameters and fills them in.
module goggles::ui::checklist_tab;
import raven, goggles::ui::app;

<*
 What can happen to the tab (Zig: ChecklistTab.Message). The window sends only TIMER_TICKED and
 ACTIVE_SEED_MAY_HAVE_CHANGED; the tab's translation adds its other kinds (and their payload fields) here.
*>
enum ChecklistMessageKind : char
{
	<* the window's timer (every 0.1 s) *>
	TIMER_TICKED,
	<* the tab was opened, or the seed list changed: load the seed switched on if it's another one *>
	ACTIVE_SEED_MAY_HAVE_CHANGED,
}

struct ChecklistMessage
{
	ChecklistMessageKind kind;
}

struct ChecklistTab
{
	alloc::Allocator allocator;
}

<* Zig: init(gpa, root) App.AppError!ChecklistTab. A fault is app::WINDOW_FAILED (made with app::fail). *>
fn void? ChecklistTab.init(&self, alloc::Allocator allocator, Widget root)
{
	// STUB: replaced by the ChecklistTab translation
	*self = { .allocator = allocator };
}

<* Zig: deinit. *>
fn void ChecklistTab.free(&self)
{
	// STUB: replaced by the ChecklistTab translation
}

<* Zig: saveBeforeClosing(app). Called while the window closes, before `free`. *>
fn void save_before_closing(App* app)
{
	// STUB: replaced by the ChecklistTab translation
}

<* Zig: bindActions(app, tabs). `tabs` is main.xml's TabView "tabs". *>
fn void bind_actions(App* app, TabView tabs)
{
	// STUB: replaced by the ChecklistTab translation
}

<* Zig: update(app, message). *>
fn void update(App* app, ChecklistMessage message)
{
	// STUB: replaced by the ChecklistTab translation
}

<*
 Zig: takeLocationAreas(app, location_triples). Three strings per location (name, hint area key or "", object hashes
 joined by ","; app::location_area_list). The strings stay the caller's: copy what is kept.
*>
fn void take_location_areas(App* app, String[] location_triples)
{
	// STUB: replaced by the ChecklistTab translation
}
