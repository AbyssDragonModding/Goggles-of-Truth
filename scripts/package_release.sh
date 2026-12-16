#!/usr/bin/env bash
# Packs a release folder (from scripts/build_release.ps1 or scripts/build_release.sh) into the ZIP the GitHub Release
# gets, exactly as the release workflow (.github/workflows/build.yml) does: run it locally to see the archive players
# get, then check it with scripts/check_release_zip.c3.
#
#     bash scripts/package_release.sh <release folder> <system> [<output folder>]
#
#     bash scripts/package_release.sh build/release windows-x64                  (Git Bash on Windows)
#     wsl bash scripts/package_release.sh build/linux-x64/release linux-x64      (Linux, through WSL)
#
# <system> is the name the launchers ask for (src/platform/updater.c3 `release_system_name`, Zig's
# releaseSystemName): windows-x64, linux-x64, macos-x64, macos-arm64. The ZIP goes into <output folder> (default dist/):
#
#     Goggles-of-Truth-<version>-<system>.zip
#       Goggles-of-Truth-<version>-<system>/   the one folder the launcher looks for
#         <the release folder's programs and libraries>, README.md, CHANGELOG.md, LICENSE, THIRD_PARTY.md
#
# The version is RELEASE_VERSION in src/version.c3.
#
# Why player files are left out: when a launcher (0.8.x Zig, or this one) updates, every entry of that folder takes the
# place of the entry of the same name in the player's program folder, whole folders included. It skips only its own
# short list (user_settings.toml, custom_presets.toml, cache, save_backups, crash_logs, error_log.txt, logs). A local
# build folder also holds what the window wrote while it ran there (archipelago/ with the player files and the last
# room, mods/, overlay_settings.toml...): shipping one of those would replace the player's own. So they never go in.
#
# The ZIP keeps the programs' execute permission where the tool can (zip, or Python's zipfile): players who unpack it
# by hand need it. Tools, first found: zip, then Windows' tar.exe (Windows ZIPs need no permissions), then python3.
set -euo pipefail

if [ $# -lt 2 ]; then
	sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
	exit 1
fi

PROJECT_FOLDER="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
release_folder="$1"
system_name="$2"
output_folder="${3:-dist}"
cd "$PROJECT_FOLDER"

# What players make in the program folder, never shipped (the launchers' KEPT_USER_FILES, and what the C3 window
# writes next to itself), plus the build's own leftovers and the updater's work files.
PLAYER_AND_BUILD_ENTRIES=(
	user_settings.toml custom_presets.toml cache save_backups crash_logs error_log.txt logs
	archipelago mods overlay_settings.toml checklist_locations.tsv .datapkg-cache seeds
	.update .update-journal .update-journal.tmp .update-lock
	obj
)

case "$system_name" in
	windows-x64|linux-x64|macos-x64|macos-arm64) ;;
	*) echo "Unknown system '$system_name' (windows-x64, linux-x64, macos-x64 or macos-arm64)." >&2; exit 1 ;;
esac
[ -d "$release_folder" ] || { echo "No release folder at $release_folder." >&2; exit 1; }

version="$(sed -n 's/^const String RELEASE_VERSION = "\(.*\)";/\1/p' src/version.c3)"
[ -n "$version" ] || { echo "Couldn't read RELEASE_VERSION from src/version.c3." >&2; exit 1; }
package_name="Goggles-of-Truth-$version-$system_name"

mkdir -p "$output_folder"
output_folder="$(cd "$output_folder" && pwd)"
staging_folder="$output_folder/$package_name"
zip_file="$output_folder/$package_name.zip"
rm -rf -- "$staging_folder" "$zip_file"
mkdir -p "$staging_folder"

# --------------------------------------------------------------------------------------------- the release folder

is_left_out() {
	local name="$1"
	for left_out in "${PLAYER_AND_BUILD_ENTRIES[@]}"; do [ "$name" = "$left_out" ] && return 0; done
	case "$name" in *.old-update) return 0 ;; esac
	return 1
}

echo "Packing $release_folder as $package_name.zip"
shopt -s dotglob nullglob
for entry in "$release_folder"/*; do
	name="$(basename "$entry")"
	if is_left_out "$name"; then
		echo "  left out: $name"
		continue
	fi
	cp -R -P -- "$entry" "$staging_folder/"
done
shopt -u dotglob nullglob
# debug symbols stay with the build
find "$staging_folder" -name '*.pdb' -type f -delete
cp README.md CHANGELOG.md LICENSE THIRD_PARTY.md "$staging_folder/"

# ------------------------------------------------------------------------------------------------------- the ZIP

if command -v zip >/dev/null; then
	(cd "$output_folder" && zip -r -y -q "$package_name.zip" "$package_name")
elif [ "$system_name" = windows-x64 ] && { [ -x /c/Windows/System32/tar.exe ] || [ -x /mnt/c/Windows/System32/tar.exe ]; }; then
	# Windows' own tar (bsdtar) writes ZIPs with "/" in the names, as zip and 7z do
	windows_tar=/c/Windows/System32/tar.exe
	[ -x "$windows_tar" ] || windows_tar=/mnt/c/Windows/System32/tar.exe
	(cd "$output_folder" && "$windows_tar" -a -c -f "$package_name.zip" "$package_name")
elif command -v python3 >/dev/null || command -v python >/dev/null; then
	python_program="$(command -v python3 || command -v python)"
	# zipfile keeps each file's permissions (its ZipInfo.from_file)
	(cd "$output_folder" && "$python_program" -I -m zipfile -c "$package_name.zip" "$package_name")
else
	echo "No zip, tar.exe or Python to write the ZIP with." >&2
	exit 1
fi

echo "Wrote $zip_file ($(du -k "$zip_file" | cut -f1) KB)"
