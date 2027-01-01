<*
 The overlay's Map window (egui): the game's map pictures with an icon on each check for its original item, a
 checkmark once it's done, and Link's arrow. Zoom with the wheel or + and -, move with a drag or the arrow keys,
 double-click the ground to see the whole map. Ported from overlay_view.cpp's drawMapWindow.
*>
module goggles::overlay::overlay_view @feat(GOGGLES_OVERLAY_LAYER);

import goggles::overlay::overlay_library;
import egui, epaint, emath, ecolor;
import std::collections::list;
import std::math @norecurse;

// The kinds of a spot's original item (overlay_library's goggles_overlay_map_icon_name; map_layout's MapIconKind)
const CInt MAP_ICON_CHEST @local = 0;
const CInt MAP_ICON_SMALL_KEY @local = 1;
const CInt MAP_ICON_BOSS_KEY @local = 2;
const CInt MAP_ICON_DUNGEON_MAP @local = 3;
const CInt MAP_ICON_COMPASS @local = 4;
const CInt MAP_ICON_HEART_PIECE @local = 5;
const CInt MAP_ICON_HEART_CONTAINER @local = 6;
const CInt MAP_ICON_SKULLTULA @local = 7;
const CInt MAP_ICON_SONG @local = 8;
const CInt MAP_ICON_RUPEE @local = 9;
const CInt MAP_ICON_POT @local = 10;
const CInt MAP_ICON_FAIRY @local = 11;
const CInt MAP_ICON_SHOP @local = 12;
const CInt MAP_ICON_DIG @local = 13;
const CInt MAP_ICON_SCRUB @local = 14;
const CInt MAP_ICON_ITEM @local = 15;
// (16 is a gift: the default below)
const CInt MAP_ICON_GRASS @local = 17;
const CInt MAP_ICON_ROCK @local = 18;
const CInt MAP_ICON_TREE @local = 19;
const CInt MAP_ICON_COW @local = 20;

const CInt MAP_FOLLOW_LINK @local = 0;
const String[3] MAP_FOLLOW_NAMES @local = { "Link", "Last check", "Nothing" };
const float MAP_MIN_ZOOM @local = 1.0f;
const float MAP_MAX_ZOOM @local = 8.0f;
<* Following Link, the map moves only to keep him within this share of the frame from its middle. *>
const float MAP_FOLLOW_RADIUS @local = 0.2f;
const float PI_F @local = 3.14159265f;

<* the shown map's picture *>
bool has_map_texture @local;
TextureHandle map_texture @local;
usz map_texture_index @local = usz::max;
uint map_texture_width @local;
uint map_texture_height @local;
<* the zoom and the picture point in the frame's middle (0..1 across and down) *>
float map_zoom @local = 1.0f;
Vec2 map_view_center @local = { 0.5f, 0.5f };
usz map_view_of_map @local = usz::max;
bool map_view_moved_by_hand @local;
bool map_view_needs_link @local = true;
<* the wheel's turn this frame, in notches (taken from the platform's events before egui gets them) *>
float wheel_notches_this_frame;

<* egui forgot every texture (it was started anew): the map's picture is loaded again when next drawn. *>
fn void forget_map_texture()
{
	has_map_texture = false;
	map_texture_index = usz::max;
}

<* The texture of map `map_index`'s picture, or null when the randomizer's map cache has none. The one shown before
   is freed (egui frees it on the GPU after the frames that drew it). *>
fn TextureHandle* map_texture_of(Context* ctx, usz map_index) @local
{
	if (map_index == map_texture_index) return has_map_texture ? &map_texture : null;
	if (has_map_texture) ctx.free_texture(map_texture);
	has_map_texture = false;
	map_texture_index = map_index;
	char* pixels;
	uint width;
	uint height;
	if (!overlay_library::goggles_overlay_map_pixels(map_index, &pixels, &width, &height)) return null;
	@pool()
	{
		ColorImage? image = color_image::from_rgba_unmultiplied(tmem, { width, height }, pixels[:(usz)width * height * 4]);
		if (catch image) return null;
		map_texture = ctx.load_texture("map", image);
	};
	has_map_texture = true;
	map_texture_width = width;
	map_texture_height = height;
	return &map_texture;
}

macro Color32 color_of(int red, int green, int blue, float alpha) @local => rgba(red, green, blue, alpha);

fn void fill_triangle(Painter* painter, Pos2 a, Pos2 b, Pos2 c, Color32 fill) @local
{
	Pos2[3] corners = { a, b, c };
	painter.convex_polygon(corners[..], fill, epaint::STROKE_NONE);
}

fn void draw_thick_line(Painter* painter, Pos2 from, Pos2 to, Color32 color, float thickness) @local
{
	painter.line_segment(from, to, stroke::new(thickness, color));
}

fn void draw_closed_outline(Painter* painter, Pos2[] points, Color32 color, float thickness) @local
{
	foreach (index, point : points) painter.line_segment(point, points[(index + 1) % points.len], stroke::new(thickness, color));
}

fn void fill_rect(Painter* painter, Pos2 min, Pos2 max, Color32 fill, float rounding = 0.0f) @local
{
	painter.rect_filled(rect::from_min_max(min, max), corner_radius::from_f32(rounding), fill);
}

