// The in-game overlay's map tracker (in development): which maps there are, where each check sits on them, and how a
// world position becomes a point on a map picture. The pictures are game/mapimages' (cache/map_images); the table
// of maps and check spots is generated from the game into game/map_check_positions.c3 by
// `goggles_cli map-table <game> src/game/map_check_positions.c3`, with `write_map_table` below.
//
// Where the numbers come from (romfs, read by `write_map_table`):
// - Game/MapMenuInfo/MapMenuInfo.game__ui__MapMenuInfo.bgyml: the pause screen's maps, in its order. Each entry has
//   a LocationName (KokiriForest), its Banc folders by age (BancName: KokiriForest_Child, KokiriForest_Adult) and
//   its pictures by age (TextureName: KokiriForest_Child_00, KokiriForest_Adult_00; a dungeon's is its own name).
// - Game/MapCaptureInfo/MapCaptureInfo.game__MapCaptureInfo.bgyml: how each picture was captured, in the same order
//   (entry 9's 736-unit view is Hyrule Field, entries 20..29 are the ten dungeons flagged IsDungeon): an orthographic
//   camera straight above CameraPos, seeing Height world units from the picture's left edge to its right edge (as
//   OotrR's tracker reads it, checked there by walking; read here at first as the picture's height, which put every
//   spot and Link's arrow too close to the middle by the picture's shape, 2000/1440).
//   A field picture takes the camera of the entry whose LocationName starts its name: Hyrule Castle's entry also
//   lists Ganon's Castle's picture, which entry 30 (GanonCastle) has its own camera for.
// - Banc/BancBasedResource/MapParam.byml.zs: each dungeon's floors (MinFloor, Floor[].TransY: a floor's height), so
//   a check is drawn on the highest floor at or below it.
// - Each check's position: its stage actor's Translate (game/world's Location.pos, the first copy's; the child and
//   adult copies of a spot share it). Events, shops' gifts and NPCs have no stage actor: they are listed as unplaced.
//
// The transform (`MapView.picture_point`): the picture is `view_width` world units wide and `view_width / aspect`
// tall, centred on the camera; world +X is the picture's right and world +Z its bottom (checked on the pictures:
// Kakariko's Gold Skulltulas land on the roofs and the windmill, Kokiri Forest's on the Know-it-All house and the
// maze; and in the game, where Link's arrow stands).
module goggles::game::map_layout;
import goggles::game::world;
import goggles::game::mapimages;
import goggles::game::itemicons;
import goggles::formats::bntx;
import goggles::formats::byml;
import goggles::formats::zstd;
import goggles::core::bytes;
import goggles::core::fs;
import std::collections::list, std::math;

<* Which age's map a view is (dungeons are the same for both). *>
enum MapAge : char
{
	BOTH,
	CHILD,
	ADULT,
}

<*
 One map the overlay can show: a field area for one age, or one floor of a dungeon. `image_name` is its file in the
 map cache (game/mapimages, without ".png"); the camera is MapCaptureInfo's.
*>
struct MapView
{
	String image_name;
	<* the Banc folder its checks are in (KokiriForest, InsideTheDekuTree) *>
	String area;
	MapAge age;
	<* a dungeon floor's name ("1F", "B2"); "" for a field map *>
	String floor;
	float center_x;
	float center_z;
	<* world units from the picture's left edge to its right (MapCaptureInfo's Height) *>
	float view_width;
	<* the game's picture width / height *>
	float aspect;
	<* a dungeon floor's heights (MapParam's TransY): it starts at floor_bottom and ends where the next floor starts
	   (float::inf for the top floor); 0 for a field map *>
	float floor_bottom;
	float floor_top;
}

<* What a check's original (vanilla) item is, for its icon on the map. *>
enum MapIconKind : char
{
	CHEST,
	SMALL_KEY,
	BOSS_KEY,
	DUNGEON_MAP,
	COMPASS,
	HEART_PIECE,
	HEART_CONTAINER,
	SKULLTULA,
	SONG,
	RUPEE,
	POT,
	FAIRY,
	SHOP,
	DIG,
	SCRUB,
	ITEM,
	NPC,
	<* a grass bush (Grass Patch Shuffle); last, so the overlay's numbers for the others stay *>
	GRASS,
	<* a cow (Cowsanity), after the grass for the same reason *>
	COW,
}

<* The names the overlay's legend shows, in MapIconKind's order. *>
const String[19] MAP_ICON_KIND_NAMES = {
	"Chest", "Small key", "Boss key", "Dungeon map", "Compass", "Piece of Heart", "Heart Container", "Gold Skulltula",
	"Song", "Rupee", "Pot", "Fairy", "Shop", "Dig spot", "Business Scrub", "Item", "Gift", "Grass", "Cow",
};

