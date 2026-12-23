<*
 egui_x11 clipboard: the CLIPBOARD selection (UTF-8 text and PNG images) and the PRIMARY selection (text), like
 arboard on X11.

 Copy: the window takes ownership of the selection and keeps a heap copy of the data, served from `pump_events` when
 another client sends a SelectionRequest: TARGETS, UTF8_STRING / STRING / text/plain;charset=utf-8 for text,
 image/png for an image. Data larger than the X server's request size is sent incrementally (INCR). Ownership (and
 the copy) is lost when the window is destroyed - there is no clipboard manager hand-over - or when another client
 takes the selection.

 Paste: when the owner is a window on the same connection (another viewport of the app), its data is read directly
 (its SelectionRequest could only be answered by the pump that is waiting); otherwise XConvertSelection to the wanted target, waiting up to 150 ms for the owner's SelectionNotify and up to a
 second for each INCR chunk. Images are PNG-decoded with egui_extras' decoder and PNG-encoded with egui_winit's.
*>
module egui_x11 @feat(LINUX);
import egui_x11::xlib, egui_winit, egui_extras::png, std::time::clock, std::collections::list, std::math @norecurse;

<* The clipboard holds no text or its owner did not answer. *>
excuse CLIPBOARD_UNAVAILABLE;

<* How long to wait for the clipboard owner when pasting. *>
const double PASTE_TIMEOUT_SECONDS = 0.15;
<* How long to wait for each chunk of an incremental (INCR) transfer. *>
const double INCR_CHUNK_TIMEOUT_SECONDS = 1.0;

<* An incremental transfer we are sending to another client (one at a time). *>
struct IncrSend
{
	xlib::XWindow requestor; // 0 = none
	xlib::Atom property; // where the chunks go
	xlib::Atom target; // their type
	char[] data; // heap copy of what is sent
	usz offset; // how much was sent
}

<* Stop sending an incremental transfer. *>
fn void IncrSend.reset(&self)
{
	if (self.data.ptr) free(self.data);
	*self = {};
}

<* The largest property we write in one request, in bytes (a quarter of the request limit, like arboard). *>
fn usz Window.max_property_bytes(&self)
{
	CLong units = xlib::extended_max_request_size(self.display);
	if (units <= 0) units = xlib::max_request_size(self.display);
	return math::max((usz)units, (usz)4096);
}

<* Forget what we serve for `selection` (CLIPBOARD or PRIMARY). *>
fn void Window.drop_selection(&self, xlib::Atom selection)
{
	if (selection == self.atoms.clipboard)
	{
		if (self.clipboard_text.ptr) self.clipboard_text.free(mem);
		if (self.clipboard_png.ptr) free(self.clipboard_png);
		self.clipboard_text = {};
		self.clipboard_png = {};
		self.owns_clipboard = false;
	}
	else if (selection == xlib::XA_PRIMARY)
	{
		if (self.primary_text.ptr) self.primary_text.free(mem);
		self.primary_text = {};
		self.owns_primary = false;
	}
}

<* Become the owner of `selection`. @return? CLIPBOARD_UNAVAILABLE : "the X server refused the ownership" *>
fn void? Window.own_selection(&self, xlib::Atom selection)
{
	xlib::set_selection_owner(self.display, selection, self.window_id, self.last_event_time);
	if (xlib::get_selection_owner(self.display, selection) != self.window_id)
	{
		self.drop_selection(selection);
		return CLIPBOARD_UNAVAILABLE~;
	}
	if (selection == self.atoms.clipboard) self.owns_clipboard = true;
	if (selection == xlib::XA_PRIMARY) self.owns_primary = true;
	xlib::flush(self.display);
}

<*
 Put UTF-8 `text` on the clipboard (we become the CLIPBOARD owner).
 @return? CLIPBOARD_UNAVAILABLE : "if the X server refused the ownership"
