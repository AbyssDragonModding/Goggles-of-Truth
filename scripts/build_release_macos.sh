#!/usr/bin/env bash
# Builds a complete macOS release (Intel or Apple Silicon) of the randomizer into one folder, ready to zip or to use: the window as an app
# bundle, both launchers, the command line and Raven's library. The macOS twin of scripts/build_release.sh.
#
# Run it on a Mac (Intel or Apple Silicon), from anywhere:
#
#     bash scripts/build_release_macos.sh                          (macos-x64: Intel Macs)
#     bash scripts/build_release_macos.sh --system macos-arm64     (Apple Silicon)
#
# What it does, in order (each program is one of the project's own builds, so this script adds no build rules of its own):
#   1. the programs, all in Release (project.json: -O3, no debug info), for the chosen system:
#        goggles_of_truth_rando     the window (`release`), moved into the app bundle below
#        goggles_launcher           the splash launcher (`launcher-release`)
#        console/goggles_launcher   the console launcher (`launcher-console-release`; same name, so a folder of its own)
#        goggles_cli                the command line (`cli-release`)
#   2. the app bundle, "Goggles of Truth Randomizer.app" (the name the launchers open; updater APP_BUNDLE_NAME):
#        Contents/Info.plist                  which program to start, its icon, the version (src/version.c3)
#        Contents/MacOS/goggles_of_truth_rando
#        Contents/MacOS/libraven.0.dylib      the window finds Raven next to itself (rpath @executable_path), under
#                                             the name it was linked with (Raven's install name)
#        Contents/Resources/AppIcon.icns      vendor/app_icon.c3l/GogglesRandoAppIcon.icns
#      then signed ad hoc (no developer certificate), as macOS asks of every program: Gatekeeper still warns on the
#      first start of a download, and players open it once with right click > Open. A bundle's signature needs
#      everything inside signed, and Raven's universal library is only half signed (its arm64 part, by its linker),
#      so the .app's own copy of it is signed too; the copy next to the launcher stays the vendor's file as it is.
#   3. Raven's library (libraven.dylib, .0.dylib, .0.3.1.dylib from vendor/raven.c3l/linked-libs/macos: one universal
#      library for both systems) next to the splash launcher,
#      which finds it there the same way. The console launcher and the command line don't use Raven.
#   4. a check that every file above is there, that the programs are for the chosen chip, and that Raven's copies are
#      the vendor's
#
# The systems are the launchers' names for them (updater `release_system_name`): macos-x64 (c3c's macos-x64) and
# macos-arm64 (c3c's macos-aarch64). Either builds on either Mac: c3c builds the C3 code for the target itself, but
# compiles the C files (zstd) with the system's `cc`, which makes code for the Mac it runs on, as c3c passes it no
# target. So this script gives c3c a small compiler of its own (`--cc`): clang with `-arch x86_64` or `-arch arm64`.
#
# Not on macOS: the in-game overlay (neither game runs there), and the Archipelago client library (vendor/
# archipelago.c3l has no macOS build yet).
#
# The player's own files already in the folder (settings, presets, mods, logs, saves) are left alone.
#
# Options:
#   -s, --system <name>     macos-x64 (default) or macos-arm64
#   -o, --output <folder>   where the release goes (default build/release)
#   -h, --help              this text
#
# Needs c3c 0.8.6 and Xcode's command line tools (clang, codesign; `xcode-select --install`).
set -euo pipefail

PROJECT_FOLDER="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_FOLDER"

RAVEN_VENDOR_FOLDER="vendor/raven.c3l/linked-libs/macos"
APP_ICON_FILE="vendor/app_icon.c3l/GogglesRandoAppIcon.icns"
WINDOW_PROGRAM="goggles_of_truth_rando"
# the file the programs ask for when they start (Raven's install name, @rpath/libraven.0.dylib)
RAVEN_INSTALL_NAME="libraven.0.dylib"
BUNDLE_IDENTIFIER="com.abyssdragonmodding.gogglesoftruthrando"

# ----------------------------------------------------------------------------------------------------- options

output_folder="build/release"
release_system="macos-x64"
while [ $# -gt 0 ]; do
	case "$1" in
		-s|--system) release_system="$2"; shift 2 ;;
		-o|--output) output_folder="$2"; shift 2 ;;
		-h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "Unknown option: $1 (see --help)" >&2; exit 1 ;;
	esac
