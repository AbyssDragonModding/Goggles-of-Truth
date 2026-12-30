// Dead grass: Grass Patch Shuffle's tell (0.9.2, written in C3: not in the Zig reference, OotrR or Clawshot). A bush
// that holds a random item is a dry, yellow-brown copy of its bush, made the way a gold pot is made of its pot
// (pickups_gold_pots), and it comes back until its item is taken as a gold pot does (pickups_pot_saves).
//
// How the game builds its bushes (dump, 0.9.2 research). Obj_Plant_Grass_A_01 is a liftable bush with the pots'
// layout: ModelInfoRef (model Obj_Plant_Grass_A_02 of model project Obj_Plant_A), DestructionRef (its cut pieces,
// Obj_Plant_Grass_A_02_fracture of the same project), an AIInfo (Plant_Grass.root), a DeathParam and the pots' save
// key setting (SupplyObject). Obj_Plant_Grass_A_03 is the bush with a bug in it: an ActorParam whose $parent is A_01's
// with its own AI and drop. Both models name the albedo Plant_LiftGrass_A_02_Alb; the bush's far-away billboard (in
// the main model only) names Obj_Plant_A_BillBoard_Alb. No parameter holds the color.
//
// A dead bush, for bush Obj_Plant_Grass_A_0N, actor ActorDeadGrass_A_0N:
// - its pack: the bush's own, plus an ActorParam whose $parent is the bush's overriding ModelInfoRef and
//   DestructionRef, and those two files: the bush's, loading their models from model project ActorDeadGrass;
// - its two models: the bush's model files copied under that project (Model/ActorDeadGrass.<model>.bfres), with the
//   albedo's name changed to Plant_DeadGrass_A_02_Alb and the billboard's to Obj_Plant_A_DeadBoard_Alb (the same
//   lengths: nothing else moves). The normals, roughness and thickness maps stay the game's;
// - those two textures: the game's, tinted dry yellow-brown when the seed is made (bronze_scale texture_tinted: each
//   texel DEAD_GRASS_COLOR times its brightness, its see-through edges kept), written as BC3. Why not an asset made
//   once, as the gold pot's: the gold pot's maps are an artist's own, where these are the game's texture recolored, so
//   they are made from the player's own game files and never ship with the randomizer;
// - its RSDB rows: the bush's, with its own model project;
// - its AI, death procedures and save setting, which keep it coming back until its item is taken (pickups_pot_saves,
//   with the bush's AI changed by grass_ai_handing_its_save_key_on: the bush's DeathParam names no death procedures
//   of its own, so the game's default table is the one made to save nothing).
// The bush types with an item in them are built once each, when the first one is asked for.
//
// Not tested in-game yet.
module goggles::generator::pickups;
import goggles::generator::patchset, goggles::generator::bronze_scale, goggles::generator::tunic_colors;
import goggles::formats::byml, goggles::formats::sarc;
import goggles::core::bytes, goggles::game::world;

<* The game's bushes' names, before their letter and number (Obj_Plant_Grass_A_01, Obj_Plant_Grass_A_03). *>
const String GAME_GRASS_PREFIX = "Obj_Plant_Grass_";
<* A dead bush's name, before its bush's letter and number (Obj_Plant_Grass_A_03 -> ActorDeadGrass_A_03). *>
const String DEAD_GRASS_PREFIX = "ActorDeadGrass_";
<* The model project the dead bushes' models are loaded from (the game's bushes load from Obj_Plant_A). *>
const String DEAD_GRASS_MODEL_PROJECT = "ActorDeadGrass";
<* The `made` kind of the dead bushes that come back until their item is taken. *>
const String SAVING_DEAD_GRASS_KIND @local = "saving dead grass";

<* A texture a dead bush's models name a tinted copy of: the game's name and the copy's (the same length). *>
struct DeadGrassTexture @local
{
	String game_name;
	String dead_name;
	<* every model names it (the albedo); the billboard is only in the main model *>
	bool in_every_model;
}

