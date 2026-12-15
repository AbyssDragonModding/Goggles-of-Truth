// The window's Mod Manager tab (src/ui/pages/mod_manager.xml) and its conflict resolver
// (src/ui/pages/mod_conflict_resolver.xml). The work itself is the engine's: src/core/mod_manager. Translated from Zig
// src/ui/ModManagerTab.zig (release 0.8.9).
//
// Model, update, view (AGENTS.md's ELM pattern):
// - Model: the installed mods and their records (manager::ModManager), plus what the view shows of them (`rows`, a
//   `ManagerRows`: copies, so the view never reads the manager while a job works on it), the selected mod and a drag
//   in progress.
// - Update: `update` takes a `ModManagerMessage` (a checkbox ticked, a row dragged to a new place, a button, the timer,
//   a choice in the resolver), changes the model and starts a job when files must be read or written. Jobs (install,
//   compare with the game, deploy, uninstall) run on the tab's own worker thread (the engine spreads the files over
//   every CPU core); the timer collects their log lines and their outcome. While a job runs the manager
//   belongs to it alone.
// - View: `show_all` writes the labels and the conflict list; the mod rows (made from src/ui/pages/mod_row.xml, one per
//   mod: the rows are the only widgets made at run time) are made again on the next timer tick, never inside one of
//   their own callbacks (a checkbox must not be deleted while it reports its click). Every text the view shows comes
//   from a pure function of the model (`mod_info_text`, `conflict_row_text`, `resolver_button_texts`, ...), which the
//   tests check against the frozen Zig's.
//
// The mod list: each mod is a checkbox with its name (ticked: put into the game). Dragging a row up or down (by its grip
// or anywhere but the checkbox) moves the mod's priority; while it is dragged, the row it would land above is
// outlined. Each row has its own buttons on the right: up and down arrows (priority) and a bin (uninstall), drawn from
// src/ui/icons/mod_*.svg. Right-clicking a row opens its menu: Rename (src/ui/pages/mod_rename.xml: a name only the
// window shows), Move Up, Move Down, Delete.
//
// Seeds: every seed Generate Mod (or Generate Test Seed) makes joins the list on its own (`adopt_new_seed`), linked to
// its folder in the mods folder. Ticking a seed is Play This Seed (it becomes the only seed switched on, its saves
// follow); unticking it switches it off the generator's way (renamed "_<seed>", or moved aside for an emulator). Its
// files are compared with the game like a mod's, so where a mod and the seed change the same file the two are merged
// into the seed's folder (manager.c3). Delete only takes a seed off the list (its own files are put back); the seed
// folder stays. The seeds' folders are followed whenever the window's seed list changes (`seeds_may_have_changed`).
//
// Install: an archive packed the usual way installs at once. One the engine doesn't recognise (several versions in
// their own folders, as all-in-one archives are, or no romfs folder) opens the install chooser instead
// (src/ui/mod_install_chooser.c3, like Mod Organizer's "Install Mods" box): the player names the mod and ticks its
// files, and Install runs the install job again with that choice.
//
// Conflicts: selecting one (on the page or in the resolver) shows it down to the bytes: what each mod writes, where the
// two write the same bytes, and the game's and each mod's bytes there (ModManager.describe_conflict_bytes, made once
// per conflict and kept until the conflicts change). The resolver also lays the two mods' versions of the file side by
// side in Raven's diff view (ModManager.conflict_version_texts: the text itself, or a hexadecimal listing of where the
// versions differ), the older mod on the left; its button switches between two columns and one (`diff_side_by_side`).
// Written in C3 (0.9.0); the Zig tab had no diff view.
//
// After every change the mods are deployed again into the output folder (the game's mods folder Auto Detect finds),
// unless two switched-on mods conflict: then the resolver opens, and nothing is deployed until the player chose.
// Generate Mod asks `allows_generation` first, which stops it and opens the resolver while conflicts are unresolved
// (the generator checks the same records again: generator.c3).
//
// Zig's UiScript read the tab's fields directly (mod_rows, conflict_rows, install_chooser, rename_input, ...). In C3 it
// asks through the small methods at the end of this file instead.
module goggles::ui::mod_manager_tab;
import raven, goggles::ui::app, goggles::ui::themes, goggles::ui::mod_install_chooser;
import goggles::core::fs, goggles::core::progress, goggles::core::error_context;
import goggles::core::mod_manager::manager, goggles::core::mod_manager::manifest, goggles::core::mod_manager::vanilla_cache;
import goggles::core::mod_manager::archive, goggles::core::mod_manager::diff_engine, goggles::core::mod_manager::version_text;
import goggles::game::gamefiles;
import goggles::platform::env, goggles::platform::saves, goggles::platform::host;
import std::collections::list, std::core::string, std::thread, std::math;

const String RESOLVER_XML = (String)$embed("pages/mod_conflict_resolver.xml");
const String ROW_XML = (String)$embed("pages/mod_row.xml");
const String RENAME_XML = (String)$embed("pages/mod_rename.xml");
<* The row buttons' icons: lines in currentColor, so each Image draws them in its text's colour (theme, hover, disabled). *>
const String[3] ROW_ICON_SVGS = {
	(String)$embed("icons/mod_move_up.svg"),
	(String)$embed("icons/mod_move_down.svg"),
	(String)$embed("icons/mod_uninstall.svg"),
};
<* the Image of each row button, in ROW_ICON_SVGS' order (named in mod_row.xml) *>
const ZString[3] ROW_ICON_NAMES = { "mm_row_up_icon", "mm_row_down_icon", "mm_row_delete_icon" };
const ZString[3] ROW_BUTTON_NAMES = { "mm_row_up", "mm_row_down", "mm_row_delete" };
<* How big the row buttons' icons are drawn (logical units), and the density their SVGs are drawn at. *>
const float ROW_ICON_SIZE = 16;
const float ROW_ICON_SCALE = 2;
const ZString RESOLVER_LIST_NAME = "mm_resolver_list";
const ZString RESOLVER_DETAIL_NAME = "mm_resolver_detail";
const ZString RESOLVER_DIFF_NAME = "mm_resolver_diff";
const ZString RESOLVER_DIFF_LAYOUT_NAME = "mm_resolver_diff_layout";
const String COMPONENT_NAME = "Mod Manager";

<* How far (logical units) the mouse must move with the button down before a click becomes a drag. *>
const float DRAG_THRESHOLD = 5;
<* The selected row's background and the outline of the row a dragged mod would land above. *>
const themes::Color SELECTED_ROW_BACKGROUND = { 0.36f, 0.80f, 0.56f, 0.18f };
const themes::Color DRAGGED_ROW_BACKGROUND = { 0.36f, 0.80f, 0.56f, 0.32f };
const themes::Color NO_ROW_BACKGROUND = { 0, 0, 0, 0 };
const themes::Color DROP_OUTLINE = { 0.36f, 0.80f, 0.56f, 1 };

<* the conflict resolver's buttons in the window (mod_conflict_resolver.xml), in `resolver_button_texts`' order *>
const ZString[4] RESOLVER_BUTTON_NAMES = {
	"btn_resolve_prioritize_existing", "btn_resolve_prioritize_incoming", "mm_resolve_all_existing", "mm_resolve_all_incoming"
};

<* the conflict row has no winner (Zig: winner_name == null) *>
excuse NO_WINNER;
<* the tab has no Mod Manager (Zig: manager == null) *>
excuse NO_MANAGER;
<* Zig's error.PathAlreadyExists / RenameBoxNotMade / ResolverNotMade for the error box and the error log *>
excuse PATH_ALREADY_EXISTS, RENAME_BOX_NOT_MADE, RESOLVER_NOT_MADE;

<* Whether a widget handle is set (Zig: non-null). Not a Raven call, so the tests can use it without a window. *>
fn bool is_set(Id id) @local => id != raven::INVALID_ID;

alias VanillaBase @local = vanilla_cache::VanillaBase;
alias ProgramEnvironment @local = env::ProgramEnvironment;
alias ModManager @local = manager::ModManager;

// ------------------------------------------------------------------------------------------------------ messages

<* What can happen on the tab (Zig: ModManagerTab.Message). The payload fields each kind uses are named after it. *>
enum ModManagerMessageKind : char
{
	<* the window's timer (every 0.1 s): a job's lines and outcome, the rows made again, a drag let go elsewhere *>
	TIMER_TICKED,
	<* Install Mod: choose an archive *>
	INSTALL_REQUESTED,
	<* the install chooser's Install: the ticked files, as one mod with the name typed *>
	INSTALL_CHOICE_CONFIRMED,
	<* a mod's checkbox was ticked or unticked: `row`, `switched_on` *>
	MOD_SWITCHED,
	<* a mod row was clicked: `row` *>
	MOD_ROW_SELECTED,
	<* a mod row was right-clicked at (`x`, `y`) in the window: its menu opens (`row`) *>
	ROW_MENU_REQUESTED,
	<* the menu's Rename: the Rename box opens for the selected mod *>
	RENAME_REQUESTED,
	<* the Rename box's Rename, with the name typed (`text`, valid during the call) *>
	RENAME_CONFIRMED,
	<* a new seed was made into folder `text` (valid during the call) *>
	NEW_SEED_MADE,
	<* a mod row was dragged to `position` (0: the top): `row`, `position` *>
	MOD_DROPPED,
	<* Move Up / Move Down (the selected row): `direction` *>
	MOVE_REQUESTED,
	<* Uninstall, or the menu's Delete (the selected row; a seed only leaves the list) *>
	UNINSTALL_REQUESTED,
	<* Apply to Game *>
	DEPLOY_REQUESTED,
	<* Reload: read every mod's records and files from disk again (changes made outside the window) *>
	RELOAD_REQUESTED,
	<* Resolve Conflicts, or a double-click on the shared files *>
	RESOLVER_REQUESTED,
	<* a conflict was selected on the page (`index`; -1: none) *>
	CONFLICT_ROW_SELECTED,
	<* a conflict was selected in the resolver (`index`; -1: none) *>
	RESOLVER_ROW_SELECTED,
	<* a choice in the resolver: the selected row's (`index`) existing (lower) or new (higher, `incoming_wins`) mod wins *>
	CONFLICT_CHOICE_MADE,
	<* Prioritize Existing for All / Prioritize New for All (`incoming_wins`): every unresolved conflict settled the same way *>
	ALL_CONFLICTS_SETTLED,
	<* the resolver's comparison button: the two versions in two columns or in one (`switched_on`: two columns) *>
	DIFF_LAYOUT_CHOSEN,
}

struct ModManagerMessage
{
	ModManagerMessageKind kind;
	usz row;
	usz position;
	float x;
	float y;
	String text;
	manager::PriorityDirection direction;
	int index;
	bool switched_on;
	bool incoming_wins;
}

// ------------------------------------------------------------------------------------------------------ the rows

<* One mod of the list (copied out of the manager; every text owned). Zig: ModRow. *>
struct ModRow
{
	String mod_id;
	String display_name;
	<* "3 files", "Seed   ·   240 files", "3 files   ·   ⚠ conflict to resolve" *>
	String info;
	manifest::ModState state;
	bool is_seed;
}

<* One row of the shared-files list (copied out of the manager; every text owned). Zig: ConflictRow. *>
struct ConflictRow
{
	String relative_path;
	<* the lower of the two in the list (there first) *>
	String existing_mod_id;
	String existing_name;
	<* the higher one (installed later, or moved up) *>
	String incoming_mod_id;
	String incoming_name;
	<* a seed the randomizer made: its button says "Randomizer" *>
	bool existing_is_seed;
	bool incoming_is_seed;
	diff_engine::ConflictReason reason;
	<* the winner's shown name, when the player chose one (`has_winner`) *>
	bool has_winner;
	String winner_name;
	<* the conflict down to the bytes, made when it is first selected (`has_byte_detail`) *>
	bool has_byte_detail;
	String byte_detail;
	<*
	 the two mods' versions as texts for the resolver's diff view (existing on the left, incoming on the right), made
	 when it is first selected there (`has_versions`); `versions_readable` false: they couldn't be read (no game for a
	 .zs file), and the diff view is hidden
	*>
	bool has_versions;
	bool versions_readable;
	version_text::VersionTexts versions;
}

<* Keeps the two versions' texts (`readable` false: none could be made; `versions` is then ignored). *>
fn void ConflictRow.store_versions(&self, alloc::Allocator allocator, bool readable, version_text::VersionTexts versions)
{
	if (self.has_versions && self.versions_readable) self.versions.free(allocator);
	self.has_versions = true;
	self.versions_readable = readable;
	self.versions = readable ? versions : (version_text::VersionTexts){};
}

fn void ConflictRow.free(&self, alloc::Allocator allocator)
{
	self.relative_path.free(allocator);
	self.existing_mod_id.free(allocator);
	self.existing_name.free(allocator);
	self.incoming_mod_id.free(allocator);
	self.incoming_name.free(allocator);
	if (self.has_winner) self.winner_name.free(allocator);
	if (self.has_byte_detail) self.byte_detail.free(allocator);
	if (self.has_versions && self.versions_readable) self.versions.free(allocator);
}

<* What the view shows of the manager: its mods, the conflicts between them and how many files they share. *>
struct ManagerRows
{
	alloc::Allocator allocator;
	List{ModRow} mods;
	List{ConflictRow} conflicts;
	usz shared_file_count;
}

