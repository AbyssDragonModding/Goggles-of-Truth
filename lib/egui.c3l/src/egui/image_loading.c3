<*
 Image sources and the texture cache behind them (egui/src/load.rs).

 Loading goes through three kinds of loaders, as in Rust's `egui::load`: `BytesLoader`s fetch the bytes of a
 uri, `ImageLoader`s decode them and `TextureLoader`s upload the result. egui itself decodes nothing: register
 loaders, normally with `egui_extras::install_image_loaders`. Every image is decoded and uploaded once and then
 cached by its uri by the built-in texture loader.

 If you just want to display some images: call `egui_extras::install_image_loaders` in your app's setup code and
 use `Ui.image` with some `ImageSource`.

 Loading process: `ui.image("file://image.png")` calls `Context.try_load_texture`, which asks a `TextureLoader`,
 which gets the image from `Context.try_load_image` (an `ImageLoader`), which gets the bytes from
 `Context.try_load_bytes` (a `BytesLoader`). As each layer attempts to load the uri, it first asks the layer
 below it for the data it needs, but this is not a strict requirement: an implementation could instead generate
 the data it needs.

 Loaders are registered on a context with `Context.add_bytes_loader`, `add_image_loader` and
 `add_texture_loader`. There may be multiple loaders of the same kind; the `try_load` methods call each one by
 one, most recently added first, until one of them returns something other than `IMAGE_NOT_SUPPORTED`. The loaders are stored in the
 context, so they may hold state across frames, which they can (and should) use to cache the results of the
 operations they perform. Each uri is passed to the loaders as a plain string; they are free to derive as much
 meaning from it as they wish to.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map;

<*
 NO_IMAGE_LOADER: no registered loader handles the source.
 IMAGE_NOT_SUPPORTED: returned by a loader to pass the source on to the next one (Rust: `LoadError::NotSupported`).
*>
excuse NO_IMAGE_LOADER, IMAGE_NOT_SUPPORTED;

<*
 The other ways loading can fail (Rust: `egui::load::LoadError`, as excuses): NO_IMAGE_LOADER is
 `NoImageLoaders`/`NoMatching*Loader`, IMAGE_NOT_SUPPORTED is `NotSupported`; FORMAT_NOT_SUPPORTED is
 `FormatNotSupported`, IMAGE_LOADING_FAILED is `Loading(message)`.
*>
excuse FORMAT_NOT_SUPPORTED, IMAGE_LOADING_FAILED;

<*
 This type tells the `Ui` how to load an image; used by `Image` and `Ui.image`.
 Rust: `ImageSource::Bytes` and `ImageSource::Uri`.
*>
struct ImageSource
{
	<*
	 The unique identifier for this image in the cache, e.g. "bytes://my_logo.png". Without `bytes`, the image is
	 loaded from this uri (a `file://` path, `https://` url, or some other scheme; how it is turned into a texture
	 is up to the registered loaders). You should use a proper extension (`.jpg`, `.png`, `.svg`, etc) for the image
	 to load properly, and the `bytes://` scheme for raw bytes.
	*>
	String uri;
	<* The raw image file, further processed by the registered loaders; empty when it is to be loaded from `uri`. *>
	char[] bytes;
}

<*
 Include an image in the binary, with the path relative to the calling source file. The result is an
 `ImageSource` (with the uri "bytes://" followed by the path) which can be used directly in `Ui.image`.
 Rust: `egui::include_image!`.

 @param $path : `Path of the image file.`
*>
macro ImageSource @include_image(String $path, $file = $$FILEPATH)
{
	// `$embed` resolves relative to this file, so prefix the caller's directory.
	var $cut = 0;
	$for var $i = 0; $i < $file.len; $i++:
		$if $file[$i] == '/' || $file[$i] == '\\':
			$cut = $i + 1;
		$endif
	$endfor
	const char[*] DATA = $embed($file[:$cut] +++ $path);
	return { "bytes://" +++ $path, (char[])&DATA };
}

