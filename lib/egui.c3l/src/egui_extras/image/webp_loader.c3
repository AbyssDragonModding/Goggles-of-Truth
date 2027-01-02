<*
 WebP loading (Rust: `egui_extras::loaders::webp_loader`), on top of the pure C3 `egui_extras::webp` decoder.
*>
module egui_extras::image;
import egui, epaint, ecolor;
import egui_extras::webp;
import std::collections::map, std::collections::list;

<* The frame at `index` (wrapping around). Rust: `webp_loader::AnimatedImage::get_image_by_index`. *>
fn ColorImage* AnimatedImage.get_image_by_index(&self, sz index) => self.get_image(index);

<*
 A decoded WebP: one frame for a still image, all composed frames for an animation
 (Rust: `webp_loader::WebP`, an enum of `Static` and `Animated`).
*>
struct WebP
{
	<* The frames; a still image has one, with a duration of 0. *>
	AnimatedImage animation;
	<* Is it an animated WebP (Rust: `WebP::Animated`)? *>
	bool is_animated;
}

<* Approximate size in bytes. Rust: `WebP::byte_len`. *>
fn sz WebP.byte_len(&self) => WebP::size + self.animation.byte_len();

<* The frame at `frame_index` (wrapping around); a still image ignores the index. Rust: `WebP::get_image`. *>
fn ColorImage* WebP.get_image(&self, sz frame_index) => self.animation.get_image(self.is_animated ? frame_index : 0);

<* Free the frames, with the allocator they were decoded with. *>
fn void WebP.free(&self)
{
	self.animation.free();
	*self = {};
}

<*
 Decode a WebP file, all frames of an animation. Rust: `WebP::load` (private).

 @return? webp::INVALID_WEBP, webp::UNSUPPORTED_WEBP, webp::CORRUPT_DATA
*>
fn WebP? load_webp(Allocator allocator, char[] data)
{
	sz[<2>] size;
	bool animated;
	WebPFrame[] frames = webp::decode_frames(mem, data, &size, &animated)!;
	defer webp::free_frames(mem, frames);
	WebP w = { .is_animated = animated, .animation.allocator = allocator };
	w.animation.frames.init(allocator, frames.len);
	w.animation.frame_durations_ms.init(allocator, frames.len);
	foreach (f : frames)
	{
		w.animation.frames.push(color_image::from_rgba_unmultiplied(allocator, size, f.rgba)!!);
		w.animation.frame_durations_ms.push(f.delay_ms);
	}
	return w;
}

<*
 Decodes WebP files (lossy, lossless, with alpha, animated); the frame of an animation is chosen with
 a `#index` uri suffix (see `encode_animated_image_uri`), frame 0 without one. Decoded files are cached
 per uri. Rust: `egui_extras::loaders::webp_loader::WebPLoader`.
*>
struct WebPLoader (egui::ImageLoader)
{
	HashMap{String, WebP} cache;  // decoded files, by uri without `#index`
	<* The allocator of the cache; `mem` when zero (see `webp_loader::new`). *>
	Allocator allocator;
}

<* Rust: `WebPLoader::ID` (also via `id()`). *>
fn String WebPLoader.id(&self) @dynamic => webp_loader::ID;

<* Decode the frame of a WebP that the uri names; other formats are `IMAGE_NOT_SUPPORTED`. *>
fn ColorImage? WebPLoader.load(&self, Allocator allocator, String uri, char[] bytes) @dynamic
{
	if (!webp::is_webp(bytes)) return egui::IMAGE_NOT_SUPPORTED~;
	sz frame_index = 0;
	String image_uri = uri;
	if (try base = decode_animated_image_uri(uri, &frame_index)) image_uri = base;
	if (!self.cache.is_initialized()) self.cache.init(self.allocator ?: mem);
	WebP*? cached = self.cache.get_ref(image_uri);
	if (try cached) return cached.get_image(frame_index).clone(allocator);
	WebP w = load_webp(self.cache.allocator, bytes)!;
	self.cache.set(image_uri, w);  // the map copies the key
	return w.get_image(frame_index).clone(allocator);
}

<* Drop the cached file of `uri`. Rust: `ImageLoader::forget`. *>
fn void WebPLoader.forget(&self, String uri)
{
	if (!self.cache.is_initialized()) return;
	String base = strip_frame_index(uri);
	WebP*? w = self.cache.get_ref(base);
	if (catch w) return;
	w.free();
	(void)self.cache.remove(base);
}

<* Drop all cached files. Rust: `ImageLoader::forget_all`. *>
fn void WebPLoader.forget_all(&self) @dynamic
{
	if (!self.cache.is_initialized()) return;
	self.cache.@each(; String key, WebP value) {
		value.free();
	};
	self.cache.free();
	self.cache = {}; // a freed map keeps its allocator but no table: start over on the next load
}

<* Release the cache (Rust: `Drop`; `Context.free` does this through `forget_all`). The loader stays usable. *>
fn void WebPLoader.free(&self) => self.forget_all();

<* Bytes used by the cache. Rust: `ImageLoader::byte_size`. *>
fn sz WebPLoader.byte_size(&self)
{
	if (!self.cache.is_initialized()) return 0;
	sz n = 0;
	self.cache.@each(; String key, WebP value) { n += value.byte_len(); };
	return n;
}

<* Associated constants of `WebPLoader` (Rust: `WebPLoader::...`). *>
module egui_extras::image::webp_loader;
import egui_extras::image;

<* Rust: `WebPLoader::ID`. *>
const String ID = "egui_extras::loaders::webp_loader::WebPLoader";

<* A loader whose cache is allocated with `allocator`. Rust: `WebPLoader::default`. *>
fn WebPLoader new(Allocator allocator = mem) => { .allocator = allocator };
