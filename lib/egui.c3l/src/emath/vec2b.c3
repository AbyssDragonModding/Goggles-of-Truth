<* Two booleans, one per axis (Rust: `emath::Vec2b`). *>
module emath;

<*
 Two bools, one for each axis (X and Y) (Rust: `Vec2b`). A distinct type over the native `bool[<2>]` vector,
 so `.x` / `.y`, indexing `v[0]`, `!v` (Rust: `Not`), `a & b`, `a | b` and `==` work directly. Rust's `any` is `any_`
 (`any` is a C3 keyword). Build one with `vec2b::new(x, y)`, `vec2b::splat(b)` (Rust: `From<bool>`) or
 `{ x, y }`; constants `vec2b::TRUE` / `vec2b::FALSE`.
*>
typedef Vec2b = bool[<2>];

<* True if x or y is set (Rust: `Vec2b::any`; `any` is a C3 keyword). *>
fn bool Vec2b.any_(self) => self.x || self.y;
<* Are both `x` and `y` true? (Rust: `Vec2b::all`). *>
fn bool Vec2b.all(self) => self.x && self.y;
<* Component-wise and (Rust: `Vec2b::and`). *>
fn Vec2b Vec2b.and(self, Vec2b other) => self & other;
<* Component-wise or (Rust: `Vec2b::or`). *>
fn Vec2b Vec2b.or(self, Vec2b other) => self | other;
<*
 Convert to a float `Vec2` where the components are 1.0 for `true` and 0.0 for `false`
 (Rust: `Vec2b::to_vec2`, `From<Vec2b> for Vec2`).
*>
fn Vec2 Vec2b.to_vec2(self) => { self.x ? 1.0f : 0.0f, self.y ? 1.0f : 0.0f };

<* Associated items of `Vec2b`. *>
module emath::vec2b;
import emath;

<* Both false (Rust: `Vec2b::FALSE`). *>
const Vec2b FALSE = { false, false };
<* Both true (Rust: `Vec2b::TRUE`). *>
const Vec2b TRUE = { true, true };
<* `{ x, y }` (Rust: `Vec2b::new`). *>
fn Vec2b new(bool x, bool y) => { x, y };
<* The same value on both axes (Rust: `From<bool> for Vec2b`). *>
fn Vec2b splat(bool v) => { v, v };
