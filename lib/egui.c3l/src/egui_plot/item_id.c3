<*
 Identifiers for the items within a plot (egui_plot/src/item_id.rs).
*>
module egui_plot;
import egui, std::collections::map, std::hash::fnv64a;

<*
 Identifies a `PlotItem` within a plot; only has to be unique within that plot. By default an item derives it
 from the name it was created with, but you can set one explicitly, e.g. with `Line.id`. Do that when the name
 changes between frames, or when several items share a name. Rust: `ItemId` (a non-zero u64 hash). The value 0 (`item_id::NONE`) is used
 where Rust has `Option<ItemId>::None`.
*>
typedef ItemId @constinit = ulong;

<* The inner value, a high-entropy hash. Rust: `ItemId::value`. *>
fn ulong ItemId.value(self) => (ulong)self;
<* Hash for use as a HashMap key (the id already is a hash). *>
fn uint ItemId.hash(self) => (uint)(self ^ (self >> 32));
<* Equality for use as a HashMap key. *>
fn bool ItemId.equals(self, ItemId other) => self == other;
<* True for `item_id::NONE` (Rust: `Option::None`). *>
fn bool ItemId.is_none(self) => self == 0;

<* Maximum number of ids in an `ItemIdSet`. *>
const usz ITEM_ID_SET_CAPACITY = 256;

<*
 A set of item ids. Rust: `ItemIdSet` (`IntSet<ItemId>`); here a fixed-capacity set (no allocation, so it can
 live in plot memory without being freed). Inserting into a full set is ignored.
*>
struct ItemIdSet
{
	ItemId[ITEM_ID_SET_CAPACITY] ids;  // the members, in insertion order
	usz len;  // number of members
}

<* Is `id` a member? *>
fn bool ItemIdSet.contains(&self, ItemId id)
{
	for (usz i = 0; i < self.len; i++) if (self.ids[i] == id) return true;
	return false;
}
<* Add `id`; returns true if it was not a member yet. *>
fn bool ItemIdSet.insert(&self, ItemId id)
{
	if (self.contains(id) || self.len == ITEM_ID_SET_CAPACITY) return false;
	self.ids[self.len++] = id;
	return true;
}
<* Remove `id`; returns true if it was a member. *>
fn bool ItemIdSet.remove(&self, ItemId id)
{
	for (usz i = 0; i < self.len; i++)
	{
		if (self.ids[i] != id) continue;
		for (usz j = i + 1; j < self.len; j++) self.ids[j - 1] = self.ids[j];
		self.len--;
		return true;
	}
	return false;
}
<* Number of members. *>
fn usz ItemIdSet.size(&self) => self.len;
<* True if there are no members. *>
fn bool ItemIdSet.is_empty(&self) => self.len == 0;
<* Remove all members. *>
fn void ItemIdSet.clear(&self) => self.len = 0;
<* The members as a slice. *>
fn ItemId[] ItemIdSet.as_slice(&self) => self.ids[:self.len];

<* A map from item ids to values (an `ItemId` already is a high-entropy hash). Rust: `ItemIdMap<V>`. *>
alias ItemIdMap <V> = HashMap {ItemId, V};

<* Constructors of `ItemId` (Rust: `ItemId::...`). *>
module egui_plot::item_id;
import egui_plot, egui, std::hash::fnv64a;

<* No item (Rust: `Option<ItemId>::None`). *>
const ItemId NONE = 0;

<* A non-zero id from a 64-bit hash. *>
fn ItemId from_hash(ulong hash) => hash == 0 ? (ItemId)1 : (ItemId)egui::mix64(hash ^ 0x9E3779B97F4A7C15) | 1;

<*
 Hash any source into an `ItemId`: a String hashes its bytes, any other value its raw bytes (so integers,
 structs of plain values etc. work). The same source always gives the same id. Rust: `ItemId::new(impl Hash)`.

 Prefer plain values (e.g. an `int[2]` of row and column) over formatting a String, which allocates.
*>
macro ItemId new(source)
{
	$if $defined(String s = source):
		String str = source;
		return from_hash(fnv64a::hash(str));
	$else
		var tmp = source;
		return from_hash(fnv64a::hash(((char*)&tmp)[:$Typeof(tmp)::size]));
	$endif
}
