// The Archipelago item's model, made from the artist's files (models/ArchipelagoItem.fbx and its texture maps) once,
// by scripts/import_archipelago_model.c3, and kept in the repo as one asset file (assets/archipelago_item.bin). A seed
// puts it into a copy of the game's Ocarina of Time model (archipelago/archipelago_item): the asset holds only the
// artist's own work, already in the forms the game reads, so making a seed doesn't decode pictures or meshes.
// Written in C3 for 0.9 (not in the Zig reference).
//
// The mesh: the FBX file's first mesh, its polygons cut into triangles (fans), each corner a vertex of the game's
// layout for the Ocarina's model (VERTEX_STRIDE bytes; corners alike in position, normal and texture place share
// one):
//   0  position: four half floats (x, y, z, 1)
//   8  normal: 10/10/10/2 signed normalized (x, y, z, w = 1)
//   12 tangent: 10/10/10/2 signed normalized (x, y, z, and w: +1 or -1, the side the bitangent is on)
//   16 texture place: two u16 normalized (u, and 1 - v: the game's pictures start at the top)
//   20 bone indices: four bytes, all 0 (the Ocarina's one bone)
// Coordinates: the mesh's own, as Blender has them (Z up), with the logo drawn flat in the XY plane facing +Z. In the
// game (Y up) that is the item standing upright facing the camera, which keeps x and y and makes the face point at
// +Z; the asset centres it on x and z and stands it on y = 0. Tangents are each triangle's texture directions summed
// at its corners, then made square to the normal.
//
// The textures: TEXTURE_MAPS, each the size, mip count and channels of the Ocarina's own texture it replaces (a seed
// checks they still match), resampled from the artist's 2048x2048 maps (formats/texture_encode: averaging the texels
// under each one), every mip level half the one before, and encoded the way the game's block-linear layout wants them (bntx): the albedo as
// BC1 sRGB, the grey maps as BC4 (the game's own format for them), the normal map as BC5 (its X and Y; the game's
// shader rebuilds Z, as from its own normal maps, which keep X and Y in red and alpha).
//
// The asset file (little-endian): ASSET_MAGIC, the version, the vertex and index counts, the bounding box (centre and
// half size) and sphere (centre and radius), the texture count, then for each texture its map name (4 bytes, zero
// padded), format, width, height, mip count, channel sources (4 bytes) and each level's size; then the vertices, the
// indices (u16, padded to 4 bytes) and each texture's levels in turn.
//
// Memory: everything is allocated with the caller's allocator, meant to be an arena (nothing freed piece by piece).
// Only in builds with the GOGGLES_ARCHIPELAGO feature, as everything Archipelago.
module goggles::archipelago::item_model @feat(GOGGLES_ARCHIPELAGO);
import goggles::formats::fbx, goggles::formats::png, goggles::formats::texture_encode;
import goggles::formats::bntx, goggles::formats::bfres, goggles::core::bytes;
import std::collections::list, std::collections::map, std::math;

<* The artist's model gives no mesh, or one this importer can't use. *>
excuse NO_USABLE_MESH;
<* Not an asset file of this version, or one cut short. *>
excuse BROKEN_ASSET;

const String ASSET_MAGIC @local = "GOTAPITM";
const uint ASSET_VERSION @local = 1;
const usz VERTEX_STRIDE = 24;
const usz POSITION_OFFSET @local = 0;
const usz NORMAL_OFFSET @local = 8;
const usz TANGENT_OFFSET @local = 12;
const usz TEXTURE_PLACE_OFFSET @local = 16;
<* The u16 indices can't name more vertices than this. *>
const usz MAX_VERTICES @local = 65535;

<* How a map is encoded (formats/texture_encode). *>
alias MapKind = texture_encode::MapKind;

<*
 One texture of the item: the map name its game texture ends in (Mt_Item_Ocarina_Time_<name>), the artist's file,
 how it is encoded, and the game texture's size, mip count and channel sources (which output channel reads which
 stored one: 0 zero, 1 one, 2..5 the stored R, G, B, A).
*>
struct TextureMap
{
	String name;
	String artist_file;
	MapKind kind;
	uint format;
	uint side;
	uint mip_count;
	char[4] channel_sources;
}

