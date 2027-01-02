<* The parts of `TextShape` / `adjust_colors` that modify a `Galley` (Rust: `Arc::make_mut(galley)`). *>
module epaint;
import emath, ecolor, std::collections::list;

<*
 A copy of `galley` whose rows and row-mesh vertices may be modified without affecting the original
 (Rust's `Arc::make_mut`, which clones a shared galley). Allocated with `allocator`; glyphs and indices are shared.
*>
fn Galley* galley_make_mut(Allocator allocator, Galley* galley) @private
{
	Galley* g = alloc::new(allocator, Galley);
	*g = *galley;
	g.rows = {};
	g.rows.init(allocator, galley.rows.len());
	foreach (&placed : galley.rows)
	{
		PlacedRow row = *placed;
		row.visuals.mesh.vertices = {};
		row.visuals.mesh.vertices.init(allocator, placed.visuals.mesh.vertices.len());
		foreach (v : placed.visuals.mesh.vertices) row.visuals.mesh.vertices.push(v);
		g.rows.push(row);
	}
	return g;
}

<*
 Transform (move/scale) the text in-place: the position, underline width and the galley geometry.
 The galley is copied first (with `allocator`), since it may be shared (Rust: `Arc::make_mut`).
*>
fn void TextShape.transform(&self, TSTransform transform, Allocator allocator = tmem)
{
	self.pos = transform * self.pos;
	self.underline.width *= transform.scaling;
	if (!self.galley) return;
	Galley* g = galley_make_mut(allocator, self.galley);
	self.galley = g;
	g.rect = g.rect * transform.scaling;
	g.mesh_bounds = g.mesh_bounds * transform.scaling;
	g.intrinsic_size_ = g.intrinsic_size_ * transform.scaling;
	foreach (&row : g.rows)
	{
		row.pos *= transform.scaling;
		row.size *= transform.scaling;
		row.visuals.mesh_bounds = row.visuals.mesh_bounds * transform.scaling;
		foreach (&v : row.visuals.mesh.vertices) v.pos *= transform.scaling;
	}
}

<* Adjust the vertex colors of the text's galley, on a copy (allocated with `allocator`) since the galley may be shared. *>
fn void TextShape.adjust_galley_colors(&self, Allocator allocator, AdjustColorFn adjust_color, void* user)
{
	if (!self.galley || self.galley.is_empty()) return;
	Galley* g = galley_make_mut(allocator, self.galley);
	self.galley = g;
	foreach (&row : g.rows)
	{
		foreach (&v : row.visuals.mesh.vertices) adjust_color(&v.color, user);
	}
}
