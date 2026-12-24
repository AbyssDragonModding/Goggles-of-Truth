#!/usr/bin/env bash
# Builds a complete Linux x64 release of the randomizer into one folder, ready to tar or to use: the window, both
# launchers, the command line, Raven's library, the Archipelago client's libraries and the Archipelago world. The Linux twin of scripts/build_release.ps1.
#
# Run it from anywhere (it works in the project folder, the one with project.json), on Linux or in WSL:
#
#     bash scripts/build_release.sh
#     wsl bash scripts/build_release.sh          (from Windows, in this same folder)
#
# What it does, in order (each step is one of the project's own builds, so this script adds no build rules of its own):
#   0. with --rebuild-archipelago only: the Archipelago client's libraries from source (scripts/build_archipelago.c3;
#      needs the C and C++ compilers below, and tar). Without it the prebuilt copies kept in vendor/archipelago.c3l are used. A rebuild
#      changes those files in git: commit them if they are meant to stay.
#   1. the programs, all in Release (project.json: -O3, no debug info):
#        goggles_of_truth_rando     the window (`release`, with Archipelago)
#        goggles_launcher           the splash launcher (`launcher-release`)
#        console/goggles_launcher   the console launcher (`launcher-console-release`; same name, so a folder of its own)
#        goggles_cli                the command line (`cli-release`)
#   2. Raven's library (libraven.so, .so.0, .so.0.3.1 from vendor/raven.c3l) and the Archipelago client's libraries
#      (libgoggles_archipelago.so, libAPCpp.so from vendor/archipelago.c3l) next to the programs and into console/
#      (scripts/copy_raven_libs.c3); older libraven.so.0.x copies left in the folder are removed. The programs also
#      find them in vendor/ through their rpath, but a folder moved elsewhere needs its own copies.
#   3. the Archipelago world, <folder>/archipelago/goggles_of_truth.apworld (scripts/build_apworld.c3), from the world
#      data the tests write (build/archipelago/world_data.json). When that file isn't there it is written first by the
#      one test that makes it (world_data_test, which reads the extracted game); the world is skipped with a warning
#      when the test can't (no extracted game here, or on GitHub's builds, where it isn't tried)
#   4. a check that every file above is in the folder, that Raven's and the Archipelago client's libraries are the
#      vendor's copies, and that the window finds every library it needs in the folder (ldd)
#
# The in-game overlay: libgoggles_overlay.so into <folder>/overlay (scripts/build_overlay.c3), where Install to game
# (Checklist tab) looks for it. The window's Archipelago tab joins a room, but sending items into the running game is
# Windows only (it reads the emulator's memory), and the Linux overlay doesn't join rooms.
#
# The player's own files already in the folder (settings, presets, mods, logs, saves) are left alone.
#
# Options:
#   -o, --output <folder>   where the release goes (default build/release; in WSL build/linux-x64/release, as
#                           scripts/build_all.c3 does, so the Windows build in build/release is never overwritten)
#   -w, --world-data <file> the world data for the .apworld, in place of build/archipelago/world_data.json
#   --rebuild-archipelago   rebuild the Archipelago client's libraries from source first (step 0)
#   -h, --help              this text
#
# Compilers (scripts/linux_toolchain.sh): GCC (gcc and g++, build-essential) first, Zig (`zig cc`, `zig c++`) as the
# backup when GCC is missing. GOGGLES_COMPILER=gcc or GOGGLES_COMPILER=zig picks one.
#
# Needs c3c 0.8.7 and GCC or Zig on the PATH.
set -euo pipefail

PROJECT_FOLDER="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_FOLDER"
# shellcheck source=scripts/linux_toolchain.sh
source scripts/linux_toolchain.sh

RAVEN_VENDOR_FOLDER="vendor/raven.c3l/linked-libs/linux-x64"
ARCHIPELAGO_VENDOR_FOLDER="vendor/archipelago.c3l/linked-libs/linux-x64"
ARCHIPELAGO_LIBRARIES=(libgoggles_archipelago.so libAPCpp.so)
DEFAULT_WORLD_DATA="build/archipelago/world_data.json"
BUILT_APWORLD="build/archipelago/goggles_of_truth.apworld"