<* BNTX format words this file writes: BC4 and BC5 with plain (not sRGB) values. *>
const uint FORMAT_BC4_UNORM = texture_encode::FORMAT_BC4_UNORM;
const uint FORMAT_BC5_UNORM = texture_encode::FORMAT_BC5_UNORM;

<*
 The Ocarina of Time's five textures, and which of the artist's maps replaces each. "Normal.png" is the DirectX-style
 normal map (green pointing down the picture), which matches the tangents above: their bitangent follows the
 picture's rows downward. The game's normal map keeps Y in alpha; BC5 keeps it in green, so its channel sources
 change to match.
*>
const TextureMap[*] TEXTURE_MAPS = {
	{ "Alb", "ArchipelagoItem_Base_color.png", ALBEDO, bntx::FORMAT_BC1_SRGB, 768, 10, { 2, 3, 4, 5 } },
	{ "Nrm", "ArchipelagoItem_Normal.png", NORMAL, FORMAT_BC5_UNORM, 512, 10, { 2, 3, 0, 1 } },
	{ "Mtl", "ArchipelagoItem_Base_metalness.png", GREY, FORMAT_BC4_UNORM, 512, 10, { 2, 2, 2, 2 } },
	{ "Rgh", "ArchipelagoItem_Specular_roughness.png", GREY, FORMAT_BC4_UNORM, 512, 10, { 2, 2, 2, 2 } },
	{ "AO", "ArchipelagoItem_Mixed_AO.png", GREY, FORMAT_BC4_UNORM, 512, 10, { 2, 2, 2, 2 } },
};

<* One texture of the item, encoded: its map name, format, size, channels and every mip level (block linear). *>
struct ItemTexture
{
	String name;
	uint format;
	uint width;
	uint height;
	char[4] channel_sources;
	char[][] levels;
}

<* The item's model: the mesh in the game's vertex layout, its bounds, and its textures. *>
struct ItemModel
{
	char[] vertices;
	usz vertex_count;
	<* u16 each *>
	char[] indices;
	usz index_count;
	float[3] box_center;
	float[3] box_half_size;
	float[3] sphere_center;
	float sphere_radius;
	ItemTexture[] textures;
}

// ------------------------------------------------------------------------------------------------------------ mesh

<* A corner's vertex before packing (the tangent is summed over its triangles, then finished). *>
struct MeshVertex @local
{
	float[3] position;
	float[3] normal;
	float[2] texture_place;
	float[3] tangent_sum;
	float[3] bitangent_sum;
}

<*
 The first mesh of FBX `document` in the game's vertex layout (see the top of the file), with its bounds; no textures
 yet.

 @return? NO_USABLE_MESH : "no mesh, no normals or texture places, an index out of range, or too many vertices"
