<*
 egui_x11: the `egui_winit::WinitWindow` side of `Window` (EWMH window manager hints for fullscreen, window level,
 icon and attention), monitors, cursors and grabs, and `create_window`.

 The optional X extensions are loaded at runtime (xext.c3): XRandR for the monitors, Xcursor for themed and custom
 cursors, XShape for mouse passthrough, XInput2 for raw motion (LOCKED grabs). Without one, the feature falls back
 (the whole X screen as the only monitor, the core font cursors, a warp-back LOCKED grab) or is NOT_SUPPORTED.
 Not available on X11 (as in winit): enabled buttons, content protection and the system theme.
*>
module egui_x11 @feat(LINUX);
import egui, emath, egui_winit, egui_x11::xlib, egui_x11::xext, std::io, std::math @norecurse;

<* Native pixels per point: Xft.dpi / 96. *>
fn double Window.scale_factor(&self) @dynamic => self.scale;

<* The client size, physical pixels. *>
fn uint[<2>] Window.inner_size(&self) @dynamic => { (uint)self.size_px.x, (uint)self.size_px.y };

<* The window manager's frame around the client area: left, right, top, bottom (_NET_FRAME_EXTENTS; zeros if unknown). *>
fn CLong[4] Window.frame_extents(&self)
{
	CLong[4] extents;
	if (!self.display || !self.window_id) return extents;
	xlib::Atom type;
	CInt format;
	CULong count, after;
	char* data;
	if (xlib::get_window_property(self.display, self.window_id, self.atoms.net_frame_extents, 0, 4, 0, xlib::XA_CARDINAL,
	                              &type, &format, &count, &after, &data) != 0) return extents;
	if (data)
	{
		if (type == xlib::XA_CARDINAL && format == 32 && count == 4) extents = *(CLong[4]*)data;
		xlib::x_free(data);
	}
	return extents;
}

<* The window size including the window manager's frame, physical pixels. *>
fn uint[<2>] Window.outer_size(&self) @dynamic
{
	CLong[4] e = self.frame_extents();
	return { (uint)(self.size_px.x + e[0] + e[1]), (uint)(self.size_px.y + e[2] + e[3]) };
}

<* The client area's top-left corner on the screen, physical pixels. @return? egui_winit::NOT_SUPPORTED : "without a window" *>
fn int[<2>]? Window.inner_position(&self) @dynamic
{
	if (!self.display || !self.window_id) return egui_winit::NOT_SUPPORTED~;
	CInt x, y;
	xlib::XWindow child;
	xlib::translate_coordinates(self.display, self.window_id, self.root, 0, 0, &x, &y, &child);
	return { x, y };
}

<* The frame's top-left corner on the screen, physical pixels. @return? egui_winit::NOT_SUPPORTED : "without a window" *>
fn int[<2>]? Window.outer_position(&self) @dynamic
{
	int[<2>] inner = self.inner_position()!;
	CLong[4] e = self.frame_extents();
	return inner - { (int)e[0], (int)e[2] };
}

<* Move the window's frame to `pos` (physical pixels; XMoveWindow positions the frame, the WM may adjust it). *>
fn void Window.set_outer_position(&self, int[<2>] pos) @dynamic
{
	if (!self.display) return;
	xlib::move_window(self.display, self.window_id, pos.x, pos.y);
	xlib::flush(self.display);
}

<* The title (borrowed). *>
fn String Window.title(&self) @dynamic => self.title_;
<* Fullscreen (_NET_WM_STATE_FULLSCREEN)? *>
fn bool Window.is_fullscreen(&self) @dynamic => self.fullscreen;
<* Does the window manager draw a title bar and border? *>
fn bool Window.is_decorated(&self) @dynamic => self.decorations;
<* Was the window shown (and not hidden again)? *>
fn bool? Window.is_visible(&self) @dynamic => self.want_visible;

<* Map or unmap the window. *>
fn void Window.set_visible(&self, bool visible) @dynamic
{
	if (!self.display) return;
	if (visible)
	{
		self.show();
		return;
	}
	self.want_visible = false;
	xlib::unmap_window(self.display, self.window_id);
	xlib::flush(self.display);
}

