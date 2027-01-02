<*
 epaint::text::font_data (Rust: `epaint/src/text/font_data.rs`): Blob, FontData, FontVariationAxis.
*>
module epaint;
import emath, ecolor, epaint::ttf;

<* The shared state behind a `Blob`. *>
struct BlobInner
{
	char[] bytes;
	Allocator allocator;   // allocated this BlobInner; also frees `bytes` when owned
	bool owned;
	int refs;
}

<*
 Shared, immutable bytes of a font file (Rust: `Blob = Arc<dyn AsRef<[u8]> + Send + Sync>`).
 Cheap to clone (`Blob.clone` adds a reference, `Blob.free` drops one; the last one frees owned bytes).
 Can wrap static bytes (`blob::from_static`) or owned bytes (`blob::from_owned`). The count is not atomic:
 share a Blob between threads only with external locking. The zero value is an empty blob.
*>
struct Blob
{
	BlobInner* inner;
}

<* The bytes (Rust: `AsRef<[u8]>`). *>
fn char[] Blob.bytes(self) => self.inner ? self.inner.bytes : {};
<* Another reference to the same bytes (Rust: `Arc::clone`). *>
fn Blob Blob.clone(self)
{
	if (self.inner) self.inner.refs++;
	return self;
}
<* Drop this reference; frees owned bytes with the last one. *>
fn void Blob.free(&self)
{
	BlobInner* inner = self.inner;
	self.inner = null;
	if (!inner || --inner.refs > 0) return;
	if (inner.owned) alloc::free(inner.allocator, inner.bytes.ptr);
	alloc::free(inner.allocator, inner);
}
<* Do both share the same bytes (Rust: `Arc::ptr_eq`)? *>
fn bool Blob.ptr_eq(self, Blob o) => self.inner == o.inner;

<* Constructors of `Blob`. *>
module epaint::blob;
import epaint;

<*
 Wrap bytes that outlive every use, e.g. `$embed`ded data (Rust: `Arc::new(&'static [u8])`).
 The shared reference count is allocated from `allocator`.
*>
fn Blob from_static(char[] bytes, Allocator allocator = mem)
{
	BlobInner* inner = alloc::new(allocator, BlobInner);
	*inner = { .bytes = bytes, .allocator = allocator, .refs = 1 };
	return { inner };
}

<*
 Take ownership of `bytes`, allocated with `allocator`; freed when the last reference is dropped (Rust: `Arc::new(Vec<u8>)`).
 The shared reference count is allocated from the same `allocator`.
*>
fn Blob from_owned(char[] bytes, Allocator allocator = mem)
{
	BlobInner* inner = alloc::new(allocator, BlobInner);
	*inner = { .bytes = bytes, .allocator = allocator, .owned = true, .refs = 1 };
	return { inner };
}

module epaint;
import emath, ecolor, epaint::ttf;

<*
 A `.ttf` or `.otf` file and a font face index (Rust: `FontData`).
 Holds a reference to its `Blob`: `FontData.clone` shares it, `FontData.free` releases it.
*>
struct FontData
{
	<* The content of a `.ttf` or `.otf` file. Shared, so that cloning a FontData does not copy the file. *>
	Blob font;
	<* Which font face in the file to use. When in doubt, use 0. *>
	uint index;
	<*
	 Tweaks to how this font face is laid out and rendered.
	 (Rust also has the builder `FontData::tweak(self, tweak)`; C3 forbids a method named like a field,
	 so set this field instead.)
	*>
	FontTweak tweak;
}

<* The content of the font file (Rust: `FontData::bytes`, also `AsRef<[u8]>`). *>
fn char[] FontData.bytes(&self) => self.font.bytes();

<* Another FontData sharing the same bytes (Rust: `Clone`). *>
fn FontData FontData.clone(&self)
{
	FontData copy = *self;
	copy.font = self.font.clone();
	return copy;
}

<* Release the reference to the bytes. *>
fn void FontData.free(&self) => self.font.free();