<* A check drawn on a map: its world X and Z, on map `map_index` of MAP_VIEWS. *>
struct CheckMapSpot
{
	String location_name;
	ushort map_index;
	float x;
	float z;
	MapIconKind icon;
}

<* Why a check has no spot on any map. *>
enum UnplacedReason : char
{
	<* an event, an NPC's gift or a shop's: no stage actor holds it *>
	NO_POSITION,
	<* its area or dungeon has no map picture (Gerudo Training Ground, inside Ganon's Castle, Lake Hylia...) *>
	NO_MAP,
	<* it lies outside its area's picture *>
	OUTSIDE_PICTURE,
	<* it lies on the picture's see-through ground: a grotto or room the game keeps off the drawn map *>
	OFF_THE_DRAWN_MAP,
}

const String[4] UNPLACED_REASON_NAMES = {
	"no stage position", "no map of its area", "outside the area's picture", "off the drawn map (a grotto or room)",
};

<* A check with no spot, and why. *>
struct UnplacedCheck
{
	String location_name;
	UnplacedReason reason;
}

<* A point on a map picture: 0..1 from its left and top edges (outside 0..1: off the picture). *>
struct PicturePoint
{
	float x;
	float y;
}

<* Where world position (`world_x`, `world_z`) is on this view's picture. *>
fn PicturePoint MapView.picture_point(self, float world_x, float world_z)
{
	float view_tall = self.view_width / self.aspect;
	return {
		.x = 0.5f + (world_x - self.center_x) / self.view_width,
		.y = 0.5f + (world_z - self.center_z) / view_tall,
	};
}

<*
 How far height `y` is from this dungeon floor's range: 0 inside it (with FLOOR_TOLERANCE, as a chest on the floor
 counts), else the distance to its nearer end.
*>
fn float MapView.floor_distance(self, float y)
{
	float standing = y + FLOOR_TOLERANCE;
	if (standing >= self.floor_top) return standing - self.floor_top;
	if (standing < self.floor_bottom) return self.floor_bottom - standing;
	return 0;
}

<* The game is on a stage no map of `views` shows (a house, a grotto, a boss room, Gerudo Training Ground...). *>
excuse NO_MAP_OF_STAGE;

<*
 The map of `views` that shows stage `stage` (the game's current Banc's name: KokiriForest_Child,
 KakarikoVillage_Adult_Alternative, InsideTheDekuTree) for Link at height `y`: a field area's map for the stage's age
 (`childhood` when its name doesn't say), or a dungeon's floor whose height range holds `y` (else the nearest).
 NO_MAP_OF_STAGE when none does.
*>
fn usz? map_of_stage(MapView[] views, String stage, bool childhood, float y)
{
	String area = stage;
	if (area.ends_with("_Alternative")) area = area[:area.len - "_Alternative".len];
	bool child = childhood;
	if (area.ends_with("_Child"))
	{
		area = area[:area.len - "_Child".len];
		child = true;
	}
	else if (area.ends_with("_Adult"))
	{
		area = area[:area.len - "_Adult".len];
		child = false;
	}
	usz best = usz::max;
	float best_distance = float::inf;
	foreach (usz index, view : views)
	{
		if (view.area != area) continue;
		if (view.floor.len == 0)
		{
			if (view.age == BOTH || (view.age == CHILD) == child) return index;
			continue;
		}
		float distance = view.floor_distance(y);
		if (distance < best_distance)
		{
			best_distance = distance;
			best = index;
		}
	}
	if (best == usz::max) return NO_MAP_OF_STAGE~;
	return best;
}

<* True when the point is on the picture (its edges included). *>
fn bool PicturePoint.on_picture(self) => self.x >= 0 && self.x <= 1 && self.y >= 0 && self.y <= 1;

<* The name a player reads for a view: "Kokiri Forest (child)", "Deku Tree 1F". *>
fn String MapView.display_name(self, Allocator allocator)
{
	String area_name = readable_area_name(self.area);
	switch (self.age)
	{
		case CHILD: return string::format(allocator, "%s (child)", area_name);
		case ADULT: return string::format(allocator, "%s (adult)", area_name);
		case BOTH: return string::format(allocator, "%s %s", area_name, self.floor);
	}
}

<* Banc folder -> the area's name as players know it (the folder's own when it isn't listed). *>
fn String readable_area_name(String area)
{
	foreach (pair : READABLE_AREA_NAMES)
	{
		if (pair[0] == area) return pair[1];
	}
	return area;
}

const String[2][35] READABLE_AREA_NAMES @local = {
	{ "KokiriForest", "Kokiri Forest" }, { "LostWood", "Lost Woods" }, { "SacredForestMeadow", "Sacred Forest Meadow" },
	{ "HyruleField", "Hyrule Field" }, { "Market", "Market" }, { "HyruleCastle", "Hyrule Castle" },
	{ "GanonCastle", "Ganon's Castle (outside)" }, { "KakarikoVillage", "Kakariko Village" }, { "Graveyard", "Graveyard" },
	{ "DeathMountainTrail", "Death Mountain Trail" }, { "DeathMountainCrater", "Death Mountain Crater" },
	{ "GoronCity", "Goron City" }, { "ZoraRiver", "Zora's River" }, { "ZoraDomain", "Zora's Domain" },
	{ "ZoraFountain", "Zora's Fountain" }, { "LakeHylia", "Lake Hylia" }, { "LonLonRanch", "Lon Lon Ranch" },
	{ "GerudoValley", "Gerudo Valley" }, { "GerudoFortress", "Gerudo's Fortress" },
	{ "HountedWasteland", "Haunted Wasteland" }, { "DesertColossus", "Desert Colossus" },
	{ "InsideTheDekuTree", "Deku Tree" }, { "DodongoCavern", "Dodongo's Cavern" },
	{ "InsideJabuJabuBelly", "Jabu-Jabu's Belly" }, { "ForestTemple", "Forest Temple" }, { "FireTemple", "Fire Temple" },
	{ "WaterTemple", "Water Temple" }, { "ShadowTemple", "Shadow Temple" }, { "SpiritTemple", "Spirit Temple" },
	{ "BottomOfTheWell", "Bottom of the Well" }, { "IceCavern", "Ice Cavern" },
	{ "GerudoTrainingGround", "Gerudo Training Ground" }, { "InsideGanonCastle", "Ganon's Castle" },
	{ "CrumblingGanonCastle", "Ganon's Tower (collapse)" }, { "DreamWorld", "Dream World" },
};

<*
 A dungeon floor's name from its level: 0 is 1F, 1 is 2F, -1 is B1 (MapParam's MinFloor counts this way; the map
 pictures are named so: InsideTheDekuTree_B2_..., FireTemple_5F_...). In `allocator`.