*>
fn ItemModel? mesh_from_fbx(Allocator allocator, fbx::Document* document)
{
	fbx::Node* objects = document.node("Objects");
	if (!objects) return NO_USABLE_MESH~;
	fbx::Node* geometry = null;
	foreach (&node : objects.children)
	{
		if (node.name == "Geometry" && node.properties.len >= 3 && node.properties[2].text == "Mesh")
		{
			geometry = node;
			break;
		}
	}
	if (!geometry) return NO_USABLE_MESH~;
	fbx::Node* positions_node = geometry.child("Vertices");
	fbx::Node* corners_node = geometry.child("PolygonVertexIndex");
	fbx::Node* normal_layer = geometry.child("LayerElementNormal");
	fbx::Node* texture_layer = geometry.child("LayerElementUV");
	if (!positions_node || !corners_node || !normal_layer || !texture_layer) return NO_USABLE_MESH~;
	double[] positions = positions_node.numbers();
	long[] corners = corners_node.integers();
	LayerValues normals = layer_values(normal_layer, "Normals", "NormalsIndex", 3)!;
	LayerValues texture_places = layer_values(texture_layer, "UV", "UVIndex", 2)!;
	usz position_count = positions.len / 3;

	List{MeshVertex} vertices;
	vertices.init(allocator);
	List{ushort} indices;
	indices.init(allocator);
	// corners alike share a vertex: a hash of the three things that make a corner, to the first vertex with it (a
	// hash shared by different corners just makes a second vertex)
	HashMap{ulong, usz} vertex_of_corner;
	vertex_of_corner.init(allocator);
	List{usz} polygon_vertices;
	polygon_vertices.init(allocator);
	foreach (usz corner, encoded_position : corners)
	{
		// the last corner of a polygon is stored as -(index) - 1
		bool ends_polygon = encoded_position < 0;
		long position_index = ends_polygon ? -encoded_position - 1 : encoded_position;
		if (position_index >= (long)position_count) return NO_USABLE_MESH~;
		MeshVertex vertex;
		for (usz axis = 0; axis < 3; axis++) vertex.position[axis] = (float)positions[(usz)position_index * 3 + axis];
		double[] normal = normals.at(corner, (usz)position_index)!;
		double[] texture_place = texture_places.at(corner, (usz)position_index)!;
		for (usz axis = 0; axis < 3; axis++) vertex.normal[axis] = (float)normal[axis];
		vertex.normal = normalized(vertex.normal);
		vertex.texture_place = { (float)texture_place[0], 1.0f - (float)texture_place[1] };
		ulong corner_hash = hash_of_corner((usz)position_index, vertex.normal, vertex.texture_place);
		usz vertex_index;
		if (try earlier = vertex_of_corner.get(corner_hash) && same_corner(vertices[(sz)earlier], vertex))
		{
			vertex_index = earlier;
		}
		else
		{
			vertex_index = (usz)vertices.len();
			vertices.push(vertex);
			if (!vertex_of_corner.has_key(corner_hash)) vertex_of_corner.set(corner_hash, vertex_index);
		}
		polygon_vertices.push(vertex_index);
		if (!ends_polygon) continue;
		// a fan from the polygon's first corner
		for (sz fan = 1; fan + 1 < polygon_vertices.len(); fan++)
		{
			indices.push((ushort)polygon_vertices[0]);
			indices.push((ushort)polygon_vertices[fan]);
			indices.push((ushort)polygon_vertices[fan + 1]);
		}
		polygon_vertices.clear();
	}
	if (vertices.len() == 0 || (usz)vertices.len() > MAX_VERTICES || indices.len() == 0) return NO_USABLE_MESH~;

	MeshVertex[] mesh = vertices.array_view();
	stand_upright(mesh);
	add_triangle_tangents(mesh, indices.array_view());
	ItemModel model = { .vertex_count = mesh.len, .index_count = (usz)indices.len() };
	model.vertices = alloc::new_array(allocator, char, (sz)(mesh.len * VERTEX_STRIDE));
	foreach (usz index, &vertex : mesh) pack_vertex(model.vertices[index * VERTEX_STRIDE : VERTEX_STRIDE], vertex);
	model.indices = alloc::new_array(allocator, char, (sz)(indices.len() * 2));
	foreach (usz index, value : indices) bytes::put_u16(model.indices, (sz)index * 2, value);
	set_bounds(&model, mesh);
	return model;
}

<* A layer's values (normals, texture places) and how a corner finds its own. *>
struct LayerValues @local
{
	double[] values;
	<* empty when the values are found directly *>
	long[] value_indices;
	usz width;
	<* one value per corner (ByPolygonVertex), else one per position (ByVertice, ByControlPoint) *>
	bool per_corner;
}

fn LayerValues? layer_values(fbx::Node* layer, String values_name, String indices_name, usz width) @local
{
	fbx::Node* values = layer.child(values_name);
	fbx::Node* mapping = layer.child("MappingInformationType");
	fbx::Node* reference = layer.child("ReferenceInformationType");
	if (!values || !mapping || !reference) return NO_USABLE_MESH~;
	LayerValues layer_values = { .values = values.numbers(), .width = width };
	switch (mapping.text())
	{
		case "ByPolygonVertex": layer_values.per_corner = true;
		case "ByVertice":
		case "ByVertex":
		case "ByControlPoint": layer_values.per_corner = false;
		default: return NO_USABLE_MESH~;
	}
	switch (reference.text())
	{
		case "Direct": break;
		case "IndexToDirect":
			fbx::Node* value_indices = layer.child(indices_name);
			if (!value_indices) return NO_USABLE_MESH~;
			layer_values.value_indices = value_indices.integers();
		default: return NO_USABLE_MESH~;
	}
	return layer_values;
}