fn void ManagerRows.init(&self, alloc::Allocator allocator)
{
	*self = { .allocator = allocator };
	self.mods.init(allocator);
	self.conflicts.init(allocator);
}

<* Drops every row (Zig: clearRows). *>
fn void ManagerRows.clear(&self)
{
	foreach (&row : self.mods)
	{
		row.mod_id.free(self.allocator);
		row.display_name.free(self.allocator);
		row.info.free(self.allocator);
	}
	self.mods.clear();
	foreach (&row : self.conflicts) row.free(self.allocator);
	self.conflicts.clear();
	self.shared_file_count = 0;
}

fn void ManagerRows.free(&self)
{
	self.clear();
	self.mods.free();
	self.conflicts.free();
}

<* How many conflicts nobody chose a winner for. Zig: unresolvedCount. *>
fn usz ManagerRows.unresolved_count(&self)
{
	usz count = 0;
	foreach (&row : self.conflicts)
	{
		if (!row.has_winner) count += 1;
	}
	return count;
}

<* Mod row `row`, or null past the end. Zig: modRowAt. *>
fn ModRow* ManagerRows.mod_at(&self, usz row)
{
	if (row >= (usz)self.mods.len()) return null;
	return &self.mods[(sz)row];
}

<* "file" or "files" after a count. *>
fn String files_word(usz count) @local => count == 1 ? "file" : "files";

<* A mod row's info: its kind, file count and an unresolved conflict. In `allocator`. Zig: rebuildRowsFrom's info. *>
fn String mod_info_text(alloc::Allocator allocator, manifest::ModManifest* mod)
{
	usz file_count = (usz)mod.diffs.len();
	String kind_text;
	switch (mod.kind)
	{
		case SEED: kind_text = "Seed   ·   ";
		case CODE:
			kind_text = manager::code_target_of(mod) == SWITCH_EMULATOR ? "HSML code mod (Switch)   ·   " : "HSML code mod   ·   ";
		case ARCHIVE: kind_text = "";
	}
	String conflict_text = mod.state == HAS_UNRESOLVED_CONFLICT ? "   ·   ⚠ conflict to resolve" : "";
	return string::format(allocator, "%s%d %s%s", kind_text, file_count, files_word(file_count), conflict_text);
}

<* Copies what the view shows out of `source` (the old rows dropped first). Zig: rebuildRowsFrom. *>
fn void ManagerRows.rebuild(&self, ModManager* source) => @pool()
{
	self.clear();
	alloc::Allocator allocator = self.allocator;
	foreach (&mod : source.mods)
	{
		self.mods.push({
			.mod_id = mod.id_text().copy(allocator),
			.display_name = mod.shown_name().copy(allocator),
			.info = mod_info_text(allocator, mod),
			.state = mod.state,
			.is_seed = mod.is_seed(),
		});
	}
	self.shared_file_count = source.count_files_shared_by_mods();
	foreach (conflict : source.evaluate_file_mutation_conflicts(tmem))
	{
		// the first of a conflict is the higher one in the list (the list is highest priority first)
		manifest::ModManifest* incoming = source.find_mod(conflict.first_mod_id);
		manifest::ModManifest* existing = source.find_mod(conflict.second_mod_id);
		// why it can't be null: both ids come from the list itself
		assert(incoming && existing);
		ConflictRow row = {
			.relative_path = conflict.relative_path.copy(allocator),
			.existing_mod_id = existing.id_text().copy(allocator),
			.existing_name = existing.shown_name().copy(allocator),
			.incoming_mod_id = incoming.id_text().copy(allocator),
			.incoming_name = incoming.shown_name().copy(allocator),
			.existing_is_seed = existing.is_seed(),
			.incoming_is_seed = incoming.is_seed(),
			.reason = conflict.reason,
		};
		if (conflict.has_chosen_winner())
		{
			manifest::ModManifest* winner = source.find_mod(conflict.chosen_winner_id);
			row.has_winner = true;
			row.winner_name = (winner ? winner : incoming).shown_name().copy(allocator);
		}
		self.conflicts.push(row);
	}
}

// ------------------------------------------------------------------------------------------------- the view's texts

<* A conflict on the page: the file, the two mods, why, and who wins. In `allocator`. Zig: conflictRowText. *>
fn String conflict_row_text(alloc::Allocator allocator, ConflictRow* row)
{
	String why;
	switch (row.reason)
	{
		case OVERLAPPING_RANGES: why = "same bytes changed";
		case WHOLE_FILE_REPLACED: why = "one replaces the whole file";
		case SAME_NEW_ASSET: why = "both add this file";
	}
	if (row.has_winner)
	{
		return string::format(allocator, "%s   ·   %s / %s (%s)   →   %s wins", row.relative_path, row.existing_name,
			row.incoming_name, why, row.winner_name);
	}
	return string::format(allocator, "%s   ·   %s / %s (%s)   →   choose which wins", row.relative_path, row.existing_name,
		row.incoming_name, why);
}

<* A conflict in the resolver's list. In `allocator`. Zig: refreshResolver's item. *>
fn String resolver_row_text(alloc::Allocator allocator, ConflictRow* row)
{
	return string::format(allocator, "%s    ·    existing: %s    ·    new: %s", row.relative_path, row.existing_name,
		row.incoming_name);
}

<* The name a resolver button gives a mod: "Randomizer" for a seed it made, else the mod's name. Zig: buttonNameOf.
   Two seeds against each other keep their own names (two "Randomizer" buttons couldn't be told apart). *>
fn String button_name_of(String name, bool is_seed, bool other_is_seed = false)
	=> is_seed && !other_is_seed ? "Randomizer" : name;

<*
 The resolver's four button texts (RESOLVER_BUTTON_NAMES' order), in `allocator`: "Prioritize <mod>" for the selected
 file (`resolver_row` of `resolver_rows`, the conflict rows the resolver lists), and "Prioritize <mod> for All" when
 every file in the list is between the same two mods ("Older Mods" / "Newer Mods" when they aren't). Zig:
 showResolverButtonNames' texts.
*>
fn String[4] resolver_button_texts(alloc::Allocator allocator, ConflictRow[] conflicts, usz[] resolver_rows, int resolver_row)
{
	String[4] texts;
	if (resolver_row >= 0 && (usz)resolver_row < resolver_rows.len)
	{
		ConflictRow* row = &conflicts[resolver_rows[resolver_row]];
		texts[0] = string::format(allocator, "Prioritize %s", button_name_of(row.existing_name, row.existing_is_seed, row.incoming_is_seed));
		texts[1] = string::format(allocator, "Prioritize %s", button_name_of(row.incoming_name, row.incoming_is_seed, row.existing_is_seed));
	}
	else
	{
		texts[0] = "Prioritize Existing Mod".copy(allocator);
		texts[1] = "Prioritize New Mod".copy(allocator);
	}
	// the same two mods in every file left: the "for All" buttons name them
	bool same_mods_everywhere = resolver_rows.len > 0;
	foreach (row_index : resolver_rows)
	{
		ConflictRow* first = &conflicts[resolver_rows[0]];
		ConflictRow* row = &conflicts[row_index];
		if (row.existing_mod_id != first.existing_mod_id || row.incoming_mod_id != first.incoming_mod_id) same_mods_everywhere = false;
	}
	if (same_mods_everywhere)
	{
		ConflictRow* row = &conflicts[resolver_rows[0]];
		texts[2] = string::format(allocator, "Prioritize %s for All", button_name_of(row.existing_name, row.existing_is_seed, row.incoming_is_seed));
		texts[3] = string::format(allocator, "Prioritize %s for All", button_name_of(row.incoming_name, row.incoming_is_seed, row.existing_is_seed));
	}
	else
	{
		texts[2] = "Prioritize Older Mods for All".copy(allocator);
		texts[3] = "Prioritize Newer Mods for All".copy(allocator);
	}
	return texts;
}

<* The page's summary under the status: what the switched-on mods share. In `allocator`. Zig: showAll's summary. *>
fn String page_summary_text(alloc::Allocator allocator, usz mod_count, usz shared_file_count, usz unresolved)
{
	String files_are = shared_file_count == 1 ? "file is" : "files are";
	if (mod_count == 0) return "No mods installed yet.".copy(allocator);
	if (unresolved > 0)
	{
		return string::format(allocator, "%d %s shared by your switched-on mods; %d %s you to choose which mod wins.",
			shared_file_count, files_are, unresolved, unresolved == 1 ? "needs" : "need");
	}
	if (shared_file_count > 0)
	{
		return string::format(allocator, "%d %s shared by your switched-on mods: merged into one, or settled by your choices.",
			shared_file_count, files_are);
	}
	return "No file is changed by more than one switched-on mod.".copy(allocator);
}

<* The status label: the last status line (when there is one) above the summary. In `allocator`. *>
fn String status_label_text(alloc::Allocator allocator, String status, String summary)
{
	if (status.len > 0) return string::format(allocator, "%s\n%s", status, summary);
	return summary.copy(allocator);
}

<* The line saying where the mods go. In `allocator`. *>
fn String target_label_text(alloc::Allocator allocator, String mods_folder)
{
	if (mods_folder.len > 0) return string::format(allocator, "Mods go to: %s", mods_folder);
	return "Choose the output folder on the General Settings tab: your mods go to that game.".copy(allocator);
}

<* A deploy's summary line. In `allocator`. Zig: runJob's deploy summary. *>
fn String deploy_summary_text(alloc::Allocator allocator, manager::DeployReport report)
{
	DString text;
	text.init(allocator);
	text.appendf("Mods put into the game: %d copied, %d merged (%d from the cache), %d unchanged, %d removed.",
		report.files_copied + report.code_files_copied, report.files_merged, report.merged_from_cache, report.files_unchanged,
		report.files_removed);
	if (report.code_mods_without_port) text.append(" The PC version of HSML runs only in Longshot and Triforce: for an emulator, install the Switch zips.");
	if (report.switch_mods_without_emulator) text.append(" The Switch version of HSML runs only in an emulator: for Longshot or Triforce, install the Windows or Linux zips.");
	if (report.hsml_missing) text.append(" HSML itself isn't in the game yet: install HSML's own zip too, or the code mods won't load.");
	if (report.module_slot_clash) text.append(" Two Switch code mods use the same exefs slot, so one won't load (the log says which).");
	if (report.code_files_left_alone > 0)
	{
		text.appendf(" %d HSML files were left alone: other files are in their place in the game's folder.", report.code_files_left_alone);
	}
	String result = text.str_view().copy(allocator);
	text.free();
	return result;
}

<* A finished job's summary lines (the status line and the log), in `allocator`. Zig: runJob's summaries. *>
fn String installed_summary_text(alloc::Allocator allocator, String shown_name, usz file_count)
	=> string::format(allocator, "Installed %s (%d files).", shown_name, file_count);
fn String reloaded_summary_text(alloc::Allocator allocator, usz mod_count) => string::format(allocator, "Reloaded %d mods from disk.", mod_count);
fn String uninstalled_summary_text(alloc::Allocator allocator, bool is_seed, String shown_name)
	=> string::format(allocator, "%s %s.", is_seed ? "Removed" : "Uninstalled", shown_name);
fn String seed_added_summary_text(alloc::Allocator allocator, String shown_name, usz file_count)
	=> string::format(allocator, "Added the seed %s to the Mod Manager (%d files).", shown_name, file_count);

<* The uninstall question (a seed only leaves the list). In `allocator`. *>
fn String uninstall_question(alloc::Allocator allocator, bool is_seed, String shown_name)
{
	if (is_seed)
	{
		return string::format(allocator, "Remove %s from the Mod Manager?\n\nOther mods are no longer merged into it, and its own files are put back. The seed itself stays in the mods folder (the General Settings tab's seed list has it).", shown_name);
	}
	return string::format(allocator, "Uninstall %s?\n\nIts files leave the game's mods folder, and the game's own files or other mods' versions it replaced come back. Only then is its kept copy in the randomizer's mods folder deleted: if the game's mods folder can't be cleaned up, nothing is removed. To use it again, install its .zip again.", shown_name);
}

fn ZString uninstall_box_title(bool is_seed) => is_seed ? "Remove seed" : "Uninstall mod";

<* The row menu's Delete item says what Delete does to that row. *>
fn ZString delete_item_text(bool is_seed) => is_seed ? "Remove from the Mod Manager" : "Delete";

<* The Rename box's title. In `allocator`. *>
fn String rename_title(alloc::Allocator allocator, bool is_seed) => string::format(allocator, "Rename %s", is_seed ? "seed" : "mod");

<* The names over the diff view's two sides: "<older mod> (older)" and "<newer mod> (newer)". In `allocator`. *>
fn String[2] version_side_names(alloc::Allocator allocator, ConflictRow* row)
{
	return {
		string::format(allocator, "%s (older)", button_name_of(row.existing_name, row.existing_is_seed, row.incoming_is_seed)),
		string::format(allocator, "%s (newer)", button_name_of(row.incoming_name, row.incoming_is_seed, row.existing_is_seed)),
	};
}

<* The diff view's layout: two columns side by side, or one (unified: the removed lines, then the added ones). *>
fn DiffViewMode diff_view_mode(bool side_by_side) => side_by_side ? DiffViewMode.SPLIT : DiffViewMode.UNIFIED;

<* The comparison button says what a click switches to. *>
fn ZString diff_layout_button_text(bool side_by_side) => side_by_side ? "  Show in One Column  " : "  Show Side by Side  ";

<* The resolver's description over its list. *>
fn ZString resolver_description(bool generation_waiting)
{
	if (generation_waiting) return "Generate Mod is waiting: these mods change the same part of a file. For each, choose which one wins (the other's change to that part is left out), then press Generate Mod again.";
	return "The following mods modify the same part of a file. For each, choose which one wins: the other's change to that part is left out. Until then your mods aren't put into the game.";
}

<* What Generate Mod's stop says: how many conflicts are left and the first one. In `allocator`. *>
fn String generation_stop_detail(alloc::Allocator allocator, usz unresolved_count, String first_path)
{
	return string::format(allocator, "%d file conflicts between your mods aren't resolved (first: %s).", unresolved_count, first_path);
}

// ------------------------------------------------------------------------------------------------------- dragging

<* A mod row held down with the mouse. Zig: DragState. *>
struct DragState
{
	usz source_row;
	float start_y;
	<* the mouse moved far enough: this is a drag, not a click *>
	bool is_moving;
	<* where the mod would land (0: the top) *>
	usz target_position;
}

<* Whether the mouse moved far enough from `start_y` for a click to become a drag. *>
fn bool moved_past_threshold(float start_y, float mouse_y) => math::abs(mouse_y - start_y) >= DRAG_THRESHOLD;

<*
 Where a dragged row would land: how many of the other rows have their middle (`row_middles`, one per row in order)
 above the mouse. Zig: followDrag's position.
*>
fn usz drop_position(float[] row_middles, usz source_row, float mouse_y)
{
	usz position = 0;
	foreach (usz row_index, middle : row_middles)
	{
		if (row_index == source_row) continue;
		if (middle < mouse_y) position += 1;
	}
	return position;
}

excuse NO_ROW @local;

<*
 The row outlined while row `source_row` of `row_count` is dragged to `target_position`: the row now at the drop place,
 counting the rows without the dragged one, or the last of them for the bottom; NO_ROW when there is no other row.
 Zig: showDropPlace's row.
*>
fn usz? outlined_row(usz row_count, usz source_row, usz target_position)
{
	usz other_index = 0;
	bool has_outlined = false;
	usz outlined;
	bool has_last_other = false;
	usz last_other;
	for (usz row_index = 0; row_index < row_count; row_index++)
	{
		if (row_index == source_row) continue;
		if (other_index == target_position)
		{
			outlined = row_index;
			has_outlined = true;
		}
		last_other = row_index;
		has_last_other = true;
		other_index += 1;
	}
	if (has_outlined) return outlined;
	if (has_last_other) return last_other;
	return NO_ROW~;
}

// ------------------------------------------------------------------------------------------------------------ jobs

<* A job for the worker thread. *>
enum JobKind : char
{
	INSTALL,
	RELOAD,
	DEPLOY,
	UNINSTALL,
	ADOPT_SEED,
}

<* The status line while a job runs. *>
fn String job_status_text(JobKind kind)
{
	switch (kind)
	{
		case INSTALL: return "Installing the mod...";
		case RELOAD: return "Reading your mods from disk again...";
		case DEPLOY: return "Putting your mods into the game...";
		case UNINSTALL: return "Uninstalling the mod...";
		case ADOPT_SEED: return "Adding the new seed to the Mod Manager...";
	}
}

<* The error box's title when a job fails. *>
fn String job_failure_title(JobKind kind)
{
	switch (kind)
	{
		case INSTALL: return "The mod couldn't be installed";
		case RELOAD: return "The mods couldn't be read again";
		case DEPLOY: return "The mods couldn't be put into the game";
		case UNINSTALL: return "The mod couldn't be uninstalled";
		case ADOPT_SEED: return "The new seed couldn't be added to the Mod Manager";
	}
}

<*
 An install failed only because the archive isn't packed the usual way: the install chooser opens (not again after a
 choice).
