<*
 Debug builds remember how each `Id` and `IdSalt` was built, so that formatting one with `%s` prints its source,
 e.g. `Id::unique("a").with("b").with(7)` or `IdSalt::new("foo")` instead of an opaque hash
 (egui/src/id.rs `id_source`, egui/src/id_salt.rs `id_salt_source`).

 Only enabled in safe (debug) builds (Rust: `#[cfg(debug_assertions)]`). Entries that have not been seen recently
 are purged by `id_source::end_pass` (called from `Context.end_pass`) once a map grows past `PURGE_THRESHOLD`.

 Rust keeps one process-wide map behind a lock; this port keeps one per thread (no locking), allocated outside of
 the user's allocator so it does not show up as a leak.
*>
module egui::id_source;
import egui, std::collections::map, std::io;

<* Is the source memory enabled? Rust: `cfg(debug_assertions)`. *>
const bool ENABLED = env::COMPILER_SAFE_MODE;

<* Longer sources keep only their last `MAX_SOURCE_LEN` bytes, prefixed with "…". *>
const usz MAX_SOURCE_LEN = 1024;

<* Maps with at most this many entries are never purged. *>
const usz PURGE_THRESHOLD = 10_000;

<* The current generation, bumped once per pass by `end_pass`. Rust: `GENERATION`. *>
tlocal ulong generation;

<* A remembered source. *>
struct Entry
{
	String source; // how the key was built (allocated with the map's allocator)
	ulong last_seen; // generation of the last time the key was built
}

<* Remembers how keys (raw `Id` or `IdSalt` values) were built. Rust: `id_source::SourceMap<K>`. *>
struct SourceMap
{
	HashMap{ulong, Entry} map;
	Allocator allocator;
}

<* Allocate with `allocator`. *>
fn void SourceMap.init(&self, Allocator allocator)
{
	self.allocator = allocator;
	self.map.init(allocator);
}

<* Free all entries. *>
fn void SourceMap.free(&self)
{
	if (!self.map.is_initialized()) return;
	self.map.@each(; ulong key, Entry entry) { entry.source.free(self.allocator); };
	self.map.free();
}

<* Number of remembered keys. *>
fn usz SourceMap.len(&self) => self.map.is_initialized() ? (usz)self.map.len() : 0;

<*
 Mark `key` as seen this generation, remembering `#format_source` (a String, evaluated only when the key is new)
 the first time. Rust: `SourceMap::touch_or_insert_with`.
