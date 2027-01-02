<*
 Colors (egui_plot/src/colors.rs) and the cursor type (egui_plot/src/cursor.rs).
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse;

<* Color of crosshair rulers. *>
fn Color32 rulers_color(Ui* ui) @private
	=> ui.style.visuals.dark_mode ? color32::from_gray(100).additive() : color32::from_black_alpha(180);

<* A thicker stroke and a stronger fill, for highlighted elements. Rust: `highlighted_color`. *>
fn void highlighted_color(Stroke* stroke, Color32* fill) @private
{
	stroke.width *= 2.0f;
	Rgba f = fill.to_rgba();
	if (f.is_additive())
	{
		f = f * 1.3f;   // slightly brighter
	}
	else
	{
		float fill_alpha = math::min(2.0f * f.a, 1.0f);   // more opaque
		f = f.to_opaque().multiply(fill_alpha);
	}
	*fill = f.to_color32();
}

<* Default fill alpha of lines, polygons and filled areas. Rust: `DEFAULT_FILL_ALPHA`. *>
const float DEFAULT_FILL_ALPHA = 0.05f;

<* Default base colors, used by the heatmap palette. Rust: `BASE_COLORS`. *>
const Color32[10] BASE_COLORS = {
	{ 48, 18, 59, 255 },
	{ 35, 106, 141, 255 },
	{ 30, 160, 140, 255 },
	{ 88, 200, 98, 255 },
	{ 164, 223, 39, 255 },
	{ 228, 223, 14, 255 },
	{ 250, 187, 13, 255 },
	{ 246, 135, 8, 255 },
	{ 213, 68, 2, 255 },
	{ 122, 4, 2, 255 },
};

<* The text color faded by a 0-1 strength. Rust: `color_from_strength`. *>
fn Color32 color_from_strength(Ui* ui, float strength)
	=> ui.style.visuals.text_color().gamma_multiply(math::sqrt(strength));

<* The kind of a `Cursor`. *>
enum CursorKind : char
{
	HORIZONTAL,  // horizontal line at `y`
	VERTICAL,    // vertical line at `x`
}

<* A vertical or horizontal cursor line in plot coordinates. Rust: `Cursor` (enum with data). *>
struct Cursor
{
	CursorKind kind;  // which line
	union
	{
		double y;  // HORIZONTAL: y-coordinate of the line
		double x;  // VERTICAL: x-coordinate of the line
	}
}

<* Maximum number of plots per cursor link group and cursors per plot frame. *>
const usz MAX_LINKED_CURSOR_FRAMES = 32;
<* Maximum number of cursors one plot frame shares. *>
const usz MAX_FRAME_CURSORS = 16;
<* Maximum number of cursor link groups. *>
const usz MAX_CURSOR_GROUPS = 32;

<* The cursors drawn by one plot in one frame. Rust: `PlotFrameCursors` (crate-private). *>
struct PlotFrameCursors @private
{
	Id id;
	Cursor[MAX_FRAME_CURSORS] cursors;
	usz len;
}

<* The frames of one cursor link group. *>
struct CursorLinkGroup @private
{
	Id id;
	PlotFrameCursors[MAX_LINKED_CURSOR_FRAMES] frames;
	usz len;
}

<* All cursor link groups, in egui memory under `Id::NULL`. Rust: `CursorLinkGroups` (fixed tables here). *>
struct CursorLinkGroups @private
{
	CursorLinkGroup[MAX_CURSOR_GROUPS] groups;
	usz len;
}

<* The group `id`, created if missing. *>
fn CursorLinkGroup* CursorLinkGroups.entry(&self, Id id)
{
	for (usz i = 0; i < self.len; i++) if (self.groups[i].id == id) return &self.groups[i];
	if (self.len == MAX_CURSOR_GROUPS)
	{
		for (usz i = 1; i < self.len; i++) self.groups[i - 1] = self.groups[i];
		self.len--;
	}
	self.groups[self.len] = { .id = id };
	return &self.groups[self.len++];
}

<* Remove the first `n` frames. *>
fn void CursorLinkGroup.drain(&self, usz n)
{
	if (n > self.len) n = self.len;
	for (usz i = n; i < self.len; i++) self.frames[i - n] = self.frames[i];
	self.len -= n;
}

<* Append a frame (dropping the oldest when full). *>
fn void CursorLinkGroup.push(&self, Id id, Cursor[] cursors)
{
	if (self.len == MAX_LINKED_CURSOR_FRAMES) self.drain(1);
	PlotFrameCursors* f = &self.frames[self.len++];
	f.id = id;
	f.len = math::min((usz)cursors.len, MAX_FRAME_CURSORS);
	for (usz i = 0; i < f.len; i++) f.cursors[i] = cursors[i];
}