*>
fn String floor_name(Allocator allocator, int level)
{
	if (level >= 0) return string::format(allocator, "%dF", level + 1);
	return string::format(allocator, "B%d", -level);
}

<*
 The icon for a check whose vanilla item is `vanilla` (an item key; dungeon items end in "@<Dungeon>") and whose
 category is `category`: what the item is when it says something about the check (a key, a Piece of Heart, a
 Skulltula token, a song), else what the check is (a chest, a pot, a shop shelf).
*>
fn MapIconKind icon_for(String vanilla, world::Category category)
{
	String item = vanilla;
	sz? at = vanilla.index_of_char('@');
	if (try at) item = vanilla[:at];
	switch (item)
	{
		case "Dungeon_SmallKey": return SMALL_KEY;
		case "Dungeon_BossKey": return BOSS_KEY;
		case "Dungeon_Map": return DUNGEON_MAP;
		case "Dungeon_Compass": return COMPASS;
		case "Heart_Piece": return HEART_PIECE;
		case "Heart_Container": return HEART_CONTAINER;
		case "Token_Gold": return SKULLTULA;
	}
	if (item.starts_with("Melody_")) return SONG;
	switch (category)
	{
		case CHEST: return CHEST;
		case GS: return SKULLTULA;
		case RUPEE: return RUPEE;
		case POT: return POT;
		case GRASS: return GRASS;
		case COW: return COW;
		// a tree's item lies at its foot once shaken loose
		case TREE: return ITEM;
		case FAIRY: return FAIRY;
		case FOUNTAIN_FAIRY: return FAIRY;
		case SHOP: return SHOP;
		case DIG: return DIG;
		case SCRUB: return SCRUB;
		case SONG: return SONG;
		case HEART_CONTAINER: return HEART_CONTAINER;
		case FREESTANDING: return ITEM;
		// a small rock (Rock Shuffle): its item lies in the world once the rock breaks
		case ROCK: return ITEM;
		default: return NPC;
	}
}

// ------------------------------------------------------------------------------------- reading the game's tables

const String MAP_MENU_INFO_FILE @local = "Game/MapMenuInfo/MapMenuInfo.game__ui__MapMenuInfo.bgyml";
const String MAP_CAPTURE_INFO_FILE @local = "Game/MapCaptureInfo/MapCaptureInfo.game__MapCaptureInfo.bgyml";
const String MAP_PARAM_FILE @local = "Banc/BancBasedResource/MapParam.byml.zs";
const String FIELD_PICTURE_FOLDER @local = "UI/CustomTex/Map/Field";
const String DUNGEON_PICTURE_FOLDER @local = "UI/CustomTex/Map/Dungeon";
<* The game's map pictures are this wide and tall (the field and the dungeon ones alike). *>
const float GAME_PICTURE_ASPECT = 2000.0f / 1440.0f;
<* A check this far above a floor's height (world units) still counts as on it: chests stand on the floor. *>
const float FLOOR_TOLERANCE = 1.0f;

