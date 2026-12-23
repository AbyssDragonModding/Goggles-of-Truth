<*
 The Image widget (egui/src/widgets/image.rs).

   ui.add(&&image::from_uri("file://logo.png").max_width(64).corner_radius(corner_radius::same(4)));
   ui.add(&&image::from_texture(&handle).fit_to_exact_size({ 32, 32 }));

 Rust's `ImageSource::Texture(SizedTexture)` is `Image.has_texture` + `texture_id` + `texture_size` here; uri and
 bytes sources are an `ImageSource` (image_loading.c3), loaded synchronously through `Context.try_load_texture`
 (so there is no "pending" state, and size hints are not passed to the loaders).
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* The variant of an `ImageFit` (how the image should try to fit within the UI). *>
enum ImageFitKind : char
{
	<*
	 Fit the image to its original source size, scaled by some factor (`scale`). Rust: `ImageFit::Original { scale }`.
	 The original size of the image is usually its texel resolution, but for an SVG it's the point size of the SVG.
	 Ignores how much space is actually available in the ui.
	*>
	ORIGINAL,  // the image's size times `scale` (Rust: `ImageFit::Original { scale }`)
	<* Fit the image to a fraction of the available size. Rust: `ImageFit::Fraction`. *>
	FRACTION,  // a fraction of the available size (Rust: `ImageFit::Fraction`)
	<* Fit the image to an exact size. Ignores how much space is actually available in the ui. Rust: `ImageFit::Exact`. *>
	EXACT,     // exactly `size` (Rust: `ImageFit::Exact`)
}

<*
 This type determines how the image should try to fit within the UI. Rust: `egui::ImageFit`.
 The final fit will be clamped to `ImageSize.max_size`.
*>
struct ImageFit
{
	ImageFitKind kind;
	float scale;  // ORIGINAL
	Vec2 size;    // FRACTION: the fraction; EXACT: the size
}

<* The size this fit gives. Rust: `ImageFit::resolve`. *>
fn Vec2 ImageFit.resolve(self, Vec2 available_size, Vec2 image_size)
{
	switch (self.kind)
	{
		case ORIGINAL: return image_size * self.scale;
		case FRACTION: return available_size * self.size;
		case EXACT: return self.size;
	}
}

<* Constructors of `ImageFit`. *>
module egui::image_fit;
import egui, emath, ecolor, epaint;
<* Rust: `ImageFit::Original { scale }`. *>
fn ImageFit original(float scale) => { ORIGINAL, scale, {} };
<* Rust: `ImageFit::Fraction(fraction)`. *>
fn ImageFit fraction(Vec2 fraction) => { FRACTION, 0, fraction };
<* Rust: `ImageFit::Exact(size)`. *>
fn ImageFit exact(Vec2 size) => { EXACT, 0, size };

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* This type determines the constraints on how the size of an image should be calculated. Rust: `egui::ImageSize`. *>
struct ImageSize
{
	<*
	 Whether or not the final size should maintain the original aspect ratio.
	 This setting is applied last. This defaults to `true`.
	*>
	bool maintain_aspect_ratio;  // keep the image's aspect ratio
	<* Determines the maximum size of the image. Defaults to infinity (no limit). *>
	Vec2 max_size;               // never larger than this
	<*
	 Determines how the image should shrink/expand/stretch/etc. to fit within its allocated space.
	 This setting is applied first. Defaults to a fraction of `{ 1, 1 }`.
	*>
	ImageFit fit;                // how to fit the image
}

<* Scale `image_size` to fit `available_size`, keeping the aspect ratio if asked. *>
fn Vec2 image_scale_to_fit(Vec2 image_size, Vec2 available_size, bool maintain_aspect_ratio) @private
{
	if (!maintain_aspect_ratio) return available_size;
	float ratio_x = available_size.x / image_size.x;
	float ratio_y = available_size.y / image_size.y;
	float ratio = ratio_x < ratio_y ? ratio_x : ratio_y;
	if (math::is_nan(ratio) || math::is_inf(ratio)) ratio = 1.0f;
	return image_size * ratio;
}