<* A heart of `size` (its width) centred on `center`: two circles and a point. *>
fn void draw_heart(Painter* painter, Pos2 center, float size, Color32 fill, Color32 outline) @local
{
	float lobe = size * 0.27f;
	Pos2 left = { center.x - lobe, center.y - lobe * 0.6f };
	Pos2 right = { center.x + lobe, center.y - lobe * 0.6f };
	Pos2 point = { center.x, center.y + size * 0.48f };
	Pos2 left_edge = { center.x - size * 0.5f, center.y - lobe * 0.3f };
	Pos2 right_edge = { center.x + size * 0.5f, center.y - lobe * 0.3f };
	painter.circle_filled(left, lobe + 1.0f, outline);
	painter.circle_filled(right, lobe + 1.0f, outline);
	fill_triangle(painter, { left_edge.x - 1.0f, left_edge.y }, { right_edge.x + 1.0f, right_edge.y }, { point.x, point.y + 1.5f }, outline);
	painter.circle_filled(left, lobe, fill);
	painter.circle_filled(right, lobe, fill);
	fill_triangle(painter, left_edge, right_edge, point, fill);
}

<* A key of height `size`: a ring and a shaft with two teeth. *>
fn void draw_key(Painter* painter, Pos2 center, float size, Color32 fill, Color32 outline) @local
{
	float ring = size * 0.2f;
	Pos2 ring_center = { center.x, center.y - size * 0.28f };
	float shaft = math::max(2.0f, size * 0.13f);
	Pos2 shaft_top = { center.x, ring_center.y + ring };
	Pos2 shaft_bottom = { center.x, center.y + size * 0.48f };
	draw_thick_line(painter, shaft_top, shaft_bottom, outline, shaft + 2.0f);
	painter.circle_stroke(ring_center, ring, stroke::new(shaft + 2.0f, outline));
	draw_thick_line(painter, shaft_top, shaft_bottom, fill, shaft);
	painter.circle_stroke(ring_center, ring, stroke::new(shaft, fill));
	draw_thick_line(painter, { center.x, center.y + size * 0.22f }, { center.x + size * 0.22f, center.y + size * 0.22f }, fill, shaft);
	draw_thick_line(painter, { center.x, center.y + size * 0.4f }, { center.x + size * 0.18f, center.y + size * 0.4f }, fill, shaft);
}

<*
 One spot's icon, `size` points across, centred on `center`: a shape and colour for each kind of original item
 (drawn here, not the game's art). `alpha` dims it (Reachable only's unreachable checks).