*>
fn bool needs_file_choice(JobKind kind, bool has_choice, fault failure)
{
	return kind == INSTALL && !has_choice && (failure == archive::SEVERAL_MOD_VARIANTS || failure == archive::NO_ROMFS_IN_ARCHIVE);
}

<*
 After which jobs the mods are deployed again (an install, seed or reload changed what goes into the game). An
 uninstall deploys by itself, before the mod is deleted (ModManagerTab.remove_mod_safely).
*>
fn bool deploys_after(JobKind kind) => kind == INSTALL || kind == ADOPT_SEED || kind == RELOAD;

<*
 The job's copies of what it works on, all in `arena`: the argument (install: the archive; uninstall: the mod's id;
 adopt_seed: the seed's folder), the game, the mods folder and, for an install from the chooser, the files chosen.
*>
struct Job
{
	ModManagerTab* tab;
	JobKind kind;
	DynamicArenaAllocator arena;
	String argument;
	String game_path;
	String mods_folder;
	bool has_choice;
	manager::InstallChoice choice;
}

fn void free_job(alloc::Allocator allocator, Job* job) @local
{
	job.arena.free();
	alloc::free(allocator, job);
}

<* What a job left for the timer to collect (written by the worker under `mailbox_lock`). Zig: JobOutcome. *>
struct JobOutcome
{
	JobKind kind;
	bool has_failure;
	ErrorContext failure;
	<* a constant *>
	String failure_title;
	<* the failure's detail (the Progress message), owned *>
	String failure_detail;
	<* owned *>
	String summary;
	<* an install failed only because the archive isn't packed the usual way: the install chooser opens *>
	bool needs_file_choice;
}

alias ErrorContext @local = error_context::ErrorContext;

<* The widgets of one row (mod_row.xml). Zig: RowWidgets. *>
struct RowWidgets
{
	Border row;
	Checkbox checkbox;
	Label info;
	<* the mod the row was made for (owned): rows still showing the same mods in the same order are updated in place *>
	String mod_id;
}

// ------------------------------------------------------------------------------------------------------- the tab

struct ModManagerTab
{
	alloc::Allocator allocator;
	<* the window's environment, for the Longshot checks the deploy job makes (Zig: env, set by bindActions) *>
	ProgramEnvironment* environment;
	// widgets (mod_manager.xml)
	Widget page;
	<* the box holding one row per mod (main.xml's mod list; the UI scripts look for widgets in its children) *>
	Widget mod_rows_box;
	Widget no_mods_label;
	ListView conflict_list;
	TextEditor conflict_detail;
	Label status_label;
	Label target_label;
	Widget[4] action_buttons;
	<* the row buttons' icons, made once from ROW_ICON_SVGS (INVALID_ID: couldn't be drawn; the button shows nothing then) *>
	Texture[3] row_icon_textures;
	<* the rows' widgets, in list order (made from mod_row.xml by `remake_row_widgets`) *>
	List{RowWidgets} row_widgets;
	<* the rows must be made again, or updated in place (on the next timer tick) *>
	bool rows_dirty;
	<* true while the rows are written from the model: their checkboxes' changes aren't the player's *>
	bool updating_rows_in_place;

