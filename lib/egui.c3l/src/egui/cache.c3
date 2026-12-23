<*
 Caches of values computed from keys, evicted when not used for a pass (egui/src/cache/**), and the small fixed
 cache of egui/src/util/fixed_cache.rs. `Memory.caches` is the `CacheStorage` of a context.

 Caches for preventing the same value from being recomputed every frame. Computing the same thing each frame can
 be expensive, so often you want to save the result from the previous frame and reuse it.

 Enter `FrameCache`: it caches the results of a computation for one frame. If it is still used next frame, it is
 not recomputed. If it is not used next frame, it is evicted from the cache to save memory.

 You can access egui's caches via `Memory.caches`, found with `Context.memory_mut`.
*>
module egui;
import std::collections::map, std::collections::list, std::io;

<* Something that `CacheStorage` keeps and evicts. Rust: `egui::cache::CacheTrait`. *>
interface CacheTrait
{
	<* Call once per pass to evict what was not used. Rust: `CacheTrait::update`. *>
	fn void update();
	<* Number of values held. Rust: `CacheTrait::len`. *>
	fn usz len();
}

<* A cache of `CacheStorage`: the heap copy, and how to free it. *>
struct CacheStorageEntry @private
{
	CacheTrait cache;
	IdTypeDropFn drop;
}

<*
 A typemap of many caches, all implemented with `CacheTrait`, e.g. `FrameCache{ulong, Galley*}`, one of each type.
 Rust: `egui::cache::CacheStorage`.

 You can access egui's caches via `Memory.caches`, found with `Context.memory_mut`.
*>
struct CacheStorage
{
	HashMap{typeid, CacheStorageEntry} caches;
	Allocator allocator; // owns the map and the caches (a zero-initialized storage uses `mem` on first use)
}

<* Set up an empty storage whose caches are allocated with `allocator`. *>
fn void CacheStorage.init(&self, Allocator allocator = mem)
{
	self.allocator = allocator;
	self.caches.init(allocator);
}

<*
 The cache of type `$Cache` (a struct implementing `CacheTrait`), created zero-initialized on first use (a cache
 with an `allocator` field gets the storage's allocator). Rust: `CacheStorage::cache`.
*>
macro CacheStorage.cache(&self, $Cache)
{
	if (!self.caches.is_initialized()) self.init(self.allocator ?: mem);
	if (try e = self.caches.get($Cache::typeid)) return ($Cache*)e.cache.ptr;
	$Cache* c = alloc::new(self.allocator, $Cache);
	$if $defined(c.allocator):
		c.allocator = self.allocator;
	$endif
	IdTypeDropFn drop = null;
	$if $defined(c.free):
		drop = fn void(void* value) => (($Cache*)value).free();
	$endif
	self.caches.set($Cache::typeid, { c, drop });
	return c;
}

<* Total number of values in all caches. Rust: `CacheStorage::num_values`. *>
fn usz CacheStorage.num_values(&self)
{
	usz n;
	if (!self.caches.is_initialized()) return 0;
	self.caches.@each(; typeid t, CacheStorageEntry e) { n += e.cache.len(); };
	return n;
}

<* Call once per pass (done by `Memory.end_pass`): evicts unused values, and drops caches that became empty. Rust: `CacheStorage::update`. *>
fn void CacheStorage.update(&self)
{
	if (!self.caches.is_initialized()) return;
	List{typeid} to_remove;
	to_remove.init(tmem);
	self.caches.@each(; typeid t, CacheStorageEntry e) {
		e.cache.update();
		if (e.cache.len() == 0) to_remove.push(t);
	};
	foreach (t : to_remove)
	{
		CacheStorageEntry e = self.caches.get(t)!!;
		if (e.drop) e.drop(e.cache.ptr);
		alloc::free(self.allocator, e.cache.ptr);
		self.caches.remove(t);
	}
}

<* Free all caches. *>
fn void CacheStorage.free(&self)
{
	if (!self.caches.is_initialized()) return;
	self.caches.@each(; typeid t, CacheStorageEntry e) {
		if (e.drop) e.drop(e.cache.ptr);
		alloc::free(self.allocator, e.cache.ptr);
	};
	self.caches.free();
}

<* Rust: `impl Debug for CacheStorage`. *>
fn sz? CacheStorage.to_format(&self, Formatter* f) @dynamic
	=> f.printf("FrameCacheStorage[%d caches with %d elements]", self.caches.is_initialized() ? self.caches.len() : 0, self.num_values());

<*
 Caches generic over `Key` (hashable) and `Value`: `FrameCache{Key, Value}` and `FramePublisher{Key, Value}`.
*>
module egui::cache <Key, Value>;
import egui, std::collections::map, std::collections::list;

<*
 Something that does an expensive computation that we want to cache to save us from recomputing it each frame:
 computes a value from a key (Rust: `egui::cache::ComputerMut<Key, Value>`, a trait; a callback here).
*>
alias ComputerMut = fn Value(Key key, void* user);

<* A value and the generation it was last used in. *>
struct CachedValue @private
{
	uint generation;
	Value value;
}

<*
 Caches the results of a computation (by `computer`) for one frame.
 If it is still used next frame, it is not recomputed.
 If it is not used next frame, it is evicted from the cache to save memory (see `evict_cache`).
 Rust: `egui::cache::FrameCache<Value, Computer>`.
*>
struct FrameCache (CacheTrait)
{
	uint generation;
	ComputerMut computer; // computes missing values
	void* user; // passed to `computer`
	HashMap{ulong, CachedValue} cache; // by the key's hash
	Allocator allocator; // owns the map
}

<*
 Set up with the computer of missing values (and its `user` data, which together form Rust's computer); the map
 is allocated with `allocator`. Rust: `FrameCache::new`.
*>
fn FrameCache* FrameCache.init(&self, ComputerMut computer, void* user = null, Allocator allocator = mem)
{
	*self = { .computer = computer, .user = user, .allocator = allocator };
	self.cache.init(allocator);
	return self;
}

<* Free the cache (values are not freed). *>
fn void FrameCache.free(&self)
{
	if (self.cache.is_initialized()) self.cache.free();
}

<* Forget the values not used since the last call. Must be called once per pass. Rust: `FrameCache::evict_cache`. *>
fn void FrameCache.evict_cache(&self)
{
	if (!self.cache.is_initialized()) return;
	uint current = self.generation;
	List{ulong} stale;
	stale.init(tmem);
	self.cache.@each(; ulong k, CachedValue v) { if (v.generation != current) stale.push(k); };
	foreach (k : stale) self.cache.remove(k);
	self.generation++;
}

<*
 The value of `key`, computed if missing. Rust: `FrameCache::get`.
 @require self.computer != null : "call init first"
*>
fn Value* FrameCache.get(&self, Key key)
{
	ulong h = (ulong)key.hash();
	if (try c = self.cache.get_ref(h))
	{
		c.generation = self.generation;
		return &c.value;
	}
	self.cache.set(h, { self.generation, self.computer(key, self.user) });
	return &self.cache.get_ref(h)!!.value;
}

<* Rust: `impl CacheTrait for FrameCache` (evicts). *>
fn void FrameCache.update(&self) @dynamic => self.evict_cache();
<* Rust: `impl CacheTrait for FrameCache`. *>
fn usz FrameCache.len(&self) @dynamic => self.cache.is_initialized() ? (usz)self.cache.len() : 0;

<*
 Values published during a pass, kept until the end of the next pass (e.g. for reading something computed later
 in the previous pass). Rust: `egui::cache::FramePublisher<Key, Value>`.
*>
struct FramePublisher (CacheTrait)
{
	uint generation;
	HashMap{Key, CachedValue} cache;
	Allocator allocator; // owns the map (null: `mem`, see `init`)
}

<* Set up an empty publisher whose map is allocated with `allocator`. Rust: `FramePublisher::new`. *>
fn FramePublisher* FramePublisher.init(&self, Allocator allocator = mem)
{
	*self = { .allocator = allocator };
	self.cache.init(allocator);
	return self;
}

<* Free the storage (values are not freed). *>
fn void FramePublisher.free(&self)
{
	if (self.cache.is_initialized()) self.cache.free();
}

<* Publish the value. It will be available for the duration of this and the next frame. Rust: `FramePublisher::set`. *>
fn void FramePublisher.set(&self, Key key, Value value)
{
	if (!self.cache.is_initialized()) self.cache.init(self.allocator ?: mem);
	self.cache.set(key, { self.generation, value });
}

<* Retrieve the value of `key` if it was published this or the previous frame. Rust: `FramePublisher::get`. *>
fn Value*? FramePublisher.get(&self, Key key)
{
	if (!self.cache.is_initialized()) return NOT_FOUND~;
	return &self.cache.get_ref(key)!.value;
}

<* Forget the values not published since the last call. Rust: `FramePublisher::evict_cache`. *>
fn void FramePublisher.evict_cache(&self)
{
	if (!self.cache.is_initialized()) return;
	uint current = self.generation;
	List{Key} stale;
	stale.init(tmem);
	self.cache.@each(; Key k, CachedValue v) { if (v.generation != current) stale.push(k); };
	foreach (k : stale) self.cache.remove(k);
	self.generation++;
}

<* Rust: `impl CacheTrait for FramePublisher` (evicts). *>
fn void FramePublisher.update(&self) @dynamic => self.evict_cache();
<* Rust: `impl CacheTrait for FramePublisher`. *>
fn usz FramePublisher.len(&self) @dynamic => self.cache.is_initialized() ? (usz)self.cache.len() : 0;

<* A small fixed-size cache: each key hashes to one of `FIXED_CACHE_SIZE` slots, newer values replace older ones. *>
module egui::fixed_cache <Key, Value>;
import egui;

<* Number of slots of a `FixedCache`. *>
const usz FIXED_CACHE_SIZE = 1024;

<* Rust: `egui::util::FixedCache<K, V>` (crate-private in Rust). *>
struct FixedCache
{
	bool[FIXED_CACHE_SIZE] used;
	Key[FIXED_CACHE_SIZE] keys;
	Value[FIXED_CACHE_SIZE] values;
}

<* The value cached for `key`. Rust: `FixedCache::get`. *>
fn Value*? FixedCache.get(&self, Key key)
{
	usz bucket = (usz)((ulong)key.hash() % FIXED_CACHE_SIZE);
	if (!self.used[bucket] || !(self.keys[bucket] == key)) return NOT_FOUND~;
	return &self.values[bucket];
}

<* Cache a value (replacing whatever was in its slot). Rust: `FixedCache::set`. *>
fn void FixedCache.set(&self, Key key, Value value)
{
	usz bucket = (usz)((ulong)key.hash() % FIXED_CACHE_SIZE);
	self.used[bucket] = true;
	self.keys[bucket] = key;
	self.values[bucket] = value;
}