<* Size hint for e.g. rasterizing an svg: at what resolution a scalable image should be rasterized to be shown in `available_size`. Rust: `ImageSize::hint`. *>
fn SizeHint ImageSize.hint(&self, Vec2 available_size, float pixels_per_point)
{
	Vec2 point_size;
	switch (self.fit.kind)
	{
		case ORIGINAL: return size_hint::scale(pixels_per_point * self.fit.scale);
		case FRACTION: point_size = available_size * self.fit.size;
		case EXACT: point_size = self.fit.size;
	}
	Vec2 pixel_size = math::min(point_size, self.max_size) * pixels_per_point;
	bool fx = !math::is_inf(pixel_size.x) && !math::is_nan(pixel_size.x);
	bool fy = !math::is_inf(pixel_size.y) && !math::is_nan(pixel_size.y);
	if (fx && fy) return size_hint::size((uint)math::round(pixel_size.x), (uint)math::round(pixel_size.y), self.maintain_aspect_ratio);
	if (fx) return size_hint::width((uint)math::round(pixel_size.x));
	if (fy) return size_hint::height((uint)math::round(pixel_size.y));
	return size_hint::scale(pixels_per_point);
}

<* Calculate the final on-screen size in points, for an image of `image_source_size`. Rust: `ImageSize::calc_size`. *>
fn Vec2 ImageSize.calc_size(&self, Vec2 available_size, Vec2 image_source_size)
{
	switch (self.fit.kind)
	{
		case ORIGINAL:
			Vec2 image_size = image_source_size * self.fit.scale;
			if (image_size.x <= self.max_size.x && image_size.y <= self.max_size.y) return image_size;
			return image_scale_to_fit(image_size, self.max_size, self.maintain_aspect_ratio);
		case FRACTION:
			return image_scale_to_fit(image_source_size, math::min(available_size * self.fit.size, self.max_size), self.maintain_aspect_ratio);
		case EXACT:
			return image_scale_to_fit(image_source_size, math::min(self.fit.size, self.max_size), self.maintain_aspect_ratio);
	}
}

<* Constructors of `ImageSize`. *>
module egui::image_size;
import egui, emath, ecolor, epaint;
<* Fit to the available space, keeping the aspect ratio. Rust: `ImageSize::default`. *>
fn ImageSize default_() => { true, { float::inf, float::inf }, image_fit::fraction({ 1, 1 }) };

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* How an image is painted. Rust: `egui::ImageOptions`. *>
struct ImageOptions
{
	<* Select UV range. Default is (0,0) in top-left, (1,1) bottom right. *>
	Rect uv;                     // part of the texture (0..1)
	<* A solid color to put behind the image. Useful for transparent images. *>
	Color32 bg_fill;             // color behind the image (transparent: none)
	<* Multiply image color with this. Default is WHITE (no tint). *>
	Color32 tint;                // multiplied with the image
	bool has_rotation;           // is the rotation set (Rust: `Option<(Rot2, Vec2)>`)
	<*
	 Rotate the image about an origin by some angle. Positive angle is clockwise. The origin
	 (`rotation_origin`) is a vector in normalized UV space ((0,0) in top-left, (1,1) bottom right).
	 To rotate about the center you can pass `vec2::splat(0.5)` as the origin.
	 Due to limitations in the current implementation, this will turn off rounding of the image.
	*>
	Rot2 rotation;               // rotation of the image
	Vec2 rotation_origin;        // around this point, in 0..1 of the image size
	<*
	 Round the corners of the image. The default is no rounding (zero).
	 Due to limitations in the current implementation, this will turn off any rotation of the image.
	*>
	CornerRadius corner_radius;  // rounding (not with rotation)
}