<*
 One map view with what the table writer needs besides MapView: a dungeon floor's height range, and where the
 picture is drawn (its see-through parts are off the map), read the first time a check is tested on it.
*>
struct MapViewBuild @local
{
	MapView view;
	<* the game file of the picture (UI/CustomTex/Map/...bntx.zs) *>
	String picture_file;
	bool drawn_tried;
	<* the picture's alpha, DRAWN_CELL x DRAWN_CELL pixels per cell (the most opaque of each); empty when unreadable *>
	char[] drawn_cells;
	uint cells_wide;
	uint cells_high;
}

<* Pixels per side of a cell of MapViewBuild.drawn_cells. *>
const uint DRAWN_CELL @local = 4;
<* A pixel at least this opaque is drawn map. *>
const char DRAWN_ALPHA @local = 64;
<*
 How far (in cells: 12 pixels of the game's 2000) from a check the map may be drawn for the check to count as on it:
 a chest by a wall, a Skulltula on a ledge's edge.
*>
const int DRAWN_REACH_CELLS @local = 3;

<*
 True when the picture of `build` is drawn (not see-through) at `point` or within DRAWN_REACH_CELLS of it: a check
 on the see-through ground is in a grotto, house or shop the game keeps off the drawn map. A picture that can't be
 read counts as drawn everywhere. The cells are allocated with `allocator`; the full picture only for the test.
*>
fn bool MapViewBuild.drawn_near(&self, Allocator allocator, World* game_world, PicturePoint point)
{
	if (!self.drawn_tried)
	{
		self.drawn_tried = true;
		self.read_drawn_cells(allocator, game_world);
	}
	if (self.drawn_cells.len == 0) return true;
	int cell_x = (int)(point.x * self.cells_wide);
	int cell_y = (int)(point.y * self.cells_high);
	for (int y = cell_y - DRAWN_REACH_CELLS; y <= cell_y + DRAWN_REACH_CELLS; y++)
	{
		if (y < 0 || y >= (int)self.cells_high) continue;
		for (int x = cell_x - DRAWN_REACH_CELLS; x <= cell_x + DRAWN_REACH_CELLS; x++)
		{
			if (x < 0 || x >= (int)self.cells_wide) continue;
			if (self.drawn_cells[(usz)y * self.cells_wide + (usz)x] >= DRAWN_ALPHA) return true;
		}
	}
	return false;
}

<* Reads the picture's alpha into `drawn_cells` (left empty when the picture can't be read). *>
fn void MapViewBuild.read_drawn_cells(&self, Allocator allocator, World* game_world)
{
	zstd::Decompressed? unpacked = game_world.read_zs(mem, self.picture_file);
	if (catch unpacked) return;
	defer alloc::free(mem, unpacked.data.ptr);
	if ((bntx::texture_count(unpacked.data) ?? 0) == 0) return;
	bntx::Texture? texture = bntx::texture_at(unpacked.data, 0);
	if (catch texture) return;
	itemicons::Image? picture = mapimages::decode_astc_texture(mem, unpacked.data, texture);
	if (catch picture) return;
	defer picture.free(mem);
	self.cells_wide = (picture.width + DRAWN_CELL - 1) / DRAWN_CELL;
	self.cells_high = (picture.height + DRAWN_CELL - 1) / DRAWN_CELL;
	self.drawn_cells = alloc::new_array(allocator, char, (sz)self.cells_wide * self.cells_high);
	for (uint y = 0; y < picture.height; y++)
	{
		for (uint x = 0; x < picture.width; x++)
		{
			char alpha = picture.rgba[((usz)y * picture.width + x) * 4 + 3];
			usz cell = (usz)(y / DRAWN_CELL) * self.cells_wide + x / DRAWN_CELL;
			if (alpha > self.drawn_cells[cell]) self.drawn_cells[cell] = alpha;
		}
	}
}

