<*
 Plot coordinates and bounds (egui_plot/src/bounds.rs): `PlotPoint`, `PlotBounds` and the link-group /
 bounds-modification bookkeeping used by `Plot`.
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse;

<*
 A point coordinate in the plot, in f64 for accuracy (e.g. unix time on x): `.x` goes from left to right, `.y`
 from bottom to top (inverse of everything else in egui). `.x` is often something monotonically increasing, such
 as time, but doesn't have to be. Rust: `PlotPoint`.
*>
alias PlotPoint = double[<2>];

<* The point as a `Pos2` (lossy). Rust: `PlotPoint::to_pos2`. *>
fn Pos2 PlotPoint.to_pos2(self) => (Pos2)self;
<* The point as a `Vec2` (lossy). Rust: `PlotPoint::to_vec2`. *>
fn Vec2 PlotPoint.to_vec2(self) => (Vec2)self;

<*
 2D bounding box of f64 precision: the range of data values we show. Rust: `PlotBounds`.
 The fields are `min_` / `max_` (`[x, y]`) because Rust's accessors `min()` / `max()` share their names.
*>
struct PlotBounds
{
	double[<2>] min_;  // [x, y] lower corner
	double[<2>] max_;  // [x, y] upper corner
}

<* Inverted bounds: extending them gives the bounds of the data. Rust: `PlotBounds::NOTHING`. *>
const PlotBounds NOTHING = { { double::inf, double::inf }, { -double::inf, -double::inf } };

<* The lower corner `[x, y]`. Rust: `PlotBounds::min`. *>
fn double[<2>] PlotBounds.min(&self) => self.min_;
<* The upper corner `[x, y]`. Rust: `PlotBounds::max`. *>
fn double[<2>] PlotBounds.max(&self) => self.max_;

<* Is `v` neither infinite nor NaN? *>
fn bool is_finite_f64(double v) @private => !math::is_nan(v) && !math::is_inf(v);

<* All four values are finite. Rust: `PlotBounds::is_finite`. *>
fn bool PlotBounds.is_finite(&self) => self.is_finite_x() && self.is_finite_y();
<* Both x values are finite. Rust: `PlotBounds::is_finite_x`. *>
fn bool PlotBounds.is_finite_x(&self) => is_finite_f64(self.min_.x) && is_finite_f64(self.max_.x);
<* Both y values are finite. Rust: `PlotBounds::is_finite_y`. *>
fn bool PlotBounds.is_finite_y(&self) => is_finite_f64(self.min_.y) && is_finite_f64(self.max_.y);
<* Finite with a positive width and height. Rust: `PlotBounds::is_valid`. *>
fn bool PlotBounds.is_valid(&self) => self.is_finite() && self.width() > 0.0 && self.height() > 0.0;
<* Finite x with a positive width. Rust: `PlotBounds::is_valid_x`. *>
fn bool PlotBounds.is_valid_x(&self) => self.is_finite_x() && self.width() > 0.0;
<* Finite y with a positive height. Rust: `PlotBounds::is_valid_y`. *>
fn bool PlotBounds.is_valid_y(&self) => self.is_finite_y() && self.height() > 0.0;
<* Size along x. Rust: `PlotBounds::width`. *>
fn double PlotBounds.width(&self) => self.max_.x - self.min_.x;
<* Size along y. Rust: `PlotBounds::height`. *>
fn double PlotBounds.height(&self) => self.max_.y - self.min_.y;
<* The center point. Rust: `PlotBounds::center`. *>
fn PlotPoint PlotBounds.center(&self) => (self.min_ + self.max_) * 0.5;

<* Expand to include the given point. Rust: `PlotBounds::extend_with`. *>
fn void PlotBounds.extend_with(&self, PlotPoint value)
{
	self.extend_with_x(value.x);
	self.extend_with_y(value.y);
}
<* Expand to include the given x coordinate. Rust: `PlotBounds::extend_with_x`. *>
fn void PlotBounds.extend_with_x(&self, double x)
{
	self.min_.x = math::min(self.min_.x, x);
	self.max_.x = math::max(self.max_.x, x);
}
<* Expand to include the given y coordinate. Rust: `PlotBounds::extend_with_y`. *>
fn void PlotBounds.extend_with_y(&self, double y)
{
	self.min_.y = math::min(self.min_.y, y);
	self.max_.y = math::max(self.max_.y, y);
}

<* Clamp to finite values; NaN becomes 0. *>
fn void PlotBounds.clamp_to_finite(&self)
{
	foreach (&v : self.min_) *v = math::is_nan(*v) ? 0.0 : math::clamp(*v, -double::max, double::max);
	foreach (&v : self.max_) *v = math::is_nan(*v) ? 0.0 : math::clamp(*v, -double::max, double::max);
}

