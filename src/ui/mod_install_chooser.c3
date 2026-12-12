// STUB: replaced by the ModInstallChooser translation (row 118, Zig src/ui/ModInstallChooser.zig).
//
// The window doesn't call the chooser; only the UI scripts (src/ui/ui_script.c3) look into the one the Mod Manager
// tab has open (mod_manager_tab's `install_chooser`). This stub holds just what they read. The API and the Zig -> C3
// call shapes are written down in the shared notes (app-notes.md); the chooser's translation keeps these names and
// parameters and fills them in (and adds the rest of the chooser).
module goggles::ui::mod_install_chooser;
import raven;

struct ModInstallChooser
{
	alloc::Allocator allocator;
}

<* Zig: row_widgets.items.len (the rows shown in the dialog now). *>
fn usz ModInstallChooser.shown_row_count(&self)
{
	// STUB: replaced by the ModInstallChooser translation
	return 0;
}

<* Zig: tree.nodes.items[row_widgets.items[index].node_index].name (the folder or file shown in row `index`). *>
fn String ModInstallChooser.shown_row_name(&self, usz index)
{
	// STUB: replaced by the ModInstallChooser translation
	return "";
}

<* Zig: rows_box (the dialog's box of rows while it is open): raven::INVALID_ID when there is none. *>
fn Widget ModInstallChooser.rows_box_widget(&self)
{
	// STUB: replaced by the ModInstallChooser translation
	return (Widget)raven::INVALID_ID;
}

<* Zig: name_input (the dialog's name field while it is open): raven::INVALID_ID when there is none. *>
fn Widget ModInstallChooser.name_input_widget(&self)
{
	// STUB: replaced by the ModInstallChooser translation
	return (Widget)raven::INVALID_ID;
}

<* Zig: `if (summary) |label| label.getText() else ""` (the dialog's summary line). *>
fn String ModInstallChooser.summary_text(&self)
{
	// STUB: replaced by the ModInstallChooser translation
	return "";
}
