<* Triangle meshes (Rust: `epaint/src/mesh.rs`): `Vertex`, `Mesh`, `Mesh16`. *>
module epaint;
import emath, ecolor, std::collections::list;

<*
 The 2D vertex type (Rust: `Vertex`).

 Should be friendly to send to the GPU as is: 20 bytes.
*>
struct Vertex
{
	<*
	 Logical pixel coordinates (points).
	 (0, 0) is the top left corner of the screen.
	*>
	Pos2 pos;
	<*
	 Normalized texture coordinates.
	 (0, 0) is the top left corner of the texture.
	 (1, 1) is the bottom right corner of the texture.
	*>
	Pos2 uv;
	<*
	 sRGBA with premultiplied alpha.
	*>
	Color32 color;
}

<* A growable list of vertices. *>
alias VertexList = List{Vertex};
<* A growable list of 32-bit triangle indices. *>
alias IndexList = List{uint};
<*
 A growable list of 16-bit triangle indices.
*>
alias IndexList16 = List{ushort};

<* Constructors of `Vertex` (Rust: `Vertex::...`). *>
module epaint::vertex;
import emath, ecolor;
import epaint;

<* An untextured vertex, using `WHITE_UV` (Rust: `Vertex::untextured`). *>
fn Vertex untextured(Pos2 pos, Color32 color) @inline => { pos, epaint::WHITE_UV, color };

module epaint;
import emath, ecolor, std::collections::list;

<*
 Textured triangles in two dimensions (Rust: `Mesh`).
 Owns its buffers (allocator chosen at construction): release with `free()`.
*>
struct Mesh
{
	<*
	 Draw as triangles (i.e. the length is always a multiple of three).

	 If you only support 16-bit indices you can use `Mesh.split_to_u16`.

	 egui is NOT consistent with what winding order it uses, so turn off backface culling.
	*>
	IndexList indices;
	<*
	 The vertex data indexed by `indices`.
	*>
	VertexList vertices;
	<*
	 The texture to use when drawing these triangles.
	*>
	TextureId texture_id;
}

<* Release the buffers. *>
fn void Mesh.free(&self)
{
	self.indices.free();
	self.vertices.free();
}

<* Restore to the default state, but without freeing memory (Rust: `Mesh::clear`). *>
fn void Mesh.clear(&self)
{
	self.indices.clear();
	self.vertices.clear();
}

<* The amount of memory used by the mesh, its vertices and indices (Rust: `Mesh::bytes_used`). *>
fn sz Mesh.bytes_used(&self) => Mesh::size + self.vertices.len() * Vertex::size + self.indices.len() * uint::size;

<*
 Are all indices within the bounds of the contained vertices? (Rust: `Mesh::is_valid`)
*>
fn bool Mesh.is_valid(&self)
{
	ulong n = (ulong)self.vertices.len();
	if (n > uint::max) return false;
	foreach (i : self.indices) if ((ulong)i >= n) return false;
	return true;
}

<* True if there are no vertices and no indices (Rust: `Mesh::is_empty`). *>
fn bool Mesh.is_empty(&self) => self.indices.len() == 0 && self.vertices.len() == 0;

<* The triangles of this mesh as vertex-index triples, viewing the index buffer (Rust: `Mesh::triangles`). *>
fn uint[3][] Mesh.triangles(&self)
{
	sz n = self.indices.len() / 3;
	if (n == 0) return {};
	return ((uint[3]*)self.indices.entries)[:n];
}

<* Calculate a bounding rectangle of all vertices (Rust: `Mesh::calc_bounds`). *>
fn Rect Mesh.calc_bounds(&self)
{
	Rect bounds = rect::NOTHING;
	foreach (v : self.vertices) bounds.extend_with(v.pos);
	return bounds;
}

<*
 Append all the indices and vertices of `other` and take ownership of it: `other` is left empty
 (Rust: `Mesh::append`, which takes `other` by value). If `self` is empty, the buffers are swapped.
 Panics when the meshes use different textures.
 @require other.is_valid() : "Other mesh is invalid"
 @require self.is_empty() || self.texture_id.eq(other.texture_id) : "Can't merge Mesh using different textures"