*>
fn void draw_map_icon(Painter* painter, Pos2 center, float size, CInt icon, float alpha) @local
{
	float half = size * 0.5f;
	Color32 outline = color_of(20, 16, 10, alpha);
	Pos2 top_left = { center.x - half, center.y - half };
	Pos2 bottom_right = { center.x + half, center.y + half };
	switch (icon)
	{
		case MAP_ICON_CHEST:
			Pos2 box_top_left = { center.x - half, center.y - half * 0.6f };
			Pos2 box_bottom_right = { center.x + half, center.y + half * 0.7f };
			fill_rect(painter, { box_top_left.x - 1, box_top_left.y - 1 }, { box_bottom_right.x + 1, box_bottom_right.y + 1 }, outline, 2.0f);
			fill_rect(painter, box_top_left, box_bottom_right, color_of(150, 92, 40, alpha), 2.0f);
			fill_rect(painter, { box_top_left.x, center.y - size * 0.08f }, { box_bottom_right.x, center.y + size * 0.04f }, color_of(236, 190, 70, alpha));
			fill_rect(painter, { center.x - size * 0.08f, center.y - size * 0.12f }, { center.x + size * 0.08f, center.y + size * 0.14f }, color_of(236, 190, 70, alpha));
		case MAP_ICON_SMALL_KEY:
			draw_key(painter, center, size, color_of(200, 205, 215, alpha), outline);
		case MAP_ICON_BOSS_KEY:
			draw_key(painter, center, size * 1.15f, color_of(232, 72, 52, alpha), outline);
		case MAP_ICON_DUNGEON_MAP:
			fill_rect(painter, { top_left.x - 1, top_left.y - 1 }, { bottom_right.x + 1, bottom_right.y + 1 }, outline, 2.0f);
			fill_rect(painter, top_left, bottom_right, color_of(226, 208, 160, alpha), 2.0f);
			for (int line = 1; line <= 3; line++)
			{
				float y = top_left.y + size * (float)line / 4.0f;
				draw_thick_line(painter, { top_left.x + size * 0.18f, y }, { bottom_right.x - size * 0.18f, y }, color_of(60, 90, 160, alpha), 1.5f);
			}
		case MAP_ICON_COMPASS:
			painter.circle_filled(center, half + 1.0f, outline);
			painter.circle_filled(center, half, color_of(210, 214, 222, alpha));
			fill_triangle(painter, { center.x, center.y - half * 0.85f }, { center.x - half * 0.3f, center.y }, { center.x + half * 0.3f, center.y }, color_of(220, 50, 40, alpha));
			fill_triangle(painter, { center.x, center.y + half * 0.85f }, { center.x + half * 0.3f, center.y }, { center.x - half * 0.3f, center.y }, color_of(60, 60, 70, alpha));
		case MAP_ICON_HEART_PIECE:
			draw_heart(painter, center, size, color_of(250, 140, 170, alpha), outline);
		case MAP_ICON_HEART_CONTAINER:
			draw_heart(painter, center, size * 1.15f, color_of(230, 40, 60, alpha), outline);
		case MAP_ICON_SKULLTULA:
			// a gold body with eight legs
			for (int leg = 0; leg < 8; leg++)
			{
				float angle = ((float)leg + 0.5f) * PI_F / 4.0f;
				draw_thick_line(painter, center, { center.x + math::cos(angle) * half, center.y + math::sin(angle) * half }, outline, 2.0f);
			}
			painter.circle_filled(center, size * 0.3f + 1.0f, outline);
			painter.circle_filled(center, size * 0.3f, color_of(250, 210, 60, alpha));
		case MAP_ICON_SONG:
			// a note
			Pos2 head = { center.x - size * 0.12f, center.y + size * 0.22f };
			Color32 purple = color_of(180, 120, 240, alpha);
			painter.circle_filled(head, size * 0.24f + 1.0f, outline);
			draw_thick_line(painter, { head.x + size * 0.2f, head.y }, { head.x + size * 0.2f, center.y - half }, outline, 4.0f);
			painter.circle_filled(head, size * 0.24f, purple);
			draw_thick_line(painter, { head.x + size * 0.2f, head.y }, { head.x + size * 0.2f, center.y - half }, purple, 2.0f);
			draw_thick_line(painter, { head.x + size * 0.2f, center.y - half }, { head.x + size * 0.45f, center.y - half * 0.55f }, purple, 2.0f);
		case MAP_ICON_RUPEE:
			Pos2[6] points = {
				{ center.x, center.y - half }, { center.x + half * 0.6f, center.y - half * 0.45f },
				{ center.x + half * 0.6f, center.y + half * 0.45f }, { center.x, center.y + half },
				{ center.x - half * 0.6f, center.y + half * 0.45f }, { center.x - half * 0.6f, center.y - half * 0.45f },
			};
			painter.convex_polygon(points[..], color_of(60, 200, 90, alpha), epaint::STROKE_NONE);
			draw_closed_outline(painter, points[..], outline, 1.5f);
		case MAP_ICON_POT:
			painter.circle_filled({ center.x, center.y + size * 0.08f }, half * 0.85f + 1.0f, outline);
			painter.circle_filled({ center.x, center.y + size * 0.08f }, half * 0.85f, color_of(176, 120, 80, alpha));
			fill_rect(painter, { center.x - size * 0.22f, center.y - half }, { center.x + size * 0.22f, center.y - size * 0.25f }, color_of(120, 76, 46, alpha));
		case MAP_ICON_FAIRY:
			painter.circle_filled({ center.x - size * 0.25f, center.y - size * 0.1f }, size * 0.25f, color_of(170, 220, 255, alpha * 0.9f));
			painter.circle_filled({ center.x + size * 0.25f, center.y - size * 0.1f }, size * 0.25f, color_of(170, 220, 255, alpha * 0.9f));
			painter.circle_filled(center, size * 0.2f + 1.0f, outline);
			painter.circle_filled(center, size * 0.2f, color_of(255, 180, 220, alpha));
		case MAP_ICON_SHOP:
			painter.circle_filled({ center.x, center.y + size * 0.1f }, half * 0.8f + 1.0f, outline);
			painter.circle_filled({ center.x, center.y + size * 0.1f }, half * 0.8f, color_of(80, 130, 220, alpha));
			fill_rect(painter, { center.x - size * 0.15f, center.y - half }, { center.x + size * 0.15f, center.y - size * 0.2f }, color_of(80, 130, 220, alpha));
		case MAP_ICON_DIG:
			fill_triangle(painter, { center.x, center.y - half * 0.7f }, { center.x + half + 1, center.y + half * 0.7f + 1 }, { center.x - half - 1, center.y + half * 0.7f + 1 }, outline);
			fill_triangle(painter, { center.x, center.y - half * 0.55f }, { center.x + half, center.y + half * 0.7f }, { center.x - half, center.y + half * 0.7f }, color_of(130, 90, 50, alpha));
		case MAP_ICON_SCRUB:
			painter.circle_filled(center, half * 0.9f + 1.0f, outline);
			painter.circle_filled(center, half * 0.9f, color_of(110, 150, 60, alpha));
			painter.circle_filled({ center.x, center.y + size * 0.08f }, size * 0.15f, color_of(40, 30, 20, alpha));
		case MAP_ICON_ITEM:
			// a five-pointed star: concave, so drawn as triangles from the centre
			Pos2[10] points;
			for (int corner = 0; corner < 10; corner++)
			{
				float angle = -PI_F / 2.0f + (float)corner * PI_F / 5.0f;
				float radius = corner % 2 == 0 ? half : half * 0.45f;
				points[corner] = { center.x + math::cos(angle) * radius, center.y + math::sin(angle) * radius };
			}
			for (int corner = 0; corner < 10; corner++) fill_triangle(painter, center, points[corner], points[(corner + 1) % 10], color_of(250, 250, 235, alpha));
			draw_closed_outline(painter, points[..], outline, 1.5f);
		case MAP_ICON_GRASS:
			// a tuft of five dry blades fanning up from one root: all outlines first, so no blade's outline crosses
			// another's straw
			Color32 straw = color_of(196, 160, 72, alpha);
			Pos2 root = { center.x, center.y + half * 0.8f };
			Pos2[5] tips = {
				{ center.x - half * 0.9f, center.y - half * 0.15f }, { center.x - half * 0.45f, center.y - half * 0.8f },
				{ center.x, center.y - half }, { center.x + half * 0.45f, center.y - half * 0.8f },
				{ center.x + half * 0.9f, center.y - half * 0.15f },
			};
			foreach (tip : tips) draw_thick_line(painter, root, tip, outline, 4.5f);
			foreach (tip : tips) draw_thick_line(painter, root, tip, straw, 2.5f);
		case MAP_ICON_ROCK:
			// a rounded stone, wider than tall and flatter underneath, with a lighter top
			Pos2[10] points;
			for (int corner = 0; corner < 10; corner++)
			{
				float angle = (float)corner * PI_F / 5.0f;
				float rise = math::sin(angle);
				// the lower half (sin > 0: down the picture) is squashed flatter, so the stone sits on the ground
				float tall = rise > 0 ? half * 0.55f : half * 0.75f;
				points[corner] = { center.x + math::cos(angle) * half, center.y + half * 0.15f + rise * tall };
			}
			painter.convex_polygon(points[..], color_of(150, 148, 140, alpha), epaint::STROKE_NONE);
			painter.circle_filled({ center.x - half * 0.25f, center.y - half * 0.2f }, half * 0.3f, color_of(196, 194, 186, alpha));
			draw_closed_outline(painter, points[..], outline, 1.5f);
		case MAP_ICON_TREE:
			// a round canopy of three leafy lobes on a brown trunk: the outlines first, then the fills over them
			Color32 leaves = color_of(60, 150, 70, alpha);
			Pos2 trunk_top_left = { center.x - size * 0.1f, center.y };
			Pos2 trunk_bottom_right = { center.x + size * 0.1f, center.y + half };
			Pos2[3] lobes = {
				{ center.x - half * 0.45f, center.y - half * 0.15f }, { center.x + half * 0.45f, center.y - half * 0.15f },
				{ center.x, center.y - half * 0.5f },
			};
			float lobe = half * 0.5f;
			fill_rect(painter, { trunk_top_left.x - 1, trunk_top_left.y - 1 }, { trunk_bottom_right.x + 1, trunk_bottom_right.y + 1 }, outline);
			foreach (lobe_center : lobes) painter.circle_filled(lobe_center, lobe + 1.0f, outline);
			fill_rect(painter, trunk_top_left, trunk_bottom_right, color_of(120, 80, 45, alpha));
			foreach (lobe_center : lobes) painter.circle_filled(lobe_center, lobe, leaves);
		case MAP_ICON_COW:
			// a cow's face: two horns, a white head with a black patch, a pink muzzle
			Color32 horn = color_of(236, 226, 196, alpha);
			fill_triangle(painter, { center.x - half * 0.55f, center.y - half * 0.35f }, { center.x - half, center.y - half - 1 }, { center.x - half * 0.2f, center.y - half * 0.6f }, outline);
			fill_triangle(painter, { center.x + half * 0.55f, center.y - half * 0.35f }, { center.x + half, center.y - half - 1 }, { center.x + half * 0.2f, center.y - half * 0.6f }, outline);
			fill_triangle(painter, { center.x - half * 0.55f, center.y - half * 0.4f }, { center.x - half * 0.9f, center.y - half * 0.9f }, { center.x - half * 0.3f, center.y - half * 0.6f }, horn);
			fill_triangle(painter, { center.x + half * 0.55f, center.y - half * 0.4f }, { center.x + half * 0.9f, center.y - half * 0.9f }, { center.x + half * 0.3f, center.y - half * 0.6f }, horn);
			painter.circle_filled({ center.x, center.y - size * 0.05f }, half * 0.72f + 1.0f, outline);
			painter.circle_filled({ center.x, center.y - size * 0.05f }, half * 0.72f, color_of(248, 248, 244, alpha));
			painter.circle_filled({ center.x + half * 0.3f, center.y - half * 0.3f }, half * 0.28f, color_of(40, 36, 34, alpha));
			painter.circle_filled({ center.x, center.y + half * 0.45f }, half * 0.45f + 1.0f, outline);
			painter.circle_filled({ center.x, center.y + half * 0.45f }, half * 0.45f, color_of(240, 160, 170, alpha));
			painter.circle_filled({ center.x - half * 0.17f, center.y + half * 0.45f }, half * 0.08f, outline);
			painter.circle_filled({ center.x + half * 0.17f, center.y + half * 0.45f }, half * 0.08f, outline);
		default:
			// a gift: a speech bubble
			Pos2 bubble_top_left = { center.x - half, center.y - half * 0.8f };
			Pos2 bubble_bottom_right = { center.x + half, center.y + half * 0.4f };
			Color32 orange = color_of(240, 160, 60, alpha);
			fill_rect(painter, { bubble_top_left.x - 1, bubble_top_left.y - 1 }, { bubble_bottom_right.x + 1, bubble_bottom_right.y + 1 }, outline, size * 0.25f);
			fill_rect(painter, bubble_top_left, bubble_bottom_right, orange, size * 0.25f);
			fill_triangle(painter, { center.x - size * 0.2f, bubble_bottom_right.y }, { center.x, bubble_bottom_right.y }, { center.x - size * 0.3f, center.y + half }, orange);
	}
}