<* Constructors of `ImageOptions`. *>
module egui::image_options;
import egui, emath, ecolor, epaint;
<* Whole texture, white tint, no rotation or rounding. Rust: `ImageOptions::default`. *>
fn ImageOptions default_() => { .uv = rect::from_min_max({ 0, 0 }, { 1, 1 }), .tint = color32::WHITE };

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* Paint a texture at `rect`. Rust: `egui::paint_texture_at` (which takes a `SizedTexture`). *>
fn void paint_texture_at(Painter* painter, Rect rect, ImageOptions* options, TextureId texture_id)
{
	if (!options.bg_fill.same_as({ 0, 0, 0, 0 })) painter.rect_filled(rect, options.corner_radius, options.bg_fill);
	if (options.has_rotation)
	{
		Mesh mesh = mesh::with_texture(painter.ctx.frame_alloc, texture_id);
		mesh.add_rect_with_uv(rect, options.uv, options.tint);
		mesh.rotate(options.rotation, rect.min + options.rotation_origin * rect.size());
		painter.add(shape::mesh(mesh));
		return;
	}
	painter.add(shape::from(rect_shape::new(rect, options.corner_radius, options.tint, epaint::STROKE_NONE, INSIDE).with_texture(texture_id, options.uv)));
}

<* A warning sign followed by the `alt_text`, truncated to `max_width`, which shows in place of an image that failed to load. Rust: `image::error_galley` (private there). *>
fn Galley* image_error_galley(Ui* ui, String alt_text, float max_width) @private
{
	FontId font_id = TextStyle.BODY.resolve(&ui.style);
	LayoutJob job;
	job.init(ui.ctx.frame_alloc);
	job.wrap = text_wrapping::truncate_at_width(max_width);
	job.halign = CENTER;
	job.append("⚠", 0.0f, text_format::simple(font_id, ui.style.visuals.error_fg_color));
	if (alt_text.len) job.append(alt_text, ui.style.spacing.item_spacing.x, text_format::simple(font_id, ui.style.visuals.text_color()));
	return ui.ctx.layout_job(job);
}

<*
 Paint the result of loading a texture: the texture, or (`texture` null: the load failed) the error sign and alt text.
 `show_loading_spinner` is unused: loading is synchronous here. Rust: `egui::paint_texture_load_result`.
*>
fn void paint_texture_load_result(Ui* ui, TextureId* texture, Rect rect, bool* show_loading_spinner, ImageOptions* options, String alt_text)
{
	if (texture)
	{
		paint_texture_at(&ui.painter, rect, options, *texture);
		return;
	}
	Galley* galley = image_error_galley(ui, alt_text, rect.width());
	ui.painter.galley(rect.center() - (Vec2){ 0, galley.size().y * 0.5f } - galley.rect.min * (Vec2){ 0, 1 }, galley, ui.style.visuals.text_color());
}

<* Attach tooltips like "Failed loading: ..." (when `err` is set). Rust: `egui::texture_load_result_response`. *>
fn Response texture_load_result_response(ImageSource* source, fault err, Response response)
{
	if (!err) return response;
	String uri = source.uri.len ? source.uri : "image";
	return response.on_hover_text(string::format(response.ctx.frame_alloc, "Failed loading %s: %s", uri, err));
}

<*
 A widget which displays an image (a texture or an image source). Rust: `egui::Image`.

 The task of actually loading the image is deferred to when the `Image` is added to the `Ui`, and how it is
 loaded depends on the source: a uri or bytes source is loaded by the registered loaders (synchronously in this
 port), and a texture is used as it is.

   // Using it in a layout:
   ui.add(&&image::from_uri("file://ferris.png").corner_radius(corner_radius::same(10)));
   // Using it just to paint:
   image::from_uri("file://ferris.png").paint_at(ui, rect);
*>
struct Image (Widget)
{
	ImageSource source;               // uri / bytes (Rust: `ImageSource::Uri` / `ImageSource::Bytes`)
	bool has_texture;                 // a texture (Rust: `ImageSource::Texture`)
	TextureId texture_id;             // the texture, if `has_texture` (or once loaded)
	Vec2 texture_size;                // its size, if `has_texture`
	TextureOptions texture_options_;  // filtering of a loaded texture
	ImageOptions image_options_;      // how to paint it
	Sense sense_;                     // what it reacts to
	ImageSize size_;                  // how it is sized
	bool has_show_loading_spinner;    // is `show_loading_spinner_` set
	bool show_loading_spinner_;       // show a spinner while loading (no effect: loading is synchronous)
	bool has_alt_text;                // is `alt_text_` set
	String alt_text_;                 // shown when the image fails to load
}