*>
fn void? Window.set_clipboard_text(&self, String text)
{
	if (!self.display) return CLIPBOARD_UNAVAILABLE~;
	self.drop_selection(self.atoms.clipboard);
	self.clipboard_text = text.copy(mem);
	self.own_selection(self.atoms.clipboard)!;
}

<*
 Read the clipboard as UTF-8, allocated with `allocator`. Empty string if it holds no text.
 @return? CLIPBOARD_UNAVAILABLE : "if the owner did not answer in time"
*>
fn String? Window.get_clipboard_text(&self, Allocator allocator) => self.get_selection_text(allocator, self.atoms.clipboard);

<*
 Read the text of `selection` (CLIPBOARD or PRIMARY), allocated with `allocator`. Empty if it holds no text.
 @return? CLIPBOARD_UNAVAILABLE : "if the owner did not answer in time"
*>
fn String? Window.get_selection_text(&self, Allocator allocator, xlib::Atom selection)
{
	if (!self.display) return CLIPBOARD_UNAVAILABLE~;
	xlib::XWindow owner = xlib::get_selection_owner(self.display, selection);
	if (owner == xlib::NONE) return "".copy(allocator);
	Window* own = self.selection_owner_window(owner);
	if (own)
	{
		if (selection == self.atoms.clipboard) return own.clipboard_text.copy(allocator);
		return own.primary_text.copy(allocator);
	}
	char[]? bytes = self.convert_selection(allocator, selection, self.atoms.utf8_string);
	if (catch err = bytes)
	{
		if (err == egui_winit::CONTENT_NOT_AVAILABLE) return "".copy(allocator); // no UTF-8 text available
		return err~;
	}
	return (String)bytes;
}

<* `owner` if it is this window or another window of the same connection (whose data can be read directly), else null. *>
fn Window* Window.selection_owner_window(&self, xlib::XWindow owner)
{
	if (owner == self.window_id) return self;
	return self.conn ? self.conn.find_window(owner) : null;
}

<*
 Ask the owner of `selection` for `target` and read the answer (INCR transfers included), allocated with `allocator`.
 @return? egui_winit::CONTENT_NOT_AVAILABLE : "the owner refused the target"
 @return? CLIPBOARD_UNAVAILABLE : "the owner did not answer in time, or the data could not be read"
*>
fn char[]? Window.convert_selection(&self, Allocator allocator, xlib::Atom selection, xlib::Atom target)
{
	xlib::delete_property(self.display, self.window_id, self.atoms.paste_property);
	xlib::convert_selection(self.display, selection, target, self.atoms.paste_property, self.window_id, self.last_event_time);
	xlib::flush(self.display);

	xlib::XEvent ev;
	while (true)
	{
		if (!self.wait_for_event(xlib::SELECTION_NOTIFY, &ev, PASTE_TIMEOUT_SECONDS)) return CLIPBOARD_UNAVAILABLE~;
		// A drag and drop answer is not ours: handle it and keep waiting.
		if (ev.selection.selection == selection && ev.selection.target == target) break;
		self.handle_event(&ev);
	}
	if (ev.selection.property == xlib::NONE) return egui_winit::CONTENT_NOT_AVAILABLE~;
	return self.read_selection_property(allocator, ev.selection.property);
}

<*
 Wait (up to `timeout_seconds`) for an event of `type` for this window; true if one was put into `ev`.
*>
fn bool Window.wait_for_event(&self, CInt type, xlib::XEvent* ev, double timeout_seconds)
{
	Clock start = clock::now();
	while (true)
	{
		if (xlib::check_typed_window_event(self.display, self.window_id, type, ev)) return true;
		double elapsed = (double)(long)start.to_now() / 1.0e9;
		if (elapsed >= timeout_seconds) return false;
		xlib::PollFd fd = { self.x_fd, xlib::POLLIN, 0 };
		xlib::sys_poll(&fd, 1, (CInt)((timeout_seconds - elapsed) * 1000.0) + 1);
	}
}

