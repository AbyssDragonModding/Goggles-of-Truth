<* Handles to managed textures (Rust: `epaint/src/texture_handle.rs`). *>
module epaint;
import emath, std::math @norecurse;

<*
 Used to paint images: a texture allocated in a `TextureManager` (Rust: `TextureHandle`).

 An _image_ is pixels stored in RAM, and represented using `ImageData`.
 Before you can paint it however, you need to convert it to a _texture_.

 If you are using egui, use `Context.load_texture`.

 Rust holds an `Arc<RwLock<TextureManager>>` and frees the texture when the last clone is dropped; here the handle
 points at the manager (which must outlive it), `clone()` retains and `free()` releases (Rust: `Drop`).
 Rust's `id()` is the `id` field (C3 forbids a method named like a field).

 See also `TextureManager`.
*>
struct TextureHandle
{
	TextureManager* tex_mngr;
	TextureId id;
}

<* Another handle to the same texture, increasing its retain-count (Rust: `Clone`). *>
fn TextureHandle TextureHandle.clone(&self)
{
	if (self.tex_mngr) self.tex_mngr.retain(self.id);
	return *self;
}

<* Release this handle: the texture is freed when its retain-count reaches zero (Rust: `Drop`). *>
fn void TextureHandle.free(&self)
{
	if (self.tex_mngr) self.tex_mngr.free(self.id);
	self.tex_mngr = null;
}

<* Equality by texture id (Rust: `PartialEq`). *>
fn bool TextureHandle.eq(&self, TextureHandle other) => self.id.eq(other.id);
<* Hash of the texture id (Rust: `Hash`). *>
fn uint TextureHandle.hash(&self) => self.id.hash();

<*
 Assign a new image to an existing texture; the pixels are copied (Rust: `TextureHandle::set`).
*>
fn void TextureHandle.set(&self, ColorImage image, TextureOptions options)
{
	self.tex_mngr.set(self.id, image_delta::full(image, options));
}

<*
 Assign a new image to a subregion of the whole texture; the pixels are copied (Rust: `TextureHandle::set_partial`).
*>
fn void TextureHandle.set_partial(&self, sz[<2>] pos, ColorImage image, TextureOptions options)
{
	self.tex_mngr.set(self.id, image_delta::partial(pos, image, options));
}

<* Width x height, or {0, 0} if the texture is not allocated (Rust: `TextureHandle::resolution`). *>
fn sz[<2>] TextureHandle.resolution(&self)
{
	if (!self.tex_mngr) return { 0, 0 };
	if (try meta = self.tex_mngr.meta(self.id)) return meta.resolution;
	return { 0, 0 };
}

<* Deprecated: renamed `resolution` (Rust: `TextureHandle::size`). *>
fn sz[<2>] TextureHandle.size(&self) @deprecated("Renamed 'resolution'") => self.resolution();

<* Width x height as a Vec2 (Rust: `TextureHandle::resolution_vec2`). *>
fn Vec2 TextureHandle.resolution_vec2(&self) => (Vec2)self.resolution();

<* Deprecated: renamed `resolution_vec2` (Rust: `TextureHandle::size_vec2`). *>
fn Vec2 TextureHandle.size_vec2(&self) @deprecated("Renamed 'resolution_vec2'") => self.resolution_vec2();

<* Width x height x bytes per pixel (Rust: `TextureHandle::byte_size`). *>
fn sz TextureHandle.byte_size(&self)
{
	if (!self.tex_mngr) return 0;
	if (try meta = self.tex_mngr.meta(self.id)) return meta.bytes_used();
	return 0;
}

<* Width / height (Rust: `TextureHandle::aspect_ratio`). *>
fn float TextureHandle.aspect_ratio(&self)
{
	sz[<2>] r = self.resolution();
	return (float)r[0] / (float)math::max(r[1], (sz)1);
}

<* The debug name, or "<none>"; valid while the texture is allocated (Rust: `TextureHandle::name`). *>
fn String TextureHandle.name(&self)
{
	if (!self.tex_mngr) return "<none>";
	if (try meta = self.tex_mngr.meta(self.id)) return meta.name;
	return "<none>";
}

<* Constructors of `TextureHandle` (Rust: `TextureHandle::new`). *>
module epaint::texture_handle;
import epaint;

<*
 A handle to an allocated texture; takes over one retain-count (Rust: `TextureHandle::new`).

 If you are using egui, use `Context.load_texture` instead.
*>
fn TextureHandle new(TextureManager* tex_mngr, TextureId id) @inline => { tex_mngr, id };
