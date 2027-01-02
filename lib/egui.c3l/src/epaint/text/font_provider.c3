<*
 epaint::text::font_provider (Rust: `epaint/src/text/font_provider.rs`): FontProvider and FallbackRequest.
*>
module epaint;
import emath, ecolor, std::collections::list;

<* Input to a `FontProvider` (Rust: `FallbackRequest`). *>
struct FallbackRequest
{
	<* A grapheme cluster that no installed font can render. The returned font must have a glyph for its first character. *>
	String cluster;
	<* The requested font family. *>
	FontFamily family;
}

<* `FontProvider.font_for`: the provider has no font for the request (Rust returns `None`). *>
excuse NO_FONT;

<*
 A source of fonts (Rust: trait `FontProvider`).

 Fonts come from two kinds of providers, and egui treats them the same once they are installed:
 shaped and kerned like any other font.

 * Configured fonts are known up front, and form the head of every family's fallback chain.
   `FontDefinitions` is itself such a provider, and is always the first one asked.
 * Discovered fonts are found on demand for a character no installed font has, e.g. among the system fonts.
   They are appended to the family's fallback chain.

 A provider can do either or both. Providers are asked in order, and the first answer wins.
 Install with `Fonts.with_font_providers`. A plain function is a discovering provider via `FnFontProvider`.
 Returned `FontInsert`s own their memory (see `FontInsert.allocator`, null meaning the heap); `Fonts` takes them
 over and frees them with `FontInsert.free`.
 No platform font discovery is built into this port (Rust's eframe `system_fonts` feature is not ported).
*>
interface FontProvider
{
	<*
	 Append the fonts to install for `family` up front, in priority order, to `out` (Rust returns a `Vec`).
	 Called once per family (again after the providers change).
	*>
	fn void fonts_for_family(FontFamily family, List{FontInsert}* out) @optional;
	<*
	 Find a font with a glyph for the first character of `request.cluster`, after every installed font of the family
	 missed. Called at most once per (family, character), also when returning `NO_FONT`.
	 The font is appended to the fallback chain of `request.family` and of the families in `FontInsert.families`.
	 The `FontPriority` is ignored: discovered fonts always come after the configured ones.
	*>
	fn FontInsert? font_for(FallbackRequest* request) @optional;
}

<* The function of a `FnFontProvider` (Rust: `Fn(&FallbackRequest) -> Option<FontInsert>`). Return `NO_FONT~` for none. *>
alias FontForFn = fn FontInsert? (FallbackRequest* request, void* user);

<* A discovering `FontProvider` from a function (Rust: the blanket `impl<F: Fn(..)> FontProvider for F`). *>
struct FnFontProvider (FontProvider)
{
	<* The function. *>
	FontForFn f;
	<* Passed to `f`. *>
	void* user;
}

<* Calls the function. *>
fn FontInsert? FnFontProvider.font_for(&self, FallbackRequest* request) @dynamic => self.f(request, self.user);
