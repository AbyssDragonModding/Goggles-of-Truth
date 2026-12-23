<*
 accesskit_windows utilities (Rust: util.rs): COM error codes as faults, VARIANT and SAFEARRAY helpers, wide strings,
 the queued UIA events, and the window helpers (client origin, title) the providers use.

 C3: Rust's thread-local `StringBuffer` pool of UTF-16 scratch buffers is not ported; strings are built in `tmem`
 inside an `@pool()` (thread-local too) and copied into a BSTR, which COM owns from then on.
*>
module accesskit_windows @feat(WIN32);
import accesskit, accesskit_consumer, accesskit_windows::ffi, std::core::string, std::collections::list;


// ---------------------------------------------------------------------------------------------------------------------
// Errors (Rust: `windows::core::Error` with these HRESULTs)

<* Rust: `element_not_available()` (UIA_E_ELEMENTNOTAVAILABLE): the node is gone, or the adapter is. *>
excuse ELEMENT_NOT_AVAILABLE;
<* Rust: `element_not_enabled()` (UIA_E_ELEMENTNOTENABLED): the node is disabled, or the tree is a placeholder. *>
excuse ELEMENT_NOT_ENABLED;
<* Rust: `invalid_operation()` (UIA_E_INVALIDOPERATION). *>
excuse INVALID_OPERATION;
<* Rust: `not_supported()` (UIA_E_NOTSUPPORTED). *>
excuse NOT_SUPPORTED;
<* Rust: `not_implemented()` (E_NOTIMPL). *>
excuse NOT_IMPLEMENTED;
<* Rust: `invalid_arg()` (E_INVALIDARG). *>
excuse INVALID_ARG;
<* Rust: `E_FAIL`. *>
excuse FAILED;
<* An adapter method had nothing to do (Rust: `None`), e.g. `Adapter.update_if_active` while inactive. *>
excuse NOT_ACTIVE;
<* `Adapter.handle_wm_getobject`: the message is not for UI Automation; pass it to DefWindowProc (Rust: `None`). *>
excuse NOT_HANDLED;
<* `subclassing_adapter::new`: the window already has a subclassing adapter (Rust panics). *>
excuse ALREADY_INSTANTIATED;
<* `subclassing_adapter::new`: the window is already visible (Rust panics). *>
excuse WINDOW_VISIBLE;
<* A Win32 call failed (Rust: `win32_error()` panics). *>
excuse WIN32_ERROR;

<* The HRESULT a COM method returns for `f` (Rust: `Error::code`). *>
fn int hresult(fault f)
{
	switch (f)
	{
		case ELEMENT_NOT_AVAILABLE: return ffi::UIA_E_ELEMENTNOTAVAILABLE;
		case ELEMENT_NOT_ENABLED: return ffi::UIA_E_ELEMENTNOTENABLED;
		case INVALID_OPERATION: return ffi::UIA_E_INVALIDOPERATION;
		case NOT_SUPPORTED: return ffi::UIA_E_NOTSUPPORTED;
		case NOT_IMPLEMENTED: return ffi::E_NOTIMPL;
		case INVALID_ARG: return ffi::E_INVALIDARG;
		default: return ffi::E_FAIL;
	}
}

