<*
 egui_win32 clipboard: UTF-8 text in and out of the Windows clipboard (CF_UNICODETEXT).
*>
module egui_win32 @feat(WIN32);
import egui_win32::ffi, std::core::string;

<* The system clipboard could not be opened or holds no text. *>
excuse CLIPBOARD_UNAVAILABLE;

<*
 Read the clipboard as UTF-8, allocated with `allocator`. Empty string if it holds no text.
 @return? CLIPBOARD_UNAVAILABLE : "if another application holds the clipboard"
 @return? string::INVALID_UTF16 : "if the clipboard text is not valid UTF-16"
*>
fn String? get_clipboard_text(Allocator allocator, ffi::Hwnd owner = null)
{
	if (!ffi::open_clipboard(owner)) return CLIPBOARD_UNAVAILABLE~;
	defer ffi::close_clipboard();
	ffi::Handle h = ffi::get_clipboard_data(ffi::CF_UNICODETEXT);
	if (!h) return "".copy(allocator);
	Char16* w = ffi::global_lock(h);
	if (!w) return "".copy(allocator);
	defer ffi::global_unlock(h);
	// The block may be larger than the string: stop at the terminator.
	usz max_units = ffi::global_size(h) / Char16::size;
	usz len = 0;
	while (len < max_units && w[len]) len++;
	return string::from_utf16(allocator, w[:len]);
}

<*
 Put UTF-8 `text` on the clipboard.
 @return? CLIPBOARD_UNAVAILABLE : "if the clipboard cannot be opened or the memory block not be allocated"
 @return? string::INVALID_UTF8 : "if `text` is not valid UTF-8"
*>
fn void? set_clipboard_text(ffi::Hwnd owner, String text)
{
	@pool()
	{
		Char16[] w = text.to_temp_utf16()!;
		ffi::Handle h = ffi::global_alloc(ffi::GMEM_MOVEABLE, (w.len + 1) * Char16::size);
		if (!h) return CLIPBOARD_UNAVAILABLE~;
		// On success the system owns `h`; free it only when we fail.
		defer catch ffi::global_free(h);
		Char16* dst = ffi::global_lock(h);
		if (!dst) return CLIPBOARD_UNAVAILABLE~;
		dst[:w.len] = w[..];
		dst[w.len] = 0;
		ffi::global_unlock(h);

		if (!ffi::open_clipboard(owner)) return CLIPBOARD_UNAVAILABLE~;
		defer ffi::close_clipboard();
		ffi::empty_clipboard();
		if (!ffi::set_clipboard_data(ffi::CF_UNICODETEXT, h)) return CLIPBOARD_UNAVAILABLE~;
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// egui_winit::ClipboardBackend (Rust: arboard's Windows clipboard)

module egui_win32 @feat(WIN32);
import egui_winit, egui_win32::ffi, std::core::string;

<*
 The clipboard text. Rust: `arboard::Clipboard::get_text`.
 @return? egui_winit::CONTENT_NOT_AVAILABLE : "the clipboard holds no text"
 @return? egui_winit::CLIPBOARD_OCCUPIED : "another application holds the clipboard"
 @return? egui_winit::CONVERSION_FAILURE : "the text is not valid UTF-16"
*>
fn String? Window.get_text(&self, Allocator allocator) @dynamic
{
	if (!ffi::is_clipboard_format_available(ffi::CF_UNICODETEXT)) return egui_winit::CONTENT_NOT_AVAILABLE~;
	String? text = get_clipboard_text(allocator, self.handle);
	if (catch err = text)
	{
		return err == CLIPBOARD_UNAVAILABLE ? egui_winit::CLIPBOARD_OCCUPIED~ : egui_winit::CONVERSION_FAILURE~;
	}
	return text;
}

<*
 Put text on the clipboard. Rust: `arboard::Clipboard::set_text`.
 @return? egui_winit::CLIPBOARD_OCCUPIED, egui_winit::CONVERSION_FAILURE
*>
fn void? Window.set_text(&self, String text) @dynamic
{
	if (catch err = set_clipboard_text(self.handle, text))
	{
		return err == CLIPBOARD_UNAVAILABLE ? egui_winit::CLIPBOARD_OCCUPIED~ : egui_winit::CONVERSION_FAILURE~;
	}
}

<*
 The clipboard image (CF_DIBV5 or CF_DIB: Windows converts other bitmaps to these). Rust: `arboard::Clipboard::get_image`.
 @return? egui_winit::CONTENT_NOT_AVAILABLE, egui_winit::CLIPBOARD_OCCUPIED, egui_winit::CONVERSION_FAILURE
*>
fn ClipboardImage? Window.get_image(&self, Allocator allocator) @dynamic
{
	uint format = ffi::is_clipboard_format_available(ffi::CF_DIBV5) ? ffi::CF_DIBV5 : ffi::CF_DIB;
	if (!ffi::is_clipboard_format_available(format)) return egui_winit::CONTENT_NOT_AVAILABLE~;
	if (!ffi::open_clipboard(self.handle)) return egui_winit::CLIPBOARD_OCCUPIED~;
	defer ffi::close_clipboard();
	ffi::Handle h = ffi::get_clipboard_data(format);
	if (!h) return egui_winit::CONTENT_NOT_AVAILABLE~;
	char* bytes = ffi::global_lock(h);
	if (!bytes) return egui_winit::CONTENT_NOT_AVAILABLE~;
	defer ffi::global_unlock(h);
	return egui_winit::image_data_from_dib(allocator, bytes[:ffi::global_size(h)]);
}

<*
 Put an image on the clipboard as CF_DIBV5 with alpha (Windows offers CF_DIB and CF_BITMAP from it).
 Rust: `arboard::Clipboard::set_image`.
 @return? egui_winit::CLIPBOARD_OCCUPIED : "the clipboard cannot be opened or the memory not be allocated"
*>
fn void? Window.set_image(&self, ClipboardImage image) @dynamic
{
	@pool()
	{
		char[] dib = egui_winit::dib_from_image_data(tmem, image);
		ffi::Handle h = ffi::global_alloc(ffi::GMEM_MOVEABLE, dib.len);
		if (!h) return egui_winit::CLIPBOARD_OCCUPIED~;
		// On success the system owns `h`; free it only when we fail.
		defer catch ffi::global_free(h);
		char* dst = ffi::global_lock(h);
		if (!dst) return egui_winit::CLIPBOARD_OCCUPIED~;
		dst[:dib.len] = dib[..];
		ffi::global_unlock(h);
		if (!ffi::open_clipboard(self.handle)) return egui_winit::CLIPBOARD_OCCUPIED~;
		defer ffi::close_clipboard();
		ffi::empty_clipboard();
		if (!ffi::set_clipboard_data(ffi::CF_DIBV5, h)) return egui_winit::CLIPBOARD_OCCUPIED~;
	};
}