<* The value of corner `corner`, whose position is `position_index`. *>
fn double[]? LayerValues.at(&self, usz corner, usz position_index)
{
	usz place = self.per_corner ? corner : position_index;
	if (self.value_indices.len > 0)
	{
		if (place >= self.value_indices.len || self.value_indices[place] < 0) return NO_USABLE_MESH~;
		place = (usz)self.value_indices[place];
	}
	if ((place + 1) * self.width > self.values.len) return NO_USABLE_MESH~;
	return self.values[place * self.width : self.width];
}

fn ulong hash_of_corner(usz position_index, float[3] normal, float[2] texture_place) @local
{
	// FNV-1a over the position's index and the bits of the normal and texture place
	ulong hash = 0xcbf29ce484222325;
	ulong[6] parts = { position_index, bitcast(normal[0], uint), bitcast(normal[1], uint), bitcast(normal[2], uint),
		bitcast(texture_place[0], uint), bitcast(texture_place[1], uint) };
	foreach (part : parts)
	{
		for (usz shift = 0; shift < 64; shift += 8)
		{
			hash ^= (part >> shift) & 0xFF;
			hash *= 0x100000001b3;
		}
	}
	return hash;
}

fn bool same_corner(MeshVertex a, MeshVertex b) @local
{
	return a.position == b.position && a.normal == b.normal && a.texture_place == b.texture_place;
}

<* Centres the mesh on x and z and stands it on y = 0 (the logo already faces +Z: see the top of the file). *>
fn void stand_upright(MeshVertex[] mesh) @local
{
	float[3] lowest = mesh[0].position;
	float[3] highest = mesh[0].position;
	foreach (&vertex : mesh)
	{
		for (usz axis = 0; axis < 3; axis++)
		{
			lowest[axis] = math::min(lowest[axis], vertex.position[axis]);
			highest[axis] = math::max(highest[axis], vertex.position[axis]);
		}
	}
	float[3] shift = { -(lowest[0] + highest[0]) / 2, -lowest[1], -(lowest[2] + highest[2]) / 2 };
	foreach (&vertex : mesh)
	{
		for (usz axis = 0; axis < 3; axis++) vertex.position[axis] += shift[axis];
	}
}

<* Sums each triangle's texture directions (u: tangent, v: bitangent) at its three corners. *>
fn void add_triangle_tangents(MeshVertex[] mesh, ushort[] indices) @local
{
	for (usz first = 0; first + 2 < indices.len; first += 3)
	{
		MeshVertex* a = &mesh[indices[first]];
		MeshVertex* b = &mesh[indices[first + 1]];
		MeshVertex* c = &mesh[indices[first + 2]];
		float[3] edge_ab = minus(b.position, a.position);
		float[3] edge_ac = minus(c.position, a.position);
		float du_ab = b.texture_place[0] - a.texture_place[0];
		float dv_ab = b.texture_place[1] - a.texture_place[1];
		float du_ac = c.texture_place[0] - a.texture_place[0];
		float dv_ac = c.texture_place[1] - a.texture_place[1];
		float determinant = du_ab * dv_ac - du_ac * dv_ab;
		// a triangle without texture area says nothing about directions
		if (math::abs(determinant) < 1e-12f) continue;
		float inverse = 1.0f / determinant;
		float[3] tangent;
		float[3] bitangent;
		for (usz axis = 0; axis < 3; axis++)
		{
			tangent[axis] = (edge_ab[axis] * dv_ac - edge_ac[axis] * dv_ab) * inverse;
			bitangent[axis] = (edge_ac[axis] * du_ab - edge_ab[axis] * du_ac) * inverse;
		}
		foreach (vertex : (MeshVertex*[3]){ a, b, c })
		{
			for (usz axis = 0; axis < 3; axis++)
			{
				vertex.tangent_sum[axis] += tangent[axis];
				vertex.bitangent_sum[axis] += bitangent[axis];
			}
		}
	}
}

