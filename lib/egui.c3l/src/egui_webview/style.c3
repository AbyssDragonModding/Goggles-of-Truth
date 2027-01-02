<*
 How a page looks when it sets no style of its own (style.rs): `PageStyle`, the CSS made from egui's style, and the
 script that puts a style sheet into the page.
*>
module egui_webview;
import egui, ecolor, epaint, std::io, std::core::string, std::collections::list, std::sort;

<* The variants of `PageStyle`. *>
enum PageStyleKind : char
{
	<* The engine's defaults. The background follows egui's theme. Rust: `PageStyle::EngineDefault` (the default). *>
	ENGINE_DEFAULT,
	<*
	 egui's global style: background, text, link and selection colors, plus the font families and sizes of
	 `TextStyle.BODY` and `TextStyle.MONOSPACE`. The page follows style changes. Pages only show fonts installed on
	 the system that the engine allows, and otherwise fall back to the system default. Rust: `PageStyle::Egui`.
	*>
	EGUI,
	<*
	 The supplied CSS (`custom`). Start from `page_style::egui().css(ctx)` to extend egui's style. A custom style
	 doesn't follow later egui style changes unless you set new CSS. Rust: `PageStyle::Custom(Css)`.
	*>
	CUSTOM,
}

<*
 How a page looks when it sets no style of its own. Rust: `egui_webview::PageStyle` (an enum with data). The zero
 value is `ENGINE_DEFAULT` (Rust: `Default`). `custom` is borrowed unless the holder documents otherwise.
*>
struct PageStyle
{
	PageStyleKind kind;
	<* The CSS of `CUSTOM`. *>
	Css custom;
}

<* Rust: `PartialEq`. *>
fn bool PageStyle.eq(&self, PageStyle* other) => self.kind == other.kind && (self.kind != CUSTOM || (String)self.custom == (String)other.custom);
<* A copy owned by `allocator` (Rust: `Clone`). *>
fn PageStyle PageStyle.copy(&self, Allocator allocator) => { self.kind, self.kind == CUSTOM ? (Css)((String)self.custom).copy(allocator) : (Css)"" };
<* Release a copy made with `allocator`. *>
fn void PageStyle.free(&self, Allocator allocator)
{
	if (self.kind == CUSTOM && self.custom.ptr) alloc::free(allocator, self.custom.ptr);
	*self = {};
}
<* Rust: `Debug`. *>
fn sz? PageStyle.to_format(&self, Formatter* f) @dynamic
{
	switch (self.kind)
	{
		case ENGINE_DEFAULT: return f.print("EngineDefault");
		case EGUI: return f.print("Egui");
		case CUSTOM: return f.printf("Custom(%s)", (String)self.custom);
	}
}

<*
 The CSS of this style now (Rust: `PageStyle::css`), allocated with `allocator`.
 @return? NOT_FOUND : "ENGINE_DEFAULT has none (Rust `None`)"
*>
fn Css? PageStyle.css(&self, Context* ctx, Allocator allocator = tmem)
{
	switch (self.kind)
	{
		case ENGINE_DEFAULT: return NOT_FOUND~;
		case CUSTOM: return (Css)((String)self.custom).copy(allocator);
		case EGUI: return style_sheet(allocator, ctx.global_style(), ctx.fonts().definitions());
	}
}

module egui_webview::page_style;
import egui_webview;

<* `ENGINE_DEFAULT` (Rust: `PageStyle::EngineDefault`). *>
fn PageStyle engine_default() => { .kind = ENGINE_DEFAULT };
<* `EGUI` (Rust: `PageStyle::Egui`). *>
fn PageStyle egui() => { .kind = EGUI };
<* `CUSTOM` (Rust: `PageStyle::Custom(css)`). Borrows `css`. *>
fn PageStyle custom(Css css) => { .kind = CUSTOM, .custom = css };

module egui_webview;
import egui, emath, ecolor, epaint, std::io, std::core::string, std::collections::list, std::sort;

<* The id of the `<style>` element the style sheet goes in. *>
const String STYLE_ELEMENT_ID @private = "egui-webview-style";
<* The cascade layer of the style sheet: the first layer, so the page's own layers and styles win. *>
const String STYLE_LAYER @private = "egui-webview";

<* Append `s` as a CSS string literal (Rust: `CssString`): quotes and backslashes escaped, control characters as hex escapes. *>
fn void append_css_string(DString* out, String s)
{
	out.append_char('"');
	foreach (c : s)
	{
		if (c == '"' || c == '\\')
		{
			out.append_char('\\');
			out.append_char(c);
		}
		else if (c < 0x20 || c == 0x7f)
		{
			out.appendf("\\%x ", c);
		}
		else
		{
			out.append_char(c);
		}
	}
	out.append_char('"');
}

<*
 Append `s` as a JavaScript string literal (Rust: `JsString`): quotes and backslashes escaped, `<` and the line and
 paragraph separators U+2028 / U+2029 and control characters as `\uXXXX`, so it is safe inside a script element.
*>
fn void append_js_string(DString* out, String s)
{
	out.append_char('"');
	for (usz i = 0; i < s.len; i++)
	{
		char c = s[i];
		if (c == '"' || c == '\\')
		{
			out.append_char('\\');
			out.append_char(c);
		}
		else if (c == '<' || c < 0x20 || c == 0x7f)
		{
			out.appendf("\\u%04x", c);
		}
		else if (c == 0xE2 && i + 2 < s.len && s[i + 1] == 0x80 && (s[i + 2] == 0xA8 || s[i + 2] == 0xA9))
		{
			out.appendf("\\u%04x", s[i + 2] == 0xA8 ? 0x2028 : 0x2029);
			i += 2;
		}
		else
		{
			out.append_char(c);
		}
	}
	out.append_char('"');
}