*>
fn void Mesh.append(&self, Mesh* other)
{
	if (self.is_empty())
	{
		Mesh old = *self;
		*self = *other;
		*other = old;
		other.clear();
		return;
	}
	self.append_ref(other);
	other.clear();
}

<*
 Append all the indices and vertices of `other` without taking ownership (Rust: `Mesh::append_ref`).
 Panics when the meshes use different textures (unless `self` is empty: it takes `other`'s texture).
 @require other.is_valid() : "Other mesh is invalid"
 @require self.is_empty() || self.texture_id.eq(other.texture_id) : "Can't merge Mesh using different textures"
*>
fn void Mesh.append_ref(&self, Mesh* other)
{
	if (self.is_empty()) self.texture_id = other.texture_id;
	uint offset = (uint)self.vertices.len();
	self.indices.reserve(other.indices.len());
	foreach (i : other.indices) self.indices.push(offset + i);
	self.vertices.reserve(other.vertices.len());
	foreach (v : other.vertices) self.vertices.push(v);
}

<*
 Add a colored vertex (Rust: `Mesh::colored_vertex`).

 The mesh must not have a texture assigned: Rust debug-asserts that it has the default texture.
*>
fn void Mesh.colored_vertex(&self, Pos2 pos, Color32 color) @inline
{
	self.vertices.push({ pos, WHITE_UV, color });
}

<*
 Add a triangle by vertex indices (Rust: `Mesh::add_triangle`).
*>
fn void Mesh.add_triangle(&self, uint a, uint b, uint c) @inline
{
	self.indices.push(a);
	self.indices.push(b);
	self.indices.push(c);
}

<*
 Make room for this many additional triangles (will reserve 3x as many indices).
 See also `reserve_vertices`.
*>
fn void Mesh.reserve_triangles(&self, sz additional_triangles) @inline
{
	self.indices.reserve(additional_triangles * 3);
}

<*
 Make room for this many additional vertices.
 See also `reserve_triangles`.
*>
fn void Mesh.reserve_vertices(&self, sz additional) @inline
{
	self.vertices.reserve(additional);
}

<* Rectangle with a texture and color (Rust: `Mesh::add_rect_with_uv`). *>
fn void Mesh.add_rect_with_uv(&self, Rect rect, Rect uv, Color32 color)
{
	uint idx = (uint)self.vertices.len();
	self.add_triangle(idx + 0, idx + 1, idx + 2);
	self.add_triangle(idx + 2, idx + 1, idx + 3);
	self.vertices.push({ rect.left_top(), uv.left_top(), color });
	self.vertices.push({ rect.right_top(), uv.right_top(), color });
	self.vertices.push({ rect.left_bottom(), uv.left_bottom(), color });
	self.vertices.push({ rect.right_bottom(), uv.right_bottom(), color });
}

<* Uniformly colored rectangle (Rust: `Mesh::add_colored_rect`, which debug-asserts the mesh has the default texture). *>
fn void Mesh.add_colored_rect(&self, Rect rect, Color32 color)
{
	self.add_rect_with_uv(rect, { WHITE_UV, WHITE_UV }, color);
}

<*
 This is for platforms that only support 16-bit index buffers.

 Splits this mesh into many smaller meshes (if needed)
 where the smaller meshes have 16-bit indices.
 Rust consumes the mesh; here `self` is untouched and the result is
 allocated with `allocator`: free each `Mesh16` and the list.

 @require self.is_valid() : "Mesh is invalid"
*>
fn List{Mesh16} Mesh.split_to_u16(&self, Allocator allocator)
{
	const uint MAX_SIZE = ushort::max;
	List{Mesh16} output;
	output.init(allocator);

	if (self.vertices.len() <= (sz)MAX_SIZE)
	{
		// Common-case optimization:
		Mesh16 m = mesh16::with_texture(allocator, self.texture_id);
		m.indices.reserve(self.indices.len());
		foreach (i : self.indices) m.indices.push((ushort)i);
		m.vertices.reserve(self.vertices.len());
		foreach (v : self.vertices) m.vertices.push(v);
		output.push(m);
		return output;
	}

	sz index_cursor = 0;
	sz n = self.indices.len();
	while (index_cursor < n)
	{
		sz span_start = index_cursor;
		uint min_vindex = self.indices[index_cursor];
		uint max_vindex = self.indices[index_cursor];
		while (index_cursor < n)
		{
			uint new_min = min_vindex;
			uint new_max = max_vindex;
			for (sz i = 0; i < 3; i++)
			{
				uint idx = self.indices[index_cursor + i];
				if (idx < new_min) new_min = idx;
				if (idx > new_max) new_max = idx;
			}
			uint new_span_size = new_max - new_min + 1; // plus one: inclusive range
			if (new_span_size > MAX_SIZE) break;
			// Triangle fits
			min_vindex = new_min;
			max_vindex = new_max;
			index_cursor += 3;
		}
		assert(index_cursor > span_start, "One triangle spanned more than %d vertices", MAX_SIZE);

		Mesh16 m = mesh16::with_texture(allocator, self.texture_id);
		m.indices.reserve(index_cursor - span_start);
		for (sz i = span_start; i < index_cursor; i++) m.indices.push((ushort)(self.indices[i] - min_vindex));
		m.vertices.reserve((sz)(max_vindex - min_vindex) + 1);
		for (uint v = min_vindex; v <= max_vindex; v++) m.vertices.push(self.vertices[(sz)v]);
		assert(m.is_valid(), "Mesh is invalid");
		output.push(m);
	}
	return output;
}

<*
 Translate location by this much, in-place (Rust: `Mesh::translate`).
*>
fn void Mesh.translate(&self, Vec2 delta)
{
	foreach (&v : self.vertices) v.pos += delta;
}

<* Transform the mesh in-place with the given transform (Rust: `Mesh::transform`). *>
fn void Mesh.transform(&self, TSTransform transform)
{
	foreach (&v : self.vertices) v.pos = transform.mul_pos(v.pos);
}

<*
 Rotate by some angle about an origin, in-place (Rust: `Mesh::rotate`).

 Origin is a position in screen space.
*>
fn void Mesh.rotate(&self, Rot2 rot, Pos2 origin)
{
	foreach (&v : self.vertices) v.pos = origin + rot.mul_vec2(v.pos - origin);
}

<* Constructors of `Mesh` (Rust: `Mesh::...`). *>
module epaint::mesh;
import epaint, emath, ecolor, std::collections::list;

<* An empty mesh on the font texture, using `allocator` for its buffers (Rust: `Mesh::default`). *>
fn Mesh new(Allocator allocator) => with_texture(allocator, epaint::TEXTURE_DEFAULT);

<* An empty mesh on `texture_id`, using `allocator` for its buffers (Rust: `Mesh::with_texture`). *>
fn Mesh with_texture(Allocator allocator, TextureId texture_id)
{
	Mesh m = { .texture_id = texture_id };
	m.indices.init(allocator);
	m.vertices.init(allocator);
	return m;
}

// ----------------------------------------------------------------------------

module epaint;
import emath, ecolor, std::collections::list;

<*
 A version of `Mesh` that uses 16-bit indices (Rust: `Mesh16`).

 This is produced by `Mesh.split_to_u16` and is meant to be used for legacy render backends.
 Release with `free()`.
*>
struct Mesh16
{
	<*
	 Draw as triangles (i.e. the length is always a multiple of three).

	 egui is NOT consistent with what winding order it uses, so turn off backface culling.
	*>
	IndexList16 indices;
	<*
	 The vertex data indexed by `indices`.
	*>
	VertexList vertices;
	<*
	 The texture to use when drawing these triangles.
	*>
	TextureId texture_id;
}

<* Are all indices within the bounds of the contained vertices? (Rust: `Mesh16::is_valid`) *>
fn bool Mesh16.is_valid(&self)
{
	sz n = self.vertices.len();
	if (n > ushort::max) return false;
	foreach (i : self.indices) if ((sz)i >= n) return false;
	return true;
}

<* Release the buffers. *>
fn void Mesh16.free(&self)
{
	self.indices.free();
	self.vertices.free();
}

<* Constructors of `Mesh16`. *>
module epaint::mesh16;
import epaint, std::collections::list;

<* An empty 16-bit mesh on `texture_id`, using `allocator` for its buffers. *>
fn Mesh16 with_texture(Allocator allocator, TextureId texture_id)
{
	Mesh16 m = { .texture_id = texture_id };
	m.indices.init(allocator);
	m.vertices.init(allocator);
	return m;
}
