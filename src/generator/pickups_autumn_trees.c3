// Tree Shuffle's tell (0.9.2, written in C3: not in the Zig reference, OotrR or Clawshot). A tree holding a random item
// (game/tree_spots) is an autumn copy of itself: its leaves orange and red instead of green.
//
// How the game colors its trees. Obj_Tree_A_01, Obj_Tree_A_02 and Obj_Tree_Tutorial_A_01 all show model Obj_Tree_A_01 of
// project Obj_Tree_A (their ModelInfo, Component/ModelInfo/Obj_Tree_A_01). That model has two materials up close, the
// trunk (Mt_Tree_SpruceTrunk_A_01) and the leaves (Mt_Tree_SpruceLeaf_A_01, albedo Tex/Tree_SpruceLeaf_A_01_Alb), and a
// billboard far away (Mt_Billboard_A_01: one picture of the whole tree, Tex/Obj_Tree_A_Billboard_01_Alb). No parameter
// holds the leaves' color: it is in those two albedo textures.
//
// An autumn tree, for tree Obj_Tree_X, is actor ActorTreeShuffleTree_X (named for Tree Shuffle, so the randomizer's own
// actor is told apart from the game's Obj_ ones), made as Potsanity's gold pots are (pickups_gold_pots):
// - its pack: the tree's own, plus an ActorParam whose $parent is the tree's (everything else is the tree's: its AI,
//   its shaking, its drop, its physics) overriding ModelInfoRef, and that ModelInfo: the tree's, loading its model from
//   project ActorTreeShuffleTree instead of Obj_Tree_A;
// - its model: the tree's model file copied under that project (Model/ActorTreeShuffleTree.Obj_Tree_A_01.bfres), with
//   its two leaf albedo textures' names changed to the autumn copies' (AUTUMN_TEXTURES, the same lengths: nothing else
//   moves);
// - those textures: the game's, each green texel turned to an autumn color (autumn_texel), written as BC1 (BC3 where
//   the leaves' cut-outs need alpha) by tunic_colors' writer, every mip level of every array layer made again from the recolored pictures;
// - its RSDB rows: the tree's, with its own model project (pickups_rows' walk-over copies).
// The tree types with an item in them are built once each, when the first one is asked for; the model and textures
// once for all of them.
//
// Why a copy and not the tree's own model with another material at runtime: the tree's AI has no node that changes a
// material or texture (the game's only texture swap, OneShotReplaceTextureDoReplace, is the photo snapshot's), and
// turning a model's parts on and off needs both leaf colors in one model. A second actor whose placement only shows
// until the tree's taken flag is set, beside a copy of the green tree that only shows after, uses nothing but what
// the game's placements already do (patches_trees).
//
// Not tested in-game yet.
module goggles::generator::pickups;
import goggles::generator::patchset, goggles::generator::tunic_colors;
import goggles::formats::byml, goggles::formats::bc1, goggles::formats::bntx;
import goggles::core::bytes, goggles::game::world, goggles::game::tree_spots;
import std::math;

<* The game's trees' names, before their kind (Obj_Tree_A_01, Obj_Tree_Tutorial_A_01). *>
const String GAME_TREE_PREFIX = "Obj_Tree_";
<* An autumn tree's name, before its tree's kind (Obj_Tree_A_01 -> ActorTreeShuffleTree_A_01). *>
const String AUTUMN_TREE_PREFIX = "ActorTreeShuffleTree_";
<* The model project the autumn trees' model is loaded from (the game's trees load from Obj_Tree_A). *>
const String AUTUMN_TREE_MODEL_PROJECT = "ActorTreeShuffleTree";

<* A leaf texture of the tree's model and the name of its autumn copy (the same length). *>
struct AutumnTexture
{
	String game_name;
	String autumn_name;
}

<* The tree model's textures that hold its leaves' color: the leaves' up close, and the billboard's far away. *>
const AutumnTexture[*] AUTUMN_TEXTURES = {
	{ "Tree_SpruceLeaf_A_01_Alb", "Tree_AutumnLeaf_A_01_Alb" },
	{ "Obj_Tree_A_Billboard_01_Alb", "Obj_Tree_F_Billboard_01_Alb" },
};

<* The `made` kind of the autumn trees. *>
const String AUTUMN_TREE_KIND @local = "autumn tree";

<*
 The autumn copy of tree `tree` (one of game/tree_spots' trees), built the first time it is asked for. NO_NAME when
 `tree` isn't such a tree or its files aren't as described above (logged): the tree then keeps its green leaves and
 still drops its item.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn String? PickupCloner.autumn_tree_actor(&self, String tree)
{
	if (!tree_spots::is_shuffled_tree(tree) || !tree.starts_with(GAME_TREE_PREFIX)) return NO_NAME;
	String made_key = self.key_of(AUTUMN_TREE_KIND, tree);
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build_autumn_tree(tree)!);
	return self.made_for(made_key);
}

