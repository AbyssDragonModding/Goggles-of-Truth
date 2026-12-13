// The Mod Manager's install chooser (src/ui/pages/mod_install_chooser.xml), like Mod Organizer's "Install Mods" box:
// when a mod's .zip isn't packed the usual way (several versions, each with its own romfs folder, as all-in-one
// archives are; or no romfs folder), the player names the mod and ticks the files it should have. The install itself
// is the engine's (ModManager.install_chosen_archive_files), run as the Mod Manager tab's install job. Translated from
// Zig src/ui/ModInstallChooser.zig (release 0.8.9).
//
// Model, update, view (AGENTS.md's ELM pattern):
// - Model: the archive's folders and files as a tree (`tree.nodes`, in tree order: a folder before everything inside
//   it), each folder folded or unfolded, each file chosen or not; the name typed is read from its field on Install.
//   `row_widgets` says which node each row shown is (the rows a folded folder hides aren't there).
// - Update: `update` takes a `ChooserMessage` (a checkbox ticked, a folder unfolded, Tick All / Untick All) and changes
//   the model through `update_model`, which never touches a widget (the tests drive it). Ticking a folder ticks every
//   file inside it.
// - View: one row per shown node (src/ui/pages/mod_install_row.xml), indented by its depth. Unfolding or folding a
//   folder makes the rows again on the next timer tick (never inside the arrow's own click); ticking only updates the
//   rows in place. The summary says how many files are chosen and what keeps them from being installed. Its texts come
//   from the pure functions `row_info_text` and `summary_of`.
//
// Where each chosen file goes in the game: below its first folder named romfs, else from the game's own folder
// (archive::romfs_path_of_archive_name); other files (a readme) are left out. The defaults: every file that goes into
// the game is ticked, except a second one that would become the same game file (so two versions in one archive start
// with the first one only).
module goggles::ui::mod_install_chooser;
import raven, goggles::ui::app, goggles::ui::themes;
import goggles::core::fs;
import goggles::core::mod_manager::install_tree, goggles::core::mod_manager::archive, goggles::core::mod_manager::vanilla_cache;
import std::collections::list, std::core::string;

<* Whether a widget handle is set (Zig: non-null). Not a Raven call, so the tests can use it without a window. *>
fn bool is_set(Id id) @local => id != raven::INVALID_ID;

const String CHOOSER_XML = (String)$embed("pages/mod_install_chooser.xml");
const String ROW_XML = (String)$embed("pages/mod_install_row.xml");
<* How far each level of folders is indented (logical units), and the row's own left padding. *>
const float INDENT_PER_DEPTH = 22;
const float ROW_LEFT_PADDING = 8;
const ZString FOLDED_ARROW = "▸";
const ZString UNFOLDED_ARROW = "▾";

<* The dialog couldn't be made from its page (Zig: error.ChooserNotMade). *>
excuse CHOOSER_NOT_MADE;
<* A row couldn't be made from mod_install_row.xml (Zig: error.RowNotMade). *>
excuse ROW_NOT_MADE @local;

<* What can happen in the chooser (Zig: Message). *>
enum ChooserMessageKind : char
{
	<* a row's checkbox was ticked or unticked: `row`, `chosen` *>
	NODE_SWITCHED,
	<* a folder's arrow: unfold or fold it (`row`) *>
	FOLDER_TOGGLED,
	<* Tick All (`chosen` true) / Untick All (false) *>
	ALL_SWITCHED,
	<* the window's timer: rows made again after a folder was unfolded or folded *>
	TIMER_TICKED,
}

struct ChooserMessage
{
	ChooserMessageKind kind;
	usz row;
	bool chosen;
}

<* What the view must do after `update_model`. *>
enum ViewChange : char
{
	<* nothing changed *>
	NONE,
	<* the rows show the same nodes: their ticks, infos and the summary are written again *>
	ROWS_IN_PLACE,
	<* a folder was unfolded or folded: the rows are made again on the next timer tick *>
	REMAKE_ROWS_LATER,
}

<* The widgets of one row (mod_install_row.xml) and the node it shows. *>
struct RowWidgets
{
	usz node_index;
	Checkbox checkbox;
	Label info;
}