<* Resize the client area to `size` physical pixels (the WM answers with a ConfigureNotify later: returns false). *>
fn bool Window.request_inner_size(&self, uint[<2>] size) @dynamic
{
	if (!self.display) return false;
	self.requested_px = { (sz)math::max(size.x, 1u), (sz)math::max(size.y, 1u) };
	if (!self.resizable) self.apply_size_hints();
	xlib::resize_window(self.display, self.window_id, (CUInt)self.requested_px.x, (CUInt)self.requested_px.y);
	xlib::flush(self.display);
	return false;
}

<* The smallest client area, physical pixels (zero = none). *>
fn void Window.set_min_inner_size(&self, uint[<2>] size) @dynamic
{
	self.min_inner_size = (Vec2){ (float)size.x, (float)size.y } / self.scale;
	if (self.display) self.apply_size_hints();
}

<* The largest client area, physical pixels (zero = none). *>
fn void Window.set_max_inner_size(&self, uint[<2>] size) @dynamic
{
	self.max_inner_size = (Vec2){ (float)size.x, (float)size.y } / self.scale;
	if (self.display) self.apply_size_hints();
}

<* Can the user resize the window (a non-resizable window gets min = max size hints)? *>
fn void Window.set_resizable(&self, bool resizable) @dynamic
{
	self.resizable = resizable;
	if (!resizable) self.requested_px = self.size_px;
	if (self.display) self.apply_size_hints();
}

<* Add or remove one _NET_WM_STATE atom: a client message once mapped, else the property the WM reads on map. *>
fn void Window.set_net_wm_state(&self, xlib::Atom atom, bool on)
{
	if (!self.display) return;
	if (self.mapped)
	{
		self.send_wm_message(self.atoms.net_wm_state, on ? 1 : 0, (long)atom, 0, 1);
	}
	else
	{
		xlib::Atom[8] list;
		usz n;
		if (self.maximized) { list[n++] = self.atoms.net_wm_state_maximized_vert; list[n++] = self.atoms.net_wm_state_maximized_horz; }
		if (self.fullscreen) list[n++] = self.atoms.net_wm_state_fullscreen;
		if (self.level == ALWAYS_ON_TOP) list[n++] = self.atoms.net_wm_state_above;
		if (self.level == ALWAYS_ON_BOTTOM) list[n++] = self.atoms.net_wm_state_below;
		xlib::change_property(self.display, self.window_id, self.atoms.net_wm_state, xlib::XA_ATOM, 32, xlib::PROP_MODE_REPLACE, &list, (CInt)n);
	}
	xlib::flush(self.display);
}

