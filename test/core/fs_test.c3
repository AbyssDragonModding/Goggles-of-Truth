// Tests for the file operations of goggles::core::fs (src/core/fs.c3, src/platform/native_files.c3).
//
// Zig's src/core/fs.zig had no tests of its own (its callers' tests used it on temporary folders); these check every
// function against what the Zig version did, in a fresh folder under the system's temporary folder, never the repo.
module goggles::tests::core::fs;
import goggles::core::fs, goggles::platform::native_files;
import std::io, std::time;

<* A new empty folder under the system's temporary folder, allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_fs_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return folder;
}

fn void writing_and_reading_files() @test => @pool()
{
	String folder = make_scratch_folder("read_write");
	defer (void)fs::delete_tree(folder);
	String file_path = fs::join(tmem, folder, "data.bin");

	assert(fs::kind_of(file_path) == MISSING);
	fs::write_all(file_path, "hello world")!!;
	assert(fs::kind_of(file_path) == FILE);
	assert(fs::is_file(file_path) && !fs::is_dir(file_path) && fs::exists(file_path));
	assert(fs::is_dir(folder) && !fs::is_file(folder));
	assert(!fs::is_link(file_path) && !fs::is_link(folder));

	char[] contents = fs::read_all(tmem, file_path)!!;
	assert((String)contents == "hello world");
	char[4] start_buffer;
	assert((String)fs::read_start(file_path, &start_buffer)!! == "hell");
	char[64] long_buffer;
	assert((String)fs::read_start(file_path, &long_buffer)!! == "hello world");

	assert(fs::file_size(file_path)!! == 11);
	FileStamp stamp = fs::file_stamp(file_path)!!;
	assert(stamp.size == 11);
	assert(stamp.modified_nanoseconds == fs::modified_time(file_path)!!);
	assert(stamp.equals(fs::file_stamp(file_path)!!));
	FileStamp bigger = { .modified_nanoseconds = stamp.modified_nanoseconds, .size = 12 };
	assert(!stamp.equals(bigger));
	// a modification time near now: after 2020, before 2200
	assert(stamp.modified_nanoseconds > (int128)1_577_836_800 * 1_000_000_000);
	assert(stamp.modified_nanoseconds < (int128)7_258_118_400 * 1_000_000_000);

	// replacing shortens the file
	fs::write_all(file_path, "hi")!!;
	assert((String)fs::read_all(tmem, file_path)!! == "hi");
	// an empty file
	fs::write_all(file_path, "")!!;
	assert(fs::read_all(tmem, file_path)!!.len == 0);
	assert(fs::file_size(file_path)!! == 0);

	// touch keeps the contents and moves the time forward (or keeps it, on a coarse clock)
	fs::write_all(file_path, "abc")!!;
	int128 before_touch = fs::modified_time(file_path)!!;
	fs::touch(file_path)!!;
	assert(fs::modified_time(file_path)!! >= before_touch);
	assert((String)fs::read_all(tmem, file_path)!! == "abc");
}

fn void missing_paths_give_not_found() @test => @pool()
{
	String folder = make_scratch_folder("missing");
	defer (void)fs::delete_tree(folder);
	String missing = fs::join(tmem, folder, "nothing_here");
	String inside_missing = fs::join(tmem, missing, "file.txt");

	assert(fs::kind_of(missing) == MISSING && !fs::exists(missing));
	assert(fs::kind_of("") == MISSING);
	assert(!fs::is_link(missing) && !fs::is_link(""));
	assert(@catch(fs::read_all(tmem, missing)) == fs::NOT_FOUND);
	char[8] buffer;
	assert(@catch(fs::read_start(missing, &buffer)) == fs::NOT_FOUND);
	assert(@catch(fs::file_size(missing)) == fs::NOT_FOUND);
	assert(@catch(fs::modified_time(missing)) == fs::NOT_FOUND);
	assert(@catch(fs::file_stamp(missing)) == fs::NOT_FOUND);
	assert((fs::file_size(missing) ?? 7) == 7);
	assert(@catch(fs::touch(missing)) == fs::NOT_FOUND);
	assert(@catch(fs::delete_file(missing)) == fs::NOT_FOUND);
	assert(@catch(fs::write_all(inside_missing, "x")) == fs::NOT_FOUND);
	assert(@catch(fs::list_dir(tmem, missing)) == fs::NOT_FOUND);
	assert(@catch(fs::rename(missing, inside_missing)) == fs::NOT_FOUND);
	assert(@catch(fs::copy_file(missing, inside_missing)) == fs::NOT_FOUND);
	// deleting nothing is fine
	fs::delete_tree(missing)!!;
}

