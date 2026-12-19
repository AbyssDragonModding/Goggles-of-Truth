# The C and C++ compilers of the Linux builds (scripts/build_debug.sh and scripts/build_release.sh source this file).
#
# GCC first: gcc and g++ (build-essential). When either is missing, Zig's bundled clang as the backup: `zig cc` and
# `zig c++`. Set GOGGLES_COMPILER=gcc or GOGGLES_COMPILER=zig to pick one yourself.
#
# What uses them:
#   - c3c: the C files of the programs (zstd) and the link of every program, through `--cc` (C3C_COMPILER_OPTIONS);
#   - scripts/build_archipelago.c3, when the Archipelago client's libraries are rebuilt from source: it reads $CC and
#     $CXX (exported here).
#
# Why wrapper scripts for Zig: c3c's --cc, and the Archipelago build, run one program, and `zig cc` is two words. The
# wrappers (build/toolchain/zig-cc and zig-c++) also leave out -static-libstdc++ and -static-libgcc: Zig links its own
# C++ library (libc++) in statically anyway, and rejects those flags.
#
# After `choose_linux_compilers`: LINUX_COMPILER_NAME ("gcc" or "zig"), CC and CXX (exported),
# C3C_COMPILER_OPTIONS (an array: `c3c build <target> "${C3C_COMPILER_OPTIONS[@]}"`) and LINUX_COMPILER_DESCRIPTION
# (for the build's summary).

# Writes the Zig wrapper `$2` (in folder $1) that runs `zig $3`.
write_zig_wrapper() {
	local wrapper_folder="$1" wrapper_name="$2" zig_command="$3"
	mkdir -p "$wrapper_folder"
	cat > "$wrapper_folder/$wrapper_name" <<EOF
#!/bin/sh
# Written by scripts/linux_toolchain.sh: runs \`zig $zig_command\` (one program for c3c --cc and the Archipelago build).
for argument do
	shift
	case "\$argument" in
		-static-libstdc++|-static-libgcc) ;;   # Zig links its libc++ statically itself
		*) set -- "\$@" "\$argument" ;;
	esac
done
exec zig $zig_command "\$@"
EOF
	chmod +x "$wrapper_folder/$wrapper_name"
}

# Picks the compilers (see the top of this file); `$1` is the folder for the Zig wrappers. Stops the build when
# neither GCC nor Zig is there.
choose_linux_compilers() {
	local wrapper_folder="$1"
	local wanted="${GOGGLES_COMPILER:-}"
	local has_gcc=0 has_zig=0
	command -v gcc >/dev/null && command -v g++ >/dev/null && has_gcc=1
	command -v zig >/dev/null && has_zig=1

	case "$wanted" in
		""|gcc|zig) ;;
		*) echo "GOGGLES_COMPILER is '$wanted': it can be gcc or zig." >&2; exit 1 ;;
	esac
	if [ "$wanted" = "gcc" ] && [ "$has_gcc" -eq 0 ]; then
		echo "GOGGLES_COMPILER=gcc, but gcc or g++ isn't on the PATH (install build-essential)." >&2; exit 1
	fi
	if [ "$wanted" = "zig" ] && [ "$has_zig" -eq 0 ]; then
		echo "GOGGLES_COMPILER=zig, but zig isn't on the PATH." >&2; exit 1
	fi

	if [ "$wanted" != "zig" ] && [ "$has_gcc" -eq 1 ]; then
		LINUX_COMPILER_NAME="gcc"
		CC="$(command -v gcc)"
		CXX="$(command -v g++)"
		LINUX_COMPILER_DESCRIPTION="GCC $(gcc -dumpfullversion 2>/dev/null || gcc -dumpversion)"
	elif [ "$has_zig" -eq 1 ]; then
		LINUX_COMPILER_NAME="zig"
		local absolute_wrapper_folder
		mkdir -p "$wrapper_folder"
		absolute_wrapper_folder="$(cd "$wrapper_folder" && pwd)"
		write_zig_wrapper "$absolute_wrapper_folder" zig-cc "cc"
		write_zig_wrapper "$absolute_wrapper_folder" zig-c++ "c++"
		CC="$absolute_wrapper_folder/zig-cc"
		CXX="$absolute_wrapper_folder/zig-c++"
		if [ "$wanted" = "zig" ]; then
			LINUX_COMPILER_DESCRIPTION="Zig $(zig version) (zig cc / zig c++, picked with GOGGLES_COMPILER)"
		else
			LINUX_COMPILER_DESCRIPTION="Zig $(zig version) (zig cc / zig c++; no gcc/g++ found)"
			printf '\033[33mgcc/g++ not found: building with zig cc and zig c++ instead.\033[0m\n'
		fi
	else
		echo "No compiler: install gcc and g++ (build-essential), or put zig on the PATH as the backup." >&2
		exit 1
	fi
	export CC CXX
	C3C_COMPILER_OPTIONS=(--cc "$CC")
}
