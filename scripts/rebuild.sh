#!/usr/bin/env bash
# Cleans the build folder and builds the debug or release programs from scratch, as fast as this PC allows (Linux x64,
# or WSL). The Linux twin of scripts/rebuild.ps1.
#
#     bash scripts/rebuild.sh release
#     bash scripts/rebuild.sh debug
#     bash scripts/rebuild.sh all            (both)
#     options: --skip-overlay, --skip-apworld (release: no Archipelago world)
#
# What it does:
#   1. Sets the player's own files aside (settings, presets, overlay settings, saves, mods, logs, Archipelago yaml files
#      and last room, and checklist_locations.tsv, the game scan the window writes for the in-game overlay) from the
#      folders being rebuilt.
#   2. Deletes everything else in the build folder: the folders being rebuilt, the caches, the object files, the helper
#      programs, the test runner. A finished folder of the other kind (release when rebuilding debug) is kept.
#   3. Builds every program of that kind at the same time (each c3c build in its own process, with its own object
#      folder): the window, both launchers, the command line, the in-game overlay, Raven's and the Archipelago
#      client's libraries, and for release the Archipelago world (.apworld).
#   4. Puts the player's files back, deletes what the build left behind, and checks every program is there.
#
# The programs go to build/debug and build/release, or under WSL to build/linux-x64/debug and build/linux-x64/release
# (build/debug and build/release are the Windows builds there; only build/linux-x64 is cleaned then). Compilers: GCC,
# else Zig (scripts/linux_toolchain.sh). Each build's output is in <build>/logs/<step>.log while it runs and printed
# when a step fails. Close the randomizer before rebuilding the folder it runs from.
set -euo pipefail

PROJECT_FOLDER="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_FOLDER"
source scripts/linux_toolchain.sh

mode="release"
skip_overlay=0
skip_apworld=0
while [ $# -gt 0 ]; do
	case "$1" in
		debug|release|all) mode="$1"; shift ;;
		--skip-overlay) skip_overlay=1; shift ;;
		--skip-apworld) skip_apworld=1; shift ;;
		-h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "Unknown option: $1 (see --help)" >&2; exit 1 ;;
	esac
done

if [ "$(uname -s)" != "Linux" ] || [ "$(uname -m)" != "x86_64" ]; then
	echo "This script builds for Linux x64, on Linux x64 (or WSL)." >&2
	exit 1
fi
command -v c3c >/dev/null || { echo "c3c isn't on the PATH." >&2; exit 1; }

started=$SECONDS
if grep -qi microsoft /proc/version 2>/dev/null; then build_folder="$PROJECT_FOLDER/build/linux-x64"; else build_folder="$PROJECT_FOLDER/build"; fi
relative_build="${build_folder#"$PROJECT_FOLDER"/}"
if [ "$mode" = "all" ]; then kinds=(debug release); else kinds=("$mode"); fi

# The player's own files in a program folder (paths relative to it; globs allowed), and the item icons and map
# pictures Scan Game took from the game (the in-game overlay draws them; gone, it showed only names until the next scan).
player_files=(user_settings.toml custom_presets.toml overlay_settings.toml save_backups mods logs checklist_locations.tsv
	cache/item_icons cache/map_images "archipelago/*.yaml" archipelago/last_room.toml)

for kind in "${kinds[@]}"; do
	running_programs="$(pgrep -a -f "^$build_folder/$kind/" || true)"
	if [ -n "$running_programs" ]; then
		echo "These programs are running from $build_folder/$kind; close them first:" >&2
		echo "$running_programs" >&2
		exit 1
	fi
done

# ---------------------------------------------------------------------------------------------------- 1-2. clean