<*
 Represents a loader capable of loading raw unstructured bytes from somewhere, e.g. from disk or network
 (Rust: `egui::load::BytesLoader`).
 Return `IMAGE_NOT_SUPPORTED` for uris it does not handle, so the next loader is tried.
 Implementations are expected to cache at least each uri.
*>
interface BytesLoader
{
	<* Unique ID of this loader; a loader with the same id is only added once. *>
	fn String id();
	<* Try loading the bytes of `uri`, allocated with `allocator`. Should cache any result, so that calling this is immediate-mode safe. *>
	fn char[]? load(Allocator allocator, String uri);
	<*
	 Forget all URIs ever given to this loader, releasing its caches (Rust: `forget_all`). Also called by
	 `Context.free` (Rust drops the loaders); the loader must stay usable, as it may be shared by other contexts.
	*>
	fn void forget_all() @optional;
}

<*
 An `ImageLoader` decodes raw bytes into a `ColorImage` (Rust: `egui::load::ImageLoader`).
 Return `IMAGE_NOT_SUPPORTED` for formats it does not handle, so the next loader is tried.
*>
interface ImageLoader
{
	<* Unique ID of this loader; a loader with the same id is only added once. *>
	fn String id();
	<* Try loading the image: decode `bytes` (the contents of `uri`) into an image allocated with `allocator`. *>
	fn ColorImage? load(Allocator allocator, String uri, char[] bytes);
	<*
	 Like `load`, at the resolution `size_hint` asks for (Rust: `ImageLoader::load(ctx, uri, size_hint)`).
	 Loaders of scalable formats (e.g. SVG) implement it; others leave it out, and `load` (which ignores the hint)
	 is called instead. The hint is never the zero `SizeHint`.
	*>
	fn ColorImage? load_sized(Allocator allocator, String uri, char[] bytes, SizeHint size_hint) @optional;
	<*
	 Forget all URIs ever given to this loader, releasing its caches (Rust: `forget_all`). Also called by
	 `Context.free` (Rust drops the loaders); the loader must stay usable, as it may be shared by other contexts.
	*>
	fn void forget_all() @optional;
}

<*
 A `TextureLoader` uploads a `ColorImage` to the GPU (Rust: `egui::load::TextureLoader`). egui has a built-in one
 that decodes through the image loaders, uses `Context.load_texture` and caches the texture by uri; custom ones
 are asked first. You can implement this if you do your own uploading of images to the GPU, e.g. to refer to
 textures in a game engine that egui doesn't otherwise know about.
 Return `IMAGE_NOT_SUPPORTED` to leave the source to the next loader.
*>
interface TextureLoader
{
	<* Unique ID of this loader; a loader with the same id is only added once. *>
	fn String id();
	<* Try loading the texture of `source`, uploaded with `ctx.load_texture` the first time. Should cache any result, so that calling this is immediate-mode safe. *>
	fn TextureHandle? load(Context* ctx, ImageSource source, TextureOptions options);
	<*
	 Like `load`, at the resolution `size_hint` asks for (Rust: `TextureLoader::load(ctx, uri, options, size_hint)`).
	 Without it, `load` (which ignores the hint) is called. The hint is never the zero `SizeHint`.
	*>
	fn TextureHandle? load_sized(Context* ctx, ImageSource source, TextureOptions options, SizeHint size_hint) @optional;
	<* Forget the given `uri`: if it is cached, evict it, so that it may be fully reloaded. *>
	fn void forget(Context* ctx, String uri) @optional;
	<* Forget all URIs ever given to this loader, so that all of them may be fully reloaded. Rust: `TextureLoader::forget_all`. *>
	fn void forget_all(Context* ctx) @optional;
	<* Bytes held in the cache. Rust: `TextureLoader::byte_size`. *>
	fn usz byte_size() @optional;
}

<* The outcome of loading one uri, failures included so they are not retried every frame. *>
struct CachedImage
{
	TextureHandle texture;
	fault error;
	<* The size of the original image in points (e.g. of an SVG before rasterizing; Rust: `Entry::source_size`). *>
	Vec2 source_size;
}