<*
 Read (and delete) a property delivered by SelectionNotify, following an INCR transfer to its end, allocated with
 `allocator`.
 @return? CLIPBOARD_UNAVAILABLE : "if the property cannot be read, or an INCR chunk did not come in time"
*>
fn char[]? Window.read_selection_property(&self, Allocator allocator, xlib::Atom property)
{
	xlib::Atom type;
	CInt format;
	CULong count, after;
	char* data;
	// Delete-on-read the PropertyNotify(NewValue) of each INCR chunk is what the owner waits for.
	if (xlib::get_window_property(self.display, self.window_id, property, 0, 0x1FFFFFFF, 1, xlib::ANY_PROPERTY_TYPE,
	                              &type, &format, &count, &after, &data) != 0) return CLIPBOARD_UNAVAILABLE~;
	if (type != self.atoms.incr)
	{
		if (!data) return alloc::new_array(allocator, char, 0);
		defer xlib::x_free(data);
		sz bytes = (sz)count * (format == 32 ? (sz)CLong::size : (sz)format / 8);
		char[] out = alloc::new_array(allocator, char, bytes);
		if (bytes) out[..] = data[:bytes];
		return out;
	}
	if (data) xlib::x_free(data);
	xlib::flush(self.display);
	List{char} buffer;
	buffer.init(allocator);
	while (true)
	{
		xlib::XEvent ev;
		if (!self.wait_for_property(property, &ev))
		{
			buffer.free();
			return CLIPBOARD_UNAVAILABLE~;
		}
		if (xlib::get_window_property(self.display, self.window_id, property, 0, 0x1FFFFFFF, 1, xlib::ANY_PROPERTY_TYPE,
		                              &type, &format, &count, &after, &data) != 0)
		{
			buffer.free();
			return CLIPBOARD_UNAVAILABLE~;
		}
		xlib::flush(self.display);
		if (type == xlib::NONE)
		{
			// The property is gone: a stale notification (e.g. of the INCR announcement we already read and deleted).
			if (data) xlib::x_free(data);
			continue;
		}
		if (!data || !count)
		{
			if (data) xlib::x_free(data);
			break; // a zero-length chunk ends the transfer
		}
		sz bytes = (sz)count * (format == 32 ? (sz)CLong::size : (sz)format / 8);
		buffer.push_all(data[:bytes]);
		xlib::x_free(data);
	}
	return buffer.array_view();
}

<* Wait for a new value of `property` on our window (an INCR chunk); other property changes are handled as usual. *>
fn bool Window.wait_for_property(&self, xlib::Atom property, xlib::XEvent* ev)
{
	while (true)
	{
		if (!self.wait_for_event(xlib::PROPERTY_NOTIFY, ev, INCR_CHUNK_TIMEOUT_SECONDS)) return false;
		if (ev.property.atom == property && ev.property.state == xlib::PROPERTY_NEW_VALUE) return true;
		self.handle_event(ev);
	}
}

<* Write `data` as `target` to the requestor's property, or start an INCR transfer if it is too big. *>
fn void Window.serve_data(&self, xlib::XSelectionRequestEvent* req, xlib::Atom property, xlib::Atom target, char[] data)
{
	if (data.len <= self.max_property_bytes())
	{
		xlib::change_property(self.display, req.requestor, property, target, 8, xlib::PROP_MODE_REPLACE, data.ptr, (CInt)data.len);
		return;
	}
	// INCR: announce the size, then send chunks each time the requestor deletes the property.
	self.incr.reset();
	self.incr = { .requestor = req.requestor, .property = property, .target = target, .data = mem::new_array(char, data.len) };
	self.incr.data[..] = data[..];
	xlib::select_input(self.display, req.requestor, xlib::PROPERTY_CHANGE_MASK);
	CLong size = (CLong)data.len;
	xlib::change_property(self.display, req.requestor, property, self.atoms.incr, 32, xlib::PROP_MODE_REPLACE, &size, 1);
}