const DeadGrassTexture[2] DEAD_GRASS_TEXTURES @local = {
	{ "Plant_LiftGrass_A_02_Alb", "Plant_DeadGrass_A_02_Alb", true },
	{ "Obj_Plant_A_BillBoard_Alb", "Obj_Plant_A_DeadBoard_Alb", false },
};

<*
 Dry grass (#C79F4C, a straw yellow-brown), as 0-1 channels: a tinted texel is this times its brightness, times
 DEAD_GRASS_BRIGHTNESS.
*>
const float[3] DEAD_GRASS_COLOR @local = { 0.78f, 0.62f, 0.30f };
<* How much brighter than the texel's own brightness the dry grass is (the game's grass is a dark green: ~0.3). *>
const float DEAD_GRASS_BRIGHTNESS @local = 1.6f;

<*
 The dead copy of bush `grass` (an actor named Obj_Plant_Grass_A_0N) when it comes back until its item is taken,
 built the first time it is asked for. NO_NAME when `grass` isn't one of the game's bushes, or its files aren't as
 described above (logged): the caller puts the item in the bush's place instead.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn String? PickupCloner.saving_dead_grass_actor(&self, String grass)
{
	if (!grass.starts_with(GAME_GRASS_PREFIX)) return NO_NAME;
	String made_key = self.key_of("dead grass", grass);
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build_dead_grass(grass)!);
	if (self.made_for(made_key).ptr == null) return NO_NAME;
	return self.made_for(self.key_of(SAVING_DEAD_GRASS_KIND, grass));
}

