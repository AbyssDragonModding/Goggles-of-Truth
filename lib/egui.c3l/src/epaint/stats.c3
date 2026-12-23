<* Collect statistics about what is being painted (Rust: `epaint::stats`): `AllocInfo`, `PaintStats`. *>
module epaint;
import std::collections::list, std::core::string;

<*
 Size of the elements in a list/array (Rust: private `ElementSize`; public here as `AllocInfo` is built in other modules).
*>
enum ElementSize : char
{
	UNKNOWN,       // the default
	HOMOGENEOUS,   // all elements have `element_bytes` bytes
	HETEROGENOUS,  // mixed element sizes
}

<*
 Aggregate information about a bunch of allocations (Rust: `AllocInfo`; its fields are private).
 Combine with `+` / `+=` (Rust: `Add`, `AddAssign`, `Sum`).
*>
struct AllocInfo
{
	ElementSize element_size;
	sz element_bytes;    // for HOMOGENEOUS
	sz num_allocs_;
	sz num_elements_;
	sz num_bytes_;
}

<* Combine two allocation infos (Rust: `Add`). *>
fn AllocInfo AllocInfo.add(self, AllocInfo rhs) @operator(+)
{
	AllocInfo out = {
		.num_allocs_ = self.num_allocs_ + rhs.num_allocs_,
		.num_elements_ = self.num_elements_ + rhs.num_elements_,
		.num_bytes_ = self.num_bytes_ + rhs.num_bytes_,
	};
	if (self.element_size == HETEROGENOUS || rhs.element_size == HETEROGENOUS)
	{
		out.element_size = HETEROGENOUS;
	}
	else if (self.element_size == UNKNOWN)
	{
		out.element_size = rhs.element_size;
		out.element_bytes = rhs.element_bytes;
	}
	else if (rhs.element_size == UNKNOWN || self.element_bytes == rhs.element_bytes)
	{
		out.element_size = self.element_size;
		out.element_bytes = self.element_bytes;
	}
	else
	{
		out.element_size = HETEROGENOUS;
	}
	return out;
}

<* Add `rhs` into this (Rust: `AddAssign`). *>
fn void AllocInfo.add_assign(&self, AllocInfo rhs) @operator(+=) => *self = self.add(rhs);

<* Equality (Rust: `PartialEq`). *>
fn bool AllocInfo.eq(self, AllocInfo o)
	=> self.element_size == o.element_size && (self.element_size != HOMOGENEOUS || self.element_bytes == o.element_bytes)
	&& self.num_allocs_ == o.num_allocs_ && self.num_elements_ == o.num_elements_ && self.num_bytes_ == o.num_bytes_;

<*
 Number of elements; panics for heterogenous element sizes (Rust: `AllocInfo::num_elements`).
 @require self.element_size != HETEROGENOUS : "Heterogenous element size"
*>
fn sz AllocInfo.num_elements(&self) => self.num_elements_;
<* Number of allocations (Rust: `AllocInfo::num_allocs`). *>
fn sz AllocInfo.num_allocs(&self) => self.num_allocs_;
<* Number of bytes (Rust: `AllocInfo::num_bytes`). *>
fn sz AllocInfo.num_bytes(&self) => self.num_bytes_;
<* The size as "x.xx MB", allocated with `allocator` (Rust: `AllocInfo::megabytes`). *>
fn String AllocInfo.megabytes(&self, Allocator allocator) => megabytes(allocator, self.num_bytes_);

<* A one-line summary for the stats UI, allocated with `allocator` (Rust: `AllocInfo::format`). *>
fn String AllocInfo.format(&self, Allocator allocator, String what)
{
	@pool()
	{
		if (self.num_allocs_ == 0) return string::format(allocator, "%6d %-16s", 0, what);
		if (self.num_allocs_ == 1)
		{
			return string::format(allocator, "%6d %-16s  %s       1 allocation", self.num_elements_, what, self.megabytes(tmem));
		}
		if (self.element_size == HETEROGENOUS)
		{
			return string::format(allocator, "%6s %-16s  %s     %3d allocations", "", what, self.megabytes(tmem), self.num_allocs_);
		}
		return string::format(allocator, "%6d %-16s  %s     %3d allocations", self.num_elements(), what, self.megabytes(tmem), self.num_allocs_);
	};
}

fn String megabytes(Allocator allocator, sz size) @private => string::format(allocator, "%.2f MB", (double)size / 1e6);

