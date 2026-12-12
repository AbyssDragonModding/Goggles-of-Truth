// STUB: replaced by the ModManagerTab translation (row 119, Zig src/ui/ModManagerTab.zig).
//
// Only the API the window (src/ui/app.c3) and the UI scripts (src/ui/ui_script.c3) use, so the window builds and runs
// while the tab is translated. Every function body is a placeholder. The API and the Zig -> C3 call shapes are written
// down in the shared notes (app-notes.md); the tab's translation keeps these names and parameters and fills them in.
//
// Zig's UiScript read the tab's fields directly (mod_rows, conflict_rows, install_chooser, rename_input, ...). In C3
// it asks through the small methods at the end of this file instead, so the tab is free to choose its own field types.
module goggles::ui::mod_manager_tab;
import raven, goggles::ui::app, goggles::ui::mod_install_chooser, goggles::platform::env;

<*
 What can happen to the tab (Zig: ModManagerTab.Message). The window sends only TIMER_TICKED; the tab's translation
 adds its other kinds (and their payload fields) here.
*>
enum ModManagerMessageKind : char
{
	<* the window's timer (every 0.1 s) *>
	TIMER_TICKED,
}

struct ModManagerMessage
{
	ModManagerMessageKind kind;
}

excuse NO_WINNER, NO_MANAGER;

struct ModManagerTab
{
	alloc::Allocator allocator;
	<* a job of the tab runs on its worker (the UI scripts' wait_idle waits for it) *>
	bool job_running;
	<* the tab's yes/no questions answer yes by themselves (the UI scripts' auto_confirm) *>
	bool auto_confirm;
	<* the box holding one row per mod (main.xml's mod list; the UI scripts look for widgets in its children) *>
	Widget mod_rows_box;
	<* the install chooser while it is open, else null *>
	ModInstallChooser* install_chooser;
}

<*
 Zig: init(gpa, io, &env, root) App.AppError!ModManagerTab. `environment` outlives the tab (it is the window's). A
 fault is app::WINDOW_FAILED (made with app::fail).
*>
fn void? ModManagerTab.init(&self, alloc::Allocator allocator, ProgramEnvironment* environment, Widget root)
{
	// STUB: replaced by the ModManagerTab translation
	*self = { .allocator = allocator, .mod_rows_box = (Widget)raven::INVALID_ID };
}

<* Zig: deinit. *>
fn void ModManagerTab.free(&self)
{
	// STUB: replaced by the ModManagerTab translation
}

<* Zig: bindActions(app). *>
fn void bind_actions(App* app)
{
	// STUB: replaced by the ModManagerTab translation
}

<* Zig: allowsGeneration(app): false stops Generate (switched-on mods conflict; the resolver opens). *>
fn bool allows_generation(App* app)
{
	// STUB: replaced by the ModManagerTab translation
	return true;
}

<* Zig: adoptNewSeed(app, seed_folder): a seed made into `seed_folder` joins the list (the string is the caller's). *>
fn void adopt_new_seed(App* app, String seed_folder)
{
	// STUB: replaced by the ModManagerTab translation
}

<* Zig: installArchive(app, archive_path): installs as Install Mod does after its file dialog (UI scripts). *>
fn void install_archive(App* app, String archive_path)
{
	// STUB: replaced by the ModManagerTab translation
}

<* Zig: seedsMayHaveChanged(app): the window's seed list was filled again. *>
fn void seeds_may_have_changed(App* app)
{
	// STUB: replaced by the ModManagerTab translation
}

<* Zig: update(app, message). *>
fn void update(App* app, ModManagerMessage message)
{
	// STUB: replaced by the ModManagerTab translation
}

// ------------------------------------------------------------------------------------- for the UI scripts

<* Zig: pending_seed_folders.items.len (seeds waiting to join the list; wait_idle waits for none). *>
fn usz ModManagerTab.pending_seed_folder_count(&self)
{
	// STUB: replaced by the ModManagerTab translation
	return 0;
}

<* Zig: mod_rows.items.len. *>
fn usz ModManagerTab.mod_row_count(&self)
{
	// STUB: replaced by the ModManagerTab translation
	return 0;
}

<* Zig: mod_rows.items[row].display_name (row < mod_row_count()). *>
fn String ModManagerTab.mod_row_display_name(&self, usz row)
{
	// STUB: replaced by the ModManagerTab translation
	return "";
}

<* Zig: mod_rows.items[row].info ("3 files", "Seed · 240 files", ...). *>
fn String ModManagerTab.mod_row_info(&self, usz row)
{
	// STUB: replaced by the ModManagerTab translation
	return "";
}

<* Zig: mod_rows.items[row].mod_id. *>
fn String ModManagerTab.mod_row_mod_id(&self, usz row)
{
	// STUB: replaced by the ModManagerTab translation
	return "";
}

<* Zig: conflict_rows.items.len. *>
fn usz ModManagerTab.conflict_row_count(&self)
{
	// STUB: replaced by the ModManagerTab translation
	return 0;
}

<* Zig: conflict_rows.items[row].existing_name. *>
fn String ModManagerTab.conflict_existing_name(&self, usz row)
{
	// STUB: replaced by the ModManagerTab translation
	return "";
}

<* Zig: conflict_rows.items[row].incoming_name. *>
fn String ModManagerTab.conflict_incoming_name(&self, usz row)
{
	// STUB: replaced by the ModManagerTab translation
	return "";
}

<* Zig: conflict_rows.items[row].winner_name; NO_WINNER when nobody was chosen (Zig null). *>
fn String? ModManagerTab.conflict_winner_name(&self, usz row)
{
	// STUB: replaced by the ModManagerTab translation
	return NO_WINNER~;
}

<* Zig: resolverButtonText(button_name): the conflict resolver's button `button_name` says this. *>
fn String ModManagerTab.resolver_button_text(&self, String button_name)
{
	// STUB: replaced by the ModManagerTab translation
	return "";
}

<* Zig: rename_input (the Rename box's field while it is open): raven::INVALID_ID when the box is closed. *>
fn Widget ModManagerTab.rename_input_widget(&self)
{
	// STUB: replaced by the ModManagerTab translation
	return (Widget)raven::INVALID_ID;
}

<* Zig: resolver_list (the conflict resolver's list while it is open): raven::INVALID_ID when it is closed. *>
fn Widget ModManagerTab.resolver_list_widget(&self)
{
	// STUB: replaced by the ModManagerTab translation
	return (Widget)raven::INVALID_ID;
}

<* Zig: row_menu (a mod row's menu, made once): raven::INVALID_ID when there is none yet. *>
fn Widget ModManagerTab.row_menu_widget(&self)
{
	// STUB: replaced by the ModManagerTab translation
	return (Widget)raven::INVALID_ID;
}

<* Zig: manager.root_folder (the Mod Manager's folder); NO_MANAGER when the tab has no manager (Zig null). *>
fn String? ModManagerTab.manager_root_folder(&self)
{
	// STUB: replaced by the ModManagerTab translation
	return NO_MANAGER~;
}