# ----------------------------------------------------------------------------------------------------- options

is_wsl() { grep -qi microsoft /proc/version 2>/dev/null; }

output_folder=""
world_data_file="$DEFAULT_WORLD_DATA"
rebuild_archipelago=0
while [ $# -gt 0 ]; do
	case "$1" in
		-o|--output) output_folder="$2"; shift 2 ;;
		-w|--world-data) world_data_file="$2"; shift 2 ;;
		--rebuild-archipelago) rebuild_archipelago=1; shift ;;
		-h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "Unknown option: $1 (see --help)" >&2; exit 1 ;;
	esac
done
if [ -z "$output_folder" ]; then
	if is_wsl; then output_folder="build/linux-x64/release"; else output_folder="build/release"; fi
fi

# ------------------------------------------------------------------------------------------------------ helpers

step_results=()

print_step_title() { printf '\n\033[36m==== %s\033[0m\n' "$1"; }

# Runs one command with this terminal's output; stops the whole build when it fails.
run_build_command() {
	local description="$1"; shift
	printf '\033[90m> %s\033[0m\n' "$*"
	if ! "$@"; then
		printf '\n\033[31mFAILED: %s\033[0m\n' "$description" >&2
		exit 1
	fi
	step_results+=("ok    $description")
}

# One project.json target into `folder`, with an object folder of its own: c3c deletes a temporary folder inside the
# object folder after each build, and a shared one once lost files another build still needed (scripts/build_all.c3).
build_target() {
	local description="$1" target="$2" folder="$3"
	local object_folder="$output_root/obj/$target"
	mkdir -p "$folder" "$object_folder"
	run_build_command "$description" c3c build "$target" "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$folder" \
		--build-dir "$object_folder"
}

# --------------------------------------------------------------------------------------------- before building

if [ ! -f project.json ]; then echo "Can't find project.json in $PROJECT_FOLDER." >&2; exit 1; fi
if [ "$(uname -s)" != "Linux" ] || [ "$(uname -m)" != "x86_64" ]; then
	echo "This script builds Linux x64 releases, on Linux x64 (or WSL). Raven comes prebuilt for x64 only." >&2
	exit 1
fi
command -v c3c >/dev/null || { echo "c3c isn't on the PATH (c3c 0.8.7 is needed)." >&2; exit 1; }

mkdir -p "$output_folder"
release_folder="$(cd "$output_folder" && pwd)"
# the object folders sit beside the release folder (build/obj, or build/linux-x64/obj in WSL), never in it
output_root="$(dirname "$release_folder")"
choose_linux_compilers "$output_root/toolchain"

# A program running from the folder would be replaced halfway through.
running_programs="$(pgrep -a -f "^$release_folder/" || true)"
if [ -n "$running_programs" ]; then
	echo "These programs are running from $release_folder; close them first:" >&2
	echo "$running_programs" >&2
	exit 1
fi

echo "Release build into $release_folder, with $LINUX_COMPILER_DESCRIPTION"

# ------------------------------------------------------------------------------------------------------- steps

if [ "$rebuild_archipelago" -eq 1 ]; then
	print_step_title "Archipelago client libraries from source"
	run_build_command "Archipelago client libraries (from source)" c3c compile-run "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$output_root" \
		scripts/build_archipelago.c3
fi

print_step_title "Programs (Release)"
build_target "window (goggles_of_truth_rando)" release "$release_folder"
build_target "splash launcher (goggles_launcher)" launcher-release "$release_folder"
build_target "console launcher (console/goggles_launcher)" launcher-console-release "$release_folder/console"
build_target "command line (goggles_cli)" cli-release "$release_folder"

print_step_title "Raven and Archipelago libraries"
# libraven.so.0.<older version> from an earlier Raven: nothing loads it any more
for folder in "$release_folder" "$release_folder/console"; do
	for old_library in "$folder"/libraven.so.0.*; do
		[ -e "$old_library" ] || continue
		[ -e "$RAVEN_VENDOR_FOLDER/$(basename "$old_library")" ] && continue
		echo "  removing the older $old_library"
		rm -f -- "$old_library"
	done
