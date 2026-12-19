<*
 Rebuilds the Archipelago client's libraries from source for the platform this script runs on (Windows x64 or Linux
 x64) and puts them into vendor/archipelago.c3l/linked-libs/<platform>, where project.json's `debug` and `release`
 targets link them (they are kept in git there, prebuilt, as Raven's are, so `c3c build` needs no C++ tools):

   - APCpp (APCpp.dll / libAPCpp.so): APCpp (vendor/apcpp, LGPL-2.1), unmodified. It carries IXWebSocket, jsoncpp,
     zlib and mbedTLS 3.6.4 (for wss://, archipelago.gg's secure connections) statically. Kept a library of its own, as
     APCpp builds it, so anyone can swap in their own APCpp build (the LGPL's terms).
   - the C wrapper (goggles_archipelago.dll + goggles_archipelago.lib / libgoggles_archipelago.so): the small C API over
     APCpp's C++ API (src/platform/archipelago/goggles_archipelago.cpp), which C3 calls through vendor/archipelago.c3l's
     `extern fn`.

 Run it from the project folder (on Linux, or in WSL: `wsl c3c compile-run ...` from the same folder):

     c3c compile-run --output-dir build scripts/build_archipelago.c3

 then `c3c compile-run --output-dir build scripts/copy_raven_libs.c3` puts the new libraries next to the programs.

 Windows x64: needs CMake (3.24 or newer), Ninja and LLVM (clang-cl, clang++, lld-link) on the PATH, with Visual
 Studio's C++ tools (clang finds their headers and libraries itself). Why clang-cl for APCpp: its CMake build compiles
 mbedTLS with MSVC flags (/W3, /utf-8) on Windows, which the clang driver doesn't take. The C runtime is the DLL one
 (MultiThreadedDLL / -fms-runtime-lib=dll), as everywhere else here: the DLLs need vcruntime140.dll and msvcp140.dll.
 CMake is told not to use an OpenSSL or a pkg-config jsoncpp it may find on this computer, so the build is the same
 everywhere: APCpp's own bundled zlib, jsoncpp and mbedTLS.

 Linux x64: needs only a C and a C++ compiler and tar, no CMake: gcc and g++ (build-essential), or others named by
 $CC and $CXX (scripts/linux_toolchain.sh sets them to `zig cc` and `zig c++` wrappers when gcc is missing). The same sources as APCpp's CMake build with its
 bundled libraries (the mbedTLS, IXWebSocket, jsoncpp and zlib file lists and macros of their CMakeLists), compiled
 directly, several at once: a CMake build on Linux would take the computer's own OpenSSL and zlib instead, and players'
 computers may have other versions or none. So the two libraries need nothing but glibc: libstdc++ and libgcc are
 linked in statically (-static-libstdc++, their symbols kept private with --exclude-libs), as players' Linux versions
 may have an older libstdc++ than the one this is built with. Each library finds the other next to itself
 (rpath $ORIGIN), and the programs find them next to themselves (vendor/archipelago.c3l's manifest).
*>
module build_archipelago;
import std::io, std::io::file, std::io::path, std::os::process, std::os::env, std::collections::list, std::sort;

const String APCPP_SOURCE_FOLDER = "vendor/apcpp";
const String WRAPPER_SOURCE = "src/platform/archipelago/goggles_archipelago.cpp";

// ---------------------------------------------------------------------------------------------- Windows x64

const String WINDOWS_APCPP_BUILD_FOLDER = "build/archipelago/apcpp";
const String WINDOWS_WRAPPER_BUILD_FOLDER = "build/archipelago/wrapper";
const String WINDOWS_LINKED_LIBS_FOLDER = "vendor/archipelago.c3l/linked-libs/windows-x64";

const String[] WINDOWS_APCPP_CMAKE_OPTIONS = {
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

const String[] WINDOWS_WRAPPER_FLAGS = {
	"--target=x86_64-pc-windows-msvc",
	"-std=c++17",
	"-O2",
	"-fms-runtime-lib=dll",
	"-shared",
	"-Ivendor/apcpp",
};

// ------------------------------------------------------------------------------------------------ Linux x64

const String LINUX_BUILD_FOLDER = "build/archipelago/linux-x64";
const String LINUX_LINKED_LIBS_FOLDER = "vendor/archipelago.c3l/linked-libs/linux-x64";
<* APCpp's mbedTLS, as its CMakeLists unpacks it (vendor/apcpp keeps the release archive). *>
const String MBEDTLS_ARCHIVE = "vendor/apcpp/mbedtls-3.6.4.tar.bz2";
const String MBEDTLS_FOLDER_NAME = "mbedtls-3.6.4";
const String APCPP_LIBRARY_FILE_NAME = "libAPCpp.so";
const String WRAPPER_LIBRARY_FILE_NAME = "libgoggles_archipelago.so";

<* Every object file: position-independent (it goes into a shared library), optimized as CMake's Release. *>
const String[] LINUX_COMMON_FLAGS = { "-O2", "-fPIC", "-pthread" };
<*
 The bundled libraries' own functions stay inside libAPCpp.so (only APCpp's API is exported), so they can never
 clash with another copy of zlib or mbedTLS in the same program.
*>
const String[] LINUX_HIDDEN_C_FLAGS = { "-fvisibility=hidden" };
const String[] LINUX_HIDDEN_CPP_FLAGS = { "-fvisibility=hidden", "-fvisibility-inlines-hidden" };
<* zlib's CMakeLists defines these on Linux. *>
const String[] ZLIB_FLAGS = { "-DHAVE_UNISTD_H", "-DHAVE_STDARG_H", "-Ivendor/apcpp/zlib" };
<* zlib's library files (its CMakeLists' ZLIB_SRCS): not the examples or the contrib folder. *>
const String[] ZLIB_SOURCE_NAMES = {
	"adler32.c", "compress.c", "crc32.c", "deflate.c", "gzclose.c", "gzlib.c", "gzread.c", "gzwrite.c", "infback.c",
	"inffast.c", "inflate.c", "inftrees.c", "trees.c", "uncompr.c", "zutil.c",
};
<* The TLS backends IXWebSocket has for other platforms or other TLS libraries (APCpp uses mbedTLS here). *>
const String[] IXWEBSOCKET_OTHER_TLS_SOURCES = { "IXSocketAppleSSL.cpp", "IXSocketOpenSSL.cpp" };
<*
 The macros IXWebSocket's CMakeLists gives its own files and, as PUBLIC, APCpp's: TLS through mbedTLS 3, and
 permessage-deflate through zlib.
*>
const String[] IXWEBSOCKET_DEFINES = {
	"-DIXWEBSOCKET_USE_TLS", "-DIXWEBSOCKET_USE_MBED_TLS", "-DIXWEBSOCKET_USE_MBED_TLS_MIN_VERSION_3",
	"-DIXWEBSOCKET_USE_ZLIB",
};
const String[] APCPP_SOURCE_NAMES = { "Archipelago.cpp", "Archipelago_DataStorageSim.cpp", "Archipelago_Gifting.cpp" };
<*
 Both libraries: stripped (as the Windows release DLLs carry no debug information), libstdc++ and libgcc linked in
 (module comment) with their symbols private, no undefined symbol left for later (-z defs), and the other library
 looked for next to this one.
*>
const String[] LINUX_LINK_FLAGS = {
	"-shared", "-pthread", "-s", "-static-libstdc++", "-static-libgcc", "-Wl,--exclude-libs,ALL", "-Wl,-z,defs",
	"-Wl,-rpath,$ORIGIN",
};

// --------------------------------------------------------------------------------------------------- helpers

<* Linux: the C compiler, $CC when set (scripts/linux_toolchain.sh), else gcc. One program: no arguments in it. *>
fn String linux_c_compiler() => env::tget_var("CC") ?? "gcc";
<* Linux: the C++ compiler (and the libraries' linker), $CXX when set, else g++. *>
fn String linux_cpp_compiler() => env::tget_var("CXX") ?? "g++";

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

// ---------------------------------------------------------------------------------------------- Windows x64

<* APCpp.dll and its import library, with APCpp's own CMake build. *>
fn bool build_windows_apcpp()
{
	List{String} configure_command;
	configure_command.tinit();
	configure_command.push_all({ "cmake", "-S", APCPP_SOURCE_FOLDER, "-B", WINDOWS_APCPP_BUILD_FOLDER });
	configure_command.push_all(WINDOWS_APCPP_CMAKE_OPTIONS);
	if (!run_command_and_report(configure_command.array_view())) return false;
	return run_command_and_report({ "cmake", "--build", WINDOWS_APCPP_BUILD_FOLDER, "--target", "APCpp" });
}

<* goggles_archipelago.dll (and its import library, which clang writes next to it), linked with APCpp.lib. *>
fn bool build_windows_wrapper()
{
	path::mkdir(WINDOWS_WRAPPER_BUILD_FOLDER, recursive: true) ?? false;
	List{String} compile_command;
	compile_command.tinit();
	compile_command.push("clang++");
	compile_command.push_all(WINDOWS_WRAPPER_FLAGS);
	compile_command.push_all({ WRAPPER_SOURCE, string::tformat("%s/APCpp.lib", WINDOWS_APCPP_BUILD_FOLDER),
		"-o", string::tformat("%s/goggles_archipelago.dll", WINDOWS_WRAPPER_BUILD_FOLDER) });
	return run_command_and_report(compile_command.array_view());
}

fn bool build_and_copy_windows_libraries()
{
	if (!build_windows_apcpp())
	{
		io::eprintn("\nAPCpp didn't build (see the output above).");
		return false;
	}
	if (!build_windows_wrapper())
	{
		io::eprintn("\nThe C wrapper didn't build (see the output above).");
		return false;
	}
	io::printn("\nCopying the libraries:");
	path::mkdir(WINDOWS_LINKED_LIBS_FOLDER, recursive: true) ?? false;
	if (!copy_file_and_report(string::tformat("%s/APCpp.dll", WINDOWS_APCPP_BUILD_FOLDER),
		string::tformat("%s/APCpp.dll", WINDOWS_LINKED_LIBS_FOLDER))) return false;
	foreach (file_name : (String[]){ "goggles_archipelago.dll", "goggles_archipelago.lib" })
	{
		String source_file = string::tformat("%s/%s", WINDOWS_WRAPPER_BUILD_FOLDER, file_name);
		if (!copy_file_and_report(source_file, string::tformat("%s/%s", WINDOWS_LINKED_LIBS_FOLDER, file_name))) return false;
	}
	io::printfn("\nThe Archipelago libraries are in %s. Run scripts/copy_raven_libs.c3 to put them next to the programs.",
		WINDOWS_LINKED_LIBS_FOLDER);
	return true;
}

// ------------------------------------------------------------------------------------------------ Linux x64

<* One compiler run: one source file into one object file. *>
struct CompileJob
{
	String[] command_line;
	String source_file;
}

<* The files of `folder` whose names end with `extension`, sorted (so the build is the same every time), as paths. *>
fn String[]? source_files_in_folder(String folder, String extension, String[] left_out_names = {})
{
	PathList files = path::ls(tmem, path::tnew(folder)!, no_dirs: true)!;
	List{String} sources;
	sources.tinit();
	foreach (file_path : files)
	{
		String name = file_path.basename();
		if (!name.ends_with(extension)) continue;
		bool left_out = false;
		foreach (left_out_name : left_out_names) if (name == left_out_name) left_out = true;
		if (!left_out) sources.push(string::tformat("%s/%s", folder, name));
	}
	String[] sorted_sources = sources.array_view();
	quicksort(sorted_sources, fn int(String a, String b) => a.compare_to(b));
	return sorted_sources;
}

<*
 Adds a compile job for each of `sources`: `compiler`, the common flags, `flags`, then the file into
 <object folder>/<prefix>_<file name>.o. The prefix keeps files of the same name in two libraries apart.
*>
fn void add_compile_jobs(List{CompileJob}* jobs, List{String}* object_files, String compiler, String[] flags,
	String[] sources, String object_prefix, String object_folder)
{
	foreach (source_file : sources)
	{
		String object_file = string::tformat("%s/%s_%s.o", object_folder, object_prefix, path::tnew(source_file)!!.basename());
		List{String} command_line;
		command_line.tinit();
		command_line.push(compiler);
		command_line.push_all(LINUX_COMMON_FLAGS);
		command_line.push_all(flags);
		command_line.push_all({ "-c", source_file, "-o", object_file });
		jobs.push({ .command_line = command_line.array_view(), .source_file = source_file });
		object_files.push(object_file);
	}
}

<*
 Runs the compile jobs, as many at once as this computer has cores. True when every one succeeded; a failed one has
 its compiler's errors on this console, and stops the build once the ones already running are done.
*>
fn bool run_compile_jobs(CompileJob[] jobs)
{
	sz parallel_job_count = max((sz)1, (sz)os::num_cpu());
	io::printfn("\nCompiling %d files, %d at a time:", jobs.len, parallel_job_count);
	List{Process} running_processes;
	running_processes.tinit();
	List{String} running_sources;
	running_sources.tinit();
	bool every_job_succeeded = true;
	usz next_job = 0;
	while (next_job < jobs.len || running_processes.len() > 0)
	{
		while (every_job_succeeded && next_job < jobs.len && running_processes.len() < parallel_job_count)
		{
			CompileJob job = jobs[next_job++];
			Process? started = process::spawn(job.command_line, SpawnOptions.INHERIT_ENV | SpawnOptions.INHERIT_STDIO);
			if (catch start_fault = started)
			{
				io::eprintfn("Couldn't start %s: %s", job.command_line[0], start_fault);
				every_job_succeeded = false;
				break;
			}
			running_processes.push(started);
			running_sources.push(job.source_file);
		}
		if (running_processes.len() == 0) break;
		// the oldest first: the jobs take about the same time
		Process oldest = running_processes.pop_first()!!;
		String oldest_source = running_sources.pop_first()!!;
		CInt? exit_code = oldest.join();
		(void)oldest.destroy();
		if (catch join_fault = exit_code)
		{
			io::eprintfn("Lost the compiler of %s: %s", oldest_source, join_fault);
			every_job_succeeded = false;
		}
		else if (exit_code != 0)
		{
			io::eprintfn("Couldn't compile %s (see the errors above).", oldest_source);
			every_job_succeeded = false;
		}
		else
		{
			io::printfn("  %s", oldest_source);
		}
	}
	return every_job_succeeded;
}

<* Unpacks mbedTLS into the build folder (fresh each time, as APCpp's CMakeLists does). Its folder, or none. *>
fn String? unpack_mbedtls()
{
	String mbedtls_folder = string::tformat("%s/%s", LINUX_BUILD_FOLDER, MBEDTLS_FOLDER_NAME);
	if (path::is_dir(path::tnew(mbedtls_folder)!)) path::rmtree(path::tnew(mbedtls_folder)!)!;
	if (!run_command_and_report({ "tar", "xjf", MBEDTLS_ARCHIVE, "-C", LINUX_BUILD_FOLDER })) return io::FILE_NOT_FOUND~;
	return mbedtls_folder;
}

<* libAPCpp.so and libgoggles_archipelago.so into LINUX_BUILD_FOLDER (module comment). *>
fn bool build_linux_libraries()
{
	String object_folder = string::tformat("%s/obj", LINUX_BUILD_FOLDER);
	if (path::is_dir(path::tnew(object_folder)!!)) (void)path::rmtree(path::tnew(object_folder)!!);
	path::mkdir(object_folder, recursive: true) ?? false;
	String? mbedtls_folder = unpack_mbedtls();
	if (catch mbedtls_folder)
	{
		io::eprintfn("Couldn't unpack %s (tar and bzip2 are needed).", MBEDTLS_ARCHIVE);
		return false;
	}
	String mbedtls_include = string::tformat("-I%s/include", mbedtls_folder);

	List{CompileJob} jobs;
	jobs.tinit();
	List{String} object_files;
	object_files.tinit();

	String[]? mbedtls_sources = source_files_in_folder(string::tformat("%s/library", mbedtls_folder), ".c");
	String[]? jsoncpp_sources = source_files_in_folder("vendor/apcpp/jsoncpp/src/lib_json", ".cpp");
	String[]? ixwebsocket_sources = source_files_in_folder("vendor/apcpp/IXWebSocket/ixwebsocket", ".cpp",
		IXWEBSOCKET_OTHER_TLS_SOURCES);
	if (catch list_fault = mbedtls_sources, jsoncpp_sources, ixwebsocket_sources)
	{
		io::eprintfn("Couldn't list APCpp's sources: %s", list_fault);
		return false;
	}
	List{String} zlib_sources;
	zlib_sources.tinit();
	foreach (name : ZLIB_SOURCE_NAMES) zlib_sources.push(string::tformat("vendor/apcpp/zlib/%s", name));
	List{String} apcpp_sources;
	apcpp_sources.tinit();
	foreach (name : APCPP_SOURCE_NAMES) apcpp_sources.push(string::tformat("%s/%s", APCPP_SOURCE_FOLDER, name));

	List{String} flags;
	flags.tinit();
	flags.push_all(LINUX_HIDDEN_C_FLAGS);
	flags.push_all({ mbedtls_include, string::tformat("-I%s/library", mbedtls_folder) });
	add_compile_jobs(&jobs, &object_files, linux_c_compiler(), flags.array_view(), mbedtls_sources, "mbedtls", object_folder);

	flags.clear();
	flags.push_all(LINUX_HIDDEN_C_FLAGS);
	flags.push_all(ZLIB_FLAGS);
	add_compile_jobs(&jobs, &object_files, linux_c_compiler(), flags.array_view(), zlib_sources.array_view(), "zlib", object_folder);

	flags.clear();
	flags.push("-std=c++17");
	flags.push_all(LINUX_HIDDEN_CPP_FLAGS);
	flags.push("-Ivendor/apcpp/jsoncpp/include");
	add_compile_jobs(&jobs, &object_files, linux_cpp_compiler(), flags.array_view(), jsoncpp_sources, "jsoncpp", object_folder);

	flags.clear();
	flags.push("-std=c++17");
	flags.push_all(LINUX_HIDDEN_CPP_FLAGS);
	flags.push_all(IXWEBSOCKET_DEFINES);
	flags.push_all({ mbedtls_include, "-Ivendor/apcpp/zlib", "-Ivendor/apcpp/IXWebSocket" });
	add_compile_jobs(&jobs, &object_files, linux_cpp_compiler(), flags.array_view(), ixwebsocket_sources, "ixwebsocket", object_folder);

	// APCpp's own files keep the default visibility: their AP_* functions are the library's API
	flags.clear();
	flags.push("-std=c++17");
	flags.push_all(IXWEBSOCKET_DEFINES);
	flags.push_all({ "-Ivendor/apcpp", "-Ivendor/apcpp/IXWebSocket", "-Ivendor/apcpp/jsoncpp/include" });
	add_compile_jobs(&jobs, &object_files, linux_cpp_compiler(), flags.array_view(), apcpp_sources.array_view(), "apcpp", object_folder);

	if (!run_compile_jobs(jobs.array_view())) return false;

	String apcpp_library = string::tformat("%s/%s", LINUX_BUILD_FOLDER, APCPP_LIBRARY_FILE_NAME);
	List{String} link_command;
	link_command.tinit();
	link_command.push_all({ linux_cpp_compiler(), "-o", apcpp_library, string::tformat("-Wl,-soname,%s", APCPP_LIBRARY_FILE_NAME) });
	link_command.push_all(object_files.array_view());
	link_command.push_all(LINUX_LINK_FLAGS);
	if (!run_command_and_report(link_command.array_view())) return false;

	// the wrapper: only its goggles_ap_* functions are exported (GOGGLES_AP_API in its header)
	link_command.clear();
	link_command.push_all({ linux_cpp_compiler(), "-std=c++17", "-O2", "-fPIC" });
	link_command.push_all(LINUX_HIDDEN_CPP_FLAGS);
	link_command.push_all({ "-Ivendor/apcpp", WRAPPER_SOURCE, "-o", string::tformat("%s/%s", LINUX_BUILD_FOLDER, WRAPPER_LIBRARY_FILE_NAME),
		string::tformat("-Wl,-soname,%s", WRAPPER_LIBRARY_FILE_NAME), string::tformat("-L%s", LINUX_BUILD_FOLDER), "-lAPCpp" });
	link_command.push_all(LINUX_LINK_FLAGS);
	return run_command_and_report(link_command.array_view());
}

fn bool build_and_copy_linux_libraries()
{
	if (!build_linux_libraries())
	{
		io::eprintn("\nThe Archipelago libraries didn't build (see the output above).");
		return false;
	}
	io::printn("\nCopying the libraries:");
	path::mkdir(LINUX_LINKED_LIBS_FOLDER, recursive: true) ?? false;
	foreach (file_name : (String[]){ APCPP_LIBRARY_FILE_NAME, WRAPPER_LIBRARY_FILE_NAME })
	{
		if (!copy_file_and_report(string::tformat("%s/%s", LINUX_BUILD_FOLDER, file_name),
			string::tformat("%s/%s", LINUX_LINKED_LIBS_FOLDER, file_name))) return false;
	}
	io::printfn("\nThe Archipelago libraries are in %s. Run scripts/copy_raven_libs.c3 to put them next to the programs.",
		LINUX_LINKED_LIBS_FOLDER);
	return true;
}

fn int main(String[] args)
{
	if (!file::is_file(WRAPPER_SOURCE) || !file::is_file(string::tformat("%s/CMakeLists.txt", APCPP_SOURCE_FOLDER)))
	{
		io::eprintfn("Can't find %s or %s. Run this from the project folder (the one with project.json).",
			WRAPPER_SOURCE, APCPP_SOURCE_FOLDER);
		return 1;
	}
	$if env::WIN32 && env::ARCH_TYPE == ArchType.X86_64:
		return build_and_copy_windows_libraries() ? 0 : 1;
	$else
		$if env::LINUX && env::ARCH_TYPE == ArchType.X86_64:
			return build_and_copy_linux_libraries() ? 0 : 1;
		$else
			io::eprintn("The Archipelago libraries are built for Windows x64 and Linux x64 only for now.");
			return 1;
		$endif
	$endif
}
