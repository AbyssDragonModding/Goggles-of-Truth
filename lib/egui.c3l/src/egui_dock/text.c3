<*
 Saving and restoring a `DockState` as text (Rust: the `serde` feature's `Serialize` / `Deserialize` derives).

 Like egui's `Memory` persistence in this port (`egui/memory_persistence.c3`) and eframe's `Storage`, the format is
 plain text with one record per line. Store the text where you like, e.g. `storage.set_string("dock", text)`.

 ```
 egui_dock 1
 focused_surface 0
 surface main nodes=3 focused_node=2 collapsed=0 collapsed_leaf_count=0
 node 0 horizontal fraction=0.75 fully_collapsed=0 collapsed_leaf_count=0
 node 1 leaf active=1 scroll=0 collapsed=0 tab_bar_hidden=0 tabs=2
 tab CHECKS
 tab ITEMS
 node 2 leaf active=0 scroll=0 collapsed=0 tab_bar_hidden=0 tabs=1
 tab MAP
 surface window nodes=1 focused_node=0 collapsed=0 collapsed_leaf_count=0 rect=100,80,420,380 minimized=0 expanded_height=none next_position=none next_size=none
 node 0 leaf active=0 scroll=0 collapsed=0 tab_bar_hidden=0 tabs=1
 tab NOTES
 surface empty
 ```

 - Line 1 is the format name and version. `focused_surface` is a surface index or `none`.
 - One `surface` line per surface, in `SurfaceIndex` order: `empty`, `main` (index 0 only) or `window`. `nodes` is
   the length of the tree's node list; `focused_node` a node index or `none`. Window surfaces add their
   `WindowState`: `rect` (the screen rect, `min.x,min.y,max.x,max.y`, or `none`), `minimized`, and the pending
   `expanded_height`, `next_position` (`x,y`) and `next_size` (`w,h`) or `none`.
 - One `node` line per non-empty node of the surface above, with its `NodeIndex` (empty nodes are left out):
   `leaf` (followed by exactly `tabs` `tab` lines), `horizontal` or `vertical` (a split, with its `fraction`).
 - C3 extension: a window shown in a native viewport of its own (see `DockArea.windows_leave_bounds`) adds
   `native=1 desktop=min.x,min.y,max.x,max.y`, its outer rect in desktop points. Only native windows have the fields,
   so other layouts are written as before and older readers load the window embedded, at its `rect`. With
   `DockArea.native_windows_placed_by_system` the desktop position is only the last known or estimated one (a hint
   for where the window is created when loaded); the size is that of its OS window.
 - C3 extension: the central node (see `Tree.enable_central_node`) is a `leaf` line with `tabs=0` and the extra
   field `central=1`, e.g. `node 2 leaf active=0 scroll=0 collapsed=0 tab_bar_hidden=0 tabs=0 central=1`. The field
   is only written for the central node, so a layout without one is written exactly as before; older readers ignore
   the unknown key (the central node loads as an empty leaf) and text without it loads as before, so the format
   version stays 1. At most one central node, on the main surface and without tabs, is accepted.
 - `tab <text>`: one tab, written by the `TabWriteFn` callback (or the built-in writer for enum, integer and
   `String` tabs) with `\` as `\\`, newline as `\n` and CR as `\r`.
 - Floats are written with 9 significant digits, so they read back exactly. Booleans are `0` / `1`.
 - `key=value` fields may come in any order; unknown keys are ignored (for newer writers).

 Not saved (as in Rust, where they are recomputed every frame or are not part of the layout): the translations,
 the leaf / split rects and viewports, and the window's `dragged` / `new` flags. When a window with a saved `rect`
 is loaded without a pending position / size, the rect's position and size become its pending `next_position` /
 `next_size`, so the window reopens where it was even when egui's own window memory is not persisted (and a
 pending position / size equal to the rect is not written, so the text round-trips unchanged).

 Malformed text (bad header, unknown record, missing or bad field, out-of-range index, a split without both
 children, a node without a split parent, a wrong number of tab lines, ...) fails with `INVALID_DOCK_TEXT`;
 a newer format version with `UNSUPPORTED_DOCK_TEXT_VERSION`; a fault of the `TabReadFn` is passed on.
*>
module egui_dock::dock_state <Tab>;
import egui_dock, emath, std::collections::list, std::math @norecurse, std::core::types, std::io;

<* Write the text of `tab` to `out`, on one line or not (it is escaped afterwards) (Rust: `Serialize for Tab`). *>
alias TabWriteFn = fn void(DString* out, Tab* tab, void* user);
<*
 Read a tab back from the text a `TabWriteFn` wrote (unescaped; only valid during the call); fail with any fault to
 reject it (Rust: `Deserialize for Tab`). Memory the tab owns should come from the dock's allocator, which is passed
 as `allocator`.
*>
alias TabReadFn = fn Tab?(Allocator allocator, String text, void* user);

<* Whether `to_text` / `from_text` can write and read this tab type without callbacks (enums by name, integers, `String`). *>
const bool TAB_HAS_DEFAULT_TEXT = Tab::kind == ENUM ||| types::is_int(Tab) ||| Tab::typeid == String::typeid;

<* The newest format version `to_text` writes and `from_text` reads. *>
const int DOCK_TEXT_VERSION = 1;

macro void write_default_tab(DString* out, Tab* tab) @private
{
	$switch:
		$case Tab::kind == ENUM:
			out.appendf("%s", *tab);
		$case types::is_int(Tab):
			out.appendf("%d", *tab);
		$case Tab::typeid == String::typeid:
			out.append(*tab);
		$default:
			unreachable("this tab type needs a TabWriteFn");
	$endswitch
}

macro Tab? read_default_tab(Allocator allocator, String text) @private
{
	$switch:
		$case Tab::kind == ENUM:
			return enum_by_name(Tab, text) ?? egui_dock::INVALID_DOCK_TEXT~;
		$case types::is_int(Tab):
			return (Tab)(text.to_int128() ?? egui_dock::INVALID_DOCK_TEXT~)!;
		$case Tab::typeid == String::typeid:
			return text.copy(allocator);
		$default:
			unreachable("this tab type needs a TabReadFn");
	$endswitch
}

<*
 The whole layout as text (allocated with `allocator`): every surface with its tree, split fractions, active tabs,
 focus, collapsed states and window states (see the module doc of `egui_dock/text.c3` for the format). Each tab is
 written by `write_tab` (with `user`); it may be left out for enum, integer and `String` tabs.

 Rust: `serde::Serialize for DockState` (e.g. with `ron::to_string`).

 @require write_tab != null || TAB_HAS_DEFAULT_TEXT : "this tab type needs a TabWriteFn"
*>
fn String DockState.to_text(&self, Allocator allocator, TabWriteFn write_tab = null, void* user = null)
{
	// Built on the heap and copied into `allocator` at the end (a DString's view is not a block `allocator` can free).
	DString out;
	out.init(mem);
	defer out.free();
	// Scratch for one tab's text: the heap, not `allocator` (it may be the caller's tmem, which must not grow
	// inside our own pool).
	DString tab_text;
	tab_text.init(mem);
	defer tab_text.free();

	out.appendf("egui_dock %d\n", DOCK_TEXT_VERSION);
	if (self.has_focused_surface)
	{
		out.appendf("focused_surface %d\n", (sz)self.focused_surface);
	}
	else
	{
		out.append("focused_surface none\n");
	}
	foreach (&surface : self.surfaces)
	{
		switch (surface.kind)
		{
			case EMPTY:
				out.append("surface empty\n");
				continue;
			case MAIN:
				out.append("surface main");
			case WINDOW:
				out.append("surface window");
		}
		Tree* tree = &surface.tree;
		out.appendf(" nodes=%d focused_node=", tree.nodes.len());
		append_opt_index(&out, tree.has_focused_node, (sz)tree.focused_node);
		out.appendf(" collapsed=%d collapsed_leaf_count=%d", tree.collapsed ? 1 : 0, tree.collapsed_leaf_count);
		if (surface.kind == WINDOW)
		{
			WindowState* ws = &surface.window_state;
			out.append(" rect=");
			if (ws.has_screen_rect)
			{
				out.appendf("%.9g,%.9g,%.9g,%.9g", ws.screen_rect.min.x, ws.screen_rect.min.y, ws.screen_rect.max.x, ws.screen_rect.max.y);
			}
			else
			{
				out.append("none");
			}
			out.appendf(" minimized=%d expanded_height=", ws.minimized ? 1 : 0);
			if (ws.has_expanded_height) { out.appendf("%.9g", ws.expanded_height_); } else { out.append("none"); }
			// A pending position / size equal to the saved rect is what `from_text` derives from it: not written.
			Vec2 rect_size = ws.screen_rect.size();
			bool pos_from_rect = ws.has_screen_rect && ws.next_position_.x == ws.screen_rect.min.x && ws.next_position_.y == ws.screen_rect.min.y;
			bool size_from_rect = ws.has_screen_rect && ws.next_size_.x == rect_size.x && ws.next_size_.y == rect_size.y;
			out.append(" next_position=");
			if (ws.has_next_position && !pos_from_rect) { out.appendf("%.9g,%.9g", ws.next_position_.x, ws.next_position_.y); } else { out.append("none"); }
			out.append(" next_size=");
			if (ws.has_next_size && !size_from_rect) { out.appendf("%.9g,%.9g", ws.next_size_.x, ws.next_size_.y); } else { out.append("none"); }
			// C3 extension (`DockArea.windows_leave_bounds`), only written for a native window.
			if ((ws.native || ws.native_waiting) && ws.has_desktop_rect)
			{
				out.appendf(" native=1 desktop=%.9g,%.9g,%.9g,%.9g", ws.desktop_rect_.min.x, ws.desktop_rect_.min.y,
					ws.desktop_rect_.max.x, ws.desktop_rect_.max.y);
			}
		}
		out.append("\n");
		foreach (index, &node : tree.nodes)
		{
			switch (node.kind)
			{
				case EMPTY:
					continue;
				case HORIZONTAL:
				case VERTICAL:
					out.appendf("node %d %s fraction=%.9g fully_collapsed=%d collapsed_leaf_count=%d\n", index,
						node.kind == HORIZONTAL ? "horizontal" : "vertical", node.split_.fraction,
						node.split_.fully_collapsed ? 1 : 0, node.split_.collapsed_leaf_count);
				case LEAF:
					LeafNode* leaf = &node.leaf_;
					out.appendf("node %d leaf active=%d scroll=%.9g collapsed=%d tab_bar_hidden=%d tabs=%d", index,
						(sz)leaf.active, leaf.scroll, leaf.collapsed ? 1 : 0, leaf.tab_bar_hidden ? 1 : 0, leaf.tabs_.len());
					// C3 extension, only written for the central node (older readers ignore unknown keys).
					if (leaf.central) out.append(" central=1");
					out.append("\n");
					foreach (&tab : leaf.tabs_)
					{
						tab_text.clear();
						if (write_tab)
						{
							write_tab(&tab_text, tab, user);
						}
						else
						{
							$if TAB_HAS_DEFAULT_TEXT:
								write_default_tab(&tab_text, tab);
							$endif
						}
						out.append("tab ");
						escape_to(&out, tab_text.str_view());
						out.append("\n");
					}
			}
		}
	}
	return out.copy_str(allocator);
}

fn void append_opt_index(DString* out, bool has, sz index) @private
{
	if (has)
	{
		out.appendf("%d", index);
	}
	else
	{
		out.append("none");
	}
}

<* Append `s` with `\`, newline and CR escaped. *>
fn void escape_to(DString* out, String s) @private
{
	foreach (c : s)
	{
		switch (c)
		{
			case '\\': out.append("\\\\");
			case '\n': out.append("\\n");
			case '\r': out.append("\\r");
			default: out.append_char(c);
		}
	}
}

<* Undo `escape_to` into `out` (cleared first); fails on a dangling or unknown escape. *>
fn void? unescape_into(DString* out, String s) @private
{
	out.clear();
	for (sz i = 0; i < s.len; i++)
	{
		char c = s[i];
		if (c == '\\')
		{
			if (i + 1 >= s.len) return egui_dock::INVALID_DOCK_TEXT~;
			switch (s[++i])
			{
				case '\\': c = '\\';
				case 'n': c = '\n';
				case 'r': c = '\r';
				default: return egui_dock::INVALID_DOCK_TEXT~;
			}
		}
		out.append_char(c);
	}
}

// ----------------------------------------------------------------------------
// Parsing

<* The space-separated words of one line; positional words first, then `key=value` fields. *>
struct DockTextLine @private
{
	String[24] words;
	sz len;
}

fn DockTextLine? split_words(String line) @private
{
	DockTextLine l;
	sz i = 0;
	while (i < line.len)
	{
		while (i < line.len && line[i] == ' ') i++;
		if (i >= line.len) break;
		sz start = i;
		while (i < line.len && line[i] != ' ') i++;
		if (l.len >= l.words.len) return egui_dock::INVALID_DOCK_TEXT~;
		l.words[l.len++] = line[start:i - start];
	}
	return l;
}

<* The value of field `key`, or `INVALID_DOCK_TEXT` if it is missing. *>
fn String? DockTextLine.field(&self, String key)
{
	for (sz i = 0; i < self.len; i++)
	{
		String w = self.words[i];
		if (w.len > key.len && w[key.len] == '=' && w[:key.len] == key) return w[key.len + 1..];
	}
	return egui_dock::INVALID_DOCK_TEXT~;
}

fn bool? parse_bool(String s) @private
{
	if (s == "1") return true;
	if (s == "0") return false;
	return egui_dock::INVALID_DOCK_TEXT~;
}

<* A non-negative integer not above `max`. *>
fn sz? parse_index(String s, sz max) @private
{
	long v = s.to_long() ?? egui_dock::INVALID_DOCK_TEXT~!;
	if (v < 0 || v > (long)max) return egui_dock::INVALID_DOCK_TEXT~;
	return (sz)v;
}

fn int? parse_int(String s) @private => s.to_int() ?? egui_dock::INVALID_DOCK_TEXT~;

<* A finite float. *>
fn float? parse_float(String s) @private
{
	float f = s.to_float() ?? egui_dock::INVALID_DOCK_TEXT~!;
	if (math::is_nan(f) || math::is_inf(f)) return egui_dock::INVALID_DOCK_TEXT~;
	return f;
}

<* `count` finite floats separated by commas. *>
fn float[4]? parse_floats(String s, sz count) @private
{
	float[4] out;
	sz n = 0;
	sz start = 0;
	for (sz i = 0; i <= s.len; i++)
	{
		if (i < s.len && s[i] != ',') continue;
		if (n >= count) return egui_dock::INVALID_DOCK_TEXT~;
		out[n++] = parse_float(s[start:i - start])!;
		start = i + 1;
	}
	if (n != count) return egui_dock::INVALID_DOCK_TEXT~;
	return out;
}

<* At most this many nodes per tree and surfaces per dock are read (guards against absurd allocations). *>
const sz MAX_TEXT_NODES @private = 1 << 16;
const sz MAX_TEXT_SURFACES @private = 1 << 12;

<* Structural checks of a tree read from text, so that the tree functions never index out of bounds. *>
fn void? Tree.validate_from_text(&self)
{
	sz len = self.nodes.len();
	foreach (i, &node : self.nodes)
	{
		if (node.kind == EMPTY) continue;
		if (i > 0)
		{
			NodeIndex parent = ((NodeIndex)i).parent()!!;
			if (!self.nodes[(sz)parent].is_parent()) return egui_dock::INVALID_DOCK_TEXT~;
		}
		if (node.is_parent())
		{
			NodeIndex idx = (NodeIndex)i;
			if ((sz)idx.right() >= len) return egui_dock::INVALID_DOCK_TEXT~;
			if (self.nodes[(sz)idx.left()].is_empty() || self.nodes[(sz)idx.right()].is_empty()) return egui_dock::INVALID_DOCK_TEXT~;
		}
	}
	// A focus that does not point at a leaf is dropped (Rust's `set_focused_node` does the same).
	if (self.has_focused_node) self.set_focused_node(self.focused_node);
}

module egui_dock::dock_state <Tab>;
import egui_dock, egui_dock::tree, egui_dock::surface, egui_dock::leaf_node, emath, std::collections::list, std::io, std::math @norecurse;

<*
 Restore a dock saved with `DockState.to_text` (allocated with `allocator`; free it with `free()`). Each tab is read
 by `read_tab` (with `user`); it may be left out for enum, integer and `String` tabs (`String` tabs are copied with
 `allocator` and, having no `free()`, are not freed by the dock). Translations are not saved: the dock gets the
 English ones.

 Rust: `serde::Deserialize for DockState` (e.g. with `ron::from_str`).

 @require read_tab != null || TAB_HAS_DEFAULT_TEXT : "this tab type needs a TabReadFn"
 @return? egui_dock::INVALID_DOCK_TEXT : "the text is not a valid dock layout"
 @return? egui_dock::UNSUPPORTED_DOCK_TEXT_VERSION : "the text was written by a newer format version"
*>
fn DockState? from_text(Allocator allocator, String text, TabReadFn read_tab = null, void* user = null)
{
	DockState dock = { .translations = translations::english(), .allocator = allocator };
	dock.surfaces.init(allocator, 4);
	defer catch dock.free();
	DString scratch;
	scratch.init(mem);
	defer scratch.free();

	bool header_seen;
	bool focus_seen;
	sz focus_index;
	bool has_focus;
	Surface* surface = null;    // the surface the `node` lines belong to
	LeafNode* leaf = null;      // the leaf the `tab` lines belong to
	sz tabs_left = 0;           // `tab` lines still expected for `leaf`

	sz pos = 0;
	while (pos < text.len)
	{
		sz end = pos;
		while (end < text.len && text[end] != '\n') end++;
		String line = text[pos:end - pos];
		pos = end + 1;
		if (line.len && line[^1] == '\r') line = line[:line.len - 1];

		if (line.starts_with("tab ") || line == "tab")
		{
			if (!leaf || tabs_left == 0) return egui_dock::INVALID_DOCK_TEXT~;
			unescape_into(&scratch, line.len > 4 ? line[4..] : "")!;
			Tab tab;
			if (read_tab)
			{
				tab = read_tab(allocator, scratch.str_view(), user)!;
			}
			else
			{
				$if TAB_HAS_DEFAULT_TEXT:
					tab = read_default_tab(allocator, scratch.str_view())!;
				$endif
			}
			leaf.tabs_.push(tab);
			tabs_left--;
			continue;
		}

		DockTextLine words = split_words(line)!;
		if (words.len == 0) continue;
		String record = words.words[0];
		if (!header_seen)
		{
			if (record != "egui_dock" || words.len < 2) return egui_dock::INVALID_DOCK_TEXT~;
			int version = parse_int(words.words[1])!;
			if (version < 1) return egui_dock::INVALID_DOCK_TEXT~;
			if (version > DOCK_TEXT_VERSION) return egui_dock::UNSUPPORTED_DOCK_TEXT_VERSION~;
			header_seen = true;
			continue;
		}
		// Every record but `tab` ends the tab list of the previous leaf.
		if (tabs_left != 0) return egui_dock::INVALID_DOCK_TEXT~;
		leaf = null;

		switch (record)
		{
			case "focused_surface":
				if (focus_seen || words.len < 2) return egui_dock::INVALID_DOCK_TEXT~;
				focus_seen = true;
				if (words.words[1] != "none")
				{
					has_focus = true;
					focus_index = parse_index(words.words[1], MAX_TEXT_SURFACES)!;
				}
			case "surface":
				if (words.len < 2 || dock.surfaces.len() >= MAX_TEXT_SURFACES) return egui_dock::INVALID_DOCK_TEXT~;
				if (surface) surface.tree.validate_from_text()!;
				String kind = words.words[1];
				bool is_main = dock.surfaces.len() == 0;
				Surface s;
				switch (kind)
				{
					case "empty":
						dock.surfaces.push(s);
						surface = null;
						continue;
					case "main":
						if (!is_main) return egui_dock::INVALID_DOCK_TEXT~;
						s.kind = MAIN;
					case "window":
						if (is_main) return egui_dock::INVALID_DOCK_TEXT~;
						s.kind = WINDOW;
						s.window_state = read_window_state(&words)!;
					default:
						return egui_dock::INVALID_DOCK_TEXT~;
				}
				sz node_count = parse_index(words.field("nodes")!, MAX_TEXT_NODES)!;
				String focused = words.field("focused_node")!;
				bool has_focused_node = focused != "none";
				sz focused_node = has_focused_node ? parse_index(focused, MAX_TEXT_NODES)! : 0;
				bool collapsed = parse_bool(words.field("collapsed")!)!;
				int collapsed_leaf_count = parse_int(words.field("collapsed_leaf_count")!)!;
				s.tree = tree::default_{Tab}(allocator);
				s.tree.nodes.reserve(node_count);
				for (sz i = 0; i < node_count; i++) s.tree.nodes.push({});
				s.tree.has_focused_node = has_focused_node;
				s.tree.focused_node = (NodeIndex)focused_node;
				s.tree.collapsed = collapsed;
				s.tree.collapsed_leaf_count = collapsed_leaf_count;
				dock.surfaces.push(s);
				surface = &dock.surfaces[dock.surfaces.len() - 1];
			case "node":
				if (!surface || words.len < 3) return egui_dock::INVALID_DOCK_TEXT~;
				sz index = parse_index(words.words[1], MAX_TEXT_NODES)!;
				if (index >= surface.tree.nodes.len()) return egui_dock::INVALID_DOCK_TEXT~;
				Node* node = &surface.tree.nodes[index];
				if (node.kind != EMPTY) return egui_dock::INVALID_DOCK_TEXT~;
				switch (words.words[2])
				{
					case "leaf":
						sz tab_count = parse_index(words.field("tabs")!, (sz)int::max)!;
						sz active = parse_index(words.field("active")!, (sz)int::max)!;
						float scroll = parse_float(words.field("scroll")!)!;
						bool collapsed = parse_bool(words.field("collapsed")!)!;
						bool tab_bar_hidden = parse_bool(words.field("tab_bar_hidden")!)!;
						// C3 extension: the optional `central` field (one central node, on the main surface, no tabs).
						bool central = false;
						String? central_text = words.field("central");
						if (try central_text) central = parse_bool(central_text)!;
						if (central && (surface.kind != MAIN || tab_count != 0 || surface.tree.has_central_node()))
						{
							return egui_dock::INVALID_DOCK_TEXT~;
						}
						*node = { .kind = LEAF, .leaf_ = leaf_node::new{Tab}(allocator, {}) };
						// An active index past the end (Rust's `retain_tabs` can leave one) is clamped.
						node.leaf_.active = (TabIndex)(tab_count == 0 ? 0 : math::min(active, tab_count - 1));
						node.leaf_.scroll = scroll;
						node.leaf_.collapsed = collapsed;
						node.leaf_.tab_bar_hidden = tab_bar_hidden;
						node.leaf_.central = central;
						leaf = &node.leaf_;
						tabs_left = tab_count;
					case "horizontal":
					case "vertical":
						float fraction = parse_float(words.field("fraction")!)!;
						if (fraction < 0 || fraction > 1) return egui_dock::INVALID_DOCK_TEXT~;
						bool fully_collapsed = parse_bool(words.field("fully_collapsed")!)!;
						int collapsed_leaf_count = parse_int(words.field("collapsed_leaf_count")!)!;
						*node = {
							.kind = words.words[2] == "horizontal" ? HORIZONTAL : VERTICAL,
							.split_ = split_node::new(rect::NOTHING, fraction, fully_collapsed, collapsed_leaf_count),
						};
					default:
						return egui_dock::INVALID_DOCK_TEXT~;
				}
			default:
				return egui_dock::INVALID_DOCK_TEXT~;
		}
	}
	if (!header_seen || !focus_seen || tabs_left != 0 || dock.surfaces.len() == 0) return egui_dock::INVALID_DOCK_TEXT~;
	if (dock.surfaces[0].kind == WINDOW) return egui_dock::INVALID_DOCK_TEXT~;
	if (surface) surface.tree.validate_from_text()!;
	// A focus on a surface that no longer exists is dropped rather than rejected.
	dock.has_focused_surface = has_focus && focus_index < dock.surfaces.len();
	dock.focused_surface = dock.has_focused_surface ? (SurfaceIndex)focus_index : 0;
	return dock;
}

fn WindowState? read_window_state(DockTextLine* words) @private
{
	WindowState ws = window_state::new();
	String rect = words.field("rect")!;
	if (rect != "none")
	{
		float[4] r = parse_floats(rect, 4)!;
		ws.has_screen_rect = true;
		ws.screen_rect = { { r[0], r[1] }, { r[2], r[3] } };
	}
	ws.minimized = parse_bool(words.field("minimized")!)!;
	String eh = words.field("expanded_height")!;
	if (eh != "none") ws.set_expanded_height(parse_float(eh)!);
	String np = words.field("next_position")!;
	if (np != "none")
	{
		float[4] p = parse_floats(np, 2)!;
		ws.set_position({ p[0], p[1] });
	}
	String ns = words.field("next_size")!;
	if (ns != "none")
	{
		float[4] p = parse_floats(ns, 2)!;
		ws.set_size({ p[0], p[1] });
	}
	// C3 extension: a native window (`DockArea.windows_leave_bounds`) and its rect on the desktop.
	String? native = words.field("native");
	if (try native)
	{
		if (parse_bool(native)!)
		{
			float[4] r = parse_floats(words.field("desktop")!, 4)!;
			ws.set_native({ { r[0], r[1] }, { r[2], r[3] } });
		}
	}
	// Reopen the window where it was, even if egui's window memory was not persisted (a native window reopens at its
	// desktop rect).
	if (ws.has_screen_rect && !ws.native)
	{
		if (!ws.has_next_position) ws.set_position(ws.screen_rect.min);
		if (!ws.has_next_size) ws.set_size(ws.screen_rect.size());
	}
	return ws;
}
