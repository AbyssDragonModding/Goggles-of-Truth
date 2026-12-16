<*
 Packs the Archipelago world (apworld/goggles_of_truth, docs/ARCHIPELAGO.md step 3) into
 build/archipelago/goggles_of_truth.apworld, with the world data the randomizer exported inside it
 (data/world_data.json). Put the .apworld in Archipelago's custom_worlds folder. (The Debug window's Archipelago tab
 writes the same file itself: Make Player File and Install Into Archipelago.)

 Run it from the project folder:

     c3c compile-run -D GOGGLES_ARCHIPELAGO --output-dir build scripts/build_apworld.c3 src/archipelago/apworld_package.c3

 The world data comes from build/archipelago/world_data.json (the C3 tests write it: test/archipelago) unless another
 file is given after `--`, such as the one the Debug window's Archipelago tab exports:

     c3c compile-run -D GOGGLES_ARCHIPELAGO --output-dir build scripts/build_apworld.c3 src/archipelago/apworld_package.c3 -- "<program folder>/archipelago/world_data.json"

 The packing is goggles::archipelago::apworld_package; this script reads the package's files from apworld/ on disk, so
 it packs Python edits without rebuilding anything else.
*>
module build_apworld;
import std::io, std::io::file, std::io::path, std::collections::list;
import goggles::archipelago::apworld_package;

const String PACKAGE_FOLDER = "apworld/goggles_of_truth";
const String DEFAULT_WORLD_DATA = "build/archipelago/world_data.json";
const String OUTPUT_FOLDER = "build/archipelago";
const String OUTPUT_FILE = "build/archipelago/goggles_of_truth.apworld";

excuse MISSING_FILE;

fn char[]? load_file(String file_path)
{
	char[]? bytes = file::load_temp(file_path);
	if (catch bytes)
	{
		io::eprintfn("build_apworld: %s couldn't be read", file_path);
		return MISSING_FILE~;
	}
	return bytes;
}

fn int main(String[] arguments)
{
	String world_data_path = arguments.len > 1 ? arguments[1] : DEFAULT_WORLD_DATA;
	List{PackageFile} package_files;
	package_files.tinit();
	foreach (built_in : apworld_package::PACKAGE_FILES)
	{
		// the same files as the program's, read from disk
		char[]? data = load_file(string::tformat("%s/%s", PACKAGE_FOLDER, built_in.name));
		if (catch data) return 1;
		package_files.push({ .name = built_in.name, .data = data });
	}
	char[]? world_data = load_file(world_data_path);
	if (catch world_data)
	{
		io::eprintn("build_apworld: export the world data first (the Archipelago tab, or `c3c test` for build/archipelago/world_data.json)");
		return 1;
	}
	char[] packed = apworld_package::pack(tmem, package_files.array_view(), world_data);
	path::mkdir(OUTPUT_FOLDER, recursive: true) ?? false;
	if (catch file::save(OUTPUT_FILE, packed))
	{
		io::eprintfn("build_apworld: %s couldn't be written", OUTPUT_FILE);
		return 1;
	}
	io::printfn("Wrote %s (%d files, world data from %s)", OUTPUT_FILE, package_files.len() + 1, world_data_path);
	return 0;
}