done
run_build_command "Raven and Archipelago libraries" c3c compile-run "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$output_root" scripts/copy_raven_libs.c3 -- \
	"$release_folder" "$release_folder/console"

print_step_title "In-game overlay"
# always optimized (it runs inside the game); all C3, built by c3c alone
run_build_command "in-game overlay (overlay/libgoggles_overlay.so)" c3c compile-run "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$output_root" \
	scripts/build_overlay.c3 -- "$release_folder"

print_step_title "Archipelago world (.apworld)"
if [ "$world_data_file" = "$DEFAULT_WORLD_DATA" ] && [ ! -f "$world_data_file" ] && [ -z "${GITHUB_ACTIONS:-}" ]; then
	# the one test that writes it (it reads the extracted game, and skips without it)
	run_build_command "Archipelago world data (world_data_test)" c3c test "${C3C_COMPILER_OPTIONS[@]}" \
		--test-filter the_games_world_data_matches_the_logic
fi
if [ -f "$world_data_file" ]; then
	run_build_command "Archipelago world (packed)" c3c compile-run "${C3C_COMPILER_OPTIONS[@]}" -D GOGGLES_ARCHIPELAGO --output-dir "$output_root" \
		scripts/build_apworld.c3 src/archipelago/apworld_package.c3 -- "$world_data_file"
	mkdir -p "$release_folder/archipelago"
	cp -f "$BUILT_APWORLD" "$release_folder/archipelago/"
	step_results+=("ok    Archipelago world copied to archipelago/")
else
	printf '\033[33mNo world data at %s: the .apworld is skipped. Run the tests (c3c test) to write it, or give --world-data.\033[0m\n' "$world_data_file"
	step_results+=("SKIP  Archipelago world (no world data)")
fi

# ------------------------------------------------------------------------------------------------------ the check

print_step_title "Check"
missing_files=()
for expected_file in goggles_of_truth_rando goggles_launcher console/goggles_launcher goggles_cli \
	libraven.so libraven.so.0 console/libraven.so.0 overlay/libgoggles_overlay.so "${ARCHIPELAGO_LIBRARIES[@]}"; do
	[ -e "$release_folder/$expected_file" ] || missing_files+=("$expected_file")
done
stale_libraries=()
for vendor_library in "$RAVEN_VENDOR_FOLDER"/libraven.so*; do
	library_name="$(basename "$vendor_library")"
	cmp -s "$vendor_library" "$release_folder/$library_name" || stale_libraries+=("$library_name")
done
for library_name in "${ARCHIPELAGO_LIBRARIES[@]}"; do
	cmp -s "$ARCHIPELAGO_VENDOR_FOLDER/$library_name" "$release_folder/$library_name" || stale_libraries+=("$library_name")
done
# What the window would load from elsewhere than its folder or the system: a library ldd can't find at all. (It may
# also find Raven's or Archipelago's in vendor/ through its second rpath; the copies in the folder come first.)
unresolved_libraries=()
if [ -e "$release_folder/goggles_of_truth_rando" ]; then
	while read -r library_name; do
		unresolved_libraries+=("$library_name")
	done < <(ldd "$release_folder/goggles_of_truth_rando" | awk '/not found/ { print $1 }')
fi

echo
echo "  Compilers: $LINUX_COMPILER_DESCRIPTION"
for step_result in "${step_results[@]}"; do echo "  $step_result"; done
echo
[ ${#missing_files[@]} -eq 0 ] || printf '\033[31mMissing from the release: %s\033[0m\n' "${missing_files[*]}"
[ ${#stale_libraries[@]} -eq 0 ] || printf '\033[31mNot the vendor'"'"'s copy: %s\033[0m\n' "${stale_libraries[*]}"
[ ${#unresolved_libraries[@]} -eq 0 ] || printf '\033[31mThe window can'"'"'t find: %s\033[0m\n' "${unresolved_libraries[*]}"
if [ ${#missing_files[@]} -gt 0 ] || [ ${#stale_libraries[@]} -gt 0 ] || [ ${#unresolved_libraries[@]} -gt 0 ]; then exit 1; fi

printf '\033[32mRelease ready in %s\033[0m\n' "$release_folder"
