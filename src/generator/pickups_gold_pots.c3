// Gold pots: Potsanity's tell (0.9.2, written in C3: not in the Zig reference, OotrR or Clawshot). A pot that holds a
// random item and stays a pot (patches' POT case: an item there is one of, or junk) is a gold copy of its area's pot.
//
// How the game colors its pots. Each area's pot is its own actor, Obj_Pot_A_01 (the plain one) to Obj_Pot_A_08 (the
// Forest Temple's green pot is Obj_Pot_A_02). Obj_Pot_A_02's ActorParam has Obj_Pot_A_01's as its $parent and
// overrides just two components: ModelInfoRef (its model, Model/Obj_Pot_A.Obj_Pot_A_02.bfres) and DestructionRef (its
// broken pieces, Model/Obj_Pot_A.Obj_Pot_A_02_fracture.bfres). Those models are Obj_Pot_A_01's shape with their own
// material, whose albedo texture is Tex/Rock_Pot_A_02_Alb instead of Tex/Rock_Pot_A_Alb. No parameter holds the color.
//
// A gold pot is set up the same way. For pot Obj_Pot_A_0N, actor ActorPotsanityPot_0N (named for Potsanity, so the
// randomizer's own actor is told apart from the game's Obj_ ones):
// - its pack: the pot's own, plus an ActorParam whose $parent is the pot's (everything else is the pot's: its AI, its
//   save key setting, its drop, its physics) overriding ModelInfoRef and DestructionRef, and those two files: the
//   pot's, loading their models from model project ActorPotsanityPot instead of Obj_Pot_A;
// - its two models: the pot's model files copied under that project (Model/ActorPotsanityPot.<model>.bfres: the game names
//   model files <project>.<model>, as bronze_scale's Bronze Scale relies on), with each pot texture's name (albedo,
//   normals, roughness: Rock_Pot_A..._Alb, _Nrm, _Rgh) changed to Gold_Pot_A... (the same length: nothing else moves);
// - those textures: the gold pot's own maps (assets/gold_pot_textures.bin, made by scripts/import_gold_pot_textures
//   from the artist's Substance maps on the pot's UV layout; every pot type shares it), each written into a copy of a
//   game pot texture of the same size, mip count and name length (`gold_texture_template`), renamed. Some pots name
//   textures the game doesn't have (Obj_Pot_A_01's Rock_Pot_A_Rgh); their gold copies exist all the same;
// - its RSDB rows: the pot's, with its own model project (pickups_rows' walk-over copies);
// - its AI, death procedures and save setting, which keep it coming back until its item is taken
//   (pickups_pot_saves).
// The pot types with an item in them are built once each, when the first one is asked for.
//
// Not tested in-game yet.
module goggles::generator::pickups;
import goggles::generator::patchset, goggles::generator::tunic_colors;
import goggles::formats::bntx, goggles::formats::byml, goggles::formats::sarc, goggles::formats::texture_encode;
import goggles::core::bytes, goggles::game::world;
import std::collections::list;

<* The game's breakable pots' names, before their number (Obj_Pot_A_01 to Obj_Pot_A_08). *>
const String GAME_POT_PREFIX = "Obj_Pot_A_";
<* A gold pot's name, before its pot's number (Obj_Pot_A_03 -> ActorPotsanityPot_03). *>
const String GOLD_POT_PREFIX = "ActorPotsanityPot_";
<* The model project the gold pots' models are loaded from (the game's pots load from Obj_Pot_A). *>
const String GOLD_POT_MODEL_PROJECT = "ActorPotsanityPot";
<* The pots' textures' names start with this; the gold copies' with GOLD_TEXTURE_PREFIX (the same length). *>
const String GAME_POT_TEXTURE_PREFIX @local = "Rock_Pot_A";
const String GOLD_TEXTURE_PREFIX @local = "Gold_Pot_A";
const String ALBEDO_SUFFIX @local = "_Alb";
<* The maps a pot's material reads, as its textures' names end (_Alb, _Nrm, _Rgh); the asset names its textures so. *>
const String[*] POT_TEXTURE_MAPS @local = { "Alb", "Nrm", "Rgh" };

