<*
 epaint::text::font_id (Rust: `epaint/src/text/font_id.rs`): FontId and FontFamily.
*>
module epaint;
import emath, ecolor, std::io, std::hash::fnv64a;

<* The variant of a `FontFamily` (Rust: the variants of `enum FontFamily`). *>
enum FontFamilyKind : char
{
	<*
	 A font where some characters are wider than other (e.g. 'w' is wider than 'i').

	 Proportional fonts are easier to read and should be the preferred choice in most situations.
	 This is the default.
	*>
	PROPORTIONAL,
	<*
	 A font where each character is the same width (`w` is the same width as `i`).

	 Useful for code snippets, or when you need to align numbers or text.
	*>
	MONOSPACE,
	<* One of the user-chosen names in `FontDefinitions.families` (Rust: `FontFamily::Name(Arc<str>)`). *>
	NAME,
}

<*
 Font of unknown size (Rust: `FontFamily`): `font_family::PROPORTIONAL`, `font_family::MONOSPACE`,
 or by user-chosen name with `font_family::name("arial")`.
 The zero value is `PROPORTIONAL` (the Rust default).
 `name` is only used for `NAME` and is borrowed (Rust shares it with an `Arc<str>`): keep it alive as long as the
 family is used (string literals are fine). `FontDefinitions` and `Fonts` keep their own copies.
*>
struct FontFamily
{
	<* Which variant. *>
	FontFamilyKind kind;
	<* The name, for `NAME` (Rust: the `Arc<str>` of `FontFamily::Name`). *>
	String name;
}

<* Equality (Rust: `==`): same variant and, for `NAME`, the same name. *>
fn bool FontFamily.eq(self, FontFamily o) => self.kind == o.kind && (self.kind != NAME || self.name == o.name);
<* `==` / `!=` (Rust: `PartialEq`), same as `eq`. *>
fn bool FontFamily.op_eq(self, FontFamily o) @operator(==) => self.eq(o);

<* Ordering like the derived Rust `Ord`: PROPORTIONAL < MONOSPACE < NAME, names alphabetically. Returns <0, 0 or >0. *>
fn int FontFamily.cmp(self, FontFamily o)
{
	if (self.kind != o.kind) return (int)self.kind.ordinal - (int)o.kind.ordinal;
	if (self.kind != NAME) return 0;
	sz n = self.name.len < o.name.len ? self.name.len : o.name.len;
	for (sz i = 0; i < n; i++)
	{
		if (self.name[i] != o.name[i]) return (int)self.name[i] - (int)o.name[i];
	}
	return self.name.len < o.name.len ? -1 : self.name.len > o.name.len ? 1 : 0;
}

<* A 64-bit hash (Rust: `Hash`). *>
fn ulong FontFamily.hash(self)
{
	Fnv64a h;
	h.init();
	char k = (char)self.kind.ordinal;
	h.update((&k)[:1]);
	if (self.kind == NAME) h.update(self.name);
	return (ulong)h;
}

<* Copy the name with `allocator` (for keeping a family beyond the life of its name). *>
fn FontFamily FontFamily.copy(self, Allocator allocator)
{
	if (self.kind == NAME) self.name = self.name.copy(allocator);
	return self;
}

<* Free a copy made with `FontFamily.copy`. *>
fn void FontFamily.free(&self, Allocator allocator)
{
	if (self.kind == NAME && self.name.len) self.name.free(allocator);
	self.name = "";
}

<* Rust: `Display`: "Proportional", "Monospace", or the name. *>
fn sz? FontFamily.to_format(&self, Formatter* f) @dynamic
{
	switch (self.kind)
	{
		case PROPORTIONAL: return f.print("Proportional");
		case MONOSPACE: return f.print("Monospace");
		case NAME: return f.print(self.name);
	}
}

<* How to select a sized font (Rust: `FontId`). The zero value is not the Rust default (use `font_id::default_()`). *>
struct FontId
{
	<* Height in points. *>
	float size;
	<* What font family to use. *>
	FontFamily family;
}

<* Equality (Rust: `==`). *>
fn bool FontId.eq(self, FontId o) => self.size == o.size && self.family.eq(o.family);

<* A 64-bit hash (Rust: `Hash`, which hashes the size as an ordered float). *>
fn ulong FontId.hash(self)
{
	float size = self.size == 0.0f ? 0.0f : self.size; // -0 == +0
	ulong h = self.family.hash();
	uint bits = bitcast(size, uint);
	return (h ^ bits) * 0x100000001b3UL;
}

<* Constants and constructors of `FontFamily` (Rust: `FontFamily::...`). *>
module epaint::font_family;
import epaint;

<*
 A font where some characters are wider than other (e.g. 'w' is wider than 'i').

 Proportional fonts are easier to read and should be the preferred choice in most situations.

 Rust: `FontFamily::Proportional` (the default).
*>
const FontFamily PROPORTIONAL = { .kind = FontFamilyKind.PROPORTIONAL };
<*
 A font where each character is the same width (`w` is the same width as `i`).

 Useful for code snippets, or when you need to align numbers or text.

 Rust: `FontFamily::Monospace`.
*>
const FontFamily MONOSPACE = { .kind = FontFamilyKind.MONOSPACE };

<*
 One of the names in `FontDefinitions.families` (Rust: `FontFamily::Name(name.into())`).
 `name` is borrowed, see `FontFamily`.

 ```
 // User-chosen names:
 FontFamily arial = font_family::name("arial");
 FontFamily serif = font_family::name("serif");
 ```
*>
fn FontFamily name(String name) => { .kind = NAME, .name = name };

<* Rust: `FontFamily::default()` (= PROPORTIONAL). *>
fn FontFamily default_() => PROPORTIONAL;

<* Constructors of `FontId` (Rust: `FontId::...`). *>
module epaint::font_id;
import epaint;

<* Rust: `FontId::new`. *>
fn FontId new(float size, FontFamily family) => { size, family };
<* Proportional font of the given size (Rust: `FontId::proportional`). *>
fn FontId proportional(float size) => { size, font_family::PROPORTIONAL };
<* Monospace font of the given size (Rust: `FontId::monospace`). *>
fn FontId monospace(float size) => { size, font_family::MONOSPACE };
<* Rust: `FontId::default()`: 14 points, proportional. *>
fn FontId default_() => { 14.0f, font_family::PROPORTIONAL };
