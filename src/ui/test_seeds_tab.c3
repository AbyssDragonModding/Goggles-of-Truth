// STUB: replaced by the TestSeedsTab translation (row 120, Zig src/ui/TestSeedsTab.zig).
//
// Only the API the window (src/ui/app.c3) calls, so the window builds and runs while the tab is translated. Every
// function body is a placeholder. The window uses the tab in Debug builds only (layout::DEBUG_BUILD: its page,
// pages/test_seeds.xml, is in the Debug window only). The API and the Zig -> C3 call shapes are written down in the
// shared notes (app-notes.md); the tab's translation keeps these names and parameters and fills them in.
module goggles::ui::test_seeds_tab;
import raven, goggles::ui::app;

struct TestSeedsTab
{
	alloc::Allocator allocator;
}

<* Zig: init(gpa, root) App.AppError!TestSeedsTab. A fault is app::WINDOW_FAILED (made with app::fail). *>
fn void? TestSeedsTab.init(&self, alloc::Allocator allocator, Widget root)
{
	// STUB: replaced by the TestSeedsTab translation
	*self = { .allocator = allocator };
}

<* Zig: deinit. *>
fn void TestSeedsTab.free(&self)
{
	// STUB: replaced by the TestSeedsTab translation
}

<* Zig: bindActions(app). *>
fn void bind_actions(App* app)
{
	// STUB: replaced by the TestSeedsTab translation
}

<* Zig: setBusy(busy): the window's worker started (true) or finished (false). *>
fn void TestSeedsTab.set_busy(&self, bool busy)
{
	// STUB: replaced by the TestSeedsTab translation
}

<*
 Zig: takeCatalog(app, catalog_arena, catalog). The tab takes the box (its arena holds every string of
 `box.catalog`) and frees it with `box.free()` when it replaces or drops the catalog.
*>
fn void TestSeedsTab.take_catalog(&self, App* app, CatalogBox* box)
{
	// STUB: replaced by the TestSeedsTab translation (the stub drops the catalog at once)
	box.free();
}

<* Zig: `for (self.test_tab.allPickers()) |p| p.refreshColors();` (the window's theme changed). *>
fn void TestSeedsTab.refresh_picker_colors(&self)
{
	// STUB: replaced by the TestSeedsTab translation
}