<* An entry of MapCaptureInfo: its camera. *>
struct MapCamera @local
{
	bool has_camera;
	float x;
	float z;
	<* world units across the picture (MapCaptureInfo's Height) *>
	float width;
}

fn float float_in(Dict* dict, String key) @local => (float)(dict.get(key).as_float() ?? 0);

<* The MapCaptureInfo entry's camera at `index` of `captures` (has_camera false when it has none). *>
fn MapCamera camera_at(Array* captures, sz index) @local
{
	if (index >= captures.len()) return {};
	Dict*? entry = captures.items[index].as_dict();
	if (catch entry) return {};
	Dict*? position = entry.get_dict("CameraPos");
	if (catch position) return {};
	// Height: the picture's width in world units (see the top of the file)
	float width = float_in(entry, "Height");
	if (width <= 0) return {};
	return { .has_camera = true, .x = float_in(position, "X"), .z = float_in(position, "Z"), .width = width };
}

<* "KokiriForest_Child" -> "KokiriForest" (a Banc name without its age). *>
fn String banc_folder_of(String banc_name) @local
{
	if (banc_name.ends_with("_Child")) return banc_name[:banc_name.len - "_Child".len];
	if (banc_name.ends_with("_Adult")) return banc_name[:banc_name.len - "_Adult".len];
	return banc_name;
}

<* The age a stage file is for, by its name (KokiriForest_Child_Static.bcett.byml.zs); BOTH when it doesn't say. *>
fn MapAge stage_file_age(String rel) @local
{
	if (rel.contains("_Child_")) return CHILD;
	if (rel.contains("_Adult_")) return ADULT;
	return BOTH;
}

<*
 The views of the game's maps: every field picture of MapMenuInfo with its entry's camera, and every floor of each
 dungeon (MapParam) with the dungeon's camera, when the picture exists in the game's files. In `allocator`.
*>
fn List{MapViewBuild}? read_map_views(Allocator allocator, World* game_world) @local
{
	List{MapViewBuild} views;
	views.init(allocator);
	char[] menu_bytes = game_world.files.read(allocator, MAP_MENU_INFO_FILE)!;
	char[] capture_bytes = game_world.files.read(allocator, MAP_CAPTURE_INFO_FILE)!;
	zstd::Decompressed map_param_file = game_world.read_zs(allocator, MAP_PARAM_FILE)!;
	Array* menu = byml::load_dict(allocator, menu_bytes).get_array("MapMenuParamArray")!;
	Array* captures = byml::load_dict(allocator, capture_bytes).get_array("MapCaptureParamArray")!;
	Dict* map_param = byml::load_dict(allocator, map_param_file.data)!;

	// LocationName -> its entry's index, for the field pictures' cameras
	String[] location_names = alloc::new_array(allocator, String, menu.len());
	foreach (index, entry_value : menu.items) location_names[index] = entry_value.as_dict().get_string("LocationName") ?? "";

	foreach (index, entry_value : menu.items)
	{
		Dict* entry = entry_value.as_dict()!;
		String location_name = location_names[index];
		bool is_dungeon = false;
		if ((sz)index < captures.len())
		{
			if (try capture = captures.items[index].as_dict()) is_dungeon = (capture.get("IsDungeon") ?? byml::bool_value(false)).is_truthy();
		}
		if (is_dungeon)
		{
			MapCamera camera = camera_at(captures, (sz)index);
			if (!camera.has_camera) continue;
			Dict*? dungeon = map_param.get_dict(location_name);
			if (catch dungeon) continue;
			int min_floor = (int)(dungeon.get_int("MinFloor") ?? 0);
			Array* floors = dungeon.get_array("Floor") ?? byml::array_create(allocator);
			foreach (floor_index, floor_value : floors.items)
			{
				Dict*? floor = floor_value.as_dict();
				if (catch floor) continue;
				String floor_label = floor_name(allocator, min_floor + (int)floor_index);
				String image_name = mapimages::dungeon_floor_image_name(allocator, location_name, floor_label);
				float top = float::inf;
				if ((sz)floor_index + 1 < floors.len()) top = float_in(floors.items[floor_index + 1].as_dict()!, "TransY");
				String picture_file = dungeon_floor_picture_file(allocator, game_world, location_name, floor_label);
				if (picture_file.len == 0) continue;
				views.push({
					.picture_file = picture_file,
					.view = {
						.image_name = image_name, .area = location_name, .age = BOTH, .floor = floor_label,
						.center_x = camera.x, .center_z = camera.z, .view_width = camera.width, .aspect = GAME_PICTURE_ASPECT,
						.floor_bottom = float_in(floor, "TransY"), .floor_top = top,
					},
				});
			}
			continue;
		}
		Array* banc_names = entry.get_array("BancName") ?? byml::array_create(allocator);
		Array* texture_names = entry.get_array("TextureName") ?? byml::array_create(allocator);
		for (sz age_index = 0; age_index < 2 && age_index < texture_names.len() && age_index < banc_names.len(); age_index++)
		{
			String texture = texture_names.items[age_index].as_string() ?? "";
			if (texture.len == 0) continue;
			// the camera of the entry the picture is named after (GanonCastle_Adult_00: GanonCastle's)
			sz camera_index = (sz)index;
			foreach (other_index, other_name : location_names)
			{
				if (other_name.len > 0 && texture.starts_with(other_name) && texture[other_name.len] == '_') camera_index = (sz)other_index;
			}
			MapCamera camera = camera_at(captures, camera_index);
			if (!camera.has_camera) continue;
			String picture_file = string::format(allocator, "%s/%s.bntx.zs", FIELD_PICTURE_FOLDER, texture);
			if (!game_world.files.exists(picture_file)) continue;
			bool already_listed = false;
			foreach (&listed : views) already_listed = already_listed || listed.view.image_name == texture;
			if (already_listed) continue;
			views.push({
				.picture_file = picture_file,
				.view = {
					.image_name = texture, .area = banc_folder_of(banc_names.items[age_index].as_string() ?? ""),
					.age = age_index == 0 ? CHILD : ADULT, .floor = "",
					.center_x = camera.x, .center_z = camera.z, .view_width = camera.width, .aspect = GAME_PICTURE_ASPECT,
				},
			});
		}
	}
	return views;
}

<*
 The game file of dungeon `dungeon`'s floor `floor`'s picture (its first state, as game/mapimages keeps), or "" when
 the game has none. In `allocator`.
*>
fn String dungeon_floor_picture_file(Allocator allocator, World* game_world, String dungeon, String floor) @local => @pool()
{
	String[] names = game_world.files.list_dir(tmem, DUNGEON_PICTURE_FOLDER) ?? (String[]){};
	String prefix = string::tformat("%s_%s_", dungeon, floor);
	foreach (name : names)
	{
		if (name.starts_with(prefix) && name.ends_with("_Main.bntx.zs")) return string::format(allocator, "%s/%s", DUNGEON_PICTURE_FOLDER, name);
	}
	return "";
}

// ----------------------------------------------------------------------------------------------- the table

<* The table: every map view, every check's spots, and the checks with none. *>
struct MapTable
{
	List{MapView} views;
	List{CheckMapSpot} spots;
	List{UnplacedCheck} unplaced;
	List{ShopRoom} shop_rooms;
}

// ----------------------------------------------------------------------------------------------------- shop rooms

<*
 A shop's room (Items Shuffled Per Shop): where its shelves stand in its area's stage. The overlay marks a shop's
 shelves seen while Link is in its room (core/seedchecklist_shops.c3). A shop has no stage of its own: its room is in
 its town's stage (game/world's shops), so the room is told by the stage and by how near Link is to the shelves.