fn void folders_where_files_are_expected() @test => @pool()
{
	String folder = make_scratch_folder("wrong_kind");
	defer (void)fs::delete_tree(folder);
	String file_path = fs::join(tmem, folder, "file.txt");
	fs::write_all(file_path, "x")!!;

	// Zig: IsDir (IO_FAILED) for a folder opened as a file, NotDir (NOT_FOUND) for a file listed as a folder
	assert(@catch(fs::read_all(tmem, folder)) == fs::IO_FAILED);
	assert(@catch(fs::delete_file(folder)) == fs::IO_FAILED);
	assert(@catch(fs::list_dir(tmem, file_path)) == fs::NOT_FOUND);
	assert(@catch(fs::make_path(file_path)) == fs::NOT_FOUND);
	assert(@catch(fs::make_path(fs::join(tmem, file_path, "below"))) == fs::NOT_FOUND);
	assert(fs::is_dir(folder));
}

fn void make_path_creates_every_parent() @test => @pool()
{
	String folder = make_scratch_folder("make_path");
	defer (void)fs::delete_tree(folder);
	String deep = fs::join(tmem, folder, "a", "b", "c");
	fs::make_path(deep)!!;
	assert(fs::is_dir(deep));
	// again: already there
	fs::make_path(deep)!!;
	// with a trailing separator and '/' separators
	String other = string::tformat("%s/x/y/", folder);
	fs::make_path(other)!!;
	assert(fs::is_dir(fs::join(tmem, folder, "x", "y")));
}

fn void atomic_writes_leave_no_temporary_file() @test => @pool()
{
	String folder = make_scratch_folder("atomic");
	defer (void)fs::delete_tree(folder);
	String file_path = fs::join(tmem, folder, "checklist.toml");

	fs::write_atomic(file_path, "first")!!;
	assert((String)fs::read_all(tmem, file_path)!! == "first");
	fs::write_atomic(file_path, "second")!!;
	assert((String)fs::read_all(tmem, file_path)!! == "second");
	assert(!fs::exists(file_path.tconcat(".tmp")));

	fs::write_atomic_through(file_path, "third", ".overlay.tmp")!!;
	assert((String)fs::read_all(tmem, file_path)!! == "third");
	assert(!fs::exists(file_path.tconcat(".overlay.tmp")));
	String[] names = fs::list_dir(tmem, folder)!!;
	assert(names.len == 1 && names[0] == "checklist.toml");
}

fn void rename_replaces_the_destination() @test => @pool()
{
	String folder = make_scratch_folder("rename");
	defer (void)fs::delete_tree(folder);
	String old_path = fs::join(tmem, folder, "old.txt");
	String new_path = fs::join(tmem, folder, "new.txt");
	fs::write_all(old_path, "old")!!;
	fs::write_all(new_path, "new")!!;
	fs::rename(old_path, new_path)!!;
	assert(!fs::exists(old_path));
	assert((String)fs::read_all(tmem, new_path)!! == "old");

	// folders rename too
	String sub = fs::join(tmem, folder, "sub");
	String moved = fs::join(tmem, folder, "moved");
	fs::make_path(sub)!!;
	fs::rename(sub, moved)!!;
	assert(fs::is_dir(moved) && !fs::exists(sub));
}

fn void deleting_files_and_trees() @test => @pool()
{
	String folder = make_scratch_folder("delete");
	defer (void)fs::delete_tree(folder);
	String file_path = fs::join(tmem, folder, "file.txt");
	fs::write_all(file_path, "x")!!;
	fs::delete_file(file_path)!!;
	assert(!fs::exists(file_path));

	// delete_tree takes a single file too
	fs::write_all(file_path, "x")!!;
	fs::delete_tree(file_path)!!;
	assert(!fs::exists(file_path));

	String tree = fs::join(tmem, folder, "tree");
	fs::make_path(fs::join(tmem, tree, "a", "b"))!!;
	fs::make_path(fs::join(tmem, tree, "empty"))!!;
	fs::write_all(fs::join(tmem, tree, "top.txt"), "1")!!;
	fs::write_all(fs::join(tmem, tree, "a", "mid.txt"), "2")!!;
	fs::write_all(fs::join(tmem, tree, "a", "b", "low.txt"), "3")!!;
	fs::delete_tree(tree)!!;
	assert(!fs::exists(tree));
	assert(fs::is_dir(folder));
}