struct ModInstallChooser
{
	alloc::Allocator allocator;
	String archive_path;
	<* the model: the archive's folders and files *>
	InstallTree tree;
	<* the dialog while it is open (raven::INVALID_ID: none) *>
	TextInput name_input;
	Widget rows_box;
	Label summary;
	Widget ok_button;
	<* one per row shown, in order (the widgets stay INVALID_ID-free only while the dialog is open) *>
	List{RowWidgets} row_widgets;
	<* the rows are made again on the next timer tick *>
	bool rows_dirty;
	<* the view is writing the checkboxes: their callbacks change nothing *>
	bool updating_view;
}

<* The chooser's model for a tree already made (no dialog yet). The tests use it; `create` adds the archive's tree. *>
fn void ModInstallChooser.init(&self, alloc::Allocator allocator, String archive_path)
{
	*self = {
		.allocator = allocator,
		.archive_path = archive_path.copy(allocator),
		.name_input = (TextInput)raven::INVALID_ID,
		.rows_box = (Widget)raven::INVALID_ID,
		.summary = (Label)raven::INVALID_ID,
		.ok_button = (Widget)raven::INVALID_ID,
	};
	self.tree.init(allocator);
	self.row_widgets.init(allocator);
}

<*
 The chooser for `archive_path`, its tree made from the archive's file list. `vanilla` (the game, when open; null when
 not) tells which top folders are the game's, for files without a romfs folder. Free with `destroy`. The archive's
 faults (archive::ARCHIVE_DAMAGED, fs faults...) when it can't be listed. Zig: create.
*>
fn ModInstallChooser*? create(alloc::Allocator allocator, String archive_path, VanillaBase* vanilla)
{
	archive::ArchiveFile[] files = archive::list_zip_files(allocator, archive_path)!;
	defer archive::free_archive_files(allocator, files);
	ModInstallChooser* self = alloc::new(allocator, ModInstallChooser);
	self.init(allocator, archive_path);
	@pool()
	{
		String[] names = alloc::alloc_array(tmem, String, files.len);
		foreach (index, file : files) names[index] = file.name;
		self.tree.build_tree(names, vanilla);
	};
	self.tree.choose_defaults();
	return self;
}

alias VanillaBase @local = vanilla_cache::VanillaBase;

<* Frees the model (the dialog's widgets are Raven's). *>
fn void ModInstallChooser.free(&self)
{
	self.tree.free();
	self.row_widgets.free();
	self.archive_path.free(self.allocator);
}

<* Frees the model and the chooser itself (made by `create`). Zig: destroy. *>
fn void ModInstallChooser.destroy(&self)
{
	alloc::Allocator allocator = self.allocator;
	self.free();
	alloc::free(allocator, self);
}

// ------------------------------------------------------------------------------------------------------- model

<* The chosen files' names inside the archive, for the install (array and names in `allocator`). Zig: chosenArchiveNames. *>
fn String[] ModInstallChooser.chosen_archive_names(&self, alloc::Allocator allocator) => self.tree.chosen_archive_names(allocator);

<* The name typed for the mod ("" while the dialog is closed). Valid until the field changes. Zig: typedName. *>
fn String ModInstallChooser.typed_name(&self)
{
	if (!is_set(self.name_input)) return "";
	return self.name_input.get_text().str_view();
}

<* Whether the choice can be installed now (something chosen, no two files on the same game file). Zig: canInstall. *>
fn bool ModInstallChooser.can_install(&self) => self.tree.can_install();

<*
 Zig's std.fs.path.stem of the archive's file name: up to its last ".", unless that is its first character (".zip"
 stays ".zip"). The name field starts with it. A view of `archive_path`.
*>
fn String archive_stem(String archive_path)
{
	String file_name = fs::basename(archive_path);
	sz? dot = file_name.rindex_of_char('.');
	if (catch dot) return file_name;
	if (dot == 0) return file_name;
	return file_name[:dot];
}

<* The node indices of the rows shown: every node, but not those inside a folded folder. In `allocator`. *>
fn usz[] shown_node_indices(alloc::Allocator allocator, InstallTree* tree)
{
	List{usz} shown;
	shown.init(allocator);
	usz node_index = 0;
	while (node_index < tree.node_count())
	{
		install_tree::Node* node = &tree.nodes[(sz)node_index];
		shown.push(node_index);
		node_index = node.is_folder && !node.unfolded ? node.subtree_end : node_index + 1;
	}
	usz[] result = shown.to_array(allocator);
	shown.free();
	return result;
}

<*
 Changes the model by `message` (no widget is touched) and says what the view must do. A switch while the view
 writes the checkboxes, or for a row that isn't there, changes nothing. TIMER_TICKED is the view's (see `update`).
