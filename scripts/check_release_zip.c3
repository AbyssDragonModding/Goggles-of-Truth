<*
 Checks a release ZIP (scripts/package_release.sh, the release workflow's Package step) against what the launchers
 expect when they update a player's install: the 0.8.x Zig launcher already on players' computers
 (src/platform/updater.zig in the Zig reference) and this one (src/platform/updater.c3). Run it from the project folder:

     c3c compile-run --output-dir build scripts/check_release_zip.c3 src/version.c3 -- <zip> <system>

     c3c compile-run --output-dir build scripts/check_release_zip.c3 src/version.c3 -- dist/Goggles-of-Truth-0.9.0-windows-x64.zip windows-x64

 What a launcher does with it (and so what is checked):
   1. it asks GitHub for the asset Goggles-of-Truth-<version>-<system>.zip: the file's name, with RELEASE_VERSION
   2. it unpacks it and takes the one folder Goggles-of-Truth-<version>-<system>/: every entry is inside it
   3. each entry of that folder replaces the entry of the same name in the player's program folder, whole folders
      included; only the launchers' own short list is skipped. So nothing the player makes may be in it (their
      settings, the archipelago folder with their player files and last room, mods...): those are refused here.
   4. it starts the window next to itself: goggles_of_truth_rando(.exe), or opens "<name>.app" on macOS. The
      programs and libraries each system needs must be there.
 Also: Raven's library must be the one committed in vendor/raven.c3l/linked-libs/<system> (the newest), and every
 name is plain (no "\", no absolute path, no "..": a ZIP made by a Windows tool sometimes has "\").

 It prints what an update replaces in the player's folder, and ends with exit code 1 when anything is wrong.
*>
module check_release_zip;
import std::io, std::io::file, std::compression::zip, std::collections::list;
import goggles::version;

<*
 Names a release must never hold at the top of its folder: what players make in the program folder (the launchers'
 KEPT_USER_FILES, and what the C3 window writes next to itself) and the build's and updater's own files. Keep it the
 same as scripts/package_release.sh's PLAYER_AND_BUILD_ENTRIES.
*>
const String[] PLAYER_AND_BUILD_ENTRIES = {
	"user_settings.toml", "custom_presets.toml", "cache", "save_backups", "crash_logs", "error_log.txt", "logs",
	"archipelago", "mods", "overlay_settings.toml", "checklist_locations.tsv", ".datapkg-cache", "seeds",
	".update", ".update-journal", ".update-journal.tmp", ".update-lock",
	"obj",
};

<* The documents every release carries. *>
const String[] DOCUMENTS = { "README.md", "CHANGELOG.md", "LICENSE", "THIRD_PARTY.md" };

const String[] WINDOWS_FILES = {
	"goggles_of_truth_rando.exe", "goggles_launcher.exe", "goggles_cli.exe", "console/goggles_launcher.exe",
	"raven.dll", "goggles_archipelago.dll", "APCpp.dll",
	"overlay/goggles_overlay.dll", "overlay/winmm.dll", "overlay/goggles_overlay_layer.json",
};
const String[] LINUX_FILES = {
	"goggles_of_truth_rando", "goggles_launcher", "goggles_cli", "console/goggles_launcher",
	"libraven.so", "libraven.so.0", "libgoggles_archipelago.so", "libAPCpp.so",
	"overlay/libgoggles_overlay.so",
};
<* On macOS both launchers open the .app (updater APP_BUNDLE_NAME: the randomizer's name + ".app"). *>
const String[] MACOS_FILES = {
	"Goggles of Truth Randomizer.app/Contents/MacOS/goggles_of_truth_rando", "goggles_launcher", "goggles_cli",
};

<* Raven's files to compare with vendor/raven.c3l/linked-libs/<system> (what the window loads). *>
const String[] WINDOWS_RAVEN = { "raven.dll" };
const String[] LINUX_RAVEN = { "libraven.so.0" };
const String[] MACOS_RAVEN = {};

struct ReleaseCheck
{
	usz problem_count;
}

fn void ReleaseCheck.problem(&self, String format, args...)
{
	self.problem_count++;
	io::printf("  PROBLEM: ");
	io::printfn(format, ...args);
}

<* The part of `path` after the last "/" or "\". *>
fn String base_name(String path)
{
	usz start = 0;
	foreach (usz index, c : path) if (c == '/' || c == '\\') start = index + 1;
	return path[start..];
}

fn bool is_player_or_build_entry(String name)
{
	foreach (entry : PLAYER_AND_BUILD_ENTRIES) if (entry == name) return true;
	return name.ends_with(".old-update");
}

fn bool archive_has(ZipArchive* archive, String path)
{
	if (try archive.stat(path)) return true;
	// a folder may be listed only through its files
	foreach (entry : archive.entries) if (entry.name.starts_with(path) && entry.name.len > path.len && entry.name[path.len] == '/') return true;
	return false;
}

fn int main(String[] args) => @pool()
{
	if (args.len != 3)
	{
		io::eprintn("Usage: c3c compile-run --output-dir build scripts/check_release_zip.c3 src/version.c3 -- <zip> <system>");
		return 1;
	}
	String zip_path = args[1];
	String system_name = args[2];
	String[] required_files;
	String[] raven_files;
	switch (system_name)
	{
		case "windows-x64": required_files = WINDOWS_FILES; raven_files = WINDOWS_RAVEN;
		case "linux-x64": required_files = LINUX_FILES; raven_files = LINUX_RAVEN;
		case "macos-x64":
		case "macos-arm64": required_files = MACOS_FILES; raven_files = MACOS_RAVEN;
		default:
			io::eprintfn("Unknown system '%s' (windows-x64, linux-x64, macos-x64 or macos-arm64).", system_name);
			return 1;
	}

	ReleaseCheck check;
	String package_name = string::tformat("Goggles-of-Truth-%s-%s", version::RELEASE_VERSION, system_name);
	io::printfn("Checking %s for %s (version %s)", zip_path, system_name, version::RELEASE_VERSION);

	// 1. the asset's name
	String expected_zip_name = string::tformat("%s.zip", package_name);
	if (base_name(zip_path) != expected_zip_name)
	{
		check.problem("the file is named %s; the launchers ask GitHub for %s", base_name(zip_path), expected_zip_name);
	}

	ZipArchive? opened = zip::open(tmem, zip_path, "r");
	if (catch open_fault = opened)
	{
		io::eprintfn("Couldn't open %s as a ZIP: %s", zip_path, open_fault);
		return 1;
	}
	ZipArchive archive = opened;
	defer (void)archive.close();

	// 2. one folder, plain names; 3. what the update replaces, and nothing of the player's
	String folder_prefix = string::tformat("%s/", package_name);
	List{String} replaced_entries;
	replaced_entries.tinit();
	foreach (entry : archive.entries)
	{
		String name = entry.name;
		if (name.contains("\\")) check.problem("%s: a \"\\\" in the name (a launcher would make a file of that name)", name);
		if (name.starts_with("/") || name.contains("../") || (name.len > 1 && name[1] == ':')) check.problem("%s: not a plain relative name", name);
		if (!name.starts_with(folder_prefix))
		{
			if (name != package_name) check.problem("%s: outside the folder %s/ (the launchers take only that folder)", name, package_name);
			continue;
		}
		String inside = name[folder_prefix.len..];
		if (inside.len == 0) continue;
		String top_name = inside;
		if (try separator = inside.index_of_char('/')) top_name = inside[:separator];
		bool known = false;
		foreach (already : replaced_entries) if (already == top_name) known = true;
		if (known) continue;
		replaced_entries.push(top_name);
		if (is_player_or_build_entry(top_name))
		{
			check.problem("%s: the player's own (or the build's); an update would replace the player's %s", top_name, top_name);
		}
		if (top_name.ends_with(".pdb")) check.problem("%s: debug symbols; they stay with the build", top_name);
	}

	// 4. what each system needs
	foreach (required : required_files)
	{
		if (!archive_has(&archive, string::tformat("%s%s", folder_prefix, required))) check.problem("%s is missing", required);
	}
	foreach (document : DOCUMENTS)
	{
		ZipEntry? document_entry = archive.stat(string::tformat("%s%s", folder_prefix, document));
		if (catch document_entry)
		{
			check.problem("%s is missing", document);
			continue;
		}
		// an empty LICENSE once shipped from the C3 branch's skeleton
		if (document_entry.uncompressed_size == 0) check.problem("%s is empty", document);
	}

	// Raven: the vendor's copy (the newest, committed in vendor/raven.c3l)
	foreach (raven_file : raven_files)
	{
		String vendor_path = string::tformat("vendor/raven.c3l/linked-libs/%s/%s", system_name, raven_file);
		char[]? vendor_bytes = file::load_temp(vendor_path);
		char[]? zipped_bytes = archive.read_file_all(tmem, string::tformat("%s%s", folder_prefix, raven_file));
		if (catch vendor_bytes)
		{
			check.problem("can't read %s to compare with", vendor_path);
			continue;
		}
		if (catch zipped_bytes) continue; // reported as missing above
		if (vendor_bytes != zipped_bytes) check.problem("%s isn't %s (an older Raven?)", raven_file, vendor_path);
	}

	io::printfn("\nAn update replaces these in the player's program folder (%d entries):", replaced_entries.len());
	foreach (replaced : replaced_entries) io::printfn("  %s", replaced);
	if (check.problem_count > 0)
	{
		io::printfn("\n%d problem(s): this ZIP doesn't fit the launchers' updates.", check.problem_count);
		return 1;
	}
	io::printfn("\nOK: the launchers (0.8.x Zig and this one) can update an install with this ZIP.");
	return 0;
}