*>
struct ShopRoom
{
	<* the shop's name, as its shelves' check names start ("Kokiri Shop", "Market Bazaar") *>
	String shop_name;
	<* the Banc folder of its stage ("KokiriForest"): Link's stage name ("KokiriForest_Child") starts with it *>
	String area;
	<* the middle of its shelves (world units, the stages' Translate) *>
	float x;
	float y;
	float z;
	<* how far from the middle counts as inside: its farthest shelf and SHOP_ROOM_MARGIN *>
	float radius;
}

<* A shelf's position and the room (an index of shop_rooms_of's list) it is in. *>
struct ShelfOfRoom @local
{
	usz room_index;
	double[3] pos;
}

<* metres past the farthest shelf that still count as in the shop: the counter and the floor before it. No more: the
   Market Bazaar's and the Potion Shop's shelves are 10 metres apart, and their rooms mustn't overlap *>
const float SHOP_ROOM_MARGIN = 3.0f;

<* Is Link, at (`x`, `y`, `z`) in stage `stage` ("Market_Child"), in this shop's room? *>
fn bool ShopRoom.holds(&self, String stage, float x, float y, float z)
{
	if (stage.len <= self.area.len || !stage.starts_with(self.area) || stage[self.area.len] != '_') return false;
	float dx = x - self.x;
	float dy = y - self.y;
	float dz = z - self.z;
	return dx * dx + dy * dy + dz * dz <= self.radius * self.radius;
}

<*
 The shops' rooms of scanned game `game_world`: each shop's shelves (its checks' stage actors, found among the scan's
 shelves by their hash) give its middle and its reach. In `allocator`.
