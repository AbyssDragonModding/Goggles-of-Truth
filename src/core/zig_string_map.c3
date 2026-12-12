// A string-keyed hash table laid out exactly as Zig 0.17's std.StringHashMapUnmanaged: same hash (Wyhash, seed 0),
// same slots (linear probing from `hash & (capacity - 1)`), same 7-bit fingerprints, same tombstones, same growth
// (capacity 8 first, then the power of two above size * 100 / 80, entries moved over in slot order).
//
// Why not std::collections::map: where a Zig module wrote a hash map to disk in iteration order (diff_index.bin), the
// order of the entries is the order of the slots. Doing the same inserts and removals here puts every key in the same
// slot, so walking the slots (0 .. capacity) writes the same bytes as Zig did.
//
// Like Zig's unmanaged map it stores the key slices it is given and never copies or frees them: the owner of the
// map owns the keys. Not thread-safe.
module goggles::core::zig_string_map <Value>;
import goggles::core::wyhash;
import std::core::mem::alloc;

<* Zig's default_max_load_percentage. *>
const uint MAX_LOAD_PERCENTAGE = 80;
<* Zig: minimal_capacity, the capacity of the first grow. *>
const uint MINIMAL_CAPACITY = 8;

// A slot's metadata byte is Zig's packed struct { fingerprint: u7, used: u1 }: used = bit 7.
const char SLOT_FREE = 0;
const char SLOT_TOMBSTONE = 1;
const char SLOT_USED_BIT = 0x80;

struct ZigStringMap
{
	Allocator allocator;
	<* One byte per slot (free, tombstone, or used | fingerprint); empty until the first insert. *>
	char[] slot_states;
	String[] keys;
	Value[] values;
	<* Entries in use (Zig: size). *>
	uint size;
	<* Inserts left before the map must grow (Zig: available); tombstones count as taken until re-used. *>
	uint available;
}

<* Zig: getOrPut's result. When `found_existing` is false the value is uninitialized: fill it in. *>
struct GetOrPutResult
{
	String* key_ptr;
	Value* value_ptr;
	bool found_existing;
}

<* An empty map (Zig: `.empty`); nothing is allocated until the first insert. *>
fn ZigStringMap* ZigStringMap.init(&self, Allocator allocator)
{
	*self = { .allocator = allocator };
	return self;
}

