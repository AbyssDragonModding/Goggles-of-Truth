// The Archipelago item: what lies at an Archipelago slot seed's locations that hold another player's item
// (archipelago/slot_seed's stand-in, docs/ARCHIPELAGO.md). Picking it up gives nothing in this game; the check is
// reported, and the item goes to its owner. Written in C3 for 0.9 (not in the Zig reference).
//
// What a seed with one adds to the game, the way the Ladder does (generator/ladder):
// - the item: ITEM_ACTOR, a key item (pickups' PickupCloner.key_item) showing the artist's model
//   (models/ArchipelagoItem.fbx, made into assets/archipelago_item.bin once by scripts/import_archipelago_model.c3:
//   archipelago/item_model). Its model file is the Ocarina of Time's (TEMPLATE_MODEL_FILE: one rigid mesh, one material
//   with the same five maps as the artist's), copied as model project MODEL_PROJECT with the artist's mesh in place
//   of the Ocarina's (formats/bfres_mesh) and its five texture names changed to the item's own (the same length:
//   nothing else in the file moves). Its textures are copies of the Ocarina's with the artist's pictures as their
//   images (bntx::rebuild_with_image) and the item's texture names. It rests on the ground and on shelves like the
//   Silver Scale and takes its animations (the Ocarina's skeleton has the same Root and Skl_Root bones; the
//   Ocarina's own pose would hold the logo like an ocarina);
// - a saved IsGet.<actor> flag in the IsGet structure (the game sets it when the item reaches the pouch: gamedata's
//   add_is_get_member, as for every new key item) and its texts. It has no pause-menu button.
// In-game (0.9 test seed FEAT090APITEM): the item lies in the world with the artist's model and textures, and
// picking it up or opening its chest shows its get message with the logo held up, upright and a good size. Not checked
// yet: its RSDB model box (the Ocarina's).
//
// Memory: everything lives in the step's scratch memory (patches.allocator), never freed piece by piece.
// Only in builds with the GOGGLES_ARCHIPELAGO feature, as everything Archipelago.
module goggles::archipelago::archipelago_item @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::item_model;
import goggles::formats::bntx, goggles::formats::bfres_mesh, goggles::formats::msbt, goggles::formats::restbl;
import goggles::game::world, goggles::logic::logic;
import goggles::generator::patchset, goggles::generator::pickups, goggles::generator::gamedata;
import goggles::generator::textpatches, goggles::generator::tunic_colors, goggles::generator::translations;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list;

<* The item's key in the item table, its English name, and the actor the seed makes for it. *>
const String ITEM_KEY = "Archipelago_Item";
const String ITEM_NAME = "Archipelago Item";
const String ITEM_ACTOR = "Item_Archipelago";

<* The artist's model, in the game's forms (archipelago/item_model). *>
const char[] ASSET = $embed("../../assets/archipelago_item.bin");

<* The item whose model file the Archipelago item's copies, and the copy (its own project, the same model name). *>
const String TEMPLATE_ACTOR @local = "Item_Ocarina_Time";
const String TEMPLATE_MODEL_FILE @local = "Model/Item_Ocarina_Time.Item_Ocarina_Time.bfres.zs";
const String MODEL_PROJECT @local = "Item_Archipelago";
const String MODEL_FILE @local = "Model/Item_Archipelago.Item_Ocarina_Time.bfres.zs";
<* The Ocarina's texture names start with this; the item's with the other (the same length). *>
const String TEMPLATE_TEXTURE_PREFIX @local = "Mt_Item_Ocarina_Time_";
const String ITEM_TEXTURE_PREFIX @local = "Mt_Item_APMultiworld_";
<* The item it rests and turns like (a flat item about as big, with the same bones). *>
const String RESTS_LIKE_ACTOR @local = "Item_Scale_Silver";
const String ISGET_TEMPLATE @local = "IsGet.Item_Medal_Forest";
const String ITEM_MESSAGES @local = "ActorMsg/PouchContent.msbt";

<* The Ocarina's vertex layout, which the asset's vertices are written in (archipelago/item_model). *>
const VertexAttribute[*] VERTEX_ATTRIBUTES @local = {
	{ "_p0", 0x1505, 0 },
	{ "_n0", 0x0e02, 8 },
	{ "_t0", 0x0e02, 12 },
	{ "_u0", 0x1201, 16 },
	{ "_i0", 0x0203, 20 },
};