<* The zero `SizeHint` (a defaulted argument) means `size_hint::default_()` (scale 1). *>
fn SizeHint SizeHint.or_default(self) @private => self.kind == SCALE && self.scale == 0 ? size_hint::default_() : self;

<* Rust `texture_loader::is_svg`: only SVG uris are cached per size hint. *>
fn bool is_svg_uri(String uri) @private
{
	sz end = uri.len;
	foreach (i, c : uri)
	{
		if (c == '#' || c == '?') { end = i; break; }
	}
	String path = uri[:end];
	return path.len >= 4 && path[path.len - 4:4].to_lower_tcopy() == ".svg";
}

<*
 The key of `source.uri` at `size_hint` in `Context.image_cache` (Rust: `PrimaryKey` + `Option<SizeHint>` of the
 bucket): the uri itself, plus the hint for SVG uris. Allocated with tmem.
*>
fn String image_cache_key(String uri, SizeHint size_hint) @private
{
	if (!is_svg_uri(uri)) return uri;
	switch (size_hint.kind)
	{
		case SCALE: return string::tformat("%s\x1fscale=%s", uri, size_hint.scale);
		case WIDTH: return string::tformat("%s\x1fwidth=%s", uri, size_hint.width);
		case HEIGHT: return string::tformat("%s\x1fheight=%s", uri, size_hint.height);
		case SIZE: return string::tformat("%s\x1fsize=%sx%s,%s", uri, size_hint.width, size_hint.height, size_hint.maintain_aspect_ratio);
	}
}

<* Is `key` a key of `Context.image_cache` for `uri` (at any size hint)? *>
fn bool image_cache_key_is_of(String key, String uri) @private
	=> key == uri || (key.len > uri.len && key[uri.len] == 0x1f && key.starts_with(uri));

<*
 Add a new bytes loader (kept by reference: it must outlive the context). Loaders are tried newest first, so a
 loader added later takes precedence over an earlier one for the uris both support. Rust: `Context::add_bytes_loader`.
*>
fn void Context.add_bytes_loader(&self, BytesLoader loader)
{
	foreach (l : self.bytes_loaders) if (l.id() == loader.id()) return;
	self.bytes_loaders.push(loader);
	self.forget_failed_images();
}

<*
 Add a new image loader (kept by reference: it must outlive the context). Loaders are tried newest first, so a
 loader added later takes precedence over an earlier one for the images both support. Rust: `Context::add_image_loader`.
*>
fn void Context.add_image_loader(&self, ImageLoader loader)
{
	foreach (l : self.image_loaders) if (l.id() == loader.id()) return;
	self.image_loaders.push(loader);
	self.forget_failed_images();
}

<*
 Add a new texture loader, asked before the built-in one (kept by reference). Custom loaders are tried newest
 first. Rust: `Context::add_texture_loader`.
*>
fn void Context.add_texture_loader(&self, TextureLoader loader)
{
	foreach (l : self.texture_loaders) if (l.id() == loader.id()) return;
	self.texture_loaders.push(loader);
}

<* Drop cached failures for lack of a loader, so a newly added loader gets a chance. *>
fn void Context.forget_failed_images(&self)
{
	String[] uris = self.image_cache.keys(tmem);
	foreach (uri : uris)
	{
		if (self.image_cache.get(uri)!!.error == NO_IMAGE_LOADER) self.image_cache.remove(uri)!!; // a key just listed
	}
}

<*
 Try loading the bytes of a source: its own bytes, or what the newest bytes loader that handles its uri returns.
 Loaders are expected to cache results, so that this call is immediate-mode safe. Fails with NO_IMAGE_LOADER if
 none of the loaders support the uri, or with the fault of a loader that supports it but failed.
 The result is always a copy allocated with `allocator` (also for a source with its own bytes), so the caller
 owns it: free it with `alloc::free(allocator, bytes.ptr)` unless `allocator` is a temporary one.
 Do not call it from within a `BytesLoader`. Rust: `Context::try_load_bytes`.
 @return? NO_IMAGE_LOADER
