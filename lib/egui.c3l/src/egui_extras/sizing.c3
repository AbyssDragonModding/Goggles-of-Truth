<*
 Size hints of strip cells and table columns (egui_extras/src/sizing.rs).

   Sizing s;
   s.add(size::remainder().at_least(20));
   s.add(size::exact(10));
   float[] lengths = s.to_lengths(50, 0);   // { 40, 10 }
*>
module egui_extras;
import emath, std::math @norecurse, std::collections::list;

<* Which variant a `Size` is. Rust: the variants of `egui_extras::Size`. *>
enum SizeKind : char
{
	<* Absolute size in points, with a given range of allowed sizes to resize within. Rust: `Size::Absolute { initial, range }`. *>
	ABSOLUTE,
	<* Relative size relative to all available space. Rust: `Size::Relative { fraction, range }`. *>
	RELATIVE,
	<* Multiple remainders each get the same space. Rust: `Size::Remainder { range }`. *>
	REMAINDER,
}

<*
 Size hint for a table column or a strip cell. Rust: `egui_extras::Size` (an enum with data;
 here `kind` says which variant it is). Construct it with `size::exact`, `size::initial`,
 `size::relative` or `size::remainder`.
*>
struct Size
{
	SizeKind kind;  // the variant
	float initial;  // ABSOLUTE: size in points
	float fraction; // RELATIVE: fraction of the available space, 0..=1
	Rangef range_;  // allowed range of sizes (all variants); see `range()`
}

<* Won't shrink below this size (in points). Rust: `Size::at_least`. *>
fn Size Size.at_least(self, float minimum) { self.range_.min = minimum; return self; }
<* Won't grow above this size (in points). Rust: `Size::at_most`. *>
fn Size Size.at_most(self, float maximum) { self.range_.max = maximum; return self; }
<* Replace the allowed range. Rust: `Size::with_range`. *>
fn Size Size.with_range(self, Rangef range) { self.range_ = range; return self; }
<* Allowed range of movement (in points), if in a resizable `Table`. Rust: `Size::range`. *>
fn Rangef Size.range(self) => self.range_;
<* The allowed range, to modify it in place. Rust: `Size::range_mut`. *>
fn Rangef* Size.range_mut(&self) => &self.range_;
<* Rust: `Size::is_absolute`. *>
fn bool Size.is_absolute(&self) => self.kind == ABSOLUTE;
<* Rust: `Size::is_relative`. *>
fn bool Size.is_relative(&self) => self.kind == RELATIVE;
<* Rust: `Size::is_remainder`. *>
fn bool Size.is_remainder(&self) => self.kind == REMAINDER;

<* A list of `Size`s, turned into lengths by `to_lengths`. Rust: `egui_extras::sizing::Sizing`. *>
struct Sizing
{
	List{Size} sizes;  // in order (an unset list uses the temp allocator)
}

<* Append a size. Rust: `Sizing::add`. *>
fn void Sizing.add(&self, Size size) => self.sizes.push(size);

<* Is the fraction of every relative size in `[0, 1]`? *>
fn bool Sizing.relative_fractions_valid(&self)
{
	foreach (size : self.sizes)
	{
		if (size.kind == RELATIVE && !(0.0f <= size.fraction && size.fraction <= 1.0f)) return false;
	}
	return true;
}

<*
 The length of each size when `length` points are shared, with `spacing` between neighbours.
 Rust: `Sizing::to_lengths`.

 @param length : "The total length available."
 @param spacing : "The gap between two neighbouring cells."
 @param allocator : "Allocator of the returned slice."
 @require self.sizes.len() == 0 || length == length : "length must not be NaN"
 @require self.relative_fractions_valid() : "fraction should be in the range [0, 1]"
*>
fn float[] Sizing.to_lengths(&self, float length, float spacing, Allocator allocator = tmem)
{
	sz n = self.sizes.len();
	if (n == 0) return {};

	int num_remainders = 0;
	float sum_non_remainder = 0.0f;
	foreach (size : self.sizes)
	{
		switch (size.kind)
		{
			case ABSOLUTE:
				sum_non_remainder += size.initial;
			case RELATIVE:
				sum_non_remainder += size.range_.clamp(length * size.fraction);
			case REMAINDER:
				num_remainders++;
		}
	}
	sum_non_remainder += spacing * (float)(n - 1);

	float avg_remainder_length = 0.0f;
	if (num_remainders > 0)
	{
		float remainder_length = length - sum_non_remainder;
		float avg = math::floor(math::max(0.0f, remainder_length / (float)num_remainders));
		foreach (size : self.sizes)
		{
			if (size.kind == REMAINDER && avg < size.range_.min)
			{
				remainder_length -= size.range_.min;
				num_remainders--;
			}
		}
		avg_remainder_length = num_remainders > 0 ? math::max(0.0f, remainder_length / (float)num_remainders) : 0.0f;
	}

	float[] lengths = alloc::new_array(allocator, float, n);
	foreach (i, size : self.sizes)
	{
		switch (size.kind)
		{
			case ABSOLUTE: lengths[i] = size.initial;
			case RELATIVE: lengths[i] = size.range_.clamp(length * size.fraction);
			case REMAINDER: lengths[i] = size.range_.clamp(avg_remainder_length);
		}
	}
	return lengths;
}

<* Constructors of `Size` (Rust: `Size::...`). *>
module egui_extras::size;
import egui_extras, emath;

<* Exactly this big, with no room for resize. Rust: `Size::exact`. *>
fn Size exact(float points) => { .kind = ABSOLUTE, .initial = points, .range_ = { points, points } };
<* Initially this big, but can resize. Rust: `Size::initial`. *>
fn Size initial(float points) => { .kind = ABSOLUTE, .initial = points, .range_ = { 0.0f, float::inf } };
<*
 Relative size relative to all available space. Rust: `Size::relative`.

 @require 0.0f <= fraction && fraction <= 1.0f : "fraction should be in the range [0, 1]"
*>
fn Size relative(float fraction) => { .kind = RELATIVE, .fraction = fraction, .range_ = { 0.0f, float::inf } };
<* Multiple remainders each get the same space. Rust: `Size::remainder`. *>
fn Size remainder() => { .kind = REMAINDER, .range_ = { 0.0f, float::inf } };

<* Constructors of `Sizing` (Rust: `Sizing::...`). *>
module egui_extras::sizing;
import egui_extras, std::math @norecurse;

<*
 A sizing with these sizes (copied into a list of `allocator`). Rust: `Sizing::from(Vec<Size>)`.
*>
fn Sizing from(Size[] sizes, Allocator allocator = tmem)
{
	Sizing s;
	s.sizes.init(allocator, math::max(sizes.len, (sz)1));
	foreach (size : sizes) s.sizes.push(size);
	return s;
}