printf '\033[36m==== Clean %s (rebuilding: %s)\033[0m\n' "$relative_build" "${kinds[*]}"
mkdir -p "$build_folder"
set_aside="$build_folder/.player-files"
mkdir -p "$set_aside"
shopt -s nullglob dotglob
for kind in "${kinds[@]}"; do
	program_folder="$build_folder/$kind"
	[ -d "$program_folder" ] || continue
	for pattern in "${player_files[@]}"; do
		for item in "$program_folder"/$pattern; do
			[ -e "$item" ] || continue   # a name without a wildcard comes back even when it isn't there
			relative="${item#"$program_folder"/}"
			mkdir -p "$(dirname "$set_aside/$kind/$relative")"
			mv "$item" "$set_aside/$kind/$relative"
		done
	done
done
for entry in "$build_folder"/*; do
	name="$(basename "$entry")"
	[ "$name" = ".player-files" ] && continue
	# a finished folder of the kind not rebuilt stays; under WSL nothing outside build/linux-x64 is touched
	if [[ ! " ${kinds[*]} " =~ " $name " ]] && { [ "$name" = debug ] || [ "$name" = release ]; }; then continue; fi
	rm -rf -- "$entry"
done
shopt -u dotglob

# ---------------------------------------------------------------------------------------------------- 3. build

choose_linux_compilers "$build_folder/toolchain"
log_folder="$build_folder/logs"
object_root="$build_folder/obj"
tools_root="$build_folder/tools"
# c3c makes a build folder but not its parent
mkdir -p "$log_folder" "$object_root" "$tools_root"

step_names=()
step_pids=()
# One step: a c3c command line run in the background, its output to <build>/logs/<name>.log.
start_step() {
	local name="$1"; shift
	c3c "$@" >"$log_folder/$name.log" 2>&1 &
	step_names+=("$name")
	step_pids+=("$!")
}
# Waits for the steps started since the last wait; prints the log of each that failed. Returns 1 when one failed.
wait_steps() {
	local failed=0 index
	for index in "${!step_pids[@]}"; do
		if wait "${step_pids[$index]}"; then
			echo "  ok    ${step_names[$index]}"
		else
			failed=1
			printf '\033[31m  FAILED %s:\033[0m\n' "${step_names[$index]}"
			tail -n 40 "$log_folder/${step_names[$index]}.log" | sed 's/^/    /'
		fi
	done
	step_names=()
	step_pids=()
	return $failed
}

for kind in "${kinds[@]}"; do
	folder="$build_folder/$kind"
	if [ "$kind" = release ]; then suffix="-release"; else suffix=""; fi
	# project.json: `debug` and `release` are the window's targets
	start_step "$kind-window" build "$kind" "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$folder" --build-dir "$object_root/$kind-window"
	start_step "$kind-launcher" build "launcher$suffix" "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$folder" \
		--build-dir "$object_root/$kind-launcher"
	start_step "$kind-console-launcher" build "launcher-console$suffix" "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$folder/console" \
		--build-dir "$object_root/$kind-console-launcher"
	start_step "$kind-cli" build "cli$suffix" "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$folder" --build-dir "$object_root/$kind-cli"
	start_step "$kind-libraries" compile-run "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$tools_root/$kind-libraries" \
		--build-dir "$object_root/$kind-libraries" scripts/copy_raven_libs.c3 -- "$folder" "$folder/console"
done
if [ "$skip_overlay" -eq 0 ]; then
	# one overlay build (libgoggles_overlay.so), copied into every folder rebuilt
	overlay_folders=()
	for kind in "${kinds[@]}"; do overlay_folders+=("$build_folder/$kind"); done
	start_step overlay compile-run "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$tools_root/overlay" \
		--build-dir "$object_root/overlay-script" scripts/build_overlay.c3 -- "${overlay_folders[@]}"
fi
build_apworld=0
if [[ " ${kinds[*]} " =~ " release " ]] && [ "$skip_apworld" -eq 0 ]; then build_apworld=1; fi
if [ "$build_apworld" -eq 1 ]; then
	# the world data comes from the one test that writes it (it reads the extracted game, and skips without it); the
	# test runner sits two folders below the project, where its rpath ($ORIGIN/../../vendor/...) finds Raven and the
	# Archipelago client's libraries
	start_step world-data test "${C3C_COMPILER_OPTIONS[@]}" --output-dir "$PROJECT_FOLDER/build/testrun-linux" --build-dir "$object_root/testrun" \
		--test-filter the_games_world_data_matches_the_logic
fi

printf '\033[36m==== Build (%d steps at once)\033[0m\n' "${#step_pids[@]}"
succeeded=1
wait_steps || succeeded=0

if [ "$succeeded" -eq 1 ] && [ "$build_apworld" -eq 1 ]; then
	if [ -f build/archipelago/world_data.json ]; then
		start_step apworld compile-run "${C3C_COMPILER_OPTIONS[@]}" -D GOGGLES_ARCHIPELAGO --output-dir "$tools_root/apworld" \
			--build-dir "$object_root/apworld" scripts/build_apworld.c3 src/archipelago/apworld_package.c3 -- build/archipelago/world_data.json
		if wait_steps; then
			mkdir -p "$build_folder/release/archipelago"
			cp -f build/archipelago/goggles_of_truth.apworld "$build_folder/release/archipelago/"
		else
			succeeded=0
		fi
	else
		printf '\033[33m  SKIP  apworld: the world data test wrote nothing (no extracted game on this PC?)\033[0m\n'
		build_apworld=0
	fi
fi

# ------------------------------------------------------------------------------------------- 4. restore and tidy

shopt -s dotglob
for kind in "${kinds[@]}"; do
	[ -d "$set_aside/$kind" ] || continue
	mkdir -p "$build_folder/$kind"
	(cd "$set_aside/$kind" && find . -type f -print0) | while IFS= read -r -d '' file; do
		mkdir -p "$(dirname "$build_folder/$kind/$file")"
		mv -f "$set_aside/$kind/$file" "$build_folder/$kind/$file"
	done
done
rm -rf -- "$set_aside"

if [ "$succeeded" -eq 0 ]; then
	printf '\033[31mBuild failed; its logs are in %s/logs.\033[0m\n' "$relative_build" >&2
	exit 1
fi
# what the build left behind: only the program folders stay (the overlay script and the world data test work in
# build/overlay and build/archipelago)
rm -rf -- "$object_root" "$tools_root" "$log_folder" "$build_folder/toolchain" "$PROJECT_FOLDER/build/overlay" "$PROJECT_FOLDER/build/obj" "$PROJECT_FOLDER/build/testrun-linux" \
	"$PROJECT_FOLDER/build/archipelago"
for entry in "$build_folder"/*; do [ -f "$entry" ] && rm -f -- "$entry"; done
shopt -u dotglob nullglob

missing=()
for kind in "${kinds[@]}"; do
	expected=(goggles_of_truth_rando goggles_launcher console/goggles_launcher goggles_cli libraven.so.0 console/libraven.so.0
		libgoggles_archipelago.so libAPCpp.so)
	[ "$skip_overlay" -eq 0 ] && expected+=(overlay/libgoggles_overlay.so)
	[ "$kind" = release ] && [ "$build_apworld" -eq 1 ] && expected+=(archipelago/goggles_of_truth.apworld)
	for file in "${expected[@]}"; do
		[ -e "$build_folder/$kind/$file" ] || missing+=("$kind/$file")
	done
done
if [ "${#missing[@]}" -gt 0 ]; then
	printf '\033[31mMissing after the build: %s\033[0m\n' "${missing[*]}" >&2
	exit 1
fi
folders=()
for kind in "${kinds[@]}"; do folders+=("$relative_build/$kind"); done
printf '\033[32mRebuilt %s in %ds: %s\033[0m\n' "${kinds[*]}" "$((SECONDS - started))" "${folders[*]}"
