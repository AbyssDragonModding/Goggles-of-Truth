<*
 egui_cocoa clipboard and shell helpers: UTF-8 text and images (public.png, or any image AppKit can read, converted
 to PNG) in and out of the general NSPasteboard, and opening URLs with NSWorkspace.
*>
module egui_cocoa @feat(MACOS);
import egui_cocoa::objc, egui_winit, egui_extras::png, std::io;

<* NSBitmapImageFileTypePNG *>
const NSUInteger BITMAP_FILE_TYPE_PNG = 4;

<* The pasteboard holds no text. *>
excuse CLIPBOARD_UNAVAILABLE;

<* NSPasteboardTypeString ("public.utf8-plain-text"). *>
fn ObjcId pasteboard_string_type() @local
{
	if (objc::g_rt.pasteboard_type_string) return objc::g_rt.pasteboard_type_string;
	return objc::ns_string("public.utf8-plain-text");
}

<*
 Read the clipboard as UTF-8, allocated with `allocator`. Empty string if it holds no text.
 @return? CLIPBOARD_UNAVAILABLE : "if Cocoa could not be loaded"
*>
fn String? get_clipboard_text(Allocator allocator)
{
	if (catch objc::load()) return CLIPBOARD_UNAVAILABLE~;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcId pb = objc::msg(MsgId, objc::@class("NSPasteboard"), "generalPasteboard");
	if (!pb) return CLIPBOARD_UNAVAILABLE~;
	ObjcId str = objc::msg(MsgIdId, pb, "stringForType:", pasteboard_string_type());
	if (!str) return "".copy(allocator); // no text on the pasteboard
	return objc::string_from_ns(allocator, str);
}

<*
 Put UTF-8 `text` on the clipboard.
 @return? CLIPBOARD_UNAVAILABLE : "if Cocoa could not be loaded or the pasteboard refused the text"
*>
fn void? set_clipboard_text(String text)
{
	if (catch objc::load()) return CLIPBOARD_UNAVAILABLE~;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcId pb = objc::msg(MsgId, objc::@class("NSPasteboard"), "generalPasteboard");
	if (!pb) return CLIPBOARD_UNAVAILABLE~;
	objc::msg(MsgLong, pb, "clearContents");
	if (!objc::msg(MsgBoolIdId, pb, "setString:forType:", objc::ns_string(text), pasteboard_string_type())) return CLIPBOARD_UNAVAILABLE~;
}

<* Open a URL (or, if it does not parse as one, a file path) with the user's default handler. *>
fn void open_url(String url)
{
	if (catch err = objc::load())
	{
		io::eprintfn("egui_cocoa: cannot open %s: %s", url, err);
		return;
	}
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcId str = objc::ns_string(url);
	ObjcClass ns_url = objc::@class("NSURL");
	ObjcId u = objc::msg(MsgIdId, ns_url, "URLWithString:", str);
	// A plain path ("/Users/me/file.txt") parses as a scheme-less URL: open it as a file.
	if (!u || !objc::msg(MsgId, u, "scheme")) u = objc::msg(MsgIdId, ns_url, "fileURLWithPath:", str);
	if (!u) return;
	ObjcId workspace = objc::msg(MsgId, objc::@class("NSWorkspace"), "sharedWorkspace");
	objc::msg(MsgBoolId, workspace, "openURL:", u);
}

<* The pasteboard text (egui_winit::ClipboardBackend). @return? egui_winit::CONTENT_NOT_AVAILABLE *>
fn String? Window.get_text(&self, Allocator allocator) @dynamic
{
	String? text = get_clipboard_text(allocator);
	if (catch text) return egui_winit::CONTENT_NOT_AVAILABLE~;
	if (!text.len)
	{
		text.free(allocator);
		return egui_winit::CONTENT_NOT_AVAILABLE~;
	}
	return text;
}

<* Put text on the pasteboard (egui_winit::ClipboardBackend). @return? egui_winit::UNKNOWN_CLIPBOARD_ERROR *>
fn void? Window.set_text(&self, String text) @dynamic
{
	if (catch set_clipboard_text(text)) return egui_winit::UNKNOWN_CLIPBOARD_ERROR~;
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

<*
 The image on the pasteboard (egui_winit::ClipboardBackend; arboard's `get_image`): public.png, else TIFF or any
 other image type NSBitmapImageRep reads, converted to PNG first.
 @return? egui_winit::CONTENT_NOT_AVAILABLE : "no image"
 @return? egui_winit::CONVERSION_FAILURE : "it could not be decoded"
*>
fn ClipboardImage? Window.get_image(&self, Allocator allocator) @dynamic
{
	if (catch objc::load()) return egui_winit::CONTENT_NOT_AVAILABLE~;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcId pb = objc::msg(MsgId, objc::@class("NSPasteboard"), "generalPasteboard");
	if (!pb) return egui_winit::CONTENT_NOT_AVAILABLE~;
	ObjcId data = objc::msg(MsgIdId, pb, "dataForType:", objc::ns_string("public.png"));
	if (!data)
	{
		ObjcId tiff = objc::msg(MsgIdId, pb, "dataForType:", objc::ns_string("public.tiff"));
		if (!tiff) return egui_winit::CONTENT_NOT_AVAILABLE~;
		ObjcId rep = objc::msg(MsgIdId, objc::@class("NSBitmapImageRep"), "imageRepWithData:", tiff);
		if (!rep) return egui_winit::CONVERSION_FAILURE~;
		ObjcId props = objc::msg(MsgId, objc::@class("NSDictionary"), "dictionary");
		data = objc::msg(MsgIdULongId, rep, "representationUsingType:properties:", BITMAP_FILE_TYPE_PNG, props);
		if (!data) return egui_winit::CONVERSION_FAILURE~;
	}
	char* bytes = objc::msg(MsgPtr, data, "bytes");
	NSUInteger len = objc::msg(MsgULong, data, "length");
	if (!bytes || !len) return egui_winit::CONTENT_NOT_AVAILABLE~;
	return image_data_from_png(allocator, bytes[:(sz)len]);
}

<*
 Put an image on the pasteboard as public.png (egui_winit::ClipboardBackend; arboard's `set_image`).
 @return? egui_winit::CONVERSION_FAILURE : "the image could not be encoded"
 @return? egui_winit::CLIPBOARD_OCCUPIED : "the pasteboard refused it"
*>
fn void? Window.set_image(&self, ClipboardImage image) @dynamic
{
	@pool()
	{
		char[] png = egui_winit::png_from_image_data(tmem, image)!;
		if (catch objc::load()) return egui_winit::CLIPBOARD_OCCUPIED~;
		void* pool = objc::pool_push();
		defer objc::pool_pop(pool);
		ObjcId pb = objc::msg(MsgId, objc::@class("NSPasteboard"), "generalPasteboard");
		if (!pb) return egui_winit::CLIPBOARD_OCCUPIED~;
		ObjcId data = objc::msg(MsgIdPtrULong, objc::@class("NSData"), "dataWithBytes:length:", (void*)png.ptr, (NSUInteger)png.len);
		if (!data) return egui_winit::CLIPBOARD_OCCUPIED~;
		objc::msg(MsgLong, pb, "clearContents");
		if (!objc::msg(MsgBoolIdId, pb, "setData:forType:", data, objc::ns_string("public.png"))) return egui_winit::CLIPBOARD_OCCUPIED~;
	};
}