<* The small checkmark beside a done check's icon (to its upper right). *>
fn void draw_checkmark(Painter* painter, Pos2 icon_center, float icon_size) @local
{
	float mark = math::max(6.0f, icon_size * 0.6f);
	Pos2 corner = { icon_center.x + icon_size * 0.45f, icon_center.y - icon_size * 0.55f };
	Pos2 start = { corner.x, corner.y + mark * 0.5f };
	Pos2 bend = { corner.x + mark * 0.35f, corner.y + mark * 0.85f };
	Pos2 end = { corner.x + mark, corner.y };
	float thickness = math::max(2.0f, mark * 0.22f);
	Color32 outline = color32::from_rgb(10, 30, 10);
	draw_thick_line(painter, start, bend, outline, thickness + 2.5f);
	draw_thick_line(painter, bend, end, outline, thickness + 2.5f);
	draw_thick_line(painter, start, bend, done_color(), thickness);
	draw_thick_line(painter, bend, end, done_color(), thickness);
}

<* Link on the map: an arrow `size` long centred on `center`, pointing `facing` (radians: 0 down the picture, turning
   toward its right edge), with a dark outline so it shows on any ground. *>
fn void draw_player_arrow(Painter* painter, Pos2 center, float size, float facing) @local
{
	Vec2 forward = { math::sin(facing), math::cos(facing) };
	Vec2 side = { forward.y, -forward.x };
	float half = size * 0.5f;
	Pos2 tip = center + forward * half;
	Pos2 back_left = center - forward * half + side * (half * 0.75f);
	Pos2 back_right = center - forward * half - side * (half * 0.75f);
	Pos2 notch = center - forward * (half * 0.4f);
	painter.circle_filled(center, half * 1.05f, rgba(10, 30, 60, 110.0f / 255.0f));
	fill_triangle(painter, tip, back_left, notch, color32::from_rgb(80, 200, 255));
	fill_triangle(painter, tip, notch, back_right, color32::from_rgb(40, 150, 230));
	Pos2[4] outline = { tip, back_left, notch, back_right };
	draw_closed_outline(painter, outline[..], color32::from_rgb(8, 16, 30), 2.0f);
}

