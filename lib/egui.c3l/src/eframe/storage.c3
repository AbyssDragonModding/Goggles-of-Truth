<*
 eframe::Storage: persistence of app state between runs (Rust eframe's `persistence` feature
 and its `eframe::Storage` trait). `Storage` is an interface over a flat map of string keys to string
 values; eframe's implementation is `FileStorage` natively and `LocalStorage` on the web. eframe loads it
 at start, hands it to App.save (on exit and every App.auto_save_interval seconds) and writes it back.
 Implement `Storage` on your own type for another backend.

 Where it lives (like Rust eframe, through the `directories` crate's data dir):
   Windows  %APPDATA%\<app_id>\data\app.ron
   Linux    $XDG_DATA_HOME/<app_id>/app.ron   (or ~/.local/share/<app_id>/app.ron)
   macOS    ~/Library/Application Support/<app_id>/app.ron
   Web      localStorage item "<app_id>"

 The file keeps Rust's name but not its RON syntax (C3 has no serde): one `key=value` per line,
 sorted by key, with `\\`, `\n`, `\r` and `\=` escaped in both key and value. Values are
 typically built with `eframe::set_value` / read with `eframe::get_value`:

   fn void MyApp.save(&self, eframe::Storage storage) @dynamic
   {
       eframe::set_value(storage, "age", self.age);
       storage.set_string("name", self.name.str_view());
   }

   fn void MyApp.on_start(&self, Context* ctx, eframe::Frame* frame) @dynamic
   {
       if (try s = frame.storage()) self.age = eframe::get_value(s, "age", int) ?? 42;
   }
*>
module eframe;
import std::io, std::collections::list, std::sort, std::core::env;

<* One key/value pair of a Storage (both owned by the storage). *>
struct StorageEntry
{
	String key;
	String value;
}

<*
 A place where you can store custom data in a way that persists when you restart the app: key/value persistence
 (Rust: the `eframe::Storage` trait). On the web this is backed by local storage, on desktop by the file system.
 See `CreationContext.storage` and `App.save`.
*>
interface Storage
{
	<* Get the value for the given key. Rust: `Storage::get_string`. *>
	fn String? get_string(String key);
	<* Set the value for the given key. Rust: `Storage::set_string`. *>
	fn void set_string(String key, String value);
	<* Remove a given key, if stored. Rust: `Storage::remove_string`. *>
	fn void remove_string(String key);
	<* Write-to-disk or similar: write the storage to where it is kept. Rust: `Storage::flush` (which logs errors instead of returning them). *>
	fn void? flush();
}

<* `get_value` / `get_string`: no value under this key, or it does not parse as the asked type. *>
excuse NO_SUCH_KEY;

<*
 The fields of eframe's storage (`FileStorage` natively, `LocalStorage` on the web); the methods below are
 shared by both through the `StorageImpl` alias. Free with `free`.
*>
struct StorageData
{
	<* Allocates the entries, their keys and values, and the location (given to `init`). *>
	Allocator allocator;
	<* The entries, unordered (sorted when written). *>
	List{StorageEntry} entries;
	<* Where `flush` writes: a file path natively, the localStorage key on the web; empty = memory only. *>
	String location;
	<* Changed since the last flush. *>
	bool dirty;
}

<*
 Set up an empty storage that `flush` writes to `location` (empty: never written). Its entries are allocated with
 `allocator`. Free with `free`.
*>
fn void StorageImpl.init(&self, String location = "", Allocator allocator = mem)
{
	self.allocator = allocator;
	self.entries = {};
	self.dirty = false;
	self.entries.init(allocator);
	self.location = location.copy(allocator);
}

<* Free all entries. *>
fn void StorageImpl.free(&self)
{
	if (!self.allocator) return;   // never initialized
	foreach (e : self.entries)
	{
		e.key.free(self.allocator);
		e.value.free(self.allocator);
	}
	self.entries.free();
	self.location.free(self.allocator);
	self.entries = {};
	self.location = {};
	self.dirty = false;
}

<* Number of stored keys. *>
fn sz StorageImpl.len(&self) => self.entries.len();

<* The value stored under `key`; it stays valid until the key is set again or the storage is freed. *>
fn String? StorageImpl.get_string(&self, String key) @dynamic
{
	foreach (e : self.entries) if (e.key == key) return e.value;
	return NO_SUCH_KEY~;
}

<* Store `value` (copied) under `key`. *>
fn void StorageImpl.set_string(&self, String key, String value) @dynamic
{
	foreach (&e : self.entries)
	{
		if (e.key != key) continue;
		if (e.value == value) return;
		e.value.free(self.allocator);
		e.value = value.copy(self.allocator);
		self.dirty = true;
		return;
	}
	self.entries.push({ key.copy(self.allocator), value.copy(self.allocator) });
	self.dirty = true;
}

<* Remove `key`, if stored. *>
fn void StorageImpl.remove_string(&self, String key) @dynamic
{
	foreach (i, e : self.entries)
	{
		if (e.key != key) continue;
		e.key.free(self.allocator);
		e.value.free(self.allocator);
		self.entries.remove_at(i);
		self.dirty = true;
		return;
	}
}

<* Append `s` to `out` with `\`, newline, CR and `=` escaped. *>
fn void escape_to(DString* out, String s) @local
{
	foreach (c : s)
	{
		switch (c)
		{
			case '\\': out.append("\\\\");
			case '\n': out.append("\\n");
			case '\r': out.append("\\r");
			case '=': out.append("\\=");
			default: out.append_char(c);
		}
	}
}

<* Undo `escape_to`: a single allocation from `allocator` that the caller frees with `text.free(allocator)`. *>
fn String unescape(Allocator allocator, String s) @local
{
	DString out;
	out.init(tmem, s.len);
	for (sz i = 0; i < s.len; i++)
	{
		char c = s[i];
		if (c == '\\' && i + 1 < s.len)
		{
			c = s[++i];
			switch (c)
			{
				case 'n': c = '\n';
				case 'r': c = '\r';
				default: break;
			}
		}
		out.append_char(c);
	}
	return out.str_view().copy(allocator);
}

<*
 The storage as text: `key=value` lines, sorted by key. A single allocation from `allocator` that the caller
 frees with `text.free(allocator)` (never a literal, even when the storage is empty).
*>
fn String StorageImpl.to_text(&self, Allocator allocator)
{
	if (!self.entries.len()) return "".copy(allocator);
	// Built in tmem and copied out: a DString's view is not a block `allocator` can free.
	DString out;
	out.init(tmem);
	// Scratch copy to sort (not `allocator`: it may be the caller's tmem inside a pool we must not grow).
	StorageEntry[] sorted = alloc::clone_slice(self.allocator, self.entries.array_view());
	defer alloc::free(self.allocator, sorted);
	sort::quicksort(sorted, fn int(StorageEntry a, StorageEntry b) => a.key.compare_to(b.key));
	foreach (e : sorted)
	{
		escape_to(&out, e.key);
		out.append_char('=');
		escape_to(&out, e.value);
		out.append_char('\n');
	}
	return out.str_view().copy(allocator);
}

<* Add the `key=value` lines of `text` (the `to_text` format); lines without an unescaped `=` are skipped. *>
fn void StorageImpl.parse(&self, String text)
{
	usz i = 0;
	while (i < text.len)
	{
		usz end = i;
		while (end < text.len && text[end] != '\n') end++;
		String line = text[i:end - i];
		i = end + 1;
		if (line.len && line[^1] == '\r') line = line[:line.len - 1];
		// Find the first '=' that is not escaped.
		for (sz j = 0; j < line.len; j++)
		{
			if (line[j] == '\\') { j++; continue; }
			if (line[j] != '=') continue;
			@pool()
			{
				self.set_string(unescape(tmem, line[:j]), unescape(tmem, line[j + 1..]));
			};
			break;
		}
	}
}

<* Write the storage to its `location` if it changed (eframe::Storage::flush). *>
fn void? StorageImpl.flush(&self) @dynamic
{
	if (!self.dirty || !self.location.len) return;
	@pool()
	{
		backend_save(self.location, self.to_text(tmem))!;
	};
	self.dirty = false;
}

<*
 Replace the contents with what is saved at `location` (missing = empty; empty = memory only, nothing is read) and
 flush there from now on. Keeps the allocator of `init`.
 @require self.allocator != null : "init the storage first"
*>
fn void StorageImpl.load_from(&self, String location)
{
	Allocator allocator = self.allocator;
	self.free();
	self.init(location, allocator);
	if (!location.len) return;
	@pool()
	{
		char[]? data = backend_load(tmem, location);
		if (try data) self.parse((String)data);
	};
	self.dirty = false;
}

<*
 Turn an app name into an id that is safe as a directory / key name: letters, digits, `-`, `_`,
 `.` and spaces are kept, every run of other bytes becomes one `_` (allocated with `allocator`).
*>
fn String sanitize_app_id(Allocator allocator, String app_name)
{
	DString out;
	out.init(tmem, app_name.len);
	bool replaced;
	foreach (c : app_name)
	{
		bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == ' ';
		if (!ok && replaced) continue;   // one '_' per run of other characters (UTF-8 sequences, ...)
		out.append_char(ok ? c : '_');
		replaced = !ok;
	}
	String s = out.str_view().trim();
	return (s.len ? s : "app").copy(allocator);
}

<*
 Where the storage of `app_id` is kept (see the module docs); allocated with `allocator`.
 On the web this is the localStorage key.
*>
fn String storage_location(Allocator allocator, String app_id)
{
	String id = sanitize_app_id(tmem, app_id);
	$if env::WASM:
		return id.copy(allocator);
	$else
		return string::format(allocator, "%s%sapp.ron", data_dir(tmem, id), env::WIN32 ? "\\" : "/");
	$endif
}

<*
 The storage of `app_id`, loaded from its default location (empty if nothing was saved yet).
 Its entries are allocated with `allocator`. Free it with `free`. This is what `Frame.storage()` returns when the app
 runs with an app id.
*>
fn StorageImpl storage_for(String app_id, Allocator allocator = mem)
{
	StorageImpl s;
	s.init(allocator: allocator);
	@pool()
	{
		s.load_from(storage_location(tmem, app_id));
	};
	return s;
}

<* `try_get_value`: the stored text of the key does not parse as the asked type (Rust: the `ron` decode error). *>
excuse INVALID_VALUE;

<*
 Parse the stored text of `key` as `$Type` (bool, integer, float, enum or String; Strings stay owned by the storage),
 telling a missing key apart from a broken value (Rust: `eframe::try_get_value`, which returns `Ok(None)` for a missing
 key and `Err` for a value that does not decode).
 @return? NO_SUCH_KEY : "nothing is stored under `key`"
 @return? INVALID_VALUE : "the stored text is not a `$Type`"
*>
macro try_get_value(Storage storage, String key, $Type)
{
	String s = storage.get_string(key)!;
	$switch:
		$case $Type::typeid == bool::typeid:
			if (s == "true") return true;
			if (s == "false") return false;
			return INVALID_VALUE~;
		$case $Type::typeid == String::typeid:
			return s;
		$case types::is_float($Type):
			return ($Type)s.to_double() ?? INVALID_VALUE~;
		$case types::is_int($Type):
			$if types::is_signed($Type):
				long? v = s.to_long();
				if (catch v) return INVALID_VALUE~;
				if (v < $Type::min || v > $Type::max) return INVALID_VALUE~;
				return ($Type)v;
			$else
				ulong? v = s.to_ulong();
				if (catch v) return INVALID_VALUE~;
				if (v > $Type::max) return INVALID_VALUE~;
				return ($Type)v;
			$endif
		$case $Type::kind == ENUM:
			int? ordinal = s.to_int();
			if (catch ordinal) return INVALID_VALUE~;
			if (ordinal < 0 || ordinal >= $Type::values.len) return INVALID_VALUE~;
			return $Type::from_ordinal(ordinal);
		$default:
			$error "eframe::try_get_value supports bool, integers, floats, enums and String";
	$endswitch
}

<*
 Get and parse the value stored at `key` as `$Type` (eframe::get_value): like `try_get_value`, but a value that does
 not decode is reported as missing (Rust logs the decode error and returns `None`). Use `try_get_value` to distinguish
 between these cases.
 @return? NO_SUCH_KEY : "nothing (valid) is stored under `key`"
*>
macro get_value(Storage storage, String key, $Type)
{
	$Type? v = try_get_value(storage, key, $Type);
	if (catch err = v)
	{
		if (err == INVALID_VALUE) io::eprintfn("eframe: failed to decode the stored value of %s", key);
		return NO_SUCH_KEY~;
	}
	return v;
}

<* Store `value` (bool, integer, float, enum or String) as text under `key` (eframe::set_value). *>
macro void set_value(Storage storage, String key, value)
{
	var $Type = $Typeof(value);
	@pool()
	{
		$switch:
			$case $Type::typeid == bool::typeid:
				storage.set_string(key, value ? "true" : "false");
			$case $Type::typeid == String::typeid:
				storage.set_string(key, value);
			$case types::is_float($Type):
				storage.set_string(key, string::tformat("%.9g", value));
			$case $Type::kind == ENUM:
				storage.set_string(key, string::tformat("%d", value.ordinal));
			$case types::is_int($Type):
				storage.set_string(key, string::tformat("%d", value));
			$default:
				$error "eframe::set_value supports bool, integers, floats, enums and String";
		$endswitch
	};
}

// ---------------------------------------------------------------------------
// Native: files, written atomically (temp file + rename).

module eframe @feat(!WASM);
import std::io, std::core::env, std::os::env;

<*
 eframe's storage on desktop: a key-value store backed by a file on disk (Rust:
 `eframe::native::file_storage::FileStorage`). Used to restore egui state, window position/size and app state.
*>
struct FileStorage (Storage)
{
	inline StorageData data;
}

<* The storage type of this platform, which the shared methods are written for. *>
alias StorageImpl = FileStorage;

<*
 The folder where eframe will store its state (Rust: `eframe::storage_dir`), allocated with `allocator`. The `app_id`
 is either the `ViewportBuilder.app_id` of `NativeOptions.viewport` or the `app_name` argument of `run_native`.
   Linux   $XDG_DATA_HOME (if absolute) or ~/.local/share, then `app_id` lowercased without whitespace
   macOS    ~/Library/Application Support/`app_id` with whitespace replaced by '-'
   Windows  %APPDATA%\`app_id`\data
 @return? NOT_FOUND : "no home / roaming folder is known, or the OS has no such folder (Android, iOS, ...)"
*>
fn String? storage_dir(String app_id, Allocator allocator = mem)
{
	$switch:
		$case env::WIN32:
			String? base = env::tget_var("APPDATA");
			if (catch base) return NOT_FOUND~;
			if (!base.len) return NOT_FOUND~;
			return string::format(allocator, "%s\\%s\\data", base, app_id);
		$case env::DARWIN:
			String? home = env::tget_var("HOME");
			if (catch home) return NOT_FOUND~;
			DString id;
			id.init(tmem);
			foreach (c : app_id) id.append_char(c.is_space() ? '-' : c);
			return string::format(allocator, "%s/Library/Application Support/%s", home, id.str_view());
		$case env::ANDROID:
			return NOT_FOUND~;
		$default:
			DString id;
			id.init(tmem);
			foreach (c : app_id) if (!c.is_space()) id.append_char(c.to_lower());
			String? xdg = env::tget_var("XDG_DATA_HOME");
			if (try xdg && xdg.starts_with("/")) return string::format(allocator, "%s/%s", xdg, id.str_view());
			String? home = env::tget_var("HOME");
			if (catch home) return NOT_FOUND~;
			return string::format(allocator, "%s/.local/share/%s", home, id.str_view());
	$endswitch
}

<* The data directory of `app_id`: `storage_dir`, or "." when there is none (allocated with `allocator`). *>
fn String data_dir(Allocator allocator, String app_id) => storage_dir(app_id, allocator) ?? ".".copy(allocator);

<* The contents of the file at `location`. *>
fn char[]? backend_load(Allocator allocator, String location) @private => file::load(allocator, location);

<* Write `text` to `location` through a temporary file, creating the directory. *>
fn void? backend_save(String location, String text) @private
{
	sz? slash = location.rindex_of_char(env::WIN32 ? '\\' : '/');
	if (try slash)
	{
		Path dir = path::tnew(location[:slash])!;
		if (!path::exists(dir)) path::mkdir(dir, true)!;
	}
	String tmp = string::tformat("%s.tmp", location);
	defer catch file::delete(tmp);   // don't leave a partial temporary file behind
	file::save(tmp, text)!;
	replace_file(tmp, location)!;
}

module eframe @feat(WIN32);
import std::io;

extern fn CInt move_file_ex_w(WString from, WString to, CUInt flags) @cname("MoveFileExW") @local;

<* Move `from` over `to` (MoveFileExW with MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH). *>
fn void? replace_file(String from, String to) @private
{
	if (!move_file_ex_w(from.to_temp_wstring()!, to.to_temp_wstring()!, 0x1 | 0x8)) return io::GENERAL_ERROR~;
}

module eframe @feat(!WASM & !WIN32);
import std::io;

extern fn CInt c_rename(ZString from, ZString to) @cname("rename") @local;

<* Move `from` over `to` (POSIX rename, atomic on the same file system). *>
fn void? replace_file(String from, String to) @private
{
	if (c_rename(from.zstr_tcopy(), to.zstr_tcopy()) != 0) return io::GENERAL_ERROR~;
}

// ---------------------------------------------------------------------------
// Web: localStorage (egui.js).

module eframe @feat(WASM);
import egui_web;

<* eframe's storage on the web: a `localStorage` item (Rust: `eframe::web::storage::LocalStorage`). *>
struct LocalStorage (Storage)
{
	inline StorageData data;
}

<* The storage type of this platform, which the shared methods are written for. *>
alias StorageImpl = LocalStorage;

<* The localStorage item `location`. *>
fn char[]? backend_load(Allocator allocator, String location) @private => egui_web::storage_get(allocator, location);

<* Store `text` as localStorage item `location`. *>
fn void? backend_save(String location, String text) @private => egui_web::storage_set(location, text);

<* Constructors of `FileStorage` (Rust: `FileStorage::from_app_id`). *>
module eframe::file_storage @feat(!WASM);
import eframe;

<*
 Find a good place to put the files that the OS likes: the storage of `app_id` in its `storage_dir` (file "app.ron"),
 loaded if it exists (Rust: `FileStorage::from_app_id`). Its entries are allocated with `allocator`.
 Free it with `free`.
 @return? NOT_FOUND : "the OS has no storage folder for apps"
*>
fn FileStorage? from_app_id(String app_id, Allocator allocator = mem)
{
	@pool()
	{
		String id = eframe::sanitize_app_id(tmem, app_id);
		String dir = eframe::storage_dir(id, tmem)!;
		FileStorage s;
		s.init(allocator: allocator);
		s.load_from(string::tformat("%s%sapp.ron", dir, env::WIN32 ? "\\" : "/"));
		return s;
	};
}