*>
fn char[]? Context.try_load_bytes(&self, ImageSource source, Allocator allocator = tmem)
{
	if (source.bytes.len)
	{
		char[] copy = alloc::new_array(allocator, char, source.bytes.len);
		copy[..] = source.bytes[..];
		return copy;
	}
	if (try bytes = self.include_.load(allocator, source.uri)) return bytes;
	// Try the most recently added loaders first (Rust: `.iter().rev()`).
	foreach_r (l : self.bytes_loaders)
	{
		char[]? bytes = l.load(allocator, source.uri);
		if (catch err = bytes)
		{
			if (err == IMAGE_NOT_SUPPORTED) continue;
			return err~;
		}
		return bytes;
	}
	return NO_IMAGE_LOADER~;
}

<*
 Try loading the image of a source: decode it with the newest image loader that handles it (allocated with
 `allocator`). Fails with NO_IMAGE_LOADER if there is no image loader supporting it, or with the fault of a loader
 that supports it but failed. Do not call it from within an `ImageLoader`. Rust: `Context::try_load_image`.
 @return? NO_IMAGE_LOADER
*>
fn ColorImage? Context.try_load_image(&self, ImageSource source, SizeHint size_hint = {}, Allocator allocator = mem)
{
	size_hint = size_hint.or_default();
	// Fetched bytes are freed here (not in a @pool, which would also free a result allocated with tmem).
	// A source with its own bytes is decoded in place, without a copy.
	Allocator scratch = self.allocator ?: mem;
	char[] bytes = source.bytes.len ? source.bytes : self.try_load_bytes(source, scratch)!;
	defer if (!source.bytes.len) alloc::free(scratch, bytes);
	// Try the most recently added loaders first (Rust: `.iter().rev()`).
	foreach_r (l : self.image_loaders)
	{
		ColorImage? image = &l.load_sized ? l.load_sized(allocator, source.uri, bytes, size_hint) : l.load(allocator, source.uri, bytes);
		if (catch err = image)
		{
			if (err == IMAGE_NOT_SUPPORTED) continue;
			return err~;
		}
		return image;
	}
	return NO_IMAGE_LOADER~;
}

<*
 The texture of an image source: from the newest custom texture loader that handles it, else from the built-in
 loader, which decodes and uploads it the first time its uri is seen. Loaders are expected to cache results, so
 that this call is immediate-mode safe. Do not call it from within a `TextureLoader`.
 Rust: `Context::try_load_texture`.

 @return? NO_IMAGE_LOADER
*>
fn TextureHandle? Context.try_load_texture(&self, ImageSource source, TextureOptions options = epaint::TEXTURE_LINEAR, SizeHint size_hint = {})
{
	size_hint = size_hint.or_default();
	// Try the most recently added loaders first (Rust: `.iter().rev()`).
	foreach_r (l : self.texture_loaders)
	{
		TextureHandle? t = &l.load_sized ? l.load_sized(self, source, options, size_hint) : l.load(self, source, options);
		if (catch err = t)
		{
			if (err == IMAGE_NOT_SUPPORTED) continue;
			return err~;
		}
		return t;
	}
	DefaultTextureLoader built_in;
	return built_in.load_sized(self, source, options, size_hint);
}

<*
 The size in points of the original image behind `texture` (e.g. of an SVG before it was rasterized at some size
 hint), as Rust's `SizedTexture::size` of a `TexturePoll::Ready`: from the built-in loader's cache, else the
 texture's own size.
*>
fn Vec2 Context.loaded_image_source_size(&self, String uri, SizeHint size_hint, TextureHandle texture) @private
{
	if (try cached = self.image_cache.get(image_cache_key(uri, size_hint.or_default())))
	{
		if (!cached.error && cached.texture.id.eq(texture.id) && cached.source_size != {}) return cached.source_size;
	}
	return texture.resolution_vec2();
}

<*
 Release the memory and textures related to the given image uri (the cached texture or failure). If you attempt
 to load the image again, it will be reloaded from scratch. Rust: `Context::forget_image`.
*>
fn void Context.forget_image(&self, String uri)
{
	self.include_.forget(uri);
	foreach (l : self.texture_loaders) if (&l.forget) l.forget(self, uri);
	DefaultTextureLoader built_in;
	built_in.forget(self, uri);
}

