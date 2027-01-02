<*
 A small MessagePack writer and reader producing and accepting what `rmp-serde` (Rust: `rmp_serde::to_vec` /
 `from_slice`) does for serde-derived types, which is the body format of the inspection protocol:
 * structs are arrays of their fields in declaration order (maps of field name → value are accepted too);
 * unit enum variants are their name as a string; other variants are a one-entry map `{ name: payload }`, where a
   struct variant's payload is an array of its fields and a newtype variant's is the value itself;
 * `None` is nil and `Some(x)` is `x`; integers use the smallest encoding; `f32` is a float32;
 * `serde_bytes` byte buffers are `bin`.
 Rust uses the `rmp-serde` crate; this is not a public module there.
*>
module egui_inspection;
import std::collections::list, std::io;

<* Malformed or unexpected data (Rust: `io::ErrorKind::InvalidData`). *>
excuse INVALID_DATA;

<* Appends MessagePack values to a byte list (Rust: `rmp::encode`). *>
struct MsgpackWriter
{
	List{char} buf;
}

<* Start an empty buffer. *>
fn void MsgpackWriter.init(&self, Allocator allocator) => self.buf.init(allocator);
<* Release the buffer. *>
fn void MsgpackWriter.free(&self) => self.buf.free();
<* The bytes written so far. *>
fn char[] MsgpackWriter.bytes(&self) => self.buf.array_view();

<* Append `n` big-endian bytes of `v`. *>
fn void MsgpackWriter.put_be(&self, ulong v, int n) @private
{
	for (int i = n - 1; i >= 0; i--) self.buf.push((char)(v >> (8 * i)));
}

<* nil (Rust: `None`, `()`). *>
fn void MsgpackWriter.write_nil(&self) => self.buf.push(0xc0);
<* A bool. *>
fn void MsgpackWriter.write_bool(&self, bool v) => self.buf.push(v ? 0xc3 : 0xc2);

<* An unsigned integer in its smallest encoding (Rust: `rmp::encode::write_uint`). *>
fn void MsgpackWriter.write_uint(&self, ulong v)
{
	switch
	{
		case v < 128: self.buf.push((char)v);
		case v < 256: self.buf.push(0xcc); self.put_be(v, 1);
		case v < 65536: self.buf.push(0xcd); self.put_be(v, 2);
		case v <= 0xFFFF_FFFF: self.buf.push(0xce); self.put_be(v, 4);
		default: self.buf.push(0xcf); self.put_be(v, 8);
	}
}

<* A signed integer in its smallest encoding (Rust: `rmp::encode::write_sint`). *>
fn void MsgpackWriter.write_int(&self, long v)
{
	if (v >= 0)
	{
		self.write_uint((ulong)v);
		return;
	}
	switch
	{
		case v >= -32: self.buf.push((char)(v & 0xff));
		case v >= -128: self.buf.push(0xd0); self.put_be((ulong)v, 1);
		case v >= -32768: self.buf.push(0xd1); self.put_be((ulong)v, 2);
		case v >= -2147483648: self.buf.push(0xd2); self.put_be((ulong)v, 4);
		default: self.buf.push(0xd3); self.put_be((ulong)v, 8);
	}
}

<* A float32. *>
fn void MsgpackWriter.write_f32(&self, float v)
{
	self.buf.push(0xca);
	self.put_be(bitcast(v, uint), 4);
}

<* A float64. *>
fn void MsgpackWriter.write_f64(&self, double v)
{
	self.buf.push(0xcb);
	self.put_be(bitcast(v, ulong), 8);
}

<* A UTF-8 string. *>
fn void MsgpackWriter.write_str(&self, String s)
{
	usz n = s.len;
	switch
	{
		case n < 32: self.buf.push((char)(0xa0 | n));
		case n < 256: self.buf.push(0xd9); self.put_be(n, 1);
		case n < 65536: self.buf.push(0xda); self.put_be(n, 2);
		default: self.buf.push(0xdb); self.put_be(n, 4);
	}
	self.buf.push_all((char[])s);
}

<* A byte buffer (`bin`, Rust: `serde_bytes`). *>
fn void MsgpackWriter.write_bin(&self, char[] b)
{
	usz n = b.len;
	switch
	{
		case n < 256: self.buf.push(0xc4); self.put_be(n, 1);
		case n < 65536: self.buf.push(0xc5); self.put_be(n, 2);
		default: self.buf.push(0xc6); self.put_be(n, 4);
	}
	self.buf.push_all(b);
}

<* The header of an array of `n` values. *>
fn void MsgpackWriter.write_array_len(&self, usz n)
{
	switch
	{
		case n < 16: self.buf.push((char)(0x90 | n));
		case n < 65536: self.buf.push(0xdc); self.put_be(n, 2);
		default: self.buf.push(0xdd); self.put_be(n, 4);
	}
}

<* The header of a map of `n` key-value pairs. *>
fn void MsgpackWriter.write_map_len(&self, usz n)
{
	switch
	{
		case n < 16: self.buf.push((char)(0x80 | n));
		case n < 65536: self.buf.push(0xde); self.put_be(n, 2);
		default: self.buf.push(0xdf); self.put_be(n, 4);
	}
}