<* Builds the dead copy of `grass` (see the top of this file); NO_NAME, logged, when it can't. *>
fn String? PickupCloner.build_dead_grass(&self, String grass) @private
{
	Allocator a = self.patches.allocator;
	String grass_pack = pack_of(a, grass);
	if (!self.world.files.exists(grass_pack)) return self.dead_grass_skipped(grass, "has no pack");
	Latest raw = self.patches.read(grass_pack)!;
	PackFiles files = list_pack_files(a, raw.data)!;
	String grass_param_path = param_of(a, grass);
	char[]? grass_param_bytes = files.get(grass_param_path);
	if (catch grass_param_bytes) return self.dead_grass_skipped(grass, "has no ActorParam");
	Dict* components = resolved_components(a, files, grass_param_path)!;
	String? model_info_ref = components.get_string("ModelInfoRef");
	String? destruction_ref = components.get_string("DestructionRef");
	if (catch model_info_ref) return self.dead_grass_skipped(grass, "has no ModelInfo");
	if (catch destruction_ref) return self.dead_grass_skipped(grass, "has no DestructionParam");
	String model_info_path = ref_file(model_info_ref);
	String destruction_path = ref_file(destruction_ref);
	char[]? model_info_bytes = files.get(model_info_path);
	char[]? destruction_bytes = files.get(destruction_path);
	if (catch model_info_bytes) return self.dead_grass_skipped(grass, "has no ModelInfo file");
	if (catch destruction_bytes) return self.dead_grass_skipped(grass, "has no DestructionParam file");
	Dict* model_info = byml::load_dict(a, model_info_bytes)!;
	Dict* destruction = byml::load_dict(a, destruction_bytes)!;
	String? model_project = model_info.get_string("ModelProjectName");
	String? model_name = model_info.get_string("FmdbName");
	String? fracture_project = destruction.get_string("ModelProjectName");
	String? fracture_name = destruction.get_string("FmdbName");
	if (catch model_project, model_name, fracture_project, fracture_name) return self.dead_grass_skipped(grass, "names no model");

	// the two models, loaded from the dead project, naming the tinted textures; and those textures
	if (!self.dead_grass_model(model_project, model_name)!) return self.dead_grass_skipped(grass, "has a model without the bush's albedo");
	if (!self.dead_grass_model(fracture_project, fracture_name)!) return self.dead_grass_skipped(grass, "has cut pieces without the bush's albedo");
	foreach (texture : DEAD_GRASS_TEXTURES)
	{
		if (!self.dead_grass_texture(texture)!) return self.dead_grass_skipped(grass, "has a texture that couldn't be tinted");
	}

	String dead = string::format(self.allocator, "%s%s", DEAD_GRASS_PREFIX, grass[GAME_GRASS_PREFIX.len..]);
	NewFileList add;
	add.init(a);
	SizeEntryList entries;
	entries.init(a);
	// the ModelInfo and DestructionParam: the bush's, loading from the dead project
	model_info.put("ModelProjectName", byml::string_value(DEAD_GRASS_MODEL_PROJECT));
	destruction.put("ModelProjectName", byml::string_value(DEAD_GRASS_MODEL_PROJECT));
	String dead_model_info_path = string::format(a, "Component/ModelInfo/%s.engine__component__ModelInfo.bgyml", dead);
	String dead_destruction_path = string::format(a, "Destruction/%s.engine__component__DestructionParam.bgyml", dead);
	char[] dead_model_info = dump_like(a, model_info, model_info_bytes)!;
	char[] dead_destruction = dump_like(a, destruction, destruction_bytes)!;
	add.push({ .name = dead_model_info_path, .data = dead_model_info });
	add.push({ .name = dead_destruction_path, .data = dead_destruction });
	entries.push({ .path = dead_model_info_path, .size = self.new_param_size(dead_model_info_path, model_info_path, dead_model_info.len, model_info_bytes.len) });
	entries.push({ .path = dead_destruction_path, .size = self.new_param_size(dead_destruction_path, destruction_path, dead_destruction.len, destruction_bytes.len) });
	// the ActorParam: the bush's as its parent, with those two
	Dict* dead_param = byml::dict_create(a);
	dead_param.put("$parent", byml::string_value(string::format(a, "Work/Actor/%s.engine__actor__ActorParam.gyml", grass)));
	Dict* dead_components = dead_param.ensure_dict("Components");
	dead_components.put("DestructionRef", byml::string_value(string::format(a, "?%s", dead_destruction_path)));
	dead_components.put("ModelInfoRef", byml::string_value(string::format(a, "?%s", dead_model_info_path)));
	// and the parts that keep it coming back until its item is taken (pickups_pot_saves)
	if (self.add_pot_save_parts(&add, &entries, files, components, dead_components, grass, dead, &grass_ai_handing_its_save_key_on)!)
	{
		self.made.set(self.key_of(SAVING_DEAD_GRASS_KIND, grass), dead);
	}
	char[] dead_param_bytes = dump_like(a, dead_param, grass_param_bytes)!;
	String dead_param_path = param_of(a, dead);
	add.push({ .name = dead_param_path, .data = dead_param_bytes });
	entries.push({ .path = dead_param_path, .size = self.new_param_size(dead_param_path, grass_param_path, dead_param_bytes.len, grass_param_bytes.len) });

	char[] data = rebuild_with(a, raw.data, {}, add.array_view())!;
	self.patches.emit(pack_of(a, dead), raw.data, data, raw.dictionary, true)!;
	String dead_key = pack_key(a, dead);
	entries.push({ .path = dead_key, .size = self.new_size(dead_key, pack_key(a, grass), length_delta(data.len, raw.data.len)) });
	self.set_sizes(entries.array_view(), false);
	// its RSDB rows: the bush's, with its own model project
	self.auto_rows.push({ .clone = dead, .src = self.keep_text(grass) });
	self.model_projects.set(dead, self.keep_text(DEAD_GRASS_MODEL_PROJECT));
	return dead;
}

<* Logs why bush `grass` gets no dead copy, and returns NO_NAME. *>
fn String PickupCloner.dead_grass_skipped(&self, String grass, String why) @private
{
	self.progress.log("warning: no dead grass for %s: it %s", grass, why);
	return NO_NAME;
}