<* Builds autumn_tree_actor's copy of `tree` (see the top of this file); NO_NAME, logged, when it can't. *>
fn String? PickupCloner.build_autumn_tree(&self, String tree) @private
{
	Allocator a = self.patches.allocator;
	String tree_pack = pack_of(a, tree);
	if (!self.world.files.exists(tree_pack)) return self.autumn_tree_skipped(tree, "has no pack");
	Latest raw = self.patches.read(tree_pack)!;
	PackFiles files = list_pack_files(a, raw.data)!;
	String tree_param_path = param_of(a, tree);
	char[]? tree_param_bytes = files.get(tree_param_path);
	if (catch tree_param_bytes) return self.autumn_tree_skipped(tree, "has no ActorParam");
	Dict* components = resolved_components(a, files, tree_param_path)!;
	String? model_info_ref = components.get_string("ModelInfoRef");
	if (catch model_info_ref) return self.autumn_tree_skipped(tree, "has no ModelInfo");
	String model_info_path = ref_file(model_info_ref);
	char[]? model_info_bytes = files.get(model_info_path);
	if (catch model_info_bytes) return self.autumn_tree_skipped(tree, "has no ModelInfo file");
	Dict* model_info = byml::load_dict(a, model_info_bytes)!;
	String? model_project = model_info.get_string("ModelProjectName");
	String? model_name = model_info.get_string("FmdbName");
	if (catch model_project, model_name) return self.autumn_tree_skipped(tree, "names no model");

	// the model, loaded from the autumn project, naming the autumn textures; and those textures
	if (!self.autumn_tree_model(model_project, model_name)!) return self.autumn_tree_skipped(tree, "has no leaf texture in its model");

	String autumn = string::format(self.allocator, "%s%s", AUTUMN_TREE_PREFIX, tree[GAME_TREE_PREFIX.len..]);
	NewFileList add;
	add.init(a);
	SizeEntryList entries;
	entries.init(a);
	// the ModelInfo: the tree's, loading from the autumn project
	model_info.put("ModelProjectName", byml::string_value(AUTUMN_TREE_MODEL_PROJECT));
	String autumn_model_info_path = string::format(a, "Component/ModelInfo/%s.engine__component__ModelInfo.bgyml", autumn);
	char[] autumn_model_info = dump_like(a, model_info, model_info_bytes)!;
	add.push({ .name = autumn_model_info_path, .data = autumn_model_info });
	entries.push({ .path = autumn_model_info_path, .size = self.new_param_size(autumn_model_info_path, model_info_path, autumn_model_info.len, model_info_bytes.len) });
	// the ActorParam: the tree's as its parent, with that ModelInfo (as the Forest Temple's pot is made from the plain one)
	Dict* autumn_param = byml::dict_create(a);
	autumn_param.put("$parent", byml::string_value(string::format(a, "Work/Actor/%s.engine__actor__ActorParam.gyml", tree)));
	Dict* autumn_components = autumn_param.ensure_dict("Components");
	autumn_components.put("ModelInfoRef", byml::string_value(string::format(a, "?%s", autumn_model_info_path)));
	char[] autumn_param_bytes = dump_like(a, autumn_param, tree_param_bytes)!;
	String autumn_param_path = param_of(a, autumn);
	add.push({ .name = autumn_param_path, .data = autumn_param_bytes });
	entries.push({ .path = autumn_param_path, .size = self.new_param_size(autumn_param_path, tree_param_path, autumn_param_bytes.len, tree_param_bytes.len) });

	char[] data = rebuild_with(a, raw.data, {}, add.array_view())!;
	self.patches.emit(pack_of(a, autumn), raw.data, data, raw.dictionary, true)!;
	String autumn_key = pack_key(a, autumn);
	entries.push({ .path = autumn_key, .size = self.new_size(autumn_key, pack_key(a, tree), length_delta(data.len, raw.data.len)) });
	self.set_sizes(entries.array_view(), false);
	// its RSDB rows: the tree's, with its own model project
	self.auto_rows.push({ .clone = autumn, .src = self.keep_text(tree) });
	self.model_projects.set(autumn, self.keep_text(AUTUMN_TREE_MODEL_PROJECT));
	return autumn;
}

<* Logs why tree `tree` gets no autumn copy, and returns NO_NAME. *>
fn String PickupCloner.autumn_tree_skipped(&self, String tree, String why) @private
{
	self.progress.log("warning: no autumn tree for %s: it %s; it keeps its green leaves", tree, why);
	return NO_NAME;
}

<* A tree model file's path: Model/<project>.<model>.bfres.zs. *>
fn String tree_model_file_of(Allocator allocator, String project, String model) @local
{
	return string::format(allocator, "Model/%s.%s.bfres.zs", project, model);
}