	// the model
	<* false when the records couldn't be read (C3's load can't fail, so it is always true; kept for the UI scripts) *>
	bool has_manager;
	ModManager manager;
	<*
	 the game the manager diffs against, kept open between jobs (`vanilla_game_path` says which; null: none). Used by
	 the worker during a job, by the UI thread (the byte details) only while none runs.
	*>
	VanillaBase* vanilla;
	String vanilla_game_path;
	Thread worker;
	bool has_worker;
	<* a job of the tab runs on its worker (the UI scripts' wait_idle waits for it) *>
	bool job_running;
	<* after this job: deploy (an install or uninstall changed what goes into the game) *>
	bool deploy_after_job;
	Mutex mailbox_lock;
	List{String} mailbox_lines;
	bool has_mailbox_outcome;
	JobOutcome mailbox_outcome;
	<* the view's copies *>
	ManagerRows rows;
	<* the mod clicked last (for Move Up / Move Down / Uninstall), by id so it follows the mod when the list changes *>
	String selected_mod_id;
	bool has_drag;
	DragState drag;
	String status;
	<* the texts the resolver's buttons show now (`show_resolver_button_names`) *>
	String[4] resolver_button_texts;
	<* the resolver while it is open: its list and byte view (INVALID_ID: closed), and which conflict row each of its rows is *>
	ListView resolver_list;
	TextEditor resolver_detail;
	<* the resolver's comparison of the two versions and its layout button (INVALID_ID: closed) *>
	DiffView resolver_diff;
	Button resolver_diff_layout_button;
	<* the comparison shows two columns (true, the default) or one *>
	bool diff_side_by_side;
	List{usz} resolver_rows;
	<* Generate Mod was stopped for conflicts: the resolver says so, and the status line once they are settled *>
	bool generation_waiting;
	<* the tab's yes/no questions answer yes by themselves (the UI scripts' auto_confirm) *>
	bool auto_confirm;
	<* the rows' right-click menu (made once by `bind_actions`), and its Delete item (its text says what Delete does) *>
	Menu row_menu;
	MenuItem row_menu_delete_item;
	<* the Rename box while it is open: its field (INVALID_ID: closed), and the mod it renames *>
	TextInput rename_input;
	String rename_mod_id;
	<* seeds made while the window was busy, adopted on a later timer tick (owned folder paths) *>
	List{String} pending_seed_folders;
	<* the window's seed list changed: the seeds' folders are followed on the next timer tick *>
	bool seed_refresh_wanted;
	<* the archive the last install job read (the install chooser opens on it when it isn't packed the usual way) *>
	String install_archive_path;
	<* the install chooser while it is open, else null *>
	ModInstallChooser* install_chooser;
}

<*
 Finds the tab's widgets in `root` and reads the Mod Manager's records. `environment` outlives the tab (it is the
 window's). A fault is app::WINDOW_FAILED (made with app::fail). Zig: init.
*>
fn void? ModManagerTab.init(&self, alloc::Allocator allocator, ProgramEnvironment* environment, Widget root)
{
	*self = {
		.allocator = allocator,
		.environment = environment,
		.page = app::find_widget(root, "mm_page")!,
		.mod_rows_box = app::find_widget(root, "mm_mod_rows")!,
		.no_mods_label = app::find_widget(root, "mm_no_mods_lab")!,
		.conflict_list = (ListView)app::find(root, "mm_conflict_list", LIST_VIEW)!,
		.conflict_detail = (TextEditor)app::find(root, "mm_conflict_detail", TEXT_EDITOR)!,
		.status_label = (Label)app::find(root, "mm_status_lab", LABEL)!,
		.target_label = (Label)app::find(root, "mm_target_lab", LABEL)!,
		.action_buttons = {
			app::find_widget(root, "mm_install_btn")!,
			app::find_widget(root, "mm_reload_btn")!,
			app::find_widget(root, "mm_apply_btn")!,
			app::find_widget(root, "mm_resolve_btn")!,
		},
		.row_icon_textures = { (Texture)raven::INVALID_ID, (Texture)raven::INVALID_ID, (Texture)raven::INVALID_ID },
		.rows_dirty = true,
		// the owned texts (status, ids, paths, the resolver's button texts) start zeroed: String.free frees any pointer
		// it is given, so they must never hold a literal ("")
		.resolver_list = (ListView)raven::INVALID_ID,
		.resolver_detail = (TextEditor)raven::INVALID_ID,
		.resolver_diff = (DiffView)raven::INVALID_ID,
		.resolver_diff_layout_button = (Button)raven::INVALID_ID,
		.diff_side_by_side = true,
		.row_menu = (Menu)raven::INVALID_ID,
		.row_menu_delete_item = (MenuItem)raven::INVALID_ID,
		.rename_input = (TextInput)raven::INVALID_ID,
		.seed_refresh_wanted = true,
	};
	if (catch self.mailbox_lock.init()) return app::fail("the Mod Manager's lock couldn't be made")~;
	self.row_widgets.init(allocator);
	self.mailbox_lines.init(allocator);
	self.rows.init(allocator);
	self.resolver_rows.init(allocator);
	self.pending_seed_folders.init(allocator);
	self.manager = manager::load(allocator, environment.app_dir);
	self.has_manager = true;
}

<* Zig: deinit. *>
fn void ModManagerTab.free(&self)
{
	if (self.has_worker) (void)self.worker.join();
	self.has_worker = false;
	self.drop_outcome();
	if (self.has_manager) self.manager.free();
	self.has_manager = false;
	if (self.vanilla) self.vanilla.free();
	self.vanilla = null;
	self.vanilla_game_path.free(self.allocator);
	foreach (&line : self.mailbox_lines) line.free(self.allocator);
	self.mailbox_lines.free();
	self.mailbox_lock.destroy();
	self.rows.free();
	self.forget_row_widgets();
	self.row_widgets.free();
	self.resolver_rows.free();
	self.selected_mod_id.free(self.allocator);
	self.rename_mod_id.free(self.allocator);
	self.install_archive_path.free(self.allocator);
	if (self.install_chooser) self.install_chooser.destroy();
	self.install_chooser = null;
	foreach (&text : self.resolver_button_texts) text.free(self.allocator);
	foreach (&folder : self.pending_seed_folders) folder.free(self.allocator);
	self.pending_seed_folders.free();
	if (is_set(self.row_menu)) self.row_menu.destroy();
	foreach (texture : self.row_icon_textures)
	{
		if (is_set(texture)) texture.destroy();
	}
	self.status.free(self.allocator);
}

<* Replaces an owned string (the old one freed). *>
fn void ModManagerTab.set_owned(&self, String* slot, String text)
{
	String copy = text.copy(self.allocator);
	slot.free(self.allocator);
	*slot = copy;
}

<* The actions of mod_manager.xml and mod_conflict_resolver.xml, and the conflict list's callbacks. Zig: bindActions. *>
fn void bind_actions(App* app)
{
	app.bind_action("mm.install", &on_install);
	app.bind_action("mi.ok", &on_chooser_install);
	app.bind_action("mi.cancel", &on_chooser_cancel);
	mod_install_chooser::bind_actions(app);
	app.bind_action("mm.reload", &on_reload);
	app.bind_action("mm.row.up", &on_row_button);
	app.bind_action("mm.row.down", &on_row_button);
	app.bind_action("mm.row.delete", &on_row_button);
	app.bind_action("mm.apply", &on_apply);
	app.bind_action("mm.open_resolver", &on_open_resolver);
	app.bind_action("mm.resolve_existing", &on_resolve_existing);
	app.bind_action("mm.resolve_incoming", &on_resolve_incoming);
	app.bind_action("mm.resolve_all_existing", &on_resolve_all);
	app.bind_action("mm.resolve_all_incoming", &on_resolve_all);
	app.bind_action("mm.resolver_close", &on_resolver_close);
	app.bind_action("mm.resolver_diff_layout", &on_resolver_diff_layout);
	app.bind_action("mm.menu.rename", &on_menu_rename);
	app.bind_action("mm.menu.move_up", &on_move_up);
	app.bind_action("mm.menu.move_down", &on_move_down);
	app.bind_action("mm.menu.delete", &on_uninstall);
	app.bind_action("mm.rename_ok", &on_rename_ok);
	app.bind_action("mm.rename_cancel", &on_rename_cancel);
	ModManagerTab* self = &app.mod_manager_tab;
	self.make_row_menu();
	foreach (index, svg : ROW_ICON_SVGS)
	{
		if (try texture = raven::texture_create_from_svg((ZString)svg.ptr, svg.len, ROW_ICON_SCALE)) self.row_icon_textures[index] = texture;
	}
	self.conflict_list.set_item_color_callback(&conflict_row_color, app);
	self.conflict_list.set_selection_changed_callback(&on_conflict_selected, app);
	self.conflict_detail.set_read_only(true);
	self.conflict_detail.set_word_wrap(false);
	self.rebuild_rows();
	self.show_all(app);
	self.remake_row_widgets(app);
}

<*
 Generate Mod asks first: false (and the resolver opens) while switched-on mods have unresolved conflicts, or while a
 Mod Manager job is still writing to the mods folder. Zig: allowsGeneration.
*>
fn bool allows_generation(App* app)
{
	ModManagerTab* self = &app.mod_manager_tab;
	if (self.job_running)
	{
		raven::message_box(app.window, "Mod Manager", "The Mod Manager is still working on your mods. Wait until it is done, then press Generate Mod again.", MessageButtons.OK);
		return false;
	}
	if (!self.has_manager) return true;
	manager::ConflictValidation validation = self.manager.validate_active_mod_conflicts(self.allocator);
	defer if (validation.unresolved_conflicts.ptr) alloc::free(self.allocator, validation.unresolved_conflicts.ptr);
	if (validation.is_clear()) return true;
	String detail = generation_stop_detail(app.frame_allocator(), validation.unresolved_conflicts.len,
		validation.unresolved_conflicts[0].relative_path);
	app.log_error(error_context::make(manager::UNRESOLVED_MOD_CONFLICTS, COMPONENT_NAME).with_detail(detail));
	app.write_fmt("Generate Mod stopped: %s Choose which mod wins in the box (or on the Mod Manager tab), then generate again.", detail);
	self.generation_waiting = true;
	self.open_resolver(app);
	return false;
}

<*
 A seed was made into `seed_folder` (Generate Mod, Generate Test Seed, Rebuild): it joins the list (or is compared
 again after a rebuild) once nothing else is working. The string is the caller's (copied). Zig: adoptNewSeed.
*>
fn void adopt_new_seed(App* app, String seed_folder)
{
	update(app, { .kind = NEW_SEED_MADE, .text = seed_folder });
}

<* Installs `archive_path` as Install Mod does once its file dialog is answered (the UI scripts). Zig: installArchive. *>
fn void install_archive(App* app, String archive_path)
{
	ModManagerTab* self = &app.mod_manager_tab;
	if (self.job_running || !self.has_manager) return;
	self.start_job(app, INSTALL, archive_path);
}

<* The window's seed list changed (a seed made, played, rebuilt): the seeds' folders are followed on the next tick. *>
fn void seeds_may_have_changed(App* app)
{
	app.mod_manager_tab.seed_refresh_wanted = true;
}

// ------------------------------------------------------------------------------------------------------- update

<* Changes the model by `message` and shows the result. Zig: update. *>
fn void update(App* app, ModManagerMessage message)
{
	ModManagerTab* self = &app.mod_manager_tab;
	switch (message.kind)
	{
		case TIMER_TICKED:
			self.drain_mailbox_lines(app);
			if (self.job_running && self.take_outcome_if_done(app)) self.show_all(app);
			// a drag let go outside the list (the rows never saw the button come up)
			if (self.has_drag && !app.window.is_mouse_button_down(MouseButton.LEFT)) self.finish_drag(app);
			if (!self.job_running && !app.busy)
			{
				if (self.pending_seed_folders.len() > 0)
				{
					// why it can't fail: the list was just seen not empty
					String folder = self.pending_seed_folders.pop_first()!!;
					defer folder.free(self.allocator);
					self.start_job(app, ADOPT_SEED, folder);
				}
				else if (self.seed_refresh_wanted)
				{
					self.follow_seed_folders(app);
				}
			}
			if (self.rows_dirty && !self.has_drag) self.remake_row_widgets(app);
			if (self.install_chooser) self.install_chooser.update(app, { .kind = TIMER_TICKED });
			return;
		case NEW_SEED_MADE:
			self.pending_seed_folders.push(message.text.copy(self.allocator));
			return;
		case ROW_MENU_REQUESTED:
			update(app, { .kind = MOD_ROW_SELECTED, .row = message.row });
			if (!is_set(self.row_menu)) return;
			if (is_set(self.row_menu_delete_item))
			{
				ModRow* mod_row = self.rows.mod_at(message.row);
				self.row_menu_delete_item.set_text(delete_item_text(mod_row != null && mod_row.is_seed));
			}
			self.row_menu.open(app.window, message.x, message.y);
			return;
		case RENAME_REQUESTED:
			self.open_rename_box(app);
			return;
		// selecting a row or a conflict changes nothing on disk: allowed while a job runs
		case MOD_ROW_SELECTED:
			ModRow* mod_row = self.rows.mod_at(message.row);
			if (!mod_row) return;
			self.set_owned(&self.selected_mod_id, mod_row.mod_id);
			self.show_row_highlights();
			return;
		case CONFLICT_ROW_SELECTED:
			self.show_conflict_detail(app, message.index, self.conflict_detail);
			return;
		case RESOLVER_ROW_SELECTED:
			self.show_resolver_button_names(app, message.index);
			if (!is_set(self.resolver_detail)) return;
			if (message.index < 0 || (usz)message.index >= (usz)self.resolver_rows.len())
			{
				self.resolver_detail.set_text("");
				self.show_conflict_versions(app, -1);
				return;
			}
			self.show_conflict_detail(app, (int)self.resolver_rows[(sz)message.index], self.resolver_detail);
			self.show_conflict_versions(app, (int)self.resolver_rows[(sz)message.index]);
			return;
		case DIFF_LAYOUT_CHOSEN:
			self.diff_side_by_side = message.switched_on;
			self.show_diff_layout();
			return;
		default:
			break;
	}
	if (self.job_running)
	{
		app.write("The Mod Manager is still working; try again in a moment.");
		// a checkbox ticked meanwhile goes back to what the model says
		self.rows_dirty = true;
		return;
	}
	if (!self.has_manager) return;
	ModManager* mod_manager = &self.manager;
	switch (message.kind)
	{
		case TIMER_TICKED:
		case MOD_ROW_SELECTED:
		case CONFLICT_ROW_SELECTED:
		case RESOLVER_ROW_SELECTED:
		case DIFF_LAYOUT_CHOSEN:
		case NEW_SEED_MADE:
		case ROW_MENU_REQUESTED:
		case RENAME_REQUESTED:
			unreachable("handled and returned above");
		case RENAME_CONFIRMED:
			if (self.rename_mod_id.len == 0) return;
			if (catch failure = mod_manager.rename_mod(self.rename_mod_id, message.text))
			{
				self.report_failure(app, "The mod couldn't be renamed", failure, "Its manifest.json couldn't be written.");
				return;
			}
			self.close_rename_box();
			self.rebuild_rows();
			self.show_all(app);
		case INSTALL_REQUESTED:
			String archive_path = choose_archive(app);
			if (archive_path.len == 0) return;
			self.start_job(app, INSTALL, archive_path);
		case INSTALL_CHOICE_CONFIRMED:
			ModInstallChooser* chooser = self.install_chooser;
			if (!chooser || !chooser.can_install()) return;
			// copied before the chooser closes (closing it frees it)
			Job* job = self.new_job(INSTALL);
			alloc::Allocator arena = &job.arena;
			job.has_choice = true;
			job.choice = {
				.display_name = chooser.typed_name().copy(arena),
				.chosen_names = chooser.chosen_archive_names(arena),
			};
			job.argument = chooser.archive_path.copy(arena);
			chooser.close();
			self.start_prepared_job(app, job);
		case RELOAD_REQUESTED:
			self.start_job(app, RELOAD, "");
		case DEPLOY_REQUESTED:
			self.deploy_if_clear(app);
		case MOD_SWITCHED:
			ModRow* mod_row = self.rows.mod_at(message.row);
			if (!mod_row) return;
			if (mod_row.is_seed)
			{
				self.switch_seed(app, mod_row.mod_id, message.switched_on);
				return;
			}
			if (catch failure = mod_manager.set_mod_enabled(mod_row.mod_id, message.switched_on))
			{
				self.report_failure(app, "The mod couldn't be switched", failure, "system_manifest.json couldn't be written.");
				return;
			}
			self.after_model_change(app);
		case MOD_DROPPED:
			ModRow* mod_row = self.rows.mod_at(message.row);
			if (!mod_row) return;
			if (catch failure = mod_manager.move_mod_to_position(mod_row.mod_id, message.position))
			{
				self.report_failure(app, "The mod couldn't be moved", failure, "system_manifest.json couldn't be written.");
				return;
			}
			self.after_model_change(app);
		case MOVE_REQUESTED:
			if (self.selected_mod_id.len == 0)
			{
				app.write("Mod Manager: click a mod first.");
				return;
			}
			if (catch failure = mod_manager.move_mod_priority(self.selected_mod_id, message.direction))
			{
				if (failure == manager::MOD_NOT_INSTALLED) return;
				self.report_failure(app, "The mod couldn't be moved", failure, "system_manifest.json couldn't be written.");
				return;
			}
			self.after_model_change(app);
		case UNINSTALL_REQUESTED:
			if (self.selected_mod_id.len == 0)
			{
				app.write("Mod Manager: click the mod to uninstall first.");
				return;
			}
			manifest::ModManifest* mod = mod_manager.find_mod(self.selected_mod_id);
			if (!mod) return;
			bool is_seed = mod.is_seed();
			String question = uninstall_question(app.frame_allocator(), is_seed, mod.shown_name());
			if (!self.auto_confirm && raven::message_box(app.window, uninstall_box_title(is_seed), app.z(question), MessageButtons.YES_NO) != MessageResult.YES) return;
			self.start_job(app, UNINSTALL, self.selected_mod_id);
		case RESOLVER_REQUESTED:
			self.open_resolver(app);
		case CONFLICT_CHOICE_MADE:
			if (message.index < 0 || (usz)message.index >= (usz)self.resolver_rows.len()) return;
			ConflictRow* conflict_row = &self.rows.conflicts[(sz)self.resolver_rows[(sz)message.index]];
			String winner = message.incoming_wins ? conflict_row.incoming_mod_id : conflict_row.existing_mod_id;
			String loser = message.incoming_wins ? conflict_row.existing_mod_id : conflict_row.incoming_mod_id;
			if (catch failure = mod_manager.resolve_conflict(conflict_row.relative_path, winner, loser))
			{
				self.report_failure(app, "The choice couldn't be saved", failure, "system_manifest.json couldn't be written.");
				return;
			}
			self.after_model_change(app);
		case ALL_CONFLICTS_SETTLED:
			foreach (&conflict_row : self.rows.conflicts)
			{
				if (conflict_row.has_winner) continue;
				String winner = message.incoming_wins ? conflict_row.incoming_mod_id : conflict_row.existing_mod_id;
				String loser = message.incoming_wins ? conflict_row.existing_mod_id : conflict_row.incoming_mod_id;
				if (catch failure = mod_manager.resolve_conflict(conflict_row.relative_path, winner, loser))
				{
					self.report_failure(app, "The choice couldn't be saved", failure, "system_manifest.json couldn't be written.");
					return;
				}
			}
			self.after_model_change(app);
	}
}

<*
 After a change of the model on this thread: the view, the resolver (when conflicts appeared or remain), and a deploy
 when none is left. Zig: afterModelChange.
*>
fn void ModManagerTab.after_model_change(&self, App* app)
{
	self.rebuild_rows();
	self.show_all(app);
	self.refresh_resolver(app);
	if (self.rows.unresolved_count() > 0)
	{
		if (!is_set(self.resolver_list)) self.open_resolver(app);
		return;
	}
	self.close_resolver();
	if (self.generation_waiting)
	{
		self.generation_waiting = false;
		app.write("Mod Manager: every conflict is settled. Press Generate Mod again to make your seed.");
	}
	self.deploy_if_clear(app);
}

fn void ModManagerTab.deploy_if_clear(&self, App* app)
{
	if (self.rows.unresolved_count() > 0)
	{
		self.set_status("Resolve the conflicts first: until then your mods aren't put into the game.");
		self.show_all(app);
		self.open_resolver(app);
		return;
	}
	self.start_job(app, DEPLOY, "");
}

fn void ModManagerTab.set_status(&self, String text) => self.set_owned(&self.status, text);

fn void ModManagerTab.report_failure(&self, App* app, String title, fault failure, String detail)
{
	self.set_status(title);
	self.show_all(app);
	app.report_error(title, error_context::make(failure, COMPONENT_NAME).with_detail(detail));
}

// ------------------------------------------------------------------------------------------------- dragging

<*
 The mouse moved with a row held down: past the threshold it is a drag, and the row it would land above is outlined.
 True when the event was the drag's. Zig: followDrag.
*>
fn bool ModManagerTab.follow_drag(&self, float mouse_y)
{
	if (!self.has_drag) return false;
	if (!self.drag.is_moving)
	{
		if (!moved_past_threshold(self.drag.start_y, mouse_y)) return true;
		self.drag.is_moving = true;
	}
	@pool()
	{
		float[] middles = alloc::alloc_array(tmem, float, (usz)self.row_widgets.len());
		foreach (index, widgets : self.row_widgets)
		{
			float x, y, width, height;
			widgets.row.get_rect(&x, &y, &width, &height);
			middles[index] = y + height / 2;
		}
		self.drag.target_position = drop_position(middles, self.drag.source_row, mouse_y);
	};
	self.show_drop_place();
	return true;
}

<* The button came up: a drag that moved puts the mod at its new place. Zig: finishDrag. *>
fn void ModManagerTab.finish_drag(&self, App* app)
{
	if (!self.has_drag) return;
	DragState drag = self.drag;
	self.has_drag = false;
	self.show_row_highlights();
	if (!drag.is_moving || drag.target_position == drag.source_row) return;
	update(app, { .kind = MOD_DROPPED, .row = drag.source_row, .position = drag.target_position });
}

<* While a row is dragged: it is shaded, and the row it would land above (or the last row, for the bottom) outlined. *>
fn void ModManagerTab.show_drop_place(&self)
{
	if (!self.has_drag) return;
	foreach (widgets : self.row_widgets) set_border_outline(widgets.row, 0, NO_ROW_BACKGROUND);
	usz row_count = (usz)self.row_widgets.len();
	if (try row_index = outlined_row(row_count, self.drag.source_row, self.drag.target_position))
	{
		set_border_outline(self.row_widgets[(sz)row_index].row, 2, DROP_OUTLINE);
	}
	if (self.drag.source_row < row_count) set_border_background(self.row_widgets[(sz)self.drag.source_row].row, DRAGGED_ROW_BACKGROUND);
}

fn void set_border_outline(Border border, float width, themes::Color color) @local => border.set_outline(width, color.r, color.g, color.b, color.a);
fn void set_border_background(Border border, themes::Color color) @local => border.set_background(color.r, color.g, color.b, color.a);
fn void set_label_color(Label label, themes::Color color) @local => label.set_color(color.r, color.g, color.b, color.a);

// ------------------------------------------------------------------------------------------------------- jobs

<* A job of `kind` with its own arena (its strings go there). *>
fn Job* ModManagerTab.new_job(&self, JobKind kind)
{
	Job* job = alloc::new(self.allocator, Job, { .tab = self, .kind = kind });
	job.arena.init(self.allocator, 16 * 1024);
	return job;
}

<* Starts `kind` on the worker thread with the window's game and output folder. Zig: startJob. *>
fn void ModManagerTab.start_job(&self, App* app, JobKind kind, String argument)
{
	Job* job = self.new_job(kind);
	job.argument = argument.copy(&job.arena);
	self.start_prepared_job(app, job);
}

<* Starts `job` (it is the worker's from here on, or freed when it can't start). Zig: startJobWithChoice. *>
fn void ModManagerTab.start_prepared_job(&self, App* app, Job* job)
{
	if (self.job_running || app.busy)
	{
		if (!self.job_running)
		{
			app.write("Mod Manager: wait until the seed is made (the mods folder is in use).");
			self.rows_dirty = true;
		}
		free_job(self.allocator, job);
		return;
	}
	alloc::Allocator arena = &job.arena;
	JobKind kind = job.kind;
	String game_path = gamefiles::clean_path(arena, app.romfs_in.get_text().str_view());
	String mods_folder = app.out_in.get_text().str_view().trim(" \t").copy(arena);
	if ((kind == DEPLOY || kind == UNINSTALL) && mods_folder.len == 0)
	{
		free_job(self.allocator, job);
		self.report_failure(app, "No output folder", gamefiles::FILE_NOT_FOUND, "Choose the output folder on the General Settings tab (Auto Detect finds your game's mods folder): your mods are put there.");
		return;
	}
	// an install without a game: an HSML code mod needs none (the engine says so for a game-file mod)
	if ((kind == RELOAD || kind == ADOPT_SEED) && game_path.len == 0)
	{
		free_job(self.allocator, job);
		self.report_failure(app, "No game chosen", gamefiles::FILE_NOT_FOUND, "Choose your game (.nup or romfs folder) on the General Settings tab first: mods are compared with it.");
		return;
	}
	job.game_path = game_path;
	job.mods_folder = mods_folder;
	if (self.has_worker)
	{
		(void)self.worker.join();
		self.has_worker = false;
	}
	if (kind == INSTALL) self.set_owned(&self.install_archive_path, job.argument);
	self.job_running = true;
	self.deploy_after_job = deploys_after(kind);
	self.set_status(job_status_text(kind));
	self.show_all(app);
	if (catch failure = self.worker.create(&worker_thread_main, job))
	{
		self.job_running = false;
		free_job(self.allocator, job);
		self.report_failure(app, "The Mod Manager couldn't start", failure, "The worker thread could not be started.");
		return;
	}
	self.has_worker = true;
}

<* The worker's Progress: every line goes to the mailbox. Zig: mailboxLine. *>
fn void mailbox_line(void* context, String line) @local
{
	ModManagerTab* self = context;
	String copy = line.copy(self.allocator);
	self.mailbox_lock.lock();
	defer self.mailbox_lock.unlock();
	self.mailbox_lines.push(copy);
}

fn int worker_thread_main(void* context) @local
{
	Job* job = context;
	// why: C3 makes scratch memory (tmem) only on the main thread, and the engine uses it
	@pool_init(mem, 64 * 1024)
	{
		job.tab.worker_main(job);
	};
	return 0;
}

fn void ModManagerTab.worker_main(&self, Job* job)
{
	defer free_job(self.allocator, job);
	Progress progress = { .context = self, .write_fn = &mailbox_line };
	// failure_detail and summary are owned (freed when the outcome is collected): zeroed, never a literal
	JobOutcome outcome = { .kind = job.kind, .failure_title = "" };
	String? summary = self.run_job(job, &progress);
	if (catch failure = summary)
	{
		outcome.has_failure = true;
		outcome.failure = error_context::make(failure, COMPONENT_NAME);
		// not packed the usual way: the player chooses the files (not again after a choice)
		outcome.needs_file_choice = needs_file_choice(job.kind, job.has_choice, failure);
		outcome.failure_title = job_failure_title(job.kind);
		outcome.failure_detail = progress.failure_message().copy(self.allocator);
	}
	else
	{
		outcome.summary = summary;
	}
	self.mailbox_lock.lock();
	defer self.mailbox_lock.unlock();
	self.mailbox_outcome = outcome;
	self.has_mailbox_outcome = true;
}

<*
 The job itself (on the worker; the manager belongs to it until the outcome is collected). Returns the summary line
 (in the tab's allocator). Zig: runJob.
*>
fn String? ModManagerTab.run_job(&self, Job* job, Progress* progress)
{
	// why the manager is there: jobs are only started with one
	ModManager* mod_manager = &self.manager;
	alloc::Allocator allocator = self.allocator;
	switch (job.kind)
	{
		case INSTALL:
			// an HSML code mod needs no game: without one, only a game-file mod fails (and says to choose the game)
			VanillaBase* base = job.game_path.len > 0 ? self.open_vanilla(job.game_path, progress) ?? null : null;
			String mod_id;
			if (job.has_choice)
			{
				mod_id = mod_manager.install_chosen_archive_files(job.argument, job.choice, base, progress)!;
			}
			else
			{
				mod_id = mod_manager.install_mod_archive(job.argument, base, progress)!;
			}
			manifest::ModManifest* mod = mod_manager.find_mod(mod_id);
			// why not null: just installed
			assert(mod != null);
			return installed_summary_text(allocator, mod.shown_name(), (usz)mod.diffs.len());
		case RELOAD:
			// the records first (system_manifest.json, each manifest.json), as they are on disk now
			ModManager reloaded = manager::load(allocator, self.environment.app_dir);
			mod_manager.free();
			self.manager = reloaded;
			// then every mod's files (code mods need no game)
			VanillaBase* base = job.game_path.len > 0 ? self.open_vanilla(job.game_path, progress) ?? null : null;
			mod_manager.reload_mod_files_from_disk(base, progress)!;
			return reloaded_summary_text(allocator, (usz)mod_manager.mods.len());
		case UNINSTALL:
			manifest::ModManifest* mod = mod_manager.find_mod(job.argument);
			if (!mod) return manager::MOD_NOT_INSTALLED~;
			// made first: uninstalling frees the mod's name
			String summary = uninstalled_summary_text(allocator, mod.is_seed(), mod.shown_name());
			// a safe remove: the game's mods folder is cleaned (and what the mod replaced put back) before the mod is
			// deleted, so a failure leaves it installed (manager.remove_mod_safely)
			if (catch failure = self.remove_mod_safely(job, progress))
			{
				summary.free(allocator);
				return failure~;
			}
			return summary;
		case ADOPT_SEED:
			VanillaBase* base = self.open_vanilla(job.game_path, progress)!;
			String seed_folder = job.argument;
			String seed_id = mod_manager.register_seed(saves::seed_name(fs::basename(seed_folder)), seed_folder, base, progress)!;
			manifest::ModManifest* seed = mod_manager.find_mod(seed_id);
			// why not null: just registered
			assert(seed != null);
			return seed_added_summary_text(allocator, seed.shown_name(), (usz)seed.diffs.len());
		case DEPLOY:
			return self.run_deploy(job, progress);
	}
}

<* The deploy job (on the worker): the mods into the game, then Longshot's mod manifests. Zig: runJob's deploy. *>
fn String? ModManagerTab.run_deploy(&self, Job* job, Progress* progress) => @pool()
{
	ModManager* mod_manager = &self.manager;
	// the game is only needed to merge; without one the files that need no merge are still deployed
	VanillaBase* base = job.game_path.len > 0 ? self.open_vanilla(job.game_path, progress) ?? null : null;
	// HSML code mods go into the port's own folder (PC build) or the emulator's mods folder (Switch build)
	manager::CodeTargets code_targets = manager::code_targets_for(tmem, self.environment, job.mods_folder);
	manager::DeployReport report = mod_manager.deploy_merged_mod_assets(job.mods_folder, code_targets, base, progress)!;
	// a Longshot Nightly profile loads only mod folders with a mod.toml (older builds: mod.json)
	usz? manifests_written = manager::write_longshot_mod_manifests(tmem, self.environment, job.mods_folder,
		mod_manager.deployed_folder_names(tmem));
	if (catch failure = manifests_written)
	{
		return progress.fail(failure, "The mods were put into the game, but Longshot's mod.toml couldn't be written next to them (%s).",
			manager::zig_error_name(failure))~;
	}
	if (manifests_written > 0)
	{
		progress.log("Mod Manager: wrote mod.toml for %d mod folders and switched them on (Longshot Nightly needs one in each).", manifests_written);
	}
	return deploy_summary_text(self.allocator, report);
}

<*
 The uninstall job (on the worker): ModManager.remove_mod_safely into the output folder, then Longshot's mod manifests
 as after a deploy; the deploy's summary goes to the log.
*>
fn void? ModManagerTab.remove_mod_safely(&self, Job* job, Progress* progress) => @pool()
{
	ModManager* mod_manager = &self.manager;
	// the game is only needed to merge (other mods' files that the removed one shared)
	VanillaBase* base = job.game_path.len > 0 ? self.open_vanilla(job.game_path, progress) ?? null : null;
	manager::CodeTargets code_targets = manager::code_targets_for(tmem, self.environment, job.mods_folder);
	manager::DeployReport report = mod_manager.remove_mod_safely(job.argument, job.mods_folder, code_targets, base, progress)!;
	(void)manager::write_longshot_mod_manifests(tmem, self.environment, job.mods_folder, mod_manager.deployed_folder_names(tmem));
	progress.log("Mod Manager: %s", deploy_summary_text(tmem, report));
}

<* The game, opened once and kept for the next jobs (opened again when another game is chosen). Zig: openVanilla. *>
fn VanillaBase*? ModManagerTab.open_vanilla(&self, String game_path, Progress* progress)
{
	if (self.vanilla)
	{
		if (self.vanilla_game_path == game_path) return self.vanilla;
		self.vanilla.free();
		self.vanilla = null;
	}
	VanillaBase* base = vanilla_cache::open(self.allocator, game_path, progress)!;
	self.vanilla = base;
	self.set_owned(&self.vanilla_game_path, game_path);
	return base;
}

fn void ModManagerTab.drain_mailbox_lines(&self, App* app)
{
	self.mailbox_lock.lock();
	defer self.mailbox_lock.unlock();
	foreach (&line : self.mailbox_lines)
	{
		app.write(*line);
		line.free(self.allocator);
	}
	self.mailbox_lines.clear();
}

<* When the job is done: its outcome shown, the worker joined, and the next step (the resolver or a deploy). *>
fn bool ModManagerTab.take_outcome_if_done(&self, App* app)
{
	JobOutcome outcome;
	{
		self.mailbox_lock.lock();
		defer self.mailbox_lock.unlock();
		if (!self.has_mailbox_outcome) return false;
		outcome = self.mailbox_outcome;
		self.has_mailbox_outcome = false;
	}
	if (self.has_worker) (void)self.worker.join();
	self.has_worker = false;
	self.job_running = false;
	self.collect_outcome(app, outcome);
	return true;
}

<* An outcome nobody will show (the window is closing): only freed. *>
fn void ModManagerTab.drop_outcome(&self)
{
	if (!self.has_mailbox_outcome) return;
	self.mailbox_outcome.failure_detail.free(self.allocator);
	self.mailbox_outcome.summary.free(self.allocator);
	self.has_mailbox_outcome = false;
}

<* Shows a job's outcome. Zig: collectOutcome. *>
fn void ModManagerTab.collect_outcome(&self, App* app, JobOutcome outcome)
{
	defer outcome.failure_detail.free(self.allocator);
	defer outcome.summary.free(self.allocator);
	self.rebuild_rows();
	if (outcome.needs_file_choice)
	{
		self.deploy_after_job = false;
		self.show_all(app);
		app.write_fmt("Mod Manager: %s", outcome.failure_detail);
		self.open_install_chooser(app);
		return;
	}
	if (outcome.has_failure)
	{
		self.deploy_after_job = false;
		self.set_status(outcome.failure_title);
		self.show_all(app);
		app.write_fmt("Mod Manager: %s", outcome.failure_title);
		app.report_error(outcome.failure_title, outcome.failure.with_detail(outcome.failure_detail));
		return;
	}
	self.set_status(outcome.summary);
	app.write_fmt("Mod Manager: %s", outcome.summary);
	self.show_all(app);
	if (self.deploy_after_job)
	{
		self.deploy_after_job = false;
		self.after_model_change(app);
	}
	else if (outcome.kind == RELOAD && self.rows.unresolved_count() > 0)
	{
		self.open_resolver(app);
	}
}

// ------------------------------------------------------------------------------------------------------- view

<* Copies what the view shows out of the manager (on the UI thread, while no job runs). Zig: rebuildRows. *>
fn void ModManagerTab.rebuild_rows(&self)
{
	self.rows.clear();
	self.rows_dirty = true;
	if (!self.has_manager) return;
	self.rows.rebuild(&self.manager);
}

<* Writes the model into the page (the mod rows themselves on the next timer tick: `remake_row_widgets`). Zig: showAll. *>
fn void ModManagerTab.show_all(&self, App* app)
{
	alloc::Allocator frame_memory = app.frame_allocator();
	self.rows_dirty = true;
	self.conflict_list.clear_items();
	foreach (&row : self.rows.conflicts) self.conflict_list.add_item(app.z(conflict_row_text(frame_memory, row)));
	if (self.rows.conflicts.len() > 0)
	{
		self.conflict_list.set_selected(0);
		self.show_conflict_detail(app, 0, self.conflict_detail);
	}
	else
	{
		self.conflict_detail.set_text("");
	}

	String mods_folder = app.out_in.get_text().str_view().trim(" \t");
	self.target_label.set_text(app.z(target_label_text(frame_memory, mods_folder)));

	String summary = page_summary_text(frame_memory, (usz)self.rows.mods.len(), self.rows.shared_file_count,
		self.rows.unresolved_count());
	self.status_label.set_text(app.z(status_label_text(frame_memory, self.status, summary)));
	foreach (button : self.action_buttons) button.set_enabled(!self.job_running && self.has_manager);
}

<* Makes the mod rows again from mod_row.xml (from the timer only: never inside a row's own callback). *>
fn void ModManagerTab.remake_row_widgets(&self, App* app)
{
	self.rows_dirty = false;
	// the same mods in the same order: the rows are updated in place. Why: a row made anew under a mouse that hasn't
	// moved doesn't know it is hovered, so the player's next click there (ticking the box again) was missed.
	if (self.rows_show_same_mods())
	{
		self.update_row_widgets_in_place(app);
		return;
	}
	self.mod_rows_box.clear_children();
	self.forget_row_widgets();
	self.no_mods_label.set_visibility(self.rows.mods.len() == 0 ? Visibility.VISIBLE : Visibility.COLLAPSED);
	foreach (row_index, &mod_row : self.rows.mods)
	{
		RowWidgets? widgets = make_row_widgets(app, mod_row, (usz)row_index);
		if (catch widgets)
		{
			self.set_status("A row of the mod list couldn't be made (src/ui/pages/mod_row.xml).");
			break;
		}
		self.mod_rows_box.add_child(widgets.row);
		self.row_widgets.push(widgets);
	}
	self.show_row_highlights();
}

<* True when the rows on screen were made for exactly the mods of `rows.mods`, in the same order. *>
fn bool ModManagerTab.rows_show_same_mods(&self)
{
	if (self.row_widgets.len() != self.rows.mods.len() || self.row_widgets.len() == 0) return false;
	foreach (index, widgets : self.row_widgets)
	{
		if (widgets.mod_id != self.rows.mods[index].mod_id) return false;
	}
	return true;
}

<* Writes each mod's name, on/off state and info into its existing row. *>
fn void ModManagerTab.update_row_widgets_in_place(&self, App* app)
{
	self.updating_rows_in_place = true;
	defer self.updating_rows_in_place = false;
	foreach (index, widgets : self.row_widgets)
	{
		ModRow* mod_row = &self.rows.mods[index];
		widgets.checkbox.set_text(app.z(mod_row.display_name));
		bool switched_on = mod_row.state != DISABLED;
		if (widgets.checkbox.is_checked() != switched_on) widgets.checkbox.set_checked(switched_on);
		widgets.info.set_text(app.z(mod_row.info));
		// the colour the row was made with: red for a conflict, else the muted text of mod_row.xml's Class="Muted"
		themes::CodeColors colors = themes::code_colors();
		set_label_color(widgets.info, mod_row.state == HAS_UNRESOLVED_CONFLICT ? colors.danger : colors.muted);
	}
	self.show_row_highlights();
}

fn void ModManagerTab.forget_row_widgets(&self)
{
	foreach (&widgets : self.row_widgets) widgets.mod_id.free(self.allocator);
	self.row_widgets.clear();
}

excuse ROW_NOT_MADE @local;

<* One mod row from mod_row.xml, its index riding on its widgets. Zig: makeRowWidgets. *>
fn RowWidgets? make_row_widgets(App* app, ModRow* mod_row, usz row_index) @local
{
	ModManagerTab* self = &app.mod_manager_tab;
	Widget content = raven::widget_create_from_xml((ZString)ROW_XML.ptr, ROW_XML.len) ?? ROW_NOT_MADE~!;
	Widget checkbox = content.find("mm_row_check");
	Widget info = content.find("mm_row_info");
	bool complete = content.get_type() == BORDER && is_set(checkbox) && checkbox.get_type() == CHECKBOX && is_set(info)
		&& info.get_type() == LABEL;
	if (!complete)
	{
		content.destroy();
		return ROW_NOT_MADE~;
	}
	((Checkbox)checkbox).set_text(app.z(mod_row.display_name));
	// checked before the callback is set, so making the row reports nothing
	((Checkbox)checkbox).set_checked(mod_row.state != DISABLED);
	((Label)info).set_text(app.z(mod_row.info));
	if (mod_row.state == HAS_UNRESOLVED_CONFLICT) set_label_color((Label)info, themes::code_colors().danger);
	// the row's index rides along with its widgets (+1: a null handle means none)
	void* handle = (void*)(uptr)(row_index + 1);
	content.set_user_handle(handle);
	checkbox.set_user_handle(handle);
	((Checkbox)checkbox).set_changed_callback(&on_row_checkbox_changed, app);
	content.set_event_callback(&on_row_event, app);
	Widget grip = content.find("mm_row_grip");
	if (is_set(grip)) grip.set_cursor(Cursor.RESIZE_V);
	foreach (button_name : ROW_BUTTON_NAMES)
	{
		Widget button = content.find(button_name);
		if (is_set(button)) button.set_user_handle(handle);
	}
	foreach (index, icon_name : ROW_ICON_NAMES)
	{
		Widget icon = content.find(icon_name);
		if (!is_set(icon) || icon.get_type() != IMAGE) continue;
		Texture texture = self.row_icon_textures[index];
		if (is_set(texture)) ((Image)icon).set_texture(texture);
		icon.set_size(ROW_ICON_SIZE, ROW_ICON_SIZE);
	}
	return { .row = (Border)content, .checkbox = (Checkbox)checkbox, .info = (Label)info, .mod_id = mod_row.mod_id.copy(self.allocator) };
}

<* The row a widget belongs to (its user handle, made by `make_row_widgets`); false when it has none. *>
fn bool row_index_of_widget(Widget widget, usz* row) @local
{
	void* handle = widget.get_user_handle();
	if (!handle) return false;
	*row = (usz)(uptr)handle - 1;
	return true;
}

<* The selected row's background (no drag shown). Zig: showRowHighlights. *>
fn void ModManagerTab.show_row_highlights(&self)
{
	foreach (row_index, widgets : self.row_widgets)
	{
		set_border_outline(widgets.row, 0, NO_ROW_BACKGROUND);
		bool is_selected = row_index < self.rows.mods.len() && self.rows.mods[row_index].mod_id == self.selected_mod_id;
		set_border_background(widgets.row, is_selected ? SELECTED_ROW_BACKGROUND : NO_ROW_BACKGROUND);
	}
}

<*
 Shows conflict `row_index` down to the bytes in `view` (made the first time and kept with the row). Reads the mods'
 files and the game's, so it waits while a job has the manager. Zig: showConflictDetail.
*>
fn void ModManagerTab.show_conflict_detail(&self, App* app, int row_index, TextEditor view)
{
	if (row_index < 0 || (usz)row_index >= (usz)self.rows.conflicts.len())
	{
		view.set_text("");
		return;
	}
	ConflictRow* row = &self.rows.conflicts[(sz)row_index];
	if (!row.has_byte_detail)
	{
		if (self.job_running)
		{
			view.set_text("The Mod Manager is working; select the file again in a moment to see its bytes.");
			return;
		}
		String? detail = self.describe_conflict_row(app, row);
		if (catch failure = detail)
		{
			detail = string::format(self.allocator, "%s\nIts bytes couldn't be read (%s).", row.relative_path, manager::zig_error_name(failure));
		}
		row.byte_detail = detail!!;
		row.has_byte_detail = true;
	}
	view.set_text(app.z(row.byte_detail));
}

<*
 Shows conflict `row_index`'s two versions in the resolver's diff view (read the first time and kept with the row),
 the older mod on the left; hides the view when there is no such row or the versions can't be read. Reads the mods'
 files, so it waits while a job has the manager, as `show_conflict_detail` does.
*>
fn void ModManagerTab.show_conflict_versions(&self, App* app, int row_index)
{
	if (!is_set(self.resolver_diff)) return;
	if (row_index < 0 || (usz)row_index >= (usz)self.rows.conflicts.len())
	{
		self.resolver_diff.set_visibility(Visibility.COLLAPSED);
		return;
	}
	ConflictRow* row = &self.rows.conflicts[(sz)row_index];
	if (!row.has_versions)
	{
		if (self.job_running)
		{
			// the byte view says to select the file again in a moment
			self.resolver_diff.set_visibility(Visibility.COLLAPSED);
			return;
		}
		version_text::VersionTexts? versions = self.read_conflict_versions(app, row);
		if (catch versions)
		{
			row.store_versions(self.allocator, false, {});
		}
		else
		{
			row.store_versions(self.allocator, true, versions);
		}
	}
	if (!row.versions_readable)
	{
		self.resolver_diff.set_visibility(Visibility.COLLAPSED);
		return;
	}
	String[2] names = version_side_names(app.frame_allocator(), row);
	self.resolver_diff.set_names(app.z(names[0]), app.z(names[1]));
	// plain text, never colored as code (the names over the sides have no file extension to guess a language from)
	self.resolver_diff.set_language("None");
	self.resolver_diff.set_texts(app.z(row.versions.left_text), app.z(row.versions.right_text));
	self.resolver_diff.set_visibility(Visibility.VISIBLE);
	self.show_diff_layout();
}

<* Writes `diff_side_by_side` into the resolver: the diff view's layout and what its button offers. *>
fn void ModManagerTab.show_diff_layout(&self)
{
	if (is_set(self.resolver_diff)) self.resolver_diff.set_mode(diff_view_mode(self.diff_side_by_side));
	if (is_set(self.resolver_diff_layout_button)) self.resolver_diff_layout_button.set_text(diff_layout_button_text(self.diff_side_by_side));
}

<* The two versions as texts (in the tab's allocator). *>
fn version_text::VersionTexts? ModManagerTab.read_conflict_versions(&self, App* app, ConflictRow* row)
{
	if (!self.has_manager) return manager::MOD_NOT_INSTALLED~;
	String game_path = gamefiles::clean_path(app.frame_allocator(), app.romfs_in.get_text().str_view());
	Progress progress = progress::silent();
	VanillaBase* base = game_path.len > 0 ? self.open_vanilla(game_path, &progress) ?? null : null;
	return self.manager.conflict_version_texts(self.allocator, base, {
		.relative_path = row.relative_path,
		.first_mod_id = row.existing_mod_id,
		.second_mod_id = row.incoming_mod_id,
		.reason = row.reason,
	});
}

<* The conflict down to the bytes (in the tab's allocator). Zig: describeConflictRow. *>
fn String? ModManagerTab.describe_conflict_row(&self, App* app, ConflictRow* row)
{
	if (!self.has_manager) return manager::MOD_NOT_INSTALLED~;
	// the game: for .zs files (its dictionaries) and its own bytes; without one, only the offsets are listed
	String game_path = gamefiles::clean_path(app.frame_allocator(), app.romfs_in.get_text().str_view());
	Progress progress = progress::silent();
	VanillaBase* base = game_path.len > 0 ? self.open_vanilla(game_path, &progress) ?? null : null;
	DString text = self.manager.describe_conflict_bytes(self.allocator, base, {
		.relative_path = row.relative_path,
		.first_mod_id = row.existing_mod_id,
		.second_mod_id = row.incoming_mod_id,
		.reason = row.reason,
	})!;
	String result = text.str_view().copy(self.allocator);
	text.free();
	return result;
}

fn CInt conflict_row_color(Id list_view, CInt row_index, float* r, float* g, float* b, float* a, void* user_data) @local
{
	App* app = user_data;
	ModManagerTab* self = &app.mod_manager_tab;
	if (row_index < 0 || (usz)row_index >= (usz)self.rows.conflicts.len()) return 0;
	themes::CodeColors colors = themes::code_colors();
	themes::Color color = self.rows.conflicts[(sz)row_index].has_winner ? colors.success : colors.danger;
	*r = color.r;
	*g = color.g;
	*b = color.b;
	*a = color.a;
	return 1;
}

// ------------------------------------------------------------------------------------------ seeds, menu, rename

<* The folder a seed is moved to when it is switched off (Zig: switchSeed's switched_off_folder). In `allocator`. *>
fn String switched_off_folder_for(alloc::Allocator allocator, saves::SaveTarget target, String seed_name)
{
	if (target.kind == EMULATOR) return fs::join(allocator, target.off, seed_name);
	return string::format(allocator, "%s%c_%s", target.mods, host::NATIVE_PATH_SEPARATOR, seed_name);
}

<*
 Ticking a seed is Play This Seed (the only seed on, its saves switched to); unticking it switches it off the way the
 generator does: renamed "_<seed>" in a Longshot or Triforce mods folder, moved to the off folder for an emulator.
 Then the seeds' folders are followed and the mods deployed again. Zig: switchSeed.
*>
fn void ModManagerTab.switch_seed(&self, App* app, String seed_id, bool switch_on) => @pool()
{
	if (!self.has_manager) return;
	manifest::ModManifest* seed = self.manager.find_mod(seed_id);
	if (!seed) return;
	self.seed_refresh_wanted = true;
	self.rows_dirty = true;
	if (switch_on)
	{
		app.play_seed_named(seed.seed_name.str_view());
		return;
	}
	String mods_folder = app.out_in.get_text().str_view().trim(" \t");
	saves::SaveTarget? target = saves::target_for(tmem, app.environment, mods_folder);
	if (catch target)
	{
		self.report_failure(app, "The seed couldn't be switched off", gamefiles::FILE_NOT_FOUND, "The output folder isn't a Longshot, Triforce or emulator mods folder.");
		return;
	}
	String linked_folder = seed.linked_folder.str_view();
	if (linked_folder.len == 0 || !fs::is_dir(linked_folder)) return;
	String switched_off_folder = switched_off_folder_for(tmem, target, seed.seed_name.str_view());
	if (fs::exists(switched_off_folder))
	{
		self.report_failure(app, "The seed couldn't be switched off", PATH_ALREADY_EXISTS, app.fmt_z("%s is there already.", switched_off_folder).str_view());
		return;
	}
	(void)fs::make_path(fs::dirname(switched_off_folder));
	if (catch failure = fs::rename(linked_folder, switched_off_folder))
	{
		self.report_failure(app, "The seed couldn't be switched off", failure, "Close the game first: while it runs it keeps the seed's files open.");
		return;
	}
	app.write_fmt("Mod Manager: switched off the seed %s.", seed.shown_name());
}

<* What the seeds in the list are (id, state, folder), to tell whether following their folders changed anything. *>
fn String seed_states_text(alloc::Allocator allocator, ModManager* source)
{
	DString text;
	text.init(allocator);
	foreach (&mod : source.mods)
	{
		if (!mod.is_seed()) continue;
		text.appendf("%s|%d|%s;", mod.id_text(), mod.state.ordinal, mod.linked_folder.str_view());
	}
	return text.str_view();
}

<*
 Gives every seed in the list its folder and on/off state as the output folder has them now (seeds made, played,
 switched or deleted elsewhere), and deploys again when that changed anything. Zig: followSeedFolders.
*>
fn void ModManagerTab.follow_seed_folders(&self, App* app) => @pool()
{
	self.seed_refresh_wanted = false;
	if (!self.has_manager) return;
	ModManager* mod_manager = &self.manager;
	String mods_folder = app.out_in.get_text().str_view().trim(" \t");
	saves::SaveTarget? target = saves::target_for(tmem, app.environment, mods_folder);
	if (catch target) return;
	saves::SaveTargetSeed[] found_seeds = saves::seeds(tmem, target);
	// a switched-on seed the list doesn't have yet (made by `goggles_cli test` or `generate`, or before the Mod Manager
	// existed) joins it, as a seed Generate Mod makes does: its conflicts with the other mods can then be resolved.
	// Switched-off seeds stay out, so a pile of old seeds doesn't fill the list.
	foreach (found : found_seeds)
	{
		if (!found.on) continue;
		DString seed_id = manager::seed_id_for(tmem, found.name);
		if (mod_manager.find_mod(seed_id.str_view())) continue;
		bool already_pending = false;
		foreach (pending : self.pending_seed_folders) already_pending = already_pending || fs::same_path(pending, found.folder);
		if (already_pending) continue;
		app.write_fmt("Mod Manager: adding the seed %s found in the mods folder.", found.name);
		update(app, { .kind = NEW_SEED_MADE, .text = found.folder });
	}
	bool has_seed = false;
	foreach (&mod : mod_manager.mods) has_seed = has_seed || mod.is_seed();
	if (!has_seed) return;
	manager::SeedLocation[] locations = alloc::alloc_array(tmem, manager::SeedLocation, found_seeds.len);
	foreach (index, found : found_seeds)
	{
		locations[index] = { .seed_name = found.name, .folder = found.folder, .is_switched_on = found.on };
	}
	// what the seeds were, to tell whether anything changed
	String before = seed_states_text(tmem, mod_manager);
	if (catch failure = mod_manager.update_seed_locations(locations))
	{
		self.report_failure(app, "The seeds couldn't be followed", failure, "system_manifest.json couldn't be written.");
		return;
	}
	String after = seed_states_text(tmem, mod_manager);
	if (before == after)
	{
		self.rows_dirty = true;
		return;
	}
	self.after_model_change(app);
}

<*
 The rows' right-click menu, made once: Rename, Move Up, Move Down, Delete. Its items fire the tab's actions
 (mm.menu.*), which act on the selected row (the right click selects it first). Zig: makeRowMenu.
*>
fn void ModManagerTab.make_row_menu(&self)
{
	Menu menu = raven::menu_create();
	ZString[3] texts = { "Rename...", "Move Up", "Move Down" };
	ZString[3] actions = { "mm.menu.rename", "mm.menu.move_up", "mm.menu.move_down" };
	foreach (index, text : texts)
	{
		MenuItem menu_item = menu.add_item(text);
		if (!is_set(menu_item)) continue;
		menu_item.set_action(actions[index]);
	}
	menu.add_separator();
	MenuItem delete_item = menu.add_item("Delete");
	if (is_set(delete_item))
	{
		delete_item.set_action("mm.menu.delete");
		self.row_menu_delete_item = delete_item;
	}
	self.row_menu = menu;
}

<* The Rename box for the selected mod, its field holding the name shown now. Zig: openRenameBox. *>
fn void ModManagerTab.open_rename_box(&self, App* app)
{
	if (!self.has_manager) return;
	manifest::ModManifest* mod = self.manager.find_mod(self.selected_mod_id);
	if (!mod) return;
	Widget? created = raven::widget_create_from_xml((ZString)RENAME_XML.ptr, RENAME_XML.len);
	if (catch created)
	{
		self.report_failure(app, "The Rename box couldn't be opened", RENAME_BOX_NOT_MADE, "src/ui/pages/mod_rename.xml couldn't be loaded.");
		return;
	}
	Widget content = created;
	Widget input = content.find("mm_rename_input");
	if (!is_set(input) || input.get_type() != TEXT_INPUT)
	{
		content.destroy();
		return;
	}
	Widget title = content.find("mm_rename_title");
	if (is_set(title) && title.get_type() == LABEL) ((Label)title).set_text(app.z(rename_title(app.frame_allocator(), mod.is_seed())));
	((TextInput)input).set_text(app.z(mod.shown_name()));
	((TextInput)input).set_placeholder(app.z(mod.display_name.str_view()));
	self.set_owned(&self.rename_mod_id, mod.id_text());
	self.rename_input = (TextInput)input;
	raven::dialog_open(app.window, content, &on_rename_box_closed, app);
	input.focus();
}

fn void ModManagerTab.close_rename_box(&self)
{
	if (!is_set(self.rename_input)) return;
	TextInput input = self.rename_input;
	self.rename_input = (TextInput)raven::INVALID_ID;
	raven::dialog_close(input, 0);
}

fn void on_rename_box_closed(Id content, CInt result, void* user_data) @local
{
	App* app = user_data;
	app.mod_manager_tab.rename_input = (TextInput)raven::INVALID_ID;
}

fn void on_menu_rename(App* app, Widget sender, String action) @local
{
	update(app, { .kind = RENAME_REQUESTED });
}

fn void on_rename_ok(App* app, Widget sender, String action) @local
{
	TextInput input = app.mod_manager_tab.rename_input;
	if (!is_set(input)) return;
	update(app, { .kind = RENAME_CONFIRMED, .text = input.get_text().str_view() });
}

fn void on_rename_cancel(App* app, Widget sender, String action) @local
{
	app.mod_manager_tab.close_rename_box();
}

// ------------------------------------------------------------------------------------- the install chooser

<* Opens the install chooser on the archive the last install read. Zig: openInstallChooser. *>
fn void ModManagerTab.open_install_chooser(&self, App* app)
{
	if (self.install_chooser) return;
	ModInstallChooser*? created = mod_install_chooser::create(self.allocator, self.install_archive_path, self.vanilla);
	if (catch failure = created)
	{
		self.report_failure(app, "The mod's files couldn't be listed", failure, "The archive couldn't be read again to choose its files.");
		return;
	}
	ModInstallChooser* chooser = created;
	self.install_chooser = chooser;
	if (catch failure = chooser.open(app, &on_chooser_closed))
	{
		self.install_chooser = null;
		chooser.destroy();
		self.report_failure(app, "The install chooser couldn't be opened", failure, "src/ui/pages/mod_install_chooser.xml couldn't be loaded.");
		return;
	}
	self.set_status("Choose the mod's files: it isn't packed the usual way.");
}

<* The chooser closed (Install, Cancel or the window's close): its widgets are gone, and so is its model. *>
fn void on_chooser_closed(Id content, CInt result, void* user_data) @local
{
	App* app = user_data;
	ModManagerTab* self = &app.mod_manager_tab;
	ModInstallChooser* chooser = self.install_chooser;
	if (!chooser) return;
	self.install_chooser = null;
	chooser.forget_widgets();
	chooser.destroy();
}

fn void on_chooser_install(App* app, Widget sender, String action) @local
{
	update(app, { .kind = INSTALL_CHOICE_CONFIRMED });
}

fn void on_chooser_cancel(App* app, Widget sender, String action) @local
{
	ModInstallChooser* chooser = app.mod_manager_tab.install_chooser;
	if (!chooser) return;
	chooser.close();
	app.mod_manager_tab.set_status("Install cancelled.");
}

// -------------------------------------------------------------------------------------------- the resolver

<* Opens the resolver (once) with the unresolved conflicts; nothing happens when there are none. Zig: openResolver. *>
fn void ModManagerTab.open_resolver(&self, App* app)
{
	if (is_set(self.resolver_list))
	{
		self.refresh_resolver(app);
		return;
	}
	if (self.rows.unresolved_count() == 0)
	{
		app.write("Mod Manager: no conflicts to resolve.");
		return;
	}
	Widget? created = raven::widget_create_from_xml((ZString)RESOLVER_XML.ptr, RESOLVER_XML.len);
	if (catch created)
	{
		self.report_failure(app, "The conflict resolver couldn't be opened", RESOLVER_NOT_MADE, "src/ui/pages/mod_conflict_resolver.xml couldn't be loaded.");
		return;
	}
	Widget content = created;
	Widget list = content.find(RESOLVER_LIST_NAME);
	Widget detail = content.find(RESOLVER_DETAIL_NAME);
	if (!is_set(list) || !is_set(detail) || list.get_type() != LIST_VIEW || detail.get_type() != TEXT_EDITOR)
	{
		content.destroy();
		return;
	}
	self.resolver_list = (ListView)list;
	self.resolver_detail = (TextEditor)detail;
	// the comparison (an older page without it still works: the byte view alone)
	Widget diff = content.find(RESOLVER_DIFF_NAME);
	if (is_set(diff) && diff.get_type() == DIFF_VIEW) self.resolver_diff = (DiffView)diff;
	Widget layout_button = content.find(RESOLVER_DIFF_LAYOUT_NAME);
	if (is_set(layout_button) && layout_button.get_type() == BUTTON) self.resolver_diff_layout_button = (Button)layout_button;
	self.show_diff_layout();
	self.resolver_detail.set_read_only(true);
	self.resolver_detail.set_word_wrap(false);
	self.resolver_list.set_selection_changed_callback(&on_resolver_selected, app);
	Widget description = content.find("mm_resolver_description");
	if (is_set(description) && description.get_type() == LABEL) ((Label)description).set_text(resolver_description(self.generation_waiting));
	self.refresh_resolver(app);
	raven::dialog_open(app.window, content, &on_resolver_closed, app);
}

<* The resolver's rows: the unresolved conflicts (the first one selected, its bytes shown). Zig: refreshResolver. *>
fn void ModManagerTab.refresh_resolver(&self, App* app)
{
	if (!is_set(self.resolver_list)) return;
	alloc::Allocator frame_memory = app.frame_allocator();
	self.resolver_list.clear_items();
	self.resolver_rows.clear();
	foreach (row_index, &row : self.rows.conflicts)
	{
		if (row.has_winner) continue;
		self.resolver_rows.push((usz)row_index);
		self.resolver_list.add_item(app.z(resolver_row_text(frame_memory, row)));
	}
	if (self.resolver_rows.len() > 0)
	{
		self.resolver_list.set_selected(0);
		if (is_set(self.resolver_detail)) self.show_conflict_detail(app, (int)self.resolver_rows[0], self.resolver_detail);
		self.show_conflict_versions(app, (int)self.resolver_rows[0]);
	}
	else
	{
		self.show_conflict_versions(app, -1);
	}
	self.show_resolver_button_names(app, self.resolver_rows.len() > 0 ? 0 : -1);
}

<*
 Names the resolver's buttons after the mods (`resolver_button_texts`); the texts are kept, since a Raven button can't
 be read back. Zig: showResolverButtonNames.
*>
fn void ModManagerTab.show_resolver_button_names(&self, App* app, int resolver_row)
{
	if (!is_set(self.resolver_list)) return;
	Widget dialog_root = self.resolver_list;
	while (true)
	{
		Widget parent = dialog_root.get_parent();
		if (!is_set(parent)) break;
		dialog_root = parent;
	}
	alloc::Allocator frame_memory = app.frame_allocator();
	String[4] texts = resolver_button_texts(frame_memory, self.rows.conflicts.array_view(), self.resolver_rows.array_view(), resolver_row);
	foreach (index, button_name : RESOLVER_BUTTON_NAMES)
	{
		self.set_owned(&self.resolver_button_texts[index], texts[index]);
		Widget button = dialog_root.find(button_name);
		if (!is_set(button) || button.get_type() != BUTTON) continue;
		((Button)button).set_text(app.fmt_z("  %s  ", texts[index]));
	}
}

<* The text the resolver's button `button_name` shows now ("" when the resolver isn't open): for the UI tests. *>
fn String ModManagerTab.resolver_button_text(&self, String button_name)
{
	if (!is_set(self.resolver_list)) return "";
	foreach (index, name : RESOLVER_BUTTON_NAMES)
	{
		if (name.str_view() == button_name) return self.resolver_button_texts[index];
	}
	return "";
}

fn void ModManagerTab.close_resolver(&self)
{
	if (!is_set(self.resolver_list)) return;
	ListView list = self.resolver_list;
	self.forget_resolver_widgets();
	raven::dialog_close(list, 0);
}

fn void on_resolver_closed(Id content, CInt result, void* user_data) @local
{
	App* app = user_data;
	app.mod_manager_tab.forget_resolver_widgets();
}

<* The resolver is closed (or closing): its widgets are gone. *>
fn void ModManagerTab.forget_resolver_widgets(&self)
{
	self.resolver_list = (ListView)raven::INVALID_ID;
	self.resolver_detail = (TextEditor)raven::INVALID_ID;
	self.resolver_diff = (DiffView)raven::INVALID_ID;
	self.resolver_diff_layout_button = (Button)raven::INVALID_ID;
}

fn int ModManagerTab.selected_resolver_row(&self)
{
	if (!is_set(self.resolver_list)) return -1;
	return self.resolver_list.get_selected();
}

// ------------------------------------------------------------------------------------------- widget events

<* The archive the player chose in the file dialog ("" when none; in the frame arena). Zig: chooseArchive. *>
fn String choose_archive(App* app) @local
{
	FileFilter[2] filters = {
		{ .name = "Mod archive (*.zip)", .patterns = "*.zip" },
		{ .name = "All files", .patterns = "*" },
	};
	FileDialogDesc dialog = {
		.parent = app.window,
		.title = "Choose a mod's .zip to install",
		.filters = &filters,
		.filter_count = filters.len,
	};
	ZString answer = raven::file_dialog_open(&dialog);
	if (!answer) return "";
	return answer.str_view().copy(app.frame_allocator());
}

<* A row's mouse: a press selects it and may start a drag, a move drags, a release drops. Zig: onRowEvent. *>
fn CInt on_row_event(Id widget, Event* event, void* user_data) @local
{
	App* app = user_data;
	ModManagerTab* self = &app.mod_manager_tab;
	switch (event.type)
	{
		case EventType.MOUSE_DOWN:
			usz row_index;
			if (!row_index_of_widget((Widget)widget, &row_index)) return 0;
			if (event.button == MouseButton.RIGHT)
			{
				update(app, { .kind = ROW_MENU_REQUESTED, .row = row_index, .x = event.x, .y = event.y });
				return 1;
			}
			if (event.button != MouseButton.LEFT) return 0;
			update(app, { .kind = MOD_ROW_SELECTED, .row = row_index });
			if (!self.job_running)
			{
				self.drag = { .source_row = row_index, .start_y = event.y, .target_position = row_index };
				self.has_drag = true;
			}
			return 1;
		case EventType.MOUSE_MOVE:
			return self.follow_drag(event.y) ? 1 : 0;
		case EventType.MOUSE_UP:
			if (!self.has_drag) return 0;
			self.finish_drag(app);
			return 1;
		default:
			return 0;
	}
}

fn void on_row_checkbox_changed(Id checkbox, CInt checked, void* user_data) @local
{
	App* app = user_data;
	// a box set from the model (update_row_widgets_in_place) isn't the player's click
	if (app.mod_manager_tab.updating_rows_in_place) return;
	usz row_index;
	if (!row_index_of_widget((Widget)checkbox, &row_index)) return;
	update(app, { .kind = MOD_SWITCHED, .row = row_index, .switched_on = checked != 0 });
}

fn void on_conflict_selected(Id list_view, CInt row_index, void* user_data) @local
{
	update((App*)user_data, { .kind = CONFLICT_ROW_SELECTED, .index = row_index });
}

fn void on_resolver_selected(Id list_view, CInt row_index, void* user_data) @local
{
	update((App*)user_data, { .kind = RESOLVER_ROW_SELECTED, .index = row_index });
}

fn void on_install(App* app, Widget sender, String action) @local
{
	update(app, { .kind = INSTALL_REQUESTED });
}

fn void on_reload(App* app, Widget sender, String action) @local
{
	// the seeds' folders are followed again too, once the reload is done
	app.mod_manager_tab.seed_refresh_wanted = true;
	update(app, { .kind = RELOAD_REQUESTED });
}

<* A row's own button (mm.row.up / mm.row.down / mm.row.delete): its row is selected, then moved or uninstalled. *>
fn void on_row_button(App* app, Widget sender, String action) @local
{
	if (!is_set(sender)) return;
	usz row_index;
	if (!row_index_of_widget(sender, &row_index)) return;
	update(app, { .kind = MOD_ROW_SELECTED, .row = row_index });
	if (action.ends_with(".up"))
	{
		update(app, { .kind = MOVE_REQUESTED, .direction = UP });
	}
	else if (action.ends_with(".down"))
	{
		update(app, { .kind = MOVE_REQUESTED, .direction = DOWN });
	}
	else
	{
		update(app, { .kind = UNINSTALL_REQUESTED });
	}
}

fn void on_move_up(App* app, Widget sender, String action) @local
{
	update(app, { .kind = MOVE_REQUESTED, .direction = UP });
}

fn void on_move_down(App* app, Widget sender, String action) @local
{
	update(app, { .kind = MOVE_REQUESTED, .direction = DOWN });
}

fn void on_uninstall(App* app, Widget sender, String action) @local
{
	update(app, { .kind = UNINSTALL_REQUESTED });
}

fn void on_apply(App* app, Widget sender, String action) @local
{
	update(app, { .kind = DEPLOY_REQUESTED });
}

fn void on_open_resolver(App* app, Widget sender, String action) @local
{
	update(app, { .kind = RESOLVER_REQUESTED });
}

fn void on_resolve_existing(App* app, Widget sender, String action) @local
{
	update(app, { .kind = CONFLICT_CHOICE_MADE, .index = app.mod_manager_tab.selected_resolver_row(), .incoming_wins = false });
}

fn void on_resolve_incoming(App* app, Widget sender, String action) @local
{
	update(app, { .kind = CONFLICT_CHOICE_MADE, .index = app.mod_manager_tab.selected_resolver_row(), .incoming_wins = true });
}

fn void on_resolve_all(App* app, Widget sender, String action) @local
{
	update(app, { .kind = ALL_CONFLICTS_SETTLED, .incoming_wins = action.ends_with("incoming") });
}

fn void on_resolver_diff_layout(App* app, Widget sender, String action) @local
{
	update(app, { .kind = DIFF_LAYOUT_CHOSEN, .switched_on = !app.mod_manager_tab.diff_side_by_side });
}

fn void on_resolver_close(App* app, Widget sender, String action) @local
{
	app.mod_manager_tab.close_resolver();
}

// ------------------------------------------------------------------------------------- for the UI scripts

<* Zig: pending_seed_folders.items.len (seeds waiting to join the list; wait_idle waits for none). *>
fn usz ModManagerTab.pending_seed_folder_count(&self) => (usz)self.pending_seed_folders.len();

<* Zig: mod_rows.items.len. *>
fn usz ModManagerTab.mod_row_count(&self) => (usz)self.rows.mods.len();

<* Zig: mod_rows.items[row].display_name (row < mod_row_count()). *>
fn String ModManagerTab.mod_row_display_name(&self, usz row) => self.rows.mods[(sz)row].display_name;

<* Zig: mod_rows.items[row].info ("3 files", "Seed · 240 files", ...). *>
fn String ModManagerTab.mod_row_info(&self, usz row) => self.rows.mods[(sz)row].info;

<* Zig: mod_rows.items[row].mod_id. *>
fn String ModManagerTab.mod_row_mod_id(&self, usz row) => self.rows.mods[(sz)row].mod_id;

<* Zig: conflict_rows.items.len. *>
fn usz ModManagerTab.conflict_row_count(&self) => (usz)self.rows.conflicts.len();

<* Zig: conflict_rows.items[row].existing_name. *>
fn String ModManagerTab.conflict_existing_name(&self, usz row) => self.rows.conflicts[(sz)row].existing_name;

<* Zig: conflict_rows.items[row].incoming_name. *>
fn String ModManagerTab.conflict_incoming_name(&self, usz row) => self.rows.conflicts[(sz)row].incoming_name;

<* Zig: conflict_rows.items[row].winner_name; NO_WINNER when nobody was chosen (Zig null). *>
fn String? ModManagerTab.conflict_winner_name(&self, usz row)
{
	ConflictRow* conflict = &self.rows.conflicts[(sz)row];
	if (!conflict.has_winner) return NO_WINNER~;
	return conflict.winner_name;
}

<* Zig: rename_input (the Rename box's field while it is open): raven::INVALID_ID when the box is closed. *>
fn Widget ModManagerTab.rename_input_widget(&self) => self.rename_input;

<* Zig: resolver_list (the conflict resolver's list while it is open): raven::INVALID_ID when it is closed. *>
fn Widget ModManagerTab.resolver_list_widget(&self) => self.resolver_list;

<* Zig: row_menu (a mod row's menu, made once): raven::INVALID_ID when there is none yet. *>
fn Widget ModManagerTab.row_menu_widget(&self) => self.row_menu;

<* Zig: manager.root_folder (the Mod Manager's folder); NO_MANAGER when the tab has no manager (Zig null). *>
fn String? ModManagerTab.manager_root_folder(&self)
{
	if (!self.has_manager) return NO_MANAGER~;
	return self.manager.root_folder.str_view();
}
