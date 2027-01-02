<*
 The subclassing adapter (Rust: subclass.rs): uses [Win32 subclassing](https://docs.microsoft.com/en-us/windows/win32/controls/subclassing-overview)
 to handle `WM_GETOBJECT` messages on a window that provides no other way of adding custom message handlers.

 C3: Rust panics when the window is already visible, when an adapter is already installed and when a Win32 call
 fails; here `subclassing_adapter::new` fails with WINDOW_VISIBLE / ALREADY_INSTANTIATED / WIN32_ERROR instead.
*>
module accesskit_windows @feat(WIN32);
import accesskit, accesskit_windows::ffi;

<* The window property that points at the adapter (Rust: `PROP_NAME`). *>
const Char16[*] SUBCLASS_PROP_NAME = { 'A', 'c', 'c', 'e', 's', 's', 'K', 'i', 't', 'A', 'd', 'a', 'p', 't', 'e', 'r', 0 };

<*
 Rust: `SubclassingAdapter` (with its `SubclassImpl`). Made by `subclassing_adapter::new`, uninstalled and freed by
 `free`. The handlers are borrowed.
*>
struct SubclassingAdapter
{
	Hwnd hwnd;
	Adapter adapter;
	<* Called on the window's thread. *>
	accesskit::ActivationHandler activation_handler;
	ffi::WndProc prev_wnd_proc;
	bool window_destroyed;
	Allocator allocator;
}

<* Rust: `wnd_proc` of the subclass. *>
fn iptr subclass_wnd_proc(Hwnd window, uint message, uptr wparam, iptr lparam) @private
{
	SubclassingAdapter* self = (SubclassingAdapter*)ffi::get_prop_w(window, &SUBCLASS_PROP_NAME);
	assert(self != null);
	switch (message)
	{
		case ffi::WM_GETOBJECT:
			if (try result = self.adapter.handle_wm_getobject(wparam, lparam, self.activation_handler))
			{
				return result.into_lresult();
			}
		case ffi::WM_SETFOCUS:
		case ffi::WM_EXITMENULOOP:
		case ffi::WM_EXITSIZEMOVE:
			self.update_window_focus_state(true);
		case ffi::WM_KILLFOCUS:
		case ffi::WM_ENTERMENULOOP:
		case ffi::WM_ENTERSIZEMOVE:
			self.update_window_focus_state(false);
		case ffi::WM_NCDESTROY:
			self.window_destroyed = true;
	}
	return ffi::call_window_proc_w(self.prev_wnd_proc, window, message, wparam, lparam);
}

<* Rust: `SubclassImpl::update_window_focus_state`. *>
fn void SubclassingAdapter.update_window_focus_state(&self, bool is_focused)
{
	if (try events = self.adapter.update_window_focus_state(is_focused)) events.raise();
}

<*
 If and only if the tree has been initialized, apply `update` (borrowed). The caller must `raise` (or `free`) the
 returned events. Rust: `SubclassingAdapter::update_if_active`.

 @return? NOT_ACTIVE
*>
fn QueuedEvents? SubclassingAdapter.update_if_active(&self, accesskit::TreeUpdate* update) => self.adapter.update_if_active(update);

<* Rust: `SubclassImpl::install`. *>
fn void? SubclassingAdapter.install(&self)
{
	if (ffi::get_prop_w(self.hwnd, &SUBCLASS_PROP_NAME)) return ALREADY_INSTANTIATED~;
	if (!ffi::set_prop_w(self.hwnd, &SUBCLASS_PROP_NAME, self)) return WIN32_ERROR~;
	iptr result = ffi::set_window_long_ptr_w(self.hwnd, ffi::GWLP_WNDPROC, (iptr)&subclass_wnd_proc);
	if (result == 0)
	{
		ffi::remove_prop_w(self.hwnd, &SUBCLASS_PROP_NAME);
		return WIN32_ERROR~;
	}
	self.prev_wnd_proc = (ffi::WndProc)result;
}

<* Rust: `SubclassImpl::uninstall` (nothing to do once the window is destroyed). *>
fn void SubclassingAdapter.uninstall(&self)
{
	if (self.window_destroyed) return;
	ffi::set_window_long_ptr_w(self.hwnd, ffi::GWLP_WNDPROC, (iptr)self.prev_wnd_proc);
	ffi::remove_prop_w(self.hwnd, &SUBCLASS_PROP_NAME);
}

<* Uninstall the subclass, free the adapter and this object. Rust: `Drop for SubclassingAdapter`. *>
fn void SubclassingAdapter.free(&self)
{
	self.uninstall();
	self.adapter.free();
	alloc::free(self.allocator, self);
}

<* Constructors of `SubclassingAdapter`. *>
module accesskit_windows::subclassing_adapter @feat(WIN32);
import accesskit, accesskit_windows, accesskit_windows::ffi;

<*
 Creates a new Windows platform adapter using window subclassing. This must be done before the window is shown or
 focused for the first time.

 This must be called on the thread that owns the window. The activation handler will always be called on that
 thread. The action handler may or may not be called on that thread. Both are borrowed.
 Rust: `SubclassingAdapter::new`.

 @return? accesskit_windows::WINDOW_VISIBLE, accesskit_windows::ALREADY_INSTANTIATED, accesskit_windows::WIN32_ERROR
*>
fn SubclassingAdapter*? new(ffi::Hwnd hwnd, accesskit::ActivationHandler activation_handler, accesskit::ActionHandler action_handler, Allocator allocator = mem)
{
	// The AccessKit Windows subclassing adapter must be created before the window is shown (made visible) for the first time.
	if (ffi::is_window_visible(hwnd)) return accesskit_windows::WINDOW_VISIBLE~;
	SubclassingAdapter* self = alloc::new(allocator, SubclassingAdapter, {
		.hwnd = hwnd,
		.adapter = accesskit_windows::adapter::new(hwnd, false, action_handler, allocator),
		.activation_handler = activation_handler,
		.allocator = allocator,
	});
	if (catch f = self.install())
	{
		self.adapter.free();
		alloc::free(allocator, self);
		return f~;
	}
	return self;
}