<* The CSS color of `c` (Rust: `Color32::to_hex`). *>
fn String css_color(Color32 c) @private => c.to_hex(tmem);

<* A CSS length in px as Rust's `f32` `Display` writes it: no fraction for whole numbers. *>
fn String css_px(float size) @private
{
	if (size == (float)(long)size) return string::tformat("%d", (long)size);
	String s = string::tformat("%.4f", size);
	while (s.len && s[^1] == '0') s = s[:^1];
	return s;
}

<* Append the font stack of `names` and the generic fallback (Rust: `FontStack`). *>
fn void append_font_stack(DString* out, String[] names, String generic) @private
{
	foreach (name : names)
	{
		append_css_string(out, string::tformat("egui %s", name));
		out.append(", ");
		append_css_string(out, name);
		out.append(", ");
	}
	out.append(generic);
}

<* The font names of `family` in `fonts` (borrowed), or none. *>
fn String[] family_fonts(FontDefinitions* fonts, FontFamily family) @private
{
	if (try list = fonts.families.get(family)) return list.array_view();
	return {};
}

<*
 The style sheet of egui's style (Rust: `EguiStyleSheet`'s `Display`), allocated with `allocator`: one `@font-face`
 per font of the body and monospace families (so a page finds an installed font by its family or full name), the
 root colors and font, link and selection colors, the monospace font of code, and inherited fonts for form controls.
*>
fn Css style_sheet(Allocator allocator, egui::Style* style, FontDefinitions* fonts)
{
	@pool()
	{
		DString out;
		out.init(tmem, 1024);
		Visuals* v = &style.visuals;
		FontId body = style.text_styles[TextStyle.BODY.ordinal];
		FontId mono = style.text_styles[TextStyle.MONOSPACE.ordinal];
		bool has_body = body.size > 0;
		bool has_mono = mono.size > 0;
		String[] body_fonts = has_body ? family_fonts(fonts, body.family) : {};
		String[] mono_fonts = has_mono ? family_fonts(fonts, mono.family) : {};
		has_body = has_body && body_fonts.len > 0;
		has_mono = has_mono && mono_fonts.len > 0;

		List{String} all;
		all.init(tmem);
		if (has_body) foreach (n : body_fonts) all.push(n);
		if (has_mono) foreach (n : mono_fonts) all.push(n);
		String[] sorted = all.array_view();
		sort::quicksort(sorted, fn int(String a, String b) => a.compare_to(b));
		foreach (i, name : sorted)
		{
			if (i > 0 && sorted[i - 1] == name) continue;
			out.append("@font-face { font-family: ");
			append_css_string(&out, string::tformat("egui %s", name));
			out.append("; src: local(");
			append_css_string(&out, name);
			out.append("); }\n");
		}

		out.append(":root {\n");
		out.appendf("  color-scheme: %s;\n", v.dark_mode ? "dark" : "light");
		out.appendf("  background-color: %s;\n", css_color(v.panel_fill));
		out.appendf("  color: %s;\n", css_color(v.text_color()));
		out.appendf("  accent-color: %s;\n", css_color(v.selection.bg_fill));
		if (has_body)
		{
			out.append("  font-family: ");
			append_font_stack(&out, body_fonts, body.family.kind == MONOSPACE ? "ui-monospace, monospace" : "system-ui, sans-serif");
			out.append(";\n");
			out.appendf("  font-size: %spx;\n", css_px(body.size));
		}
		out.append("}\n");
		out.appendf("a:any-link { color: %s; }\n", css_color(v.hyperlink_color));
		out.appendf("::selection { background-color: %s; }\n", css_color(v.selection.bg_fill));
		if (has_mono)
		{
			out.append("code, kbd, pre, samp {\n  font-family: ");
			append_font_stack(&out, mono_fonts, mono.family.kind == PROPORTIONAL ? "system-ui, sans-serif" : "ui-monospace, monospace");
			out.append(";\n");
			out.appendf("  font-size: %spx;\n", css_px(mono.size));
			out.append("}\n");
		}
		out.append("button, input, select, textarea { font: inherit; }\n");
		return (Css)out.copy_str(allocator);
	};
}

<*
 The script that applies `css` to the current document (crate-private in Rust: `style::script`), allocated with
 `allocator`: it puts the sheet, in the `egui-webview` cascade layer, into a `<style id="egui-webview-style">` at the
 start of the head (waiting for the root element if there is none yet), and only touches it when the text changed.
 With `css` null (Rust `None`) the script removes the element.
*>
fn JavaScript style_script(Allocator allocator, Css* css)
{
	if (!css)
	{
		return (JavaScript)string::format(allocator,
			"(function(){var e=document.getElementById(\"%s\");if(e)e.remove();})();", STYLE_ELEMENT_ID);
	}
	@pool()
	{
		DString layered;
		layered.init(tmem);
		layered.appendf("@layer %s {\n%s\n}", STYLE_LAYER, (String)*css);
		DString out;
		out.init(tmem);
		out.append("(function(){var css=");
		append_js_string(&out, layered.str_view());
		out.appendf(";function apply(){var e=document.getElementById(\"%s\");if(!e){e=document.createElement(\"style\");e.id=\"%s\";var p=document.head||document.documentElement;p.insertBefore(e,p.firstChild);}if(e.textContent!==css)e.textContent=css;}", STYLE_ELEMENT_ID, STYLE_ELEMENT_ID);
		out.append("if(document.documentElement){apply();}else{var o=new MutationObserver(function(){if(document.documentElement){o.disconnect();apply();}});o.observe(document,{childList:true});}})();");
		return (JavaScript)out.copy_str(allocator);
	};
}
