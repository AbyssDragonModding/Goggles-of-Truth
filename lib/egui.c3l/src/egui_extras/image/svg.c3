<*
 A pure C3 SVG parser and rasterizer (no C libraries, also works on wasm32): the part of
 `resvg`/`usvg`/`tiny-skia` that `egui_extras` needs to turn an SVG file into a `ColorImage`.

 Supported:
 - XML with comments, CDATA, a DOCTYPE, the predefined and numeric character entities, gzip (`.svgz`).
 - Elements: `svg` (also nested), `g`, `a`, `switch` (first child), `defs`, `use` (also of a `symbol`),
   `path`, `rect` (rounded), `circle`, `ellipse`, `line`, `polyline`, `polygon`,
   `linearGradient`, `radialGradient` and `stop`, `style`.
 - Path data: all commands, incl. smooth curves and elliptical arcs.
 - `viewBox`, `preserveAspectRatio`, `transform` (matrix, translate, scale, rotate, skewX, skewY),
   lengths in px, pt, pc, mm, cm, in, em, ex and %.
 - Painting: `fill`, `stroke` (solid colors in every CSS syntax incl. the 148 named colors, `currentColor`,
   `url(#gradient)` with a fallback), `fill-rule`, `fill-opacity`, `stroke-opacity`, `stroke-width`,
   `stroke-linecap`, `stroke-linejoin`, `stroke-miterlimit`, `stroke-dasharray`, `stroke-dashoffset`,
   group `opacity` (composited as a layer), `display`, `visibility`.
 - Gradients: linear and radial (with focal point), `gradientUnits`, `gradientTransform`,
   `spreadMethod` (pad, reflect, repeat), `href` inheritance of attributes and stops.
 - Styling: presentation attributes, the `style` attribute and `<style>` sheets with simple selectors
   (`*`, `tag`, `.class`, `#id` and compounds of them, comma lists).

 Not supported (ignored): `text`, `image`, `pattern`, `clipPath`, `mask`, `marker`, `filter`, CSS
 combinators/attribute selectors/pseudo-classes, `!important`, `paint-order`, `vector-effect`, `mix-blend-mode`.

 Anti-aliasing uses exact horizontal coverage on 16 sub-scanlines per pixel row. Colors are blended
 in sRGB space with premultiplied alpha, as in resvg.
*>
module egui_extras::svg;
import std::collections::list, std::compression::deflate, std::sort, std::math @norecurse;
import emath, ecolor, epaint;

<*
 INVALID_SVG: not an SVG document, or the XML is malformed.
 UNSUPPORTED_SVG: the SVG has no usable size, or the requested image is too large.
*>
excuse INVALID_SVG, UNSUPPORTED_SVG;

<* Largest number of pixels that `Tree.render_image` accepts. *>
const ulong MAX_PIXELS = 1UL << 26;

<* How deep `use` references and nested groups may go. *>
const int MAX_DEPTH @private = 64;

<* Sub-scanlines per pixel row. *>
const int SUBSAMPLES @private = 16;

<* Flattening tolerance, in pixels. *>
const float TOLERANCE @private = 0.05f;

<* Parse options (Rust: the parts of `resvg::usvg::Options` this parser uses). *>
struct Options
{
	<* Dots per inch, for absolute units (`in`, `cm`, `mm`, `pt`, `pc`). Default: 96. *>
	float dpi;
	<* Font size, for `em` and `ex` units. Default: 12. *>
	float font_size;
	<* Size of an SVG that has neither `width`/`height` nor a `viewBox`. Default: 100 x 100. *>
	Vec2 default_size;
}

<* The default `Options` (Rust: `Options::default()`). *>
const Options DEFAULT_OPTIONS = { 96.0f, 12.0f, { 100.0f, 100.0f } };

<* An affine transform `[a c e; b d f; 0 0 1]` (Rust: `tiny_skia::Transform`). *>
struct Transform
{
	float a, b, c, d, e, f;
}

<* The identity transform. *>
const Transform IDENTITY = { 1, 0, 0, 1, 0, 0 };

<* `self * n`: apply `n` first, then `self`. *>
fn Transform Transform.mul(self, Transform n)
{
	return {
		self.a * n.a + self.c * n.b, self.b * n.a + self.d * n.b,
		self.a * n.c + self.c * n.d, self.b * n.c + self.d * n.d,
		self.a * n.e + self.c * n.f + self.e, self.b * n.e + self.d * n.f + self.f
	};
}

<* Transform a point. *>
fn Vec2 Transform.apply(self, Vec2 p) @inline
	=> { self.a * p.x + self.c * p.y + self.e, self.b * p.x + self.d * p.y + self.f };

<*
 The inverse transform.

 @return? UNSUPPORTED_SVG : "the transform is not invertible"
*>
fn Transform? Transform.invert(self)
{
	double det = (double)self.a * self.d - (double)self.b * self.c;
	if (math::abs(det) < 1e-12 || !math::is_finite(det)) return UNSUPPORTED_SVG~;
	double ia = (double)self.d / det;
	double ib = (double)-self.b / det;
	double ic = (double)-self.c / det;
	double id = (double)self.a / det;
	return {
		(float)ia, (float)ib, (float)ic, (float)id,
		(float)(-(ia * (double)self.e + ic * (double)self.f)), (float)(-(ib * (double)self.e + id * (double)self.f))
	};
}

<* The largest factor by which the transform stretches a length. *>
fn float Transform.max_scale(self)
	=> math::max(math::sqrt(self.a * self.a + self.b * self.b), math::sqrt(self.c * self.c + self.d * self.d));

<* A scale transform (Rust: `Transform::from_scale`). *>
fn Transform from_scale(float sx, float sy) => { sx, 0, 0, sy, 0, 0 };

<* A translation (Rust: `Transform::from_translate`). *>
fn Transform from_translate(float tx, float ty) => { 1, 0, 0, 1, tx, ty };

// ---------------------------------------------------------------------------
// Tree

<* The kind of a `PathCmd`. *>
enum CmdKind : char
{
	MOVE,
	LINE,
	CUBIC,
	CLOSE,
}

<* A path command in absolute coordinates: `p0` for MOVE/LINE; control points `p0`, `p1` and end `p2` for CUBIC. *>
struct PathCmd
{
	CmdKind kind;
	Vec2 p0, p1, p2;
}

<* How a `Paint` is applied. *>
enum PaintKind : char
{
	NONE,
	COLOR,
	GRADIENT,
}

<* A fill or stroke paint (Rust: `usvg::Paint`). *>
struct Paint
{
	PaintKind kind;
	<* Straight sRGB color, for COLOR. *>
	char[<3>] rgb;
	<* Opacity, including `fill-opacity`/`stroke-opacity` and the alpha of the color. *>
	float opacity;
	<* Index into `Tree.gradients`, for GRADIENT. *>
	sz gradient;
}

<* How a gradient continues outside of [0, 1]. *>
enum Spread : char
{
	PAD,
	REFLECT,
	REPEAT,
}

<* A gradient stop. *>
struct Stop
{
	float offset;
	char[<3>] rgb;
	float opacity;
}

<* A linear or radial gradient (Rust: `usvg::LinearGradient`/`RadialGradient`), in its own space. *>
struct Gradient
{
	bool radial;
	<* Linear: start and end. Radial: `p1` is the center and `p2` the focal point. *>
	Vec2 p1, p2;
	<* Radial: radius. *>
	float r;
	<* From gradient space to user space (`gradientTransform`, and the bounding box for `objectBoundingBox`). *>
	Transform transform;
	Spread spread;
	<* Range in `Tree.stops`. *>
	sz stop_start, stop_end;
}

<* Stroke line cap. *>
enum LineCap : char
{
	BUTT,
	ROUND,
	SQUARE,
}

<* Stroke line join. *>
enum LineJoin : char
{
	MITER,
	ROUND,
	BEVEL,
}

<* The kind of a `Node`. *>
enum NodeKind : char
{
	PATH,
	<* Start of a group that is composited as a layer (opacity below 1). *>
	GROUP_START,
	GROUP_END,
}

<* A path, or a group boundary, in paint order (Rust: `usvg::Node`, flattened). *>
struct Node
{
	NodeKind kind;
	<* GROUP_START: group opacity. *>
	float opacity;
	<* PATH: from the path's user space to the SVG's root space (before `Tree.view`). *>
	Transform transform;
	<* PATH: range in `Tree.cmds`. *>
	sz cmd_start, cmd_end;
	Paint fill;
	bool evenodd;
	Paint stroke;
	float stroke_width;
	LineCap cap;
	LineJoin join;
	float miter_limit;
	<* Range in `Tree.dashes`; empty if solid. *>
	sz dash_start, dash_end;
	float dash_offset;
}

<* A parsed SVG, ready to render (Rust: `usvg::Tree`). *>
struct Tree
{
	<* The size of the SVG, in its own pixels (Rust: `Tree::size`). *>
	Vec2 size;
	<* From user space (the `viewBox`) to `size`. *>
	Transform view;
	List{Node} nodes;
	List{PathCmd} cmds;
	List{Gradient} gradients;
	List{Stop} stops;
	List{float} dashes;
}

<* Release everything the tree owns. *>
fn void Tree.free(&self)
{
	self.nodes.free();
	self.cmds.free();
	self.gradients.free();
	self.stops.free();
	self.dashes.free();
}

fn bool is_gray(char[<3>] c) @private => c.r == c.g && c.g == c.b;

fn bool Tree.paint_has_color(&self, Paint p)
{
	switch (p.kind)
	{
		case NONE: return false;
		case COLOR: return !is_gray(p.rgb);
		case GRADIENT:
			Gradient* g = &self.gradients[p.gradient];
			for (sz i = g.stop_start; i < g.stop_end; i++) if (!is_gray(self.stops[i].rgb)) return true;
			return false;
	}
}

<* Does anything in the SVG use a color that is not a shade of gray? (Rust: `has_color` in svg_glyph.rs) *>
fn bool Tree.has_color(&self)
{
	foreach (&n : self.nodes)
	{
		if (n.kind != PATH) continue;
		if (self.paint_has_color(n.fill) || self.paint_has_color(n.stroke)) return true;
	}
	return false;
}

// ---------------------------------------------------------------------------
// XML

struct Attr @private
{
	String name;
	String value;
}

struct Elem @private
{
	String name;
	sz attr_start, attr_end;
	int parent;
	int first_child;
	int last_child;
	int next;
	String text;
}

struct CssRule @private
{
	String tag;
	String id;
	String classes; // "a.b" for `.a.b`, empty for none
	int specificity;
	sz decl_start, decl_end;
}

struct Doc @private
{
	List{Elem} elems;
	List{Attr} attrs;
	List{CssRule} rules;
	List{Attr} decls;
}

fn bool is_space(char c) @private @inline => c == ' ' || c == '\t' || c == '\n' || c == '\r';

