<*
 egui_x11 drag and drop: the window is an XDND (version 5) drop target for files, like winit's X11 backend.

 The window announces itself with the XdndAware property. When a drag that offers `text/uri-list` enters, the first
 XdndPosition asks the source for the list (XConvertSelection of XdndSelection); once it arrives the window sends one
 HoveredFile per path. XdndLeave sends HoveredFileCancelled; XdndDrop sends one DroppedFile per path (asking for the
 list first if it has not arrived yet) and answers XdndFinished. Only `file://` URIs become paths (percent-decoded).
*>
module egui_x11 @feat(LINUX);
import egui_winit, egui_x11::xlib, std::collections::list, std::io;

<* The XDND version this target speaks. *>
const long XDND_VERSION = 5;

<* Atoms of the XDND protocol. *>
struct DndAtoms
{
	xlib::Atom aware;
	xlib::Atom enter;
	xlib::Atom position;
	xlib::Atom status;
	xlib::Atom leave;
	xlib::Atom drop;
	xlib::Atom finished;
	xlib::Atom selection;
	xlib::Atom action_copy;
	xlib::Atom type_list;
	xlib::Atom uri_list;
}

<* The state of the drag in progress. *>
struct DndState
{
	DndAtoms atoms;
	xlib::XWindow source; // the window that is dragging (0 = no drag)
	long version; // the source's XDND version
	bool accepts; // the source offers text/uri-list
	bool requested; // the uri-list was asked for
	bool drop_pending; // XdndDrop came before the uri-list
	bool hovered; // HoveredFile events were sent
	List{String} paths; // the paths (heap)
}

<* Forget the paths. *>
fn void DndState.clear_paths(&self)
{
	foreach (p : self.paths) p.free(mem);
	self.paths.clear();
}

<* End the drag. *>
fn void DndState.reset(&self)
{
	self.clear_paths();
	self.source = 0;
	self.version = 0;
	self.accepts = false;
	self.requested = false;
	self.drop_pending = false;
	self.hovered = false;
}

<* The value of a hex digit, or -1. *>
fn int hex_value(char c) @local
{
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return -1;
}

<*
 The local path of a `file:` URI (`file:///home/a%20b.txt`, `file://localhost/...`, `file:/...`), percent-decoded,
 allocated with `allocator`.
 @return? NOT_FOUND : "not a file URI, or one on another host"
*>
fn String? path_from_file_uri(Allocator allocator, String uri)
{
	if (!uri.starts_with("file:")) return NOT_FOUND~;
	String rest = uri[5..];
	if (rest.starts_with("//"))
	{
		rest = rest[2..];
		sz? slash = rest.index_of_char('/');
		if (catch slash) return NOT_FOUND~;
		String host = rest[:slash];
		if (host.len && host != "localhost") return NOT_FOUND~;
		rest = rest[slash..];
	}
	if (!rest.len || rest[0] != '/') return NOT_FOUND~;
	char[] out = alloc::new_array(allocator, char, rest.len);
	sz n = 0;
	for (sz i = 0; i < rest.len; i++)
	{
		char c = rest[i];
		if (c == '%' && i + 2 < rest.len && hex_value(rest[i + 1]) >= 0 && hex_value(rest[i + 2]) >= 0)
		{
			out[n++] = (char)(hex_value(rest[i + 1]) * 16 + hex_value(rest[i + 2]));
			i += 2;
			continue;
		}
		out[n++] = c;
	}
	return (String)out[:n];
}

<*
 The local paths of a `text/uri-list` (RFC 2483: one URI per line, CRLF or LF, `#` comments), allocated with
 `allocator`. URIs that are not local files are skipped.
*>
fn String[] parse_uri_list(Allocator allocator, String list)
{
	List{String} paths;
	paths.init(allocator);
	foreach (line : list.tsplit("\n"))
	{
		String l = line.trim();
		if (!l.len || l[0] == '#') continue;
		if (try path = path_from_file_uri(allocator, l)) paths.push(path);
	}
	return paths.array_view();
}

<* Intern the XDND atoms and announce the window as a drop target (XdndAware). *>
fn void Window.init_dnd(&self)
{
	void* d = self.display;
	self.dnd.atoms = {
		.aware = xlib::intern_atom(d, "XdndAware", 0),
		.enter = xlib::intern_atom(d, "XdndEnter", 0),
		.position = xlib::intern_atom(d, "XdndPosition", 0),
		.status = xlib::intern_atom(d, "XdndStatus", 0),
		.leave = xlib::intern_atom(d, "XdndLeave", 0),
		.drop = xlib::intern_atom(d, "XdndDrop", 0),
		.finished = xlib::intern_atom(d, "XdndFinished", 0),
		.selection = xlib::intern_atom(d, "XdndSelection", 0),
		.action_copy = xlib::intern_atom(d, "XdndActionCopy", 0),
		.type_list = xlib::intern_atom(d, "XdndTypeList", 0),
		.uri_list = xlib::intern_atom(d, "text/uri-list", 0),
	};
	self.set_drag_and_drop(true);
}

<* Accept dropped files (XdndAware) or not. *>
fn void Window.set_drag_and_drop(&self, bool enabled)
{
	if (!self.display || !self.window_id) return;
	if (enabled)
	{
		xlib::Atom version = (xlib::Atom)XDND_VERSION;
		xlib::change_property(self.display, self.window_id, self.dnd.atoms.aware, xlib::XA_ATOM, 32, xlib::PROP_MODE_REPLACE, &version, 1);
	}
	else
	{
		xlib::delete_property(self.display, self.window_id, self.dnd.atoms.aware);
	}
}