<* The gold pots' textures (formats/texture_encode's texture set file): one per POT_TEXTURE_MAPS. *>
const char[] GOLD_POT_TEXTURES @local = $embed("../../assets/gold_pot_textures.bin");
<*
 Game pot textures a gold texture may be written into (`gold_texture_template`): every size, mip count and name
 length the pot materials' textures come in. The pot's own texture is tried first.
*>
const String[*] GOLD_TEXTURE_TEMPLATES @local = {
	"Rock_Pot_A_Alb", "Rock_Pot_A_Nrm", "Rock_Pot_A_02_Alb", "Rock_Pot_A_02_Nrm", "Rock_Pot_A_02_Rgh",
};

<*
 The gold copy of breakable pot `pot` (an actor named Obj_Pot_A_0N), built the first time it is asked for. NO_NAME
 when `pot` isn't one of the game's pots or its files aren't as described above (logged): the caller marks such a pot
 another way.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn String? PickupCloner.gold_pot_actor(&self, String pot)
{
	if (!pot.starts_with(GAME_POT_PREFIX)) return NO_NAME;
	String made_key = self.key_of("gold pot", pot);
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build_gold_pot(pot)!);
	return self.made_for(made_key);
}

<*
 The gold copy of pot `pot` when it comes back until its item is taken (pickups_pot_saves), built the first time it
 is asked for; NO_NAME when it doesn't (no gold copy, or one with the pot's own behaviour: logged).

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn String? PickupCloner.saving_gold_pot_actor(&self, String pot)
{
	if (self.gold_pot_actor(pot)!.ptr == null) return NO_NAME;
	return self.made_for(self.key_of(SAVING_GOLD_POT_KIND, pot));
}

<* The `made` kind of the gold pots that come back until their item is taken. *>
const String SAVING_GOLD_POT_KIND @local = "saving gold pot";