<* Writes `vertex` in the game's layout (see the top of the file) into `target`. *>
fn void pack_vertex(char[] target, MeshVertex* vertex) @local
{
	for (usz axis = 0; axis < 3; axis++)
	{
		bytes::put_u16(target, (sz)(POSITION_OFFSET + 2 * axis), bfres::float_to_half(vertex.position[axis]));
	}
	bytes::put_u16(target, (sz)(POSITION_OFFSET + 6), bfres::float_to_half(1.0f));
	bytes::put_u32(target, (sz)NORMAL_OFFSET, packed_10_10_10_2(vertex.normal, 1));
	// the tangent made square to the normal (Gram-Schmidt); any direction square to it when the triangles gave none
	float[3] normal = vertex.normal;
	float[3] tangent = minus(vertex.tangent_sum, scaled(normal, dot(normal, vertex.tangent_sum)));
	if (length(tangent) < 1e-8f) tangent = any_square_to(normal);
	tangent = normalized(tangent);
	int side = dot(cross(normal, tangent), vertex.bitangent_sum) < 0 ? -1 : 1;
	bytes::put_u32(target, (sz)TANGENT_OFFSET, packed_10_10_10_2(tangent, side));
	for (usz axis = 0; axis < 2; axis++)
	{
		float clamped = math::clamp(vertex.texture_place[axis], 0.0f, 1.0f);
		bytes::put_u16(target, (sz)(TEXTURE_PLACE_OFFSET + 2 * axis), (ushort)math::round(clamped * 65535.0f));
	}
	// the bone indices (bytes 20..23) stay 0: the new array is zeroed
}

<* Three -1..1 values and a sign as 10/10/10/2 signed normalized (x in the lowest bits). *>
fn uint packed_10_10_10_2(float[3] values, int w) @local
{
	uint packed = 0;
	for (usz axis = 0; axis < 3; axis++)
	{
		int value = (int)math::round(math::clamp(values[axis], -1.0f, 1.0f) * 511.0f);
		packed |= ((uint)value & 0x3FF) << (10 * axis);
	}
	return packed | ((uint)w & 3) << 30;
}

fn void set_bounds(ItemModel* model, MeshVertex[] mesh) @local
{
	float[3] lowest = mesh[0].position;
	float[3] highest = mesh[0].position;
	foreach (&vertex : mesh)
	{
		for (usz axis = 0; axis < 3; axis++)
		{
			lowest[axis] = math::min(lowest[axis], vertex.position[axis]);
			highest[axis] = math::max(highest[axis], vertex.position[axis]);
		}
	}
	for (usz axis = 0; axis < 3; axis++)
	{
		model.box_center[axis] = (lowest[axis] + highest[axis]) / 2;
		model.box_half_size[axis] = (highest[axis] - lowest[axis]) / 2;
	}
	model.sphere_center = model.box_center;
	float radius = 0;
	foreach (&vertex : mesh) radius = math::max(radius, length(minus(vertex.position, model.box_center)));
	model.sphere_radius = radius;
}

fn float[3] minus(float[3] a, float[3] b) @local => { a[0] - b[0], a[1] - b[1], a[2] - b[2] };
fn float[3] scaled(float[3] a, float factor) @local => { a[0] * factor, a[1] * factor, a[2] * factor };
fn float dot(float[3] a, float[3] b) @local => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
fn float length(float[3] a) @local => math::sqrt(dot(a, a));
fn float[3] cross(float[3] a, float[3] b) @local => { a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };

fn float[3] normalized(float[3] a) @local
{
	float size = length(a);
	if (size < 1e-12f) return { 0, 1, 0 };
	return scaled(a, 1.0f / size);
}

fn float[3] any_square_to(float[3] normal) @local
{
	float[3] axis = math::abs(normal[0]) < 0.9f ? (float[3]){ 1, 0, 0 } : (float[3]){ 0, 1, 0 };
	return cross(normal, axis);
}

// -------------------------------------------------------------------------------------------------------- textures

<*
 The artist's texture map `png_file` as the game texture `map` describes: resampled, every mip level made, encoded and
 laid out block linear.

 @return? png::NOT_PNG, png::UNSUPPORTED_PNG
*>
fn ItemTexture? texture_from_png(Allocator allocator, char[] png_file, TextureMap map)
{
	ItemTexture texture = { .name = map.name, .format = map.format, .width = map.side, .height = map.side, .channel_sources = map.channel_sources };
	texture.levels = texture_encode::levels_from_png(allocator, png_file, map.side, map.mip_count, map.kind)!;
	return texture;
}

// ----------------------------------------------------------------------------------------------------- asset file

