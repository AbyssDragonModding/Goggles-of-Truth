<*
 Native window settings that can be saved and restored (Rust: `egui_winit::window_settings`): the position, size,
 maximized and fullscreen state of a window.

 Persistence: Rust serializes these with serde (eframe stores them as RON under `STORAGE_WINDOW_KEY`). Here
 `WindowSettings.serialize` / `window_settings::deserialize` use a small line of text.
*>
module egui_winit @feat(!WASM);
import egui, emath, std::io, std::math @norecurse;

<* On Mac and Windows, `WindowSettings.initialize_window` moves the window to its saved position after it is created, and only then maximizes it or makes it fullscreen. *>
const bool PLACE_AFTER_CREATION @private = env::DARWIN || env::WIN32;

<*
 Position and size of a native window. Windows and Linux position windows in physical pixels, which are unambiguous
 across monitors with different scale factors. Mac positions them in logical points. We store the position in pixels
 together with the scale factor it was saved with, so it can be converted to the logical units Mac expects at
 restore time. Rust: `egui_winit::WindowGeometry`.
*>
struct WindowGeometry
{
	bool has_outer_position_pixels; // is `outer_position_pixels` set
	Pos2 outer_position_pixels; // position of window frame/titlebar in physical pixels
	<*
	 Scale factor of the window when it was saved, without egui zoom. Needed to convert `outer_position_pixels` to
	 logical units. Stored because at restore time there is no window to ask yet.
	*>
	float scale_factor;
	Vec2 inner_size_points; // inner size of window in points
}

<* Constructors of `WindowGeometry`. *>
module egui_winit::window_geometry @feat(!WASM);
import egui_winit, egui, emath;

<* The current geometry of `window`. Rust: `WindowGeometry::from_window`. *>
fn WindowGeometry from_window(float egui_zoom_factor, WinitWindow window)
{
	float scale_factor = (float)window.scale_factor();
	uint[<2>] inner_size = window.inner_size();
	WindowGeometry g = {
		.scale_factor = scale_factor,
		.inner_size_points = (Vec2){ (float)inner_size.x, (float)inner_size.y } / (egui_zoom_factor * scale_factor),
	};
	if (try p = window.outer_position())
	{
		g.has_outer_position_pixels = true;
		g.outer_position_pixels = { (float)p.x, (float)p.y };
	}
	return g;
}

module egui_winit @feat(!WASM);
import egui, emath;

<* Can be used to store native window settings (position and size). Rust: `egui_winit::WindowSettings`. *>
struct WindowSettings
{
	WindowGeometry normal_geometry_; // position and size when neither maximized nor fullscreen
	bool fullscreen; // the window was fullscreen
	bool maximized; // the window was maximized
}

<* Constructors and persistence of `WindowSettings`. *>
module egui_winit::window_settings @feat(!WASM);
import egui_winit, egui, emath, std::io;

<*
 The settings of `window`. While maximized or fullscreen, keeps `last_normal_geometry` (null = none), so the window
 restores to it. Rust: `WindowSettings::from_window`.
*>
fn WindowSettings from_window(float egui_zoom_factor, WinitWindow window, WindowGeometry* last_normal_geometry = null)
{
	bool fullscreen = window.is_fullscreen();
	bool maximized = window.is_maximized();
	WindowGeometry normal_geometry = last_normal_geometry && (fullscreen || maximized)
		? *last_normal_geometry : window_geometry::from_window(egui_zoom_factor, window);
	return { normal_geometry, fullscreen, maximized };
}

<*
 Parse what `WindowSettings.serialize` wrote.
 @return? egui_winit::CONVERSION_FAILURE : "not a serialized WindowSettings"
*>
fn WindowSettings? deserialize(String text)
{
	@pool()
	{
		String[] f = text.trim().tsplit(" ");
		if (f.len != 8 || f[0] != "v1") return egui_winit::CONVERSION_FAILURE~;
		WindowSettings s;
		s.normal_geometry_.has_outer_position_pixels = f[1] == "1";
		s.normal_geometry_.outer_position_pixels = { f[2].to_float()!, f[3].to_float()! };
		s.normal_geometry_.scale_factor = f[4].to_float()!;
		s.normal_geometry_.inner_size_points = { f[5].to_float()!, f[6].to_float()! };
		char flags = (char)f[7].to_int()!;
		s.fullscreen = (flags & 1) != 0;
		s.maximized = (flags & 2) != 0;
		if (!(s.normal_geometry_.scale_factor > 0)) s.normal_geometry_.scale_factor = 1.0f;
		return s;
	};
}