// ---------------------------------------------------------------------------
// Built-in loaders and the rest of the loader API (egui/src/load.rs, load/**)

<*
 Maps uris to bytes, e.g. from `$embed`: serves the bytes given to `Context.include_bytes` (for uris such as
 "bytes://logo.png"); asked before all other bytes loaders. By convention, the uris should be prefixed with
 `bytes://`. Rust: `egui::load::DefaultBytesLoader`.
*>
struct DefaultBytesLoader (BytesLoader)
{
	HashMap{String, char[]} cache; // uri -> bytes (the bytes are borrowed: they must outlive the context)
	Allocator allocator; // owns the map (the Context sets its own; null: `mem`)
}

<* Rust: `DefaultBytesLoader::ID`. *>
const String DEFAULT_BYTES_LOADER_ID = "egui::load::bytes_loader::DefaultBytesLoader";

<* Rust: `BytesLoader::id`. *>
fn String DefaultBytesLoader.id(&self) @dynamic => DEFAULT_BYTES_LOADER_ID;

<* The included bytes of `uri` (copied with `allocator`), or IMAGE_NOT_SUPPORTED. Rust: `BytesLoader::load`. *>
fn char[]? DefaultBytesLoader.load(&self, Allocator allocator, String uri) @dynamic
{
	if (!self.cache.is_initialized()) return IMAGE_NOT_SUPPORTED~;
	char[] bytes = self.cache.get(uri) ?? IMAGE_NOT_SUPPORTED~!;
	char[] copy = alloc::new_array(allocator, char, bytes.len);
	copy[..] = bytes[..];
	return copy;
}

<* Include `bytes` under `uri`, unless the uri already has bytes. Rust: `DefaultBytesLoader::insert`. *>
fn void DefaultBytesLoader.insert(&self, String uri, char[] bytes)
{
	if (!self.cache.is_initialized()) self.cache.init(self.allocator ?: mem);
	// Rust: `entry(uri).or_insert_with_key(..)`: the first bytes given for a uri are kept.
	if (!self.cache.has_key(uri)) self.cache.set(uri, bytes);
}

<* Forget the given `uri`, evicting it from the cache. Rust: `BytesLoader::forget`. *>
fn void DefaultBytesLoader.forget(&self, String uri)
{
	if (self.cache.is_initialized()) self.cache.remove(uri);
}

<* Forget all URIs ever given to this loader (clear the cache). Rust: `BytesLoader::forget_all`. *>
fn void DefaultBytesLoader.forget_all(&self) @dynamic
{
	if (self.cache.is_initialized()) self.cache.clear();
}

<* The size of the cached data, in bytes. Rust: `BytesLoader::byte_size`. *>
fn usz DefaultBytesLoader.byte_size(&self)
{
	usz n;
	if (self.cache.is_initialized()) self.cache.@each(; String uri, char[] bytes) { n += bytes.len; };
	return n;
}

<* Free the storage. *>
fn void DefaultBytesLoader.free(&self)
{
	if (self.cache.is_initialized()) self.cache.free();
}

<*
 The built-in texture loader: decodes a source with the image loaders, uploads it once and caches the texture (or
 the failure) by uri. Rust: `egui::load::DefaultTextureLoader`; its cache is `Context.image_cache`, and
 `Context.try_load_texture` uses it after the custom texture loaders.
*>
struct DefaultTextureLoader (TextureLoader)
{
	char unused_;
}

<* Rust: `DefaultTextureLoader::ID`. *>
const String DEFAULT_TEXTURE_LOADER_ID = "egui::load::texture_loader::DefaultTextureLoader";

<* Rust: `TextureLoader::id`. *>
fn String DefaultTextureLoader.id(&self) @dynamic => DEFAULT_TEXTURE_LOADER_ID;

<* Rust: `TextureLoader::load` with the default size hint. *>
fn TextureHandle? DefaultTextureLoader.load(&self, Context* ctx, ImageSource source, TextureOptions options) @dynamic
	=> self.load_sized(ctx, source, options, size_hint::default_());

