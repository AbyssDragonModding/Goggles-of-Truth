<*
 Rebuilds the Archipelago client's libraries for Windows x64 from source and puts them into
 vendor/archipelago.c3l/linked-libs/windows-x64, where project.json's `debug` target links them (they are kept in git
 there, prebuilt, as Raven's are, so `c3c build` works without CMake):

   - APCpp.dll: APCpp (vendor/apcpp, LGPL-2.1), unmodified, with its own CMake build. It carries IXWebSocket, jsoncpp,
     zlib and mbedTLS 3.6.4 (for wss://, archipelago.gg's secure connections) statically. Kept a DLL of its own, as
     APCpp builds it, so anyone can swap in their own APCpp build (the LGPL's terms).
   - goggles_archipelago.dll + goggles_archipelago.lib: the small C wrapper over APCpp's C++ API
     (src/platform/archipelago/goggles_archipelago.cpp), which C3 calls through vendor/archipelago.c3l's `extern fn`.

 Run it from the project folder:

     c3c compile-run --output-dir build scripts/build_archipelago.c3

 then `c3c compile-run --output-dir build scripts/copy_raven_libs.c3` puts the new DLLs next to the Debug programs.

 Needs CMake (3.24 or newer), Ninja and LLVM (clang-cl, clang++, lld-link) on the PATH, with Visual Studio's C++
 tools (clang finds their headers and libraries itself). Why clang-cl for APCpp: its CMake build compiles mbedTLS
 with MSVC flags (/W3, /utf-8) on Windows, which the clang driver doesn't take. The C runtime is the DLL one
 (MultiThreadedDLL / -fms-runtime-lib=dll), as everywhere else here: the DLLs need vcruntime140.dll and msvcp140.dll.
 CMake is told not to use an OpenSSL or a pkg-config jsoncpp it may find on this computer, so the build is the same
 everywhere: APCpp's own bundled zlib, jsoncpp and mbedTLS.

 Windows x64 only for now: on Linux and macOS APCpp builds the same way (a .so / .dylib), but the C3 side, the
 manifest and the copy scripts don't take them yet.
*>
module build_archipelago;
import std::io, std::io::file, std::io::path, std::os::process, std::collections::list;

const String APCPP_SOURCE_FOLDER = "vendor/apcpp";
const String APCPP_BUILD_FOLDER = "build/archipelago/apcpp";
const String WRAPPER_SOURCE = "src/platform/archipelago/goggles_archipelago.cpp";
const String WRAPPER_BUILD_FOLDER = "build/archipelago/wrapper";
<* Where the libraries go: archipelago.c3l's linked-libs for this platform. *>
const String LINKED_LIBS_FOLDER = "vendor/archipelago.c3l/linked-libs/windows-x64";

const String[] APCPP_CMAKE_OPTIONS = {
	"-G", "Ninja",
	"-Wno-dev",
	"-DCMAKE_BUILD_TYPE=Release",
	"-DCMAKE_C_COMPILER=clang-cl",
	"-DCMAKE_CXX_COMPILER=clang-cl",
	"-DCMAKE_LINKER=lld-link",
	"-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL",
	// APCpp's own copies, never what this computer happens to have
	"-DBUNDLED_JSONCPP=ON",
	"-DCMAKE_DISABLE_FIND_PACKAGE_OpenSSL=ON",
	"-DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=ON",
};

const String[] WRAPPER_FLAGS = {
	"--target=x86_64-pc-windows-msvc",
	"-std=c++17",
	"-O2",
	"-fms-runtime-lib=dll",
	"-shared",
	"-Ivendor/apcpp",
};

<* Runs one command with this console's output, and says whether it ended with exit code 0. *>
fn bool run_command_and_report(String[] command_line)
{
	io::printfn("\n> %s", string::tjoin(command_line, " "));
	int? exit_code = process::run(command_line, SpawnOptions.INHERIT_ENV | SpawnOptions.INHERIT_STDIO);
	if (catch start_fault = exit_code)
	{
		io::eprintfn("Couldn't start %s: %s", command_line[0], start_fault);
		return false;
	}
	return exit_code == 0;
}

<* Copies `source_file` to `destination_file`, saying why when it can't. *>
fn bool copy_file_and_report(String source_file, String destination_file)
{
	char[]? file_bytes = file::load_temp(source_file);
	if (catch read_fault = file_bytes)
	{
		io::eprintfn("Couldn't read %s: %s", source_file, read_fault);
		return false;
	}
	if (catch write_fault = file::save(destination_file, file_bytes))
	{
		io::eprintfn("Couldn't write %s: %s", destination_file, write_fault);
		return false;
	}
	io::printfn("  %s -> %s", source_file, destination_file);
	return true;
}

<* APCpp.dll and its import library, with APCpp's own CMake build. *>
fn bool build_apcpp()
{
	List{String} configure_command;
	configure_command.tinit();
	configure_command.push_all({ "cmake", "-S", APCPP_SOURCE_FOLDER, "-B", APCPP_BUILD_FOLDER });
	configure_command.push_all(APCPP_CMAKE_OPTIONS);
	if (!run_command_and_report(configure_command.array_view())) return false;
	return run_command_and_report({ "cmake", "--build", APCPP_BUILD_FOLDER, "--target", "APCpp" });
}

<* goggles_archipelago.dll (and its import library, which clang writes next to it), linked with APCpp.lib. *>
fn bool build_wrapper()
{
	path::mkdir(WRAPPER_BUILD_FOLDER, recursive: true) ?? false;
	List{String} compile_command;
	compile_command.tinit();
	compile_command.push("clang++");
	compile_command.push_all(WRAPPER_FLAGS);
	compile_command.push_all({ WRAPPER_SOURCE, string::tformat("%s/APCpp.lib", APCPP_BUILD_FOLDER),
		"-o", string::tformat("%s/goggles_archipelago.dll", WRAPPER_BUILD_FOLDER) });
	return run_command_and_report(compile_command.array_view());
}

fn int main(String[] args)
{
	$if !env::WIN32 || env::ARCH_TYPE != ArchType.X86_64:
		io::eprintn("The Archipelago libraries are built for Windows x64 only for now.");
		return 1;
	$endif
	if (!file::is_file(WRAPPER_SOURCE) || !file::is_file(string::tformat("%s/CMakeLists.txt", APCPP_SOURCE_FOLDER)))
	{
		io::eprintfn("Can't find %s or %s. Run this from the project folder (the one with project.json).",
			WRAPPER_SOURCE, APCPP_SOURCE_FOLDER);
		return 1;
	}
	if (!build_apcpp())
	{
		io::eprintn("\nAPCpp didn't build (see the output above).");
		return 1;
	}
	if (!build_wrapper())
	{
		io::eprintn("\nThe C wrapper didn't build (see the output above).");
		return 1;
	}
	io::printn("\nCopying the libraries:");
	path::mkdir(LINKED_LIBS_FOLDER, recursive: true) ?? false;
	if (!copy_file_and_report(string::tformat("%s/APCpp.dll", APCPP_BUILD_FOLDER), string::tformat("%s/APCpp.dll", LINKED_LIBS_FOLDER))) return 1;
	foreach (file_name : (String[]){ "goggles_archipelago.dll", "goggles_archipelago.lib" })
	{
		String source_file = string::tformat("%s/%s", WRAPPER_BUILD_FOLDER, file_name);
		if (!copy_file_and_report(source_file, string::tformat("%s/%s", LINKED_LIBS_FOLDER, file_name))) return 1;
	}
	io::printfn("\nThe Archipelago libraries are in %s. Run scripts/copy_raven_libs.c3 to put them next to the Debug programs.",
		LINKED_LIBS_FOLDER);
	return 0;
}
