<*
 A pure C3 JPEG decoder (no C libraries, also works on wasm32). Rust's `ImageCrateLoader` decodes
 JPEG with the `image` crate (zune-jpeg).

 Supports Huffman-coded baseline and extended sequential (SOF0/SOF1) and progressive (SOF2) JPEGs
 with 8-bit samples: grayscale, YCbCr with any sampling factors (4:4:4, 4:2:2, 4:2:0, 4:1:1, 4:4:0,
 ...), RGB (Adobe transform 0 or component ids 'R','G','B') and 4-component CMYK/YCCK (Adobe
 convention: stored inverted), plus restart intervals. The IDCT, chroma upsampling (libjpeg's "fancy"
 triangle filter for 2x factors, replication otherwise) and the YCbCr/CMYK to RGB conversion follow
 libjpeg-turbo's integer arithmetic: output is identical to libjpeg-turbo's (Pillow's) default decode.
 Truncated entropy data is tolerated (missing data decodes as zero, as libjpeg does).

 Not supported (UNSUPPORTED_JPEG): arithmetic coding, lossless, hierarchical, 12/16-bit precision,
 2-component images and DNL (height defined after the first scan).
 The EXIF orientation tag and ICC profiles are ignored: pixels are returned as stored.
*>
module egui_extras::jpeg;
import epaint;

<*
 INVALID_JPEG: not a JPEG file, or its marker structure or headers are broken.
 UNSUPPORTED_JPEG: a coding process, precision, component count or size this decoder does not handle.
 CORRUPT_DATA: damaged entropy-coded data or Huffman tables.
*>
excuse INVALID_JPEG, UNSUPPORTED_JPEG, CORRUPT_DATA;

<* Largest number of pixels that `decode` accepts. *>
const ulong MAX_PIXELS = 1UL << 26;

<* Does `bytes` start with a JPEG SOI marker followed by another marker? *>
fn bool is_jpeg(char[] bytes) => bytes.len >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;

// Natural (row-major) index of the `k`th coefficient in zigzag order.
const char[64] ZIGZAG @private = {
	0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27,
	20, 13, 6, 7, 14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58,
	59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
};

const uint FAST_BITS @private = 9;
const ushort NO_FAST @private = 0xFFFF;

<* A Huffman table, decoded with a FAST_BITS lookahead table and a canonical-code fallback. *>
struct Huffman @private
{
	bool defined;
	uint count;                     // number of symbols
	char[256] values;               // symbols in code order
	char[256] sizes;                // code length of each symbol
	ushort[1 << FAST_BITS] fast;    // FAST_BITS of lookahead -> symbol index (or NO_FAST)
	uint[18] maxcode;               // one past the last code of each length, left-aligned to 16 bits
	int[17] delta;                  // symbol index minus code, per length
}

fn void? Huffman.build(&self, char[] counts, char[] values)
{
	*self = {};
	self.fast[..] = NO_FAST;
	uint code = 0;
	uint k = 0;
	for (uint len = 1; len <= 16; len++)
	{
		self.delta[len] = (int)k - (int)code;
		for (uint i = 0; i < counts[len - 1]; i++)
		{
			self.sizes[k] = (char)len;
			if (len <= FAST_BITS)
			{
				uint base = code << (FAST_BITS - len);
				for (uint j = 0; j < 1u << (FAST_BITS - len); j++) self.fast[base + j] = (ushort)k;
			}
			code++;
			k++;
		}
		if (code > 1u << len) return CORRUPT_DATA~;
		self.maxcode[len] = code << (16 - len);
		code <<= 1;
	}
	self.maxcode[17] = uint::max;
	self.count = k;
	self.values[:k] = values[:k];
	self.defined = true;
}

<* One image component (Y, Cb, Cr, K, ...). *>
struct Component @private
{
	uint id;
	sz h, v;          // sampling factors
	uint tq;          // quantization table
	uint td, ta;      // DC and AC Huffman tables of the current scan
	int dc_pred;
	sz bw, bh;        // blocks allocated: whole MCUs
	sz cw, ch;        // size in samples
	short[] coefs;    // bw * bh blocks of 64 coefficients, natural order, not dequantized
	char[] plane;     // bw * 8 by bh * 8 samples after the IDCT
}

struct Decoder @private
{
	char[] data;
	sz pos;
	// Entropy-coded data reader: `bits` holds `nbits` bits, most significant first.
	ulong bits;
	uint nbits;
	bool hit_marker;

	Huffman[4] dc;
	Huffman[4] ac;
	ushort[64][4] qt;   // natural order
	bool[4] qt_defined;

	bool frame_seen;
	bool any_scan;
	bool progressive;
	sz width, height;
	uint ncomp;
	Component[4] comps;
	sz hmax, vmax;
	sz mcus_x, mcus_y;
	uint restart_interval;
	bool jfif;
	int adobe_transform;   // -1 without an Adobe APP14 segment

	// Current scan.
	uint scan_n;
	uint[4] scan_comps;
	uint ss, se, ah, al;
	uint eobrun;
}

fn void Decoder.free(&self)
{
	for (uint i = 0; i < self.ncomp; i++)
	{
		if (self.comps[i].coefs.ptr) alloc::free(mem, self.comps[i].coefs.ptr);
		if (self.comps[i].plane.ptr) alloc::free(mem, self.comps[i].plane.ptr);
	}
}

// ---------------------------------------------------------------------------------------------
// Entropy-coded data

fn void Decoder.fill(&self)
{
	while (self.nbits <= 56)
	{
		ulong b = 0;
		if (!self.hit_marker && self.pos < self.data.len)
		{
			char c = self.data[self.pos];
			if (c == 0xFF)
			{
				char next = self.pos + 1 < self.data.len ? self.data[self.pos + 1] : (char)0xD9;
				if (next == 0x00)
				{
					self.pos += 2;
					b = 0xFF;
				}
				else if (next == 0xFF)
				{
					self.pos++;  // fill byte
					continue;
				}
				else
				{
					self.hit_marker = true;  // feed zeros from now on
				}
			}
			else
			{
				self.pos++;
				b = c;
			}
		}
		self.bits |= b << (56 - self.nbits);
		self.nbits += 8;
	}
}

fn uint Decoder.get_bits(&self, uint n) @inline
{
	if (n == 0) return 0;
	if (self.nbits < n) self.fill();
	uint v = (uint)(self.bits >> (64 - n));
	self.bits <<= n;
	self.nbits -= n;
	return v;
}

fn bool Decoder.get_bit(&self) @inline => self.get_bits(1) != 0;

<* Read `s` bits and sign-extend them as a JPEG magnitude category value. *>
fn int Decoder.receive_extend(&self, uint s) @inline
{
	if (s == 0) return 0;
	int v = (int)self.get_bits(s);
	if (v < 1 << (s - 1)) v -= (1 << s) - 1;
	return v;
}

fn uint? Decoder.decode_huffman(&self, Huffman* h) @inline
{
	if (self.nbits < 16) self.fill();
	ushort idx = h.fast[(sz)(self.bits >> (64 - FAST_BITS))];
	if (idx != NO_FAST)
	{
		uint s = h.sizes[idx];
		self.bits <<= s;
		self.nbits -= s;
		return h.values[idx];
	}
	uint t = (uint)(self.bits >> 48);
	uint len = FAST_BITS + 1;
	while (t >= h.maxcode[len]) len++;
	if (len > 16) return CORRUPT_DATA~;
	int i = (int)(t >> (16 - len)) + h.delta[len];
	if (i < 0 || i >= (int)h.count) return CORRUPT_DATA~;
	self.bits <<= len;
	self.nbits -= len;
	return h.values[i];
}

fn void Decoder.reset_entropy(&self)
{
	self.bits = 0;
	self.nbits = 0;
	self.hit_marker = false;
	self.eobrun = 0;
	for (uint i = 0; i < self.ncomp; i++) self.comps[i].dc_pred = 0;
}

<* After an MCU: at the end of a restart interval, skip the RSTn marker and reset the decoder. *>
fn void Decoder.next_mcu(&self, uint* todo)
{
	if (!self.restart_interval) return;
	if (--*todo > 0) return;
	*todo = self.restart_interval;
	char[] b = self.data;
	// The bits left over are padding; find the marker that follows them.
	while (self.pos + 1 < b.len && !(b[self.pos] == 0xFF && b[self.pos + 1] != 0 && b[self.pos + 1] != 0xFF)) self.pos++;
	if (self.pos + 1 < b.len && b[self.pos + 1] >= 0xD0 && b[self.pos + 1] <= 0xD7)
	{
		self.pos += 2;
		self.reset_entropy();
		return;
	}
	// Not a restart marker (end of the scan, or damaged data): the rest decodes as zeros.
	self.reset_entropy();
	self.hit_marker = true;
}

fn void? Decoder.decode_block_baseline(&self, Component* c, short[] blk)
{
	Huffman* hdc = &self.dc[c.td];
	Huffman* hac = &self.ac[c.ta];
	uint t = self.decode_huffman(hdc)!;
	if (t > 15) return CORRUPT_DATA~;
	c.dc_pred += self.receive_extend(t);
	blk[0] = (short)c.dc_pred;
	uint k = 1;
	while (k < 64)
	{
		uint rs = self.decode_huffman(hac)!;
		uint r = rs >> 4;
		uint s = rs & 15;
		if (s == 0)
		{
			if (r != 15) break;  // end of block
			k += 16;
			continue;
		}
		k += r;
		if (k > 63) return CORRUPT_DATA~;
		blk[ZIGZAG[k]] = (short)self.receive_extend(s);
		k++;
	}
}

fn void? Decoder.decode_block_dc(&self, Component* c, short[] blk)
{
	if (self.ah == 0)
	{
		uint t = self.decode_huffman(&self.dc[c.td])!;
		if (t > 15) return CORRUPT_DATA~;
		c.dc_pred += self.receive_extend(t);
		blk[0] = (short)(c.dc_pred * (1 << self.al));
	}
	else if (self.get_bit())
	{
		blk[0] |= (short)(1 << self.al);
	}
}

fn void? Decoder.decode_block_ac(&self, Component* c, short[] blk)
{
	Huffman* hac = &self.ac[c.ta];
	uint k = self.ss;
	if (self.ah == 0)
	{
		// First scan of these coefficients.
		if (self.eobrun)
		{
			self.eobrun--;
			return;
		}
		while (k <= self.se)
		{
			uint rs = self.decode_huffman(hac)!;
			uint r = rs >> 4;
			uint s = rs & 15;
			if (s == 0)
			{
				if (r < 15)
				{
					self.eobrun = (1u << r) - 1 + self.get_bits(r);
					break;
				}
				k += 16;
				continue;
			}
			k += r;
			if (k > 63) return CORRUPT_DATA~;
			blk[ZIGZAG[k]] = (short)(self.receive_extend(s) * (1 << self.al));
			k++;
		}
		return;
	}
	// Refinement scan: one more bit of the coefficients already nonzero, and new +-1 coefficients.
	int bit = 1 << self.al;
	if (self.eobrun)
	{
		self.eobrun--;
		for (; k <= self.se; k++) refine(self, &blk[ZIGZAG[k]], bit);
		return;
	}
	while (k <= self.se)
	{
		uint rs = self.decode_huffman(hac)!;
		int r = (int)(rs >> 4);
		uint s = rs & 15;
		int value = 0;
		if (s == 0)
		{
			if (r < 15)
			{
				self.eobrun = (1u << r) - 1 + self.get_bits((uint)r);
				r = 64;  // refine the rest of the band, then stop
			}
			// r == 15: skip 16 zero coefficients (refining nonzero ones on the way)
		}
		else
		{
			if (s != 1) return CORRUPT_DATA~;
			value = self.get_bit() ? bit : -bit;
		}
		while (k <= self.se)
		{
			short* p = &blk[ZIGZAG[k++]];
			if (*p != 0)
			{
				refine(self, p, bit);
			}
			else
			{
				if (r == 0)
				{
					*p = (short)value;
					break;
				}
				r--;
			}
		}
	}
}

fn void refine(Decoder* self, short* p, int bit) @private @inline
{
	if (*p == 0 || !self.get_bit() || (*p & bit)) return;
	*p = *p > 0 ? (short)(*p + bit) : (short)(*p - bit);
}

fn void? Decoder.decode_block(&self, Component* c, short[] blk) @inline
{
	if (!self.progressive) return self.decode_block_baseline(c, blk);
	if (self.ss == 0) return self.decode_block_dc(c, blk);
	return self.decode_block_ac(c, blk);
}

fn void? Decoder.decode_scan(&self)
{
	self.reset_entropy();
	uint todo = self.restart_interval;
	if (self.scan_n == 1)
	{
		// Non-interleaved: every block of the component (in its real size) is an MCU.
		Component* c = &self.comps[self.scan_comps[0]];
		sz nx = (c.cw + 7) / 8;
		sz ny = (c.ch + 7) / 8;
		for (sz by = 0; by < ny; by++)
		{
			for (sz bx = 0; bx < nx; bx++)
			{
				self.decode_block(c, c.coefs[(by * c.bw + bx) * 64 : 64])!;
				self.next_mcu(&todo);
			}
		}
	}
	else
	{
		for (sz my = 0; my < self.mcus_y; my++)
		{
			for (sz mx = 0; mx < self.mcus_x; mx++)
			{
				for (uint i = 0; i < self.scan_n; i++)
				{
					Component* c = &self.comps[self.scan_comps[i]];
					for (sz v = 0; v < c.v; v++)
					{
						for (sz h = 0; h < c.h; h++)
						{
							sz block = (my * c.v + v) * c.bw + mx * c.h + h;
							self.decode_block(c, c.coefs[block * 64 : 64])!;
						}
					}
				}
				self.next_mcu(&todo);
			}
		}
	}
	self.any_scan = true;
}

// ---------------------------------------------------------------------------------------------
// Markers

fn uint be16(char[] b, sz at) @private @inline => (uint)b[at] << 8 | (uint)b[at + 1];

fn void? Decoder.read_frame(&self, char[] s, bool progressive)
{
	if (self.frame_seen || s.len < 6) return INVALID_JPEG~;
	if (s[0] != 8) return UNSUPPORTED_JPEG~;
	sz height = (sz)be16(s, 1);
	sz width = (sz)be16(s, 3);
	uint n = s[5];
	if (width == 0) return INVALID_JPEG~;
	if (height == 0) return UNSUPPORTED_JPEG~;  // DNL
	if (n != 1 && n != 3 && n != 4) return UNSUPPORTED_JPEG~;
	if (s.len < 6 + 3 * (sz)n) return INVALID_JPEG~;
	if ((ulong)width * (ulong)height > MAX_PIXELS) return UNSUPPORTED_JPEG~;
	self.width = width;
	self.height = height;
	self.progressive = progressive;
	self.hmax = 1;
	self.vmax = 1;
	for (uint i = 0; i < n; i++)
	{
		Component* c = &self.comps[i];
		c.id = s[6 + 3 * i];
		c.h = (sz)(s[7 + 3 * i] >> 4);
		c.v = (sz)(s[7 + 3 * i] & 15);
		c.tq = s[8 + 3 * i];
		if (c.h < 1 || c.h > 4 || c.v < 1 || c.v > 4 || c.tq > 3) return INVALID_JPEG~;
		if (n == 1) c.h = c.v = 1;  // a lone component is never subsampled
		if (c.h > self.hmax) self.hmax = c.h;
		if (c.v > self.vmax) self.vmax = c.v;
	}
	self.mcus_x = (sz)((width + 8 * self.hmax - 1) / (8 * self.hmax));
	self.mcus_y = (sz)((height + 8 * self.vmax - 1) / (8 * self.vmax));
	for (uint i = 0; i < n; i++)
	{
		Component* c = &self.comps[i];
		c.bw = self.mcus_x * c.h;
		c.bh = self.mcus_y * c.v;
		c.cw = (sz)((width * c.h + self.hmax - 1) / self.hmax);
		c.ch = (sz)((height * c.v + self.vmax - 1) / self.vmax);
		c.coefs = alloc::new_array(mem, short, c.bw * c.bh * 64);
		self.ncomp = i + 1;
	}
	self.frame_seen = true;
}

fn void? Decoder.read_quant(&self, char[] s)
{
	sz p = 0;
	while (p < s.len)
	{
		uint pq = s[p] >> 4;
		uint tq = s[p] & 15;
		p++;
		if (pq > 1 || tq > 3) return INVALID_JPEG~;
		sz size = pq ? 128 : 64;
		if (p + size > s.len) return INVALID_JPEG~;
		for (sz k = 0; k < 64; k++)
		{
			self.qt[tq][ZIGZAG[k]] = pq ? (ushort)be16(s, p + 2 * k) : (ushort)s[p + k];
		}
		self.qt_defined[tq] = true;
		p += size;
	}
}

fn void? Decoder.read_huffman(&self, char[] s)
{
	sz p = 0;
	while (p < s.len)
	{
		if (p + 17 > s.len) return INVALID_JPEG~;
		uint tc = s[p] >> 4;
		uint th = s[p] & 15;
		if (tc > 1 || th > 3) return INVALID_JPEG~;
		char[] counts = s[p + 1 : 16];
		sz total = 0;
		foreach (n : counts) total += n;
		p += 17;
		if (total > 256 || p + total > s.len) return INVALID_JPEG~;
		Huffman* h = tc ? &self.ac[th] : &self.dc[th];
		h.build(counts, s[p : total])!;
		p += total;
	}
}

fn void? Decoder.read_scan_header(&self, char[] s)
{
	if (!self.frame_seen || s.len < 1) return INVALID_JPEG~;
	uint n = s[0];
	if (n < 1 || n > 4 || s.len < 4 + 2 * (sz)n) return INVALID_JPEG~;
	for (uint i = 0; i < n; i++)
	{
		uint id = s[1 + 2 * i];
		uint found = self.ncomp;
		for (uint j = 0; j < self.ncomp; j++)
		{
			if (self.comps[j].id == id) found = j;
		}
		if (found == self.ncomp) return INVALID_JPEG~;
		Component* c = &self.comps[found];
		c.td = s[2 + 2 * i] >> 4;
		c.ta = s[2 + 2 * i] & 15;
		if (c.td > 3 || c.ta > 3) return INVALID_JPEG~;
		self.scan_comps[i] = found;
	}
	self.scan_n = n;
	self.ss = s[1 + 2 * n];
	self.se = s[2 + 2 * n];
	self.ah = s[3 + 2 * n] >> 4;
	self.al = s[3 + 2 * n] & 15;
	if (!self.progressive)
	{
		self.ss = 0;
		self.se = 63;
		self.ah = self.al = 0;
	}
	else
	{
		if (self.ss > self.se || self.se > 63 || self.ah > 13 || self.al > 13) return INVALID_JPEG~;
		if (self.ss == 0 && self.se != 0) return INVALID_JPEG~;  // DC and AC are never mixed
		if (self.ss != 0 && n != 1) return INVALID_JPEG~;        // AC scans have one component
	}
	// The Huffman tables the scan needs must exist.
	for (uint i = 0; i < n; i++)
	{
		Component* c = &self.comps[self.scan_comps[i]];
		bool need_dc = self.ss == 0 && self.ah == 0;
		bool need_ac = self.se != 0;
		if ((need_dc && !self.dc[c.td].defined) || (need_ac && !self.ac[c.ta].defined)) return INVALID_JPEG~;
	}
}

fn void? Decoder.read_markers(&self)
{
	char[] b = self.data;
	while (true)
	{
		// The next marker, skipping fill bytes (and any garbage).
		while (self.pos < b.len && b[self.pos] != 0xFF) self.pos++;
		while (self.pos < b.len && b[self.pos] == 0xFF) self.pos++;
		if (self.pos >= b.len) break;  // no EOI: use what was decoded
		char m = b[self.pos++];
		if (m == 0xD9) break;  // EOI
		if (m == 0x00 || m == 0x01 || (m >= 0xD0 && m <= 0xD8)) continue;  // standalone markers
		if (self.pos + 2 > b.len) return INVALID_JPEG~;
		sz len = (sz)be16(b, self.pos);
		if (len < 2 || self.pos + len > b.len) return INVALID_JPEG~;
		char[] s = b[self.pos + 2 : len - 2];
		self.pos += len;
		switch (m)
		{
			case 0xC0:
			case 0xC1:
				self.read_frame(s, false)!;
			case 0xC2:
				self.read_frame(s, true)!;
			case 0xC3:  // lossless
			case 0xC5:  // hierarchical
			case 0xC6:
			case 0xC7:
			case 0xC8:
			case 0xC9:  // arithmetic coding
			case 0xCA:
			case 0xCB:
			case 0xCC:
			case 0xCD:
			case 0xCE:
			case 0xCF:
			case 0xDE:
			case 0xDF:
			case 0xF7:  // JPEG-LS
				return UNSUPPORTED_JPEG~;
			case 0xC4:
				self.read_huffman(s)!;
			case 0xDB:
				self.read_quant(s)!;
			case 0xDD:
				if (s.len < 2) return INVALID_JPEG~;
				self.restart_interval = be16(s, 0);
			case 0xDA:
				self.read_scan_header(s)!;
				self.decode_scan()!;
			case 0xE0:
				if (s.len >= 5 && s[0] == 'J' && s[1] == 'F' && s[2] == 'I' && s[3] == 'F' && s[4] == 0) self.jfif = true;
			case 0xEE:
				if (s.len >= 12 && s[0] == 'A' && s[1] == 'd' && s[2] == 'o' && s[3] == 'b' && s[4] == 'e')
				{
					self.adobe_transform = s[11];
				}
			default:
				break;  // APPn, COM, ...
		}
	}
	if (!self.frame_seen || !self.any_scan) return INVALID_JPEG~;
}

// ---------------------------------------------------------------------------------------------
// IDCT (libjpeg's accurate integer "islow" algorithm)

const int CONST_BITS @private = 13;
const int PASS1_BITS @private = 2;
const int FIX_0_298631336 @private = 2446;
const int FIX_0_390180644 @private = 3196;
const int FIX_0_541196100 @private = 4433;
const int FIX_0_765366865 @private = 6270;
const int FIX_0_899976223 @private = 7373;
const int FIX_1_175875602 @private = 9633;
const int FIX_1_501321110 @private = 12299;
const int FIX_1_847759065 @private = 15137;
const int FIX_1_961570560 @private = 16069;
const int FIX_2_053119869 @private = 16819;
const int FIX_2_562915447 @private = 20995;
const int FIX_3_072711026 @private = 25172;

macro int @descale(int x, int n) @private => (x + (1 << (n - 1))) >> n;

<* One 1-D 8 point IDCT; `in` are 8 values, results go to `out` (without descaling). *>
macro void @idct_1d(int[8]* in, int[8]* out) @private
{
	// Even part.
	int z2 = (*in)[2];
	int z3 = (*in)[6];
	int z1 = (z2 + z3) * FIX_0_541196100;
	int tmp2 = z1 + z3 * -FIX_1_847759065;
	int tmp3 = z1 + z2 * FIX_0_765366865;
	z2 = (*in)[0];
	z3 = (*in)[4];
	int tmp0 = (z2 + z3) << CONST_BITS;
	int tmp1 = (z2 - z3) << CONST_BITS;
	int tmp10 = tmp0 + tmp3;
	int tmp13 = tmp0 - tmp3;
	int tmp11 = tmp1 + tmp2;
	int tmp12 = tmp1 - tmp2;
	// Odd part.
	tmp0 = (*in)[7];
	tmp1 = (*in)[5];
	tmp2 = (*in)[3];
	tmp3 = (*in)[1];
	z1 = tmp0 + tmp3;
	z2 = tmp1 + tmp2;
	z3 = tmp0 + tmp2;
	int z4 = tmp1 + tmp3;
	int z5 = (z3 + z4) * FIX_1_175875602;
	tmp0 *= FIX_0_298631336;
	tmp1 *= FIX_2_053119869;
	tmp2 *= FIX_3_072711026;
	tmp3 *= FIX_1_501321110;
	z1 *= -FIX_0_899976223;
	z2 *= -FIX_2_562915447;
	z3 *= -FIX_1_961570560;
	z4 *= -FIX_0_390180644;
	z3 += z5;
	z4 += z5;
	tmp0 += z1 + z3;
	tmp1 += z2 + z4;
	tmp2 += z2 + z3;
	tmp3 += z1 + z4;
	(*out)[0] = tmp10 + tmp3;
	(*out)[7] = tmp10 - tmp3;
	(*out)[1] = tmp11 + tmp2;
	(*out)[6] = tmp11 - tmp2;
	(*out)[2] = tmp12 + tmp1;
	(*out)[5] = tmp12 - tmp1;
	(*out)[3] = tmp13 + tmp0;
	(*out)[4] = tmp13 - tmp0;
}

<* Dequantize and inverse-transform one block into `out` (8 rows `stride` apart). *>
fn void idct_block(short[] blk, ushort[64]* q, char[] out, sz stride) @private
{
	int[64] ws;
	int[8] in;
	int[8] res;
	// Pass 1: columns.
	for (sz col = 0; col < 8; col++)
	{
		bool ac_zero = true;
		for (sz r = 1; r < 8; r++)
		{
			if (blk[r * 8 + col]) ac_zero = false;
		}
		if (ac_zero)
		{
			int dc = ((int)blk[col] * (int)(*q)[col]) << PASS1_BITS;
			for (sz r = 0; r < 8; r++) ws[r * 8 + col] = dc;
			continue;
		}
		for (sz r = 0; r < 8; r++) in[r] = (int)blk[r * 8 + col] * (int)(*q)[r * 8 + col];
		@idct_1d(&in, &res);
		for (sz r = 0; r < 8; r++) ws[r * 8 + col] = @descale(res[r], CONST_BITS - PASS1_BITS);
	}
	// Pass 2: rows, with the level shift and clamping.
	for (sz row = 0; row < 8; row++)
	{
		for (sz i = 0; i < 8; i++) in[i] = ws[row * 8 + i];
		@idct_1d(&in, &res);
		sz o = row * stride;
		for (sz i = 0; i < 8; i++)
		{
			int v = @descale(res[i], CONST_BITS + PASS1_BITS + 3) + 128;
			out[o + i] = v < 0 ? (char)0 : v > 255 ? (char)255 : (char)v;
		}
	}
}

// ---------------------------------------------------------------------------------------------
// Upsampling and color conversion

<*
 Upsample row `y` of component `c` to the full image width in `out`, like libjpeg-turbo: the
 "fancy" triangle filter for 2:1 factors (h2v1, h1v2, h2v2), plain replication otherwise.
*>
fn void Decoder.upsample_row(&self, Component* c, sz y, char[] out)
{
	char[] p = c.plane;
	sz stride = c.bw * 8;
	sz w = (sz)self.width;
	sz cw = c.cw;
	bool h2 = c.h * 2 == self.hmax;
	bool v2 = c.v * 2 == self.vmax;
	bool h1 = c.h == self.hmax;
	bool v1 = c.v == self.vmax;
	if (h1 && v1)
	{
		out[:w] = p[y * stride : w];
		return;
	}
	if (h2 && v1 && cw > 2)
	{
		char[] in = p[y * stride : cw];
		for (sz x = 0; x < w; x++)
		{
			sz i = x >> 1;
			int v3 = (int)in[i] * 3;
			if (x & 1)
			{
				out[x] = (char)((v3 + (int)in[i + 1 < cw ? i + 1 : i] + 2) >> 2);
			}
			else
			{
				out[x] = (char)((v3 + (int)in[i > 0 ? i - 1 : 0] + 1) >> 2);
			}
		}
		return;
	}
	if (v2 && (h1 || (h2 && cw > 2)))
	{
		// The nearer row weighs 3, the other 1.
		sz row = y >> 1;
		sz other = y & 1 ? (row + 1 < c.ch ? row + 1 : row) : (row > 0 ? row - 1 : 0);
		char[] in0 = p[row * stride : cw];
		char[] in1 = p[other * stride : cw];
		if (h1)
		{
			int bias = y & 1 ? 2 : 1;
			for (sz x = 0; x < w; x++) out[x] = (char)(((int)in0[x] * 3 + (int)in1[x] + bias) >> 2);
			return;
		}
		for (sz x = 0; x < w; x++)
		{
			sz i = x >> 1;
			int this = (int)in0[i] * 3 + (int)in1[i];
			if (x & 1)
			{
				sz j = i + 1 < cw ? i + 1 : i;
				int next = (int)in0[j] * 3 + (int)in1[j];
				out[x] = (char)((this * 3 + next + 7) >> 4);
			}
			else
			{
				sz j = i > 0 ? i - 1 : 0;
				int last = (int)in0[j] * 3 + (int)in1[j];
				out[x] = (char)((this * 3 + last + 8) >> 4);
			}
		}
		return;
	}
	char[] in = p[(y * c.v / self.vmax) * stride : cw];
	for (sz x = 0; x < w; x++) out[x] = in[x * c.h / self.hmax];
}

fn char clamp8(int v) @private @inline => v < 0 ? (char)0 : v > 255 ? (char)255 : (char)v;

<* libjpeg's YCbCr to RGB conversion (16-bit fixed point, rounded). *>
fn void ycc_to_rgb(int y, int cb, int cr, char* rgb) @private @inline
{
	cb -= 128;
	cr -= 128;
	rgb[0] = clamp8(y + ((91881 * cr + 32768) >> 16));
	rgb[1] = clamp8(y + ((-22554 * cb - 46802 * cr + 32768) >> 16));
	rgb[2] = clamp8(y + ((116130 * cb + 32768) >> 16));
}

<* `a * b / 255`, rounded (Pillow's MULDIV255). *>
fn int mul255(int a, int b) @private @inline
{
	int t = a * b + 128;
	return ((t >> 8) + t) >> 8;
}

<* Pillow's CMYK to RGB with Adobe's inverted samples (`ic` = 255 - C, `ik` = 255 - K). *>
fn char cmyk_channel(int ic, int ik) @private @inline => clamp8(ik - mul255(255 - ic, ik));

enum ColorMode @private
{
	GRAY,
	YCC,
	RGB,
	CMYK,
	YCCK,
}

fn ColorMode Decoder.color_mode(&self)
{
	switch (self.ncomp)
	{
		case 1:
			return GRAY;
		case 3:
			if (self.jfif) return YCC;
			if (self.adobe_transform >= 0) return self.adobe_transform == 0 ? RGB : YCC;
			if (self.comps[0].id == 'R' && self.comps[1].id == 'G' && self.comps[2].id == 'B') return RGB;
			return YCC;
		default:
			return self.adobe_transform > 0 ? YCCK : CMYK;
	}
}

fn char[]? Decoder.output(&self, Allocator allocator)
{
	// Dequantize and inverse-transform every block that holds image samples.
	for (uint i = 0; i < self.ncomp; i++)
	{
		Component* c = &self.comps[i];
		if (!self.qt_defined[c.tq]) return INVALID_JPEG~;
		sz stride = c.bw * 8;
		c.plane = alloc::alloc_array(mem, char, stride * c.bh * 8);
		sz nx = (c.cw + 7) / 8;
		sz ny = (c.ch + 7) / 8;
		for (sz by = 0; by < ny; by++)
		{
			for (sz bx = 0; bx < nx; bx++)
			{
				idct_block(c.coefs[(by * c.bw + bx) * 64 : 64], &self.qt[c.tq], c.plane[by * 8 * stride + bx * 8 ..], stride);
			}
		}
	}

	sz w = (sz)self.width;
	sz h = (sz)self.height;
	char[] pixels = alloc::alloc_array(allocator, char, w * h * 4);
	char[] rows = alloc::alloc_array(mem, char, w * (sz)self.ncomp);
	defer alloc::free(mem, rows.ptr);
	ColorMode mode = self.color_mode();
	for (sz y = 0; y < h; y++)
	{
		for (uint i = 0; i < self.ncomp; i++) self.upsample_row(&self.comps[i], y, rows[(sz)i * w : w]);
		char[] o = pixels[y * w * 4 : w * 4];
		for (sz x = 0; x < w; x++)
		{
			char* px = &o[x * 4];
			switch (mode)
			{
				case GRAY:
					px[0] = px[1] = px[2] = rows[x];
				case YCC:
					ycc_to_rgb(rows[x], rows[w + x], rows[2 * w + x], px);
				case RGB:
					px[0] = rows[x];
					px[1] = rows[w + x];
					px[2] = rows[2 * w + x];
				case CMYK:
					int k = rows[3 * w + x];
					px[0] = cmyk_channel(rows[x], k);
					px[1] = cmyk_channel(rows[w + x], k);
					px[2] = cmyk_channel(rows[2 * w + x], k);
				case YCCK:
					char[3] rgb;
					ycc_to_rgb(rows[x], rows[w + x], rows[2 * w + x], &rgb);
					int k = rows[3 * w + x];
					px[0] = cmyk_channel(255 - rgb[0], k);
					px[1] = cmyk_channel(255 - rgb[1], k);
					px[2] = cmyk_channel(255 - rgb[2], k);
			}
			px[3] = 255;
		}
	}
	return pixels;
}

// ---------------------------------------------------------------------------------------------

<*
 Decode a JPEG file to unmultiplied RGBA8 (alpha is always 255), rows top to bottom.

 @param allocator : `Allocator of the returned pixels.`
 @param bytes : `The whole JPEG file.`
 @param size_out : `Receives the width and height.`
 @return? INVALID_JPEG, UNSUPPORTED_JPEG, CORRUPT_DATA
*>
fn char[]? decode_rgba(Allocator allocator, char[] bytes, sz[<2>]* size_out)
{
	if (!is_jpeg(bytes)) return INVALID_JPEG~;
	Decoder* d = alloc::new(mem, Decoder);
	defer alloc::free(mem, d);
	d.data = bytes;
	d.pos = 2;
	d.adobe_transform = -1;
	defer d.free();
	d.read_markers()!;
	char[] pixels = d.output(allocator)!;
	*size_out = { (sz)d.width, (sz)d.height };
	return pixels;
}

<*
 Decode a JPEG file to egui's premultiplied `ColorImage`.

 @param allocator : `Allocator of the returned pixels.`
 @param bytes : `The whole JPEG file.`
 @return? INVALID_JPEG, UNSUPPORTED_JPEG, CORRUPT_DATA
*>
fn epaint::ColorImage? decode(Allocator allocator, char[] bytes)
{
	sz[<2>] size;
	char[] rgba = decode_rgba(mem, bytes, &size)!;
	defer alloc::free(mem, rgba.ptr);
	return color_image::from_rgba_unmultiplied(allocator, size, rgba)!!;
}
