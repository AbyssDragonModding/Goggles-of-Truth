<*
 epaint::text::cursor: different types of text cursors, i.e. ways to point into a `Galley`
 (Rust: `epaint/src/text/cursor.rs`).
*>
module epaint;
import std::collections::list;

<* Character cursor. The default (zero-initialized) cursor is at the start. *>
struct CCursor
{
	<* Character offset (NOT byte offset!). *>
	CharIndex index;
	<*
	 If this cursor sits right at the border of a wrapped row break (NOT paragraph break),
	 do we prefer the next row? Almost always what you want, except when explicitly
	 clicking the end of a row or pressing the end key.
	*>
	bool prefer_next_row;
}

<* Two cursors are equal if they refer to the same character boundary, even if one prefers the next row (Rust: `==`). *>
fn bool CCursor.eq(self, CCursor other) @operator(==) => self.index == other.index;
<* Move forward `rhs` characters, saturating (Rust: `impl Add<usize> for CCursor`). *>
fn CCursor CCursor.add_usize(self, sz rhs) @operator(+) => { self.index.saturating_add(rhs), self.prefer_next_row };
<* Move forward by a relative character offset (Rust: `impl Add<CharIndex> for CCursor`). *>
fn CCursor CCursor.add_index(self, CharIndex rhs) @operator(+) => { self.index + rhs, self.prefer_next_row };
<* Move back `rhs` characters, saturating at zero (Rust: `impl Sub<usize> for CCursor`). *>
fn CCursor CCursor.sub_usize(self, sz rhs) @operator(-) => { self.index.saturating_sub(rhs), self.prefer_next_row };
<* Move back by a relative character offset (Rust: `impl Sub<CharIndex> for CCursor`). *>
fn CCursor CCursor.sub_index(self, CharIndex rhs) @operator(-) => { self.index - rhs, self.prefer_next_row };

<*
 Row/column cursor. This refers to rows and columns in layout terms: text wrapping creates multiple rows.
*>
struct LayoutCursor
{
	<*
	 0 is first row, and so on.
	 Note that a single paragraph can span multiple rows.
	 (a paragraph is text separated by `\n`).
	*>
	sz row;
	<*
	 Character based (NOT bytes).
	 It is fine if this points to something beyond the end of the current row.
	 When moving up/down it may again be within the next row.
	*>
	CharIndex column;
}

<* Equality (Rust: `==`). *>
fn bool LayoutCursor.eq(self, LayoutCursor other) @operator(==) => self.row == other.row && self.column == other.column;

<* A selection range (primary is where the caret is, secondary is the other end). From egui's `text_selection`. *>
struct CCursorRange
{
	CCursor primary;
	CCursor secondary;
}

<* True if nothing is selected. *>
fn bool CCursorRange.is_empty(self) => self.primary.index == self.secondary.index;
<* The end that comes first in the text. *>
fn CCursor CCursorRange.min(self) => self.primary.index <= self.secondary.index ? self.primary : self.secondary;
<* The end that comes last in the text. *>
fn CCursor CCursorRange.max(self) => self.primary.index >= self.secondary.index ? self.primary : self.secondary;

<* Constructors of `CCursor` (Rust: `CCursor::...`). *>
module epaint::ccursor;
import epaint;

<*
 A cursor at the given character offset (Rust: `CCursor::new`).

 NOTE: `index` is a character offset (i.e. counting codepoints), NOT a byte offset!
 For instance, the cursor after "ö" is at `ccursor::new(1)`, even though `"ö".len == 2`.

 To put the cursor after the last character of a string, use `ccursor::end_of_str`.
*>
fn CCursor new(sz index) => { (CharIndex)index, false };

<* A cursor placed after the last character of `text`, i.e. at `char_count(text)` (Rust: `CCursor::end_of_str`). *>
fn CCursor end_of_str(String text) => new(epaint::char_count(text));

<* Constructors of `CCursorRange` (egui's `CCursorRange::...`). *>
module epaint::ccursor_range;
import epaint;

<* An empty selection at `c` (egui: `CCursorRange::one`). *>
fn CCursorRange one(CCursor c) => { c, c };
<* A selection from `min` to `max`, caret at `max` (egui: `CCursorRange::two`). *>
fn CCursorRange two(CCursor min, CCursor max) => { max, min };