<* A file's size table name: its path without the compression's ".zs". *>
fn String tree_size_key_of(String rel) @local => rel.ends_with(".zs") ? rel[:rel.len - 3] : rel;

<*
 Model `model` of project `project` copied under AUTUMN_TREE_MODEL_PROJECT (once), each AUTUMN_TEXTURES texture it
 names renamed to its autumn copy, and those copies written. False (nothing written) when it names none of them, or a
 texture has no autumn copy.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn bool? PickupCloner.autumn_tree_model(&self, String project, String model) @private
{
	Allocator a = self.patches.allocator;
	String autumn_file = tree_model_file_of(a, AUTUMN_TREE_MODEL_PROJECT, model);
	if (self.patches.current.has_key(autumn_file)) return true;
	String game_file = tree_model_file_of(a, project, model);
	if (!self.world.files.exists(game_file)) return false;
	Latest original = self.patches.read(game_file)!;
	char[] renamed = alloc::clone_slice(a, original.data);
	usz textures_renamed = 0;
	foreach (texture : AUTUMN_TEXTURES)
	{
		if (rename_zero_ended_name(a, renamed, texture.game_name, texture.autumn_name) == 0) continue;
		if (!self.autumn_tree_texture(texture)!) return false;
		textures_renamed++;
	}
	if (textures_renamed == 0) return false;
	self.patches.emit(autumn_file, original.data, renamed, original.dictionary, true)!;
	SizeEntry[1] entry = { { .path = tree_size_key_of(autumn_file), .size = self.new_size(tree_size_key_of(autumn_file), tree_size_key_of(game_file), 0) } };
	self.set_sizes(&entry, false);
	return true;
}

<*
 The autumn copy of leaf texture `texture` (Tex/<autumn name>.bntx.zs), written once: the game's texture with every
 green texel turned to an autumn color (autumn_texel). False when the game has no such texture.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn bool? PickupCloner.autumn_tree_texture(&self, AutumnTexture texture) @private
{
	Allocator a = self.patches.allocator;
	String autumn_file = string::format(a, "Tex/%s.bntx.zs", texture.autumn_name);
	if (self.patches.current.has_key(autumn_file)) return true;
	String game_file = string::format(a, "Tex/%s.bntx.zs", texture.game_name);
	if (!self.world.files.exists(game_file)) return false;
	Latest original = self.patches.read(game_file)!;
	char[]? recolored = autumn_leaves_texture(a, original.data, texture);
	if (catch recolored) return false;
	self.patches.emit(autumn_file, original.data, recolored, original.dictionary, true)!;
	SizeEntry[1] entry = { { .path = tree_size_key_of(autumn_file),
		.size = self.new_size(tree_size_key_of(autumn_file), tree_size_key_of(game_file), length_delta(recolored.len, original.data.len)) } };
	self.set_sizes(&entry, false);
	return true;
}

<*
 Single-texture BNTX file `original` (leaf texture `texture`, unpacked) with its green texels turned to autumn colors,
 renamed to the autumn copy's name, as BC1 (BC3 with alpha). Allocated with `allocator` (an arena). Fails with
 bytes::INVALID_DATA.
*>
fn char[]? autumn_leaves_texture(Allocator allocator, char[] original, AutumnTexture texture)
{
	// every array layer: the billboard is a texture array of the tree seen from 4 sides, and a layer not written
	// again would be drawn from whatever follows the first (rainbow noise on far-away trees, test report)
	uint layer_count = bntx::texture_at(original, 0)!.layer_count;
	tunic_colors::Picture[] layer_pictures = alloc::alloc_array(allocator, tunic_colors::Picture, layer_count);
	foreach (layer, &picture : layer_pictures)
	{
		*picture = tunic_colors::decode_layer_level_zero(allocator, original, (uint)layer)!;
		foreach (&texel : picture.texels) *texel = autumn_texel(*texel);
	}
	char[] rebuilt = tunic_colors::rebuilt_with_layer_pictures(allocator, original, layer_pictures)!;
	// the copy's texture is named like its file (the same length: nothing else moves)
	if (tunic_colors::rename_in_place(rebuilt, texture.game_name, texture.autumn_name) == 0) return bytes::INVALID_DATA~;
	return rebuilt;
}

