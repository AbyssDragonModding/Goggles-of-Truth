<* Texture book-keeping (Rust: `epaint/src/textures.rs`): `TextureManager`, `TextureMeta`, `TextureOptions`, `TexturesDelta`. *>
module epaint;
import emath, ecolor, std::collections::list, std::math @norecurse;

<* `TextureManager.meta`: no texture with that id is allocated (Rust returns `None`). *>
excuse TEXTURE_NOT_ALLOCATED;

// ----------------------------------------------------------------------------

<* How the texture texels are filtered (Rust: `TextureFilter`). *>
enum TextureFilter : char
{
	<*
	 Show the nearest pixel value.

	 When zooming in you will get sharp, square pixels/texels.
	 When zooming out you will get a very crisp (and aliased) look.
	*>
	NEAREST,
	<*
	 Linearly interpolate the nearest neighbors, creating a smoother look when zooming in and out.
	*>
	LINEAR,
}

<*
 Defines how textures are wrapped around objects when texture coordinates fall outside the [0, 1] range
 (Rust: `TextureWrapMode`).
*>
enum TextureWrapMode : char
{
	<*
	 Stretches the edge pixels to fill beyond the texture's bounds (the default).

	 This is what you want to use for a normal image in a GUI.
	*>
	CLAMP_TO_EDGE,
	<*
	 Tiles the texture across the surface, repeating it horizontally and vertically.
	*>
	REPEAT,
	<*
	 Mirrors the texture with each repetition, creating symmetrical tiling.
	*>
	MIRRORED_REPEAT,
}

<*
 How the texture texels are filtered (Rust: `TextureOptions`). Rust's `mipmap_mode: Option<TextureFilter>`
 is `has_mipmap_mode` + `mipmap_mode` here. The default is `texture_options::LINEAR`.
*>
struct TextureOptions
{
	<*
	 How to filter when magnifying (when texels are larger than pixels).
	*>
	TextureFilter magnification;
	<*
	 How to filter when minifying (when texels are smaller than pixels).
	*>
	TextureFilter minification;
	<*
	 How to wrap the texture when the texture coordinates are outside the [0, 1] range.
	*>
	TextureWrapMode wrap_mode;
	<*
	 Whether `mipmap_mode` is set (Rust: `mipmap_mode.is_some()`).
	*>
	bool has_mipmap_mode;
	<*
	 How to filter between texture mipmaps, when `has_mipmap_mode`.

	 Mipmaps ensures textures look smooth even when the texture is very small and pixels are much
	 larger than individual texels.

	 This may not be available on all backends (in Rust currently only `egui_glow`).
	*>
	TextureFilter mipmap_mode;
}

<*
 The same options with the mipmap filter set (Rust: `TextureOptions::with_mipmap_mode(Some(mode))`);
 `enabled = false` is Rust's `with_mipmap_mode(None)`.
*>
fn TextureOptions TextureOptions.with_mipmap_mode(self, TextureFilter mipmap_mode, bool enabled = true)
{
	self.has_mipmap_mode = enabled;
	self.mipmap_mode = enabled ? mipmap_mode : NEAREST;
	return self;
}

<* Equality (Rust: `PartialEq`). *>
fn bool TextureOptions.eq(self, TextureOptions o)
	=> self.magnification == o.magnification && self.minification == o.minification && self.wrap_mode == o.wrap_mode
	&& self.has_mipmap_mode == o.has_mipmap_mode && (!self.has_mipmap_mode || self.mipmap_mode == o.mipmap_mode);

<* Linear filtering, clamped (Rust: `TextureOptions::LINEAR`, also `texture_options::LINEAR`). *>
const TextureOptions TEXTURE_LINEAR = { LINEAR, LINEAR, CLAMP_TO_EDGE, false, NEAREST };
<* Nearest filtering, clamped (Rust: `TextureOptions::NEAREST`, also `texture_options::NEAREST`). *>
const TextureOptions TEXTURE_NEAREST = { NEAREST, NEAREST, CLAMP_TO_EDGE, false, NEAREST };