<* The requestor of an INCR transfer deleted the property: send the next chunk (an empty one ends it). *>
fn void Window.on_incr_property(&self, xlib::XPropertyEvent* ev)
{
	if (!self.incr.requestor || ev.window != self.incr.requestor || ev.atom != self.incr.property) return;
	if (ev.state != xlib::PROPERTY_DELETE) return;
	usz chunk = math::min(self.max_property_bytes(), self.incr.data.len - self.incr.offset);
	xlib::change_property(self.display, self.incr.requestor, self.incr.property, self.incr.target, 8, xlib::PROP_MODE_REPLACE,
	                      self.incr.data.ptr + self.incr.offset, (CInt)chunk);
	self.incr.offset += chunk;
	if (!chunk)
	{
		xlib::select_input(self.display, self.incr.requestor, 0);
		self.incr.reset();
	}
	xlib::flush(self.display);
}

<* Answer another client's request for one of our selections. *>
fn void Window.on_selection_request(&self, xlib::XSelectionRequestEvent* req)
{
	xlib::XEvent reply;
	reply.selection = {
		.type = xlib::SELECTION_NOTIFY,
		.requestor = req.requestor,
		.selection = req.selection,
		.target = req.target,
		.property = xlib::NONE, // = refused, unless set below
		.time = req.time,
	};
	// Obsolete clients pass property None: use the target atom as the property.
	xlib::Atom property = req.property != xlib::NONE ? req.property : req.target;
	bool is_clipboard = req.selection == self.atoms.clipboard && self.owns_clipboard;
	bool is_primary = req.selection == xlib::XA_PRIMARY && self.owns_primary;
	if (is_clipboard || is_primary)
	{
		String text = is_clipboard ? self.clipboard_text : self.primary_text;
		bool has_text = is_primary || !self.clipboard_png.len;
		char[] png = is_clipboard ? self.clipboard_png : {};
		if (req.target == self.atoms.targets)
		{
			xlib::Atom[6] targets;
			usz n;
			targets[n++] = self.atoms.targets;
			if (has_text)
			{
				targets[n++] = self.atoms.utf8_string;
				targets[n++] = xlib::XA_STRING;
				targets[n++] = self.atoms.text_plain_utf8;
			}
			if (png.len) targets[n++] = self.atoms.image_png;
			xlib::change_property(self.display, req.requestor, property, xlib::XA_ATOM, 32, xlib::PROP_MODE_REPLACE, &targets, (CInt)n);
			reply.selection.property = property;
		}
		else if (has_text && (req.target == self.atoms.utf8_string || req.target == xlib::XA_STRING || req.target == self.atoms.text_plain_utf8))
		{
			self.serve_data(req, property, req.target, (char[])text);
			reply.selection.property = property;
		}
		else if (png.len && req.target == self.atoms.image_png)
		{
			self.serve_data(req, property, req.target, png);
			reply.selection.property = property;
		}
	}
	xlib::send_event(self.display, req.requestor, 0, 0, &reply);
	xlib::flush(self.display);
}

<*
 The clipboard text (egui_winit::ClipboardBackend). Rust: `arboard::Clipboard::get_text`.
 @return? egui_winit::CONTENT_NOT_AVAILABLE : "the clipboard holds no text or its owner did not answer"
*>
fn String? Window.get_text(&self, Allocator allocator) @dynamic
{
	String? text = self.get_clipboard_text(allocator);
	if (catch text) return egui_winit::CONTENT_NOT_AVAILABLE~;
	if (!text.len)
	{
		text.free(allocator);
		return egui_winit::CONTENT_NOT_AVAILABLE~;
	}
	return text;
}