*>
fn List{ShopRoom} shop_rooms_of(Allocator allocator, World* game_world)
{
	List{ShopRoom} rooms;
	rooms.init(allocator);
	// every shelf's position, with its room
	List{ShelfOfRoom} shelves;
	shelves.init(allocator);
	foreach (&location : game_world.locations)
	{
		if (location.kind != SHOP || location.shop.len == 0 || !location.has_region()) continue;
		usz room_index = usz::max;
		foreach (usz index, room : rooms)
		{
			if (room.shop_name == location.shop) room_index = index;
		}
		if (room_index == usz::max)
		{
			room_index = (usz)rooms.len();
			rooms.push({ .shop_name = location.shop, .area = location.region });
		}
		foreach (reference : location.stage_refs)
		{
			foreach (shelf : game_world.shelves)
			{
				if (shelf.hash == reference.hash && shelf.folder == location.region) shelves.push({ room_index, shelf.pos });
			}
		}
	}
	foreach (usz room_index, &room : rooms)
	{
		usz shelf_count = 0;
		double[3] middle;
		foreach (shelf : shelves)
		{
			if (shelf.room_index != room_index) continue;
			shelf_count++;
			for (usz axis = 0; axis < 3; axis++) middle[axis] += shelf.pos[axis];
		}
		if (shelf_count == 0) continue;
		for (usz axis = 0; axis < 3; axis++) middle[axis] /= shelf_count;
		double farthest = 0;
		foreach (shelf : shelves)
		{
			if (shelf.room_index != room_index) continue;
			double sum = 0;
			for (usz axis = 0; axis < 3; axis++) sum += (shelf.pos[axis] - middle[axis]) * (shelf.pos[axis] - middle[axis]);
			farthest = math::max(farthest, math::sqrt(sum));
		}
		room.x = (float)middle[0];
		room.y = (float)middle[1];
		room.z = (float)middle[2];
		room.radius = (float)farthest + SHOP_ROOM_MARGIN;
	}
	return rooms;
}

<*
 Works out the map table of scanned game `game_world` (see the top of this file). Everything is allocated with
 `allocator` (an arena: nothing is freed one by one).
*>
fn MapTable? build_map_table(Allocator allocator, World* game_world)
{
	List{MapViewBuild} builds = read_map_views(allocator, game_world)!;
	MapTable table;
	table.views.init(allocator);
	table.spots.init(allocator);
	table.unplaced.init(allocator);
	foreach (&build : builds) table.views.push(build.view);
	table.shop_rooms = shop_rooms_of(allocator, game_world);

	foreach (&location : game_world.locations)
	{
		if (location.stage_refs.len == 0 || !location.has_region())
		{
			table.unplaced.push({ .location_name = location.name, .reason = NO_POSITION });
			continue;
		}
		String area = location.has_dungeon() ? location.dungeon : location.region;
		float x = (float)location.pos[0];
		float y = (float)location.pos[1];
		float z = (float)location.pos[2];
		MapIconKind icon = icon_for(game_world.items.name(location.vanilla), location.category);
		bool child = false;
		bool adult = false;
		foreach (reference : location.stage_refs)
		{
			switch (stage_file_age(reference.rel))
			{
				case CHILD: child = true;
				case ADULT: adult = true;
				case BOTH:
					child = true;
					adult = true;
			}
		}
		bool area_has_map = false;
		bool inside_picture = false;
		usz spot_count = 0;
		// a dungeon's floors, the floor by height first, then the others nearest first (a check on a ledge the game
		// draws on another floor); field maps: each age's view the check is in
		List{sz} candidates;
		candidates.init(allocator);
		foreach (view_index, &build : builds)
		{
			if (build.view.area != area) continue;
			area_has_map = true;
			switch (build.view.age)
			{
				case CHILD: if (child) candidates.push(view_index);
				case ADULT: if (adult) candidates.push(view_index);
				case BOTH: candidates.push(view_index);
			}
		}
		if (location.has_dungeon()) sort_floors_by_nearness(candidates.array_view(), builds.array_view(), y);
		foreach (view_index : candidates)
		{
			MapViewBuild* build = &builds[view_index];
			PicturePoint point = build.view.picture_point(x, z);
			if (!point.on_picture()) continue;
			inside_picture = true;
			if (!build.drawn_near(allocator, game_world, point)) continue;
			table.spots.push({ .location_name = location.name, .map_index = (ushort)view_index, .x = x, .z = z, .icon = icon });
			spot_count++;
			// a dungeon check is on one floor only
			if (build.view.age == BOTH) break;
		}
		if (spot_count > 0) continue;
		UnplacedReason reason = OFF_THE_DRAWN_MAP;
		if (!inside_picture) reason = OUTSIDE_PICTURE;
		if (!area_has_map) reason = NO_MAP;
		table.unplaced.push({ .location_name = location.name, .reason = reason });
	}
	return table;
}

<*
 Orders dungeon floor views `candidates` (indexes of `builds`) for a check at height `y`: the floor it stands on
 first (the highest whose height is at or below it, else the lowest), then the others by how far their heights are.