<* Is the Archipelago item one of `placed`'s items (a slot seed with another player's item in it)? *>
fn bool is_placed(World* game_world, ItemId[] placed)
{
	ItemId? item = game_world.items.lookup(ITEM_KEY);
	if (catch item) return false;
	foreach (placed_item : placed)
	{
		if (placed_item == item) return true;
	}
	return false;
}

<*
 Makes the Archipelago item: its model and textures, the item, its save flag and texts. Before anything clones items
 into pickups or shelves.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? build(World* game_world, PatchSet* patches, PickupCloner* cloner, Progress* progress)
{
	ItemModel? model = item_model::decode_asset(patches.allocator, ASSET);
	if (catch model) return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago item: the program's model asset is broken")~;
	add_model(patches, cloner.restbl, &model, progress)!;
	add_textures(patches, cloner.restbl, &model, progress)!;
	cloner.use_model_project(ITEM_ACTOR, MODEL_PROJECT);
	cloner.animate_like(ITEM_ACTOR, RESTS_LIKE_ACTOR);
	cloner.key_item(ITEM_ACTOR, TEMPLATE_ACTOR)!;
	cloner.rest_like(ITEM_ACTOR, RESTS_LIKE_ACTOR);
	add_flag(game_world, patches, progress)!;
	add_texts(game_world, patches, progress)!;
	progress.log("Archipelago: the Archipelago item made (%d triangles)", model.index_count / 3);
}

<*
 The model copy: the Ocarina's model file with the artist's mesh, naming the item's textures, with the size table
 entry of the game's file (the writer adds what it grew).
*>
fn void? add_model(PatchSet* patches, Restbl* size_table, ItemModel* model, Progress* progress) @local
{
	Allocator a = patches.allocator;
	patchset::Latest template = patches.read(TEMPLATE_MODEL_FILE)!;
	NewMesh mesh = {
		.vertices = model.vertices,
		.vertex_count = model.vertex_count,
		.indices = model.indices,
		.index_count = model.index_count,
		.box_center = model.box_center,
		.box_half_size = model.box_half_size,
		.sphere_center = model.sphere_center,
		.sphere_radius = model.sphere_radius,
	};
	char[]? copy = bfres_mesh::with_new_mesh(a, template.data, &VERTEX_ATTRIBUTES, item_model::VERTEX_STRIDE, &mesh);
	if (catch copy) return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago item: %s is not as expected", TEMPLATE_MODEL_FILE)~;
	foreach (&texture : model.textures)
	{
		// the whole name (a zero after it)
		if (rename_whole_names(a, copy, texture_name(a, TEMPLATE_TEXTURE_PREFIX, texture.name), texture_name(a, ITEM_TEXTURE_PREFIX, texture.name)) != 1)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago item: %s doesn't name its %s texture once", TEMPLATE_MODEL_FILE, texture.name)~;
		}
	}
	copy_size_entry(size_table, TEMPLATE_MODEL_FILE, MODEL_FILE, progress)!;
	patches.emit(MODEL_FILE, template.data, copy, template.dictionary, true)!;
}

<*
 The texture copies: each of the Ocarina's textures with the artist's picture as its image, in the asset's format and
 channels, named the item's; each with the size table entry of the game's file.
*>
fn void? add_textures(PatchSet* patches, Restbl* size_table, ItemModel* model, Progress* progress) @local
{
	Allocator a = patches.allocator;
	foreach (&texture : model.textures)
	{
		String game_name = texture_name(a, TEMPLATE_TEXTURE_PREFIX, texture.name);
		String copy_name = texture_name(a, ITEM_TEXTURE_PREFIX, texture.name);
		String game_file = string::format(a, "Tex/%s.bntx.zs", game_name);
		String copy_file = string::format(a, "Tex/%s.bntx.zs", copy_name);
		patchset::Latest original = patches.read(game_file)!;
		// the image replaces the game's whole: its size and mip count must be the asset's
		bntx::Texture? game_texture = bntx::texture_at(original.data, 0);
		if (catch game_texture) return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago item: %s is not as expected", game_file)~;
		if (game_texture.width != texture.width || game_texture.height != texture.height || game_texture.mip_count != texture.levels.len)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago item: %s is %dx%d with %d mip levels, the model asset's %dx%d with %d",
				game_file, game_texture.width, game_texture.height, game_texture.mip_count, texture.width, texture.height, texture.levels.len)~;
		}
		char[]? copy = bntx::rebuild_with_image(a, original.data, texture.format, texture.levels);
		if (catch copy) return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago item: %s couldn't take the new picture", game_file)~;
		// which stored channel each output channel reads (BC5's Y is green, the game's normal map kept it in alpha)
		copy[game_texture.info_offset + 0x58 : 4] = texture.channel_sources[..];
		if (rename_whole_names(a, copy, game_name, copy_name) == 0)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago item: %s doesn't name %s", game_file, game_name)~;
		}
		copy_size_entry(size_table, game_file, copy_file, progress)!;
		// a new file: its "original" is the game's, so the writer's size table step sees how much it grew
		patches.emit(copy_file, original.data, copy, original.dictionary, true)!;
	}
}