fn void copying_files_and_trees() @test => @pool()
{
	String folder = make_scratch_folder("copy");
	defer (void)fs::delete_tree(folder);
	String source = fs::join(tmem, folder, "source");
	fs::make_path(fs::join(tmem, source, "inner", "deeper"))!!;
	fs::write_all(fs::join(tmem, source, "a.txt"), "alpha")!!;
	fs::write_all(fs::join(tmem, source, "inner", "b.txt"), "beta")!!;
	// bigger than one copy chunk
	char[] big = mem::temp_array(char, 200_000);
	foreach (index, &c : big) *c = (char)(index * 7);
	fs::write_all(fs::join(tmem, source, "inner", "deeper", "big.bin"), big)!!;

	String dest = fs::join(tmem, folder, "dest");
	fs::copy_tree(source, dest)!!;
	assert((String)fs::read_all(tmem, fs::join(tmem, dest, "a.txt"))!! == "alpha");
	assert((String)fs::read_all(tmem, fs::join(tmem, dest, "inner", "b.txt"))!! == "beta");
	assert(fs::read_all(tmem, fs::join(tmem, dest, "inner", "deeper", "big.bin"))!! == big);
	assert(!fs::exists(fs::join(tmem, dest, "a.txt.copy.tmp")));

	// copy_file replaces the destination
	String a_copy = fs::join(tmem, folder, "a_copy.txt");
	fs::write_all(a_copy, "something longer than alpha")!!;
	fs::copy_file(fs::join(tmem, source, "a.txt"), a_copy)!!;
	assert((String)fs::read_all(tmem, a_copy)!! == "alpha");
	// the copy is a new write: its time is not older than the source's
	assert(fs::modified_time(a_copy)!! >= fs::modified_time(fs::join(tmem, source, "a.txt"))!!);
}

fn void listing_folders() @test => @pool()
{
	String folder = make_scratch_folder("list");
	defer (void)fs::delete_tree(folder);
	assert(fs::list_dir(tmem, folder)!!.len == 0);
	foreach (name : (String[]){ "b.txt", "a.txt", "B2.txt", "ab", "a" })
	{
		fs::write_all(fs::join(tmem, folder, name), name)!!;
	}
	fs::make_path(fs::join(tmem, folder, "zz_folder"))!!;

	String[] sorted = fs::list_dir_sorted(mem, folder)!!;
	defer fs::free_names(mem, sorted);
	String[] expected = { "B2.txt", "a", "a.txt", "ab", "b.txt", "zz_folder" };
	assert(sorted.len == expected.len);
	foreach (index, name : expected) assert(sorted[index] == name, "%d: %s != %s", index, sorted[index], name);

	String[] unsorted = fs::list_dir(mem, folder)!!;
	defer fs::free_names(mem, unsorted);
	assert(unsorted.len == 6);
}

fn void sort_names_uses_byte_order() @test
{
	String[] names = { "b", "a", "B", "ab", "", "a" };
	fs::sort_names(names);
	String[] expected = { "", "B", "a", "a", "ab", "b" };
	foreach (index, name : expected) assert(names[index] == name);
}

fn void absolute_resolves_against_the_current_folder() @test => @pool()
{
	String current = (String)path::tcwd()!!;
	String resolved_current = fs::absolute(tmem, ".")!!;
	assert(fs::same_path(resolved_current, fs::resolve_for(fs::NATIVE_PATH_STYLE, tmem, { current })));
	String child = fs::absolute(tmem, "some/child/../file.txt")!!;
	assert(fs::same_path(child, fs::join(tmem, resolved_current, "some", "file.txt")));
	assert(fs::is_inside(resolved_current, child));

	String folder = make_scratch_folder("absolute");
	defer (void)fs::delete_tree(folder);
	// an absolute path stays where it is
	assert(fs::same_path(fs::absolute(tmem, folder)!!, fs::resolve_for(fs::NATIVE_PATH_STYLE, tmem, { folder })));
}

fn void write_executable_sets_the_execute_bits() @test => @pool()
{
	String folder = make_scratch_folder("executable");
	defer (void)fs::delete_tree(folder);
	String script = fs::join(tmem, folder, "run.sh");
	fs::write_executable(script, "#!/bin/sh\n")!!;
	assert((String)fs::read_all(tmem, script)!! == "#!/bin/sh\n");
	$if native_files::FILES_HAVE_EXECUTE_BIT:
		assert(native_files::permission_bits_of(script)!! == 0o755);
	$endif
}