<* Frees the table (not the keys, which belong to the map's owner). *>
fn void ZigStringMap.free(&self)
{
	self.release_table();
	self.size = 0;
	self.available = 0;
}

fn void ZigStringMap.release_table(&self)
{
	if (self.slot_states.len > 0)
	{
		alloc::free(self.allocator, self.slot_states.ptr);
		alloc::free(self.allocator, self.keys.ptr);
		alloc::free(self.allocator, self.values.ptr);
	}
	self.slot_states = {};
	self.keys = {};
	self.values = {};
}

fn uint ZigStringMap.count(&self) => self.size;

<* Number of slots; walk `0 .. capacity()` with `is_slot_used` to visit the entries in Zig's iteration order. *>
fn uint ZigStringMap.capacity(&self) => (uint)self.slot_states.len;

fn bool ZigStringMap.is_slot_used(&self, uint slot) => (self.slot_states[slot] & SLOT_USED_BIT) != 0;

fn char fingerprint_of(ulong key_hash) @private => (char)(key_hash >> (64 - 7));

<* Zig: Metadata.fill. *>
fn char used_slot_state(ulong key_hash) @private => SLOT_USED_BIT | fingerprint_of(key_hash);

<* Zig: capacityForSize: the power of two above size * 100 / 80. *>
fn uint capacity_for_size(uint size) @private
{
	ulong wanted = (ulong)size * 100 / MAX_LOAD_PERCENTAGE + 1;
	uint capacity = 1;
	while (capacity < wanted) capacity <<= 1;
	return capacity;
}

<* Zig: getIndex. The slot holding `key`, or -1. *>
fn sz ZigStringMap.slot_of(&self, String key)
{
	if (self.size == 0) return -1;
	ulong key_hash = wyhash::hash(0, key);
	uint mask = self.capacity() - 1;
	char wanted_state = used_slot_state(key_hash);
	uint probes_left = self.capacity();
	uint slot = (uint)(key_hash & mask);
	while (self.slot_states[slot] != SLOT_FREE && probes_left != 0)
	{
		if (self.slot_states[slot] == wanted_state && mem::equals(self.keys[slot], key)) return slot;
		probes_left--;
		slot = (slot + 1) & mask;
	}
	return -1;
}

<* The value stored for `key`, or null. The pointer is valid until the next insert. *>
fn Value* ZigStringMap.get_ptr(&self, String key)
{
	sz slot = self.slot_of(key);
	return slot < 0 ? null : &self.values[slot];
}

<* Zig: load(): the slots in use (tombstones not counted). *>
fn uint ZigStringMap.load(&self) => self.capacity() * MAX_LOAD_PERCENTAGE / 100 - self.available;

<* Zig: grow. A new table of `new_capacity` slots; entries move over in slot order. *>
fn void ZigStringMap.grow(&self, uint new_capacity)
{
	uint capacity = new_capacity < MINIMAL_CAPACITY ? MINIMAL_CAPACITY : new_capacity;
	ZigStringMap grown = {
		.allocator = self.allocator,
		.slot_states = alloc::new_array(self.allocator, char, capacity),
		.keys = alloc::new_array(self.allocator, String, capacity),
		.values = alloc::new_array(self.allocator, Value, capacity),
		.available = capacity * MAX_LOAD_PERCENTAGE / 100,
	};
	for (uint slot = 0; slot < self.capacity() && grown.size < self.size; slot++)
	{
		if (self.is_slot_used(slot)) grown.put_new_assume_capacity(self.keys[slot], self.values[slot]);
	}
	self.release_table();
	*self = grown;
}

<* Zig: putAssumeCapacityNoClobber (the key is not in the map, there is room). *>
fn void ZigStringMap.put_new_assume_capacity(&self, String key, Value value)
{
	ulong key_hash = wyhash::hash(0, key);
	uint mask = self.capacity() - 1;
	uint slot = (uint)(key_hash & mask);
	while (self.is_slot_used(slot)) slot = (slot + 1) & mask;
	self.available--;
	self.slot_states[slot] = used_slot_state(key_hash);
	self.keys[slot] = key;
	self.values[slot] = value;
	self.size++;
}

<*
 Zig: getOrPut. Grows first when no insert is left (even when the key is already there, as Zig does), then finds
 the key or takes the first tombstone on its probe path, else the free slot that ended the probe.
*>
fn GetOrPutResult ZigStringMap.get_or_put(&self, String key)
{
	if (self.available < 1) self.grow(capacity_for_size(self.load() + 1));

	ulong key_hash = wyhash::hash(0, key);
	uint mask = self.capacity() - 1;
	char wanted_state = used_slot_state(key_hash);
	uint probes_left = self.capacity();
	uint slot = (uint)(key_hash & mask);
	uint first_tombstone = self.capacity(); // none yet
	while (self.slot_states[slot] != SLOT_FREE && probes_left != 0)
	{
		if (self.slot_states[slot] == wanted_state && mem::equals(self.keys[slot], key))
		{
			return { .key_ptr = &self.keys[slot], .value_ptr = &self.values[slot], .found_existing = true };
		}
		if (first_tombstone == self.capacity() && self.slot_states[slot] == SLOT_TOMBSTONE) first_tombstone = slot;
		probes_left--;
		slot = (slot + 1) & mask;
	}
	if (first_tombstone < self.capacity()) slot = first_tombstone;
	self.available--;
	self.slot_states[slot] = wanted_state;
	self.keys[slot] = key;
	self.size++;
	return { .key_ptr = &self.keys[slot], .value_ptr = &self.values[slot], .found_existing = false };
}

<*
 Zig: fetchRemove. When `key` is there: copies the stored key and value out, leaves a tombstone, returns true.
*>
fn bool ZigStringMap.fetch_remove(&self, String key, String* removed_key, Value* removed_value)
{
	sz slot = self.slot_of(key);
	if (slot < 0) return false;
	*removed_key = self.keys[slot];
	*removed_value = self.values[slot];
	self.slot_states[slot] = SLOT_TOMBSTONE;
	self.keys[slot] = {};
	self.size--;
	self.available++;
	return true;
}
