// goggles::ui::seed_list: the General Settings tab's list of seeds and their saves (src/ui/pages/general_settings.xml,
// "Seeds and saves"). Written in C3 (0.9.0); it replaces the Zig window's list with its Play Seed and Rebuild Seed
// buttons.
//
// Each row is one seed folder in the output folder (GoT_<seed>, or a legacy GogglesOfTruth_<seed>; switched on or
// off), with its state and three buttons on the right (Rebuild's and Delete's icons drawn from src/ui/icons/):
//   - Play (the text symbol ▶, U+25B6, in seed_row.xml): the seed becomes the only one switched on and its saves go
//     into the game (App.play_seed_named);
//   - Rebuild (seed_rebuild.svg, a circle of two arrows): the seed is made again in its own folder with this
//     release's fixes, keeping its stored saves (App.rebuild_seed_named);
//   - Delete (mod_uninstall.svg, the Mod Manager's bin): after a question naming the seed, its whole folder, with the
//     saves stored in it, goes to the Recycle Bin (the Trash on macOS and Linux), where it can be restored
//     (App.delete_seed_folder; goggles::platform::recycle_bin). A seed whose saves are in the game right now isn't
//     deleted: those slots would have no seed to go back to.
//
// Model, update, view (AGENTS.md's ELM pattern):
// - Model: the rows (`SeedListRow`: name, folder, switched on, saves in the game) and the seed a Delete question is
//   about. Owned copies, so the view never reads the saves code.
// - Update: `update` takes a `SeedListMessage` (the seeds were read again, a row's button, the answer to the
//   question, a seed deleted) and returns a `SeedListCommand` saying what the window must do (play, rebuild, ask,
//   explain, move to the Recycle Bin). It never touches files or widgets, so the tests run it without a window.
// - View: `view` makes the rows from src/ui/pages/seed_row.xml (the rows are the only widgets made at run time) on
//   the window's timer, never inside one of their own button callbacks (a button must not be destroyed while it
//   reports its click). The same seeds in the same order are updated in place (a row made again under a mouse that
//   hasn't moved doesn't know it is hovered, and the next click there was missed: see the Mod Manager's rows).
module goggles::ui::seed_list;
import raven, goggles::ui::themes;
import std::collections::list, std::core::string;

const String ROW_XML = (String)$embed("pages/seed_row.xml");
<* The row buttons' icons: lines in currentColor, so each Image draws them in its text's colour (theme, hover, disabled). *>
const String[2] ROW_ICON_SVGS = {
	(String)$embed("icons/seed_rebuild.svg"),
	(String)$embed("icons/mod_uninstall.svg"),
};
<* the Image of each icon button, in ROW_ICON_SVGS' order (named in seed_row.xml); Play shows a text symbol instead *>
const ZString[2] ROW_ICON_NAMES = { "seed_row_rebuild_icon", "seed_row_delete_icon" };
<* every row button, which carries its row *>
const ZString[3] ROW_BUTTON_NAMES = { "seed_row_play", "seed_row_rebuild", "seed_row_delete" };
<* How big the icons are drawn (logical units), and the density their SVGs are drawn at. *>
const float ROW_ICON_SIZE = 16;
const float ROW_ICON_SCALE = 2;
<* The switched-on seed's row background (the Mod Manager's selected-row green). *>
const themes::Color SWITCHED_ON_ROW_BACKGROUND = { 0.36f, 0.80f, 0.56f, 0.18f };
const themes::Color NO_ROW_BACKGROUND = { 0, 0, 0, 0 };
<* What the player's system calls the place deleted files go to until it is emptied. *>
const String RECYCLE_BIN_NAME = env::WIN32 ? "Recycle Bin" : "Trash";

<* seed_row.xml or the page's seed_rows box couldn't be found or made *>
excuse SEED_LIST_NOT_MADE;

// ------------------------------------------------------------------------------------------------------ model

<* One seed folder in the list. The strings belong to the list that holds the row. *>
struct SeedListRow
{
	<* GoT_<seed> (or GogglesOfTruth_<seed>), without the "_" of a switched-off seed or a " (2)" *>
	String seed_name;
	<* the seed's own folder (in the mods folder, or the emulator's GogglesOfTruth_off) *>
	String folder;
	<* the seed the game loads *>
	bool switched_on;
	<* the game's save slots are this seed's now *>
	bool saves_in_game;
}