<*
 Texture options used when loading the texture from a uri or bytes. Rust: `Image::texture_options`.

 This is ignored for a texture image, since that texture is already created. In that case, set the options when
 creating the texture instead, e.g. with `Context.load_texture`.
*>
fn Image Image.texture_options(self, TextureOptions options) { self.texture_options_ = options; return self; }
<* Set the max width of the image. No matter what the image is scaled to, it will never exceed this limit. Rust: `Image::max_width`. *>
fn Image Image.max_width(self, float w) { self.size_.max_size.x = w; return self; }
<* Set the max height of the image. No matter what the image is scaled to, it will never exceed this limit. Rust: `Image::max_height`. *>
fn Image Image.max_height(self, float h) { self.size_.max_size.y = h; return self; }
<* Set the max size of the image. No matter what the image is scaled to, it will never exceed this limit. Rust: `Image::max_size`. *>
fn Image Image.max_size(self, Vec2 s) { self.size_.max_size = s; return self; }
<* Whether or not the `ImageFit` should maintain the image's original aspect ratio (default: true). Rust: `Image::maintain_aspect_ratio`. *>
fn Image Image.maintain_aspect_ratio(self, bool value) { self.size_.maintain_aspect_ratio = value; return self; }
<*
 Fit the image to its original size with some scaling. Rust: `Image::fit_to_original_size`.

 The texel size of the source image will be multiplied by the `scale` factor, and then become the ui size of
 the `Image`. This will cause the image to overflow if it is larger than the available space.

 If `Image.max_size` is set, this is guaranteed to never exceed that limit.
*>
fn Image Image.fit_to_original_size(self, float scale) { self.size_.fit = image_fit::original(scale); return self; }
<*
 Fit the image to an exact size (fitted within it, if the aspect ratio is kept). Rust: `Image::fit_to_exact_size`.

 If `Image.max_size` is set, this is guaranteed to never exceed that limit.
*>
fn Image Image.fit_to_exact_size(self, Vec2 size) { self.size_.fit = image_fit::exact(size); return self; }
<*
 Fit the image to a fraction of the available space. Rust: `Image::fit_to_fraction`.

 If `Image.max_size` is set, this is guaranteed to never exceed that limit.
*>
fn Image Image.fit_to_fraction(self, Vec2 fraction) { self.size_.fit = image_fit::fraction(fraction); return self; }
<*
 Fit the image to 100% of its available size, shrinking it if necessary. Rust: `Image::shrink_to_fit`.

 This is a shorthand for `Image.fit_to_fraction` with `1.0` for both width and height.

 If `Image.max_size` is set, this is guaranteed to never exceed that limit.
*>
fn Image Image.shrink_to_fit(self) => self.fit_to_fraction({ 1, 1 });
<* Make the image respond to clicks and/or drags. Rust: `Image::sense`. *>
fn Image Image.sense(self, Sense s) { self.sense_ = s; return self; }
<* Select UV range. Default is (0,0) in top-left, (1,1) bottom right. Rust: `Image::uv`. *>
fn Image Image.uv(self, Rect uv) { self.image_options_.uv = uv; return self; }
<* A solid color to put behind the image. Useful for transparent images. Rust: `Image::bg_fill`. *>
fn Image Image.bg_fill(self, Color32 c) { self.image_options_.bg_fill = c; return self; }
<* Multiply image color with this. Default is WHITE (no tint). Rust: `Image::tint`. *>
fn Image Image.tint(self, Color32 t) { self.image_options_.tint = t; return self; }
<*
 Rotate the image about an origin by some angle (radians). Positive angle is clockwise. Origin is a vector in
 normalized UV space ((0,0) in top-left, (1,1) bottom right). To rotate about the center you can pass
 `vec2::splat(0.5)` as the origin. Rust: `Image::rotate`.

 Due to limitations in the current implementation, this will turn off rounding of the image.