<* Builds gold_pot_actor's copy of `pot` (see the top of this file); NO_NAME, logged, when it can't. *>
fn String? PickupCloner.build_gold_pot(&self, String pot) @private
{
	Allocator a = self.patches.allocator;
	String pot_pack = pack_of(a, pot);
	if (!self.world.files.exists(pot_pack)) return self.gold_pot_skipped(pot, "has no pack");
	Latest raw = self.patches.read(pot_pack)!;
	PackFiles files = list_pack_files(a, raw.data)!;
	String pot_param_path = param_of(a, pot);
	char[]? pot_param_bytes = files.get(pot_param_path);
	if (catch pot_param_bytes) return self.gold_pot_skipped(pot, "has no ActorParam");
	Dict* components = resolved_components(a, files, pot_param_path)!;
	String? model_info_ref = components.get_string("ModelInfoRef");
	String? destruction_ref = components.get_string("DestructionRef");
	if (catch model_info_ref) return self.gold_pot_skipped(pot, "has no ModelInfo");
	if (catch destruction_ref) return self.gold_pot_skipped(pot, "has no DestructionParam");
	String model_info_path = ref_file(model_info_ref);
	String destruction_path = ref_file(destruction_ref);
	char[]? model_info_bytes = files.get(model_info_path);
	char[]? destruction_bytes = files.get(destruction_path);
	if (catch model_info_bytes) return self.gold_pot_skipped(pot, "has no ModelInfo file");
	if (catch destruction_bytes) return self.gold_pot_skipped(pot, "has no DestructionParam file");
	Dict* model_info = byml::load_dict(a, model_info_bytes)!;
	Dict* destruction = byml::load_dict(a, destruction_bytes)!;
	String? model_project = model_info.get_string("ModelProjectName");
	String? model_name = model_info.get_string("FmdbName");
	String? fracture_project = destruction.get_string("ModelProjectName");
	String? fracture_name = destruction.get_string("FmdbName");
	if (catch model_project, model_name, fracture_project, fracture_name) return self.gold_pot_skipped(pot, "names no model");

	// the two models, loaded from the gold project, naming the gold textures; and those textures
	String[] model_textures = self.gold_pot_model(model_project, model_name)!;
	if (!model_textures.len) return self.gold_pot_skipped(pot, "has no pot albedo texture in its model");
	String[] fracture_textures = self.gold_pot_model(fracture_project, fracture_name)!;
	if (!fracture_textures.len || albedo_of(fracture_textures) != albedo_of(model_textures))
	{
		return self.gold_pot_skipped(pot, "has broken pieces textured unlike its model");
	}
	foreach (textures : (String[][]){ model_textures, fracture_textures })
	{
		foreach (game_texture : textures)
		{
			if (!self.gold_pot_texture(game_texture)!) return self.gold_pot_skipped(pot, "has a texture with no gold copy");
		}
	}

	String gold = string::format(self.allocator, "%s%s", GOLD_POT_PREFIX, pot[GAME_POT_PREFIX.len..]);
	NewFileList add;
	add.init(a);
	SizeEntryList entries;
	entries.init(a);
	// the ModelInfo and DestructionParam: the pot's, loading from the gold project
	model_info.put("ModelProjectName", byml::string_value(GOLD_POT_MODEL_PROJECT));
	destruction.put("ModelProjectName", byml::string_value(GOLD_POT_MODEL_PROJECT));
	String gold_model_info_path = string::format(a, "Component/ModelInfo/%s.engine__component__ModelInfo.bgyml", gold);
	String gold_destruction_path = string::format(a, "Destruction/%s.engine__component__DestructionParam.bgyml", gold);
	char[] gold_model_info = dump_like(a, model_info, model_info_bytes)!;
	char[] gold_destruction = dump_like(a, destruction, destruction_bytes)!;
	add.push({ .name = gold_model_info_path, .data = gold_model_info });
	add.push({ .name = gold_destruction_path, .data = gold_destruction });
	entries.push({ .path = gold_model_info_path, .size = self.new_param_size(gold_model_info_path, model_info_path, gold_model_info.len, model_info_bytes.len) });
	entries.push({ .path = gold_destruction_path, .size = self.new_param_size(gold_destruction_path, destruction_path, gold_destruction.len, destruction_bytes.len) });
	// the ActorParam: the pot's as its parent, with those two (as the Forest Temple's pot is made from the plain one)
	Dict* gold_param = byml::dict_create(a);
	gold_param.put("$parent", byml::string_value(string::format(a, "Work/Actor/%s.engine__actor__ActorParam.gyml", pot)));
	Dict* gold_components = gold_param.ensure_dict("Components");
	gold_components.put("DestructionRef", byml::string_value(string::format(a, "?%s", gold_destruction_path)));
	gold_components.put("ModelInfoRef", byml::string_value(string::format(a, "?%s", gold_model_info_path)));
	// and the parts that keep it coming back until its item is taken (pickups_pot_saves)
	if (self.add_pot_save_parts(&add, &entries, files, components, gold_components, pot, gold)!)
	{
		self.made.set(self.key_of(SAVING_GOLD_POT_KIND, pot), gold);
	}
	char[] gold_param_bytes = dump_like(a, gold_param, pot_param_bytes)!;
	String gold_param_path = param_of(a, gold);
	add.push({ .name = gold_param_path, .data = gold_param_bytes });
	entries.push({ .path = gold_param_path, .size = self.new_param_size(gold_param_path, pot_param_path, gold_param_bytes.len, pot_param_bytes.len) });

	char[] data = rebuild_with(a, raw.data, {}, add.array_view())!;
	self.patches.emit(pack_of(a, gold), raw.data, data, raw.dictionary, true)!;
	String gold_key = pack_key(a, gold);
	entries.push({ .path = gold_key, .size = self.new_size(gold_key, pack_key(a, pot), length_delta(data.len, raw.data.len)) });
	self.set_sizes(entries.array_view(), false);
	// its RSDB rows: the pot's, with its own model project
	self.auto_rows.push({ .clone = gold, .src = self.keep_text(pot) });
	self.model_projects.set(gold, self.keep_text(GOLD_POT_MODEL_PROJECT));
	return gold;
}