<* Append bytes that already are an encoded value (e.g. a kept `accesskit` tree). *>
fn void MsgpackWriter.write_raw(&self, char[] value) => self.buf.push_all(value);

<* A struct with `n` fields, as rmp-serde's compact form: an array. *>
fn void MsgpackWriter.begin_struct(&self, usz n) => self.write_array_len(n);
<* A unit enum variant: its name. *>
fn void MsgpackWriter.write_unit_variant(&self, String name) => self.write_str(name);
<* The start of a newtype or struct variant: a one-entry map from its name to the payload, written next. *>
fn void MsgpackWriter.begin_variant(&self, String name)
{
	self.write_map_len(1);
	self.write_str(name);
}

// ---------------------------------------------------------------------------------------------------------------------

<* Reads MessagePack values from bytes (Rust: `rmp::decode`). Strings and byte buffers are views into the bytes. *>
struct MsgpackReader
{
	char[] data;
	usz pos;
}

<* Read from `data`. *>
fn MsgpackReader msgpack_reader(char[] data) => { data, 0 };

<* Is everything read? *>
fn bool MsgpackReader.at_end(&self) => self.pos >= self.data.len;

<*
 The next byte, without consuming it.
 @return? io::UNEXPECTED_EOF
*>
fn char? MsgpackReader.peek(&self)
{
	if (self.pos >= self.data.len) return io::UNEXPECTED_EOF~;
	return self.data[self.pos];
}

<* @return? io::UNEXPECTED_EOF *>
fn char[]? MsgpackReader.take(&self, usz n) @private
{
	if (n > self.data.len - self.pos) return io::UNEXPECTED_EOF~;
	char[] out = self.data[self.pos:n];
	self.pos += n;
	return out;
}

<* @return? io::UNEXPECTED_EOF *>
fn ulong? MsgpackReader.be(&self, usz n) @private
{
	char[] b = self.take(n)!;
	ulong v;
	foreach (c : b) v = v << 8 | c;
	return v;
}

<* Is the next value nil? Consumes it if so (Rust: deserializing an `Option`). *>
fn bool MsgpackReader.read_nil(&self)
{
	if (self.pos < self.data.len && self.data[self.pos] == 0xc0)
	{
		self.pos++;
		return true;
	}
	return false;
}

<* @return? INVALID_DATA, io::UNEXPECTED_EOF *>
fn bool? MsgpackReader.read_bool(&self)
{
	switch (self.take(1)![0])
	{
		case 0xc2: return false;
		case 0xc3: return true;
		default: return INVALID_DATA~;
	}
}

<*
 Any integer, as a signed 64-bit value (unsigned values above `long.max` are rejected).
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn long? MsgpackReader.read_int(&self)
{
	char m = self.take(1)![0];
	switch
	{
		case m < 0x80: return m;
		case m >= 0xe0: return (long)(ichar)m;
		case m == 0xcc: return (long)self.be(1)!;
		case m == 0xcd: return (long)self.be(2)!;
		case m == 0xce: return (long)self.be(4)!;
		case m == 0xcf:
			ulong v = self.be(8)!;
			if (v > 0x7FFF_FFFF_FFFF_FFFFUL) return INVALID_DATA~;
			return (long)v;
		case m == 0xd0: return (long)(ichar)self.be(1)!;
		case m == 0xd1: return (long)(short)self.be(2)!;
		case m == 0xd2: return (long)(int)self.be(4)!;
		case m == 0xd3: return (long)self.be(8)!;
		default: return INVALID_DATA~;
	}
}

<*
 An unsigned integer (a non-negative one of any encoding).
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn ulong? MsgpackReader.read_uint(&self)
{
	if (try m = self.peek())
	{
		if (m == 0xcf)
		{
			self.pos++;
			return self.be(8);
		}
	}
	long v = self.read_int()!;
	if (v < 0) return INVALID_DATA~;
	return (ulong)v;
}

<*
 A float: a float32, float64 or integer.
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn double? MsgpackReader.read_float(&self)
{
	char m = self.peek()!;
	switch (m)
	{
		case 0xca:
			self.pos++;
			return (double)bitcast((uint)self.be(4)!, float);
		case 0xcb:
			self.pos++;
			return bitcast(self.be(8)!, double);
		default:
			return (double)self.read_int()!;
	}
}

<*
 A string (a view into the data).
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn String? MsgpackReader.read_str(&self)
{
	char m = self.take(1)![0];
	usz n;
	switch
	{
		case m >= 0xa0 && m <= 0xbf: n = (usz)(m & 0x1f);
		case m == 0xd9: n = (usz)self.be(1)!;
		case m == 0xda: n = (usz)self.be(2)!;
		case m == 0xdb: n = (usz)self.be(4)!;
		default: return INVALID_DATA~;
	}
	return (String)self.take(n)!;
}