<* Constants of `TextureOptions` (Rust: `TextureOptions::...`). *>
module epaint::texture_options;
import epaint;

<*
 Linear magnification and minification (Rust: `TextureOptions::LINEAR`, the default).
*>
const TextureOptions LINEAR = epaint::TEXTURE_LINEAR;
<* Nearest magnification and minification (Rust: `TextureOptions::NEAREST`). *>
const TextureOptions NEAREST = epaint::TEXTURE_NEAREST;
<*
 Linear magnification and minification, but with the texture repeated (Rust: `TextureOptions::LINEAR_REPEAT`).
*>
const TextureOptions LINEAR_REPEAT = { LINEAR, LINEAR, REPEAT, false, NEAREST };
<*
 Linear magnification and minification, but with the texture mirrored and repeated
 (Rust: `TextureOptions::LINEAR_MIRRORED_REPEAT`).
*>
const TextureOptions LINEAR_MIRRORED_REPEAT = { LINEAR, LINEAR, MIRRORED_REPEAT, false, NEAREST };
<*
 Nearest magnification and minification, but with the texture repeated (Rust: `TextureOptions::NEAREST_REPEAT`).
*>
const TextureOptions NEAREST_REPEAT = { NEAREST, NEAREST, REPEAT, false, NEAREST };
<*
 Nearest magnification and minification, but with the texture mirrored and repeated
 (Rust: `TextureOptions::NEAREST_MIRRORED_REPEAT`).
*>
const TextureOptions NEAREST_MIRRORED_REPEAT = { NEAREST, NEAREST, MIRRORED_REPEAT, false, NEAREST };

// ----------------------------------------------------------------------------

module epaint;
import emath, ecolor, std::collections::list, std::math @norecurse;

<* One texture to create or update: an entry of `TexturesDelta.set` (Rust: a `(TextureId, ImageDelta)` map entry). *>
struct TextureSet
{
	TextureId id;
	ImageDelta delta;
}

<*
 What has been allocated and freed during the last period: commands for the integration painter (Rust: `TexturesDelta`).
 Rust's `set: HashMap<TextureId, SmallVec<[ImageDelta; 1]>>` is a list of `(id, delta)` here, in push order
 (so per-texture order is kept), and `free: HashSet<TextureId>` is a list without duplicates.
 Apply `set` before painting and `free` after. Zero-initialized lists use the heap; call `init` to pick an allocator.
 The deltas borrow their pixels (see `TextureManager.take_delta`).
*>
struct TexturesDelta
{
	<*
	 New or changed textures. Apply before painting.
	*>
	List{TextureSet} set;
	<*
	 Textures to free after painting.
	*>
	List{TextureId} free;
}

<* Prepare empty lists using `allocator`. *>
fn void TexturesDelta.init(&self, Allocator allocator)
{
	self.set.init(allocator);
	self.free.init(allocator);
}

<* True if there is nothing to set or free (Rust: `TexturesDelta::is_empty`). *>
fn bool TexturesDelta.is_empty(&self) => self.set.len() == 0 && self.free.len() == 0;

<* Remove all `set` entries for `id`. *>
fn void TexturesDelta.remove_set(&self, TextureId id)
{
	for (sz i = self.set.len(); i > 0; i--)
	{
		if (self.set[i - 1].id.eq(id)) self.set.remove_at(i - 1);
	}
}

<*
 Inserts an `ImageDelta` (Rust: `TexturesDelta::push`).

 If this `TexturesDelta` already contains this `TextureId`, and this is a `whole` delta,
 the previous deltas for this id are discarded; a partial one is added after them.
*>
fn void TexturesDelta.push(&self, TextureId id, ImageDelta delta)
{
	if (delta.is_whole()) self.remove_set(id);
	self.set.push({ id, delta });
}

<*
 Queue `id` for freeing (Rust: `TexturesDelta::free(id)`; renamed as C3 forbids a method named like the `free` field).
*>
fn void TexturesDelta.free_id(&self, TextureId id)
{
	foreach (f : self.free) if (f.eq(id)) return;
	self.free.push(id);
}