<* Equality (Rust: `==`): same index and tweak, and the same bytes (shared or equal). *>
fn bool FontData.eq(&self, FontData* o)
	=> self.index == o.index && self.tweak.eq(&o.tweak) && (self.font.ptr_eq(o.font) || self.bytes() == o.bytes());

<*
 The variation axes of this font, e.g. `wght` (weight) and `wdth` (width), allocated with `allocator`
 (free with `font_variation_axis::free_all`).

 Use this to discover which axes a variable font supports, and their valid ranges, so a UI can offer the right
 knobs instead of making the user guess tags and values for `FontTweak.coords`.

 Returns an empty list for non-variable (static) fonts, or if the font data fails to parse.
*>
fn FontVariationAxis[] FontData.variation_axes(&self, Allocator allocator)
{
	FontFile? file = ttf::parse(self.bytes(), self.index);
	if (catch file) return {};
	// Not in a @pool: `allocator` may be tmem, and the result must outlive this call.
	ttf::VariationAxisRecord[] records = file.variation_axes(mem);
	defer if (records.ptr) free(records.ptr);
	FontVariationAxis[] out = alloc::new_array(allocator, FontVariationAxis, records.len);
	foreach (i, r : records)
	{
		// Owned by `out[i]` (freed by `font_variation_axis::free_all`); an empty name is stored as none.
		String name;
		if (try n = file.localized_name(allocator, r.name_id))
		{
			if (n.len)
			{
				name = n;
			}
			else
			{
				n.free(allocator);
			}
		}
		out[i] = {
			.tag = tag::from_u32(r.tag),
			.name = name,
			.range = { r.min_value, r.max_value },
			.default_ = r.default_value,
			.hidden = r.hidden,
		};
	}
	return out;
}

<*
 A single variation axis of a variable font, e.g. weight (`wght`) or width (`wdth`)
 (Rust: `FontVariationAxis`). Obtained via `FontData.variation_axes`.
*>
struct FontVariationAxis
{
	<* The axis tag, e.g. `wght` or `wdth`. *>
	Tag tag;
	<* Human-readable axis name, if the font provides one (e.g. "Weight"); empty = none (Rust: `Option<String>`). *>
	String name;
	<* Valid range of values for this axis, `min..=max`. *>
	Rangef range;
	<* The value used when the axis is not overridden (Rust: `default`, a keyword in C3). *>
	float default_;
	<* Whether the font recommends hiding this axis from user interfaces. *>
	bool hidden;
}

<* Equality (Rust: `==`). *>
fn bool FontVariationAxis.eq(&self, FontVariationAxis* o)
	=> self.tag.eq(o.tag) && self.name == o.name && self.range.min == o.range.min && self.range.max == o.range.max
	&& self.default_ == o.default_ && self.hidden == o.hidden;

<* Helpers for `FontVariationAxis` lists. *>
module epaint::font_variation_axis;
import epaint;

<* Free a list returned by `FontData.variation_axes` (and the names in it). *>
fn void free_all(Allocator allocator, FontVariationAxis[] axes)
{
	foreach (a : axes) if (a.name.len) a.name.free(allocator);
	if (axes.ptr) alloc::free(allocator, axes.ptr);
}

<* Constructors of `FontData` (Rust: `FontData::...`). *>
module epaint::font_data;
import epaint;

<*
 Bytes that outlive every use, e.g. `$embed`ded (Rust: `FontData::from_static`). Face 0, default tweak.
 The shared reference is allocated from `allocator`.
*>
fn FontData from_static(char[] font, Allocator allocator = mem) => from_blob(blob::from_static(font, allocator), 0);

<* Take ownership of bytes allocated with `allocator` (Rust: `FontData::from_owned(Vec<u8>)`). Face 0, default tweak. *>
fn FontData from_owned(char[] font, Allocator allocator = mem) => from_blob(blob::from_owned(font, allocator), 0);

<*
 Use already shared bytes, e.g. a memory-mapped system font file, without copying them.
 Takes over the reference. Rust: `FontData::from_blob`.
*>
fn FontData from_blob(Blob font, uint index) => { .font = font, .index = index, .tweak = font_tweak::default_() };