<*
 A byte buffer: `bin` (or a string; a view into the data).
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn char[]? MsgpackReader.read_bin(&self)
{
	char m = self.peek()!;
	usz n;
	switch (m)
	{
		case 0xc4: self.pos++; n = (usz)self.be(1)!;
		case 0xc5: self.pos++; n = (usz)self.be(2)!;
		case 0xc6: self.pos++; n = (usz)self.be(4)!;
		default: return (char[])self.read_str()!;
	}
	return self.take(n)!;
}

<*
 The length of an array.
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn usz? MsgpackReader.read_array_len(&self)
{
	char m = self.take(1)![0];
	switch
	{
		case m >= 0x90 && m <= 0x9f: return (usz)(m & 0x0f);
		case m == 0xdc: return (usz)self.be(2)!;
		case m == 0xdd: return (usz)self.be(4)!;
		default: return INVALID_DATA~;
	}
}

<*
 The number of pairs of a map.
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn usz? MsgpackReader.read_map_len(&self)
{
	char m = self.take(1)![0];
	switch
	{
		case m >= 0x80 && m <= 0x8f: return (usz)(m & 0x0f);
		case m == 0xde: return (usz)self.be(2)!;
		case m == 0xdf: return (usz)self.be(4)!;
		default: return INVALID_DATA~;
	}
}

<*
 Skip one value of any type.
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn void? MsgpackReader.skip(&self, int depth = 0)
{
	if (depth > 128) return INVALID_DATA~;
	char m = self.take(1)![0];
	usz items; // nested values to skip
	switch
	{
		case m < 0x80 || m >= 0xe0 || m == 0xc0 || m == 0xc2 || m == 0xc3: return;
		case m >= 0x80 && m <= 0x8f: items = 2 * (usz)(m & 0x0f);
		case m >= 0x90 && m <= 0x9f: items = (usz)(m & 0x0f);
		case m >= 0xa0 && m <= 0xbf: self.take((usz)(m & 0x1f))!;
		case m == 0xc4 || m == 0xd9: self.take((usz)self.be(1)!)!;
		case m == 0xc5 || m == 0xda: self.take((usz)self.be(2)!)!;
		case m == 0xc6 || m == 0xdb: self.take((usz)self.be(4)!)!;
		case m == 0xc7: usz n = (usz)self.be(1)!; self.take(n + 1)!; // ext 8
		case m == 0xc8: usz n = (usz)self.be(2)!; self.take(n + 1)!;
		case m == 0xc9: usz n = (usz)self.be(4)!; self.take(n + 1)!;
		case m == 0xca || m == 0xce || m == 0xd2: self.take(4)!;
		case m == 0xcb || m == 0xcf || m == 0xd3: self.take(8)!;
		case m == 0xcc || m == 0xd0: self.take(1)!;
		case m == 0xcd || m == 0xd1: self.take(2)!;
		case m >= 0xd4 && m <= 0xd8: self.take(((usz)1 << (m - 0xd4)) + 1)!; // fixext
		case m == 0xdc: items = (usz)self.be(2)!;
		case m == 0xdd: items = (usz)self.be(4)!;
		case m == 0xde: items = 2 * (usz)self.be(2)!;
		case m == 0xdf: items = 2 * (usz)self.be(4)!;
		default: return INVALID_DATA~;
	}
	for (usz i = 0; i < items; i++) self.skip(depth + 1)!;
}

<*
 The bytes of the next value, whatever it is (a view into the data).
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn char[]? MsgpackReader.read_raw(&self)
{
	usz start = self.pos;
	self.skip()!;
	return self.data[start:self.pos - start];
}

<*
 The start of an enum value: its variant name. `has_payload` is set when a payload follows (a `{ name: payload }`
 map) rather than the bare name of a unit variant.
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn String? MsgpackReader.read_variant(&self, bool* has_payload)
{
	char m = self.peek()!;
	if ((m >= 0xa0 && m <= 0xbf) || m == 0xd9 || m == 0xda || m == 0xdb)
	{
		*has_payload = false;
		return self.read_str();
	}
	if (self.read_map_len()! != 1) return INVALID_DATA~;
	*has_payload = true;
	return self.read_str();
}

<* How a struct is encoded: as an array of its fields, or as a map of field name → value. *>
struct StructReader
{
	MsgpackReader* r;
	String[] fields; // the field names, in declaration order
	usz count; // fields present
	usz next; // next field to read
	bool named; // map form
}

<*
 Start reading a struct with these fields (in declaration order). The map form must list them in that order.
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn StructReader? MsgpackReader.begin_struct(&self, String[] fields)
{
	char m = self.peek()!;
	StructReader s = { .r = self, .fields = fields };
	if ((m >= 0x80 && m <= 0x8f) || m == 0xde || m == 0xdf)
	{
		s.named = true;
		s.count = self.read_map_len()!;
	}
	else
	{
		s.count = self.read_array_len()!;
	}
	if (s.count != fields.len) return INVALID_DATA~;
	return s;
}

<*
 Position the reader at the next field (reading its name in the map form, which must match).
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn void? StructReader.field(&self)
{
	if (self.next >= self.count) return INVALID_DATA~;
	if (self.named && self.r.read_str()! != self.fields[self.next]) return INVALID_DATA~;
	self.next++;
}