<*
 Add all the changes of `newer` after ours, and leave `newer` empty (Rust: `TexturesDelta::append`, which takes it by value).
 Textures freed by `newer` drop our pending `set` entries for them.
*>
fn void TexturesDelta.append(&self, TexturesDelta* newer)
{
	foreach (id : newer.free) self.remove_set(id);
	foreach (s : newer.set) self.push(s.id, s.delta);
	foreach (id : newer.free) self.free_id(id);
	newer.clear();
}

<* Remove all entries, keeping the capacity (Rust: `TexturesDelta::clear`). *>
fn void TexturesDelta.clear(&self)
{
	self.set.clear();
	self.free.clear();
}

// ----------------------------------------------------------------------------

<* Meta-data about an allocated texture (Rust: `TextureMeta`). *>
struct TextureMeta
{
	<*
	 A human-readable name useful for debugging (owned by the manager).
	*>
	String name;
	<*
	 width x height
	*>
	sz[<2>] resolution;
	<*
	 4 or 1
	*>
	sz bytes_per_pixel;
	<*
	 Free when this reaches zero.
	*>
	sz retain_count;
	<*
	 The texture filtering mode to use when rendering.
	*>
	TextureOptions options;
}

<* Size in bytes: width x height x bytes_per_pixel (Rust: `TextureMeta::bytes_used`). *>
fn sz TextureMeta.bytes_used(&self) => self.resolution[0] * self.resolution[1] * self.bytes_per_pixel;

<* An allocated texture: Rust's `(&TextureId, &TextureMeta)` item of `TextureManager::allocated`. *>
struct TextureEntry
{
	TextureId id;
	TextureMeta meta;
}

<*
 Low-level manager for allocating textures; communicates with the painter through `take_delta` (Rust: `TextureManager`).
 Difference from Rust: ids start at `Managed(1)`, as `Managed(0)` (TEXTURE_DEFAULT) is the font atlas, which the
 Context uploads directly. Pixels handed to `alloc` / `set` are copied into the manager's allocator until `take_delta`.
 `init(allocator)` then `free_all()` (Rust: `Default` / `Drop`).
*>
struct TextureManager
{
	<*
	 We allocate texture ids linearly.
	*>
	ulong next_id;
	<*
	 Information about currently allocated textures.
	*>
	List{TextureEntry} metas;
	<*
	 Changes accumulated until `take_delta` (allocated from `allocator`, owns its pixels).
	*>
	TexturesDelta delta;
	<*
	 Allocator given to `init`; owns the metas, names and pending pixels.
	*>
	Allocator allocator;
}

<* Prepare the manager, allocating from `allocator`; ids start at 1 as 0 is the font atlas. *>
fn void TextureManager.init(&self, Allocator allocator = mem)
{
	self.next_id = 1;
	self.allocator = allocator;
	self.metas.init(allocator);
	self.delta.init(allocator);
}

<*
 Index of `id` in `metas`.
 @return? NOT_FOUND
*>
fn sz? TextureManager.find(&self, TextureId id)
{
	foreach (i, &e : self.metas) if (e.id.eq(id)) return (sz)i;
	return NOT_FOUND~;
}