<* Leaf hues (degrees) taken as green: from yellow-green to blue-green. *>
const float GREEN_HUE_LOW @local = 55.0f;
const float GREEN_HUE_HIGH @local = 170.0f;
<* How far into the green range a texel's share of the autumn color fades in (degrees at each end). *>
const float GREEN_HUE_FADE @local = 15.0f;
<* Below this saturation a texel is grey (bark, shadow) and keeps its color; above twice it, it turns fully. *>
const float LEAF_SATURATION_FLOOR @local = 0.12f;
<* The autumn hues the green range maps to: its yellow-green end to orange-yellow, its blue-green end to red. *>
const float AUTUMN_HUE_AT_LOW_GREEN @local = 42.0f;
const float AUTUMN_HUE_AT_HIGH_GREEN @local = 4.0f;
<* Autumn leaves are more saturated and a little brighter than the game's dark summer green. *>
const float AUTUMN_SATURATION_BOOST @local = 1.25f;
const float AUTUMN_BRIGHTNESS_BOOST @local = 1.15f;

<*
 `texel` with its green turned to an autumn color: a green texel's hue is moved along the green range to between
 orange-yellow and red (so the leaves' own shades of green become a mix of autumn colors), its saturation and
 brightness raised a little; texels of other hues and grey ones keep their color, and the ones at the range's edges
 blend between. Written in C3 for Tree Shuffle; the hue math is tunic_colors'.
*>
fn bc1::Rgb8 autumn_texel(bc1::Rgb8 texel)
{
	float red = tunic_colors::unit_of(texel[0]);
	float green = tunic_colors::unit_of(texel[1]);
	float blue = tunic_colors::unit_of(texel[2]);
	tunic_colors::Hsv hsv = tunic_colors::hsv_from_unit_rgb(red, green, blue);
	float share = leaf_share(hsv);
	if (share <= 0.0f) return texel;
	float along = math::clamp((hsv.hue - GREEN_HUE_LOW) / (GREEN_HUE_HIGH - GREEN_HUE_LOW), 0.0f, 1.0f);
	float autumn_hue = AUTUMN_HUE_AT_LOW_GREEN + (AUTUMN_HUE_AT_HIGH_GREEN - AUTUMN_HUE_AT_LOW_GREEN) * along;
	float[3] autumn = unit_rgb_from_hsv(autumn_hue, math::min(hsv.saturation * AUTUMN_SATURATION_BOOST, 1.0f),
		math::min(hsv.brightness * AUTUMN_BRIGHTNESS_BOOST, 1.0f));
	float[3] unit = { red, green, blue };
	bc1::Rgb8 result;
	for (usz channel = 0; channel < 3; channel++)
	{
		result[channel] = tunic_colors::byte_of(unit[channel] * (1.0f - share) + autumn[channel] * share);
	}
	return result;
}

<* How much of the autumn color a texel takes (0-1): 1 well inside the green range, fading out at its edges and for grey texels. *>
fn float leaf_share(tunic_colors::Hsv hsv) @local
{
	if (hsv.hue < GREEN_HUE_LOW || hsv.hue > GREEN_HUE_HIGH) return 0.0f;
	float from_edge = math::min(hsv.hue - GREEN_HUE_LOW, GREEN_HUE_HIGH - hsv.hue);
	float hue_share = math::clamp(from_edge / GREEN_HUE_FADE, 0.0f, 1.0f);
	float saturation_share = math::clamp((hsv.saturation - LEAF_SATURATION_FLOOR) / LEAF_SATURATION_FLOOR, 0.0f, 1.0f);
	return hue_share * saturation_share;
}

<* Red, green and blue (0-1 each) of hue `hue` (degrees), saturation and brightness (0-1). *>
fn float[3] unit_rgb_from_hsv(float hue, float saturation, float brightness) @local
{
	float chroma = brightness * saturation;
	float sector = (hue % 360.0f) / 60.0f;
	float second = chroma * (1.0f - math::abs(sector % 2.0f - 1.0f));
	float[3] rgb;
	switch ((int)sector)
	{
		case 0: rgb = { chroma, second, 0.0f };
		case 1: rgb = { second, chroma, 0.0f };
		case 2: rgb = { 0.0f, chroma, second };
		case 3: rgb = { 0.0f, second, chroma };
		case 4: rgb = { second, 0.0f, chroma };
		default: rgb = { chroma, 0.0f, second };
	}
	float smallest = brightness - chroma;
	for (usz channel = 0; channel < 3; channel++) rgb[channel] += smallest;
	return rgb;
}

<* Overwrites every `old_name` in `data` with a zero after it with `new_name` (the same length); returns how many. *>
fn usz rename_zero_ended_name(Allocator allocator, char[] data, String old_name, String new_name) @local
{
	assert(old_name.len == new_name.len);
	char[] old_with_zero = alloc::new_array(allocator, char, old_name.len + 1);
	old_with_zero[:old_name.len] = ((char[])old_name)[..];
	char[] new_with_zero = alloc::new_array(allocator, char, new_name.len + 1);
	new_with_zero[:new_name.len] = ((char[])new_name)[..];
	return tunic_colors::rename_in_place(data, (String)old_with_zero, (String)new_with_zero);
}