<* What the Map window's parts share in one frame (frame allocated) *>
struct MapFrame
{
	Settings* settings;
	bool* wants_keyboard;
	usz map_count;
	usz selected;
	CInt follow;
	MapPlayer player;
	List{MapSpot} spots;
	sz done_count;
}

fn void draw_map_picker(Ui* ui, MapFrame* frame) @local
{
	combo_box::from_id_salt("map_picker").selected_text(overlay_library::goggles_overlay_map_name(frame.selected).str_view())
		.width(math::min(320.0f, ui.available_width() * 0.5f)).height(BODY_TEXT_POINTS * 24.0f)
		.show_ui(ui, fn (Ui* list, void* user) {
			MapFrame* frame = user;
			for (usz map_index = 0; map_index < frame.map_count; map_index++)
			{
				if (list.selectable_label(map_index == frame.selected, overlay_library::goggles_overlay_map_name(map_index).str_view()).clicked())
				{
					overlay_library::goggles_overlay_send(overlay_library::MESSAGE_SELECT_MAP, map_index, false);
				}
			}
		}, frame);
	ui.label("Follow");
	combo_box::from_id_salt("map_follow").selected_text(MAP_FOLLOW_NAMES[math::clamp(frame.follow, 0, 2)]).width(BODY_TEXT_POINTS * 7.0f)
		.show_ui(ui, fn (Ui* list, void* user) {
			MapFrame* frame = user;
			for (CInt choice = 0; choice < 3; choice++)
			{
				if (list.selectable_label(choice == frame.follow, MAP_FOLLOW_NAMES[choice]).clicked())
				{
					overlay_library::goggles_overlay_send(overlay_library::MESSAGE_SET_MAP_FOLLOW, (usz)choice, false);
					map_view_moved_by_hand = false;
					map_view_needs_link = true;
				}
			}
		}, frame).response.on_hover_text("Link: the map Link is on, kept on him (a minimap).\n"
		"Last check: the map of the check marked done last (by you, Track save or the Archipelago room).\n"
		"Nothing: the map you pick stays.");
	bool all_done = frame.done_count == frame.spots.len() && frame.spots.len() > 0;
	ui.colored_label(all_done ? done_color() : muted_color(), string::tformat("%d / %d done here", frame.done_count, frame.spots.len()));
	if (frame.follow == MAP_FOLLOW_LINK && frame.player.unknown)
	{
		ui.colored_label(muted_color(), "(where Link is can't be read)");
	}
	else if (frame.follow == MAP_FOLLOW_LINK && !frame.player.on_map)
	{
		ui.colored_label(muted_color(), "(Link isn't on a map here)");
	}
}