<* Logs why pot `pot` gets no gold copy, and returns NO_NAME. *>
fn String PickupCloner.gold_pot_skipped(&self, String pot, String why) @private
{
	self.progress.log("warning: no gold pot for %s: it %s", pot, why);
	return NO_NAME;
}

<* A model file's path: Model/<project>.<model>.bfres.zs. *>
fn String model_file_of(Allocator allocator, String project, String model) @local
{
	return string::format(allocator, "Model/%s.%s.bfres.zs", project, model);
}

<*
 Model `model` of project `project` copied under GOLD_POT_MODEL_PROJECT (once), with its pot textures' names changed
 to the gold copies'. Returns the game textures' names (`pot_textures_named_in`), or none when the model names no
 single pot albedo.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn String[]? PickupCloner.gold_pot_model(&self, String project, String model) @private
{
	Allocator a = self.patches.allocator;
	String game_file = model_file_of(a, project, model);
	Latest original = self.patches.read(game_file)!;
	String[] textures = pot_textures_named_in(a, original.data);
	if (!textures.len) return textures;
	String gold_file = model_file_of(a, GOLD_POT_MODEL_PROJECT, model);
	if (self.patches.current.has_key(gold_file)) return textures;
	char[] renamed = alloc::clone_slice(a, original.data);
	foreach (texture : textures)
	{
		if (rename_whole_name(a, renamed, texture, gold_texture_name(a, texture)) == 0) return (String[]){};
	}
	self.patches.emit(gold_file, original.data, renamed, original.dictionary, true)!;
	SizeEntry[1] entry = { { .path = size_key_of_file(gold_file), .size = self.new_size(size_key_of_file(gold_file), size_key_of_file(game_file), 0) } };
	self.set_sizes(&entry, false);
	return textures;
}

<*
 The gold copy of pot texture `game_texture` (Tex/<name>.bntx.zs; the game may have no such file), written once:
 the gold pot's map of the same kind in a renamed copy of a game texture that fits it (`gold_texture_template`).
 False when the asset has no such map or no game texture fits.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn bool? PickupCloner.gold_pot_texture(&self, String game_texture) @private
{
	Allocator a = self.patches.allocator;
	String gold_texture = gold_texture_name(a, game_texture);
	String gold_file = string::format(a, "Tex/%s.bntx.zs", gold_texture);
	if (self.patches.current.has_key(gold_file)) return true;
	texture_encode::EncodedTexture[]? gold_maps = texture_encode::decode_texture_set(a, GOLD_POT_TEXTURES);
	if (catch gold_maps) return false;
	texture_encode::EncodedTexture* gold_map = null;
	foreach (&map : gold_maps)
	{
		if (game_texture.ends_with(string::format(a, "_%s", map.name))) gold_map = map;
	}
	if (!gold_map) return false;
	String template_name = self.gold_texture_template(game_texture, gold_map)!;
	if (template_name.ptr == null) return false;
	String template_file = string::format(a, "Tex/%s.bntx.zs", template_name);
	Latest template = self.patches.read(template_file)!;
	bntx::Texture template_texture = bntx::texture_at(template.data, 0)!;
	char[] gold = bntx::rebuild_with_image(a, template.data, gold_map.format, gold_map.levels)!;
	gold[template_texture.info_offset + 0x58 : 4] = gold_map.channel_sources[..];
	if (rename_whole_name(a, gold, template_name, gold_texture) == 0) return false;
	self.patches.emit(gold_file, template.data, gold, template.dictionary, true)!;
	SizeEntry[1] entry = { { .path = size_key_of_file(gold_file),
		.size = self.new_size(size_key_of_file(gold_file), size_key_of_file(template_file), length_delta(gold.len, template.data.len)) } };
	self.set_sizes(&entry, false);
	return true;
}

