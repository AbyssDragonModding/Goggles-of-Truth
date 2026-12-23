<*
 epaint::text::index: strongly-typed offsets into text (Rust: `epaint/src/text/index.rs`).

 UTF-8 text can be indexed either by byte offset or by character (Unicode scalar) offset.
 Mixing the two is a common source of bugs, so distinct types keep them apart.
 Rust's tuple field `.0` is a cast here: `(sz)index`.
*>
module epaint;
import std::collections::list;

<*
 A byte offset into a UTF-8 string (Rust: `ByteIndex(pub usize)`).
 Slice a `String` with it: `text[(sz)start:(sz)(end - start)]`. Converts implicitly to `sz`.
*>
typedef ByteIndex @constinit = inline sz;

<*
 A character (Unicode scalar) offset into a string (Rust: `CharIndex(pub usize)`).
 Counts characters, not bytes. Converts implicitly to `sz`. See also `CCursor`.
*>
typedef CharIndex @constinit = inline sz;

<* Saturating integer addition (Rust: `ByteIndex::saturating_add`). *>
fn ByteIndex ByteIndex.saturating_add(self, sz rhs) => (sz)self > sz::max - rhs ? (ByteIndex)sz::max : (ByteIndex)((sz)self + rhs);
<* Saturating integer subtraction (Rust: `ByteIndex::saturating_sub`). *>
fn ByteIndex ByteIndex.saturating_sub(self, sz rhs) => (sz)self > rhs ? (ByteIndex)((sz)self - rhs) : (ByteIndex)0;
<* Add a plain count (Rust: `impl Add<usize> for ByteIndex`). *>
fn ByteIndex ByteIndex.add_usize(self, sz rhs) @operator(+) => (ByteIndex)((sz)self + rhs);
<* Subtract a plain count (Rust: `impl Sub<usize> for ByteIndex`). *>
fn ByteIndex ByteIndex.sub_usize(self, sz rhs) @operator(-) => (ByteIndex)((sz)self - rhs);

<* Saturating integer addition (Rust: `CharIndex::saturating_add`). *>
fn CharIndex CharIndex.saturating_add(self, sz rhs) => (sz)self > sz::max - rhs ? (CharIndex)sz::max : (CharIndex)((sz)self + rhs);
<* Saturating integer subtraction (Rust: `CharIndex::saturating_sub`). *>
fn CharIndex CharIndex.saturating_sub(self, sz rhs) => (sz)self > rhs ? (CharIndex)((sz)self - rhs) : (CharIndex)0;
<* Add a plain count (Rust: `impl Add<usize> for CharIndex`). *>
fn CharIndex CharIndex.add_usize(self, sz rhs) @operator(+) => (CharIndex)((sz)self + rhs);
<* Subtract a plain count (Rust: `impl Sub<usize> for CharIndex`). *>
fn CharIndex CharIndex.sub_usize(self, sz rhs) @operator(-) => (CharIndex)((sz)self - rhs);

<* A range of `ByteIndex`, i.e. a byte range `start..end` into a string (Rust: `ByteRange = Range<ByteIndex>`). *>
struct ByteRange
{
	ByteIndex start;
	ByteIndex end;
}

<* A range of `CharIndex`, i.e. a character range `start..end` into a string (Rust: `CharRange = Range<CharIndex>`). *>
struct CharRange
{
	CharIndex start;
	CharIndex end;
}

<* Equality (Rust: `==`). *>
fn bool ByteRange.eq(self, ByteRange o) @operator(==) => self.start == o.start && self.end == o.end;
<* Equality (Rust: `==`). *>
fn bool CharRange.eq(self, CharRange o) @operator(==) => self.start == o.start && self.end == o.end;
<* Number of bytes in the range. *>
fn sz ByteRange.len(self) => (sz)self.end - (sz)self.start;
<* Number of characters in the range. *>
fn sz CharRange.len(self) => (sz)self.end - (sz)self.start;
<* The `start..end` byte range as plain integers `{ start, end }` (Rust: `ByteRangeExt::as_usize`). *>
fn sz[2] ByteRange.as_usize(self) => { (sz)self.start, (sz)self.end };
<*
 Slice the given string by this byte range (Rust: `ByteRangeExt::slice`).
 @require (sz)self.start <= (sz)self.end && (sz)self.end <= text.len
*>
fn String ByteRange.slice(self, String text) => text[(sz)self.start:(sz)self.end - (sz)self.start];

<* Constructors of `ByteIndex` (Rust: `ByteIndex::...`). *>
module epaint::byte_index;
import epaint;
<* The zero offset, i.e. the very start of the text (Rust: `ByteIndex::ZERO`). *>
const ByteIndex ZERO = 0;

<* Constructors of `CharIndex` (Rust: `CharIndex::...`). *>
module epaint::char_index;
import epaint;
<* The zero offset, i.e. the very start of the text (Rust: `CharIndex::ZERO`). *>
const CharIndex ZERO = 0;

<* Constructors of `ByteRange` (Rust: `ByteRangeExt::...`). *>
module epaint::byte_range;
import epaint;
<* The full byte range covering `text`, i.e. `0..text.len` (Rust: `ByteRangeExt::full`). *>
fn ByteRange full(String text) => { 0, (ByteIndex)text.len };

<* Constructors of `CharRange` (Rust: `CharRangeExt::...`). *>
module epaint::char_range;
import epaint;
<* The full character range covering `text`, i.e. `0..char_count(text)` (Rust: `CharRangeExt::full`). *>
fn CharRange full(String text) => { 0, (CharIndex)epaint::char_count(text) };