enum SeedListMessageKind : char
{
	<* the seeds were read from the output folder again: `rows` (copied) *>
	SEEDS_LOADED,
	<* a row's Play button: `row` *>
	PLAY_PRESSED,
	<* a row's Rebuild button: `row` *>
	REBUILD_PRESSED,
	<* a row's Delete button: `row` *>
	DELETE_PRESSED,
	<* the player answered the Delete question: `confirmed` *>
	DELETE_ANSWERED,
	<* the folder `folder` went to the Recycle Bin: its row leaves the list *>
	SEED_DELETED,
}

struct SeedListMessage
{
	SeedListMessageKind kind;
	usz row;
	SeedListRow[] rows;
	bool confirmed;
	String folder;
}

enum SeedListCommandKind : char
{
	<* nothing to do (a row that isn't there, an answer of No) *>
	NOTHING,
	<* play `seed_name` *>
	PLAY_SEED,
	<* rebuild `seed_name` *>
	REBUILD_SEED,
	<* ask whether `seed_name` (in `folder`) goes to the Recycle Bin: the answer is a DELETE_ANSWERED message *>
	ASK_TO_DELETE,
	<* say why `seed_name` can't be deleted now (`delete_refused_text`) *>
	EXPLAIN_DELETE_REFUSED,
	<* move `folder` (seed `seed_name`) to the Recycle Bin; then send SEED_DELETED *>
	DELETE_SEED,
}

<* What the window must do after an update. The strings point into the list's rows: copy them before the list changes. *>
struct SeedListCommand
{
	SeedListCommandKind kind;
	String seed_name;
	String folder;
}

struct SeedList
{
	alloc::Allocator allocator;
	List{SeedListRow} rows;
	<* the folder the open Delete question is about ("": none) *>
	String folder_asked_about;
	<* the rows on screen must be made again, or updated in place (on the next timer tick) *>
	bool rows_dirty;
	<* the Delete question answers yes by itself (the UI scripts' auto_confirm) *>
	bool auto_confirm;
	// widgets (general_settings.xml and the rows made from seed_row.xml)
	Widget rows_box;
	Widget no_seeds_label;
	Texture[2] icon_textures;
	List{Border} row_widgets;
	<* the seed folders the rows on screen were made for, in order *>
	List{String} row_folders;
}

fn void SeedList.init(&self, alloc::Allocator allocator)
{
	*self = {
		.allocator = allocator,
		.folder_asked_about = "",
		.rows_box = (Widget)raven::INVALID_ID,
		.no_seeds_label = (Widget)raven::INVALID_ID,
		.icon_textures = { (Texture)raven::INVALID_ID, (Texture)raven::INVALID_ID },
	};
	self.rows.init(allocator);
	self.row_widgets.init(allocator);
	self.row_folders.init(allocator);
}

fn void SeedList.free(&self)
{
	self.forget_rows();
	self.rows.free();
	self.forget_row_widgets();
	self.row_widgets.free();
	self.row_folders.free();
	if (self.folder_asked_about.len > 0) self.folder_asked_about.free(self.allocator);
	self.folder_asked_about = "";
}

fn void SeedList.forget_rows(&self)
{
	foreach (&row : self.rows)
	{
		row.seed_name.free(self.allocator);
		row.folder.free(self.allocator);
	}
	self.rows.clear();
}

fn void SeedList.forget_question(&self)
{
	if (self.folder_asked_about.len > 0) self.folder_asked_about.free(self.allocator);
	self.folder_asked_about = "";
}

<* The row at `index`, or null when there is none (a click arriving after the list changed). *>
fn SeedListRow* SeedList.row_at(&self, usz index) => (sz)index < self.rows.len() ? &self.rows[(sz)index] : null;

<* The row of seed folder `folder`, or null. *>
fn SeedListRow* SeedList.row_of_folder(&self, String folder)
{
	foreach (&row : self.rows) if (row.folder == folder) return row;
	return null;
}

// ----------------------------------------------------------------------------------------------------- update

<* Changes the model from `message` and says what the window must do. Touches no file and no widget. *>
fn SeedListCommand SeedList.update(&self, SeedListMessage message)
{
	switch (message.kind)
	{
		case SEEDS_LOADED:
			self.forget_rows();
			foreach (row : message.rows)
			{
				self.rows.push({
					.seed_name = row.seed_name.copy(self.allocator),
					.folder = row.folder.copy(self.allocator),
					.switched_on = row.switched_on,
					.saves_in_game = row.saves_in_game,
				});
			}
			self.rows_dirty = true;
			return {};
		case PLAY_PRESSED:
			SeedListRow* row = self.row_at(message.row);
			if (!row) return {};
			return { .kind = PLAY_SEED, .seed_name = row.seed_name, .folder = row.folder };
		case REBUILD_PRESSED:
			SeedListRow* row = self.row_at(message.row);
			if (!row) return {};
			return { .kind = REBUILD_SEED, .seed_name = row.seed_name, .folder = row.folder };
		case DELETE_PRESSED:
			SeedListRow* row = self.row_at(message.row);
			if (!row) return {};
			if (row.saves_in_game) return { .kind = EXPLAIN_DELETE_REFUSED, .seed_name = row.seed_name, .folder = row.folder };
			self.forget_question();
			self.folder_asked_about = row.folder.copy(self.allocator);
			return { .kind = ASK_TO_DELETE, .seed_name = row.seed_name, .folder = row.folder };
		case DELETE_ANSWERED:
			// why the row is looked up again: the answer only counts for a seed still in the list
			SeedListRow* row = self.folder_asked_about.len > 0 ? self.row_of_folder(self.folder_asked_about) : null;
			self.forget_question();
			if (!message.confirmed || !row || row.saves_in_game) return {};
			return { .kind = DELETE_SEED, .seed_name = row.seed_name, .folder = row.folder };
		case SEED_DELETED:
			foreach (index, &row : self.rows)
			{
				if (row.folder != message.folder) continue;
				row.seed_name.free(self.allocator);
				row.folder.free(self.allocator);
				self.rows.remove_at(index);
				self.rows_dirty = true;
				break;
			}
			return {};
	}
}

// ------------------------------------------------------------------------------------------------------ texts

<* What a row says about its seed: switched on, and whether the game's saves are its own. *>
fn String row_state_text(bool switched_on, bool saves_in_game)
{
	if (switched_on && saves_in_game) return "Playing (its saves are in the game)";
	if (switched_on) return "Switched on";
	if (saves_in_game) return "Its saves are in the game";
	return "";
}

<* The Delete question, naming the seed. *>
fn String delete_question_text(alloc::Allocator allocator, String seed_name, bool switched_on)
{
	String switched_on_note = switched_on
		? "\n\nIt is switched on: the game loads no seed until you play another one."
		: "";
	return string::format(allocator,
		"Move %s to the %s?\n\nIts folder goes to the %s with the saves stored in it for this seed. You can get it back from the %s until it is emptied.%s",
		seed_name, RECYCLE_BIN_NAME, RECYCLE_BIN_NAME, RECYCLE_BIN_NAME, switched_on_note);
}

<* Why a seed whose saves are in the game isn't deleted. *>
fn String delete_refused_text(alloc::Allocator allocator, String seed_name)
{
	return string::format(allocator,
		"%s's saves are in the game right now, so it can't be deleted: they would have no seed to go back to.\n\nPlay another seed first (%s's saves are then kept in its folder), and then delete it.",
		seed_name, seed_name);
}

<* The log line after a seed went to the Recycle Bin. *>
fn String deleted_log_text(alloc::Allocator allocator, String seed_name)
	=> string::format(allocator, "Moved %s to the %s (with its stored saves).", seed_name, RECYCLE_BIN_NAME);

<* The Delete button's tooltip. *>
fn String delete_tooltip_text(alloc::Allocator allocator)
	=> string::format(allocator, "Delete this seed: its folder, with the saves stored in it, goes to the %s (you can get it back from there). Close the game first.", RECYCLE_BIN_NAME);

// ------------------------------------------------------------------------------------------------------- view

fn bool is_set(Id id) @local => id != raven::INVALID_ID;

<* Finds the list's widgets in the page (`root`) and draws the icons. *>
fn void? SeedList.bind_view(&self, Widget root)
{
	self.rows_box = root.find("seed_rows");
	self.no_seeds_label = root.find("seed_rows_empty");
	if (!is_set(self.rows_box) || !is_set(self.no_seeds_label)) return SEED_LIST_NOT_MADE~;
	foreach (index, svg : ROW_ICON_SVGS)
	{
		if (try texture = raven::texture_create_from_svg((ZString)svg.ptr, svg.len, ROW_ICON_SCALE)) self.icon_textures[index] = texture;
	}
	self.rows_dirty = true;
}

fn void SeedList.forget_row_widgets(&self)
{
	foreach (folder : self.row_folders) folder.free(self.allocator);
	self.row_folders.clear();
	self.row_widgets.clear();
}

<* True when the rows on screen were made for exactly the folders of the model's rows, in the same order. *>
fn bool SeedList.rows_show_same_seeds(&self)
{
	if (self.row_folders.len() != self.rows.len() || self.row_widgets.len() != self.rows.len()) return false;
	foreach (index, folder : self.row_folders)
	{
		if (folder != self.rows[index].folder) return false;
	}
	return true;
}

<* The window's timer: the rows on screen follow the model when it changed. *>
fn void SeedList.view(&self) => @pool()
{
	if (!self.rows_dirty || !is_set(self.rows_box)) return;
	self.rows_dirty = false;
	self.no_seeds_label.set_visibility(self.rows.len() == 0 ? Visibility.VISIBLE : Visibility.COLLAPSED);
	if (!self.rows_show_same_seeds())
	{
		self.rows_box.clear_children();
		self.forget_row_widgets();
		foreach (row_index, &row : self.rows)
		{
			Border? made = self.make_row((usz)row_index);
			if (catch made) break;
			self.rows_box.add_child(made);
			self.row_widgets.push(made);
			self.row_folders.push(row.folder.copy(self.allocator));
		}
	}
	foreach (row_index, widget : self.row_widgets) show_row(widget, &self.rows[row_index]);
}

<* One row from seed_row.xml, its index riding on its buttons (+1: a null handle means none). *>
fn Border? SeedList.make_row(&self, usz row_index)
{
	Widget content = raven::widget_create_from_xml((ZString)ROW_XML.ptr, ROW_XML.len) ?? SEED_LIST_NOT_MADE~!;
	if (content.get_type() != BORDER)
	{
		content.destroy();
		return SEED_LIST_NOT_MADE~;
	}
	void* handle = (void*)(uptr)(row_index + 1);
	foreach (button_name : ROW_BUTTON_NAMES)
	{
		Widget button = content.find(button_name);
		if (is_set(button)) button.set_user_handle(handle);
	}
	Widget delete_button = content.find("seed_row_delete");
	if (is_set(delete_button)) delete_button.set_tooltip(delete_tooltip_text(tmem).zstr_copy(tmem));
	foreach (index, icon_name : ROW_ICON_NAMES)
	{
		Widget icon = content.find(icon_name);
		if (!is_set(icon) || icon.get_type() != IMAGE) continue;
		if (is_set(self.icon_textures[index])) ((Image)icon).set_texture(self.icon_textures[index]);
		icon.set_size(ROW_ICON_SIZE, ROW_ICON_SIZE);
	}
	return (Border)content;
}

<* Writes a row's seed name, state and background. *>
fn void show_row(Border widget, SeedListRow* row) @local
{
	Widget name_label = widget.find("seed_row_name");
	if (is_set(name_label)) ((Label)name_label).set_text(row.seed_name.zstr_copy(tmem));
	Widget state_label = widget.find("seed_row_state");
	if (is_set(state_label)) ((Label)state_label).set_text(row_state_text(row.switched_on, row.saves_in_game).zstr_copy(tmem));
	themes::Color background = row.switched_on ? SWITCHED_ON_ROW_BACKGROUND : NO_ROW_BACKGROUND;
	widget.set_background(background.r, background.g, background.b, background.a);
}

<* The row a row button belongs to (its user handle, set by `make_row`); false when it has none. *>
fn bool row_index_of_button(Widget button, usz* row)
{
	void* handle = button.get_user_handle();
	if (!handle) return false;
	*row = (usz)(uptr)handle - 1;
	return true;
}