<* Enter (_NET_WM_STATE_FULLSCREEN, on the window's screen) or leave fullscreen. *>
fn void Window.set_fullscreen(&self, Fullscreen* fullscreen) @dynamic
{
	self.fullscreen = fullscreen != null;
	self.set_net_wm_state(self.atoms.net_wm_state_fullscreen, self.fullscreen);
}

<* Always on top (_NET_WM_STATE_ABOVE), always on bottom (_NET_WM_STATE_BELOW) or normal. *>
fn void Window.set_window_level(&self, WindowLevel level) @dynamic
{
	self.level = level;
	self.set_net_wm_state(self.atoms.net_wm_state_above, level == ALWAYS_ON_TOP);
	self.set_net_wm_state(self.atoms.net_wm_state_below, level == ALWAYS_ON_BOTTOM);
}

<* Set the window icon (_NET_WM_ICON: width, height, then ARGB pixels as CARDINALs), or remove it (null). *>
fn void Window.set_window_icon(&self, IconData* icon) @dynamic
{
	if (!self.display) return;
	if (!icon || icon.rgba.len < (usz)icon.width * icon.height * 4)
	{
		xlib::delete_property(self.display, self.window_id, self.atoms.net_wm_icon);
		xlib::flush(self.display);
		return;
	}
	usz n = (usz)icon.width * icon.height;
	CULong[] data = mem::new_array(CULong, (sz)(n + 2));
	defer free(data);
	data[0] = icon.width;
	data[1] = icon.height;
	for (usz i = 0; i < n; i++)
	{
		char[] p = icon.rgba[i * 4 : 4];
		data[i + 2] = (CULong)p[3] << 24 | (CULong)p[0] << 16 | (CULong)p[1] << 8 | (CULong)p[2];
	}
	xlib::change_property(self.display, self.window_id, self.atoms.net_wm_icon, xlib::XA_CARDINAL, 32, xlib::PROP_MODE_REPLACE, data.ptr, (CInt)data.len);
	xlib::flush(self.display);
}

<* Raise the window and ask for keyboard focus. *>
fn void Window.focus_window(&self) @dynamic => self.focus();

<* Ask for attention (_NET_WM_STATE_DEMANDS_ATTENTION); RESET clears it. *>
fn void Window.request_user_attention(&self, UserAttentionType attention) @dynamic
{
	self.set_net_wm_state(self.atoms.net_wm_state_demands_attention, attention != RESET);
}

<* Move the mouse pointer to client pixel `position` (XWarpPointer). @return? egui_winit::NOT_SUPPORTED : "without a window" *>
fn void? Window.set_cursor_position(&self, int[<2>] position) @dynamic
{
	if (!self.display || !self.window_id) return egui_winit::NOT_SUPPORTED~;
	xlib::warp_pointer(self.display, 0, self.window_id, 0, 0, 0, 0, position.x, position.y);
	xlib::flush(self.display);
}

<* Drop an active pointer grab and the LOCKED helper window (the grab mode is kept). *>
fn void Window.release_pointer_grab(&self)
{
	if (!self.display) return;
	xlib::ungrab_pointer(self.display, xlib::CURRENT_TIME);
	if (self.lock_window)
	{
		xlib::destroy_window(self.display, self.lock_window);
		self.lock_window = 0;
	}
	xlib::flush(self.display);
}

<*
 Confine the pointer to the window (CONFINED: XGrabPointer), keep it in place (LOCKED) or release it (NONE).
 LOCKED confines the pointer to a 1x1 InputOnly child at its position and reads the motion from XInput2 raw events;
 without XInput2 it warps the pointer back after each move instead. Like winit, a grab is dropped while the window is
 not focused and taken again when it is.
 @return? egui_winit::NOT_SUPPORTED : "without a window"
 @return? egui_winit::OS_ERROR : "the X server refused the grab (another client holds one, or the window is not viewable)"
*>
fn void? Window.set_cursor_grab(&self, CursorGrab grab) @dynamic
{
	if (!self.display || !self.window_id) return egui_winit::NOT_SUPPORTED~;
	self.release_pointer_grab();
	self.cursor_grab = grab;
	if (grab == NONE || !self.focused) return;
	xlib::XWindow confine = self.window_id;
	if (grab == LOCKED)
	{
		xlib::XWindow root, child;
		CInt root_x, root_y, win_x, win_y;
		CUInt mask;
		if (!xlib::query_pointer(self.display, self.window_id, &root, &child, &root_x, &root_y, &win_x, &win_y, &mask))
		{
			win_x = (CInt)self.size_px.x / 2;
			win_y = (CInt)self.size_px.y / 2;
		}
		self.lock_pos = { math::clamp(win_x, 0, (int)self.size_px.x - 1), math::clamp(win_y, 0, (int)self.size_px.y - 1) };
		if (self.xi2_opcode >= 0)
		{
			xlib::XSetWindowAttributes attrs;
			self.lock_window = xlib::create_window(self.display, self.window_id, self.lock_pos.x, self.lock_pos.y, 1, 1, 0, 0,
			                                       xlib::INPUT_ONLY, null, 0, &attrs);
			if (self.lock_window)
			{
				xlib::map_window(self.display, self.lock_window);
				confine = self.lock_window;
			}
		}
		if (!self.lock_window) xlib::warp_pointer(self.display, 0, self.window_id, 0, 0, 0, 0, self.lock_pos.x, self.lock_pos.y);
	}
	CUInt mask = (CUInt)(xlib::BUTTON_PRESS_MASK | xlib::BUTTON_RELEASE_MASK | xlib::ENTER_WINDOW_MASK | xlib::LEAVE_WINDOW_MASK | xlib::POINTER_MOTION_MASK);
	if (xlib::grab_pointer(self.display, self.window_id, 1, mask, xlib::GRAB_MODE_ASYNC, xlib::GRAB_MODE_ASYNC, confine, 0, xlib::CURRENT_TIME) != 0)
	{
		self.release_pointer_grab();
		self.cursor_grab = NONE;
		return egui_winit::OS_ERROR~;
	}
	xlib::flush(self.display);
}

<* Show or hide (an invisible cursor) the pointer over the window. *>
fn void Window.set_cursor_visible(&self, bool visible) @dynamic
{
	if (self.cursor_visible == visible) return;
	self.cursor_visible = visible;
	self.apply_cursor();
}

<*
 Let mouse events pass through the window (an empty XShape input region) or not (the default region again).
 @return? egui_winit::NOT_SUPPORTED : "without a window, or the server has no SHAPE extension (libXext)"
*>
fn void? Window.set_cursor_hittest(&self, bool hittest) @dynamic
{
	if (!self.display || !self.window_id) return egui_winit::NOT_SUPPORTED~;
	if (catch xext::load_xshape()) return egui_winit::NOT_SUPPORTED~;
	CInt event_base, error_base;
	if (!xext::xshape_query_extension(self.display, &event_base, &error_base)) return egui_winit::NOT_SUPPORTED~;
	if (hittest)
	{
		xext::xshape_combine_mask(self.display, self.window_id, xext::SHAPE_INPUT, 0, 0, 0, xext::SHAPE_SET);
	}
	else
	{
		xext::xshape_combine_rectangles(self.display, self.window_id, xext::SHAPE_INPUT, 0, 0, null, 0, xext::SHAPE_SET, xext::SHAPE_UNSORTED);
	}
	xlib::flush(self.display);
}

<* Let the window manager move the window with the pointer (_NET_WM_MOVERESIZE). *>
fn void? Window.drag_window(&self) @dynamic => self.begin_wm_move_resize(8);

<* Let the window manager resize the window from an edge or corner (_NET_WM_MOVERESIZE). *>
fn void? Window.drag_resize_window(&self, ResizeDirection direction) @dynamic => self.begin_wm_move_resize(wm_resize_direction(direction));

<* Show this cursor over the window. *>
fn void Window.set_cursor(&self, CursorIcon icon) @dynamic
{
	self.cursor_icon = icon;
	self.use_custom_cursor = false;
	self.apply_cursor();
}

<*
 Show a cursor made from an RGBA image (Xcursor, premultiplied ARGB). Rust: winit's `CustomCursor` on X11.
 @return? egui_winit::NOT_SUPPORTED : "without a window or libXcursor"
 @return? egui_winit::OS_ERROR : "the image is empty or its size does not match its pixels"
*>
fn void? Window.set_custom_cursor(&self, CustomCursorImage* image) @dynamic
{
	if (!self.display || !self.window_id) return egui_winit::NOT_SUPPORTED~;
	if (catch xext::load_xcursor()) return egui_winit::NOT_SUPPORTED~;
	sz w = image.size[0];
	sz h = image.size[1];
	if (!w || !h || image.rgba.len != w * h * 4) return egui_winit::OS_ERROR~;
	xext::XcursorImage* xi = xext::xcursor_image_create((CInt)w, (CInt)h);
	if (!xi) return egui_winit::OS_ERROR~;
	defer xext::xcursor_image_destroy(xi);
	xi.xhot = math::min((CUInt)image.hotspot[0], (CUInt)w - 1);
	xi.yhot = math::min((CUInt)image.hotspot[1], (CUInt)h - 1);
	argb_premultiplied_from_rgba(image.rgba, xi.pixels[:w * h]);
	xlib::Cursor c = xext::xcursor_image_load_cursor(self.display, xi);
	if (!c) return egui_winit::OS_ERROR~;
	if (self.custom_cursor) xlib::free_cursor(self.display, self.custom_cursor);
	self.custom_cursor = c;
	self.use_custom_cursor = true;
	self.apply_cursor();
}

<* Straight-alpha RGBA bytes as the premultiplied ARGB words X cursors use. *>
fn void argb_premultiplied_from_rgba(char[] rgba, CUInt[] out)
{
	foreach (i, &px : out)
	{
		uint a = rgba[i * 4 + 3];
		uint r = (rgba[i * 4] * a + 127) / 255;
		uint g = (rgba[i * 4 + 1] * a + 127) / 255;
		uint b = (rgba[i * 4 + 2] * a + 127) / 255;
		*px = a << 24 | r << 16 | g << 8 | b;
	}
}

<*
 The X cursor theme names to try for an egui cursor, best first, separated by spaces: the CSS name (what Xcursor
 themes and winit use) and the legacy X names. Empty for NONE.
*>
fn String cursor_icon_xcursor_names(CursorIcon icon)
{
	switch (icon)
	{
		case DEFAULT: return "default left_ptr";
		case NONE: return "";
		case CONTEXT_MENU: return "context-menu left_ptr";
		case HELP: return "help question_arrow whats_this";
		case POINTING_HAND: return "pointer hand2 hand1";
		case PROGRESS: return "progress left_ptr_watch watch";
		case WAIT: return "wait watch";
		case CELL: return "cell plus";
		case CROSSHAIR: return "crosshair cross";
		case TEXT: return "text xterm";
		case VERTICAL_TEXT: return "vertical-text xterm";
		case ALIAS: return "alias dnd-link";
		case COPY: return "copy dnd-copy";
		case MOVE: return "move fleur";
		case NO_DROP: return "no-drop dnd-none circle";
		case NOT_ALLOWED: return "not-allowed crossed_circle circle";
		case GRAB: return "grab openhand hand1";
		case GRABBING: return "grabbing closedhand fleur";
		case ALL_SCROLL: return "all-scroll fleur";
		case RESIZE_HORIZONTAL: return "ew-resize sb_h_double_arrow h_double_arrow";
		case RESIZE_NE_SW: return "nesw-resize fd_double_arrow size_bdiag";
		case RESIZE_NW_SE: return "nwse-resize bd_double_arrow size_fdiag";
		case RESIZE_VERTICAL: return "ns-resize sb_v_double_arrow v_double_arrow";
		case RESIZE_EAST: return "e-resize right_side";
		case RESIZE_SOUTH_EAST: return "se-resize bottom_right_corner";
		case RESIZE_SOUTH: return "s-resize bottom_side";
		case RESIZE_SOUTH_WEST: return "sw-resize bottom_left_corner";
		case RESIZE_WEST: return "w-resize left_side";
		case RESIZE_NORTH_WEST: return "nw-resize top_left_corner";
		case RESIZE_NORTH: return "n-resize top_side";
		case RESIZE_NORTH_EAST: return "ne-resize top_right_corner";
		case RESIZE_COLUMN: return "col-resize sb_h_double_arrow";
		case RESIZE_ROW: return "row-resize sb_v_double_arrow";
		case ZOOM_IN: return "zoom-in";
		case ZOOM_OUT: return "zoom-out";
	}
}

<* The cursor for `icon`: the first theme cursor Xcursor finds, else the core font cursor. *>
fn xlib::Cursor Window.load_standard_cursor(&self, CursorIcon icon)
{
	if (try xext::load_xcursor())
	{
		@pool()
		{
			foreach (name : cursor_icon_xcursor_names(icon).tsplit(" ", skip_empty: true))
			{
				xlib::Cursor c = xext::xcursor_library_load_cursor(self.display, name.zstr_tcopy());
				if (c) return c;
			}
		};
	}
	return xlib::create_font_cursor(self.display, cursor_icon_to_shape(icon));
}

<* Define the window's cursor: the custom one, the theme or font cursor of `cursor_icon`, or an invisible one. *>
fn void Window.apply_cursor(&self)
{
	if (!self.display || !self.window_id) return;
	xlib::Cursor c;
	if (self.cursor_visible && self.use_custom_cursor && self.custom_cursor)
	{
		c = self.custom_cursor;
	}
	else if (!self.cursor_visible || self.cursor_icon == NONE)
	{
		if (!self.invisible_cursor)
		{
			char[1] bits = { 0 };
			xlib::Pixmap pix = xlib::create_bitmap_from_data(self.display, self.window_id, &bits, 1, 1);
			xlib::XColor black;
			self.invisible_cursor = xlib::create_pixmap_cursor(self.display, pix, pix, &black, &black, 0, 0);
			xlib::free_pixmap(self.display, pix);
		}
		c = self.invisible_cursor;
	}
	else
	{
		xlib::Cursor* slot = &self.cursors[self.cursor_icon.ordinal];
		if (!*slot) *slot = self.load_standard_cursor(self.cursor_icon);
		c = *slot;
	}
	xlib::define_cursor(self.display, self.window_id, c);
	xlib::flush(self.display);
}

<* Open a URL with xdg-open. *>
fn void Window.open_url(&self, String url) @dynamic => egui_x11::open_url(url);

<* Attach (or detach, with null) the State that receives this window's events. *>
fn void Window.attach_state(&self, State* state) @dynamic
{
	self.state = state;
	if (state && self.accesskit) state.init_accesskit(self.accesskit);
}

<* Stretch the window's size to multiples of `increments` physical pixels (WM_NORMAL_HINTS PResizeInc; zero = none). *>
fn void Window.set_resize_increments(&self, uint[<2>] increments) @dynamic
{
	self.resize_increments = increments;
	if (self.display) self.apply_size_hints();
	if (self.display) xlib::flush(self.display);
}

<*
 The monitors from XRandR 1.5 (XRRGetMonitors: one per monitor, even when several outputs form one), the primary
 first, with the refresh rate of the mode of each monitor's first output. Allocated with `allocator`; empty if the
 server or the client has no XRandR. Every monitor has the window's scale factor (X11 has one Xft.dpi).
*>
fn MonitorHandle[] xrandr_monitors(Allocator allocator, void* display, xlib::XWindow root, double scale)
{
	if (catch xext::load_xrandr()) return {};
	CInt event_base, error_base;
	if (!xext::xrr_query_extension(display, &event_base, &error_base)) return {};
	CInt n;
	xext::XRRMonitorInfo* infos = xext::xrr_get_monitors(display, root, 1, &n);
	if (!infos) return {};
	defer xext::xrr_free_monitors(infos);
	if (n <= 0) return {};
	xext::XRRScreenResources* res = xext::xrr_get_screen_resources_current(display, root);
	defer if (res) xext::xrr_free_screen_resources(res);
	MonitorHandle[] out = alloc::new_array(allocator, MonitorHandle, (sz)n);
	sz k = 0;
	for (int pass = 0; pass < 2; pass++)
	{
		foreach (&m : infos[:n])
		{
			if ((m.primary != 0) != (pass == 0)) continue;
			out[k++] = {
				.position = { m.x, m.y },
				.size = { (uint)math::max(m.width, 0), (uint)math::max(m.height, 0) },
				.scale_factor = scale,
				.refresh_rate_millihertz = res && m.noutput > 0 ? output_refresh_millihertz(display, res, m.outputs[0]) : 0,
			};
		}
	}
	return out;
}

<* The refresh rate of the mode an output shows, in millihertz (0 = unknown). *>
fn uint output_refresh_millihertz(void* display, xext::XRRScreenResources* res, ulong output) @local
{
	xext::XRROutputInfo* info = xext::xrr_get_output_info(display, res, output);
	if (!info) return 0;
	ulong crtc = info.crtc;
	xext::xrr_free_output_info(info);
	if (!crtc) return 0;
	xext::XRRCrtcInfo* ci = xext::xrr_get_crtc_info(display, res, crtc);
	if (!ci) return 0;
	ulong mode = ci.mode;
	xext::xrr_free_crtc_info(ci);
	foreach (&mi : res.modes[:res.nmode])
	{
		if (mi.id == mode) return xext::mode_refresh_millihertz(mi.dot_clock, mi.h_total, mi.v_total, mi.mode_flags);
	}
	return 0;
}

<*
 The index of the monitor a window rectangle is on: the one it overlaps most, else the one nearest to its centre
 (winit's rule). @return? NOT_FOUND : "no monitors"
*>
fn sz? monitor_index_for_rect(MonitorHandle[] monitors, int[<2>] pos, uint[<2>] size)
{
	if (!monitors.len) return NOT_FOUND~;
	long best_area = 0;
	sz best = 0;
	foreach (i, m : monitors)
	{
		long x0 = math::max((long)pos.x, (long)m.position.x);
		long y0 = math::max((long)pos.y, (long)m.position.y);
		long x1 = math::min((long)pos.x + size.x, (long)m.position.x + m.size.x);
		long y1 = math::min((long)pos.y + size.y, (long)m.position.y + m.size.y);
		long area = x1 > x0 && y1 > y0 ? (x1 - x0) * (y1 - y0) : 0;
		if (area > best_area)
		{
			best_area = area;
			best = i;
		}
	}
	if (best_area > 0) return best;
	long cx = (long)pos.x + size.x / 2;
	long cy = (long)pos.y + size.y / 2;
	ulong best_dist = ulong::max;
	foreach (i, m : monitors)
	{
		long dx = cx < m.position.x ? m.position.x - cx : cx >= (long)m.position.x + m.size.x ? cx - ((long)m.position.x + m.size.x - 1) : 0;
		long dy = cy < m.position.y ? m.position.y - cy : cy >= (long)m.position.y + m.size.y ? cy - ((long)m.position.y + m.size.y - 1) : 0;
		ulong dist = (ulong)(dx * dx + dy * dy);
		if (dist < best_dist)
		{
			best_dist = dist;
			best = i;
		}
	}
	return best;
}

<* The monitor the window is on (XRandR), or the whole X screen without XRandR. @return? egui_winit::NOT_SUPPORTED : "without a display" *>
fn MonitorHandle? Window.current_monitor(&self) @dynamic
{
	if (!self.display) return egui_winit::NOT_SUPPORTED~;
	@pool()
	{
		MonitorHandle[] monitors = self.available_monitors(tmem);
		int[<2>] pos = self.outer_position() ?? (int[<2>]){ 0, 0 };
		sz index = monitor_index_for_rect(monitors, pos, self.outer_size()) ?? egui_winit::NOT_SUPPORTED~!;
		return monitors[index];
	};
}

<* All monitors (XRandR, primary first), or the whole X screen without XRandR, allocated with `allocator`. *>
fn MonitorHandle[] Window.available_monitors(&self, Allocator allocator) @dynamic
{
	if (!self.display) return {};
	MonitorHandle[] list = xrandr_monitors(allocator, self.display, self.root, self.scale);
	if (list.len) return list;
	list = alloc::new_array(allocator, MonitorHandle, 1);
	list[0] = { .size = { (uint)xlib::display_width(self.display, self.screen), (uint)xlib::display_height(self.display, self.screen) },
	            .scale_factor = self.scale };
	return list;
}

<*
 Create a window for a viewport (egui_winit's `create_winit_window_attributes` turned into `WindowOptions`, then
 `apply_viewport_builder_to_window`). Rust: `egui_winit::create_window`. `self` must stay at the same address until
 `destroy()`.
 @return? DISPLAY_UNAVAILABLE, WINDOW_CREATION_FAILED
*>
fn void? create_window(Window* self, Context* egui_ctx, ViewportBuilder* viewport_builder)
{
	WindowAttributes attrs = egui_winit::create_winit_window_attributes(egui_ctx, viewport_builder);
	WindowOptions options = DEFAULT_WINDOW_OPTIONS;
	options.title = attrs.title;
	if (attrs.has_inner_size) options.inner_size = attrs.inner_size;
	options.min_inner_size = attrs.has_min_inner_size ? attrs.min_inner_size : (Vec2){};
	options.resizable = attrs.resizable;
	options.decorations = attrs.decorations;
	options.transparent = attrs.transparent;
	options.visible = false;
	self.init(options)!;
	@pool()
	{
		attrs = egui_winit::apply_monitor_to_window_attributes(attrs, viewport_builder, self.available_monitors(tmem));
	};
	if (attrs.has_max_inner_size)
	{
		self.max_inner_size = attrs.max_inner_size;
		self.apply_size_hints();
	}
	if (attrs.window_level != NORMAL) self.set_window_level(attrs.window_level);
	if (attrs.has_window_icon) self.set_window_icon(&attrs.window_icon);
	if (!attrs.drag_and_drop) self.set_drag_and_drop(false);
	if (attrs.maximized) self.set_maximized(true);
	if (attrs.has_fullscreen) self.set_fullscreen(&attrs.fullscreen);
	egui_winit::apply_viewport_builder_to_window(egui_ctx, self, viewport_builder);
	if (attrs.visible) self.show();
}