fn bool is_name_char(char c) @private @inline
	=> (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-' || c == ':' || c == '.' || c >= 0x80;

fn String trim(String s) @private
{
	sz a = 0;
	sz b = s.len;
	while (a < b && is_space(s[a])) a++;
	while (b > a && is_space(s[b - 1])) b--;
	return s[a:b - a];
}

fn bool starts_at(String s, sz at, String prefix) @private
	=> at + prefix.len <= s.len && s[at:prefix.len] == prefix;

fn sz? find(String s, sz from, String needle) @private
{
	if (needle.len > s.len) return INVALID_SVG~;
	for (sz i = from; i + needle.len <= s.len; i++)
	{
		if (s[i:needle.len] == needle) return i;
	}
	return INVALID_SVG~;
}

fn void put_utf8(DString* out, uint c) @private
{
	if (c < 0x80) { out.append_char((char)c); return; }
	if (c < 0x800)
	{
		out.append_char((char)(0xC0 | c >> 6));
	}
	else if (c < 0x10000)
	{
		out.append_char((char)(0xE0 | c >> 12));
		out.append_char((char)(0x80 | (c >> 6 & 0x3F)));
	}
	else
	{
		out.append_char((char)(0xF0 | c >> 18));
		out.append_char((char)(0x80 | (c >> 12 & 0x3F)));
		out.append_char((char)(0x80 | (c >> 6 & 0x3F)));
	}
	out.append_char((char)(0x80 | (c & 0x3F)));
}

<* Replace character entities (in temp memory, if there are any). *>
fn String unescape(String s) @private
{
	if (!s.contains("&")) return s;
	DString out;
	out.init(tmem, s.len);
	for (sz i = 0; i < s.len; i++)
	{
		char c = s[i];
		if (c != '&') { out.append_char(c); continue; }
		sz? semi = find(s, i, ";");
		if (catch semi) { out.append_char(c); continue; }
		String ent = s[i + 1 .. semi - 1];
		switch
		{
			case ent == "amp": out.append_char('&');
			case ent == "lt": out.append_char('<');
			case ent == "gt": out.append_char('>');
			case ent == "quot": out.append_char('"');
			case ent == "apos": out.append_char('\'');
			case ent.len > 1 && ent[0] == '#':
				uint v = 0;
				bool hex = ent[1] == 'x' || ent[1] == 'X';
				foreach (d : ent[(hex ? 2 : 1)..])
				{
					int digit = hex_digit(d);
					if (digit < 0 || (!hex && digit > 9)) break;
					v = v * (hex ? 16 : 10) + (uint)digit;
				}
				put_utf8(&out, v);
			default:
				out.append(s[i..semi]);
		}
		i = semi;
	}
	return out.str_view();
}

fn int hex_digit(char c) @private
{
	switch
	{
		case c >= '0' && c <= '9': return c - '0';
		case c >= 'a' && c <= 'f': return c - 'a' + 10;
		case c >= 'A' && c <= 'F': return c - 'A' + 10;
		default: return -1;
	}
}

fn void Doc.add_text(&self, int e, String text)
{
	if (e < 0 || text.len == 0) return;
	Elem* el = &self.elems[e];
	if (el.text.len == 0)
	{
		el.text = text;
	}
	else
	{
		el.text = string::tformat("%s%s", el.text, text);
	}
}

<* Parse the XML into `doc` (temp memory). Element 0 is the root. *>
fn void? Doc.parse(&self, String s)
{
	self.elems.init(tmem);
	self.attrs.init(tmem);
	self.rules.init(tmem);
	self.decls.init(tmem);
	int current = -1;
	bool seen_root = false;
	sz i = 0;
	while (i < s.len)
	{
		if (s[i] != '<')
		{
			sz start = i;
			while (i < s.len && s[i] != '<') i++;
			self.add_text(current, unescape(s[start:i - start]));
			continue;
		}
		if (starts_at(s, i, "<!--"))
		{
			i = find(s, i + 4, "-->")! + 3;
			continue;
		}
		if (starts_at(s, i, "<![CDATA["))
		{
			sz end = find(s, i + 9, "]]>")!;
			self.add_text(current, s[i + 9 .. end - 1]);
			i = end + 3;
			continue;
		}
		if (starts_at(s, i, "<?"))
		{
			i = find(s, i + 2, "?>")! + 2;
			continue;
		}
		if (starts_at(s, i, "<!"))
		{
			int depth = 0;
			for (i += 2; i < s.len; i++)
			{
				if (s[i] == '[') depth++;
				if (s[i] == ']') depth--;
				if (s[i] == '>' && depth <= 0) break;
			}
			i++;
			continue;
		}
		if (starts_at(s, i, "</"))
		{
			i = find(s, i + 2, ">")! + 1;
			if (current < 0) return INVALID_SVG~;
			current = self.elems[current].parent;
			if (current < 0) return; // The root is closed: ignore the rest.
			continue;
		}
		// Start tag.
		i++;
		sz name_start = i;
		while (i < s.len && is_name_char(s[i])) i++;
		if (i == name_start) return INVALID_SVG~;
		if (current < 0 && seen_root) return;
		String name = s[name_start:i - name_start];
		Elem el = { .name = local_name(name), .attr_start = self.attrs.len(), .parent = current, .first_child = -1, .last_child = -1, .next = -1 };
		bool self_closing = false;
		while (true)
		{
			while (i < s.len && is_space(s[i])) i++;
			if (i >= s.len) return INVALID_SVG~;
			if (s[i] == '>') { i++; break; }
			if (s[i] == '/')
			{
				if (i + 1 >= s.len || s[i + 1] != '>') return INVALID_SVG~;
				self_closing = true;
				i += 2;
				break;
			}
			sz an = i;
			while (i < s.len && is_name_char(s[i])) i++;
			if (i == an) return INVALID_SVG~;
			String attr_name = s[an:i - an];
			while (i < s.len && is_space(s[i])) i++;
			if (i >= s.len || s[i] != '=') return INVALID_SVG~;
			i++;
			while (i < s.len && is_space(s[i])) i++;
			if (i >= s.len || (s[i] != '"' && s[i] != '\'')) return INVALID_SVG~;
			char quote = s[i++];
			sz vs = i;
			while (i < s.len && s[i] != quote) i++;
			if (i >= s.len) return INVALID_SVG~;
			self.attrs.push({ attr_name, unescape(s[vs:i - vs]) });
			i++;
		}
		el.attr_end = self.attrs.len();
		int index = (int)self.elems.len();
		self.elems.push(el);
		if (current >= 0)
		{
			Elem* p = &self.elems[current];
			if (p.last_child < 0)
			{
				p.first_child = index;
			}
			else
			{
				self.elems[p.last_child].next = index;
			}
			p.last_child = index;
		}
		seen_root = true;
		if (!self_closing) current = index;
	}
	if (!seen_root) return INVALID_SVG~;
}

<* `svg:rect` -> `rect`. *>
fn String local_name(String name) @private
{
	sz? colon = name.rindex_of_char(':');
	if (try colon) return name[colon + 1..];
	return name;
}

fn String? Doc.attr(&self, int e, String name)
{
	Elem* el = &self.elems[e];
	for (sz i = el.attr_start; i < el.attr_end; i++)
	{
		if (self.attrs[i].name == name) return self.attrs[i].value;
	}
	return NOT_FOUND~;
}

excuse NOT_FOUND @private;

fn String? Doc.href(&self, int e)
{
	if (try h = self.attr(e, "href")) return h;
	return self.attr(e, "xlink:href");
}

<* Find the element with `id`, from `#id` or `url(#id)`. *>
fn int Doc.find_id(&self, String reference)
{
	reference = trim(reference);
	if (reference.starts_with("url("))
	{
		sz? close = reference.index_of_char(')');
		if (catch close) return -1;
		reference = trim(reference[4 .. close - 1]);
		if (reference.len >= 2 && (reference[0] == '"' || reference[0] == '\'')) reference = reference[1 .. reference.len - 2];
	}
	if (reference.len < 2 || reference[0] != '#') return -1;
	String id = reference[1..];
	for (int i = 0; i < self.elems.len(); i++)
	{
		if (try v = self.attr(i, "id") && v == id) return i;
	}
	return -1;
}

<* Parse `prop: value; ...` declarations into `self.decls`. *>
fn void Doc.parse_decls(&self, String s)
{
	foreach (decl : s.tsplit(";"))
	{
		sz? colon = decl.index_of_char(':');
		if (catch colon) continue;
		String name = trim(decl[:colon]);
		String value = trim(decl[colon + 1..]);
		if (value.ends_with("!important")) value = trim(value[:value.len - 10]);
		if (name.len > 0) self.decls.push({ name, value });
	}
}

<* Parse a `<style>` sheet. *>
fn void Doc.parse_css(&self, String css)
{
	// Strip comments.
	DString clean;
	clean.init(tmem, css.len);
	for (sz i = 0; i < css.len; i++)
	{
		if (starts_at(css, i, "/*"))
		{
			sz? end = find(css, i + 2, "*/");
			if (catch end) break;
			i = end + 1;
			continue;
		}
		clean.append_char(css[i]);
	}
	String s = clean.str_view();
	sz i = 0;
	while (i < s.len)
	{
		sz? open = find(s, i, "{");
		if (catch open) break;
		String selectors = trim(s[i:open - i]);
		// Find the matching close brace (nested for @-rules).
		int depth = 0;
		sz close = open;
		for (; close < s.len; close++)
		{
			if (s[close] == '{') depth++;
			if (s[close] == '}' && --depth == 0) break;
		}
		if (close >= s.len) close = s.len;
		i = close + 1;
		if (selectors.len == 0 || selectors[0] == '@') continue;
		sz decl_start = self.decls.len();
		self.parse_decls(s[open + 1 : close - open - 1]);
		sz decl_end = self.decls.len();
		foreach (sel : selectors.tsplit(","))
		{
			sel = trim(sel);
			CssRule rule = { .decl_start = decl_start, .decl_end = decl_end };
			if (!parse_selector(sel, &rule)) continue;
			self.rules.push(rule);
		}
	}
}

fn bool parse_selector(String sel, CssRule* rule) @private
{
	if (sel.len == 0) return false;
	if (sel == "*") return true;
	sz i = 0;
	DString classes;
	classes.init(tmem);
	while (i < sel.len)
	{
		char kind = 't';
		if (sel[i] == '.' || sel[i] == '#') kind = sel[i++];
		sz start = i;
		while (i < sel.len && (is_name_char(sel[i]) && sel[i] != '.' && sel[i] != ':')) i++;
		if (i == start) return false; // combinator, attribute selector, pseudo-class, ...
		String part = sel[start:i - start];
		switch (kind)
		{
			case 't':
				if (rule.tag.len > 0) return false;
				rule.tag = part;
				rule.specificity += 1;
			case '#':
				rule.id = part;
				rule.specificity += 100;
			default:
				if (classes.len() > 0) classes.append_char('.');
				classes.append(part);
				rule.specificity += 10;
		}
	}
	rule.classes = classes.str_view();
	return true;
}

fn bool Doc.has_class(&self, int e, String cls)
{
	String? list = self.attr(e, "class");
	if (catch list) return false;
	foreach (c : list.tsplit(" "))
	{
		if (trim(c) == cls) return true;
	}
	return false;
}

fn bool Doc.matches(&self, int e, CssRule* r)
{
	if (r.tag.len > 0 && r.tag != self.elems[e].name) return false;
	if (r.id.len > 0)
	{
		String? id = self.attr(e, "id");
		if (catch id) return false;
		if (id != r.id) return false;
	}
	if (r.classes.len > 0)
	{
		foreach (c : r.classes.tsplit(".")) if (!self.has_class(e, c)) return false;
	}
	return true;
}

<* A presentation property: the `style` attribute, then `<style>` rules, then the attribute. *>
fn String? Doc.prop(&self, int e, String name)
{
	if (try style = self.attr(e, "style"))
	{
		String? found = NOT_FOUND~;
		foreach (decl : style.tsplit(";"))
		{
			sz? colon = decl.index_of_char(':');
			if (catch colon) continue;
			if (trim(decl[:colon]) != name) continue;
			String value = trim(decl[colon + 1..]);
			if (value.ends_with("!important")) value = trim(value[:value.len - 10]);
			found = value;
		}
		if (try found) return found;
	}
	int best = -1;
	String best_value;
	foreach (&r : self.rules)
	{
		if (r.specificity < best) continue;
		bool has = false;
		String value;
		for (sz i = r.decl_start; i < r.decl_end; i++)
		{
			if (self.decls[i].name == name) { has = true; value = self.decls[i].value; }
		}
		if (!has || !self.matches(e, r)) continue;
		best = r.specificity;
		best_value = value;
	}
	if (best >= 0) return best_value;
	return self.attr(e, name);
}

// ---------------------------------------------------------------------------
// Numbers, lengths, colors

struct Scanner @private
{
	String s;
	sz pos;
}

fn void Scanner.skip_space(&self)
{
	while (self.pos < self.s.len && is_space(self.s[self.pos])) self.pos++;
}

fn void Scanner.skip_space_comma(&self)
{
	self.skip_space();
	if (self.pos < self.s.len && self.s[self.pos] == ',') self.pos++;
	self.skip_space();
}

fn bool Scanner.at_end(&self) => self.pos >= self.s.len;

<* Parse a number (SVG grammar: `-1.5e3`, `.5`, `1.5.5` is two numbers). *>
fn double? Scanner.number(&self)
{
	self.skip_space();
	String s = self.s;
	sz i = self.pos;
	sz start = i;
	if (i < s.len && (s[i] == '+' || s[i] == '-')) i++;
	sz digits_start = i;
	while (i < s.len && s[i] >= '0' && s[i] <= '9') i++;
	bool has_int = i > digits_start;
	bool has_frac = false;
	if (i < s.len && s[i] == '.')
	{
		sz f = i + 1;
		while (f < s.len && s[f] >= '0' && s[f] <= '9') f++;
		has_frac = f > i + 1;
		if (has_frac || has_int) i = f;
	}
	if (!has_int && !has_frac) return INVALID_SVG~;
	if (i < s.len && (s[i] == 'e' || s[i] == 'E'))
	{
		sz e = i + 1;
		if (e < s.len && (s[e] == '+' || s[e] == '-')) e++;
		sz ed = e;
		while (e < s.len && s[e] >= '0' && s[e] <= '9') e++;
		if (e > ed) i = e;
	}
	self.pos = i;
	return parse_double(s[start:i - start]);
}

<* Parse a plain decimal number with an optional exponent. *>
fn double parse_double(String s) @private
{
	sz i = 0;
	double sign = 1;
	if (i < s.len && (s[i] == '+' || s[i] == '-')) { if (s[i] == '-') sign = -1; i++; }
	double v = 0;
	while (i < s.len && s[i] >= '0' && s[i] <= '9') v = v * 10 + (double)(s[i++] - '0');
	if (i < s.len && s[i] == '.')
	{
		i++;
		double scale = 0.1;
		while (i < s.len && s[i] >= '0' && s[i] <= '9') { v += (double)(s[i++] - '0') * scale; scale *= 0.1; }
	}
	if (i < s.len && (s[i] == 'e' || s[i] == 'E'))
	{
		i++;
		int esign = 1;
		if (i < s.len && (s[i] == '+' || s[i] == '-')) { if (s[i] == '-') esign = -1; i++; }
		int ex = 0;
		while (i < s.len && s[i] >= '0' && s[i] <= '9') ex = math::min(ex * 10 + (s[i++] - '0'), 400);
		v *= math::pow(10.0, (double)(esign * ex));
	}
	return sign * v;
}

<* What a percentage is relative to. *>
enum Axis : char @private
{
	X,
	Y,
	DIAGONAL,
}

struct Units @private
{
	Options opt;
	Vec2 viewport;
}

fn float Units.percent_base(&self, Axis axis)
{
	switch (axis)
	{
		case X: return self.viewport.x;
		case Y: return self.viewport.y;
		case DIAGONAL: return math::sqrt(self.viewport.x * self.viewport.x + self.viewport.y * self.viewport.y) / (float)math::SQRT2;
	}
}

<* Parse a length with a unit at the scanner. *>
fn float? Units.length_at(&self, Scanner* sc, Axis axis)
{
	double v = sc.number()!;
	String s = sc.s;
	sz i = sc.pos;
	double f = 1;
	if (i < s.len && s[i] == '%')
	{
		sc.pos++;
		return (float)(v / 100.0 * self.percent_base(axis));
	}
	if (i + 1 < s.len)
	{
		String u = s[i:2];
		switch
		{
			case u == "px": f = 1;
			case u == "pt": f = self.opt.dpi / 72.0;
			case u == "pc": f = self.opt.dpi / 6.0;
			case u == "mm": f = self.opt.dpi / 25.4;
			case u == "cm": f = self.opt.dpi / 2.54;
			case u == "in": f = self.opt.dpi;
			case u == "em": f = self.opt.font_size;
			case u == "ex": f = self.opt.font_size / 2.0;
			default: return (float)v;
		}
		sc.pos += 2;
	}
	return (float)(v * f);
}

fn float? Units.length(&self, String s, Axis axis)
{
	Scanner sc = { trim(s), 0 };
	float v = self.length_at(&sc, axis)!;
	sc.skip_space();
	if (!sc.at_end()) return INVALID_SVG~;
	return v;
}

<* A number or a percentage (as a fraction): `offset`, `opacity`. *>
fn float? number_or_percent(String s) @private
{
	Scanner sc = { trim(s), 0 };
	double v = sc.number()!;
	if (sc.pos < sc.s.len && sc.s[sc.pos] == '%') v /= 100.0;
	return (float)v;
}

fn float clamp01(float v) @private => math::clamp(v, 0.0f, 1.0f);

<* A parsed CSS color: straight sRGB plus alpha. *>
struct CssColor @private
{
	char[<3>] rgb;
	float alpha;
}

struct NamedColor @private
{
	String name;
	uint rgb;
}

const NamedColor[*] NAMED_COLORS @private = {
	{ "aliceblue", 0xf0f8ff }, { "antiquewhite", 0xfaebd7 }, { "aqua", 0x00ffff }, { "aquamarine", 0x7fffd4 },
	{ "azure", 0xf0ffff }, { "beige", 0xf5f5dc }, { "bisque", 0xffe4c4 }, { "black", 0x000000 },
	{ "blanchedalmond", 0xffebcd }, { "blue", 0x0000ff }, { "blueviolet", 0x8a2be2 }, { "brown", 0xa52a2a },
	{ "burlywood", 0xdeb887 }, { "cadetblue", 0x5f9ea0 }, { "chartreuse", 0x7fff00 }, { "chocolate", 0xd2691e },
	{ "coral", 0xff7f50 }, { "cornflowerblue", 0x6495ed }, { "cornsilk", 0xfff8dc }, { "crimson", 0xdc143c },
	{ "cyan", 0x00ffff }, { "darkblue", 0x00008b }, { "darkcyan", 0x008b8b }, { "darkgoldenrod", 0xb8860b },
	{ "darkgray", 0xa9a9a9 }, { "darkgreen", 0x006400 }, { "darkgrey", 0xa9a9a9 }, { "darkkhaki", 0xbdb76b },
	{ "darkmagenta", 0x8b008b }, { "darkolivegreen", 0x556b2f }, { "darkorange", 0xff8c00 }, { "darkorchid", 0x9932cc },
	{ "darkred", 0x8b0000 }, { "darksalmon", 0xe9967a }, { "darkseagreen", 0x8fbc8f }, { "darkslateblue", 0x483d8b },
	{ "darkslategray", 0x2f4f4f }, { "darkslategrey", 0x2f4f4f }, { "darkturquoise", 0x00ced1 }, { "darkviolet", 0x9400d3 },
	{ "deeppink", 0xff1493 }, { "deepskyblue", 0x00bfff }, { "dimgray", 0x696969 }, { "dimgrey", 0x696969 },
	{ "dodgerblue", 0x1e90ff }, { "firebrick", 0xb22222 }, { "floralwhite", 0xfffaf0 }, { "forestgreen", 0x228b22 },
	{ "fuchsia", 0xff00ff }, { "gainsboro", 0xdcdcdc }, { "ghostwhite", 0xf8f8ff }, { "gold", 0xffd700 },
	{ "goldenrod", 0xdaa520 }, { "gray", 0x808080 }, { "green", 0x008000 }, { "greenyellow", 0xadff2f },
	{ "grey", 0x808080 }, { "honeydew", 0xf0fff0 }, { "hotpink", 0xff69b4 }, { "indianred", 0xcd5c5c },
	{ "indigo", 0x4b0082 }, { "ivory", 0xfffff0 }, { "khaki", 0xf0e68c }, { "lavender", 0xe6e6fa },
	{ "lavenderblush", 0xfff0f5 }, { "lawngreen", 0x7cfc00 }, { "lemonchiffon", 0xfffacd }, { "lightblue", 0xadd8e6 },
	{ "lightcoral", 0xf08080 }, { "lightcyan", 0xe0ffff }, { "lightgoldenrodyellow", 0xfafad2 }, { "lightgray", 0xd3d3d3 },
	{ "lightgreen", 0x90ee90 }, { "lightgrey", 0xd3d3d3 }, { "lightpink", 0xffb6c1 }, { "lightsalmon", 0xffa07a },
	{ "lightseagreen", 0x20b2aa }, { "lightskyblue", 0x87cefa }, { "lightslategray", 0x778899 }, { "lightslategrey", 0x778899 },
	{ "lightsteelblue", 0xb0c4de }, { "lightyellow", 0xffffe0 }, { "lime", 0x00ff00 }, { "limegreen", 0x32cd32 },
	{ "linen", 0xfaf0e6 }, { "magenta", 0xff00ff }, { "maroon", 0x800000 }, { "mediumaquamarine", 0x66cdaa },
	{ "mediumblue", 0x0000cd }, { "mediumorchid", 0xba55d3 }, { "mediumpurple", 0x9370db }, { "mediumseagreen", 0x3cb371 },
	{ "mediumslateblue", 0x7b68ee }, { "mediumspringgreen", 0x00fa9a }, { "mediumturquoise", 0x48d1cc }, { "mediumvioletred", 0xc71585 },
	{ "midnightblue", 0x191970 }, { "mintcream", 0xf5fffa }, { "mistyrose", 0xffe4e1 }, { "moccasin", 0xffe4b5 },
	{ "navajowhite", 0xffdead }, { "navy", 0x000080 }, { "oldlace", 0xfdf5e6 }, { "olive", 0x808000 },
	{ "olivedrab", 0x6b8e23 }, { "orange", 0xffa500 }, { "orangered", 0xff4500 }, { "orchid", 0xda70d6 },
	{ "palegoldenrod", 0xeee8aa }, { "palegreen", 0x98fb98 }, { "paleturquoise", 0xafeeee }, { "palevioletred", 0xdb7093 },
	{ "papayawhip", 0xffefd5 }, { "peachpuff", 0xffdab9 }, { "peru", 0xcd853f }, { "pink", 0xffc0cb },
	{ "plum", 0xdda0dd }, { "powderblue", 0xb0e0e6 }, { "purple", 0x800080 }, { "rebeccapurple", 0x663399 },
	{ "red", 0xff0000 }, { "rosybrown", 0xbc8f8f }, { "royalblue", 0x4169e1 }, { "saddlebrown", 0x8b4513 },
	{ "salmon", 0xfa8072 }, { "sandybrown", 0xf4a460 }, { "seagreen", 0x2e8b57 }, { "seashell", 0xfff5ee },
	{ "sienna", 0xa0522d }, { "silver", 0xc0c0c0 }, { "skyblue", 0x87ceeb }, { "slateblue", 0x6a5acd },
	{ "slategray", 0x708090 }, { "slategrey", 0x708090 }, { "snow", 0xfffafa }, { "springgreen", 0x00ff7f },
	{ "steelblue", 0x4682b4 }, { "tan", 0xd2b48c }, { "teal", 0x008080 }, { "thistle", 0xd8bfd8 },
	{ "tomato", 0xff6347 }, { "turquoise", 0x40e0d0 }, { "violet", 0xee82ee }, { "wheat", 0xf5deb3 },
	{ "white", 0xffffff }, { "whitesmoke", 0xf5f5f5 }, { "yellow", 0xffff00 }, { "yellowgreen", 0x9acd32 },
};

fn bool eq_ignore_case(String a, String b) @private
{
	if (a.len != b.len) return false;
	for (sz i = 0; i < a.len; i++)
	{
		char x = a[i];
		char y = b[i];
		if (x >= 'A' && x <= 'Z') x += 32;
		if (y >= 'A' && y <= 'Z') y += 32;
		if (x != y) return false;
	}
	return true;
}

fn char to_byte(double v) @private => (char)math::clamp(math::round(v), 0.0, 255.0);

fn float hue_to_rgb(float p, float q, float t) @private
{
	if (t < 0) t += 1;
	if (t > 1) t -= 1;
	if (t < 1.0f / 6) return p + (q - p) * 6 * t;
	if (t < 0.5f) return q;
	if (t < 2.0f / 3) return p + (q - p) * (2.0f / 3 - t) * 6;
	return p;
}

<* Parse a CSS color; `current` is used for `currentColor`. *>
fn CssColor? parse_color(String s, CssColor current) @private
{
	s = trim(s);
	if (s.len == 0) return INVALID_SVG~;
	if (s[0] == '#')
	{
		String h = s[1..];
		uint[8] d;
		foreach (i, c : h)
		{
			if (i >= 8) return INVALID_SVG~;
			int v = hex_digit(c);
			if (v < 0) return INVALID_SVG~;
			d[i] = (uint)v;
		}
		switch (h.len)
		{
			case 3: return { { (char)(d[0] * 17), (char)(d[1] * 17), (char)(d[2] * 17) }, 1.0f };
			case 4: return { { (char)(d[0] * 17), (char)(d[1] * 17), (char)(d[2] * 17) }, (float)(d[3] * 17) / 255.0f };
			case 6: return { { (char)(d[0] * 16 + d[1]), (char)(d[2] * 16 + d[3]), (char)(d[4] * 16 + d[5]) }, 1.0f };
			case 8: return { { (char)(d[0] * 16 + d[1]), (char)(d[2] * 16 + d[3]), (char)(d[4] * 16 + d[5]) }, (float)(d[6] * 16 + d[7]) / 255.0f };
			default: return INVALID_SVG~;
		}
	}
	sz? paren = s.index_of_char('(');
	if (try paren)
	{
		String func = trim(s[:paren]);
		if (!s.ends_with(")")) return INVALID_SVG~;
		Scanner sc = { s[paren + 1 .. s.len - 2], 0 };
		double[4] v = { 0, 0, 0, 1 };
		bool[4] percent;
		int n = 0;
		while (n < 4)
		{
			sc.skip_space();
			if (sc.at_end()) break;
			if (n > 0)
			{
				// Separators: commas, spaces, or `/` before alpha.
				if (sc.s[sc.pos] == ',' || sc.s[sc.pos] == '/') sc.pos++;
			}
			v[n] = sc.number()!;
			if (sc.pos < sc.s.len && sc.s[sc.pos] == '%')
			{
				percent[n] = true;
				sc.pos++;
			}
			else if (starts_at(sc.s, sc.pos, "deg"))
			{
				sc.pos += 3;
			}
			n++;
		}
		if (n < 3) return INVALID_SVG~;
		float alpha = (float)(percent[3] ? v[3] / 100 : v[3]);
		if (eq_ignore_case(func, "rgb") || eq_ignore_case(func, "rgba"))
		{
			char[<3>] rgb;
			for (int i = 0; i < 3; i++) rgb[i] = to_byte(percent[i] ? v[i] * 2.55 : v[i]);
			return { rgb, clamp01(alpha) };
		}
		if (eq_ignore_case(func, "hsl") || eq_ignore_case(func, "hsla"))
		{
			float h = (float)(((v[0] % 360) + 360) % 360 / 360);
			float sat = clamp01((float)(v[1] / 100));
			float l = clamp01((float)(v[2] / 100));
			float q = l < 0.5f ? l * (1 + sat) : l + sat - l * sat;
			float p = 2 * l - q;
			return {
				{ to_byte((double)hue_to_rgb(p, q, h + 1.0f / 3) * 255), to_byte((double)hue_to_rgb(p, q, h) * 255), to_byte((double)hue_to_rgb(p, q, h - 1.0f / 3) * 255) },
				clamp01(alpha)
			};
		}
		return INVALID_SVG~;
	}
	if (eq_ignore_case(s, "currentColor")) return current;
	if (eq_ignore_case(s, "transparent")) return { { 0, 0, 0 }, 0.0f };
	foreach (c : NAMED_COLORS)
	{
		if (eq_ignore_case(c.name, s)) return { { (char)(c.rgb >> 16), (char)(c.rgb >> 8), (char)c.rgb }, 1.0f };
	}
	return INVALID_SVG~;
}

// ---------------------------------------------------------------------------
// Transforms

fn Transform? parse_transform(String s) @private
{
	Transform t = IDENTITY;
	Scanner sc = { s, 0 };
	while (true)
	{
		sc.skip_space_comma();
		if (sc.at_end()) break;
		sz name_start = sc.pos;
		while (sc.pos < s.len && ((s[sc.pos] >= 'a' && s[sc.pos] <= 'z') || (s[sc.pos] >= 'A' && s[sc.pos] <= 'Z'))) sc.pos++;
		String name = s[name_start:sc.pos - name_start];
		sc.skip_space();
		if (sc.at_end() || s[sc.pos] != '(') return INVALID_SVG~;
		sc.pos++;
		float[6] a;
		int n = 0;
		while (true)
		{
			sc.skip_space_comma();
			if (sc.at_end()) return INVALID_SVG~;
			if (s[sc.pos] == ')') { sc.pos++; break; }
			if (n >= 6) return INVALID_SVG~;
			a[n++] = (float)sc.number()!;
		}
		Transform m;
		switch
		{
			case name == "matrix":
				if (n != 6) return INVALID_SVG~;
				m = { a[0], a[1], a[2], a[3], a[4], a[5] };
			case name == "translate":
				if (n < 1) return INVALID_SVG~;
				m = from_translate(a[0], n > 1 ? a[1] : 0);
			case name == "scale":
				if (n < 1) return INVALID_SVG~;
				m = from_scale(a[0], n > 1 ? a[1] : a[0]);
			case name == "rotate":
				if (n < 1) return INVALID_SVG~;
				float rad = a[0] * (float)math::PI / 180;
				float cs = math::cos(rad);
				float sn = math::sin(rad);
				m = { cs, sn, -sn, cs, 0, 0 };
				if (n >= 3) m = from_translate(a[1], a[2]).mul(m).mul(from_translate(-a[1], -a[2]));
			case name == "skewX":
				if (n < 1) return INVALID_SVG~;
				m = { 1, 0, math::tan(a[0] * (float)math::PI / 180), 1, 0, 0 };
			case name == "skewY":
				if (n < 1) return INVALID_SVG~;
				m = { 1, math::tan(a[0] * (float)math::PI / 180), 0, 1, 0, 0 };
			default:
				return INVALID_SVG~;
		}
		t = t.mul(m);
	}
	return t;
}

<* The transform from a `viewBox` to a viewport of `size`, following `preserveAspectRatio`. *>
fn Transform view_box_transform(float[4] vb, String par, Vec2 size) @private
{
	float sx = size.x / vb[2];
	float sy = size.y / vb[3];
	String[] parts = trim(par).tsplit(" ");
	String align = "xMidYMid";
	bool slice = false;
	foreach (p : parts)
	{
		p = trim(p);
		if (p.len == 0 || p == "defer") continue;
		if (p == "slice") { slice = true; continue; }
		if (p == "meet") continue;
		align = p;
	}
	if (align == "none") return { sx, 0, 0, sy, -vb[0] * sx, -vb[1] * sy };
	float s = slice ? math::max(sx, sy) : math::min(sx, sy);
	float tx = -vb[0] * s;
	float ty = -vb[1] * s;
	float dx = size.x - vb[2] * s;
	float dy = size.y - vb[3] * s;
	if (align.len == 8)
	{
		String ax = align[1:3];
		String ay = align[5:3];
		if (ax == "Mid") tx += dx / 2;
		if (ax == "Max") tx += dx;
		if (ay == "Mid") ty += dy / 2;
		if (ay == "Max") ty += dy;
	}
	return { s, 0, 0, s, tx, ty };
}

fn bool? parse_view_box(String s, float[4]* out) @private
{
	Scanner sc = { s, 0 };
	for (int i = 0; i < 4; i++)
	{
		sc.skip_space_comma();
		(*out)[i] = (float)sc.number()!;
	}
	return (*out)[2] > 0 && (*out)[3] > 0;
}

// ---------------------------------------------------------------------------
// Path data

struct PathBuilder @private
{
	List{PathCmd}* cmds;
	Vec2 cur;
	Vec2 start;
	Vec2 last_ctrl;  // reflected for S/T
	char last_cmd;
	bool need_move;  // after Z, the next drawing command starts a new subpath at `start`
	bool has_start;
}

fn void PathBuilder.move_to(&self, Vec2 p)
{
	self.cmds.push({ .kind = MOVE, .p0 = p });
	self.cur = p;
	self.start = p;
	self.need_move = false;
	self.has_start = true;
}

fn void PathBuilder.ensure_start(&self)
{
	if (self.need_move || !self.has_start) self.move_to(self.cur);
}

fn void PathBuilder.line_to(&self, Vec2 p)
{
	self.ensure_start();
	self.cmds.push({ .kind = LINE, .p0 = p });
	self.cur = p;
}

fn void PathBuilder.cubic_to(&self, Vec2 c1, Vec2 c2, Vec2 p)
{
	self.ensure_start();
	self.cmds.push({ CUBIC, c1, c2, p });
	self.cur = p;
}

fn void PathBuilder.quad_to(&self, Vec2 c, Vec2 p)
{
	Vec2 p0 = self.cur;
	self.cubic_to(p0 + (c - p0) * (2.0f / 3), p + (c - p) * (2.0f / 3), p);
}

fn void PathBuilder.close(&self)
{
	if (!self.has_start || self.need_move) return;
	self.cmds.push({ .kind = CLOSE });
	self.cur = self.start;
	self.need_move = true;
}

<* An elliptical arc to `p`, as cubic Béziers (SVG 1.1 appendix F.6). *>
fn void PathBuilder.arc_to(&self, float rx, float ry, float x_axis_rotation, bool large_arc, bool sweep, Vec2 p)
{
	Vec2 p0 = self.cur;
	if (p0 == p) return;
	rx = math::abs(rx);
	ry = math::abs(ry);
	if (rx == 0 || ry == 0) { self.line_to(p); return; }
	double phi = x_axis_rotation * math::PI / 180;
	double cs = math::cos(phi);
	double sn = math::sin(phi);
	double dx2 = (double)(p0.x - p.x) / 2.0;
	double dy2 = (double)(p0.y - p.y) / 2.0;
	double x1p = cs * dx2 + sn * dy2;
	double y1p = -sn * dx2 + cs * dy2;
	double drx = rx;
	double dry = ry;
	double lambda = (x1p * x1p) / (drx * drx) + (y1p * y1p) / (dry * dry);
	if (lambda > 1)
	{
		double l = math::sqrt(lambda);
		drx *= l;
		dry *= l;
	}
	double num = drx * drx * dry * dry - drx * drx * y1p * y1p - dry * dry * x1p * x1p;
	double den = drx * drx * y1p * y1p + dry * dry * x1p * x1p;
	double coef = den == 0 ? 0 : math::sqrt(math::max(0.0, num / den));
	if (large_arc == sweep) coef = -coef;
	double cxp = coef * drx * y1p / dry;
	double cyp = -coef * dry * x1p / drx;
	double cx = cs * cxp - sn * cyp + (double)(p0.x + p.x) / 2.0;
	double cy = sn * cxp + cs * cyp + (double)(p0.y + p.y) / 2.0;
	double ux = (x1p - cxp) / drx;
	double uy = (y1p - cyp) / dry;
	double vx = (-x1p - cxp) / drx;
	double vy = (-y1p - cyp) / dry;
	double theta1 = math::atan2(uy, ux);
	double dtheta = math::atan2(ux * vy - uy * vx, ux * vx + uy * vy);
	if (!sweep && dtheta > 0) dtheta -= 2 * math::PI;
	if (sweep && dtheta < 0) dtheta += 2 * math::PI;
	int segments = (int)math::ceil(math::abs(dtheta) / (math::PI / 2) - 1e-7);
	if (segments < 1) segments = 1;
	double delta = dtheta / segments;
	double k = 4.0 / 3.0 * math::tan(delta / 4);
	double t = theta1;
	for (int i = 0; i < segments; i++)
	{
		double c1 = math::cos(t);
		double s1 = math::sin(t);
		double t2 = t + delta;
		double c2 = math::cos(t2);
		double s2 = math::sin(t2);
		// Points on the unit circle, then scaled, rotated and moved.
		double[2][3] q = { { c1 - k * s1, s1 + k * c1 }, { c2 + k * s2, s2 - k * c2 }, { c2, s2 } };
		Vec2[3] out;
		for (int j = 0; j < 3; j++)
		{
			double x = q[j][0] * drx;
			double y = q[j][1] * dry;
			out[j] = { (float)(cs * x - sn * y + cx), (float)(sn * x + cs * y + cy) };
		}
		if (i == segments - 1) out[2] = p;
		self.cubic_to(out[0], out[1], out[2]);
		t = t2;
	}
}

fn bool? Scanner.flag(&self)
{
	self.skip_space_comma();
	if (self.at_end()) return INVALID_SVG~;
	char c = self.s[self.pos];
	if (c != '0' && c != '1') return INVALID_SVG~;
	self.pos++;
	return c == '1';
}

<* Parse SVG path data; on an error, the path up to the error is kept (as the SVG spec asks). *>
fn void parse_path_data(String d, PathBuilder* b) @private
{
	Scanner sc = { d, 0 };
	char cmd = 0;
	while (true)
	{
		sc.skip_space_comma();
		if (sc.at_end()) return;
		char c = d[sc.pos];
		bool is_cmd = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
		if (is_cmd && c != 'e' && c != 'E')
		{
			cmd = c;
			sc.pos++;
		}
		else
		{
			if (cmd == 0) return;
			// Implicit repetition; after M it is L.
			if (cmd == 'M') cmd = 'L';
			if (cmd == 'm') cmd = 'l';
			if (cmd == 'Z' || cmd == 'z') return;
		}
		bool rel = cmd >= 'a';
		Vec2 o = rel ? b.cur : (Vec2){ 0, 0 };
		char upper = rel ? cmd - 32 : cmd;
		if (!(path_command(&sc, b, upper, o) ?? false)) return;
		b.last_cmd = upper;
	}
}

fn bool? path_command(Scanner* sc, PathBuilder* b, char upper, Vec2 o) @private
{
	switch (upper)
	{
		case 'M':
			Vec2 p = read_point(sc, o)!;
			b.move_to(p);
			b.last_ctrl = p;
		case 'L':
			Vec2 p = read_point(sc, o)!;
			b.line_to(p);
			b.last_ctrl = p;
		case 'H':
			float x = (float)sc.number()! + o.x;
			b.line_to({ x, b.cur.y });
			b.last_ctrl = b.cur;
		case 'V':
			float y = (float)sc.number()! + o.y;
			b.line_to({ b.cur.x, y });
			b.last_ctrl = b.cur;
		case 'C':
			Vec2 c1 = read_point(sc, o)!;
			Vec2 c2 = read_point(sc, o)!;
			Vec2 p = read_point(sc, o)!;
			b.cubic_to(c1, c2, p);
			b.last_ctrl = c2;
		case 'S':
			Vec2 c1 = (b.last_cmd == 'C' || b.last_cmd == 'S') ? b.cur * 2 - b.last_ctrl : b.cur;
			Vec2 c2 = read_point(sc, o)!;
			Vec2 p = read_point(sc, o)!;
			b.cubic_to(c1, c2, p);
			b.last_ctrl = c2;
		case 'Q':
			Vec2 c = read_point(sc, o)!;
			Vec2 p = read_point(sc, o)!;
			b.quad_to(c, p);
			b.last_ctrl = c;
		case 'T':
			Vec2 c = (b.last_cmd == 'Q' || b.last_cmd == 'T') ? b.cur * 2 - b.last_ctrl : b.cur;
			Vec2 p = read_point(sc, o)!;
			b.quad_to(c, p);
			b.last_ctrl = c;
		case 'A':
			float rx = (float)sc.number()!;
			sc.skip_space_comma();
			float ry = (float)sc.number()!;
			sc.skip_space_comma();
			float rot = (float)sc.number()!;
			bool large = sc.flag()!;
			bool sweep = sc.flag()!;
			Vec2 p = read_point(sc, o)!;
			b.arc_to(rx, ry, rot, large, sweep, p);
			b.last_ctrl = p;
		case 'Z':
			b.close();
			b.last_ctrl = b.cur;
		default:
			return false;
	}
	return true;
}

fn Vec2? read_point(Scanner* sc, Vec2 o) @private
{
	sc.skip_space_comma();
	float x = (float)sc.number()!;
	sc.skip_space_comma();
	float y = (float)sc.number()!;
	return (Vec2){ x, y } + o;
}

<* Exact bounds of path commands. Returns false for an empty path. *>
fn bool path_bounds(PathCmd[] cmds, Vec2* min, Vec2* max) @private
{
	bool found = false;
	Vec2 lo = { float::max, float::max };
	Vec2 hi = { -float::max, -float::max };
	Vec2 cur;
	foreach (c : cmds)
	{
		switch (c.kind)
		{
			case MOVE:
			case LINE:
				lo = math::min(lo, c.p0);
				hi = math::max(hi, c.p0);
				cur = c.p0;
				found = true;
			case CUBIC:
				lo = math::min(lo, c.p2);
				hi = math::max(hi, c.p2);
				for (int axis = 0; axis < 2; axis++)
				{
					// Roots of the derivative.
					double p0 = cur[axis];
					double p1 = c.p0[axis];
					double p2 = c.p1[axis];
					double p3 = c.p2[axis];
					double qa = -p0 + 3 * p1 - 3 * p2 + p3;
					double qb = 2 * (p0 - 2 * p1 + p2);
					double qc = p1 - p0;
					double[2] ts;
					int nt = 0;
					if (math::abs(qa) < 1e-12)
					{
						if (math::abs(qb) > 1e-12) ts[nt++] = -qc / qb;
					}
					else
					{
						double disc = qb * qb - 4 * qa * qc;
						if (disc >= 0)
						{
							double sq = math::sqrt(disc);
							ts[nt++] = (-qb + sq) / (2 * qa);
							ts[nt++] = (-qb - sq) / (2 * qa);
						}
					}
					for (int i = 0; i < nt; i++)
					{
						double t = ts[i];
						if (t <= 0 || t >= 1) continue;
						double mt = 1 - t;
						float v = (float)(mt * mt * mt * p0 + 3 * mt * mt * t * p1 + 3 * mt * t * t * p2 + t * t * t * p3);
						lo[axis] = math::min(lo[axis], v);
						hi[axis] = math::max(hi[axis], v);
					}
				}
				cur = c.p2;
			case CLOSE:
				break;
		}
	}
	*min = lo;
	*max = hi;
	return found;
}

// ---------------------------------------------------------------------------
// Conversion of the document to a Tree

struct Style @private
{
	String fill;
	String stroke;
	float fill_opacity;
	float stroke_opacity;
	bool evenodd;
	String stroke_width;
	LineCap cap;
	LineJoin join;
	float miter_limit;
	String dasharray;
	String dash_offset;
	CssColor color;
	bool visible;
}

const Style DEFAULT_STYLE @private = {
	.fill = "black", .stroke = "none", .fill_opacity = 1, .stroke_opacity = 1, .stroke_width = "1",
	.cap = BUTT, .join = MITER, .miter_limit = 4, .dasharray = "none", .dash_offset = "0",
	.color = { { 0, 0, 0 }, 1 }, .visible = true
};

struct Converter @private
{
	Doc* doc;
	Tree* tree;
	Units units;
	int depth;
}

<* The inherited style of element `e`, given its parent's. *>
fn Style Converter.style_of(&self, int e, Style* parent)
{
	Doc* d = self.doc;
	Style s = *parent;
	if (try v = d.prop(e, "color") && v != "inherit") s.color = parse_color(v, parent.color) ?? s.color;
	if (try v = d.prop(e, "fill") && v != "inherit") s.fill = v;
	if (try v = d.prop(e, "stroke") && v != "inherit") s.stroke = v;
	if (try v = d.prop(e, "fill-opacity")) s.fill_opacity = clamp01(number_or_percent(v) ?? s.fill_opacity);
	if (try v = d.prop(e, "stroke-opacity")) s.stroke_opacity = clamp01(number_or_percent(v) ?? s.stroke_opacity);
	if (try v = d.prop(e, "fill-rule"))
	{
		if (v == "evenodd") s.evenodd = true;
		if (v == "nonzero") s.evenodd = false;
	}
	if (try v = d.prop(e, "stroke-width") && v != "inherit") s.stroke_width = v;
	if (try v = d.prop(e, "stroke-linecap"))
	{
		if (v == "butt") s.cap = BUTT;
		if (v == "round") s.cap = ROUND;
		if (v == "square") s.cap = SQUARE;
	}
	if (try v = d.prop(e, "stroke-linejoin"))
	{
		if (v == "miter" || v == "miter-clip" || v == "arcs") s.join = MITER;
		if (v == "round") s.join = ROUND;
		if (v == "bevel") s.join = BEVEL;
	}
	if (try v = d.prop(e, "stroke-miterlimit"))
	{
		float m = (float)(number_or_percent(v) ?? s.miter_limit);
		if (m >= 1) s.miter_limit = m;
	}
	if (try v = d.prop(e, "stroke-dasharray") && v != "inherit") s.dasharray = v;
	if (try v = d.prop(e, "stroke-dashoffset") && v != "inherit") s.dash_offset = v;
	if (try v = d.prop(e, "visibility"))
	{
		if (v == "visible") s.visible = true;
		if (v == "hidden" || v == "collapse") s.visible = false;
	}
	return s;
}

<* A length attribute of `e` (also via CSS), or `default`. *>
fn float Converter.len_attr(&self, int e, String name, Axis axis, float fallback)
{
	String? v = self.doc.prop(e, name);
	if (catch v) return fallback;
	return self.units.length(v, axis) ?? fallback;
}

fn float Converter.num_attr(&self, int e, String name, float fallback)
{
	String? v = self.doc.attr(e, name);
	if (catch v) return fallback;
	return number_or_percent(v) ?? fallback;
}

<* Resolve a paint value; `bounds_*` is the path's bounding box (for `objectBoundingBox`). *>
fn Paint Converter.paint(&self, String value, float opacity, CssColor current, Vec2 bounds_min, Vec2 bounds_max)
{
	value = trim(value);
	Paint none = { .kind = NONE };
	if (value.len == 0 || value == "none") return none;
	if (value.starts_with("url("))
	{
		sz? close = value.index_of_char(')');
		if (catch close) return none;
		String fallback = trim(value[close + 1..]);
		int g = self.doc.find_id(value[:close + 1]);
		if (g >= 0)
		{
			Paint? p = self.gradient(g, opacity, bounds_min, bounds_max);
			if (try p) return p;
			return none;
		}
		if (fallback.len == 0) return none;
		value = fallback;
		if (value == "none") return none;
	}
	CssColor? c = parse_color(value, current);
	if (catch c) return none;
	return { .kind = COLOR, .rgb = c.rgb, .opacity = opacity * c.alpha };
}

<* A gradient attribute, following `href` to the gradients this one is based on. *>
fn String? Converter.grad_attr(&self, int g, String name)
{
	for (int hop = 0; hop < 16 && g >= 0; hop++)
	{
		if (try v = self.doc.attr(g, name)) return v;
		String? h = self.doc.href(g);
		if (catch h) break;
		g = self.doc.find_id(h);
	}
	return NOT_FOUND~;
}

fn float? Converter.grad_coord(&self, int g, String name, String fallback, bool bbox, Axis axis)
{
	String v = self.grad_attr(g, name) ?? fallback;
	if (bbox) return number_or_percent(v);
	return self.units.length(v, axis);
}

<* Build a gradient paint from element `g`. *>
fn Paint? Converter.gradient(&self, int g, float opacity, Vec2 bmin, Vec2 bmax)
{
	Doc* d = self.doc;
	String name = d.elems[g].name;
	bool radial;
	switch
	{
		case name == "linearGradient": radial = false;
		case name == "radialGradient": radial = true;
		default: return NOT_FOUND~;
	}
	// Stops: from the first gradient in the href chain that has any.
	int stop_parent = g;
	for (int hop = 0; hop < 16; hop++)
	{
		bool has_stop = false;
		for (int c = d.elems[stop_parent].first_child; c >= 0; c = d.elems[c].next)
		{
			if (d.elems[c].name == "stop") { has_stop = true; break; }
		}
		if (has_stop) break;
		String? h = d.href(stop_parent);
		if (catch h) break;
		int next = d.find_id(h);
		if (next < 0) break;
		stop_parent = next;
	}
	sz stop_start = self.tree.stops.len();
	float last_offset = 0;
	for (int c = d.elems[stop_parent].first_child; c >= 0; c = d.elems[c].next)
	{
		if (d.elems[c].name != "stop") continue;
		float offset = clamp01(number_or_percent(d.attr(c, "offset") ?? "0") ?? 0);
		offset = math::max(offset, last_offset);
		last_offset = offset;
		CssColor current = parse_color(d.prop(c, "color") ?? "black", { { 0, 0, 0 }, 1 }) ?? (CssColor){ { 0, 0, 0 }, 1 };
		CssColor col = parse_color(d.prop(c, "stop-color") ?? "black", current) ?? (CssColor){ { 0, 0, 0 }, 1 };
		float so = clamp01(number_or_percent(d.prop(c, "stop-opacity") ?? "1") ?? 1);
		self.tree.stops.push({ offset, col.rgb, col.alpha * so });
	}
	sz stop_end = self.tree.stops.len();
	if (stop_end == stop_start) return NOT_FOUND~; // no stops: paint none
	if (stop_end - stop_start == 1)
	{
		Stop s = self.tree.stops[stop_start];
		return { .kind = COLOR, .rgb = s.rgb, .opacity = opacity * s.opacity };
	}
	bool bbox = (self.grad_attr(g, "gradientUnits") ?? "objectBoundingBox") != "userSpaceOnUse";
	Gradient grad = { .radial = radial, .stop_start = stop_start, .stop_end = stop_end, .transform = IDENTITY };
	String spread = self.grad_attr(g, "spreadMethod") ?? "pad";
	if (spread == "reflect") grad.spread = REFLECT;
	if (spread == "repeat") grad.spread = REPEAT;
	if (radial)
	{
		grad.p1 = { self.grad_coord(g, "cx", "50%", bbox, X)!, self.grad_coord(g, "cy", "50%", bbox, Y)! };
		grad.r = self.grad_coord(g, "r", "50%", bbox, DIAGONAL)!;
		String? fx = self.grad_attr(g, "fx");
		String? fy = self.grad_attr(g, "fy");
		grad.p2 = grad.p1;
		if (try fx) grad.p2.x = (bbox ? number_or_percent(fx) : self.units.length(fx, X)) ?? grad.p1.x;
		if (try fy) grad.p2.y = (bbox ? number_or_percent(fy) : self.units.length(fy, Y)) ?? grad.p1.y;
		if (grad.r <= 0)
		{
			Stop s = self.tree.stops[stop_end - 1];
			return { .kind = COLOR, .rgb = s.rgb, .opacity = opacity * s.opacity };
		}
		// Keep the focal point inside the circle.
		Vec2 fd = grad.p2 - grad.p1;
		float fl = math::sqrt(fd.x * fd.x + fd.y * fd.y);
		if (fl > grad.r * 0.999f) grad.p2 = grad.p1 + fd * (grad.r * 0.999f / fl);
	}
	else
	{
		grad.p1 = { self.grad_coord(g, "x1", "0%", bbox, X)!, self.grad_coord(g, "y1", "0%", bbox, Y)! };
		grad.p2 = { self.grad_coord(g, "x2", "100%", bbox, X)!, self.grad_coord(g, "y2", "0%", bbox, Y)! };
	}
	if (bbox)
	{
		Vec2 size = bmax - bmin;
		if (size.x <= 0 || size.y <= 0) return NOT_FOUND~; // spec: not rendered
		grad.transform = (Transform){ size.x, 0, 0, size.y, bmin.x, bmin.y };
	}
	if (try t = self.grad_attr(g, "gradientTransform"))
	{
		grad.transform = grad.transform.mul(parse_transform(t) ?? IDENTITY);
	}
	self.tree.gradients.push(grad);
	return { .kind = GRADIENT, .opacity = opacity, .gradient = self.tree.gradients.len() - 1 };
}

<* Add the path in `tree.cmds[cmd_start..]` with the style. *>
fn void Converter.add_path(&self, sz cmd_start, Style* s, Transform ctm)
{
	Tree* t = self.tree;
	sz cmd_end = t.cmds.len();
	if (cmd_end == cmd_start || !s.visible) return;
	Vec2 bmin;
	Vec2 bmax;
	if (!path_bounds(t.cmds.array_view()[cmd_start:cmd_end - cmd_start], &bmin, &bmax)) return;
	Node n = { .kind = PATH, .transform = ctm, .cmd_start = cmd_start, .cmd_end = cmd_end, .evenodd = s.evenodd };
	n.fill = self.paint(s.fill, s.fill_opacity, s.color, bmin, bmax);
	n.stroke = self.paint(s.stroke, s.stroke_opacity, s.color, bmin, bmax);
	n.stroke_width = self.units.length(s.stroke_width, DIAGONAL) ?? 1;
	if (n.stroke_width <= 0) n.stroke.kind = NONE;
	n.cap = s.cap;
	n.join = s.join;
	n.miter_limit = s.miter_limit;
	n.dash_start = n.dash_end = t.dashes.len();
	if (n.stroke.kind != NONE && s.dasharray != "none")
	{
		Scanner sc = { s.dasharray, 0 };
		float sum = 0;
		bool ok = true;
		while (true)
		{
			sc.skip_space_comma();
			if (sc.at_end()) break;
			float? v = self.units.length_at(&sc, DIAGONAL);
			if (catch v) { ok = false; break; }
			if (v < 0) { ok = false; break; }
			sum += v;
			t.dashes.push(v);
		}
		sz count = t.dashes.len() - n.dash_start;
		if (!ok || sum <= 0)
		{
			while (t.dashes.len() > n.dash_start) (void)t.dashes.pop();
		}
		else if (count % 2 == 1)
		{
			for (sz i = 0; i < count; i++) t.dashes.push(t.dashes[n.dash_start + i]);
		}
		n.dash_end = t.dashes.len();
		n.dash_offset = self.units.length(s.dash_offset, DIAGONAL) ?? 0;
	}
	if (n.fill.kind == NONE && n.stroke.kind == NONE) return;
	t.nodes.push(n);
}

fn bool Converter.display_none(&self, int e)
{
	if (try v = self.doc.prop(e, "display") && v == "none") return true;
	return false;
}

fn void Converter.children(&self, int e, Style* s, Transform ctm)
{
	for (int c = self.doc.elems[e].first_child; c >= 0; c = self.doc.elems[c].next) self.element(c, s, ctm);
}

<* Convert element `e` (and its children). *>
fn void Converter.element(&self, int e, Style* parent, Transform ctm)
{
	if (self.depth > MAX_DEPTH) return;
	Doc* d = self.doc;
	String name = d.elems[e].name;
	switch
	{
		case name == "g" || name == "a" || name == "switch" || name == "svg" || name == "use":
		case name == "path" || name == "rect" || name == "circle" || name == "ellipse":
		case name == "line" || name == "polyline" || name == "polygon":
			break;
		default:
			return; // defs, gradients, style, title, symbol, text, image, ...
	}
	if (self.display_none(e)) return;
	Style s = self.style_of(e, parent);
	if (try tr = d.prop(e, "transform")) ctm = ctm.mul(parse_transform(tr) ?? IDENTITY);
	float opacity = clamp01(number_or_percent(d.prop(e, "opacity") ?? "1") ?? 1);
	if (opacity <= 0) return;
	bool layer = opacity < 1;
	if (layer) self.tree.nodes.push({ .kind = GROUP_START, .opacity = opacity });
	self.depth++;
	defer
	{
		self.depth--;
		if (layer) self.tree.nodes.push({ .kind = GROUP_END });
	}
	List{PathCmd}* cmds = &self.tree.cmds;
	sz start = cmds.len();
	PathBuilder b = { .cmds = cmds };
	switch
	{
		case name == "g" || name == "a":
			self.children(e, &s, ctm);
		case name == "switch":
			for (int c = d.elems[e].first_child; c >= 0; c = d.elems[c].next)
			{
				if (d.elems[c].name.len == 0) continue;
				self.element(c, &s, ctm);
				break;
			}
		case name == "svg":
			// Nested viewport.
			Vec2 saved = self.units.viewport;
			float x = self.len_attr(e, "x", X, 0);
			float y = self.len_attr(e, "y", Y, 0);
			float w = self.len_attr(e, "width", X, saved.x);
			float h = self.len_attr(e, "height", Y, saved.y);
			Transform inner = ctm.mul(from_translate(x, y));
			float[4] vb;
			if (try v = d.attr(e, "viewBox") && (parse_view_box(v, &vb) ?? false))
			{
				inner = inner.mul(view_box_transform(vb, d.attr(e, "preserveAspectRatio") ?? "", { w, h }));
				self.units.viewport = { vb[2], vb[3] };
			}
			else
			{
				self.units.viewport = { w, h };
			}
			self.children(e, &s, inner);
			self.units.viewport = saved;
		case name == "use":
			String? h = d.href(e);
			if (catch h) return;
			int target = d.find_id(h);
			if (target < 0 || target == e) return;
			Transform inner = ctm.mul(from_translate(self.len_attr(e, "x", X, 0), self.len_attr(e, "y", Y, 0)));
			if (d.elems[target].name == "symbol")
			{
				if (self.display_none(target)) return;
				Style ss = self.style_of(target, &s);
				float[4] vb;
				if (try v = d.attr(target, "viewBox") && (parse_view_box(v, &vb) ?? false))
				{
					float w = self.len_attr(e, "width", X, self.len_attr(target, "width", X, vb[2]));
					float hh = self.len_attr(e, "height", Y, self.len_attr(target, "height", Y, vb[3]));
					inner = inner.mul(view_box_transform(vb, d.attr(target, "preserveAspectRatio") ?? "", { w, hh }));
				}
				self.children(target, &ss, inner);
			}
			else
			{
				self.element(target, &s, inner);
			}
		case name == "path":
			parse_path_data(d.attr(e, "d") ?? "", &b);
			self.add_path(start, &s, ctm);
		case name == "rect":
			float x = self.len_attr(e, "x", X, 0);
			float y = self.len_attr(e, "y", Y, 0);
			float w = self.len_attr(e, "width", X, 0);
			float h = self.len_attr(e, "height", Y, 0);
			if (w <= 0 || h <= 0) return;
			float rx = self.len_attr(e, "rx", X, -1);
			float ry = self.len_attr(e, "ry", Y, -1);
			if (rx < 0) rx = ry;
			if (ry < 0) ry = rx;
			rx = math::clamp(rx, 0.0f, w / 2);
			ry = math::clamp(ry, 0.0f, h / 2);
			if (rx <= 0 || ry <= 0)
			{
				b.move_to({ x, y });
				b.line_to({ x + w, y });
				b.line_to({ x + w, y + h });
				b.line_to({ x, y + h });
			}
			else
			{
				b.move_to({ x + rx, y });
				b.line_to({ x + w - rx, y });
				b.arc_to(rx, ry, 0, false, true, { x + w, y + ry });
				b.line_to({ x + w, y + h - ry });
				b.arc_to(rx, ry, 0, false, true, { x + w - rx, y + h });
				b.line_to({ x + rx, y + h });
				b.arc_to(rx, ry, 0, false, true, { x, y + h - ry });
				b.line_to({ x, y + ry });
				b.arc_to(rx, ry, 0, false, true, { x + rx, y });
			}
			b.close();
			self.add_path(start, &s, ctm);
		case name == "circle" || name == "ellipse":
			float cx = self.len_attr(e, "cx", X, 0);
			float cy = self.len_attr(e, "cy", Y, 0);
			float rx;
			float ry;
			if (name == "circle")
			{
				rx = ry = self.len_attr(e, "r", DIAGONAL, 0);
			}
			else
			{
				rx = self.len_attr(e, "rx", X, -1);
				ry = self.len_attr(e, "ry", Y, -1);
				if (rx < 0) rx = ry;
				if (ry < 0) ry = rx;
			}
			if (rx <= 0 || ry <= 0) return;
			b.move_to({ cx + rx, cy });
			b.arc_to(rx, ry, 0, false, true, { cx, cy + ry });
			b.arc_to(rx, ry, 0, false, true, { cx - rx, cy });
			b.arc_to(rx, ry, 0, false, true, { cx, cy - ry });
			b.arc_to(rx, ry, 0, false, true, { cx + rx, cy });
			b.close();
			self.add_path(start, &s, ctm);
		case name == "line":
			b.move_to({ self.len_attr(e, "x1", X, 0), self.len_attr(e, "y1", Y, 0) });
			b.line_to({ self.len_attr(e, "x2", X, 0), self.len_attr(e, "y2", Y, 0) });
			Style ls = s;
			ls.fill = "none"; // lines are never filled
			self.add_path(start, &ls, ctm);
		case name == "polyline" || name == "polygon":
			Scanner sc = { d.attr(e, "points") ?? "", 0 };
			bool first = true;
			while (true)
			{
				Vec2? p = read_point(&sc, { 0, 0 });
				if (catch p) break;
				if (first)
				{
					b.move_to(p);
				}
				else
				{
					b.line_to(p);
				}
				first = false;
			}
			if (name == "polygon") b.close();
			self.add_path(start, &s, ctm);
		default:
			break;
	}
}

fn char[]? gunzip(char[] data) @private
{
	// RFC 1952 header.
	if (data.len < 18 || data[2] != 8) return INVALID_SVG~;
	char flags = data[3];
	sz at = 10;
	if (flags & 4)
	{
		if (at + 2 > data.len) return INVALID_SVG~;
		at += 2 + ((sz)data[at] | (sz)data[at + 1] << 8);
	}
	if (flags & 8) { while (at < data.len && data[at] != 0) at++; at++; }
	if (flags & 16) { while (at < data.len && data[at] != 0) at++; at++; }
	if (flags & 2) at += 2;
	if (at + 8 > data.len) return INVALID_SVG~;
	return deflate::decompress(tmem, data[at : data.len - 8 - at]) ?? INVALID_SVG~;
}

<* Parse `data` into this (initialized, empty) tree; used by `tree::from_data`. *>
fn void? Tree.parse_into(&self, char[] data, Options* options)
{
	if (data.len >= 2 && data[0] == 0x1F && data[1] == 0x8B) data = gunzip(data)!;
	String text = (String)data;
	if (text.len >= 3 && text[0] == 0xEF && text[1] == 0xBB && text[2] == 0xBF) text = text[3..];
	Doc doc;
	doc.parse(text)!;
	if (doc.elems.len() == 0 || doc.elems[0].name != "svg") return INVALID_SVG~;
	foreach (i, &el : doc.elems)
	{
		if (el.name == "style") doc.parse_css(el.text);
	}
	Converter c = { .doc = &doc, .tree = self, .units = { *options, options.default_size } };
	// Root size: width/height, else the viewBox size, else the default size.
	float[4] vb;
	bool has_vb = false;
	if (try v = doc.attr(0, "viewBox")) has_vb = parse_view_box(v, &vb) ?? false;
	Vec2 base = has_vb ? (Vec2){ vb[2], vb[3] } : options.default_size;
	c.units.viewport = base;
	float w = c.len_attr(0, "width", X, base.x);
	float h = c.len_attr(0, "height", Y, base.y);
	if (has_vb)
	{
		// Only one of width/height: keep the aspect ratio of the viewBox.
		bool has_w = @ok(doc.attr(0, "width"));
		bool has_h = @ok(doc.attr(0, "height"));
		if (has_w && !has_h) h = w * vb[3] / vb[2];
		if (has_h && !has_w) w = h * vb[2] / vb[3];
	}
	if (!(w > 0 && h > 0) || !math::is_finite(w) || !math::is_finite(h)) return UNSUPPORTED_SVG~;
	self.size = { w, h };
	self.view = has_vb ? view_box_transform(vb, doc.attr(0, "preserveAspectRatio") ?? "", self.size) : IDENTITY;
	c.units.viewport = has_vb ? (Vec2){ vb[2], vb[3] } : self.size;
	if (c.display_none(0)) return;
	Style root = c.style_of(0, &DEFAULT_STYLE);
	float opacity = clamp01(number_or_percent(doc.prop(0, "opacity") ?? "1") ?? 1);
	if (opacity < 1) self.nodes.push({ .kind = GROUP_START, .opacity = opacity });
	c.children(0, &root, IDENTITY);
	if (opacity < 1) self.nodes.push({ .kind = GROUP_END });
}

// ---------------------------------------------------------------------------
// Rasterization

struct Edge @private
{
	float x0, y0, x1, y1;
	float slope; // dx/dy
	int dir;
}

struct Crossing @private
{
	float x;
	int dir;
}

<* A list of closed polygons in pixel space. *>
struct Polys @private
{
	List{Vec2} pts;
	List{sz} ends;  // end index of each polygon in `pts`
}

fn void Polys.close_poly(&self)
{
	sz start = self.ends.len() ? self.ends[^1] : 0;
	if (self.pts.len() > start) self.ends.push(self.pts.len());
}

fn void add_edge(List{Edge}* edges, Vec2 a, Vec2 b) @private
{
	if (a.y == b.y) return;
	if (!math::is_finite(a.x) || !math::is_finite(a.y) || !math::is_finite(b.x) || !math::is_finite(b.y)) return;
	int dir = 1;
	if (a.y > b.y)
	{
		Vec2 t = a;
		a = b;
		b = t;
		dir = -1;
	}
	edges.push({ a.x, a.y, b.x, b.y, (b.x - a.x) / (b.y - a.y), dir });
}

fn void Polys.to_edges(&self, List{Edge}* edges)
{
	sz start = 0;
	foreach (end : self.ends)
	{
		for (sz i = start; i < end; i++)
		{
			add_edge(edges, self.pts[i], self.pts[i + 1 < end ? i + 1 : start]);
		}
		start = end;
	}
}

<* Number of line segments for a cubic within `tol`. *>
fn int cubic_segments(Vec2 p0, Vec2 p1, Vec2 p2, Vec2 p3, float tol) @private
{
	Vec2 d1 = p0 - p1 * 2 + p2;
	Vec2 d2 = p1 - p2 * 2 + p3;
	float dd = math::max(math::sqrt(d1.x * d1.x + d1.y * d1.y), math::sqrt(d2.x * d2.x + d2.y * d2.y));
	float n = math::ceil(math::sqrt(0.75f * dd / tol));
	if (!(n >= 1)) return 1;
	return (int)math::min(n, 500.0f);
}

<* A flattened subpath (a range in `Polyline.pts`). *>
struct SubPath @private
{
	sz start, end;
	bool closed;
}

struct Polylines @private
{
	List{Vec2} pts;
	List{SubPath} subs;
	sz open_start;
	bool open;
}

fn void Polylines.finish(&self, bool closed)
{
	if (!self.open) return;
	self.subs.push({ self.open_start, self.pts.len(), closed });
	self.open = false;
}

<* Flatten path commands (transformed by `t`) into polylines. *>
fn void flatten(PathCmd[] cmds, Transform t, float tol, Polylines* out) @private
{
	Vec2 cur;
	foreach (c : cmds)
	{
		switch (c.kind)
		{
			case MOVE:
				out.finish(false);
				cur = t.apply(c.p0);
				out.open_start = out.pts.len();
				out.pts.push(cur);
				out.open = true;
			case LINE:
				cur = t.apply(c.p0);
				out.pts.push(cur);
			case CUBIC:
				Vec2 p1 = t.apply(c.p0);
				Vec2 p2 = t.apply(c.p1);
				Vec2 p3 = t.apply(c.p2);
				int n = cubic_segments(cur, p1, p2, p3, tol);
				for (int i = 1; i <= n; i++)
				{
					float u = (float)i / n;
					float mu = 1 - u;
					out.pts.push(cur * (mu * mu * mu) + p1 * (3 * mu * mu * u) + p2 * (3 * mu * u * u) + p3 * (u * u * u));
				}
				cur = p3;
			case CLOSE:
				out.finish(true);
		}
	}
	out.finish(false);
}

fn float cross(Vec2 a, Vec2 b) @private @inline => a.x * b.y - a.y * b.x;
fn float dot(Vec2 a, Vec2 b) @private @inline => a.x * b.x + a.y * b.y;
fn float vlen(Vec2 a) @private @inline => math::sqrt(a.x * a.x + a.y * a.y);

<* Add a polygon in local space, transformed to pixels and made counter-clockwise, so that stroke pieces add up under the nonzero rule. *>
fn void add_piece(Polys* out, Transform t, Vec2[] local) @private
{
	sz start = out.pts.len();
	float area = 0;
	foreach (p : local) out.pts.push(t.apply(p));
	sz n = local.len;
	for (sz i = 0; i < n; i++) area += cross(out.pts[start + i], out.pts[start + (i + 1) % n]);
	if (area < 0)
	{
		for (sz i = 0; i < n / 2; i++)
		{
			Vec2 tmp = out.pts[start + i];
			out.pts[start + i] = out.pts[start + n - 1 - i];
			out.pts[start + n - 1 - i] = tmp;
		}
	}
	out.close_poly();
}

fn void add_circle(Polys* out, Transform t, Vec2 c, float r, float tol) @private
{
	int n = 8;
	if (r > tol) n = (int)math::clamp(math::ceil(math::PI / math::acos(1 - tol / r)), 8.0, 256.0);
	Vec2[256] pts;
	for (int i = 0; i < n; i++)
	{
		double a = 2 * math::PI * i / n;
		pts[i] = c + (Vec2){ (float)math::cos(a), (float)math::sin(a) } * r;
	}
	add_piece(out, t, pts[:n]);
}

<* Outline of a stroked polyline, as pieces in pixel space. `hw` is half the stroke width (local units). *>
fn void stroke_polyline(Polys* out, Transform t, Vec2[] p, bool closed, Node* n, float tol) @private
{
	float hw = n.stroke_width / 2;
	// Drop repeated points.
	Vec2[] pts = mem::temp_array(Vec2, p.len + 1);
	sz count = 0;
	foreach (q : p)
	{
		if (count > 0 && vlen(q - pts[count - 1]) < 1e-6f) continue;
		pts[count++] = q;
	}
	if (closed && count > 1 && vlen(pts[0] - pts[count - 1]) < 1e-6f) count--;
	if (count == 1)
	{
		// A zero-length subpath: a dot with round or square caps.
		if (n.cap == ROUND) add_circle(out, t, pts[0], hw, tol);
		if (n.cap == SQUARE)
		{
			Vec2 c = pts[0];
			add_piece(out, t, { c + (Vec2){ -hw, -hw }, c + (Vec2){ hw, -hw }, c + (Vec2){ hw, hw }, c + (Vec2){ -hw, hw } });
		}
		return;
	}
	if (count < 2) return;
	sz segs = closed ? count : count - 1;
	for (sz i = 0; i < segs; i++)
	{
		Vec2 a = pts[i];
		Vec2 b = pts[(i + 1) % count];
		Vec2 d = (b - a) / vlen(b - a);
		Vec2 nn = { -d.y * hw, d.x * hw };
		if (!closed && n.cap == SQUARE)
		{
			if (i == 0) a -= d * hw;
			if (i == segs - 1) b += d * hw;
		}
		add_piece(out, t, { a + nn, b + nn, b - nn, a - nn });
	}
	// Joins.
	sz first_join = closed ? 0 : 1;
	sz last_join = closed ? count : count - 1;
	for (sz i = first_join; i < last_join; i++)
	{
		Vec2 v = pts[i];
		Vec2 prev = pts[(i + count - 1) % count];
		Vec2 next = pts[(i + 1) % count];
		Vec2 d0 = (v - prev) / vlen(v - prev);
		Vec2 d1 = (next - v) / vlen(next - v);
		float cr = cross(d0, d1);
		float dt = dot(d0, d1);
		if (math::abs(cr) < 1e-6f && dt > 0) continue; // straight on
		if (n.join == ROUND) { add_circle(out, t, v, hw, tol); continue; }
		float side = cr > 0 ? -1 : 1;
		Vec2 n0 = { -d0.y * hw * side, d0.x * hw * side };
		Vec2 n1 = { -d1.y * hw * side, d1.x * hw * side };
		if (n.join == MITER)
		{
			float theta = (float)math::acos(math::clamp(-dt, -1.0f, 1.0f));
			float s = math::sin(theta / 2);
			if (s > 1e-6f && 1 / s <= n.miter_limit)
			{
				Vec2 bis = n0 + n1;
				float bl = vlen(bis);
				if (bl > 1e-9f)
				{
					Vec2 tip = v + bis / bl * (hw / s);
					add_piece(out, t, { v, v + n0, tip, v + n1 });
					continue;
				}
			}
		}
		add_piece(out, t, { v, v + n0, v + n1 });
	}
	if (!closed && n.cap == ROUND)
	{
		add_circle(out, t, pts[0], hw, tol);
		add_circle(out, t, pts[count - 1], hw, tol);
	}
}

<* Split polylines into dashes. *>
fn void dash(Polylines* src, float[] dashes, float offset, Polylines* out) @private
{
	float total = 0;
	foreach (d : dashes) total += d;
	foreach (sp : src.subs)
	{
		// Dash state at the start of each subpath.
		float phase = offset % total;
		if (phase < 0) phase += total;
		sz di = 0;
		while (phase >= dashes[di]) { phase -= dashes[di]; di = (di + 1) % dashes.len; }
		float remaining = dashes[di] - phase;
		bool on = di % 2 == 0;
		sz count = sp.end - sp.start;
		sz segs = sp.closed ? count : count - 1;
		if (on) { out.open_start = out.pts.len(); out.pts.push(src.pts[sp.start]); out.open = true; }
		for (sz i = 0; i < segs; i++)
		{
			Vec2 a = src.pts[sp.start + i];
			Vec2 b = src.pts[sp.start + (i + 1) % count];
			float seg_len = vlen(b - a);
			float pos = 0;
			while (seg_len - pos > remaining)
			{
				pos += remaining;
				Vec2 q = a + (b - a) * (pos / seg_len);
				if (on)
				{
					out.pts.push(q);
					out.finish(false);
				}
				else
				{
					out.open_start = out.pts.len();
					out.pts.push(q);
					out.open = true;
				}
				on = !on;
				di = (di + 1) % dashes.len;
				remaining = dashes[di];
			}
			remaining -= seg_len - pos;
			if (on) out.pts.push(b);
		}
		out.finish(false);
	}
}

<* A coverage mask of the canvas, and the bounds that were touched. *>
struct Mask @private
{
	float[] cov;
	int x0, y0, x1, y1;
}

fn void add_span(float[] acc, float[] delta, float xa, float xb, float w, int width) @private
{
	xa = math::max(xa, 0.0f);
	xb = math::min(xb, (float)width);
	if (xb <= xa) return;
	int ia = (int)xa;
	int ib = (int)xb;
	if (ia == ib)
	{
		acc[ia] += (xb - xa) * w;
		return;
	}
	acc[ia] += ((float)(ia + 1) - xa) * w;
	delta[ia + 1] += w;
	delta[ib] -= w;
	if (ib < width) acc[ib] += (xb - (float)ib) * w;
}

<* Fill polygon edges (pixel space) into `mask`, with the given fill rule. *>
fn void rasterize(Edge[] edges, bool evenodd, int width, int height, Mask* mask) @private
{
	mask.x0 = width;
	mask.y0 = height;
	mask.x1 = 0;
	mask.y1 = 0;
	if (edges.len == 0) return;
	quicksort(edges, fn int(Edge a, Edge b) => a.y0 < b.y0 ? -1 : (a.y0 > b.y0 ? 1 : 0));
	float ymin = edges[0].y0;
	float ymax = 0;
	float xmin = float::max;
	float xmax = -float::max;
	foreach (e : edges)
	{
		ymax = math::max(ymax, e.y1);
		xmin = math::min(xmin, math::min(e.x0, e.x1));
		xmax = math::max(xmax, math::max(e.x0, e.x1));
	}
	int ry0 = (int)math::max(0.0f, math::floor(ymin));
	int ry1 = (int)math::min((float)height, math::ceil(ymax));
	int bx0 = (int)math::max(0.0f, math::floor(xmin));
	int bx1 = (int)math::min((float)width, math::ceil(xmax) + 1);
	if (ry0 >= ry1 || bx0 >= bx1) return;
	mask.x0 = bx0;
	mask.x1 = bx1;
	mask.y0 = ry0;
	mask.y1 = ry1;
	float[] acc = mem::temp_array(float, (sz)width + 2);
	float[] delta = mem::temp_array(float, (sz)width + 2);
	List{sz} active;
	active.init(tmem);
	List{Crossing} xs;
	xs.init(tmem);
	sz next_edge = 0;
	float w = 1.0f / SUBSAMPLES;
	for (int y = ry0; y < ry1; y++)
	{
		for (int x = bx0; x <= bx1 && x < width + 2; x++) { acc[x] = 0; delta[x] = 0; }
		for (int k = 0; k < SUBSAMPLES; k++)
		{
			float sy = y + (k + 0.5f) / SUBSAMPLES;
			while (next_edge < edges.len && edges[next_edge].y0 <= sy) active.push(next_edge++);
			xs.clear();
			for (sz i = 0; i < active.len();)
			{
				Edge* e = &edges[active[i]];
				if (e.y1 <= sy)
				{
					active[i] = active[^1];
					(void)active.pop();
					continue;
				}
				i++;
				if (e.y0 > sy) continue;
				xs.push({ e.x0 + (sy - e.y0) * e.slope, e.dir });
			}
			// Insertion sort by x.
			for (sz i = 1; i < xs.len(); i++)
			{
				Crossing c = xs[i];
				sz j = i;
				while (j > 0 && xs[j - 1].x > c.x) { xs[j] = xs[j - 1]; j--; }
				xs[j] = c;
			}
			int wind = 0;
			for (sz i = 0; i + 1 < xs.len(); i++)
			{
				wind += xs[i].dir;
				bool inside = evenodd ? (wind & 1) != 0 : wind != 0;
				if (inside) add_span(acc, delta, xs[i].x, xs[i + 1].x, w, width);
			}
		}
		float run = 0;
		float[] row = mask.cov[(sz)y * width:width];
		for (int x = bx0; x < bx1; x++)
		{
			run += delta[x];
			row[x] = math::min(1.0f, run + acc[x]);
		}
	}
}

<* Premultiplied paint color at a pixel. *>
struct PaintCtx @private
{
	Paint paint;
	float[<4>] solid;
	Gradient* grad;
	Stop[] stops;
	Transform inv;  // pixel -> gradient space
}

fn float[<4>] stop_color(Stop s) @private
	=> { s.rgb.r / 255.0f * s.opacity, s.rgb.g / 255.0f * s.opacity, s.rgb.b / 255.0f * s.opacity, s.opacity };

fn float[<4>] PaintCtx.at(&self, float px, float py)
{
	if (self.paint.kind == COLOR) return self.solid;
	Gradient* g = self.grad;
	Vec2 p = self.inv.apply({ px, py });
	float t;
	if (!g.radial)
	{
		Vec2 d = g.p2 - g.p1;
		float l2 = dot(d, d);
		t = l2 > 0 ? dot(p - g.p1, d) / l2 : 0;
	}
	else
	{
		// Circles from the focal point (radius 0) to the center circle (radius r).
		Vec2 cd = g.p1 - g.p2;
		Vec2 pd = p - g.p2;
		float a = dot(cd, cd) - g.r * g.r;
		float b = dot(pd, cd);
		float c = dot(pd, pd);
		if (math::abs(a) < 1e-9f)
		{
			t = b != 0 ? c / (2 * b) : 0;
		}
		else
		{
			float disc = b * b - a * c;
			t = disc >= 0 ? (b - math::sqrt(disc)) / a : 0;
		}
	}
	switch (g.spread)
	{
		case PAD: t = clamp01(t);
		case REPEAT: t = t - math::floor(t);
		case REFLECT:
			t = math::abs(t) % 2.0f;
			if (t > 1) t = 2 - t;
	}
	Stop[] s = self.stops;
	float[<4>] col;
	if (t <= s[0].offset)
	{
		col = stop_color(s[0]);
	}
	else if (t >= s[^1].offset)
	{
		col = stop_color(s[^1]);
	}
	else
	{
		sz i = 1;
		while (i < s.len - 1 && s[i].offset < t) i++;
		Stop s0 = s[i - 1];
		Stop s1 = s[i];
		float span = s1.offset - s0.offset;
		float f = span > 0 ? (t - s0.offset) / span : 1;
		// Interpolate straight colors, then premultiply.
		float[<4>] c0 = { s0.rgb.r / 255.0f, s0.rgb.g / 255.0f, s0.rgb.b / 255.0f, s0.opacity };
		float[<4>] c1 = { s1.rgb.r / 255.0f, s1.rgb.g / 255.0f, s1.rgb.b / 255.0f, s1.opacity };
		float[<4>] m = c0 + (c1 - c0) * f;
		col = { m.r * m.a, m.g * m.a, m.b * m.a, m.a };
	}
	return col * self.paint.opacity;
}

fn void? Tree.composite(&self, Paint paint, Transform path_to_px, Mask* mask, float[] layer, int width)
{
	if (mask.x0 >= mask.x1) return;
	PaintCtx ctx = { .paint = paint };
	if (paint.kind == COLOR)
	{
		float o = paint.opacity;
		ctx.solid = { paint.rgb.r / 255.0f * o, paint.rgb.g / 255.0f * o, paint.rgb.b / 255.0f * o, o };
	}
	else
	{
		ctx.grad = &self.gradients[paint.gradient];
		ctx.stops = self.stops.array_view()[ctx.grad.stop_start : ctx.grad.stop_end - ctx.grad.stop_start];
		ctx.inv = path_to_px.mul(ctx.grad.transform).invert()!;
	}
	for (int y = mask.y0; y < mask.y1; y++)
	{
		for (int x = mask.x0; x < mask.x1; x++)
		{
			sz i = (sz)y * width + x;
			float cov = mask.cov[i];
			if (cov <= 0) continue;
			mask.cov[i] = 0;
			float[<4>] src = ctx.at(x + 0.5f, y + 0.5f) * cov;
			float[<4>]* dst = (float[<4>]*)&layer[i * 4];
			*dst = src + *dst * (1 - src.a);
		}
	}
}

<*
 Render the tree into premultiplied RGBA8 pixels of `size` (Rust: `resvg::render`),
 with `transform` from the SVG's own pixels (see `size`) to the output pixels.
 The pixels are drawn over what `rgba` already holds.

 @require rgba.len >= size[0] * size[1] * 4 : "rgba too small"
*>
fn void Tree.render(&self, Transform transform, sz[<2>] size, char[] rgba) => @pool()
{
	int width = (int)size[0];
	int height = (int)size[1];
	sz n = (sz)width * height;
	if (n == 0) return;
	List{float[]} layers;
	layers.init(tmem);
	float[] base = mem::temp_array(float, n * 4);
	for (sz i = 0; i < n * 4; i++) base[i] = rgba[i] / 255.0f;
	layers.push(base);
	List{float} opacities;
	opacities.init(tmem);
	Mask mask = { .cov = mem::temp_array(float, n) };
	Transform root = transform.mul(self.view);
	List{Edge} edges;
	edges.init(tmem);
	foreach (&node : self.nodes)
	{
		switch (node.kind)
		{
			case GROUP_START:
				layers.push(mem::temp_array(float, n * 4));
				opacities.push(node.opacity);
			case GROUP_END:
				if (layers.len() < 2) break;
				float[] top = layers.pop()!!;
				float o = opacities.pop()!!;
				float[] below = layers[^1];
				for (sz i = 0; i < n; i++)
				{
					float[<4>] src = *(float[<4>]*)&top[i * 4] * o;
					float[<4>]* dst = (float[<4>]*)&below[i * 4];
					*dst = src + *dst * (1 - src.a);
				}
			case PATH:
				float[] layer = layers[^1];
				Transform t = root.mul(node.transform);
				PathCmd[] cmds = self.cmds.array_view()[node.cmd_start : node.cmd_end - node.cmd_start];
				if (node.fill.kind != NONE)
				{
					Polylines pl;
					pl.pts.init(tmem);
					pl.subs.init(tmem);
					flatten(cmds, t, TOLERANCE, &pl);
					edges.clear();
					foreach (sp : pl.subs)
					{
						for (sz i = sp.start; i < sp.end; i++)
						{
							add_edge(&edges, pl.pts[i], pl.pts[i + 1 < sp.end ? i + 1 : sp.start]);
						}
					}
					rasterize(edges.array_view(), node.evenodd, width, height, &mask);
					(void)self.composite(node.fill, t, &mask, layer, width);
				}
				if (node.stroke.kind != NONE)
				{
					float scale = t.max_scale();
					if (!(scale > 0)) break;
					float tol = TOLERANCE / scale;
					Polylines pl;
					pl.pts.init(tmem);
					pl.subs.init(tmem);
					flatten(cmds, IDENTITY, tol, &pl);
					if (node.dash_end > node.dash_start)
					{
						Polylines dashed;
						dashed.pts.init(tmem);
						dashed.subs.init(tmem);
						dash(&pl, self.dashes.array_view()[node.dash_start : node.dash_end - node.dash_start], node.dash_offset, &dashed);
						pl = dashed;
					}
					Polys outline;
					outline.pts.init(tmem);
					outline.ends.init(tmem);
					foreach (sp : pl.subs)
					{
						stroke_polyline(&outline, t, pl.pts.array_view()[sp.start : sp.end - sp.start], sp.closed, node, tol);
					}
					edges.clear();
					outline.to_edges(&edges);
					rasterize(edges.array_view(), false, width, height, &mask);
					(void)self.composite(node.stroke, t, &mask, layer, width);
				}
		}
	}
	// Unbalanced groups (cannot happen for parsed trees): flatten them anyway.
	while (layers.len() > 1)
	{
		float[] top = layers.pop()!!;
		float[] below = layers[^1];
		for (sz i = 0; i < n * 4; i++) below[i] = top[i] + below[i] * (1 - top[i / 4 * 4 + 3]);
	}
	for (sz i = 0; i < n * 4; i++) rgba[i] = (char)(math::clamp(base[i], 0.0f, 1.0f) * 255 + 0.5f);
}

<*
 Render the tree into a new premultiplied `ColorImage` of `size` pixels, scaling the SVG to fill it.

 @return? UNSUPPORTED_SVG : "the size is empty or too large"
*>
fn epaint::ColorImage? Tree.render_image(&self, Allocator allocator, sz[<2>] size)
{
	if (size[0] == 0 || size[1] == 0 || (ulong)size[0] * (ulong)size[1] > MAX_PIXELS) return UNSUPPORTED_SVG~;
	ColorImage image = color_image::filled(allocator, size, { 0, 0, 0, 0 });
	self.render(from_scale(size[0] / self.size.x, size[1] / self.size.y), size, image.as_raw_mut());
	return image;
}

<* Constructors of `Tree` (Rust: `usvg::Tree::...`). *>
module egui_extras::svg::tree;
import egui_extras::svg;

<*
 Parse an SVG (or gzip-compressed SVGZ) file. Rust: `usvg::Tree::from_data`.
 Free the result with `Tree.free`.

 @param allocator : `Allocator of the tree.`
 @param data : `The SVG file.`
 @param options : `Units and default size.`
 @return? svg::INVALID_SVG, svg::UNSUPPORTED_SVG
*>
fn Tree? from_data(Allocator allocator, char[] data, Options options = svg::DEFAULT_OPTIONS)
{
	Tree tree;
	tree.nodes.init(allocator);
	tree.cmds.init(allocator);
	tree.gradients.init(allocator);
	tree.stops.init(allocator);
	tree.dashes.init(allocator);
	if (allocator == tmem)
	{
		if (catch err = tree.parse_into(data, &options)) return err~;
		return tree;
	}
	fault failed;
	@pool()
	{
		if (catch err = tree.parse_into(data, &options)) failed = err;
	};
	if (failed)
	{
		tree.free();
		return failed~;
	}
	return tree;
}