<* Grow x by `pad` on both sides (ignored unless finite). Rust: `PlotBounds::expand_x`. *>
fn void PlotBounds.expand_x(&self, double pad)
{
	if (!is_finite_f64(pad)) return;
	self.min_.x -= pad;
	self.max_.x += pad;
	self.clamp_to_finite();
}
<* Grow y by `pad` on both sides (ignored unless finite). Rust: `PlotBounds::expand_y`. *>
fn void PlotBounds.expand_y(&self, double pad)
{
	if (!is_finite_f64(pad)) return;
	self.min_.y -= pad;
	self.max_.y += pad;
	self.clamp_to_finite();
}
<* Union along x with `other`. Rust: `PlotBounds::merge_x`. *>
fn void PlotBounds.merge_x(&self, PlotBounds other)
{
	self.min_.x = math::min(self.min_.x, other.min_.x);
	self.max_.x = math::max(self.max_.x, other.max_.x);
}
<* Union along y with `other`. Rust: `PlotBounds::merge_y`. *>
fn void PlotBounds.merge_y(&self, PlotBounds other)
{
	self.min_.y = math::min(self.min_.y, other.min_.y);
	self.max_.y = math::max(self.max_.y, other.max_.y);
}
<* Take the x range of `other`. Rust: `PlotBounds::set_x`. *>
fn void PlotBounds.set_x(&self, PlotBounds other)
{
	self.min_.x = other.min_.x;
	self.max_.x = other.max_.x;
}
<* Set the x range from a center and width. Rust: `PlotBounds::set_x_center_width`. *>
fn void PlotBounds.set_x_center_width(&self, double x, double width)
{
	self.min_.x = x - width / 2.0;
	self.max_.x = x + width / 2.0;
}
<* Take the y range of `other`. Rust: `PlotBounds::set_y`. *>
fn void PlotBounds.set_y(&self, PlotBounds other)
{
	self.min_.y = other.min_.y;
	self.max_.y = other.max_.y;
}
<* Set the y range from a center and height. Rust: `PlotBounds::set_y_center_height`. *>
fn void PlotBounds.set_y_center_height(&self, double y, double height)
{
	self.min_.y = y - height / 2.0;
	self.max_.y = y + height / 2.0;
}
<* Union with `other`. Rust: `PlotBounds::merge`. *>
fn void PlotBounds.merge(&self, PlotBounds other)
{
	self.min_ = math::min(self.min_, other.min_);
	self.max_ = math::max(self.max_, other.max_);
}
<* Move along x (ignored unless finite). Rust: `PlotBounds::translate_x`. *>
fn void PlotBounds.translate_x(&self, double delta)
{
	if (!is_finite_f64(delta)) return;
	self.min_.x += delta;
	self.max_.x += delta;
	self.clamp_to_finite();
}
<* Move along y (ignored unless finite). Rust: `PlotBounds::translate_y`. *>
fn void PlotBounds.translate_y(&self, double delta)
{
	if (!is_finite_f64(delta)) return;
	self.min_.y += delta;
	self.max_.y += delta;
	self.clamp_to_finite();
}
<* Move by `(dx, dy)`. Rust: `PlotBounds::translate((dx, dy))`. *>
fn void PlotBounds.translate(&self, double dx, double dy)
{
	self.translate_x(dx);
	self.translate_y(dy);
}
<* Divide the size by `zoom_factor` (> 1 zooms in), keeping `center` fixed. Rust: `PlotBounds::zoom`. *>
fn void PlotBounds.zoom(&self, Vec2 zoom_factor, PlotPoint center)
{
	double[<2>] factor = (double[<2>])zoom_factor;
	self.min_ = center + (self.min_ - center) / factor;
	self.max_ = center + (self.max_ - center) / factor;
}
<* Grow x by `margin_fraction.x` of the width on both sides. Rust: `PlotBounds::add_relative_margin_x`. *>
fn void PlotBounds.add_relative_margin_x(&self, Vec2 margin_fraction)
	=> self.expand_x((double)margin_fraction.x * math::max(self.width(), 0.0));
<* Grow y by `margin_fraction.y` of the height on both sides. Rust: `PlotBounds::add_relative_margin_y`. *>
fn void PlotBounds.add_relative_margin_y(&self, Vec2 margin_fraction)
	=> self.expand_y((double)margin_fraction.y * math::max(self.height(), 0.0));
