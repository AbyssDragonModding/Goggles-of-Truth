<*
 Presenting above the child windows of a window on Windows (Rust egui-wgpu `winit/topmost_visual.rs`): a
 DirectComposition visual in the window, created with `topmost = TRUE`, so that what egui presents into it covers the
 child windows (such as a web view), which show through where egui clears its surface.

 The DirectComposition part is done here with COM vtables (`dcomp.dll` loaded at run time, like Rust and wgpu):
 `topmost_visual::new` makes the device, the topmost target and the visual and sets the visual as the target's root;
 `TopmostVisual.commit` shows what was set as the visual's content.

 The wgpu part is not available: Rust gives the visual to `wgpu::SurfaceTargetUnsafe::CompositionVisual`, and wgpu-hal
 then makes a DXGI swap chain "for composition" and sets it as the visual's content. The C API of the linked
 wgpu-native (0.19) can only make surfaces from window handles (`WGPUSurfaceDescriptorFromWindowsHWND`, Xlib, Metal),
 and has no way to get at its D3D12 queue for a swap chain of our own. So `topmost_visual::create_surface` makes the
 visual, then fails with `CREATE_SURFACE_ERROR` (Rust's `TopmostVisualError::CreateSurface`), and the Painter falls
 back to a normal surface with a warning, as Rust does whenever the topmost surface can't be made
 (`WgpuConfiguration.present_above_child_windows`).
*>
module egui_wgpu @feat(EGUI_WGPU);
import webgpu, raw_window_handle, std::io;

<*
 Why egui can't present above the child windows of a window (Rust: `TopmostVisualError`). Its variants are faults:
 `HANDLE_ERROR` (`Handle`: the window has no handle), `NOT_WIN32` (`NotWin32`), `DIRECT_COMPOSITION`
 (`DirectComposition`: dcomp.dll is missing or one of its calls failed; see `topmost_visual::last_hresult`),
 `CREATE_SURFACE_ERROR` (`CreateSurface`: wgpu can't make the surface) and `UNSUPPORTED_ADAPTER`
 (`UnsupportedAdapter`: the adapter egui renders with can't present to the visual; that needs DX12).
*>
alias TopmostVisualError = fault;
<* The window isn't a Win32 window (TopmostVisualError::NotWin32). *>
excuse NOT_WIN32;
<* DirectComposition is missing, or one of its calls failed (TopmostVisualError::DirectComposition). *>
excuse DIRECT_COMPOSITION;
<* The wgpu adapter can't present to a DirectComposition visual; that needs DX12 (TopmostVisualError::UnsupportedAdapter). *>
excuse UNSUPPORTED_ADAPTER;

<*
 A DirectComposition visual that covers a window, above the child windows of the window (Rust: `TopmostVisual`).

 egui presents into it, so it paints over the child windows, such as a web view. They show through where egui
 clears its surface. Free it with `destroy` (Rust: `Drop`), after the surface that presents into it.
*>
struct TopmostVisual
{
	<* The `IDCompositionDevice*` (null: none). *>
	void* device;
	<* The `IDCompositionTarget*` that holds the visual in the window, as its root. *>
	void* target;
	<* The `IDCompositionVisual*` (Rust keeps it only in the surface; here until `destroy`). *>
	void* visual;
}

<* What `topmost_visual::create_surface` makes (Rust: the tuple `(wgpu::Surface, TopmostVisual)`). *>
struct TopmostSurface
{
	webgpu::Surface surface;
	TopmostVisual visual;
}

<* Is there a visual (made by `topmost_visual::new`, not destroyed yet)? *>
fn bool TopmostVisual.is_valid(&self) => self.device != null;

module egui_wgpu::topmost_visual @feat(EGUI_WGPU);
import egui_wgpu, webgpu, raw_window_handle, egui_wgpu::native;

<*
 Creates a surface for `window` that presents into a new `TopmostVisual` (Rust: `TopmostVisual::create_surface`).
 `adapter` is the adapter that will render to the surface, if it is known (null otherwise).

 With the linked wgpu-native this always ends in `CREATE_SURFACE_ERROR` after the visual was made (see the module
 documentation); the checks before it are those of Rust.
 @return? egui_wgpu::HANDLE_ERROR, egui_wgpu::NOT_WIN32, egui_wgpu::DIRECT_COMPOSITION, egui_wgpu::CREATE_SURFACE_ERROR, egui_wgpu::UNSUPPORTED_ADAPTER
*>
fn TopmostSurface? create_surface(webgpu::Instance instance, webgpu::Adapter adapter, NativeWindowHandle window)
{
	TopmostVisual visual = new(window)!;
	defer catch visual.destroy();
	webgpu::Surface surface = surface_from_visual(instance, visual.visual)!;
	defer catch surface.release();
	if (adapter && !is_surface_supported(adapter, surface)) return egui_wgpu::UNSUPPORTED_ADAPTER~;
	return { surface, visual };
}

<* Can `adapter` present to `surface` (Rust: `Adapter::is_surface_supported`: it reports some format)? *>
fn bool is_surface_supported(webgpu::Adapter adapter, webgpu::Surface surface) @private
{
	native::SurfaceCapabilities caps;
	native::surface_get_capabilities(surface, adapter, &caps);
	defer native::surface_capabilities_free_members(caps);
	return caps.format_count > 0;
}

<*
 wgpu's `SurfaceTargetUnsafe::CompositionVisual`: not in the C API of the linked wgpu-native.
 @return? egui_wgpu::CREATE_SURFACE_ERROR
*>
fn webgpu::Surface? surface_from_visual(webgpu::Instance instance, void* visual) @private => egui_wgpu::CREATE_SURFACE_ERROR~;

module egui_wgpu::topmost_visual @feat(EGUI_WGPU) @feat(WIN32);
import egui_wgpu, raw_window_handle;

alias Hresult @private = int;
alias ComFn0 @private = fn Hresult(void* self);
alias ComCreateTargetForHwnd @private = fn Hresult(void* self, void* hwnd, int topmost, void** target);
alias ComCreateVisual @private = fn Hresult(void* self, void** visual);
alias ComSetRoot @private = fn Hresult(void* self, void* visual);
alias ComRelease @private = fn uint(void* self);
alias DCompositionCreateDevice2Fn @private = fn Hresult(void* rendering_device, Guid* iid, void** device);

struct Guid @private
{
	uint data1;
	ushort data2;
	ushort data3;
	char[8] data4;
}

<* `__uuidof(IDCompositionDevice)` = {C37EA93A-E7AA-450D-B16F-9746CB0407F3}. *>
const Guid IID_IDCOMPOSITION_DEVICE @private = { 0xC37EA93A, 0xE7AA, 0x450D, { 0xB1, 0x6F, 0x97, 0x46, 0xCB, 0x04, 0x07, 0xF3 } };
const uint LOAD_LIBRARY_SEARCH_SYSTEM32 @private = 0x800;

// vtable slots (IUnknown: 0 QueryInterface, 1 AddRef, 2 Release)
const VT_RELEASE @private = 2;
const VT_DEVICE_COMMIT @private = 3;                 // IDCompositionDevice::Commit
const VT_DEVICE_CREATE_TARGET_FOR_HWND @private = 6; // IDCompositionDevice::CreateTargetForHwnd
const VT_DEVICE_CREATE_VISUAL @private = 7;          // IDCompositionDevice::CreateVisual
const VT_TARGET_SET_ROOT @private = 3;               // IDCompositionTarget::SetRoot

extern fn void* load_library_ex_w(Char16* name, void* file, uint flags) @cname("LoadLibraryExW") @private;
extern fn void* get_proc_address(void* library, ZString name) @cname("GetProcAddress") @private;

Hresult g_last_hresult @local;
DCompositionCreateDevice2Fn g_create_device @local;

<* The HRESULT of the last DirectComposition call that failed (0 if none did). *>
fn int last_hresult() => g_last_hresult;

<* The function in slot `slot` of the vtable of the COM object `obj`. *>
macro void* @vtable(void* obj, int slot) @private => (*(void***)obj)[slot];

<* Remember a failed HRESULT. *>
fn bool failed(Hresult hr) @private
{
	if (hr >= 0) return false;
	g_last_hresult = hr;
	return true;
}

<*
 Creates a DirectComposition device (Rust: `create_device`). Like wgpu, this loads `dcomp.dll` at run time, so that
 apps that never present above child windows don't depend on it.
 @return? egui_wgpu::DIRECT_COMPOSITION
*>
fn void*? create_device() @private
{
	if (!g_create_device)
	{
		Char16[*] name = { 'd', 'c', 'o', 'm', 'p', '.', 'd', 'l', 'l', 0 };
		void* dcomp = load_library_ex_w(&name, null, LOAD_LIBRARY_SEARCH_SYSTEM32);
		if (!dcomp) return egui_wgpu::DIRECT_COMPOSITION~;
		// The library is never freed, so the function stays valid.
		g_create_device = (DCompositionCreateDevice2Fn)get_proc_address(dcomp, "DCompositionCreateDevice2");
		if (!g_create_device) return egui_wgpu::DIRECT_COMPOSITION~;
	}
	// With a null rendering device, the function creates a device that hosts swap chains.
	void* device;
	if (failed(g_create_device(null, &IID_IDCOMPOSITION_DEVICE, &device))) return egui_wgpu::DIRECT_COMPOSITION~;
	return device;
}

<*
 The DirectComposition half of `create_surface` (C3 addition): a new device, a topmost target for the window's HWND
 and a visual that is the target's root. Presenting into the visual needs a swap chain set as its content.
 @return? egui_wgpu::HANDLE_ERROR, egui_wgpu::NOT_WIN32, egui_wgpu::DIRECT_COMPOSITION
*>
fn TopmostVisual? new(NativeWindowHandle window)
{
	if (!window.is_valid()) return egui_wgpu::HANDLE_ERROR~;
	if (window.kind != WIN32) return egui_wgpu::NOT_WIN32~;
	TopmostVisual v;
	v.device = create_device()!;
	defer catch v.destroy();
	ComCreateTargetForHwnd create_target = (ComCreateTargetForHwnd)@vtable(v.device, VT_DEVICE_CREATE_TARGET_FOR_HWND);
	if (failed(create_target(v.device, (void*)(uptr)window.window, 1, &v.target))) return egui_wgpu::DIRECT_COMPOSITION~;
	ComCreateVisual create_visual = (ComCreateVisual)@vtable(v.device, VT_DEVICE_CREATE_VISUAL);
	if (failed(create_visual(v.device, &v.visual))) return egui_wgpu::DIRECT_COMPOSITION~;
	ComSetRoot set_root = (ComSetRoot)@vtable(v.target, VT_TARGET_SET_ROOT);
	if (failed(set_root(v.target, v.visual))) return egui_wgpu::DIRECT_COMPOSITION~;
	return v;
}

<*
 Shows the swap chain that wgpu sets as the content of the visual when it configures the surface (Rust:
 `TopmostVisual::commit`).
 @return? egui_wgpu::DIRECT_COMPOSITION : "no visual, or IDCompositionDevice::Commit failed"
*>
fn void? TopmostVisual.commit(&self)
{
	if (!self.device) return egui_wgpu::DIRECT_COMPOSITION~;
	ComFn0 commit = (ComFn0)@vtable(self.device, VT_DEVICE_COMMIT);
	if (failed(commit(self.device))) return egui_wgpu::DIRECT_COMPOSITION~;
}

<* Releases the visual, the target and the device (Rust: `Drop`). *>
fn void TopmostVisual.destroy(&self)
{
	foreach (obj : (void*[3]){ self.visual, self.target, self.device })
	{
		if (obj) ((ComRelease)@vtable(obj, VT_RELEASE))(obj);
	}
	*self = {};
}

module egui_wgpu::topmost_visual @feat(EGUI_WGPU) @feat(!WIN32);
import egui_wgpu, raw_window_handle;

<* The HRESULT of the last DirectComposition call that failed (always 0: not on Windows). *>
fn int last_hresult() => 0;

<*
 DirectComposition exists on Windows only.
 @return? egui_wgpu::HANDLE_ERROR, egui_wgpu::NOT_WIN32
*>
fn TopmostVisual? new(NativeWindowHandle window)
{
	if (!window.is_valid()) return egui_wgpu::HANDLE_ERROR~;
	return egui_wgpu::NOT_WIN32~;
}

module egui_wgpu @feat(EGUI_WGPU) @feat(!WIN32);

<*
 Shows the content of the visual (Rust: `TopmostVisual::commit`). There is no visual outside Windows.
 @return? DIRECT_COMPOSITION
*>
fn void? TopmostVisual.commit(&self) => DIRECT_COMPOSITION~;

<* Releases the visual (nothing to do outside Windows). *>
fn void TopmostVisual.destroy(&self) => *self = {};