*>
fn ViewChange ModInstallChooser.update_model(&self, ChooserMessage message)
{
	switch (message.kind)
	{
		case TIMER_TICKED:
			return NONE;
		case NODE_SWITCHED:
			if (self.updating_view || message.row >= (usz)self.row_widgets.len()) return NONE;
			self.tree.set_chosen(self.row_widgets[(sz)message.row].node_index, message.chosen);
			return ROWS_IN_PLACE;
		case FOLDER_TOGGLED:
			if (message.row >= (usz)self.row_widgets.len()) return NONE;
			install_tree::Node* node = &self.tree.nodes[(sz)self.row_widgets[(sz)message.row].node_index];
			if (!node.is_folder) return NONE;
			node.unfolded = !node.unfolded;
			// not inside the arrow's own click
			self.rows_dirty = true;
			return REMAKE_ROWS_LATER;
		case ALL_SWITCHED:
			foreach (&node : self.tree.nodes)
			{
				if (!node.is_folder) node.chosen = message.chosen;
			}
			return ROWS_IN_PLACE;
	}
}

// ------------------------------------------------------------------------------------------------------ update

<* Changes the model by `message` and shows the result. Zig: update. *>
fn void ModInstallChooser.update(&self, App* app, ChooserMessage message)
{
	if (message.kind == TIMER_TICKED)
	{
		if (self.rows_dirty) self.remake_rows(app);
		return;
	}
	if (self.update_model(message) == ROWS_IN_PLACE) self.update_rows_in_place(app);
}

// -------------------------------------------------------------------------------------------------------- view

<* "file" or "files" after a count. *>
fn String files_word(usz count) @local => count == 1 ? "file" : "files";

<*
 A row's info: a folder's file count ("3 files", or "1 of 3 files ticked" while partly ticked); a file's game file
 ("→ Model/Link.bfres.zs"), or "not a game file (left out)". In `allocator`.
*>
fn String row_info_text(alloc::Allocator allocator, install_tree::Node* node, install_tree::FileCount counts)
{
	if (node.is_folder)
	{
		// "x of n ticked" only for a folder partly ticked (its checkbox shows unticked)
		if (counts.chosen == 0 || counts.chosen == counts.files)
		{
			return string::format(allocator, "%d %s", counts.files, files_word(counts.files));
		}
		return string::format(allocator, "%d of %d %s ticked", counts.chosen, counts.files, files_word(counts.files));
	}
	if (node.has_game_path()) return string::format(allocator, "→ %s", node.game_path);
	return "not a game file (left out)".copy(allocator);
}

<* Whether a row's checkbox shows ticked: every file in it chosen (a folder with no files never does). *>
fn bool row_is_ticked(install_tree::FileCount counts) => counts.files > 0 && counts.chosen == counts.files;

<* The summary line under the rows, and how it is shown. *>
struct ChooserSummary
{
	<* in the allocator given to `summary_of` *>
	String text;
	<* red (a problem), else muted *>
	bool is_problem;
	<* Install is enabled *>
	bool can_install;
}

