<*
 Implemented for all builtin numeric types: Rust's `emath::Numeric` trait as generic macros:
 `numeric::integral(int)`, `numeric::min(float)`, `numeric::max(char)`, `numeric::to_f64(x)`, `numeric::from_f64(int, 2.7)`.
*>
module emath::numeric;
import std::core::types;

<* Is `$Type` an integer type? (Rust: `Numeric::INTEGRAL`). *>
macro bool integral($Type) @const => types::is_int($Type);
<* Smallest finite value of `$Type`; for floats the most negative one (Rust: `Numeric::MIN`). *>
macro min($Type) @const
{
	$if types::is_float($Type):
		return -$Type::max;
	$else
		return $Type::min;
	$endif
}
<* Largest finite value of `$Type` (Rust: `Numeric::MAX`). *>
macro max($Type) @const => $Type::max;
<* Convert any number to a double (Rust: `Numeric::to_f64`). *>
macro double to_f64(x) => (double)x;
<* Convert a double to `$Type`, truncating for integers (Rust: `Numeric::from_f64`). *>
macro from_f64($Type, double num) => ($Type)num;

<*
 Total order on floating point types.
 Can be used for sorting, min/max computation, and other collection algorithms.

 Wraps a floating-point value to add total order and hash, for use as a sort or hash-map key
 (Rust: `emath::OrderedFloat<T>`, `T` = f32 or f64), as the generic module `emath::ordered_float {Type}`.
 All NaNs are considered equal to each other (and greater than every number); -0.0 equals 0.0.
 Make one with `ordered_float::new{float}(x)` or `x.ord()`.
*>
module emath::ordered_float <Type>;
import std::math @norecurse, std::io;

<*
 Wraps a floating-point value to add total order and hash (Rust: `OrderedFloat<T>`).

 All NaNs are considered equal to each other.
 The sign of zero is ignored.
*>
struct OrderedFloat
{
	<* The wrapped float (Rust: the tuple field `.0`). *>
	Type value;
}

<* Wrap `value` (Rust: `OrderedFloat(value)` / `From<T>`). *>
fn OrderedFloat new(Type value) => { value };
<* The wrapped float (Rust: `OrderedFloat::into_inner`). *>
fn Type OrderedFloat.into_inner(self) => self.value;
<* Total-order equality: NaN equals NaN (Rust: `PartialEq`). *>
fn bool OrderedFloat.equals(self, OrderedFloat other) @operator(==)
{
	if (math::is_nan(self.value)) return math::is_nan(other.value);
	return self.value == other.value;
}
<* Total-order less-than: NaN sorts after every number (Rust: `Ord`). *>
fn bool OrderedFloat.less(self, OrderedFloat other) @operator(<) => self.compare_to(other) < 0;
<* -1, 0 or 1 in the total order (Rust: `Ord::cmp`). *>
fn int OrderedFloat.compare_to(self, OrderedFloat other)
{
	bool a_nan = math::is_nan(self.value);
	bool b_nan = math::is_nan(other.value);
	if (a_nan || b_nan) return (int)a_nan - (int)b_nan;
	if (self.value < other.value) return -1;
	if (self.value > other.value) return 1;
	return 0;
}
<* Hash consistent with `==`: all NaNs and both zeros hash alike (Rust: `Hash`). *>
fn uint OrderedFloat.hash(self)
{
	Type v = math::is_nan(self.value) ? (Type)float::nan : self.value + (Type)0;
	$if Type::size == 4:
		return bitcast(v, uint).hash();
	$else
		return bitcast(v, ulong).hash();
	$endif
}
<* Prints the wrapped float (Rust: `Debug`). *>
fn sz? OrderedFloat.to_format(&self, Formatter* f) @dynamic => f.printf("%s", self.value);

<* Rust's `emath::Float` trait: `x.ord()` on float and double. *>
module emath;

<*
 Provide total order, useful as key in sorted contexts: wrap in an `OrderedFloat{float}` for sorting or
 hashing (Rust: `Float::ord`).
*>
fn OrderedFloat{float} float.ord(self) => ordered_float::new{float}(self);
<*
 Provide total order, useful as key in sorted contexts: wrap in an `OrderedFloat{double}` for sorting or
 hashing (Rust: `Float::ord`).
*>
fn OrderedFloat{double} double.ord(self) => ordered_float::new{double}(self);

<*
 Rust's marker trait `emath::One` ("helper trait to implement `lerp` and `remap`": `const ONE: Self`, implemented for
 f32 and f64), as compile-time macros. C3 has no trait bounds on macro arguments, so a bound `T: One` is the contract
 `@require one::implemented($Type)` and `T::ONE` is `one::of($Type)`:

   macro twice_midpoint(a, b) @require one::implemented($Typeof(a)) => (a + b) / (one::of($Typeof(a)) + one::of($Typeof(a)));
*>
module emath::one;

<* Does `$Type` implement Rust's `One`? True for `float` and `double` (Rust: f32 and f64). *>
macro bool implemented($Type) @const => $Type::typeid == float::typeid || $Type::typeid == double::typeid;

<*
 The value one of `$Type` (Rust: `One::ONE`).
 @require implemented($Type) : "Rust implements `One` for f32 and f64 only"
*>
macro of($Type) @const => ($Type)1;

<*
 Rust's marker trait `emath::Real` ("helper trait to implement `lerp` and `remap`": `Copy + PartialEq + PartialOrd +
 One` and the four arithmetic operators, implemented for f32 and f64), as a compile-time check. A bound `T: Real` is
 the contract `@require real::implemented($Type)` (or `real::@is_real(x)` for a value); the operators it asks for are
 C3's builtin ones.
*>
module emath::real;
import emath::one;

<* Does `$Type` implement Rust's `Real`? True for `float` and `double` (Rust: f32 and f64). *>
macro bool implemented($Type) @const => one::implemented($Type);

<* Does the type of `#x` implement Rust's `Real`? *>
macro bool @is_real(#x) @const => implemented($Typeof(#x));