module egui_winit @feat(!WASM);
import egui, emath, std::io, std::math @norecurse;

<* Save as a line of text, allocated with `allocator` (read back with `window_settings::deserialize`). *>
fn String WindowSettings.serialize(&self, Allocator allocator)
{
	WindowGeometry* g = &self.normal_geometry_;
	return string::format(allocator, "v1 %d %.1f %.1f %.4f %.1f %.1f %d", g.has_outer_position_pixels ? 1 : 0,
		g.outer_position_pixels.x, g.outer_position_pixels.y, g.scale_factor, g.inner_size_points.x, g.inner_size_points.y,
		(self.fullscreen ? 1 : 0) | (self.maximized ? 2 : 0));
}

<* The inner size of the window in points. Rust: `WindowSettings::inner_size_points`. *>
fn Vec2 WindowSettings.inner_size_points(&self) => self.normal_geometry_.inner_size_points;

<* Position and size when neither maximized nor fullscreen. Rust: `WindowSettings::normal_geometry`. *>
fn WindowGeometry WindowSettings.normal_geometry(&self) => self.normal_geometry_;

<*
 Apply the settings to the builder of the window about to be created. Rust: `WindowSettings::initialize_viewport_builder`.
*>
fn ViewportBuilder WindowSettings.initialize_viewport_builder(&self, float egui_zoom_factor, ViewportBuilder viewport_builder)
{
	WindowGeometry* geometry = &self.normal_geometry_;
	if (geometry.has_outer_position_pixels)
	{
		// On Windows the position is converted back to pixels with the scale factor of the monitor the window is
		// created on, which can differ from `geometry.scale_factor`: so `initialize_window` sets it again.
		viewport_builder = viewport_builder.with_position(geometry.outer_position_pixels / (egui_zoom_factor * geometry.scale_factor));
	}
	viewport_builder = viewport_builder.with_inner_size(geometry.inner_size_points);
	// Where the window is placed after creation, moving a maximized or fullscreen window resets it, so
	// `initialize_window` maximizes or enters fullscreen after moving.
	return viewport_builder.with_fullscreen(!PLACE_AFTER_CREATION && self.fullscreen)
		.with_maximized(!PLACE_AFTER_CREATION && self.maximized);
}

<* Restore the position and the maximized / fullscreen state of a just created window (Mac and Windows). Rust: `WindowSettings::initialize_window`. *>
fn void WindowSettings.initialize_window(&self, WinitWindow window)
{
	$if !PLACE_AFTER_CREATION:
		return;
	$endif
	WindowGeometry* geometry = &self.normal_geometry_;
	if (geometry.has_outer_position_pixels)
	{
		Pos2 pos = geometry.outer_position_pixels;
		if (env::DARWIN)
		{
			// Mac places windows in points; convert with the window's scale factor so the points come out right.
			pos = pos / geometry.scale_factor * (float)window.scale_factor();
		}
		window.set_outer_position({ (int)math::round(pos.x), (int)math::round(pos.y) });
	}
	if (self.fullscreen && env::DARWIN)
	{
		// Mac only enters fullscreen once the window is visible: maximize so the first frame fills the screen,
		// and enter fullscreen in `before_first_show`.
		window.set_maximized(true);
	}
	else if (self.fullscreen)
	{
		Fullscreen borderless;
		window.set_fullscreen(&borderless);
	}
	else if (self.maximized)
	{
		set_maximized(window, true);
	}
}

<* Call once the first frame is painted, right before showing the window. Rust: `WindowSettings::before_first_show`. *>
fn void WindowSettings.before_first_show(&self, WinitWindow window)
{
	if (env::DARWIN && self.fullscreen)
	{
		// Enter the fullscreen deferred by `initialize_window`; un-maximize first, so it leaves fullscreen to its normal frame.
		window.set_maximized(false);
		Fullscreen borderless;
		window.set_fullscreen(&borderless);
	}
}

<* Call right after showing the window for the first time. Rust: `WindowSettings::after_first_show`. *>
fn void WindowSettings.after_first_show(&self, WinitWindow window)
{
	// X11 window managers ignore maximize and fullscreen requests for hidden windows.
	if (window.native_handle().kind == XLIB)
	{
		if (self.fullscreen)
		{
			Fullscreen borderless;
			window.set_fullscreen(&borderless);
		}
		else if (self.maximized)
		{
			window.set_maximized(true);
		}
	}
}