<*
 Rust: `TextureLoader::load`. SVG uris are cached per size hint (each hint is rasterized and uploaded once); for
 other images the hint is passed to the image loaders, but the first result is cached for all hints.
*>
fn TextureHandle? DefaultTextureLoader.load_sized(&self, Context* ctx, ImageSource source, TextureOptions options, SizeHint size_hint) @dynamic
{
	size_hint = size_hint.or_default();
	String key = image_cache_key(source.uri, size_hint);
	if (try cached = ctx.image_cache.get(key))
	{
		if (cached.error) return cached.error~;
		return cached.texture;
	}
	CachedImage entry;
	Allocator scratch = ctx.allocator ?: mem;
	ColorImage? image = ctx.try_load_image(source, size_hint, scratch);
	if (catch err = image)
	{
		entry.error = err;
	}
	else
	{
		entry.texture = ctx.load_texture(source.uri, image, options);
		entry.source_size = image.source_size;
		ColorImage owned = image;
		owned.free(scratch);
	}
	ctx.image_cache.set(key, entry);
	if (entry.error) return entry.error~;
	return entry.texture;
}

<* Rust: `TextureLoader::forget`: the texture of `uri` at every size hint. *>
fn void DefaultTextureLoader.forget(&self, Context* ctx, String uri) @dynamic
{
	foreach (key : ctx.image_cache.keys(tmem))
	{
		if (!image_cache_key_is_of(key, uri)) continue;
		CachedImage cached = ctx.image_cache.get(key)!!; // a key just listed
		if (!cached.error) ctx.free_texture(cached.texture);
		ctx.image_cache.remove(key)!!;
	}
}

<* Rust: `TextureLoader::forget_all`. *>
fn void DefaultTextureLoader.forget_all(&self, Context* ctx) @dynamic
{
	foreach (key : ctx.image_cache.keys(tmem))
	{
		CachedImage cached = ctx.image_cache.get(key)!!; // a key just listed
		if (!cached.error) ctx.free_texture(cached.texture);
		ctx.image_cache.remove(key)!!;
	}
}

<* The registered loaders of bytes, images, and textures. Rust: `egui::load::Loaders` (returned by `Context::loaders`). *>
struct Loaders
{
	DefaultBytesLoader* include;   // see `Context.include_bytes`
	List{BytesLoader}* bytes;      // see `Context.add_bytes_loader`
	List{ImageLoader}* image;      // see `Context.add_image_loader`
	List{TextureLoader}* texture;  // see `Context.add_texture_loader` (the built-in loader comes after these)
}

<* The registered loaders. Rust: `Context::loaders`. *>
fn Loaders Context.loaders(&self) => { &self.include_, &self.bytes_loaders, &self.image_loaders, &self.texture_loaders };

<*
 Associate some static bytes with a `uri` (e.g. "bytes://logo.svg"), making them available to `Ui.image`, `Image`
 and the loaders. By convention, the `uri` should start with `bytes://`. The bytes are borrowed and must outlive
 the context. Rust: `Context::include_bytes`.
*>
fn void Context.include_bytes(&self, String uri, char[] bytes)
{
	// Rust keeps the first bytes of a uri and the textures made from them: this is called every frame by
	// `ImageSource.load` of a bytes source. Use `Context.forget_image` to load other bytes under the same uri.
	self.include_.insert(uri, bytes);
}

<* Returns `true` if the chain of bytes, image, or texture loaders contains a loader with the given `id`. Rust: `Context::is_loader_installed`. *>
fn bool Context.is_loader_installed(&self, String id)
{
	if (id == DEFAULT_BYTES_LOADER_ID || id == DEFAULT_TEXTURE_LOADER_ID) return true;
	foreach (l : self.bytes_loaders) if (l.id() == id) return true;
	foreach (l : self.image_loaders) if (l.id() == id) return true;
	foreach (l : self.texture_loaders) if (l.id() == id) return true;
	return false;
}

