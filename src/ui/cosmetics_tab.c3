// STUB: replaced by the CosmeticsTab translation (row 117, Zig src/ui/CosmeticsTab.zig).
//
// Only the API the window (src/ui/app.c3) calls, so the window builds and runs while the tab is translated. Every
// function body is a placeholder. The API and the Zig -> C3 call shapes are written down in the shared notes
// (app-notes.md); the tab's translation keeps these names and parameters and fills them in.
module goggles::ui::cosmetics_tab;
import raven, goggles::ui::app, goggles::settings::cosmetics;

<*
 What can happen to the tab (Zig: CosmeticsTab.Message). The window sends only TIMER_TICKED; the tab's translation
 adds its other kinds (and their payload fields) here.
*>
enum CosmeticsMessageKind : char
{
	<* the window's timer (every 0.1 s) *>
	TIMER_TICKED,
}

struct CosmeticsMessage
{
	CosmeticsMessageKind kind;
}

struct CosmeticsTab
{
	<*
	 The colors every new seed (and every Rebuild Seed) gets, and user_settings.toml's [cosmetics]: the window reads
	 this field (Zig `cosmetics: Cosmetics = .{}`, so it starts as cosmetics::GAME_DEFAULTS).
	*>
	Cosmetics cosmetics;
}

<* Zig: init(gpa, window, root) App.AppError!CosmeticsTab. A fault is app::WINDOW_FAILED (made with app::fail). *>
fn void? CosmeticsTab.init(&self, alloc::Allocator allocator, Window window, Widget root)
{
	// STUB: replaced by the CosmeticsTab translation
	*self = { .cosmetics = cosmetics::GAME_DEFAULTS };
}

<* Not in Zig (its window never freed the tab): releases what the tab holds. Called once, after save_before_closing. *>
fn void CosmeticsTab.free(&self)
{
	// STUB: replaced by the CosmeticsTab translation
}

<* Zig: bindActions(app, saved_cosmetics): user_settings.toml's [cosmetics] become the tab's colors. *>
fn void bind_actions(App* app, Cosmetics saved_cosmetics)
{
	// STUB: replaced by the CosmeticsTab translation
	app.cosmetics_tab.cosmetics = saved_cosmetics;
}

<* Zig: saveBeforeClosing(app). *>
fn void save_before_closing(App* app)
{
	// STUB: replaced by the CosmeticsTab translation
}

<* Zig: update(app, message). *>
fn void update(App* app, CosmeticsMessage message)
{
	// STUB: replaced by the CosmeticsTab translation
}
