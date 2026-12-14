// The Archipelago world of this game as an .apworld file: the Python package apworld/goggles_of_truth (built into the
// program with $embed) and a world data file (archipelago/world_data.c3), packed together. Archipelago loads it from its
// custom_worlds folder (docs/ARCHIPELAGO.md, "The apworld").
//
// The window's Archipelago tab writes it next to the player file and puts it into Archipelago (Install Into
// Archipelago); scripts/build_apworld.c3 writes it for developers from the files on disk.
//
// An .apworld is a zip whose one top folder is the world's package. The files are stored (no compression): Archipelago
// reads stored zips as well as compressed ones, and a stored zip needs no compression library.
module goggles::archipelago::apworld_package @feat(GOGGLES_ARCHIPELAGO);
import std::hash::crc32, std::collections::list;

<* The .apworld's file name (and its package's name: Archipelago expects both to match). *>
const String FILE_NAME = "goggles_of_truth.apworld";
const String PACKAGE_NAME = "goggles_of_truth";
<* Where the package keeps the world data (apworld/goggles_of_truth/data.py reads it from there). *>
const String WORLD_DATA_PATH = "data/world_data.json";

<* One file of the package: its name inside the package folder and its bytes. *>
struct PackageFile
{
	String name;
	char[] data;
}

<* The package's own files, as built into the program (a fixed list, so nothing stray such as __pycache__ goes in). *>
const PackageFile[] PACKAGE_FILES = {
	{ "__init__.py", $embed("../../apworld/goggles_of_truth/__init__.py") },
	{ "data.py", $embed("../../apworld/goggles_of_truth/data.py") },
	{ "rules.py", $embed("../../apworld/goggles_of_truth/rules.py") },
	{ "options.py", $embed("../../apworld/goggles_of_truth/options.py") },
	{ "archipelago.json", $embed("../../apworld/goggles_of_truth/archipelago.json") },
};

<* A stored file's central directory entry. *>
struct ZipEntry @local
{
	String name;
	uint crc;
	uint size;
	uint offset;
}

<*
 The .apworld of `package_files` (each put under the package folder) and `world_data` (at WORLD_DATA_PATH), in
 `allocator`. Pass PACKAGE_FILES for the package built into the program.
*>
fn char[] pack(Allocator allocator, PackageFile[] package_files, char[] world_data) => @pool()
{
	List{char} out;
	out.init(allocator);
	List{ZipEntry} entries;
	entries.tinit();
	foreach (file : package_files)
	{
		add_stored_file(&out, &entries, string::tformat("%s/%s", PACKAGE_NAME, file.name), file.data);
	}
	add_stored_file(&out, &entries, string::tformat("%s/%s", PACKAGE_NAME, WORLD_DATA_PATH), world_data);
	add_central_directory(&out, &entries);
	return out.array_view();
}

fn void put_u16(List{char}* out, uint value) @local
{
	out.push((char)value);
	out.push((char)(value >> 8));
}

fn void put_u32(List{char}* out, uint value) @local
{
	put_u16(out, value & 0xFFFF);
	put_u16(out, value >> 16);
}

<* Adds `data` as the stored file `name` (local header and data); its central directory entry is kept in `entries`. *>
fn void add_stored_file(List{char}* out, List{ZipEntry}* entries, String name, char[] data) @local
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
	out.push_all(name);
	out.push_all(data);
	entries.push(entry);
}

<* The central directory of `entries` and its end record. *>
fn void add_central_directory(List{char}* out, List{ZipEntry}* entries) @local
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
		out.push_all(entry.name);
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
