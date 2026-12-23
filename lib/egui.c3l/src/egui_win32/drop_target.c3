<*
 egui_win32 drag and drop: an OLE `IDropTarget` for the window, like winit's `FileDropHandler`.

 WM_DROPFILES only reports files once they are dropped; OLE tells the target when a drag enters, moves and leaves, so
 HoveredFile events arrive before the drop, as in winit: DragEnter sends one HoveredFile per file of the CF_HDROP
 list, DragLeave sends HoveredFileCancelled, Drop sends one DroppedFile per file. If OLE cannot be initialized on the
 window's thread (it was initialized for the multithreaded apartment), the window falls back to WM_DROPFILES, which
 only reports dropped files.
*>
module egui_win32 @feat(WIN32);
import egui_winit, egui_win32::ffi, std::core::string;

<* The COM object registered with RegisterDragDrop: the vtable pointer first, as COM requires. *>
struct DropTarget
{
	ffi::IDropTargetVtbl* vtbl;
	uint ref_count;
	Window* window; // null after the window is destroyed
	bool has_files; // the current drag carries a CF_HDROP file list
}

<* The vtable shared by every DropTarget. *>
ffi::IDropTargetVtbl g_drop_target_vtbl @local = {
	&drop_query_interface, &drop_add_ref, &drop_release, &drop_drag_enter, &drop_drag_over, &drop_drag_leave, &drop_drop,
};

<* A DropTarget for `window` (heap, reference count 1). *>
fn DropTarget* new_drop_target(Window* window)
{
	return mem::new(DropTarget, { .vtbl = &g_drop_target_vtbl, .ref_count = 1, .window = window });
}

<* IUnknown::QueryInterface: IUnknown and IDropTarget. *>
fn int drop_query_interface(void* self, ffi::Guid* riid, void** object) @local
{
	if (riid.eq(&ffi::IID_IUNKNOWN) || riid.eq(&ffi::IID_IDROPTARGET))
	{
		*object = self;
		drop_add_ref(self);
		return ffi::S_OK;
	}
	*object = null;
	return ffi::E_NOINTERFACE;
}

<* IUnknown::AddRef *>
fn uint drop_add_ref(void* self) @local
{
	DropTarget* t = self;
	return ++t.ref_count;
}

<* IUnknown::Release: frees the object at zero. *>
fn uint drop_release(void* self) @local
{
	DropTarget* t = self;
	uint count = --t.ref_count;
	if (!count) free(t);
	return count;
}

<*
 Call `each` with every path of the CF_HDROP list of `data` (UTF-8 in `tmem`); returns the number of paths, 0 if the
 drag carries no files.
*>
macro usz @hdrop_paths(ffi::IDataObject* data; @each(String path))
{
	if (!data) return 0;
	ffi::FormatEtc format = { .cf_format = ffi::CF_HDROP, .aspect = ffi::DVASPECT_CONTENT, .lindex = -1, .tymed = ffi::TYMED_HGLOBAL };
	ffi::StgMedium medium;
	if (data.vtbl.get_data(data, &format, &medium) != ffi::S_OK) return 0;
	defer ffi::release_stg_medium(&medium);
	return @each_hdrop_path(medium.handle; String p) { @each(p); };
}

<* Call `each` with every path of an HDROP (UTF-8 in `tmem`); returns their number. *>
macro usz @each_hdrop_path(ffi::Handle hdrop; @each(String path))
{
	if (!hdrop) return 0;
	uint count = ffi::drag_query_file_w(hdrop, 0xFFFFFFFF, null, 0);
	for (uint i = 0; i < count; i++)
	{
		@pool()
		{
			uint len = ffi::drag_query_file_w(hdrop, i, null, 0);
			Char16[] w = mem::temp_array(Char16, (sz)len + 1);
			ffi::drag_query_file_w(hdrop, i, w.ptr, len + 1);
			if (try path = string::from_utf16(tmem, w[:len])) @each(path);
		};
	}
	return count;
}

<* IDropTarget::DragEnter: hover the files (HoveredFile each) and accept a copy, or refuse a drag without files. *>
fn int drop_drag_enter(void* self, ffi::IDataObject* data, uint key_state, ffi::Point pt, uint* effect) @local
{
	DropTarget* t = self;
	Window* w = t.window;
	usz n = @hdrop_paths(data; String path)
	{
		if (w) w.send(window_event::hovered_file(path));
	};
	t.has_files = n > 0;
	if (effect) *effect = t.has_files ? ffi::DROPEFFECT_COPY : ffi::DROPEFFECT_NONE;
	return ffi::S_OK;
}

<* IDropTarget::DragOver: keep the effect chosen on entry. *>
fn int drop_drag_over(void* self, uint key_state, ffi::Point pt, uint* effect) @local
{
	DropTarget* t = self;
	if (effect) *effect = t.has_files ? ffi::DROPEFFECT_COPY : ffi::DROPEFFECT_NONE;
	return ffi::S_OK;
}

<* IDropTarget::DragLeave: the drag left without a drop (HoveredFileCancelled). *>
fn int drop_drag_leave(void* self) @local
{
	DropTarget* t = self;
	if (t.has_files && t.window) t.window.send(window_event::hovered_file_cancelled());
	t.has_files = false;
	return ffi::S_OK;
}

<* IDropTarget::Drop: one DroppedFile per file. *>
fn int drop_drop(void* self, ffi::IDataObject* data, uint key_state, ffi::Point pt, uint* effect) @local
{
	DropTarget* t = self;
	Window* w = t.window;
	usz n = @hdrop_paths(data; String path)
	{
		if (w) w.send(window_event::dropped_file(path));
	};
	t.has_files = false;
	if (effect) *effect = n ? ffi::DROPEFFECT_COPY : ffi::DROPEFFECT_NONE;
	return ffi::S_OK;
}

<* Make the window an OLE drop target; false if OLE is not available on this thread (use WM_DROPFILES then). *>
fn bool Window.register_drop_target(&self)
{
	int hr = ffi::ole_initialize(null);
	if (hr != ffi::S_OK && hr != ffi::S_FALSE) return false; // e.g. RPC_E_CHANGED_MODE: the thread is MTA
	self.ole_initialized = true;
	DropTarget* target = new_drop_target(self);
	if (ffi::register_drag_drop(self.handle, target) != ffi::S_OK)
	{
		drop_release(target);
		return false;
	}
	self.drop_target = target; // RegisterDragDrop took its own reference
	return true;
}

<* Stop being a drop target (RevokeDragDrop releases OLE's references) and drop our reference. *>
fn void Window.revoke_drop_target(&self)
{
	if (self.drop_target)
	{
		self.drop_target.window = null;
		if (self.handle) ffi::revoke_drag_drop(self.handle);
		drop_release(self.drop_target);
		self.drop_target = null;
	}
	if (self.ole_initialized)
	{
		ffi::ole_uninitialize();
		self.ole_initialized = false;
	}
}