<* The summary for the choice `check` (install_tree's check_choice). Zig: showSummary's texts. *>
fn ChooserSummary summary_of(alloc::Allocator allocator, install_tree::ChoiceCheck check)
{
	bool can_install = check.chosen_count > 0 && !check.has_duplicate();
	if (check.has_duplicate())
	{
		return {
			string::format(allocator, "Two ticked files would both become the game's %s: untick one of them.", check.duplicate_game_path),
			true, can_install };
	}
	if (check.chosen_count == 0) return { "Tick the files the mod should have.".copy(allocator), true, can_install };
	usz left_out = check.chosen_count - check.game_file_count;
	if (left_out == 0)
	{
		return { string::format(allocator, "%d %s ticked.", check.chosen_count, files_word(check.chosen_count)), false, can_install };
	}
	return {
		string::format(allocator, "%d %s ticked (%d not a game file: left out).", check.chosen_count, files_word(check.chosen_count), left_out),
		false, can_install };
}

<* Opens the dialog (its rows made at once). `on_closed` runs when it closes (Raven deletes the widgets then). Zig: open. *>
fn void? ModInstallChooser.open(&self, App* app, DialogClosedCallback on_closed)
{
	Widget content = raven::widget_create_from_xml((ZString)CHOOSER_XML.ptr, CHOOSER_XML.len) ?? CHOOSER_NOT_MADE~!;
	if (catch self.find_dialog_widgets(content))
	{
		self.forget_widgets();
		content.destroy();
		return CHOOSER_NOT_MADE~;
	}
	String stem = archive_stem(self.archive_path);
	self.name_input.set_text(app.z(stem));
	self.name_input.set_placeholder(app.z(stem));
	self.remake_rows(app);
	raven::dialog_open(app.window, content, on_closed, app);
}

fn void? ModInstallChooser.find_dialog_widgets(&self, Widget content)
{
	Widget name_input = content.find("mi_name_input");
	Widget rows_box = content.find("mi_rows");
	Widget summary = content.find("mi_summary");
	if (!is_set(name_input) || name_input.get_type() != TEXT_INPUT) return CHOOSER_NOT_MADE~;
	if (!is_set(rows_box)) return CHOOSER_NOT_MADE~;
	if (!is_set(summary) || summary.get_type() != LABEL) return CHOOSER_NOT_MADE~;
	self.name_input = (TextInput)name_input;
	self.rows_box = rows_box;
	self.summary = (Label)summary;
	self.ok_button = content.find("mi_ok");
}

<* The dialog closed: its widgets are gone. Zig: forgetWidgets. *>
fn void ModInstallChooser.forget_widgets(&self)
{
	self.name_input = (TextInput)raven::INVALID_ID;
	self.rows_box = (Widget)raven::INVALID_ID;
	self.summary = (Label)raven::INVALID_ID;
	self.ok_button = (Widget)raven::INVALID_ID;
	self.row_widgets.clear();
}

<* Closes the dialog (its `on_closed` runs). Zig: close. *>
fn void ModInstallChooser.close(&self)
{
	if (!is_set(self.name_input)) return;
	raven::dialog_close(self.name_input, 0);
}

<* One row per shown node: a folded folder's nodes aren't shown. Zig: remakeRows. *>
fn void ModInstallChooser.remake_rows(&self, App* app)
{
	self.rows_dirty = false;
	if (!is_set(self.rows_box)) return;
	self.rows_box.clear_children();
	self.row_widgets.clear();
	@pool()
	{
		foreach (node_index : shown_node_indices(tmem, &self.tree))
		{
			Widget? row = self.make_row(app, node_index);
			if (catch row) break;
			self.rows_box.add_child(row);
		}
	};
	self.update_rows_in_place(app);
}

<* A row for node `node_index`, its widgets added to `row_widgets`. Zig: makeRow. *>
fn Widget? ModInstallChooser.make_row(&self, App* app, usz node_index)
{
	install_tree::Node* node = &self.tree.nodes[(sz)node_index];
	Widget content = raven::widget_create_from_xml((ZString)ROW_XML.ptr, ROW_XML.len) ?? ROW_NOT_MADE~!;
	Widget checkbox = content.find("mi_row_check");
	Widget info = content.find("mi_row_info");
	Widget expand = content.find("mi_row_expand");
	bool complete = content.get_type() == BORDER && is_set(checkbox) && checkbox.get_type() == CHECKBOX
		&& is_set(info) && info.get_type() == LABEL && is_set(expand) && expand.get_type() == BUTTON;
	if (!complete)
	{
		content.destroy();
		return ROW_NOT_MADE~;
	}
	((Border)content).set_padding(ROW_LEFT_PADDING + INDENT_PER_DEPTH * (float)node.depth, 1, 8, 1);
	((Checkbox)checkbox).set_text(app.z(node.name));
	if (node.is_folder)
	{
		((Button)expand).set_text(node.unfolded ? UNFOLDED_ARROW : FOLDED_ARROW);
	}
	else
	{
		// a file: no arrow, but its place kept so names line up
		expand.set_visibility(HIDDEN);
	}
	// the row's index rides along with its widgets (+1: a null handle means none)
	void* handle = (void*)(uptr)((usz)self.row_widgets.len() + 1);
	checkbox.set_user_handle(handle);
	expand.set_user_handle(handle);
	((Checkbox)checkbox).set_changed_callback(&on_row_checkbox_changed, app);
	self.row_widgets.push({ .node_index = node_index, .checkbox = (Checkbox)checkbox, .info = (Label)info });
	return content;
}

<* Each row's tick and info, and the summary, from the model. Zig: updateRowsInPlace. *>
fn void ModInstallChooser.update_rows_in_place(&self, App* app)
{
	self.updating_view = true;
	defer self.updating_view = false;
	alloc::Allocator frame_memory = app.frame_allocator();
	foreach (widgets : self.row_widgets)
	{
		install_tree::Node* node = &self.tree.nodes[(sz)widgets.node_index];
		install_tree::FileCount counts = self.tree.count_files(widgets.node_index);
		bool ticked = row_is_ticked(counts);
		if (widgets.checkbox.is_checked() != ticked) widgets.checkbox.set_checked(ticked);
		widgets.info.set_text(app.z(row_info_text(frame_memory, node, counts)));
	}
	self.show_summary(app);
}

fn void ModInstallChooser.show_summary(&self, App* app)
{
	if (!is_set(self.summary)) return;
	ChooserSummary summary = summary_of(app.frame_allocator(), self.tree.check_choice());
	if (is_set(self.ok_button)) self.ok_button.set_enabled(summary.can_install);
	themes::CodeColors colors = themes::code_colors();
	themes::Color color = summary.is_problem ? colors.danger : colors.muted;
	self.summary.set_color(color.r, color.g, color.b, color.a);
	self.summary.set_text(app.z(summary.text));
}

// --------------------------------------------------------------------------------------------- Raven callbacks

<* The row a widget belongs to (its user handle, made by `make_row`); false when it has none. *>
fn bool row_index_of_widget(Widget widget, usz* row) @local
{
	void* handle = widget.get_user_handle();
	if (!handle) return false;
	*row = (usz)(uptr)handle - 1;
	return true;
}

fn void on_row_checkbox_changed(Id checkbox, CInt checked, void* user_data) @local
{
	App* app = user_data;
	ModInstallChooser* chooser = app.mod_manager_tab.install_chooser;
	if (!chooser) return;
	usz row;
	if (!row_index_of_widget((Widget)checkbox, &row)) return;
	chooser.update(app, { .kind = NODE_SWITCHED, .row = row, .chosen = checked != 0 });
}

fn void on_row_expand(App* app, Widget sender, String action) @local
{
	ModInstallChooser* chooser = app.mod_manager_tab.install_chooser;
	if (!chooser || !is_set(sender)) return;
	usz row;
	if (!row_index_of_widget(sender, &row)) return;
	chooser.update(app, { .kind = FOLDER_TOGGLED, .row = row });
}

fn void on_choose_all(App* app, Widget sender, String action) @local
{
	ModInstallChooser* chooser = app.mod_manager_tab.install_chooser;
	if (!chooser) return;
	chooser.update(app, { .kind = ALL_SWITCHED, .chosen = true });
}

fn void on_choose_none(App* app, Widget sender, String action) @local
{
	ModInstallChooser* chooser = app.mod_manager_tab.install_chooser;
	if (!chooser) return;
	chooser.update(app, { .kind = ALL_SWITCHED, .chosen = false });
}

<* The chooser's own actions (Install and Cancel are the tab's: they start or drop the install). Zig: bindActions. *>
fn void bind_actions(App* app)
{
	app.bind_action("mi.row.expand", &on_row_expand);
	app.bind_action("mi.choose_all", &on_choose_all);
	app.bind_action("mi.choose_none", &on_choose_none);
}

// ------------------------------------------------------------------------------------- for the UI scripts

<* Zig: row_widgets.items.len (the rows shown in the dialog now). *>
fn usz ModInstallChooser.shown_row_count(&self) => (usz)self.row_widgets.len();

<* Zig: tree.nodes.items[row_widgets.items[index].node_index].name (the folder or file shown in row `index`). *>
fn String ModInstallChooser.shown_row_name(&self, usz index) => self.tree.nodes[(sz)self.row_widgets[(sz)index].node_index].name;

<* Zig: rows_box (the dialog's box of rows while it is open): raven::INVALID_ID when there is none. *>
fn Widget ModInstallChooser.rows_box_widget(&self) => self.rows_box;

<* Zig: name_input (the dialog's name field while it is open): raven::INVALID_ID when there is none. *>
fn Widget ModInstallChooser.name_input_widget(&self) => self.name_input;

<* Zig: `if (summary) |label| label.getText() else ""` (the dialog's summary line). *>
fn String ModInstallChooser.summary_text(&self)
{
	if (!is_set(self.summary)) return "";
	return self.summary.get_text().str_view();
}