*>
fn void sort_floors_by_nearness(sz[] candidates, MapViewBuild[] builds, float y) @local
{
	// insertion sort: a dungeon has at most 7 floors
	for (usz i = 1; i < candidates.len; i++)
	{
		for (usz j = i; j > 0 && floor_distance(builds[candidates[j]], y) < floor_distance(builds[candidates[j - 1]], y); j--)
		{
			@swap(candidates[j], candidates[j - 1]);
		}
	}
}

<* How far height `y` is from a build's floor range (MapView.floor_distance). *>
fn float floor_distance(MapViewBuild build, float y) @local => build.view.floor_distance(y);

<* A String as a C3 string literal ("..." with \ and " escaped). *>
fn void append_c3_string(DString* out, String text) @local
{
	out.append('"');
	foreach (character : text)
	{
		if (character == '"' || character == '\\') out.append('\\');
		out.append(character);
	}
	out.append('"');
}

<* The source of game/map_check_positions.c3 for `table`. *>
fn void append_table_source(DString* out, MapTable* table)
{
	out.append("// Generated by `goggles_cli map-table <game> src/game/map_check_positions.c3` (game/map_layout's write_map_table):\n");
	out.append("// do not edit by hand. Where the numbers come from: the top of src/game/map_layout.c3 (MapMenuInfo,\n");
	out.append("// MapCaptureInfo and MapParam for the maps; each check's stage actor's Translate for its X and Z).\n");
	out.append("module goggles::game::map_check_positions;\n");
	out.append("import goggles::game::map_layout;\n\n");

	out.appendf("<* The maps: field areas by age, dungeons by floor (%d). *>\n", table.views.len());
	out.appendf("const MapView[%d] MAP_VIEWS = {\n", table.views.len());
	foreach (view : table.views)
	{
		out.append("\t{ .image_name = ");
		append_c3_string(out, view.image_name);
		out.append(", .area = ");
		append_c3_string(out, view.area);
		out.appendf(", .age = %s, .floor = ", view.age);
		append_c3_string(out, view.floor);
		out.appendf(", .center_x = %.1ff, .center_z = %.1ff, .view_width = %.1ff, .aspect = %.6ff",
			view.center_x, view.center_z, view.view_width, view.aspect);
		if (view.floor.len > 0)
		{
			out.appendf(", .floor_bottom = %.2ff, .floor_top = ", view.floor_bottom);
			if (view.floor_top == float::inf)
			{
				out.append("float::inf");
			}
			else
			{
				out.appendf("%.2ff", view.floor_top);
			}
		}
		out.append(" },\n");
	}
	out.append("};\n\n");

	out.appendf("<* Each check's place on a map: its world X and Z, on MAP_VIEWS[map_index] (%d). *>\n", table.spots.len());
	out.appendf("const CheckMapSpot[%d] CHECK_MAP_SPOTS = {\n", table.spots.len());
	foreach (spot : table.spots)
	{
		out.append("\t{ ");
		append_c3_string(out, spot.location_name);
		out.appendf(", %d, %.2ff, %.2ff, %s },\n", spot.map_index, spot.x, spot.z, spot.icon);
	}
	out.append("};\n\n");

	out.appendf("<* The checks with no place on any map, and why (%d). *>\n", table.unplaced.len());
	out.appendf("const UnplacedCheck[%d] UNPLACED_CHECKS = {\n", table.unplaced.len());
	foreach (unplaced : table.unplaced)
	{
		out.append("\t{ ");
		append_c3_string(out, unplaced.location_name);
		out.appendf(", %s },\n", unplaced.reason);
	}
	out.append("};\n\n");

	out.appendf("<* The shops' rooms: the middle of each shop's shelves and how far from it is inside (%d). *>\n", table.shop_rooms.len());
	out.appendf("const ShopRoom[%d] SHOP_ROOMS = {\n", table.shop_rooms.len());
	foreach (room : table.shop_rooms)
	{
		out.append("\t{ .shop_name = ");
		append_c3_string(out, room.shop_name);
		out.append(", .area = ");
		append_c3_string(out, room.area);
		out.appendf(", .x = %.2ff, .y = %.2ff, .z = %.2ff, .radius = %.2ff },\n", room.x, room.y, room.z, room.radius);
	}
	out.append("};\n");
}

<* Writes the source of game/map_check_positions.c3 for scanned game `game_world` into file `path`. *>
fn void? write_map_table(Allocator allocator, World* game_world, String path)
{
	DynamicArenaAllocator arena;
	arena.init(allocator, 1024 * 1024);
	defer arena.free();
	MapTable table = build_map_table(&arena, game_world)!;
	DString out;
	out.init(&arena, 512 * 1024);
	append_table_source(&out, &table);
	fs::write_all(path, out.str_view())!;
}