fn String texture_name(Allocator allocator, String prefix, String map_name) @local => string::format(allocator, "%s%s", prefix, map_name);

<* Overwrites every `old_name` in `data` followed by a zero with `new_name` (the same length); returns how many. *>
fn usz rename_whole_names(Allocator allocator, char[] data, String old_name, String new_name) @local
{
	assert(old_name.len == new_name.len);
	String old_with_zero = string::format(allocator, "%s\0", old_name);
	String new_with_zero = string::format(allocator, "%s\0", new_name);
	return tunic_colors::rename_in_place(data, old_with_zero, new_with_zero);
}

<* The copy's size table entry: the game file's (the writer adds however much the copy grew). *>
fn void? copy_size_entry(Restbl* size_table, String game_file, String copy_file, Progress* progress) @local
{
	String copy_key = size_key_of(copy_file);
	if (size_table.is_crc_taken(copy_key))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago item: %s can't get a size table entry", copy_file)~;
	}
	if (try game_size = size_table.get_size(size_key_of(game_file))) size_table.set_size(copy_key, game_size);
}

<* A file's size table name: its path without the compression's ".zs". *>
fn String size_key_of(String rel) @local => rel.ends_with(".zs") ? rel[:rel.len - 3] : rel;

<* IsGet.<actor> and its IsGet structure entry, so the game sets it whenever the item reaches the pouch. *>
fn void? add_flag(World* game_world, PatchSet* patches, Progress* progress) @local
{
	Allocator a = patches.allocator;
	String rel = game_world.find(a, "GameData", "GameDataList")!;
	patchset::Latest original = patches.read(rel)!;
	GameDataPatcher save_data = gamedata::patcher_init(a, rel, original.data, original.dictionary, progress)!;
	String flag = string::format(a, "IsGet.%s", ITEM_ACTOR);
	if (!save_data.add_saved_bool(flag, false, ISGET_TEMPLATE)!)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the save data already has %s", flag)~;
	}
	if (!save_data.add_is_get_member(ITEM_ACTOR)!)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the IsGet structure already has %s", ITEM_ACTOR)~;
	}
	save_data.finish(patches)!;
}

const ItemPhrases ITEM_TEXTS @local = {
	translations::ARCHIPELAGO_ITEM_NAME,
	{ "An item from another world of the multiworld.\nIt has gone to its owner.",
	  "Un objeto de otro mundo del multimundo.\nYa se ha enviado a su dueño.",
	  "Un objet d'un autre monde du multimonde.\nIl a été envoyé à son propriétaire." },
	{ "You found an Archipelago item!", "¡Has encontrado un objeto de Archipelago!", "Vous avez trouvé un objet Archipelago !" },
	{ "It belongs to another player: it's on its way.", "Pertenece a otro jugador: ya va de camino.", "Il appartient à un autre joueur : il est en route." },
};

<*
 The item's name, description and get message in every language (Spanish and French in theirs, English in the
 others). Never an empty get caption: the get window shows it as a second box, and an empty one softlocked the game
 (progressive_pickups).
*>
fn void? add_texts(World* game_world, PatchSet* patches, Progress* progress) @local
{
	usz done = textpatches::add_item_phrases(game_world, patches, ITEM_MESSAGES, ITEM_ACTOR, ITEM_TEXTS, "Archipelago item", progress)!;
	if (done == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "no message archive holds %s", ITEM_MESSAGES)~;
}
