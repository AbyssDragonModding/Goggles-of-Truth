<* Hashing helpers (Rust: `epaint::util`). *>
module epaint::util;

<* Something that hashes a stream of bytes into a 64-bit value (Rust: `core::hash::Hasher`). *>
interface Hasher
{
	<* Feed bytes into the hash. *>
	fn void write(char[] bytes);
	<* The hash of everything written so far. *>
	fn ulong finish();
}

<* A predictable 64-bit FNV-1a hasher, the default for `hash` (Rust uses ahash with fixed seeds). *>
struct FnvHasher (Hasher)
{
	ulong state;
}

<* Feed bytes into the hash. *>
fn void FnvHasher.write(&self, char[] bytes) @dynamic
{
	if (self.state == 0) self.state = 0xcbf29ce484222325;
	foreach (b : bytes)
	{
		self.state ^= b;
		self.state *= 0x100000001b3;
	}
}

<* The hash of everything written so far. *>
fn ulong FnvHasher.finish(&self) @dynamic => self.state == 0 ? 0xcbf29ce484222325 : self.state;

<* Write the bytes of `value` (the contents for slices) into `hasher`. *>
macro void write_value(Hasher hasher, value) @private
{
	$if $defined(value.ptr) &&& $defined(value.len):
		hasher.write(((char*)value.ptr)[:value.len * @sizeof(value[0])]);
	$else
		var v = value;
		hasher.write(((char*)&v)[:@sizeof(v)]);
	$endif
}

<*
 Hash the given value with a predictable hasher (Rust: `epaint::util::hash`). Plain data is hashed by its bytes,
 slices (and Strings) by their contents.
*>
macro ulong hash(value)
{
	FnvHasher h;
	write_value(&h, value);
	return h.finish();
}

<* Hash the given value with the given hasher (Rust: `epaint::util::hash_with`). *>
macro ulong hash_with(value, Hasher hasher)
{
	write_value(hasher, value);
	return hasher.finish();
}