fn void draw_map_legend(Ui* ui, void* user) @local
{
	float legend_icon = ui.text_style_height(BODY);
	// as many columns of at least this width as fit, sharing out the rest of the width
	float column_width = BODY_TEXT_POINTS * 8.0f + legend_icon * 2.5f;
	Track[1] columns = { track::auto_fill(track::minmax(track::px(column_width), track::fr(1))) };
	css_grid::new().id_salt("map_legend").columns(&columns).gap2({ ui.spacing().item_spacing.x, 4.0f }).show(ui, fn (GridUi* grid, void* user) {
		CInt icon_count = overlay_library::goggles_overlay_map_icon_count();
		for (CInt icon = 0; icon < icon_count; icon++)
		{
			grid.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
				CInt icon = *(CInt*)user;
				float legend_icon = cell.text_style_height(BODY);
				cell.@horizontal(; Ui* line)
				{
					Rect rect;
					line.allocate_exact_size({ legend_icon * 1.3f, legend_icon }, sense::hover(), &rect);
					Painter painter = line.painter;
					draw_map_icon(&painter, { rect.min.x + legend_icon * 0.5f, rect.min.y + legend_icon * 0.5f }, legend_icon * 0.85f, icon, 1.0f);
					line.label(overlay_library::goggles_overlay_map_icon_name(icon).str_view());
				};
			}, &icon);
		}
	});
	ui.colored_label(muted_color(), "Checks in grottos, graves and rooms the game's map leaves out have no spot yet.");
	ui.colored_label(muted_color(), "Zoom: mouse wheel or + and -. Move: drag, or the arrow keys (pointer over the map). "
		"Double-click the picture's empty ground to see the whole map.");
	ui.colored_label(muted_color(), "The blue arrow is Link (Follow: Link keeps the map on him).");
}

<* The picture point under screen point `at` *>
fn Vec2 picture_point_at(Pos2 at, Pos2 frame_middle, Vec2 frame_size) @local
{
	return { map_view_center.x + (at.x - frame_middle.x) / (frame_size.x * map_zoom),
		map_view_center.y + (at.y - frame_middle.y) / (frame_size.y * map_zoom) };
}

