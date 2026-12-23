<*
 Line styles, orientation and marker shapes (egui_plot/src/aesthetics.rs), plus painting helpers
 (egui_plot/src/utils.rs and ports of epaint's `Shape::dashed_line` / `Shape::dotted_line`).
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list, std::io;

<* The kind of a `LineStyle`. *>
enum LineStyleKind : char
{
	SOLID,   // a solid line
	DOTTED,  // dots `spacing` points apart
	DASHED,  // dashes `length` points long
}

<* Solid, dotted, dashed, etc. Rust: `LineStyle` (enum with data; build with `line_style::...`). *>
struct LineStyle
{
	LineStyleKind kind;  // which variant
	union
	{
		float spacing;  // DOTTED: distance between dots
		float length;   // DASHED: length of a dash
	}
}

<* Equality. Rust: `PartialEq`. *>
fn bool LineStyle.eq(self, LineStyle other)
	=> self.kind == other.kind && (self.kind == SOLID || self.spacing == other.spacing);

<* "Solid", "Dotted(5 px)" or "Dashed(10 px)". Rust: `Display`. *>
fn sz? LineStyle.to_format(&self, Formatter* f) @dynamic
{
	switch (self.kind)
	{
		case SOLID: return f.printf("Solid");
		case DOTTED: return f.printf("Dotted(%s px)", self.spacing);
		case DASHED: return f.printf("Dashed(%s px)", self.length);
	}
}

<*
 Add the shapes of a line through `line` (screen positions) in this style. Rust: `LineStyle::style_line`.
 A `ColorMode.UV` stroke color is honored by solid lines; dotted and dashed lines use its color at the origin,
 like Rust.
*>
fn void LineStyle.style_line(&self, Pos2[] line, PathStroke stroke, bool highlight, List{Shape}* shapes)
{
	Color32 path_stroke_color = stroke.color.kind == SOLID ? stroke.color.solid : stroke.color.color_at({}, { 0, 0 });
	switch (line.len)
	{
		case 0:
			return;
		case 1:
			float radius = stroke.width / 2.0f;
			if (highlight) radius *= math::sqrt(2.0f);
			shapes.push(shape::circle_filled(line[0], radius, path_stroke_color));
			return;
	}
	switch (self.kind)
	{
		case SOLID:
			if (highlight) stroke.width *= 2.0f;
			shapes.push(shape::from(path_shape::line(line, stroke)));
		case DOTTED:
			// The stroke width is used as the radius even though it's not "correct", else the dots get too small.
			float radius = stroke.width;
			if (highlight) radius *= math::sqrt(2.0f);
			foreach (s : shape::dotted_line(line, path_stroke_color, self.spacing, radius)) shapes.push(s);
		case DASHED:
			if (highlight) stroke.width *= 2.0f;
			float golden_ratio = (math::sqrt(5.0f) - 1.0f) / 2.0f;   // 0.61803398875
			foreach (s : shape::dashed_line(line, { stroke.width, path_stroke_color }, self.length, self.length * golden_ratio)) shapes.push(s);
	}
}

<* Per-point color of a line (`Line::gradient_color`). Rust: `Fn(PlotPoint) -> Color32`. *>
alias GradientFn = fn Color32(PlotPoint point, void* user);

<* Whether a plot element is vertically or horizontally oriented. Rust: `Orientation`. *>
enum Orientation : char
{
	VERTICAL,    // the default
	HORIZONTAL,
}

<* Circle, Diamond, Square, Cross, ... Rust: `MarkerShape`. *>
enum MarkerShape : char
{
	CIRCLE,
	DIAMOND,
	SQUARE,
	CROSS,
	PLUS,
	UP,
	DOWN,
	LEFT,
	RIGHT,
	ASTERISK,
}

// ---------------------------------------------------------------------------
// utils.rs and text helpers

<*
 The longest prefix of `name` followed by "..." that fits in `width` (or `name` if it fits, or "" if not even
 one character fits). Rust: `utils::find_name_candidate`.
*>
fn String find_name_candidate(String name, float width, Painter* painter, FontId font_id) @private
{
	if (name.len == 0 || painter.layout_no_wrap(name, font_id, color32::BLACK).size().x <= width) return name;
	Allocator a = painter.ctx.frame_allocator();
	sz chars = epaint::char_count(name);
	String first = string::format(a, "%s...", name[:epaint::byte_index_from_char_index(name, 1)]);
	if (painter.layout_no_wrap(first, font_id, color32::BLACK).size().x > width) return "";
	sz low = 1;
	sz high = chars;
	String best = "";
	while (low <= high)
	{
		sz mid = (low + high) / 2;
		String candidate = string::format(a, "%s...", name[:epaint::byte_index_from_char_index(name, mid)]);
		if (painter.layout_no_wrap(candidate, font_id, color32::BLACK).size().x <= width)
		{
			best = candidate;
			low = mid + 1;
		}
		else
		{
			high = mid - 1;
			if (high == 0) break;
		}
	}
	return best;
}

<*
 Text rotated by `angle` radians (clockwise on screen) around `pivot`, with its galley origin at `pos` before
 rotation, colored `color`. Rust: `TextShape::with_angle`.
*>
fn Shape rotated_text(Pos2 pos, Galley* galley, Color32 color, float angle, Pos2 pivot) @private
{
	Pos2 origin = pivot + rot2::from_angle(angle) * (pos - pivot);
	return shape::from(text_shape::new(origin, galley, color).with_override_text_color(color).with_angle(angle));
}

<* Constructors of `LineStyle` (Rust: `LineStyle::...`). *>
module egui_plot::line_style;
import egui_plot;

<* A solid line. Rust: `LineStyle::Solid`. *>
const LineStyle SOLID = { .kind = SOLID };
<* Dots `spacing` points apart. Rust: `LineStyle::Dotted { spacing }`. *>
fn LineStyle dotted(float spacing) => { .kind = DOTTED, .spacing = spacing };
<* Dashes `length` points long. Rust: `LineStyle::Dashed { length }`. *>
fn LineStyle dashed(float length) => { .kind = DASHED, .length = length };
<* Long dashes (10). Rust: `LineStyle::dashed_loose`. *>
fn LineStyle dashed_loose() => dashed(10.0f);
<* Short dashes (5). Rust: `LineStyle::dashed_dense`. *>
fn LineStyle dashed_dense() => dashed(5.0f);
<* Sparse dots (10). Rust: `LineStyle::dotted_loose`. *>
fn LineStyle dotted_loose() => dotted(10.0f);
<* Dense dots (5). Rust: `LineStyle::dotted_dense`. *>
fn LineStyle dotted_dense() => dotted(5.0f);

<* Constructors of `MarkerShape` (Rust: `MarkerShape::...`). *>
module egui_plot::marker_shape;
import egui_plot;

MarkerShape[*] all_shapes @private = { CIRCLE, DIAMOND, SQUARE, CROSS, PLUS, UP, DOWN, LEFT, RIGHT, ASTERISK };

<* All marker shapes. Rust: `MarkerShape::all`. *>
fn MarkerShape[] all() => all_shapes[..];