<* S_OK, or the HRESULT of the fault of `#call` (a `void?` expression). Rust: `Result<()>` at the COM boundary. *>
macro int @com(#call)
{
	int result = ffi::S_OK;
	@with_temp()
	{
		if (catch f = #call) result = hresult(f);
	};
	return result;
}

<*
 Run the body with a temp allocator. UIA calls the providers on its own threads, which have none (only the main
 thread gets one implicitly): there a temporary one is made for the call (Rust has no such concern).
*>
macro @with_temp(;@body)
{
	if (allocators::top_temp)
	{
		@body();
	}
	else
	{
		@pool_init(mem, 64 * 1024)
		{
			@body();
		};
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Wide strings and BSTRs

<* A BSTR copy of `s` (UTF-8 to UTF-16); COM owns it (`SysFreeString`). Rust: `BSTR::from(WideString)`. *>
fn Bstr bstr_from_str(String s)
{
	@pool()
	{
		Char16[] w = s.to_utf16(tmem) ?? {};
		return ffi::sys_alloc_string_len(w.ptr, (uint)w.len);
	};
}

<* The text of a BSTR (or of a null-terminated wide string with `len`), as UTF-8 in `allocator`. *>
fn String string_from_wide(Char16* w, usz len, Allocator allocator = tmem)
{
	if (!w || !len) return "";
	return string::from_utf16(allocator, w[:len]) ?? "";
}

<* The text of a BSTR as UTF-8 in `allocator` (the BSTR is not freed). *>
fn String string_from_bstr(Bstr b, Allocator allocator = tmem) => b ? string_from_wide(b, ffi::sys_string_len(b), allocator) : "";

<* Length of a null-terminated wide string. *>
fn usz wide_len(Char16* w)
{
	if (!w) return 0;
	usz n = 0;
	while (w[n]) n++;
	return n;
}

// ---------------------------------------------------------------------------------------------------------------------
// VARIANT (Rust: util.rs `Variant` and its `From` implementations)

<* Is this VT_EMPTY (Rust: `Variant::is_empty`)? *>
fn bool Variant.is_empty(&self) => self.vt == ffi::VT_EMPTY;

<* Release what the variant owns and make it empty (`VariantClear`). *>
fn void Variant.clear(&self)
{
	if (self.vt != ffi::VT_EMPTY) ffi::variant_clear(self);
	*self = {};
}

<*
 Same type and value? BSTRs compare by text, interfaces and arrays by identity. Rust: the `PartialEq` of the typed
 values the adapter compares before raising a property-changed event.
*>
fn bool Variant.eq(&self, Variant* other)
{
	if (self.vt != other.vt) return false;
	switch (self.vt)
	{
		case ffi::VT_EMPTY: return true;
		case ffi::VT_I4: return self.l_val == other.l_val;
		case ffi::VT_R8: return self.dbl_val == other.dbl_val;
		case ffi::VT_BOOL: return (self.bool_val != 0) == (other.bool_val != 0);
		case ffi::VT_BSTR:
			uint a = self.bstr_val ? ffi::sys_string_len(self.bstr_val) : 0;
			uint b = other.bstr_val ? ffi::sys_string_len(other.bstr_val) : 0;
			if (a != b) return false;
			for (uint i = 0; i < a; i++) if (self.bstr_val[i] != other.bstr_val[i]) return false;
			return true;
		default: return self.ll_val == other.ll_val;
	}
}

<* Constructors of `Variant` (Rust: `Variant::empty` and the `From` implementations). *>
module accesskit_windows::variant @feat(WIN32);
import accesskit_windows, accesskit_windows::ffi;

<* VT_EMPTY (Rust: `Variant::empty`, and `None`). *>
fn Variant empty() => {};
<* VT_BOOL *>
fn Variant from_bool(bool value) => { .vt = ffi::VT_BOOL, .bool_val = value ? ffi::VARIANT_TRUE : ffi::VARIANT_FALSE };
<* VT_I4 (also every UIA enum: control type, toggle state, ...). *>
fn Variant from_i32(int value) => { .vt = ffi::VT_I4, .l_val = value };
<* VT_R8 *>
fn Variant from_f64(double value) => { .vt = ffi::VT_R8, .dbl_val = value };
<* VT_BSTR with a copy of `value`. *>
fn Variant from_str(String value) => { .vt = ffi::VT_BSTR, .bstr_val = accesskit_windows::bstr_from_str(value) };
<* VT_BSTR taking over `value`. *>
fn Variant from_bstr(Bstr value) => { .vt = ffi::VT_BSTR, .bstr_val = value };
<* VT_UNKNOWN holding a new reference to `value`. *>
fn Variant from_unknown(ffi::IUnknown* value)
{
	value.add_ref();
	return { .vt = ffi::VT_UNKNOWN, .punk_val = value };
}
<*
 VT_ARRAY | VT_UNKNOWN of `values` (each gets a reference from the array), or VT_EMPTY for none.
 Rust: `From<Vec<IUnknown>> for Variant`.
*>
fn Variant from_unknowns(ffi::IUnknown*[] values)
{
	if (!values.len) return {};
	return { .vt = ffi::VT_ARRAY | ffi::VT_UNKNOWN, .parray = accesskit_windows::safe_array_from_com_slice(values) };
}
<* A string, or VT_EMPTY when there is none (Rust: `Option<StrWrapper>` into a `Variant`). *>
macro Variant @from_opt_str(#value)
{
	String? value = #value;
	if (try v = value) return from_str(v);
	return {};
}
<* An i32, or VT_EMPTY when there is none (Rust: `Option<i32>` into a `Variant`). *>
macro Variant @from_opt_i32(#value)
{
	int? value = #value;
	if (try v = value) return from_i32(v);
	return {};
}

module accesskit_windows @feat(WIN32);
import accesskit, accesskit_consumer, accesskit_windows::ffi, std::core::string, std::collections::list;

// ---------------------------------------------------------------------------------------------------------------------
// SAFEARRAY (Rust: `safe_array_from_*_slice`)

<* A SAFEARRAY of VT_I4. Rust: `safe_array_from_i32_slice`. *>
fn ffi::SafeArray* safe_array_from_i32_slice(int[] slice)
{
	ffi::SafeArray* sa = ffi::safe_array_create_vector(ffi::VT_I4, 0, (uint)slice.len);
	if (!sa) abort("SAFEARRAY allocation failed");
	foreach (int i, &item : slice) ffi::safe_array_put_element(sa, &i, item);
	return sa;
}

<* A SAFEARRAY of VT_R8. Rust: `safe_array_from_f64_slice`. *>
fn ffi::SafeArray* safe_array_from_f64_slice(double[] slice)
{
	ffi::SafeArray* sa = ffi::safe_array_create_vector(ffi::VT_R8, 0, (uint)slice.len);
	if (!sa) abort("SAFEARRAY allocation failed");
	foreach (int i, &item : slice) ffi::safe_array_put_element(sa, &i, item);
	return sa;
}

<* A SAFEARRAY of VT_UNKNOWN; each element gets a reference from the array. Rust: `safe_array_from_com_slice`. *>
fn ffi::SafeArray* safe_array_from_com_slice(ffi::IUnknown*[] slice)
{
	ffi::SafeArray* sa = ffi::safe_array_create_vector(ffi::VT_UNKNOWN, 0, (uint)slice.len);
	if (!sa) abort("SAFEARRAY allocation failed");
	foreach (int i, item : slice) ffi::safe_array_put_element(sa, &i, item);
	return sa;
}

// ---------------------------------------------------------------------------------------------------------------------
// Queued events (Rust: `QueuedEvent`)

<* The kind of a `QueuedEvent`. *>
enum QueuedEventKind : char
{
	<* `UiaRaiseAutomationEvent(element, event_id)`. *>
	SIMPLE,
	<* `UiaRaiseAutomationPropertyChangedEvent(element, property_id, old_value, new_value)`. *>
	PROPERTY_CHANGED,
}

<*
 A UIA event to raise once no lock is held. Rust: `util::QueuedEvent`. Owns a reference to `element` and the
 variants; released by `free` (or by `QueuedEvents.raise`).
*>
struct QueuedEvent
{
	QueuedEventKind kind;
	<* The IRawElementProviderSimple of the element (a `PlatformNode`). *>
	PlatformNode* element;
	<* SIMPLE: the event id (UIA_*_EVENT_ID); PROPERTY_CHANGED: the property id (UIA_*_PROPERTY_ID). *>
	int id;
	Variant old_value;
	Variant new_value;
}

<* Release the element and the values. *>
fn void QueuedEvent.free(&self)
{
	if (self.element) self.element.release();
	self.old_value.clear();
	self.new_value.clear();
	self.element = null;
}

<* Raise the event with UIA (synchronously; the window may get WM_GETOBJECT meanwhile). *>
fn void QueuedEvent.raise(&self)
{
	switch (self.kind)
	{
		case SIMPLE:
			ffi::uia_raise_automation_event(self.element.as_simple(), self.id);
		case PROPERTY_CHANGED:
			ffi::uia_raise_automation_property_changed_event(self.element.as_simple(), self.id, self.old_value, self.new_value);
	}
}

<* A SIMPLE event for `element` (takes a new reference). *>
fn QueuedEvent simple_event(PlatformNode* element, int event_id)
{
	element.add_ref();
	return { .kind = SIMPLE, .element = element, .id = event_id };
}

<* A PROPERTY_CHANGED event for `element` (takes a new reference and the two values). *>
fn QueuedEvent property_changed_event(PlatformNode* element, int property_id, Variant old_value, Variant new_value)
{
	element.add_ref();
	return { .kind = PROPERTY_CHANGED, .element = element, .id = property_id, .old_value = old_value, .new_value = new_value };
}

// ---------------------------------------------------------------------------------------------------------------------
// Window helpers

<*
 The screen position of the window's client area, in physical pixels. Rust: `client_top_left` (which panics if
 ClientToScreen fails, i.e. the window is gone; here the origin is returned then).
*>
fn accesskit::Point client_top_left(Hwnd hwnd)
{
	ffi::Point result;
	ffi::client_to_screen(hwnd, &result);
	return { (double)result.x, (double)result.y };
}

<*
 The window title as a BSTR (null if it has none). Rust: `window_title`.

 The following is an old hack to get the window caption without ever sending messages to the window itself, even if
 the window is in the same process but possibly a separate thread. This prevents possible hangs and sluggishness. This
 hack has been proven to work over nearly 20 years on every version of Windows back to XP.
*>
fn Bstr window_title(Hwnd hwnd)
{
	iptr len = ffi::def_window_proc_w(hwnd, ffi::WM_GETTEXTLENGTH, 0, 0);
	if (len <= 0) return null;
	sz capacity = (sz)len + 1; // make room for the null
	@pool()
	{
		Char16[] buffer = mem::temp_array(Char16, capacity);
		iptr got = ffi::def_window_proc_w(hwnd, ffi::WM_GETTEXT, (uptr)capacity, (iptr)buffer.ptr);
		if (got <= 0) return null;
		return ffi::sys_alloc_string_len(buffer.ptr, (uint)got);
	};
}

<*
 The toolkit name and version ("egui 0.33"): a single allocation from `allocator` that the caller frees with
 `text.free(allocator)`. Rust: `toolkit_description`.
*>
fn String toolkit_description(accesskit_consumer::TreeState* state, Allocator allocator = tmem)
{
	DString result;
	result.init(tmem);
	result.append(state.toolkit_name());
	if (try version = state.toolkit_version())
	{
		result.append(' ');
		result.append(version);
	}
	return result.str_view().copy(allocator);
}

<* An LCID for an IETF language tag, or VT_EMPTY if Windows does not know it. Rust: `From<LocaleName> for Variant`. *>
fn Variant locale_name_variant(String name)
{
	@pool()
	{
		Char16* w = name.to_temp_wstring() ?? null;
		if (!w) return {};
		uint lcid = ffi::locale_name_to_lcid(w, ffi::LOCALE_ALLOW_NEUTRAL_NAMES);
		if (!lcid) return {};
		return variant::from_i32((int)lcid);
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// ARIA properties (Rust: `AriaProperties`)

<* Writes `name=value;name=value` (UIA's AriaProperties format). Rust: `util::AriaProperties`. *>
struct AriaProperties
{
	DString* inner;
	bool need_separator;
}

<* Rust: `AriaProperties::write_property`. *>
fn void AriaProperties.write_property(&self, String name, String value)
{
	if (self.need_separator) self.inner.append(';');
	self.inner.append(name);
	self.inner.append('=');
	self.inner.append(value);
	self.need_separator = true;
}

<* Rust: `AriaProperties::write_bool_property`. *>
fn void AriaProperties.write_bool_property(&self, String name, bool value) => self.write_property(name, value ? "true" : "false");

<* Rust: `AriaProperties::write_usize_property`. *>
fn void AriaProperties.write_usize_property(&self, String name, usz value)
{
	@pool()
	{
		self.write_property(name, string::tformat("%d", value));
	};
}

<* Rust: `AriaProperties::has_properties`. *>
fn bool AriaProperties.has_properties(&self) => self.need_separator;