<* Zooms by `factor`, keeping the picture point under `anchor` (the pointer, or the frame's middle) where it is. *>
fn void zoom_map_by(float factor, Pos2 anchor, Pos2 frame_middle, Vec2 frame_size) @local
{
	float new_zoom = math::clamp(map_zoom * factor, MAP_MIN_ZOOM, MAP_MAX_ZOOM);
	if (new_zoom == map_zoom) return;
	Vec2 anchored = picture_point_at(anchor, frame_middle, frame_size);
	map_zoom = new_zoom;
	Vec2 anchored_after = picture_point_at(anchor, frame_middle, frame_size);
	map_view_center += anchored - anchored_after;
}

<* The hovered spot's tooltip: its kind, its check and what was found there. *>
fn void draw_spot_tooltip(Ui* ui, void* user) @local
{
	MapSpot* spot = user;
	ui.colored_label(heading_color(), overlay_library::goggles_overlay_map_icon_name(spot.icon).str_view());
	if (spot.check_index == overlay_library::NO_CHECK_INDEX || spot.check_index >= overlay_library::goggles_overlay_check_count())
	{
		ui.colored_label(muted_color(), "Not in this seed's checklist.");
		return;
	}
	Check check;
	overlay_library::goggles_overlay_check(spot.check_index, &check);
	ui.label(check.location_name.str_view());
	if (check.done && check.owner_name.len() > 0)
	{
		ui.colored_label(other_player_color(), string::tformat("✓  %s (for %s)", check.item_name.str_view(), check.owner_name.str_view()));
	}
	else if (check.done)
	{
		ui.colored_label(done_color(), string::tformat("✓  %s", check.item_name.str_view()));
		ui.colored_label(muted_color(), "Double-click to unmark it (it comes back to the Checks list).");
	}
	else if (check.seen)
	{
		// a shop shelf seen in the game and not bought yet: its item and price
		String price_text = check.price > 0 ? string::tformat(", %d rupees", check.price) : "";
		ui.colored_label(seen_color(), string::tformat("%s%s", check.item_name.str_view(), price_text));
		ui.colored_label(muted_color(), "Seen in the shop. Double-click when bought.");
	}
	else
	{
		ui.colored_label(muted_color(), "Double-click when done.");
	}
}

fn void draw_map_picture(Ui* ui, MapFrame* frame) @local
{
	TextureHandle* texture = map_texture_of(ui.ctx, frame.selected);
	if (!texture)
	{
		ui.colored_label(muted_color(), "No picture of this map yet: scan the game in the randomizer (this version takes the maps "
			"from the game the first time it scans it).");
	}
	float aspect = texture ? (float)map_texture_width / (float)map_texture_height : 2000.0f / 1440.0f;
	Vec2 room = ui.available_size();
	if (room.x < 40.0f || room.y < 40.0f) return;
	// the frame: as large as the window allows, the map's shape kept, on a dark ground
	Vec2 frame_size = { room.x, room.x / aspect };
	if (frame_size.y > room.y) frame_size = { room.y * aspect, room.y };
	Rect row;
	ui.allocate_exact_size({ room.x, frame_size.y }, sense::hover(), &row);
	Rect frame_rect = rect::from_min_size({ row.min.x + (room.x - frame_size.x) * 0.5f, row.min.y }, frame_size);
	// the whole frame takes the mouse: a drag moves the map (and doesn't move the window)
	Response picture = ui.interact(frame_rect, ui.make_persistent_id("map_picture"), sense::click_and_drag());
	bool picture_hovered = picture.hovered();
	bool picture_dragged = picture.dragged();
	InputState* input = ui.input();

	// zoom and move: another map starts whole (following Link, it keeps the zoom: a minimap)
	if (map_view_of_map != frame.selected)
	{
		map_view_of_map = frame.selected;
		if (frame.follow != MAP_FOLLOW_LINK) map_zoom = 1.0f;
		map_view_center = { 0.5f, 0.5f };
		map_view_moved_by_hand = false;
		map_view_needs_link = true;
	}
	Pos2 frame_middle = frame_rect.center();
	Pos2? pointer = input.pointer.hover_pos();
	if (picture_hovered && wheel_notches_this_frame != 0.0f)
	{
		zoom_map_by(math::pow(1.2f, wheel_notches_this_frame), pointer ?? frame_middle, frame_middle, frame_size);
	}
	if (picture_dragged)
	{
		Vec2 delta = picture.drag_delta();
		if (delta.x != 0.0f || delta.y != 0.0f)
		{
			map_view_center.x -= delta.x / (frame_size.x * map_zoom);
			map_view_center.y -= delta.y / (frame_size.y * map_zoom);
			map_view_moved_by_hand = true;
		}
	}
	// the keys: while the pointer is over the map and no text box is typed in, kept from the game then (the arrows
	// would move Link)
	if (picture_hovered && !ui.ctx.egui_wants_keyboard_input())
	{
		*frame.wants_keyboard = true;
		if (input.key_pressed(EQUALS) || input.key_pressed(PLUS)) zoom_map_by(1.25f, frame_middle, frame_middle, frame_size);
		if (input.key_pressed(MINUS)) zoom_map_by(1.0f / 1.25f, frame_middle, frame_middle, frame_size);
		// half the frame a second, whatever the zoom
		float step = 0.5f * input.stable_dt / map_zoom;
		bool left = input.key_down(ARROW_LEFT);
		bool right = input.key_down(ARROW_RIGHT);
		bool up = input.key_down(ARROW_UP);
		bool down = input.key_down(ARROW_DOWN);
		if (left) map_view_center.x -= step;
		if (right) map_view_center.x += step;
		if (up) map_view_center.y -= step;
		if (down) map_view_center.y += step;
		if (left || right || up || down) map_view_moved_by_hand = true;
	}
	// following Link (unless moved by hand): a new map starts on him; then the map moves only to keep him within
	// MAP_FOLLOW_RADIUS of the frame's middle
	MapPlayer* player = &frame.player;
	if (frame.follow == MAP_FOLLOW_LINK && player.on_map && !map_view_moved_by_hand)
	{
		if (map_view_needs_link)
		{
			map_view_center = { player.x, player.y };
			map_view_needs_link = false;
		}
		else
		{
			float points_wide = frame_size.x * map_zoom;
			float points_high = frame_size.y * map_zoom;
			Vec2 off_middle = { (player.x - map_view_center.x) * points_wide, (player.y - map_view_center.y) * points_high };
			float distance = math::sqrt(off_middle.x * off_middle.x + off_middle.y * off_middle.y);
			float radius = MAP_FOLLOW_RADIUS * math::min(frame_size.x, frame_size.y);
			if (distance > radius)
			{
				float beyond = (distance - radius) / distance;
				map_view_center.x += off_middle.x * beyond / points_wide;
				map_view_center.y += off_middle.y * beyond / points_high;
			}
		}
	}
	// the frame always stays on the picture
	float half_view = 0.5f / map_zoom;
	map_view_center.x = math::clamp(map_view_center.x, half_view, 1.0f - half_view);
	map_view_center.y = math::clamp(map_view_center.y, half_view, 1.0f - half_view);
	// the whole (zoomed) picture's place on the screen: the frame clips it
	Vec2 picture_size = frame_size * map_zoom;
	Pos2 picture_corner = { frame_middle.x - map_view_center.x * picture_size.x, frame_middle.y - map_view_center.y * picture_size.y };

	Painter painter = ui.painter.with_clip_rect(frame_rect.intersect(ui.clip_rect()));
	painter.rect_filled(frame_rect, corner_radius::same(4), color32::from_rgb(18, 22, 16));
	if (texture)
	{
		painter.image(texture.id, rect::from_min_size(picture_corner, picture_size), { { 0, 0 }, { 1, 1 } }, color32::from_rgb(255, 255, 255));
	}

	// the spots: unreachable ones (Reachable only) dimmed, done ones with a checkmark, seen shop shelves ringed in orange;
	// the hovered one says its name.
	// The frame-fitted size (12 to 30 points, a bit larger than the game's own map pins) times the Settings window's
	// Map icon size; Link's arrow keeps the frame-fitted size
	float frame_fitted_icon_size = math::max(12.0f, math::min(30.0f, frame_size.x * 0.03f));
	float icon_size = frame_fitted_icon_size * math::clamp(frame.settings.map_icon_scale, 1.0f, 6.0f);
	usz hovered_spot = usz::max;
	float hovered_distance = icon_size * 0.6f;
	foreach (usz spot_index, &spot : frame.spots)
	{
		Pos2 center = { picture_corner.x + spot.x * picture_size.x, picture_corner.y + spot.y * picture_size.y };
		draw_map_icon(&painter, center, icon_size, spot.icon, spot.hidden ? 0.35f : (spot.done ? 0.75f : 1.0f));
		if (spot.done) draw_checkmark(&painter, center, icon_size);
		// a shop shelf seen and not bought yet: an orange ring, as the Checks window's orange row
		if (spot.seen && !spot.hidden) painter.circle_stroke(center, icon_size * 0.62f, stroke::new(2.0f, seen_color()));
		if (try mouse = pointer)
		{
			float distance = mouse.distance(center);
			if (picture_hovered && !picture_dragged && distance < hovered_distance)
			{
				hovered_distance = distance;
				hovered_spot = spot_index;
			}
		}
	}
	// Link: an arrow the way he faces, over the spots
	if (player.on_map)
	{
		draw_player_arrow(&painter, { picture_corner.x + player.x * picture_size.x, picture_corner.y + player.y * picture_size.y },
			frame_fitted_icon_size * 1.3f, player.facing);
	}
	// a double-click on the ground (not a spot) shows the whole map again
	if (hovered_spot == usz::max && picture.double_clicked())
	{
		map_zoom = 1.0f;
		map_view_center = { 0.5f, 0.5f };
		map_view_moved_by_hand = false;
		map_view_needs_link = true;
	}
	if (hovered_spot != usz::max)
	{
		MapSpot* spot = &frame.spots[(sz)hovered_spot];
		Pos2 center = { picture_corner.x + spot.x * picture_size.x, picture_corner.y + spot.y * picture_size.y };
		painter.circle_stroke(center, icon_size * 0.8f, stroke::new(2.0f, heading_color()));
		picture.show_tooltip_ui(&draw_spot_tooltip, spot);
		bool has_check = spot.check_index != overlay_library::NO_CHECK_INDEX && spot.check_index < overlay_library::goggles_overlay_check_count();
		if (has_check && picture.double_clicked())
		{
			overlay_library::goggles_overlay_send(overlay_library::MESSAGE_TOGGLE_CHECK, spot.check_index, false);
		}
	}
}

fn void draw_map_contents(Ui* ui, void* user) @local
{
	MapFrame* frame = user;
	frame.map_count = overlay_library::goggles_overlay_map_count();
	if (frame.map_count == 0)
	{
		ui.colored_label(muted_color(), "This version has no maps.");
		return;
	}
	// where Link is was read at the frame's start (overlay_view's frame begin): with Follow on Link the map shown is his
	frame.selected = math::min(overlay_library::goggles_overlay_map_selected(), frame.map_count - 1);
	frame.follow = overlay_library::goggles_overlay_map_follow();
	overlay_library::goggles_overlay_map_player(frame.selected, &frame.player);
	// With a seed's checklist, only its checks: a spot the seed left as it is in the game (Freestanding Rupees or
	// Potsanity off...) isn't one. Without a checklist every spot shows.
	bool seed_has_checklist = overlay_library::goggles_overlay_check_count() > 0;
	frame.spots.init(tmem);
	usz spot_count = overlay_library::goggles_overlay_map_spot_count(frame.selected);
	for (usz spot_number = 0; spot_number < spot_count; spot_number++)
	{
		MapSpot spot;
		overlay_library::goggles_overlay_map_spot(frame.selected, spot_number, &spot);
		if (seed_has_checklist && spot.check_index == overlay_library::NO_CHECK_INDEX) continue;
		if (spot.done) frame.done_count++;
		frame.spots.push(spot);
	}
	ui.horizontal_wrapped(fn (Ui* row, void* user) => draw_map_picker(row, user), frame);
	collapsing_header::new("Legend").show(ui, &draw_map_legend);
	draw_map_picture(ui, frame);
}

<* The Map tab's contents (a dock tab: overlay_view_dock.c3). `wants_keyboard` is set while the map takes the keys
   (the pointer over it). *>
fn void draw_map_tab(Ui* ui, Settings* settings, bool* wants_keyboard)
{
	MapFrame frame = { .settings = settings, .wants_keyboard = wants_keyboard };
	draw_map_contents(ui, &frame);
}