*>
fn Image Image.rotate(self, float angle, Vec2 origin)
{
	self.image_options_.has_rotation = true;
	self.image_options_.rotation = rot2::from_angle(angle);
	self.image_options_.rotation_origin = origin;
	self.image_options_.corner_radius = epaint::CORNER_RADIUS_ZERO;
	return self;
}
<*
 Round the corners of the image. The default is no rounding (zero). Rust: `Image::corner_radius`.

 Due to limitations in the current implementation, this will turn off any rotation of the image.
*>
fn Image Image.corner_radius(self, CornerRadius cr)
{
	self.image_options_.corner_radius = cr;
	if (!cr.is_zero()) self.image_options_.has_rotation = false;
	return self;
}
<*
 Show a spinner when the image is loading (by default this uses the value of `Visuals.image_loading_spinners`).
 Rust: `Image::show_loading_spinner`.

 No effect in this port: loading is synchronous.
*>
fn Image Image.show_loading_spinner(self, bool show) { self.has_show_loading_spinner = true; self.show_loading_spinner_ = show; return self; }
<*
 Set alt text for the image (borrowed). This will be shown when the image fails to load.
 It will also be used for accessibility (e.g. read by screen readers). Rust: `Image::alt_text`.
*>
fn Image Image.alt_text(self, String label) { self.has_alt_text = true; self.alt_text_ = label; return self; }

<* Returns the size the image will occupy in the final UI, for a source of `image_source_size` (24x24 if unknown). Rust: `Image::calc_size`. *>
fn Vec2 Image.calc_size(&self, Vec2 available_size, Vec2* image_source_size = null)
	=> self.size_.calc_size(available_size, image_source_size ? *image_source_size : vec2::splat(24.0f));

<*
 Load the image and compute the size to show it at. Rust: `Image::load_and_calc_size`.
 @return? NO_IMAGE_LOADER
*>
fn Vec2? Image.load_and_calc_size(&self, Ui* ui, Vec2 available_size)
{
	Vec2 source_size = self.load_for_size(ui.ctx, available_size)!;
	return self.size_.calc_size(available_size, source_size);
}

<*
 The size of the texture, for a texture image. Rust: `Image::size`.
 @return? IMAGE_SIZE_UNKNOWN
*>
fn Vec2? Image.size(&self) => self.has_texture ? self.texture_size : IMAGE_SIZE_UNKNOWN~;

<*
 Returns the URI of the image. For animated images, returns the URI without the frame number. Rust: `Image::uri`.
 @return? IMAGE_SIZE_UNKNOWN
*>
fn String? Image.uri(&self)
{
	if (self.has_texture || !self.source.uri.len) return IMAGE_SIZE_UNKNOWN~;
	usz index;
	return decode_animated_image_uri(self.source.uri, &index) ?? self.source.uri;
}

<* How it is painted. Rust: `Image::image_options`. *>
fn ImageOptions* Image.image_options(&self) => &self.image_options_;

