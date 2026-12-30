<*
 The companion Longshot script mod of the overlay's equipment radial menu (src/overlay/radial_equipment.c3): how it is
 installed into a Longshot Nightly profile, and how the overlay hands it a request to equip.

 Why a mod (checked in Longshot nightly-1753's source, December 2026): equipping goes through Longshot's ModAPI
 (longshot/items: `setEquipment`, `selectNativeItem`), and only Longshot's JavaScript script mods can call it. A script
 mod can read its own folder's files with longshot/files, which needs no permission and reads a file as it is on disk
 now. So the overlay writes each request into the mod's folder, and the mod reads it (every 0.1 s) and equips.

 The mod's own files are in src/platform/longshot_equip_mod/ (mod.toml and dist/main.js), built into the program with
 `$embed`, and Install to game writes them into <profile>/mods/<RADIAL_MOD_FOLDER_NAME>. Where the request goes and
 why (Longshot reloads a script mod when its files change, and a reload undoes its unsaved gear changes; its watch
 skips the mod's src/ folder when the entry is in another folder): src/request.json, next to nothing else the watch
 reads. The mod asks for "state.write" ("Can change your game and what gets saved"): Longshot asks the player once.
*>
module goggles::platform::longshot_radial_mod;
import std::core::dstring;
import goggles::core::fs, goggles::platform::longshot;

<* The mod's folder in a profile's mods folder. Not a seed's name (GoT_ / GogglesOfTruth_), so no seed switch touches it. *>
const String RADIAL_MOD_FOLDER_NAME = "Goggles-Radial-Menu";
<* Its id: the "id" of its mod.toml, which profile.json's entry must name. *>
const String RADIAL_MOD_ID = "local/goggles-of-truth-radial";
<* The request file, relative to the mod's folder (dist/main.js reads the same path). *>
const String REQUEST_FILE_PATH = "src/request.json";
<* Whether the radial menu shows (menu_state_text), relative to the mod's folder: the mod holds the camera still while
   it does. In src/ for the same reason as the request. *>
const String MENU_STATE_FILE_PATH = "src/menu.json";

<* The mod's files, relative to its folder, as they are written. *>
struct RadialModFile
{
	String relative_path;
	String text;
}

const RadialModFile[] RADIAL_MOD_FILES = {
	{ "mod.toml", $embed("longshot_equip_mod/mod.toml") },
	{ "dist/main.js", $embed("longshot_equip_mod/dist/main.js") },
};

<* The mod's folder for mods folder `mods_folder`. In `allocator`. *>
fn String mod_folder_in(Allocator allocator, String mods_folder)
	=> fs::join(allocator, mods_folder, RADIAL_MOD_FOLDER_NAME);

<* Is the mod in `mods_folder` (its manifest there)? *>
fn bool is_installed(String mods_folder) => @pool()
{
	return fs::is_file(fs::join(tmem, mod_folder_in(tmem, mods_folder), "mod.toml"));
}

<*
 Writes the mod into Longshot Nightly profile `profile_folder` (<data>/profiles/<id>) and switches it on in its
 profile.json, as Longshot's own `mod enable` would (a mod the list doesn't name starts off). A file already as it
 should be isn't written again: a changed script reloads the mod in a running game. Faults: the fs fault of a failed
 write.
*>
fn void? install_into_profile(String profile_folder) => @pool()
{
	String mods_folder = fs::join(tmem, profile_folder, "mods");
	String mod_folder = mod_folder_in(tmem, mods_folder);
	foreach (file : RADIAL_MOD_FILES)
	{
		String path = fs::join(tmem, mod_folder, file.relative_path);
		if (try current = fs::read_all(tmem, path))
		{
			if ((String)current == file.text) continue;
		}
		fs::make_path(fs::dirname(path))!;
		fs::write_atomic(path, file.text)!;
	}
	fs::make_path(fs::join(tmem, mod_folder, "src"))!;
	// false (a profile.json that can't be read, nothing written): the files are there, and Longshot's Mods tab can
	// switch the mod on, so Install to game still goes on
	bool switched_on = longshot::switch_mod_on_in_profile(profile_folder, RADIAL_MOD_FOLDER_NAME, RADIAL_MOD_ID)!;
	(void)switched_on;
}

<* What a request asks the mod to do. *>
enum RadialRequestKind : char (String name)
{
	<* items.setEquipment(slot, item): sword, shield, tunic, accessory (Lens, masks) or boots *>
	EQUIP { "equip" },
	<* items.selectNativeItem(item): the item on the Quick Select button *>
	QUICK_SELECT_ITEM { "item" },
	<* world.travel(the map Link is on): the area loads again, as through its first entrance (the overlay's debug-only
	   Developer button, for testing what comes back on a reload: a pot's item not taken). No slot or item. *>
	RESET_AREA { "reset_area" },
}

<*
 The request file's text: `{"seq":<seq>,"kind":"equip","slot":"boots","item":"Armor_Adult_HoverBoot"}` (no "slot" for
 a Quick Select item or an area reset, whose "item" is ""). `seq` must be bigger than the last request's: the mod carries out only a request newer than the
 one it saw last. In `allocator`.
*>
fn String request_text(Allocator allocator, ulong seq, RadialRequestKind kind, String slot, String actor_name) => @pool()
{
	DString text = dstring::temp_with_capacity(128);
	text.appendf("{\"seq\":%d,\"kind\":", seq);
	longshot::append_json_string(&text, kind.name);
	if (kind == EQUIP)
	{
		text.append(",\"slot\":");
		longshot::append_json_string(&text, slot);
	}
	text.append(",\"item\":");
	longshot::append_json_string(&text, actor_name);
	text.append("}\n");
	return text.copy_str(allocator);
}

<*
 Hands request `text` (request_text) to the mod in `mods_folder`: written through a temporary file in src/ and renamed
 into place, so the mod never reads half of it. Faults: the fs fault of a failed write.
*>
fn void? write_request(String mods_folder, String text) => @pool()
{
	String request_path = fs::join(tmem, mod_folder_in(tmem, mods_folder), REQUEST_FILE_PATH);
	fs::make_path(fs::dirname(request_path))!;
	fs::write_atomic(request_path, text)!;
}

<*
 The menu state file's text: `{"beat":<beat>,"open":true,"by":"keyboard"}` ("controller" when a controller combo
 opened it; "open":false when it closed). While the menu shows the overlay writes it again every half second with the
 next `beat`: a beat that stops (the overlay or the game window gone) lets the mod give the camera back by itself.
 In `allocator`.
*>
fn String menu_state_text(Allocator allocator, ulong beat, bool open, bool opened_by_keyboard)
{
	return string::format(allocator, "{\"beat\":%d,\"open\":%s,\"by\":\"%s\"}\n", beat, open ? "true" : "false",
		opened_by_keyboard ? "keyboard" : "controller");
}

<* Hands menu state `text` (menu_state_text) to the mod in `mods_folder`, as write_request does. *>
fn void? write_menu_state(String mods_folder, String text) => @pool()
{
	String state_path = fs::join(tmem, mod_folder_in(tmem, mods_folder), MENU_STATE_FILE_PATH);
	fs::make_path(fs::dirname(state_path))!;
	fs::write_atomic(state_path, text)!;
}