<* A model file's path: Model/<project>.<model>.bfres.zs. *>
fn String dead_grass_model_file(Allocator allocator, String project, String model) @local
{
	return string::format(allocator, "Model/%s.%s.bfres.zs", project, model);
}

<* A file's size table name: its path without the compression's ".zs". *>
fn String dead_grass_size_key(String rel) @local => rel.ends_with(".zs") ? rel[:rel.len - 3] : rel;

<*
 Model `model` of project `project` copied under DEAD_GRASS_MODEL_PROJECT (once), with DEAD_GRASS_TEXTURES' names
 changed to the tinted copies'. False when the model doesn't name the albedo.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn bool? PickupCloner.dead_grass_model(&self, String project, String model) @private
{
	Allocator a = self.patches.allocator;
	String dead_file = dead_grass_model_file(a, DEAD_GRASS_MODEL_PROJECT, model);
	if (self.patches.current.has_key(dead_file)) return true;
	String game_file = dead_grass_model_file(a, project, model);
	Latest original = self.patches.read(game_file)!;
	char[] renamed = alloc::clone_slice(a, original.data);
	foreach (texture : DEAD_GRASS_TEXTURES)
	{
		usz renamed_count = rename_whole_texture_name(a, renamed, texture.game_name, texture.dead_name);
		if (renamed_count == 0 && texture.in_every_model) return false;
	}
	self.patches.emit(dead_file, original.data, renamed, original.dictionary, true)!;
	SizeEntry[1] entry = { { .path = dead_grass_size_key(dead_file), .size = self.new_size(dead_grass_size_key(dead_file), dead_grass_size_key(game_file), 0) } };
	self.set_sizes(&entry, false);
	return true;
}

<*
 The tinted copy of `texture` (Tex/<dead name>.bntx.zs), written once from the game's (see the top of this file).
 False when the game's texture can't be tinted (not an ASTC sRGB texture with its channels in place).

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn bool? PickupCloner.dead_grass_texture(&self, DeadGrassTexture texture) @private
{
	Allocator a = self.patches.allocator;
	String dead_file = string::format(a, "Tex/%s.bntx.zs", texture.dead_name);
	if (self.patches.current.has_key(dead_file)) return true;
	String game_file = string::format(a, "Tex/%s.bntx.zs", texture.game_name);
	if (!self.world.files.exists(game_file)) return false;
	Latest original = self.patches.read(game_file)!;
	char[]? tinted = bronze_scale::texture_tinted(a, original.data, DEAD_GRASS_COLOR, DEAD_GRASS_BRIGHTNESS);
	if (catch tinted) return false;
	if (rename_whole_texture_name(a, tinted, texture.game_name, texture.dead_name) == 0) return false;
	self.patches.emit(dead_file, original.data, tinted, original.dictionary, true)!;
	SizeEntry[1] entry = { { .path = dead_grass_size_key(dead_file),
		.size = self.new_size(dead_grass_size_key(dead_file), dead_grass_size_key(game_file), length_delta(tinted.len, original.data.len)) } };
	self.set_sizes(&entry, false);
	return true;
}

<* Overwrites every `old_name` in `data` with a zero after it with `new_name` (the same length); returns how many. *>
fn usz rename_whole_texture_name(Allocator allocator, char[] data, String old_name, String new_name) @local
{
	assert(old_name.len == new_name.len);
	char[] old_with_zero = alloc::new_array(allocator, char, old_name.len + 1);
	old_with_zero[:old_name.len] = ((char[])old_name)[..];
	char[] new_with_zero = alloc::new_array(allocator, char, new_name.len + 1);
	new_with_zero[:new_name.len] = ((char[])new_name)[..];
	return tunic_colors::rename_in_place(data, (String)old_with_zero, (String)new_with_zero);
}