<* The x range as `{ min, max }`. Rust: `PlotBounds::range_x`. *>
fn double[2] PlotBounds.range_x(&self) => { self.min_.x, self.max_.x };
<* The y range as `{ min, max }`. Rust: `PlotBounds::range_y`. *>
fn double[2] PlotBounds.range_y(&self) => { self.min_.y, self.max_.y };
<* Make x symmetric around 0. Rust: `PlotBounds::make_x_symmetrical`. *>
fn void PlotBounds.make_x_symmetrical(&self)
{
	double x_abs = math::max(math::abs(self.min_.x), math::abs(self.max_.x));
	self.min_.x = -x_abs;
	self.max_.x = x_abs;
}
<* Make y symmetric around 0. Rust: `PlotBounds::make_y_symmetrical`. *>
fn void PlotBounds.make_y_symmetrical(&self)
{
	double y_abs = math::max(math::abs(self.min_.y), math::abs(self.max_.y));
	self.min_.y = -y_abs;
	self.max_.y = y_abs;
}

// ---------------------------------------------------------------------------
// Link groups and bounds modifications

<* Bounds shared by the plots of an axis link group. Rust: `LinkedBounds`. *>
struct LinkedBounds
{
	PlotBounds bounds;  // the shared bounds
	Vec2b auto_bounds;  // the shared auto-bounds state
}

<* Maximum number of axis link groups (Rust uses an unbounded HashMap). *>
const usz MAX_LINK_GROUPS = 64;

<* One entry of `BoundsLinkGroups`. *>
struct BoundsLinkGroup
{
	Id id;  // the group id
	LinkedBounds linked;  // its bounds
}

<*
 The bounds of every axis link group, stored in egui memory under `Id::NULL`. Rust: `BoundsLinkGroups`
 (a `HashMap<Id, LinkedBounds>`; here a fixed table of `MAX_LINK_GROUPS` so it needs no freeing).
*>
struct BoundsLinkGroups
{
	BoundsLinkGroup[MAX_LINK_GROUPS] groups;  // the entries
	usz len;  // number of entries in use
}

<*
 The bounds of group `id`. Rust: `HashMap::get`.
 @return? NOT_FOUND
*>
fn LinkedBounds*? BoundsLinkGroups.get(&self, Id id)
{
	foreach (&g : self.groups[:self.len]) if (g.id == id) return &g.linked;
	return NOT_FOUND~;
}
<* Set the bounds of group `id` (the oldest group is dropped when the table is full). Rust: `HashMap::insert`. *>
fn void BoundsLinkGroups.insert(&self, Id id, LinkedBounds linked)
{
	if (try existing = self.get(id))
	{
		*existing = linked;
		return;
	}
	if (self.len == MAX_LINK_GROUPS)
	{
		for (usz i = 1; i < self.len; i++) self.groups[i - 1] = self.groups[i];
		self.len--;
	}
	self.groups[self.len++] = { id, linked };
}
<* Forget group `id`. Rust: `HashMap::remove`. *>
fn void BoundsLinkGroups.remove(&self, Id id)
{
	foreach (usz i, &g : self.groups[:self.len])
	{
		if (g.id != id) continue;
		for (usz j = i + 1; j < self.len; j++) self.groups[j - 1] = self.groups[j];
		self.len--;
		return;
	}
}

<* The kind of a `BoundsModification`. *>
enum BoundsModificationKind : char
{
	SET_X,        // set the x range to `range`
	SET_Y,        // set the y range to `range`
	TRANSLATE,    // move by `delta`
	AUTO_BOUNDS,  // set the auto-bounds state to `auto_bounds`
	ZOOM,         // zoom by `zoom_factor` around `center`
}

<*
 A user-requested change of the plot bounds, collected while building the plot and applied later at the right
 time, as other modifications need to happen first.
 Rust: `BoundsModification` (an enum with data; here a tagged struct).
*>
struct BoundsModification
{
	BoundsModificationKind kind;  // which variant
	double[2] range;  // SET_X / SET_Y: `{ start, end }`
	Vec2 delta;  // TRANSLATE
	Vec2b auto_bounds;  // AUTO_BOUNDS
	Vec2 zoom_factor;  // ZOOM
	PlotPoint center;  // ZOOM
}

<* Constructors of `PlotPoint` (Rust: `PlotPoint::...`). *>
module egui_plot::plot_point;
import egui_plot;

<* A point. Rust: `PlotPoint::new(x, y)`. *>
fn PlotPoint new(double x, double y) => { x, y };

<* Constructors and constants of `PlotBounds` (Rust: `PlotBounds::...`). *>
module egui_plot::plot_bounds;
import egui_plot;

<* Inverted bounds: extending them gives the bounds of the data. Rust: `PlotBounds::NOTHING`. *>
const PlotBounds NOTHING = egui_plot::NOTHING;
<* Bounds from the two corners. Rust: `PlotBounds::from_min_max`. *>
fn PlotBounds from_min_max(double[<2>] min, double[<2>] max) => { min, max };
<* `[-half_extent, half_extent]` on both axes. Rust: `PlotBounds::new_symmetrical`. *>
fn PlotBounds new_symmetrical(double half_extent) => { { -half_extent, -half_extent }, { half_extent, half_extent } };