<* Send an XDND client message to the source window. *>
fn void Window.send_dnd_message(&self, xlib::Atom type, long l1, long l2 = 0, long l3 = 0, long l4 = 0)
{
	xlib::XEvent ev;
	ev.client = { .type = xlib::CLIENT_MESSAGE, .window = self.dnd.source, .message_type = type, .format = 32,
	              .l = { (long)self.window_id, l1, l2, l3, l4 } };
	xlib::send_event(self.display, self.dnd.source, 0, 0, &ev);
	xlib::flush(self.display);
}

<* Does the source offer text/uri-list? Reads XdndTypeList when the source has more than three types. *>
fn bool Window.dnd_offers_uri_list(&self, xlib::XClientMessageEvent* ev)
{
	if (ev.l[1] & 1)
	{
		xlib::Atom type;
		CInt format;
		CULong count, after;
		char* data;
		if (xlib::get_window_property(self.display, self.dnd.source, self.dnd.atoms.type_list, 0, 1024, 0, xlib::XA_ATOM,
		                              &type, &format, &count, &after, &data) != 0 || !data) return false;
		defer xlib::x_free(data);
		if (type != xlib::XA_ATOM || format != 32) return false;
		foreach (a : ((xlib::Atom*)data)[:count]) if (a == self.dnd.atoms.uri_list) return true;
		return false;
	}
	for (usz i = 2; i < 5; i++) if ((xlib::Atom)ev.l[i] == self.dnd.atoms.uri_list) return true;
	return false;
}

<* Handle an XDND client message; false if `ev` is not one. *>
fn bool Window.on_dnd_message(&self, xlib::XClientMessageEvent* ev)
{
	DndAtoms* a = &self.dnd.atoms;
	if (!a.enter) return false;
	xlib::Atom type = ev.message_type;
	if (type == a.enter)
	{
		self.end_drag(false);
		self.dnd.source = (xlib::XWindow)ev.l[0];
		self.dnd.version = (long)((ulong)ev.l[1] >> 24);
		self.dnd.accepts = self.dnd_offers_uri_list(ev);
		return true;
	}
	if (type == a.position)
	{
		if ((xlib::XWindow)ev.l[0] != self.dnd.source) return true;
		// XdndStatus: accept (bit 0) and keep sending positions (bit 1), the empty rectangle, the action.
		self.send_dnd_message(a.status, self.dnd.accepts ? 3 : 2, 0, 0, self.dnd.accepts ? (long)a.action_copy : 0);
		if (self.dnd.accepts && !self.dnd.requested)
		{
			self.dnd.requested = true;
			xlib::convert_selection(self.display, a.selection, a.uri_list, a.selection, self.window_id, (xlib::Time)ev.l[3]);
			xlib::flush(self.display);
		}
		return true;
	}
	if (type == a.leave)
	{
		if ((xlib::XWindow)ev.l[0] == self.dnd.source) self.end_drag(true);
		return true;
	}
	if (type == a.drop)
	{
		if ((xlib::XWindow)ev.l[0] != self.dnd.source) return true;
		if (!self.dnd.accepts)
		{
			self.send_dnd_message(a.finished, 0, 0);
			self.end_drag(true);
			return true;
		}
		if (self.dnd.paths.len() || (self.dnd.requested && self.dnd.hovered))
		{
			self.finish_drop();
			return true;
		}
		self.dnd.drop_pending = true;
		if (!self.dnd.requested)
		{
			self.dnd.requested = true;
			xlib::convert_selection(self.display, a.selection, a.uri_list, a.selection, self.window_id, (xlib::Time)ev.l[2]);
			xlib::flush(self.display);
		}
		return true;
	}
	return false;
}

<* The uri-list arrived (SelectionNotify for XdndSelection): hover or drop the paths. *>
fn void Window.on_dnd_selection(&self, xlib::XSelectionEvent* ev)
{
	if (!self.dnd.source) return;
	self.dnd.clear_paths();
	if (!self.dnd.paths.is_initialized()) self.dnd.paths.init(mem); // heap: filled inside a temp pool
	if (ev.property != xlib::NONE)
	{
		@pool()
		{
			if (try bytes = self.read_selection_property(tmem, ev.property))
			{
				foreach (p : parse_uri_list(tmem, (String)bytes)) self.dnd.paths.push(p.copy(mem));
			}
		};
	}
	if (self.dnd.drop_pending)
	{
		self.finish_drop();
		return;
	}
	self.dnd.hovered = true;
	foreach (p : self.dnd.paths) self.send(window_event::hovered_file(p));
}

<* Send the DroppedFile events and XdndFinished, then end the drag. *>
fn void Window.finish_drop(&self)
{
	foreach (p : self.dnd.paths) self.send(window_event::dropped_file(p));
	bool accepted = self.dnd.paths.len() > 0;
	self.send_dnd_message(self.dnd.atoms.finished, accepted ? 1 : 0, accepted ? (long)self.dnd.atoms.action_copy : 0);
	self.dnd.hovered = false; // dropped, not cancelled
	self.end_drag(false);
}

<* End the drag; `cancelled` sends HoveredFileCancelled if files were hovered. *>
fn void Window.end_drag(&self, bool cancelled)
{
	if (cancelled && self.dnd.hovered) self.send(window_event::hovered_file_cancelled());
	self.dnd.reset();
}