<* `model` as an asset file (see the top of the file). *>
fn char[] encode_asset(Allocator allocator, ItemModel* model)
{
	Buffer out;
	out.init(allocator);
	out.append((char[])ASSET_MAGIC);
	out.append_u32(ASSET_VERSION);
	out.append_u32((uint)model.vertex_count);
	out.append_u32((uint)model.index_count);
	foreach (value : model.box_center) out.append_u32(bitcast(value, uint));
	foreach (value : model.box_half_size) out.append_u32(bitcast(value, uint));
	foreach (value : model.sphere_center) out.append_u32(bitcast(value, uint));
	out.append_u32(bitcast(model.sphere_radius, uint));
	out.append_u32((uint)model.textures.len);
	foreach (&texture : model.textures)
	{
		char[4] name;
		name[:texture.name.len] = ((char[])texture.name)[..];
		out.append(&name);
		out.append_u32(texture.format);
		out.append_u32(texture.width);
		out.append_u32(texture.height);
		out.append_u32((uint)texture.levels.len);
		out.append(&texture.channel_sources);
		foreach (level : texture.levels) out.append_u32((uint)level.len);
	}
	out.append(model.vertices);
	out.append(model.indices);
	out.align_to(4);
	foreach (&texture : model.textures)
	{
		foreach (level : texture.levels) out.append(level);
	}
	return out.to_owned_slice();
}

<*
 The model in asset file `data`. Its byte arrays point into `data`; the texture lists are allocated with `allocator`.

 @return? BROKEN_ASSET
*>
fn ItemModel? decode_asset(Allocator allocator, char[] data)
{
	ItemModel? model = read_asset(allocator, data);
	if (catch failure = model) return failure == mem::OUT_OF_MEMORY ? failure~ : BROKEN_ASSET~;
	return model;
}

fn ItemModel? read_asset(Allocator allocator, char[] data) @local
{
	if (data.len < ASSET_MAGIC.len || (String)data[:ASSET_MAGIC.len] != ASSET_MAGIC) return BROKEN_ASSET~;
	sz at = ASSET_MAGIC.len;
	if (next_u32(data, &at)! != ASSET_VERSION) return BROKEN_ASSET~;
	ItemModel model;
	model.vertex_count = next_u32(data, &at)!;
	model.index_count = next_u32(data, &at)!;
	foreach (&value : model.box_center) *value = bitcast(next_u32(data, &at)!, float);
	foreach (&value : model.box_half_size) *value = bitcast(next_u32(data, &at)!, float);
	foreach (&value : model.sphere_center) *value = bitcast(next_u32(data, &at)!, float);
	model.sphere_radius = bitcast(next_u32(data, &at)!, float);
	uint texture_count = next_u32(data, &at)!;
	if (texture_count > TEXTURE_MAPS.len) return BROKEN_ASSET~;
	model.textures = alloc::new_array(allocator, ItemTexture, texture_count);
	List{uint}[] level_sizes = alloc::new_array(allocator, List{uint}, texture_count);
	foreach (usz index, &texture : model.textures)
	{
		char[] name = bytes::slice_at(data, at, at + 4)!;
		at += 4;
		usz name_length = 0;
		while (name_length < 4 && name[name_length] != 0) name_length++;
		texture.name = (String)name[:name_length];
		texture.format = next_u32(data, &at)!;
		texture.width = next_u32(data, &at)!;
		texture.height = next_u32(data, &at)!;
		uint level_count = next_u32(data, &at)!;
		if (level_count > 16) return BROKEN_ASSET~;
		texture.channel_sources[..] = bytes::slice_at(data, at, at + 4)![..];
		at += 4;
		texture.levels = alloc::new_array(allocator, char[], level_count);
		level_sizes[index].init(allocator);
		for (uint level = 0; level < level_count; level++) level_sizes[index].push(next_u32(data, &at)!);
	}
	model.vertices = bytes::slice_at(data, at, at + (sz)(model.vertex_count * VERTEX_STRIDE))!;
	at += (sz)(model.vertex_count * VERTEX_STRIDE);
	model.indices = bytes::slice_at(data, at, at + (sz)(model.index_count * 2))!;
	at = bytes::align_up(at + (sz)(model.index_count * 2), 4);
	foreach (usz index, &texture : model.textures)
	{
		foreach (usz level, &level_image : texture.levels)
		{
			sz size = level_sizes[index][(sz)level];
			*level_image = bytes::slice_at(data, at, at + size)!;
			at += size;
		}
	}
	return model;
}

fn uint? next_u32(char[] data, sz* at) @local
{
	uint value = bytes::u32_at(data, *at)!;
	*at += 4;
	return value;
}