<* Put text on the clipboard (egui_winit::ClipboardBackend). @return? egui_winit::CLIPBOARD_OCCUPIED : "the X server refused the ownership" *>
fn void? Window.set_text(&self, String text) @dynamic
{
	if (catch self.set_clipboard_text(text)) return egui_winit::CLIPBOARD_OCCUPIED~;
}

<*
 The clipboard image (egui_winit::ClipboardBackend): the owner's image/png, decoded. Rust: `arboard::Clipboard::get_image`.
 @return? egui_winit::CONTENT_NOT_AVAILABLE : "no image on the clipboard, or its owner did not answer"
 @return? egui_winit::CONVERSION_FAILURE : "the PNG could not be decoded"
*>
fn ClipboardImage? Window.get_image(&self, Allocator allocator) @dynamic
{
	if (!self.display) return egui_winit::CONTENT_NOT_AVAILABLE~;
	xlib::XWindow owner = xlib::get_selection_owner(self.display, self.atoms.clipboard);
	if (owner == xlib::NONE) return egui_winit::CONTENT_NOT_AVAILABLE~;
	@pool()
	{
		char[] bytes;
		Window* own = self.selection_owner_window(owner);
		if (own)
		{
			if (!own.clipboard_png.len) return egui_winit::CONTENT_NOT_AVAILABLE~;
			bytes = own.clipboard_png;
		}
		else
		{
			bytes = self.convert_selection(tmem, self.atoms.clipboard, self.atoms.image_png) ?? egui_winit::CONTENT_NOT_AVAILABLE~!;
		}
		return image_data_from_png(allocator, bytes);
	};
}

<*
 Put an image on the clipboard as image/png (egui_winit::ClipboardBackend). Rust: `arboard::Clipboard::set_image`.
 @return? egui_winit::CONVERSION_FAILURE : "the image could not be encoded"
 @return? egui_winit::CLIPBOARD_OCCUPIED : "the X server refused the ownership"
*>
fn void? Window.set_image(&self, ClipboardImage image) @dynamic
{
	if (!self.display) return egui_winit::CLIPBOARD_OCCUPIED~;
	char[] png = egui_winit::png_from_image_data(mem, image)!;
	self.drop_selection(self.atoms.clipboard);
	self.clipboard_png = png;
	if (catch self.own_selection(self.atoms.clipboard)) return egui_winit::CLIPBOARD_OCCUPIED~;
}

<* The PRIMARY selection (egui_winit::ClipboardBackend; middle-click paste). @return? egui_winit::CONTENT_NOT_AVAILABLE *>
fn String? Window.get_primary_text(&self, Allocator allocator) @dynamic
{
	String? text = self.get_selection_text(allocator, xlib::XA_PRIMARY);
	if (catch text) return egui_winit::CONTENT_NOT_AVAILABLE~;
	if (!text.len)
	{
		text.free(allocator);
		return egui_winit::CONTENT_NOT_AVAILABLE~;
	}
	return text;
}

<* Set the PRIMARY selection (egui_winit::ClipboardBackend). @return? egui_winit::CLIPBOARD_OCCUPIED *>
fn void? Window.set_primary_text(&self, String text) @dynamic
{
	if (!self.display) return egui_winit::CLIPBOARD_OCCUPIED~;
	self.drop_selection(xlib::XA_PRIMARY);
	self.primary_text = text.copy(mem);
	if (catch self.own_selection(xlib::XA_PRIMARY)) return egui_winit::CLIPBOARD_OCCUPIED~;
}

<*
 Decode a PNG file into a clipboard image (straight alpha), allocated with `allocator`.
 @return? egui_winit::CONVERSION_FAILURE : "not a PNG egui_extras can decode"
*>
fn ClipboardImage? image_data_from_png(Allocator allocator, char[] bytes)
{
	png::RgbaImage image = png::decode_rgba(allocator, bytes) ?? egui_winit::CONVERSION_FAILURE~!;
	return { (usz)image.size[0], (usz)image.size[1], image.pixels };
}