<* Push a copy of `delta` (from the manager's allocator), releasing the pixels of the deltas it replaces. *>
fn void TextureManager.push_delta(&self, TextureId id, ImageDelta delta)
{
	delta.image.color = delta.image.color.clone(self.allocator);
	if (delta.is_whole())
	{
		for (sz i = self.delta.set.len(); i > 0; i--)
		{
			TextureSet* s = &self.delta.set[i - 1];
			if (!s.id.eq(id)) continue;
			alloc::free(self.allocator, s.delta.image.pixels);
			self.delta.set.remove_at(i - 1);
		}
	}
	self.delta.set.push({ id, delta });
}

<*
 Allocate a new texture (Rust: `TextureManager::alloc`).

 The given name can be useful for later debugging. `name` and the pixels are copied,
 so the caller keeps ownership of both.

 The returned `TextureId` is `MANAGED`, with an index increasing with each call to `alloc`.
 In Rust the first texture you allocate is `Managed(0) == TextureId::default()` and MUST have a white pixel
 at (0,0) (`WHITE_UV`); here ids start at 1, since the font atlas `Managed(0)` is uploaded by the Context.

 The texture is given a retain-count of `1`, requiring one call to `free` to free it.
*>
fn TextureId TextureManager.alloc(&self, String name, ImageData image, TextureOptions options)
{
	TextureId id = { MANAGED, self.next_id++ };
	self.metas.push({ id, { name.copy(self.allocator), image.resolution(), image.bytes_per_pixel(), 1, options } });
	self.push_delta(id, image_delta::full(image, options));
	return id;
}

<*
 Assign a new image to an existing texture,
 or update a region of it (Rust: `TextureManager::set`).
 The pixels are copied. Setting an unallocated texture is a debug assertion in Rust and ignored here.
*>
fn void TextureManager.set(&self, TextureId id, ImageDelta delta)
{
	sz? i = self.find(id);
	if (catch i) return;
	TextureMeta* meta = &self.metas[i].meta;
	if (delta.has_pos)
	{
		assert(delta.pos[0] + delta.image.width() <= meta.resolution[0]
			&& delta.pos[1] + delta.image.height() <= meta.resolution[1],
			"Partial texture update is outside the bounds of the texture");
	}
	else
	{
		meta.resolution = delta.image.resolution();
		meta.bytes_per_pixel = delta.image.bytes_per_pixel();
	}
	self.push_delta(id, delta);
}

<*
 Free an existing texture (Rust: `TextureManager::free`): decrease the retain-count; at zero forget the
 texture and queue it for freeing by the backend.
*>
fn void TextureManager.free(&self, TextureId id)
{
	sz? i = self.find(id);
	if (catch i) return;
	TextureMeta* meta = &self.metas[i].meta;
	if (--meta.retain_count > 0) return;
	meta.name.free(self.allocator);
	self.metas.remove_at(i);
	self.delta.free_id(id);
}

<*
 Increase the retain-count of the given texture (Rust: `TextureManager::retain`).

 For each time you call `retain` you must call `free` one additional time.
*>
fn void TextureManager.retain(&self, TextureId id)
{
	if (try i = self.find(id)) self.metas[i].meta.retain_count++;
}

<*
 Get meta-data about a specific texture (Rust: `TextureManager::meta`).

 @return? TEXTURE_NOT_ALLOCATED
*>
fn TextureMeta*? TextureManager.meta(&self, TextureId id)
{
	sz i = (self.find(id) ?? TEXTURE_NOT_ALLOCATED~)!;
	return &self.metas[i].meta;
}

<*
 Get meta-data about all allocated textures, in allocation order (Rust: `TextureManager::allocated`, which
 uses arbitrary order). Valid until the next change.
*>
fn TextureEntry[] TextureManager.allocated(&self) => self.metas.array_view();

<*
 Total number of allocated textures (Rust: `TextureManager::num_allocated`).
*>
fn sz TextureManager.num_allocated(&self) => self.metas.len();

<*
 Take and reset changes since last frame (Rust: `TextureManager::take_delta`).

 These should be applied to the painting subsystem each frame. The deltas are copied
 into `allocator` (normally tmem for this frame) and the manager's copies released.
*>
fn TexturesDelta TextureManager.take_delta(&self, Allocator allocator)
{
	TexturesDelta out;
	out.init(allocator);
	foreach (s : self.delta.set)
	{
		TextureSet copy = s;
		copy.delta.image.color = s.delta.image.color.clone(allocator);
		alloc::free(self.allocator, s.delta.image.pixels);
		out.set.push(copy);
	}
	foreach (f : self.delta.free) out.free.push(f);
	self.delta.clear();
	return out;
}

<* Release all memory the manager owns (Rust: `Drop`). *>
fn void TextureManager.free_all(&self)
{
	foreach (s : self.delta.set) alloc::free(self.allocator, s.delta.image.pixels);
	foreach (&e : self.metas) e.meta.name.free(self.allocator);
	self.delta.set.free();
	self.delta.free.free();
	self.metas.free();
}
