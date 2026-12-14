<*
 Packs the Archipelago world (apworld/goggles_of_truth, docs/ARCHIPELAGO.md step 3) into
 build/archipelago/goggles_of_truth.apworld, with the world data the randomizer exported inside it
 (data/world_data.json). Put the .apworld in Archipelago's custom_worlds folder.

 Run it from the project folder:

     c3c compile-run --output-dir build scripts/build_apworld.c3

 The world data comes from build/archipelago/world_data.json (the C3 tests write it: test/archipelago) unless another
 file is given after `--`, such as the one the Debug window's Archipelago tab exports:

     c3c compile-run --output-dir build scripts/build_apworld.c3 -- "<program folder>/archipelago/world_data.json"

 An .apworld is a zip whose one top folder is the world's package. The files are stored (no compression): Archipelago
 reads stored zips as well as compressed ones, and a stored zip needs no compression library here.
*>
module build_apworld;
import std::io, std::io::file, std::io::path, std::hash::crc32, std::collections::list;

const String PACKAGE_FOLDER = "apworld/goggles_of_truth";
const String PACKAGE_NAME = "goggles_of_truth";
const String DEFAULT_WORLD_DATA = "build/archipelago/world_data.json";
const String OUTPUT_FOLDER = "build/archipelago";
const String OUTPUT_FILE = "build/archipelago/goggles_of_truth.apworld";
<* The package's own files (a fixed list, so nothing stray such as __pycache__ goes in). *>
const String[] PACKAGE_FILES = { "__init__.py", "data.py", "rules.py", "options.py", "archipelago.json" };

excuse MISSING_FILE;

struct ZipEntry
{
	String name;
	uint crc;
	uint size;
	uint offset;
}

fn void put_u16(List{char}* out, uint value)
{
	out.push((char)value);
	out.push((char)(value >> 8));
}
fn void put_u32(List{char}* out, uint value)
{
	put_u16(out, value & 0xFFFF);
	put_u16(out, value >> 16);
}

<* Adds `data` as the stored file `name` (local header and data); its central directory entry is kept in `entries`. *>
fn void add_stored_file(List{char}* out, List{ZipEntry}* entries, String name, char[] data)
{
	ZipEntry entry = { .name = name, .crc = crc32::hash(data), .size = (uint)data.len, .offset = (uint)out.len() };
	put_u32(out, 0x04034b50);
	put_u16(out, 20); // version needed: 2.0
	put_u16(out, 0x0800); // the name is UTF-8
	put_u16(out, 0); // stored
	put_u16(out, 0); // time
	put_u16(out, 0x21); // date: 1980-01-01
	put_u32(out, entry.crc);
	put_u32(out, entry.size);
	put_u32(out, entry.size);
	put_u16(out, (uint)name.len);
	put_u16(out, 0);
	foreach (c : name) out.push(c);
	foreach (c : data) out.push(c);
	entries.push(entry);
}

fn void add_central_directory(List{char}* out, List{ZipEntry}* entries)
{
	uint start = (uint)out.len();
	foreach (entry : *entries)
	{
		put_u32(out, 0x02014b50);
		put_u16(out, 20); // made by: 2.0
		put_u16(out, 20);
		put_u16(out, 0x0800);
		put_u16(out, 0);
		put_u16(out, 0);
		put_u16(out, 0x21);
		put_u32(out, entry.crc);
		put_u32(out, entry.size);
		put_u32(out, entry.size);
		put_u16(out, (uint)entry.name.len);
		put_u16(out, 0); // extra
		put_u16(out, 0); // comment
		put_u16(out, 0); // disk
		put_u16(out, 0); // internal attributes
		put_u32(out, 0); // external attributes
		put_u32(out, entry.offset);
		foreach (c : entry.name) out.push(c);
	}
	uint size = (uint)out.len() - start;
	put_u32(out, 0x06054b50);
	put_u16(out, 0);
	put_u16(out, 0);
	put_u16(out, (uint)entries.len());
	put_u16(out, (uint)entries.len());
	put_u32(out, size);
	put_u32(out, start);
	put_u16(out, 0);
}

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
	List{char} out;
	out.tinit();
	List{ZipEntry} entries;
	entries.tinit();
	foreach (name : PACKAGE_FILES)
	{
		char[]? data = load_file(string::tformat("%s/%s", PACKAGE_FOLDER, name));
		if (catch data) return 1;
		add_stored_file(&out, &entries, string::tformat("%s/%s", PACKAGE_NAME, name), data);
	}
	char[]? world_data = load_file(world_data_path);
	if (catch world_data)
	{
		io::eprintn("build_apworld: export the world data first (the Archipelago tab, or `c3c test` for build/archipelago/world_data.json)");
		return 1;
	}
	add_stored_file(&out, &entries, string::tformat("%s/data/world_data.json", PACKAGE_NAME), world_data);
	add_central_directory(&out, &entries);
	path::mkdir(OUTPUT_FOLDER, recursive: true) ?? false;
	if (catch file::save(OUTPUT_FILE, out.array_view()))
	{
		io::eprintfn("build_apworld: %s couldn't be written", OUTPUT_FILE);
		return 1;
	}
	io::printfn("Wrote %s (%d files, world data from %s)", OUTPUT_FILE, entries.len(), world_data_path);
	return 0;
}