<* Constructors of `AllocInfo` (Rust: `AllocInfo::...`). *>
module epaint::alloc_info;
import epaint, std::collections::list;

<* Info about one allocation: a slice or a `List` (Rust: `AllocInfo::from_slice`). *>
macro AllocInfo from_slice(slice)
{
	$if $defined(slice.array_view()):
		var s = slice.array_view();
	$else
		var s = slice;
	$endif
	return {
		.element_size = HOMOGENEOUS,
		.element_bytes = @sizeof(s[0]),
		.num_allocs_ = 1,
		.num_elements_ = s.len,
		.num_bytes_ = s.len * @sizeof(s[0]),
	};
}

<* The index and vertex buffers of a mesh (Rust: `AllocInfo::from_mesh`). *>
fn AllocInfo from_mesh(Mesh* mesh) => from_slice(mesh.indices) + from_slice(mesh.vertices);

<* The text, rows, row meshes and glyphs of a galley (Rust: `AllocInfo::from_galley`). *>
fn AllocInfo from_galley(Galley* galley)
{
	AllocInfo info = from_slice(galley.text()) + from_slice(galley.rows);
	foreach (&row : galley.rows) info += from_mesh(&row.visuals.mesh) + from_slice(row.glyphs);
	return info;
}

// ----------------------------------------------------------------------------

module epaint;
import std::collections::list, std::core::string;

<* Collected allocation statistics for shapes and meshes (Rust: `PaintStats`). *>
struct PaintStats
{
	AllocInfo shapes;
	AllocInfo shape_text;
	AllocInfo shape_path;
	AllocInfo shape_band;
	AllocInfo shape_mesh;
	AllocInfo shape_vec;
	sz num_callbacks;
	AllocInfo text_shape_vertices;
	AllocInfo text_shape_indices;
	<*
	 Number of separate clip rectangles.
	*>
	AllocInfo clipped_primitives;
	AllocInfo vertices;
	AllocInfo indices;
}

<* Account for one shape, recursing into `VEC`. *>
fn void PaintStats.add(&self, Shape* shape)
{
	switch (shape.kind)
	{
		case VEC:
			self.shapes += alloc_info::from_slice(shape.vec);
			self.shape_vec += alloc_info::from_slice(shape.vec);
			foreach (&s : shape.vec) self.add(s);
		case PATH:
			self.shape_path += alloc_info::from_slice(shape.path.points);
		case BAND:
			self.shape_band += alloc_info::from_slice(shape.band.points);
		case TEXT:
			self.shape_text += alloc_info::from_galley(shape.text.galley);
			foreach (&row : shape.text.galley.rows)
			{
				self.text_shape_indices += alloc_info::from_slice(row.visuals.mesh.indices);
				self.text_shape_vertices += alloc_info::from_slice(row.visuals.mesh.vertices);
			}
		case MESH:
			self.shape_mesh += alloc_info::from_mesh(&shape.mesh);
		case CALLBACK:
			self.num_callbacks++;
		default:
			// NOOP, CIRCLE, ELLIPSE, LINE_SEGMENT, RECT, QUADRATIC_BEZIER, CUBIC_BEZIER, CLEAR: no allocations
	}
}

<* Add the clipped primitives and their mesh buffers (Rust: `PaintStats::with_clipped_primitives`). *>
fn PaintStats PaintStats.with_clipped_primitives(self, ClippedPrimitive[] clipped_primitives)
{
	self.clipped_primitives += alloc_info::from_slice(clipped_primitives);
	foreach (&p : clipped_primitives)
	{
		if (p.primitive.kind != MESH) continue;
		self.vertices += alloc_info::from_slice(p.primitive.mesh.vertices);
		self.indices += alloc_info::from_slice(p.primitive.mesh.indices);
	}
	return self;
}

<* Constructors of `PaintStats` (Rust: `PaintStats::...`). *>
module epaint::paint_stats;
import epaint;

<* Statistics of a list of clipped shapes (Rust: `PaintStats::from_shapes`). *>
fn PaintStats from_shapes(ClippedShape[] shapes)
{
	PaintStats stats;
	stats.shape_path.element_size = HETEROGENOUS; // nicer display later
	stats.shape_band.element_size = HETEROGENOUS;
	stats.shape_vec.element_size = HETEROGENOUS;
	stats.shapes = alloc_info::from_slice(shapes);
	foreach (&cs : shapes) stats.add(&cs.shape);
	return stats;
}