*>
macro void SourceMap.@touch_or_insert_with(&self, ulong key, #format_source)
{
	if (try entry = self.map.get_ref(key))
	{
		entry.last_seen = generation;
		return;
	}
	@pool()
	{
		String source = #format_source;
		self.map.set(key, { truncate(self.allocator, source), generation });
	};
}

<* How `key` was built. Rust: `SourceMap::get`. *>
fn String? SourceMap.get(&self, ulong key)
{
	if (!self.map.is_initialized()) return NOT_FOUND~;
	Entry* entry = self.map.get_ref(key)!;
	return entry.source;
}

<* If the map is larger than `PURGE_THRESHOLD`, forget the keys not seen in `gen` or the generation before. Rust: `SourceMap::purge`. *>
fn void SourceMap.purge(&self, ulong gen)
{
	if (self.len() <= PURGE_THRESHOLD) return;
	@pool()
	{
		foreach (key : self.map.keys(tmem))
		{
			Entry entry = self.map.get(key)!!;
			if (gen <= entry.last_seen + 1) continue;
			entry.source.free(self.allocator);
			self.map.remove(key);
		}
	};
}

<* A copy of `source` (with `allocator`), keeping only its last `MAX_SOURCE_LEN` bytes after a "…". *>
fn String truncate(Allocator allocator, String source)
{
	if (source.len <= MAX_SOURCE_LEN) return source.copy(allocator);
	usz start = source.len - MAX_SOURCE_LEN;
	while (start < source.len && (source[start] & 0xC0) == 0x80) start++; // ceil to a char boundary
	return string::format(allocator, "…%s", source[start..]);
}

tlocal SourceMap id_map @private;
tlocal SourceMap salt_map @private;

<* The allocator of the per-thread maps: not the (possibly leak tracking) user allocator. *>
macro Allocator map_allocator() @private
{
	$if env::LIBC:
		return &allocators::LIBC_ALLOCATOR;
	$else
		return mem;
	$endif
}

<* The sources of the ids of this thread. *>
fn SourceMap* ids()
{
	if (!id_map.map.is_initialized()) id_map.init(map_allocator());
	return &id_map;
}

<* The sources of the id salts of this thread. *>
fn SourceMap* salts()
{
	if (!salt_map.map.is_initialized()) salt_map.init(map_allocator());
	return &salt_map;
}

<* Start a new generation and purge what was not seen recently. Rust: `id_source::end_pass`. *>
fn void end_pass()
{
	$if ENABLED:
		ulong gen = generation++;
		ids().purge(gen);
		salts().purge(gen);
	$endif
}

<* Remember that `id` was made by `Id::unique(#source_debug)`. Rust: `id_source::insert_root`. *>
macro void @insert_root(Id id, #source_debug)
{
	$if ENABLED:
		ids().@touch_or_insert_with((ulong)id, string::tformat("Id::unique(%s)", #source_debug));
	$endif
}

<* Remember that `id` was made by `parent.with(#salt_debug)`. Rust: `id_source::insert_child`. *>
macro void @insert_child(Id id, Id parent, #salt_debug)
{
	$if ENABLED:
		ids().@touch_or_insert_with((ulong)id, string::tformat("%s.with(%s)", parent, #salt_debug));
	$endif
}

<* Remember that `salt` was made from `#source_debug`. Rust: `id_salt_source::maybe_insert`. *>
macro void @insert_salt(IdSalt salt, #source_debug)
{
	$if ENABLED:
		salts().@touch_or_insert_with((ulong)salt, #source_debug);
	$endif
}

<*
 `s` as a Rust debug string literal: quoted, with `"` `\` and control characters escaped. A single allocation
 from `allocator` that the caller frees with `text.free(allocator)`.
*>
fn String debug_str(String s, Allocator allocator = tmem)
{
	DString out;
	out.init(tmem);
	out.append_char('"');
	foreach (c : s)
	{
		switch (c)
		{
			case '"': out.append("\\\"");
			case '\\': out.append("\\\\");
			case '\n': out.append("\\n");
			case '\r': out.append("\\r");
			case '\t': out.append("\\t");
			default: out.append_char(c);
		}
	}
	out.append_char('"');
	return out.str_view().copy(allocator);
}

<* How a source value (string, integer, `Id` or `IdSalt`) prints in Rust's `{:?}` (frame allocated). *>
macro String debug_source(source)
{
	$switch $Typeof(source):
		$case Id:
			return string::tformat("%s", source);
		$case IdSalt:
			return string::tformat("%s", source);
		$default:
			$if types::is_int($Typeof(source)):
				return string::tformat("%d", source);
			$else
				String s = source;
				return debug_str(s);
			$endif
	$endswitch
}

module egui;
import std::io;

<* Prints how the id was built in debug builds (e.g. `Id::unique("a").with("b")`), else `id_XXXX`. Rust: `impl Debug for Id`. *>
fn sz? Id.to_format(&self, Formatter* f) @dynamic
{
	if (*self == ID_NULL) return f.print("Id::NULL");
	$if id_source::ENABLED:
		if (try source = id_source::ids().get((ulong)*self)) return f.print(source);
	$endif
	return f.printf("id_%04X", (ulong)*self & 0xFFFF);
}

<* Prints how the salt was built in debug builds (e.g. `IdSalt::new("foo")`), else `salt_XXXX`. Rust: `impl Debug for IdSalt`. *>
fn sz? IdSalt.to_format(&self, Formatter* f) @dynamic
{
	$if id_source::ENABLED:
		if (try source = id_source::salts().get((ulong)*self)) return f.printf("IdSalt::new(%s)", source);
	$endif
	return f.printf("salt_%04X", (ulong)*self & 0xFFFF);
}

<* The id of `self` combined with a salt value, without remembering a source. Rust: `Id::hash_with_salt`. *>
fn Id Id.hash_with_salt(self, ulong salt_value) @private => (Id)mix64((ulong)self ^ salt_value) | 1;