<* Keep the size between 64 points and the largest monitor (bigger windows can crash on Linux). Rust: `WindowSettings::clamp_size_to_sane_values`. *>
fn void WindowSettings.clamp_size_to_sane_values(&self, Vec2 largest_monitor_size_points)
{
	Vec2* size = &self.normal_geometry_.inner_size_points;
	// Prevent ridiculously small windows:
	*size = { math::max(size.x, 64.0f), math::max(size.y, 64.0f) };
	// Make sure we don't try to create a window larger than the largest monitor:
	*size = { math::min(size.x, largest_monitor_size_points.x), math::min(size.y, largest_monitor_size_points.y) };
}

<*
 If the app last ran on a monitor that is gone, the saved position is invalid: on Mac drop it, on Windows clamp it to
 the monitor the window overlaps most (else the window becomes invisible to the user). `available_monitors`: primary
 first (Rust asks the event loop). Rust: `WindowSettings::clamp_position_to_monitors`.
*>
fn void WindowSettings.clamp_position_to_monitors(&self, float egui_zoom_factor, MonitorHandle[] available_monitors)
{
	WindowGeometry* geometry = &self.normal_geometry_;
	if (!geometry.has_outer_position_pixels) return;
	Pos2 pos_px = geometry.outer_position_pixels;
	if (env::DARWIN)
	{
		// Pixels mean different points on each Mac monitor, so compare in points:
		Pos2 pos = pos_px / geometry.scale_factor;
		bool is_on_a_monitor = false;
		foreach (&monitor : available_monitors)
		{
			Rect r = monitor_rect_px(monitor);
			float s = (float)monitor.scale_factor;
			if ((Rect){ r.min / s, r.max / s }.contains(pos)) is_on_a_monitor = true;
		}
		if (!is_on_a_monitor) geometry.has_outer_position_pixels = false;
	}
	else if (env::WIN32)
	{
		clamp_pos_to_monitors(egui_zoom_factor, available_monitors, geometry.inner_size_points, &pos_px);
		geometry.outer_position_pixels = pos_px;
	}
}

<* The rectangle a monitor covers on the desktop, physical pixels. *>
fn Rect monitor_rect_px(MonitorHandle* monitor) @local
{
	return rect::from_min_size({ (float)monitor.position.x, (float)monitor.position.y }, { (float)monitor.size.x, (float)monitor.size.y });
}

<*
 The monitor a window at `position_px` overlaps most (the primary monitor if none).
 @return? NOT_SUPPORTED : "no monitors"
*>
fn MonitorHandle? find_active_monitor(float egui_zoom_factor, MonitorHandle[] monitors, Vec2 window_size_pts, Pos2 position_px) @local
{
	// Default to the primary monitor, in case the correct monitor was disconnected.
	if (!monitors.len) return NOT_SUPPORTED~;
	MonitorHandle active_monitor = monitors[0];
	float active_monitor_overlap = 0;
	foreach (&monitor : monitors)
	{
		Vec2 window_size_px = window_size_pts * (egui_zoom_factor * (float)monitor.scale_factor);
		Rect window_rect = rect::from_min_size(position_px, window_size_px);
		float overlap = window_rect.intersect(monitor_rect_px(monitor)).area();
		if (active_monitor_overlap < overlap)
		{
			active_monitor = *monitor;
			active_monitor_overlap = overlap;
		}
	}
	return active_monitor;
}

<* Move `position_px` so a window of `window_size_pts` is on the monitor that contains it (or the first one). *>
fn void clamp_pos_to_monitors(float egui_zoom_factor, MonitorHandle[] monitors, Vec2 window_size_pts, Pos2* position_px) @local
{
	MonitorHandle? active_monitor = find_active_monitor(egui_zoom_factor, monitors, window_size_pts, *position_px);
	if (catch active_monitor) return; // no monitors
	float scale = egui_zoom_factor * (float)active_monitor.scale_factor;
	Vec2 window_size_px = window_size_pts * scale;
	// Add the size of the title bar: 32 px by default on Windows 10/11.
	if (env::WIN32) window_size_px.y += 32.0f * scale;
	Rect monitor_rect = monitor_rect_px(&active_monitor);
	// Window size cannot be negative or the clamp below inverts.
	Vec2 room = monitor_rect.size() - window_size_px;
	room = { math::max(room.x, 0.0f), math::max(room.y, 0.0f) };
	Pos2 max = monitor_rect.min + room;
	*position_px = { math::clamp(position_px.x, monitor_rect.min.x, max.x), math::clamp(position_px.y, monitor_rect.min.y, max.y) };
}