done
# c3c's name for the system, and the chip's name for clang and lipo
case "$release_system" in
	macos-x64)   c3c_target="macos-x64";     chip="x86_64"; oldest_macos="10.13" ;;
	macos-arm64) c3c_target="macos-aarch64"; chip="arm64";  oldest_macos="11.0" ;;
	*) echo "Unknown system '$release_system' (macos-x64 or macos-arm64)." >&2; exit 1 ;;
esac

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

# One project.json target into `folder`, with an object folder of its own (scripts/build_release.sh says why).
build_target() {
	local description="$1" target="$2" folder="$3"
	local object_folder="$output_root/obj/$target"
	mkdir -p "$folder" "$object_folder"
	run_build_command "$description" c3c build "$target" --target "$c3c_target" --cc "$chip_c_compiler" \
		--output-dir "$folder" --build-dir "$object_folder"
}

# --------------------------------------------------------------------------------------------- before building

if [ ! -f project.json ]; then echo "Can't find project.json in $PROJECT_FOLDER." >&2; exit 1; fi
if [ "$(uname -s)" != "Darwin" ]; then
	echo "This script builds macOS releases, on a Mac (scripts/build_all.c3 builds macos-x64 elsewhere)." >&2
	exit 1
fi
command -v c3c >/dev/null || { echo "c3c isn't on the PATH (c3c 0.8.6 is needed)." >&2; exit 1; }
command -v clang >/dev/null || { echo "No clang on the PATH: install Xcode's command line tools." >&2; exit 1; }

version="$(sed -n 's/^const String RELEASE_VERSION = "\(.*\)";/\1/p' src/version.c3)"
app_name="$(sed -n 's/^const String RANDOMIZER_NAME = "\(.*\)";/\1/p' src/version.c3)"
[ -n "$version" ] && [ -n "$app_name" ] || { echo "Couldn't read RELEASE_VERSION / RANDOMIZER_NAME from src/version.c3." >&2; exit 1; }

mkdir -p "$output_folder"
release_folder="$(cd "$output_folder" && pwd)"
output_root="$(dirname "$release_folder")"
app_bundle="$release_folder/$app_name.app"

# A program running from the folder would be replaced halfway through.
running_programs="$(pgrep -fl "^$release_folder/" || true)"
if [ -n "$running_programs" ]; then
	echo "These programs are running from $release_folder; close them first:" >&2
	echo "$running_programs" >&2
	exit 1
fi

# c3c's C compiler for the zstd files: clang making code for the chosen chip, whatever Mac this is (see the top), and
# for the oldest macOS c3c links the programs for (its default minimum: 10.13 on Intel, 11.0 on Apple Silicon)
chip_c_compiler="$output_root/obj/$release_system-cc/cc"
mkdir -p "$(dirname "$chip_c_compiler")"
printf '#!/bin/sh\nexec clang -arch %s -mmacosx-version-min=%s "$@"\n' "$chip" "$oldest_macos" > "$chip_c_compiler"
chmod +x "$chip_c_compiler"

echo "Release build of $app_name $version for $release_system into $release_folder"

# ------------------------------------------------------------------------------------------------------- steps

print_step_title "Programs (Release)"
build_target "window ($WINDOW_PROGRAM)" release "$release_folder"
build_target "splash launcher (goggles_launcher)" launcher-release "$release_folder"
build_target "console launcher (console/goggles_launcher)" launcher-console-release "$release_folder/console"
build_target "command line (goggles_cli)" cli-release "$release_folder"

print_step_title "App bundle ($app_name.app)"
# a new bundle every time: an older one could keep files this version no longer has
rm -rf -- "$app_bundle"
mkdir -p "$app_bundle/Contents/MacOS" "$app_bundle/Contents/Resources"
mv -f "$release_folder/$WINDOW_PROGRAM" "$app_bundle/Contents/MacOS/$WINDOW_PROGRAM"
cp -f "$RAVEN_VENDOR_FOLDER/$RAVEN_INSTALL_NAME" "$app_bundle/Contents/MacOS/"
cp -f "$APP_ICON_FILE" "$app_bundle/Contents/Resources/AppIcon.icns"
cat > "$app_bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>$WINDOW_PROGRAM</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_IDENTIFIER</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$app_name</string>
    <key>CFBundleDisplayName</key>
    <string>$app_name</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$version</string>
    <key>CFBundleVersion</key>
    <string>$version</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST
