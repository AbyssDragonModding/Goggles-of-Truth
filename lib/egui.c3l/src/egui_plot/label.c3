<*
 Hover labels (egui_plot/src/label.rs) and geometry helpers (egui_plot/src/math.rs).
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse;

<*
 Format a number so that it shows at least one decimal unless it is an integer (then none).
 Rust: `format_number`. The string is allocated with `allocator`.
*>
fn String format_number(double number, usz num_decimals, Allocator allocator = tmem)
{
	bool is_integral = (double)(long)number == number;
	if (is_integral) return string::format(allocator, "%.0f", number);
	return string::format(allocator, "%.*f", (int)math::max(num_decimals, (usz)1), number);
}

<* The kind of a `HoverPosition`. *>
enum HoverPositionKind : char
{
	NEAR_DATA_POINT,  // the pointer is near a data point of an item
	ELSEWHERE,        // anywhere else
}

<* Where the cursor is in a plot, for hover labels. Rust: `HoverPosition` (enum with data). *>
struct HoverPosition
{
	HoverPositionKind kind;  // which variant
	String plot_name;  // NEAR_DATA_POINT: name of the item whose data point is nearest
	PlotPoint position;  // NEAR_DATA_POINT: the data point; ELSEWHERE: the position under the pointer
	sz index;  // NEAR_DATA_POINT: index of the data point in its item
}

<*
 Custom hover label: return the text, or any fault for no label. Strings must outlive the frame (use `tmem`).
 Rust: `LabelFormatterFn` (`Fn(&HoverPosition) -> Option<String>`).
*>
alias LabelFormatterFn = fn String?(HoverPosition* pos, void* user);

<* No label (returned by label formatters that show nothing). *>
excuse NO_LABEL;

<* Optional label formatter for customizing hover labels: a function with its user data. Rust: `LabelFormatter` (`Box<LabelFormatterFn>`). *>
struct LabelFormatter
{
	LabelFormatterFn func;  // the formatter
	void* user;  // passed to `func`
}

<* Shows the x and y coordinates with 3 decimals. Rust: `default_label_formatter`. *>
fn String? default_label_formatter(HoverPosition* pos, void* user = null)
{
	if (pos.kind == NEAR_DATA_POINT)
	{
		return string::tformat("%s\nx = %.3f\ny = %.3f", pos.plot_name, pos.position.x, pos.position.y);
	}
	return string::tformat("x = %.3f\ny = %.3f", pos.position.x, pos.position.y);
}

// ---------------------------------------------------------------------------
// math.rs

<* The segment `p1`-`p2` does not cross the horizontal line. *>
excuse NO_INTERSECTION;

<*
 The x-coordinate where the segment from `p1` to `p2` crosses the horizontal line at `y`. Rust: `y_intersection`.
 @return? NO_INTERSECTION
*>
fn float? y_intersection(Pos2 p1, Pos2 p2, float y)
{
	if ((p1.y > y && p2.y < y) || (p1.y < y && p2.y > y))
	{
		return ((y * (p1.x - p2.x)) - (p1.x * p2.y - p1.y * p2.x)) / (p1.y - p2.y);
	}
	return NO_INTERSECTION~;
}

<* Squared distance from `p` to the segment `ab[0]`-`ab[1]`. Rust: `dist_sq_to_segment`. *>
fn float dist_sq_to_segment(Pos2 p, Pos2[2] ab)
{
	Pos2 a = ab[0];
	Vec2 d = ab[1] - a;
	float len_sq = d.length_sq();
	if (len_sq == 0.0f) return (p - a).length_sq();
	float t = math::clamp(d.dot(p - a) / len_sq, 0.0f, 1.0f);
	Pos2 closest = a + d * t;
	return (p - closest).length_sq();
}

<* No element (empty item). *>
excuse NO_ELEMENT;

<*
 The rectangle element (anything with `bounds_min()` / `bounds_max()`, e.g. `Bar`, `BoxElem`) nearest to
 `point`. Rust: `find_closest_rect`.
 @return? NO_ELEMENT
*>
macro ClosestElem? find_closest_rect(rects, Pos2 point, PlotTransform* transform)
{
	bool found = false;
	ClosestElem best;
	foreach (i, &r : rects)
	{
		Rect rect = transform.rect_from_values(r.bounds_min(), r.bounds_max());
		float dist_sq = rect.distance_sq_to_pos(point);
		if (!found || dist_sq < best.dist_sq)
		{
			best = { i, dist_sq };
			found = true;
		}
	}
	if (!found) return NO_ELEMENT~;
	return best;
}