<*
 A game texture gold map `gold_map` can be written into for pot texture `game_texture`: its name as long as
 `game_texture`'s (the copy is renamed in place), its size and mip count the map's. `game_texture` itself first, then
 GOLD_TEXTURE_TEMPLATES; NO_NAME when none fits.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn String? PickupCloner.gold_texture_template(&self, String game_texture, texture_encode::EncodedTexture* gold_map) @private
{
	Allocator a = self.patches.allocator;
	String[GOLD_TEXTURE_TEMPLATES.len + 1] candidates;
	candidates[0] = game_texture;
	candidates[1..] = GOLD_TEXTURE_TEMPLATES[..];
	foreach (candidate : candidates)
	{
		if (candidate.len != game_texture.len) continue;
		String file = string::format(a, "Tex/%s.bntx.zs", candidate);
		if (!self.world.files.exists(file)) continue;
		Latest original = self.patches.read(file)!;
		bntx::Texture texture = bntx::texture_at(original.data, 0)!;
		if (texture.width == gold_map.width && texture.height == gold_map.height && texture.mip_count == gold_map.levels.len
			&& (String)texture.name == candidate)
		{
			return candidate;
		}
	}
	return NO_NAME;
}

<* A file's size table name: its path without the compression's ".zs". *>
fn String size_key_of_file(String rel) @local => rel.ends_with(".zs") ? rel[:rel.len - 3] : rel;

<* The gold copy's name of pot texture `game_texture` (Rock_Pot_A_02_Alb -> Gold_Pot_A_02_Alb). *>
fn String gold_texture_name(Allocator allocator, String game_texture) @local
{
	return string::format(allocator, "%s%s", GOLD_TEXTURE_PREFIX, game_texture[GAME_POT_TEXTURE_PREFIX.len..]);
}

<*
 The pot textures model file `data` names (names starting with Rock_Pot_A and ending in _Alb, _Nrm or _Rgh before
 their zero), each once, allocated with `allocator`; none when it names no albedo or two different ones.
*>
fn String[] pot_textures_named_in(Allocator allocator, char[] data)
{
	List{String} found;
	found.init(allocator);
	char[] prefix = (char[])GAME_POT_TEXTURE_PREFIX;
	for (usz start = 0; start + prefix.len <= data.len; start++)
	{
		if ((String)data[start:prefix.len] != GAME_POT_TEXTURE_PREFIX) continue;
		// to the zero that ends it (BFRES strings have their length before them, not a zero)
		usz end = start;
		while (end < data.len && data[end] != 0) end++;
		if (end == data.len) break;
		String name = (String)data[start:end - start];
		bool is_map = false;
		foreach (map : POT_TEXTURE_MAPS) if (name.len > map.len && name.ends_with(map) && name[name.len - map.len - 1] == '_') is_map = true;
		if (!is_map) continue;
		bool known = false;
		foreach (seen : found) if (seen == name) known = true;
		if (!known) found.push(name.copy(allocator));
	}
	usz albedos = 0;
	foreach (name : found) if (name.ends_with(ALBEDO_SUFFIX)) albedos++;
	if (albedos != 1) return {};
	return found.array_view();
}

<* The albedo among pot texture names `textures` (`pot_textures_named_in` gives exactly one). *>
fn String albedo_of(String[] textures) @local
{
	foreach (name : textures) if (name.ends_with(ALBEDO_SUFFIX)) return name;
	return NO_NAME;
}

<* Overwrites every `old_name` in `data` with a zero after it with `new_name` (the same length); returns how many. *>
fn usz rename_whole_name(Allocator allocator, char[] data, String old_name, String new_name) @local
{
	assert(old_name.len == new_name.len);
	char[] old_with_zero = alloc::new_array(allocator, char, old_name.len + 1);
	old_with_zero[:old_name.len] = ((char[])old_name)[..];
	char[] new_with_zero = alloc::new_array(allocator, char, new_name.len + 1);
	new_with_zero[:new_name.len] = ((char[])new_name)[..];
	return tunic_colors::rename_in_place(data, (String)old_with_zero, (String)new_with_zero);
}