plutil -lint "$app_bundle/Contents/Info.plist" > /dev/null
step_results+=("ok    app bundle")

print_step_title "Raven's library"
for old_library in "$release_folder"/libraven*.dylib; do
	[ -e "$old_library" ] || continue
	[ -e "$RAVEN_VENDOR_FOLDER/$(basename "$old_library")" ] && continue
	echo "  removing the older $old_library"
	rm -f -- "$old_library"
done
cp -P "$RAVEN_VENDOR_FOLDER"/libraven*.dylib "$release_folder/"
step_results+=("ok    Raven's library next to the launcher")

print_step_title "Signing (ad hoc)"
# the programs, Raven's copy in the .app, then the bundle (its signature covers what is inside)
for program in "$release_folder/goggles_launcher" "$release_folder/goggles_cli" "$release_folder/console/goggles_launcher" \
	"$app_bundle/Contents/MacOS/$RAVEN_INSTALL_NAME"; do
	run_build_command "signed $(basename "$program")" codesign --force --sign - "$program"
done
run_build_command "signed $app_name.app" codesign --force --sign - "$app_bundle"

# ------------------------------------------------------------------------------------------------------ the check

print_step_title "Check"
missing_files=()
for expected_file in "$app_name.app/Contents/MacOS/$WINDOW_PROGRAM" "$app_name.app/Contents/Info.plist" \
	"$app_name.app/Contents/Resources/AppIcon.icns" goggles_launcher console/goggles_launcher goggles_cli; do
	[ -e "$release_folder/$expected_file" ] || missing_files+=("$expected_file")
done
stale_libraries=()
for vendor_library in "$RAVEN_VENDOR_FOLDER"/libraven*.dylib; do
	library_name="$(basename "$vendor_library")"
	cmp -s "$vendor_library" "$release_folder/$library_name" || stale_libraries+=("$library_name")
done
# the .app's copy is the vendor's library with a signature of its own (so not the same bytes): the same build when
# it has the same install name and the same UUID for each chip (the linker's id of that build)
# (otool's header lines, "<path> (architecture x86_64):", name the file, so they are left out)
library_identity() { otool -D "$1" | grep -v ':$' | sort -u; dwarfdump --uuid "$1" | awk '{ print $2, $3 }'; }
vendor_raven_identity="$(library_identity "$RAVEN_VENDOR_FOLDER/$RAVEN_INSTALL_NAME")"
app_raven_identity="$(library_identity "$app_bundle/Contents/MacOS/$RAVEN_INSTALL_NAME")"
if [ "$vendor_raven_identity" != "$app_raven_identity" ]; then
	printf 'Raven in vendor/:\n%s\nRaven in the .app:\n%s\n' "$vendor_raven_identity" "$app_raven_identity"
	stale_libraries+=("$app_name.app: $RAVEN_INSTALL_NAME")
fi
# every program must be code for the chosen chip (the C files included: a wrong zstd fails to link, but check anyway)
wrong_architecture=()
for program in "$app_bundle/Contents/MacOS/$WINDOW_PROGRAM" "$release_folder/goggles_launcher" \
	"$release_folder/console/goggles_launcher" "$release_folder/goggles_cli"; do
	[ -e "$program" ] || continue
	[ "$(lipo -archs "$program")" = "$chip" ] || wrong_architecture+=("$(basename "$program"): $(lipo -archs "$program")")
done
codesign --verify --deep --strict "$app_bundle" || stale_libraries+=("$app_name.app's signature")

echo
for step_result in "${step_results[@]}"; do echo "  $step_result"; done
echo
otool -L "$app_bundle/Contents/MacOS/$WINDOW_PROGRAM"
[ ${#missing_files[@]} -eq 0 ] || printf '\033[31mMissing from the release: %s\033[0m\n' "${missing_files[*]}"
[ ${#stale_libraries[@]} -eq 0 ] || printf '\033[31mNot the vendor'"'"'s copy, or not signed: %s\033[0m\n' "${stale_libraries[*]}"
[ ${#wrong_architecture[@]} -eq 0 ] || printf '\033[31mNot '"$chip"': %s\033[0m\n' "${wrong_architecture[*]}"
if [ ${#missing_files[@]} -gt 0 ] || [ ${#stale_libraries[@]} -gt 0 ] || [ ${#wrong_architecture[@]} -gt 0 ]; then exit 1; fi

printf '\033[32mRelease ready in %s\033[0m\n' "$release_folder"
