<*
 SipHash-1-3 with zero keys, the hasher behind `node_id::new` (Rust: the `siphasher` crate's `SipHasher13`, used by
 `NodeId::new` so that ids are stable across Rust releases and platforms).

 `write_str`, `write_u64` and `write_u32` feed the hasher the same bytes as Rust's `Hash` impls for `str`, `u64` and
 `u32` (a `str` is its bytes followed by `0xff`; integers are little-endian), so `node_id::new` gives the same ids as
 the Rust crate.
*>
module egui_graph;

<* A streaming SipHash-1-3 hasher (Rust: `siphasher::sip::SipHasher13`). Start with `siphash13::new()`. *>
struct SipHasher13
{
	ulong v0, v1, v2, v3;
	ulong tail;
	sz ntail;
	sz length;
}

macro ulong rotl(ulong x, int b) @private => (x << b) | (x >> (64 - b));

fn void SipHasher13.round(&self)
{
	self.v0 += self.v1;
	self.v1 = rotl(self.v1, 13);
	self.v1 ^= self.v0;
	self.v0 = rotl(self.v0, 32);
	self.v2 += self.v3;
	self.v3 = rotl(self.v3, 16);
	self.v3 ^= self.v2;
	self.v0 += self.v3;
	self.v3 = rotl(self.v3, 21);
	self.v3 ^= self.v0;
	self.v2 += self.v1;
	self.v1 = rotl(self.v1, 17);
	self.v1 ^= self.v2;
	self.v2 = rotl(self.v2, 32);
}

fn void SipHasher13.compress(&self, ulong m)
{
	self.v3 ^= m;
	self.round();
	self.v0 ^= m;
}

<* Feed `bytes` to the hasher (Rust: `Hasher::write`). *>
fn void SipHasher13.write(&self, char[] bytes)
{
	foreach (b : bytes)
	{
		self.tail |= (ulong)b << (8 * self.ntail);
		self.ntail++;
		self.length++;
		if (self.ntail == 8)
		{
			self.compress(self.tail);
			self.tail = 0;
			self.ntail = 0;
		}
	}
}

<* Hash a string as Rust's `impl Hash for str` does: its bytes, then `0xff`. *>
fn void SipHasher13.write_str(&self, String s)
{
	self.write((char[])s);
	self.write({ 0xff });
}

<* Hash a `u64` (little-endian bytes, as Rust's `Hasher::write_u64`). *>
fn void SipHasher13.write_u64(&self, ulong v)
{
	char[8] b;
	for (int i = 0; i < 8; i++) b[i] = (char)(v >> (8 * i));
	self.write(&b);
}

<* Hash a `u32` (little-endian bytes, as Rust's `Hasher::write_u32`). *>
fn void SipHasher13.write_u32(&self, uint v)
{
	char[4] b;
	for (int i = 0; i < 4; i++) b[i] = (char)(v >> (8 * i));
	self.write(&b);
}

<* The hash of everything written so far (Rust: `Hasher::finish`). *>
fn ulong SipHasher13.finish(&self)
{
	SipHasher13 s = *self;
	ulong b = ((ulong)s.length & 0xff) << 56 | s.tail;
	s.compress(b);
	s.v2 ^= 0xff;
	s.round();
	s.round();
	s.round();
	return s.v0 ^ s.v1 ^ s.v2 ^ s.v3;
}

module egui_graph::siphash13;
import egui_graph;

<* A SipHash-1-3 hasher with zero keys (Rust: `SipHasher13::new`). *>
fn SipHasher13 new()
{
	return {
		.v0 = 0x736f6d6570736575,
		.v1 = 0x646f72616e646f6d,
		.v2 = 0x6c7967656e657261,
		.v3 = 0x7465646279746573,
	};
}