<*
 Load the texture (once per size hint, through the context's cache; for a texture image, the texture itself):
 returns the size of the source image and writes the texture id to `texture_out`. The `available_size` is used as
 a hint when e.g. rendering an svg (`ImageSize.hint`). Rust: `Image::load_for_size` (which returns a
 `TextureLoadResult`).
 @return? NO_IMAGE_LOADER
*>
fn Vec2? Image.load_for_size(&self, Context* ctx, Vec2 available_size, TextureId* texture_out = null)
{
	if (self.has_texture)
	{
		if (texture_out) *texture_out = self.texture_id;
		return self.texture_size;
	}
	SizeHint size_hint = self.size_.hint(available_size, ctx.pixels_per_point());
	TextureHandle handle = self.source.load(ctx, self.texture_options_, size_hint)!;
	if (texture_out) *texture_out = handle.id;
	return ctx.loaded_image_source_size(self.source.uri, size_hint, handle);
}

<*
 Load `source` and remember its texture (legacy helper of this port).
 @return? NO_IMAGE_LOADER
*>
fn void? Image.load(&self, Context* ctx)
{
	if (self.has_texture || !self.source.uri.len) return;
	TextureHandle texture = ctx.try_load_texture(self.source, self.texture_options_)!;
	self.texture_id = texture.id;
}

<* Paint the image in the given rectangle (loading it if needed). Rust: `Image::paint_at`. *>
fn void Image.paint_at(&self, Ui* ui, Rect rect)
{
	rect = rect.round_to_pixels(ui.ctx.pixels_per_point());
	TextureId texture;
	bool loaded = !@catch(self.load_for_size(ui.ctx, rect.size(), &texture));
	paint_texture_load_result(ui, loaded ? &texture : null, rect, null, &self.image_options_, self.alt_text_);
}

<* Allocate space and paint the image; a source that fails to load shows a warning sign and the alt text. *>
fn Response Image.ui(&self, Ui* ui) @dynamic
{
	TextureId texture;
	Vec2? tlr = self.load_for_size(ui.ctx, ui.available_size(), &texture);
	Vec2 ui_size;
	fault err = @catch(tlr);
	if (err && self.size_.fit.kind != EXACT)
	{
		Vec2 max_size = math::min(ui.available_size(), self.size_.max_size);
		ui_size = math::min(image_error_galley(ui, self.alt_text_, max_size.x).size(), max_size);
	}
	else if (err)
	{
		ui_size = self.calc_size(ui.available_size());
	}
	else
	{
		Vec2 source_size = tlr!!;
		ui_size = self.calc_size(ui.available_size(), &source_size);
	}
	Rect rect;
	Response response = ui.allocate_exact_size(ui_size, self.sense_, &rect);
	if (ui.ctx.wants_widget_info())
	{
		WidgetInfo info = widget_info::new(IMAGE);
		info.has_label = self.has_alt_text;
		info.label = self.alt_text_;
		response.widget_info_of(info);
	}
	if (ui.is_rect_visible(rect))
	{
		ImageOptions options = self.image_options_;
		// Styling framework (null without a stylesheet): background, corner radii, border and opacity.
		WidgetVisuals wv = { .bg_fill = options.bg_fill, .weak_bg_fill = options.bg_fill, .corner_radius = options.corner_radius, .fg_stroke = { 1.0f, color32::WHITE } };
		WidgetLook* look = ui.style_widget(IMAGE, &response, &wv);
		if (look)
		{
			options.corner_radius = wv.corner_radius;
			options.bg_fill = wv.bg_fill;
			if (look.v.opacity < 1.0f) options.tint = options.tint.gamma_multiply(math::max(look.v.opacity, 0.0f));
			if (look.is_rich())
			{
				ui.paint_styled(look, rect);
				options.bg_fill = color32::TRANSPARENT;
			}
		}
		paint_texture_load_result(ui, err ? null : &texture, rect, null, &options, self.alt_text_);
		if (look && !look.is_rich() && wv.bg_stroke.width > 0 && wv.bg_stroke.color[3] != 0)
		{
			ui.painter.rect_stroke(rect, wv.corner_radius, wv.bg_stroke, INSIDE);
		}
	}
	return texture_load_result_response(&self.source, err, response);
}

<*
 The size of a texture source; uri and bytes sources have none (this port's `ImageSource` has no texture variant:
 texture images are `image::new` / `image::from_texture`). Rust: `ImageSource::texture_size`.
 @return? IMAGE_SIZE_UNKNOWN
*>
fn Vec2? ImageSource.texture_size(&self) => IMAGE_SIZE_UNKNOWN~;

<* IMAGE_SIZE_UNKNOWN: the image is not a texture (its size or uri is not known). *>
excuse IMAGE_SIZE_UNKNOWN;

<* Stores the durations between each frame of an animated image, in seconds. Rust: `egui::FrameDurations`. *>
struct FrameDurations
{
	double[] durations;  // borrowed
}

<* All frame durations. Rust: `FrameDurations::all`. *>
fn double[] FrameDurations.all(&self) => self.durations;

<* Constructors of `FrameDurations`. *>
module egui::frame_durations;
import egui, emath, ecolor, epaint;
<* Rust: `FrameDurations::new` (the slice is borrowed). *>
fn FrameDurations new(double[] durations) => { durations };

module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* BAD_ANIMATED_IMAGE_URI: the uri has no "#index" suffix with an integer index. *>
excuse BAD_ANIMATED_IMAGE_URI;

<*
 Extracts uri and frame index: splits an animated image uri "uri#index" (the uri and the frame that will be
 displayed) into the uri (returned) and the frame index (written to `index`).
 Rust: `egui::decode_animated_image_uri`.
 @return? BAD_ANIMATED_IMAGE_URI
*>
fn String? decode_animated_image_uri(String uri, usz* index)
{
	sz? hash = uri.rindex_of_char('#');
	if (catch hash) return BAD_ANIMATED_IMAGE_URI~;
	String digits = uri[hash + 1..];
	if (!digits.len) return BAD_ANIMATED_IMAGE_URI~;
	usz value = 0;
	foreach (c : digits)
	{
		if (c < '0' || c > '9') return BAD_ANIMATED_IMAGE_URI~;
		value = value * 10 + (usz)(c - '0');
	}
	*index = value;
	return uri[:hash];
}

<* Does it start like a GIF file? Rust: `egui::has_gif_magic_header`. *>
fn bool has_gif_magic_header(char[] bytes) => ((String)bytes).starts_with("GIF87a") || ((String)bytes).starts_with("GIF89a");

<* Does it start like a WebP file? Rust: `egui::has_webp_header`. *>
fn bool has_webp_header(char[] bytes) => bytes.len >= 12 && (String)bytes[0:4] == "RIFF" && (String)bytes[8:4] == "WEBP";

<* Constructors of `Image` (Rust: `Image::...`). *>
module egui::image;
import egui, emath, ecolor, epaint;

<* Load the image from an existing texture, shown at `size`. Rust: `Image::new((texture_id, size))` (a `SizedTexture` source). *>
fn Image new(TextureId texture_id, Vec2 size)
{
	return {
		.has_texture = true,
		.texture_id = texture_id,
		.texture_size = size,
		.texture_options_ = epaint::TEXTURE_LINEAR,
		.image_options_ = image_options::default_(),
		.sense_ = egui::SENSE_HOVER,
		.size_ = { true, { float::inf, float::inf }, image_fit::exact(size) },
	};
}
<* An image showing a whole loaded texture at its natural size. Rust: `Image::from_texture`. *>
fn Image from_texture(TextureHandle* texture) => new(texture.id, texture.resolution_vec2());
<* Load the image from some source (when first shown). Rust: `Image::new(source)`. *>
fn Image from_source(ImageSource source)
{
	return {
		.source = source,
		.texture_options_ = epaint::TEXTURE_LINEAR,
		.image_options_ = image_options::default_(),
		.sense_ = egui::SENSE_HOVER,
		.size_ = image_size::default_(),
	};
}
<* An image from an `Image`, `ImageSource` or `TextureHandle*`. Rust: `impl Into<Image>`. *>
macro Image from(x)
{
	$switch:
		$case $Typeof(x)::typeid == Image::typeid: return x;
		$case $Typeof(x)::typeid == ImageSource::typeid: return from_source(x);
		$default: return from_texture(x);
	$endswitch
}
<* Load the image from a URI such as `file://...`. Rust: `Image::from_uri`. *>
fn Image from_uri(String uri) => from_source({ .uri = uri });
<*
 Load the image from some raw bytes (of an image file), cached under `uri`. Rust: `Image::from_bytes`.
 For better error messages, use the `bytes://` prefix for the URI.
*>
fn Image from_bytes(String uri, char[] bytes) => from_source({ uri, bytes });