<*
 Drop the included bytes and the textures cached by the texture loaders, so all images are loaded again.
 (`BytesLoader`/`ImageLoader` have no `forget_all` in this port's interfaces, so their own caches are kept.)
 Rust: `Context::forget_all_images`.
*>
fn void Context.forget_all_images(&self)
{
	self.include_.forget_all();
	foreach (l : self.texture_loaders) if (&l.forget_all) l.forget_all(self);
	DefaultTextureLoader d;
	d.forget_all(self);
}

<*
 Is any loader still loading something? This port's loaders load synchronously (`BytesLoader`/`ImageLoader`
 have no `has_pending`), so this is false. Rust: `Context::has_pending_images`.
*>
fn bool Context.has_pending_images(&self) => false;

<*
 Load a texture, or update a previously cached one if the image changed.

 This is like `load_texture`, but caches the texture by `id`, and only re-uploads the image when it or the
 options change. This makes it safe to call every frame, which is convenient for small, procedurally generated
 images.

 The `id` must be globally unique for each cached image (e.g. derived from a widget `Id`), or the callers will
 fight over the same texture, re-uploading it every frame.

 If this is not called for a full frame, the cache entry is evicted.
 Rust: `Context::load_texture_cached`.
*>
fn TextureHandle Context.load_texture_cached(&self, String name, Id id, ColorImage image, TextureOptions options)
{
	TextureCache* cache = self.memory_.caches.cache(TextureCache);
	cache.tex = &self.tex_manager_;
	ulong pixels_hash = hash_pixels(image.pixels);
	if (try cached = cache.textures.get_ref(id))
	{
		if (cached.options.eq(options) && cached.size.x == image.size.x && cached.size.y == image.size.y && cached.pixels_hash == pixels_hash)
		{
			cached.generation = cache.generation;
			return cached.handle;
		}
		self.free_texture(cached.handle);
		cache.textures.remove(id);
	}
	TextureHandle handle = self.load_texture(name, image, options);
	if (!cache.textures.is_initialized()) cache.textures.init(cache.allocator ?: mem);
	cache.textures.set(id, { options, image.size, pixels_hash, handle, cache.generation });
	return handle;
}

<* A texture of `load_texture_cached`. *>
struct CachedTexture @private
{
	TextureOptions options;
	sz[<2>] size;
	ulong pixels_hash;
	TextureHandle handle;
	uint generation; // the cache generation it was last requested in
}

<*
 The textures of `load_texture_cached`, kept in `Memory.caches`. Like Rust's `FramePublisher<Id, TextureHandle>`,
 an entry not requested for a full pass is evicted, and here eviction (and `free`) also frees its texture (Rust:
 dropping the `TextureHandle`).
*>
struct TextureCache (CacheTrait) @private
{
	uint generation;
	HashMap{Id, CachedTexture} textures;
	TextureManager* tex; // the context's texture manager (set on every use)
	Allocator allocator; // owns the map (set by `CacheStorage.cache`)
}

<* Evict (and free) the textures not requested since the last call. Rust: `CacheTrait::update`. *>
fn void TextureCache.update(&self) @dynamic
{
	if (!self.textures.is_initialized()) return;
	uint current = self.generation;
	List{Id} stale;
	stale.init(tmem);
	self.textures.@each(; Id id, CachedTexture t) { if (t.generation != current) stale.push(id); };
	foreach (id : stale)
	{
		if (self.tex) self.tex.free(self.textures.get(id)!!.handle.id);
		self.textures.remove(id);
	}
	self.generation++;
}

<* Number of cached textures. Rust: `CacheTrait::len`. *>
fn usz TextureCache.len(&self) @dynamic => self.textures.is_initialized() ? (usz)self.textures.len() : 0;

<* Free the cached textures and the map. *>
fn void TextureCache.free(&self)
{
	if (!self.textures.is_initialized()) return;
	if (self.tex) self.textures.@each(; Id id, CachedTexture t) { self.tex.free(t.handle.id); };
	self.textures.free();
}

fn ulong hash_pixels(Color32[] pixels) @private
{
	ulong h = 14695981039346656037;
	foreach (p : pixels)
	{
		h ^= (ulong)bitcast(p, uint);
		h *= 1099511628211;
	}
	return h;
}
