<*
 A pure C3 WebP decoder (Rust's `WebPLoader` uses the `image` crate, which uses `image-webp`).

 A port of the decoding half of the Rust crate `image-webp` 0.2.5: simple lossy (VP8) files,
 lossless (VP8L) files with all transforms, the colour cache and meta Huffman codes, extended
 (VP8X) files with an alpha channel (`ALPH`, raw or lossless, with alpha filtering), and
 animations (`ANIM`/`ANMF`) with frame offsets, alpha blending and disposal. Lossy images are
 converted to RGB with `image-webp`'s default "fancy" (bilinear) chroma upsampling, which is
 also libwebp's default. Every animation frame is composed onto the full canvas, which starts
 out (and is disposed to) transparent black, as egui's loader sets with
 `set_background_color(Rgba([0, 0, 0, 0]))`. Colour profiles and metadata are ignored.
*>
module egui_extras::webp;
import epaint, std::collections::list, std::math;

<*
 INVALID_WEBP: not a WebP file, or its chunk structure or a header is broken.
 UNSUPPORTED_WEBP: too large, or a feature this decoder does not handle (VP8 inter frames).
 CORRUPT_DATA: damaged lossy or lossless image data.
*>
excuse INVALID_WEBP, UNSUPPORTED_WEBP, CORRUPT_DATA;

<* Largest canvas (in pixels) that the decoder accepts. *>
const ulong MAX_PIXELS = 1UL << 26;

<* Does `bytes` start with `RIFF????WEBP`? Rust: `egui::has_webp_header`. *>
fn bool is_webp(char[] bytes)
	=> bytes.len >= 12 && bytes[0] == 'R' && bytes[1] == 'I' && bytes[2] == 'F' && bytes[3] == 'F'
		&& bytes[8] == 'W' && bytes[9] == 'E' && bytes[10] == 'B' && bytes[11] == 'P';

<* A composed frame of an animation (or the only frame of a still image). *>
struct WebPFrame
{
	char[] rgba;    // unmultiplied RGBA of the whole canvas, rows top to bottom
	uint delay_ms;  // how long the frame is shown (0 for a still image)
}

fn uint le16(char[] b, sz at) @private @inline => (uint)b[at] | (uint)b[at + 1] << 8;
fn uint le24(char[] b, sz at) @private @inline => (uint)b[at] | (uint)b[at + 1] << 8 | (uint)b[at + 2] << 16;
fn uint le32(char[] b, sz at) @private @inline => le24(b, at) | (uint)b[at + 3] << 24;

fn bool is_fourcc(char[] id, String s) @private @inline
	=> id[0] == s[0] && id[1] == s[1] && id[2] == s[2] && id[3] == s[3];

<* Read the chunk header at `*at` (stopping at `end`); the payload is clipped to the available bytes. *>
fn bool next_chunk(char[] bytes, sz end, sz* at, char[]* id, char[]* payload) @private
{
	if (*at + 8 > end) return false;
	*id = bytes[*at : 4];
	sz size = (sz)le32(bytes, *at + 4);
	sz start = *at + 8;
	*payload = bytes[start : math::min(size, end - start)];
	*at = start + size + (size & 1);
	return true;
}

// ---------------------------------------------------------------------------------------------
// Lossless (VP8L)
// ---------------------------------------------------------------------------------------------

const uint[5] ALPHABET_SIZE @private = { 256 + 24, 256, 256, 256, 40 };
const char[19] CODE_LENGTH_CODE_ORDER @private = { 17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 };
const uint MAX_TABLE_BITS @private = 10;

// Lossless distance codes 1..120 as (xoffset, yoffset) pairs.
const ichar[240] DISTANCE_MAP @private = {
	0, 1, 1, 0, 1, 1, -1, 1, 0, 2, 2, 0, 1, 2, -1, 2,
	2, 1, -2, 1, 2, 2, -2, 2, 0, 3, 3, 0, 1, 3, -1, 3,
	3, 1, -3, 1, 2, 3, -2, 3, 3, 2, -3, 2, 0, 4, 4, 0,
	1, 4, -1, 4, 4, 1, -4, 1, 3, 3, -3, 3, 2, 4, -2, 4,
	4, 2, -4, 2, 0, 5, 3, 4, -3, 4, 4, 3, -4, 3, 5, 0,
	1, 5, -1, 5, 5, 1, -5, 1, 2, 5, -2, 5, 5, 2, -5, 2,
	4, 4, -4, 4, 3, 5, -3, 5, 5, 3, -5, 3, 0, 6, 6, 0,
	1, 6, -1, 6, 6, 1, -6, 1, 2, 6, -2, 6, 6, 2, -6, 2,
	4, 5, -4, 5, 5, 4, -5, 4, 3, 6, -3, 6, 6, 3, -6, 3,
	0, 7, 7, 0, 1, 7, -1, 7, 5, 5, -5, 5, 7, 1, -7, 1,
	4, 6, -4, 6, 6, 4, -6, 4, 2, 7, -2, 7, 7, 2, -7, 2,
	3, 7, -3, 7, 7, 3, -7, 3, 5, 6, -5, 6, 6, 5, -6, 5,
	8, 0, 4, 7, -4, 7, 7, 4, -7, 4, 8, 1, 8, 2, 6, 6,
	-6, 6, 8, 3, 5, 7, -5, 7, 7, 5, -7, 5, 8, 4, 6, 7,
	-6, 7, 7, 6, -7, 6, 8, 5, 7, 7, -7, 7, 8, 6, 8, 7
};

fn uint subsample_size(uint size, uint bits) @private @inline => (size + (1u << bits) - 1) >> bits;

<* LSB-first bit reader of the lossless format. *>
struct BitReader @private
{
	char[] data;
	sz pos;
	ulong buffer;
	uint nbits;
}

<* Fill the buffer to at least 56 bits, or until the data ends. *>
fn void BitReader.fill(&self)
{
	if (self.pos + 8 <= self.data.len)
	{
		ulong lookahead = (ulong)le32(self.data, self.pos) | (ulong)le32(self.data, self.pos + 4) << 32;
		self.pos += (sz)((63 - self.nbits) / 8);
		self.buffer |= lookahead << self.nbits;
		self.nbits |= 56;
		return;
	}
	while (self.pos < self.data.len && self.nbits < 56)
	{
		self.buffer |= (ulong)self.data[self.pos++] << self.nbits;
		self.nbits += 8;
	}
}

fn void? BitReader.consume(&self, uint n) @inline
{
	if (self.nbits < n) return CORRUPT_DATA~;
	self.buffer >>= n;
	self.nbits -= n;
}

fn uint? BitReader.read_bits(&self, uint n)
{
	if (self.nbits < n) self.fill();
	uint v = (uint)(self.buffer & (((ulong)1 << n) - 1));
	self.consume(n)!;
	return v;
}

<*
 A canonical Huffman code decoded with a primary table of up to 10 bits plus secondary tables
 (entries: length << 12 | symbol, or length << 12 | subtable start; secondary: symbol << 4 | length).
*>
struct HuffmanTree @private
{
	ushort[] primary;    // empty for a code of one symbol (which takes no bits)
	ushort[] secondary;
	uint mask;
	ushort symbol;       // the symbol of a one-symbol code
}

fn bool HuffmanTree.is_single(&self) @inline => self.primary.len == 0;

fn ushort? HuffmanTree.read_symbol(&self, BitReader* br)
{
	if (self.primary.len == 0) return self.symbol;
	uint v = (uint)(br.buffer & 0xFFFF);
	uint entry = self.primary[v & self.mask];
	uint length = entry >> 12;
	if (length <= MAX_TABLE_BITS)
	{
		br.consume(length)!;
		return (ushort)(entry & 0xFFF);
	}
	uint mask = (1u << (length - MAX_TABLE_BITS)) - 1;
	uint secondary = self.secondary[(entry & 0xFFF) + ((v >> MAX_TABLE_BITS) & mask)];
	br.consume(secondary & 0xF)!;
	return (ushort)(secondary >> 4);
}

fn HuffmanTree two_node_tree(uint zero, uint one) @private
{
	ushort[] primary = alloc::new_array(tmem, ushort, 2);
	primary[0] = (ushort)(1u << 12 | zero);
	primary[1] = (ushort)(1u << 12 | one);
	return { .primary = primary, .mask = 1 };
}

<* The next code word (bit reversed), or the same one if it is already the last. *>
fn uint next_codeword(uint codeword, uint table_size) @private
{
	if (codeword == table_size - 1) return codeword;
	uint adv = 31 - (uint)(codeword ^ (table_size - 1)).clz();
	uint bit = 1u << adv;
	return (codeword & (bit - 1)) | bit;
}

<* Build a code from its code lengths (Rust: `HuffmanTree::build_implicit`). *>
fn HuffmanTree? build_huffman(ushort[] code_lengths) @private
{
	uint num_symbols = 0;
	uint[16] histogram;
	foreach (length : code_lengths)
	{
		if (length > 15) return CORRUPT_DATA~;
		histogram[length]++;
		if (length != 0) num_symbols++;
	}
	if (num_symbols == 0) return CORRUPT_DATA~;
	if (num_symbols == 1)
	{
		foreach (i, length : code_lengths)
		{
			if (length != 0) return { .symbol = (ushort)i };
		}
	}
	uint max_length = 15;
	while (max_length > 1 && histogram[max_length] == 0) max_length--;
	uint[16] offsets;
	uint codespace_used = 0;
	offsets[1] = histogram[0];
	for (uint i = 1; i < max_length; i++)
	{
		offsets[i + 1] = offsets[i] + histogram[i];
		codespace_used = (codespace_used << 1) + histogram[i];
	}
	codespace_used = (codespace_used << 1) + histogram[max_length];
	if (codespace_used != 1u << max_length) return CORRUPT_DATA~;

	uint table_bits = math::min(max_length, MAX_TABLE_BITS);
	uint table_size = 1u << table_bits;
	ushort[] primary = alloc::new_array(tmem, ushort, (sz)table_size);
	uint[16] next_index = offsets;
	ushort[] sorted = alloc::new_array(tmem, ushort, code_lengths.len);
	foreach (symbol, length : code_lengths) sorted[next_index[length]++] = (ushort)symbol;

	uint codeword = 0;
	uint i = histogram[0];
	uint primary_mask = table_size - 1;
	for (uint length = 1; length <= table_bits; length++)
	{
		uint current_end = 1u << length;
		for (uint k = 0; k < histogram[length]; k++)
		{
			primary[codeword] = (ushort)(length << 12 | sorted[i++]);
			codeword = next_codeword(codeword, current_end);
		}
		if (length < table_bits) primary[current_end : current_end] = primary[0 : current_end];
	}

	ushort[] secondary;
	if (max_length > table_bits)
	{
		secondary = alloc::new_array(tmem, ushort, 4096);
		sz len = 0;
		sz subtable_start = 0;
		uint subtable_prefix = ~0u;
		for (uint length = table_bits + 1; length <= max_length; length++)
		{
			sz subtable_size = (sz)1 << (length - table_bits);
			for (uint k = 0; k < histogram[length]; k++)
			{
				if ((codeword & primary_mask) != subtable_prefix)
				{
					subtable_prefix = codeword & primary_mask;
					subtable_start = len;
					primary[subtable_prefix] = (ushort)(length << 12 | (uint)subtable_start);
					len = subtable_start + subtable_size;
					if (len > 4096) return CORRUPT_DATA~;
				}
				secondary[subtable_start + (sz)(codeword >> table_bits)] = (ushort)((uint)sorted[i++] << 4 | length);
				codeword = next_codeword(codeword, 1u << length);
			}
			// If more codes share the subtable prefix, double the subtable.
			if (length < max_length && (codeword & primary_mask) == subtable_prefix)
			{
				sz n = len - subtable_start;
				if (len + n > 4096) return CORRUPT_DATA~;
				secondary[len : n] = secondary[subtable_start : n];
				len += n;
				primary[subtable_prefix] = (ushort)((length + 1) << 12 | (uint)subtable_start);
			}
		}
		secondary = secondary[:len];
	}
	return { .primary = primary, .secondary = secondary, .mask = primary_mask };
}

<* The entropy codes of an image: one group of 5 codes per meta code, chosen per tile. *>
struct HuffmanInfo @private
{
	uint xsize;           // width of the entropy image
	uint bits;            // tile size bits (0: one group for everything)
	uint mask;
	ushort[] image;       // meta code of every tile
	HuffmanTree[5][] groups;
	uint cache_bits;      // 0: no colour cache
	char[] cache;         // RGBA entries
}

fn uint HuffmanInfo.group_index(&self, uint x, uint y) @inline
	=> self.bits == 0 ? 0 : self.image[(y >> self.bits) * self.xsize + (x >> self.bits)];

fn void HuffmanInfo.cache_insert(&self, char[] pixel) @inline
{
	if (self.cache_bits == 0) return;
	uint argb = (uint)pixel[3] << 24 | (uint)pixel[0] << 16 | (uint)pixel[1] << 8 | (uint)pixel[2];
	uint index = (0x1e35a7bd * argb) >> (32 - self.cache_bits);
	self.cache[index * 4 : 4] = pixel[:4];
}

// Transform kinds.
const uint PREDICTOR_TRANSFORM @private = 0;
const uint COLOR_TRANSFORM @private = 1;
const uint SUBTRACT_GREEN_TRANSFORM @private = 2;
const uint COLOR_INDEXING_TRANSFORM @private = 3;

struct Transform @private
{
	uint bits;       // tile size bits (predictor, colour) or pixel bundling bits (colour indexing)
	uint table_size; // colour indexing
	char[] data;     // tile data or colour table (RGBA)
}

struct LosslessDecoder @private
{
	BitReader br;
	uint width;
	uint height;
	Transform[4] transforms;
	bool[4] present;
	uint[4] order;
	uint num_transforms;
}

<* Read the transforms; returns the width of the coded image (smaller with pixel bundling). *>
fn uint? LosslessDecoder.read_transforms(&self)
{
	uint xsize = self.width;
	while (self.br.read_bits(1)! == 1)
	{
		uint kind = self.br.read_bits(2)!;
		if (self.present[kind]) return CORRUPT_DATA~;
		self.present[kind] = true;
		self.order[self.num_transforms++] = kind;
		Transform* t = &self.transforms[kind];
		switch (kind)
		{
			case PREDICTOR_TRANSFORM:
			case COLOR_TRANSFORM:
				t.bits = self.br.read_bits(3)! + 2;
				uint bx = subsample_size(xsize, t.bits);
				uint by = subsample_size(self.height, t.bits);
				t.data = alloc::new_array(tmem, char, (sz)bx * (sz)by * 4);
				self.decode_image_stream(bx, by, false, t.data)!;
			case SUBTRACT_GREEN_TRANSFORM:
				break;
			default:
				t.table_size = self.br.read_bits(8)! + 1;
				t.data = alloc::new_array(tmem, char, (sz)t.table_size * 4);
				self.decode_image_stream(t.table_size, 1, false, t.data)!;
				t.bits = t.table_size <= 2 ? 3 : t.table_size <= 4 ? 2 : t.table_size <= 16 ? 1 : 0;
				xsize = subsample_size(xsize, t.bits);
				// The table is coded as differences.
				for (sz i = 4; i < t.data.len; i++) t.data[i] += t.data[i - 4];
		}
	}
	return xsize;
}

<* Decode an entropy-coded image (the ARGB image, or one of the sub-images). *>
fn void? LosslessDecoder.decode_image_stream(&self, uint xsize, uint ysize, bool is_argb, char[] data)
{
	uint cache_bits = 0;
	if (self.br.read_bits(1)! == 1)
	{
		cache_bits = self.br.read_bits(4)!;
		if (cache_bits < 1 || cache_bits > 11) return CORRUPT_DATA~;
	}
	HuffmanInfo info = self.read_huffman_codes(is_argb, xsize, ysize, cache_bits)!;
	self.decode_image_data(xsize, ysize, &info, data)!;
}

fn HuffmanInfo? LosslessDecoder.read_huffman_codes(&self, bool read_meta, uint xsize, uint ysize, uint cache_bits)
{
	HuffmanInfo info = { .xsize = 1, .cache_bits = cache_bits };
	uint num_groups = 1;
	if (read_meta && self.br.read_bits(1)! == 1)
	{
		info.bits = self.br.read_bits(3)! + 2;
		info.xsize = subsample_size(xsize, info.bits);
		uint ys = subsample_size(ysize, info.bits);
		char[] data = alloc::new_array(tmem, char, (sz)info.xsize * (sz)ys * 4);
		self.decode_image_stream(info.xsize, ys, false, data)!;
		info.image = alloc::new_array(tmem, ushort, (sz)info.xsize * (sz)ys);
		foreach (i, &code : info.image)
		{
			*code = (ushort)((uint)data[i * 4] << 8 | data[i * 4 + 1]);
			if (*code >= num_groups) num_groups = (uint)*code + 1;
		}
	}
	info.groups = alloc::new_array(tmem, HuffmanTree[5], (sz)num_groups);
	foreach (&group : info.groups)
	{
		for (uint j = 0; j < 5; j++)
		{
			uint alphabet_size = ALPHABET_SIZE[j];
			if (j == 0 && cache_bits > 0) alphabet_size += 1u << cache_bits;
			(*group)[j] = self.read_huffman_code(alphabet_size)!;
		}
	}
	info.mask = info.bits == 0 ? 0xFFFF : (1u << info.bits) - 1;
	if (cache_bits > 0) info.cache = alloc::new_array(tmem, char, (sz)4 << cache_bits);
	return info;
}

fn HuffmanTree? LosslessDecoder.read_huffman_code(&self, uint alphabet_size)
{
	if (self.br.read_bits(1)! == 1)
	{
		// Simple code of one or two symbols.
		uint num_symbols = self.br.read_bits(1)! + 1;
		uint is_first_8bits = self.br.read_bits(1)!;
		uint zero = self.br.read_bits(1 + 7 * is_first_8bits)!;
		if (zero >= alphabet_size) return CORRUPT_DATA~;
		if (num_symbols == 1) return { .symbol = (ushort)zero };
		uint one = self.br.read_bits(8)!;
		if (one >= alphabet_size) return CORRUPT_DATA~;
		return two_node_tree(zero, one);
	}
	ushort[19] code_length_code_lengths;
	uint n = 4 + self.br.read_bits(4)!;
	for (uint i = 0; i < n; i++)
	{
		code_length_code_lengths[CODE_LENGTH_CODE_ORDER[i]] = (ushort)self.br.read_bits(3)!;
	}
	ushort[] lengths = self.read_huffman_code_lengths(&code_length_code_lengths, alphabet_size)!;
	return build_huffman(lengths);
}

fn ushort[]? LosslessDecoder.read_huffman_code_lengths(&self, ushort[] code_length_code_lengths, uint num_symbols)
{
	HuffmanTree table = build_huffman(code_length_code_lengths)!;
	uint max_symbol = num_symbols;
	if (self.br.read_bits(1)! == 1)
	{
		uint length_nbits = 2 + 2 * self.br.read_bits(3)!;
		uint max_minus_two = self.br.read_bits(length_nbits)!;
		if (max_minus_two > num_symbols - 2) return CORRUPT_DATA~;
		max_symbol = 2 + max_minus_two;
	}
	ushort[] code_lengths = alloc::new_array(tmem, ushort, (sz)num_symbols);
	ushort prev_code_len = 8;
	uint symbol = 0;
	while (symbol < num_symbols && max_symbol > 0)
	{
		max_symbol--;
		self.br.fill();
		ushort code_len = table.read_symbol(&self.br)!;
		if (code_len < 16)
		{
			code_lengths[symbol++] = code_len;
			if (code_len != 0) prev_code_len = code_len;
			continue;
		}
		uint slot = code_len - 16;
		if (slot > 2) return CORRUPT_DATA~;
		uint repeat = self.br.read_bits(slot == 0 ? 2 : slot == 1 ? 3 : 7)! + (slot == 2 ? 11 : 3);
		if (symbol + repeat > num_symbols) return CORRUPT_DATA~;
		ushort length = code_len == 16 ? prev_code_len : 0;
		for (; repeat > 0; repeat--) code_lengths[symbol++] = length;
	}
	return code_lengths;
}

<* The length or distance coded by a prefix symbol and its extra bits. *>
fn uint? LosslessDecoder.copy_distance(&self, uint prefix_code)
{
	if (prefix_code < 4) return prefix_code + 1;
	uint extra_bits = (prefix_code - 2) >> 1;
	uint offset = (2 + (prefix_code & 1)) << extra_bits;
	return offset + self.br.read_bits(extra_bits)! + 1;
}

fn sz plane_code_to_distance(uint xsize, uint plane_code) @private
{
	if (plane_code > 120) return (sz)(plane_code - 120);
	int dist = DISTANCE_MAP[(plane_code - 1) * 2] + DISTANCE_MAP[(plane_code - 1) * 2 + 1] * (int)xsize;
	return dist < 1 ? 1 : dist;
}

fn void? LosslessDecoder.decode_image_data(&self, uint width, uint height, HuffmanInfo* info, char[] data)
{
	sz num_values = (sz)width * (sz)height;
	HuffmanTree[5]* tree = &info.groups[info.group_index(0, 0)];
	sz index = 0;
	sz next_block_start = 0;
	BitReader* br = &self.br;
	while (index < num_values)
	{
		br.fill();
		if (index >= next_block_start)
		{
			uint x = (uint)(index % (sz)width);
			uint y = (uint)(index / (sz)width);
			next_block_start = (sz)math::min(x | info.mask, width - 1) + (sz)y * (sz)width + 1;
			tree = &info.groups[info.group_index(x, y)];
			// Fast path: every pixel of the tile is the same literal and takes no bits.
			if ((*tree)[0].is_single() && (*tree)[1].is_single() && (*tree)[2].is_single() && (*tree)[3].is_single()
				&& (*tree)[0].symbol < 256)
			{
				sz n = info.bits == 0 ? num_values - index : next_block_start - index;
				char[4] value = { (char)(*tree)[1].symbol, (char)(*tree)[0].symbol, (char)(*tree)[2].symbol, (char)(*tree)[3].symbol };
				for (sz i = 0; i < n; i++) data[(index + i) * 4 : 4] = value[..];
				info.cache_insert(&value);
				index += n;
				continue;
			}
		}
		uint code = (*tree)[0].read_symbol(br)!;
		if (code < 256)
		{
			char[] p = data[index * 4 : 4];
			p[1] = (char)code;
			p[0] = (char)(*tree)[1].read_symbol(br)!;
			p[2] = (char)(*tree)[2].read_symbol(br)!;
			if (br.nbits < 15) br.fill();
			p[3] = (char)(*tree)[3].read_symbol(br)!;
			info.cache_insert(p);
			index++;
		}
		else if (code < 256 + 24)
		{
			sz length = (sz)self.copy_distance(code - 256)!;
			if (br.nbits < 40) br.fill();
			uint dist_symbol = (*tree)[4].read_symbol(br)!;
			uint dist_code = self.copy_distance(dist_symbol)!;
			sz dist = plane_code_to_distance(width, dist_code);
			if (index < dist || num_values - index < length) return CORRUPT_DATA~;
			sz start = index * 4;
			for (sz i = 0; i < length * 4; i++) data[start + i] = data[start + i - dist * 4];
			if (info.cache_bits > 0)
			{
				for (sz i = 0; i < length; i++) info.cache_insert(data[(index + i) * 4 : 4]);
			}
			index += length;
		}
		else
		{
			if (info.cache_bits == 0) return CORRUPT_DATA~;
			sz key = (sz)(code - 280);
			data[index * 4 : 4] = info.cache[key * 4 : 4];
			index++;
		}
	}
}

<*
 Decode a VP8L bitstream into `buf` (RGBA, `width * height * 4` bytes). An alpha chunk has no
 header, so its size is `implicit`.
*>
fn void? decode_lossless(char[] data, uint width, uint height, bool implicit, char[] buf) @private
{
	LosslessDecoder d = { .br = { .data = data } };
	d.width = width;
	d.height = height;
	if (!implicit)
	{
		if (d.br.read_bits(8)! != 0x2F) return INVALID_WEBP~;
		uint w = d.br.read_bits(14)! + 1;
		uint h = d.br.read_bits(14)! + 1;
		if (w != width || h != height) return INVALID_WEBP~;
		d.br.read_bits(1)!;  // alpha is used
		if (d.br.read_bits(3)! != 0) return INVALID_WEBP~;
	}
	uint xsize = d.read_transforms()!;
	d.decode_image_stream(xsize, height, true, buf[:(sz)xsize * (sz)height * 4])!;
	uint w = xsize;
	for (int i = (int)d.num_transforms - 1; i >= 0; i--)
	{
		uint kind = d.order[i];
		Transform* t = &d.transforms[kind];
		sz size = (sz)w * (sz)height * 4;
		switch (kind)
		{
			case PREDICTOR_TRANSFORM:
				apply_predictor_transform(buf[:size], w, height, t.bits, t.data);
			case COLOR_TRANSFORM:
				apply_color_transform(buf[:size], w, t.bits, t.data);
			case SUBTRACT_GREEN_TRANSFORM:
				for (sz p = 0; p < size; p += 4)
				{
					buf[p] += buf[p + 1];
					buf[p + 2] += buf[p + 1];
				}
			default:
				w = width;
				apply_color_indexing_transform(buf, width, height, t.bits, t.table_size, t.data);
		}
	}
}

fn char average2(char a, char b) @private @inline => (char)(((uint)a + b) / 2);

fn char clamp_add_subtract_full(int a, int b, int c) @private @inline => (char)math::clamp(a + b - c, 0, 255);

fn char clamp_add_subtract_half(int a, int b) @private @inline => (char)math::clamp(a + (a - b) / 2, 0, 255);

<* Undo predictor `mode` for the pixels [start, end) (indices in pixels; never in the first row or column). *>
fn void predict_range(char[] img, sz start, sz end, sz width, char mode) @private
{
	if (mode == 11)
	{
		// Select: whichever of left and top is closer to the gradient prediction.
		for (sz p = start; p < end; p++)
		{
			sz i = p * 4;
			sz l = i - 4;
			sz t = i - width * 4;
			sz tl = t - 4;
			int predict_left = 0;
			int predict_top = 0;
			for (sz c = 0; c < 4; c++)
			{
				int predict = (int)img[l + c] + img[t + c] - img[tl + c];
				predict_left += math::abs(predict - img[l + c]);
				predict_top += math::abs(predict - img[t + c]);
			}
			sz src = predict_left < predict_top ? l : t;
			for (sz c = 0; c < 4; c++) img[i + c] += img[src + c];
		}
		return;
	}
	for (sz p = start; p < end; p++)
	{
		sz i = p * 4;
		for (sz c = 0; c < 4; c++)
		{
			char l = img[i + c - 4];
			char t = img[i + c - width * 4];
			char tl = img[i + c - width * 4 - 4];
			char tr = img[i + c - width * 4 + 4];
			char pred;
			switch (mode)
			{
				case 0: pred = c == 3 ? 0xFF : 0;
				case 1: pred = l;
				case 2: pred = t;
				case 3: pred = tr;
				case 4: pred = tl;
				case 5: pred = average2(average2(l, tr), t);
				case 6: pred = average2(l, tl);
				case 7: pred = average2(l, t);
				case 8: pred = average2(tl, t);
				case 9: pred = average2(t, tr);
				case 10: pred = average2(average2(l, tl), average2(t, tr));
				case 12: pred = clamp_add_subtract_full(l, t, tl);
				case 13: pred = clamp_add_subtract_half(((int)l + t) / 2, tl);
				default: pred = 0;  // modes 14 and 15 are invalid; image-webp leaves the pixels alone
			}
			img[i + c] += pred;
		}
	}
}

fn void apply_predictor_transform(char[] img, uint width, uint height, uint bits, char[] predictor_data) @private
{
	sz block_xsize = (sz)subsample_size(width, bits);
	sz w = (sz)width;
	// The first pixel predicts opaque black, the rest of the first row the left pixel and
	// the first column the top pixel.
	img[3] += 0xFF;
	for (sz i = 4; i < w * 4; i++) img[i] += img[i - 4];
	for (sz y = 1; y < (sz)height; y++)
	{
		for (sz c = 0; c < 4; c++) img[y * w * 4 + c] += img[(y - 1) * w * 4 + c];
	}
	for (sz y = 1; y < (sz)height; y++)
	{
		for (sz bx = 0; bx < block_xsize; bx++)
		{
			char mode = predictor_data[((y >> bits) * block_xsize + bx) * 4 + 1];
			sz start = y * w + math::max(bx << bits, (sz)1);
			sz end = y * w + math::min((bx + 1) << bits, w);
			predict_range(img, start, end, w, mode);
		}
	}
}

fn int color_transform_delta(char t, char c) @private @inline => ((int)(ichar)t * (int)(ichar)c) >> 5;

fn void apply_color_transform(char[] img, uint width, uint bits, char[] transform_data) @private
{
	sz block_xsize = (sz)subsample_size(width, bits);
	sz w = (sz)width;
	sz height = img.len / (w * 4);
	for (sz y = 0; y < height; y++)
	{
		for (sz x = 0; x < w; x++)
		{
			char[] tf = transform_data[(((y >> bits) * block_xsize) + (x >> bits)) * 4 : 4];
			char[] pixel = img[(y * w + x) * 4 : 4];
			int red = pixel[0] + color_transform_delta(tf[2], pixel[1]);
			int blue = pixel[2] + color_transform_delta(tf[1], pixel[1]);
			blue += color_transform_delta(tf[0], (char)red);
			pixel[0] = (char)red;
			pixel[2] = (char)blue;
		}
	}
}

<* Expand colour indices (in green, `bits`: pixels bundled per byte) through the colour table, in place. *>
fn void apply_color_indexing_transform(char[] img, uint width, uint height, uint bits, uint table_size, char[] table) @private
{
	if (bits == 0)
	{
		for (sz p = 0; p < (sz)width * (sz)height * 4; p += 4)
		{
			uint index = img[p + 1];
			if (index < table_size)
			{
				img[p : 4] = table[index * 4 : 4];
			}
			else
			{
				img[p : 4] = 0;
			}
		}
		return;
	}
	uint per_byte = 1u << bits;
	uint bits_per_entry = 8 >> bits;
	uint mask = (1u << bits_per_entry) - 1;
	sz packed_width = (sz)subsample_size(width, bits);
	// Rows are expanded bottom-up so the packed rows (at the start) are read before being overwritten.
	char[] row = alloc::new_array(tmem, char, packed_width);
	for (sz y = (sz)height; y-- > 0;)
	{
		for (sz i = 0; i < packed_width; i++) row[i] = img[(y * packed_width + i) * 4 + 1];
		for (sz x = 0; x < (sz)width; x++)
		{
			uint k = ((uint)row[x >> bits] >> (((uint)x & (per_byte - 1)) * bits_per_entry)) & mask;
			sz o = (y * (sz)width + x) * 4;
			if (k < table_size)
			{
				img[o : 4] = table[k * 4 : 4];
			}
			else
			{
				img[o : 4] = 0;
			}
		}
	}
}

// ---------------------------------------------------------------------------------------------
// Lossy (VP8)
// ---------------------------------------------------------------------------------------------

// Trees (RFC 6386): positive entries index the next node pair, others are negated leaf values.
const ichar[6] SEGMENT_ID_TREE @private = { 2, 4, 0, -1, -2, -3 };
const ichar[8] KEYFRAME_YMODE_TREE @private = { -4, 2, 4, 6, 0, -1, -2, -3 };
const char[4] KEYFRAME_YMODE_PROBS @private = { 145, 156, 163, 128 };
const ichar[18] KEYFRAME_BPRED_MODE_TREE @private = { 0, 2, -1, 4, -2, 6, 8, 12, -3, 10, -5, -6, -4, 14, -7, 16, -8, -9 };
const ichar[6] KEYFRAME_UV_MODE_TREE @private = { 0, 2, -1, 4, -2, -3 };
const char[3] KEYFRAME_UV_MODE_PROBS @private = { 142, 114, 183 };
const ichar[22] DCT_TOKEN_TREE @private = { -11, 2, 0, 4, -1, 6, 8, 12, -2, 10, -3, -4, 14, 16, -5, -6, 18, 20, -7, -8, -9, -10 };

// Luma modes; B_PRED means one mode per 4x4 sub-block.
const char DC_PRED @private = 0;
const char V_PRED @private = 1;
const char H_PRED @private = 2;
const char TM_PRED @private = 3;
const char B_PRED @private = 4;
// Sub-block modes.
const char B_DC_PRED @private = 0;
const char B_TM_PRED @private = 1;
const char B_VE_PRED @private = 2;
const char B_HE_PRED @private = 3;
const char B_LD_PRED @private = 4;
const char B_RD_PRED @private = 5;
const char B_VR_PRED @private = 6;
const char B_VL_PRED @private = 7;
const char B_HD_PRED @private = 8;
const char B_HU_PRED @private = 9;

// DCT tokens.
const int DCT_0 @private = 0;
const int DCT_4 @private = 4;
const int DCT_CAT1 @private = 5;
const int DCT_EOB @private = 11;

// Coefficient planes (indices into the token probabilities).
const uint PLANE_Y_AFTER_Y2 @private = 0;
const uint PLANE_Y2 @private = 1;
const uint PLANE_CHROMA @private = 2;
const uint PLANE_Y_WITH_DC @private = 3;

const char[12][6] PROB_DCT_CAT @private = {
	{ 159, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
	{ 165, 145, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
	{ 173, 148, 140, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
	{ 176, 155, 140, 135, 0, 0, 0, 0, 0, 0, 0, 0 },
	{ 180, 157, 141, 134, 130, 0, 0, 0, 0, 0, 0, 0 },
	{ 254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129, 0 }
};
const int[6] DCT_CAT_BASE @private = { 5, 7, 11, 19, 35, 67 };
const char[16] COEFF_BANDS @private = { 0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7 };
const char[16] ZIGZAG @private = { 0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15 };

// Keyframe B_PRED sub-block mode probabilities [above][left][node] (Rust: KEYFRAME_BPRED_MODE_PROBS).
const char[9][10][10] BPRED_MODE_PROBS @private = {
	{
		{ 231, 120, 48, 89, 115, 113, 120, 152, 112 },
		{ 152, 179, 64, 126, 170, 118, 46, 70, 95 },
		{ 175, 69, 143, 80, 85, 82, 72, 155, 103 },
		{ 56, 58, 10, 171, 218, 189, 17, 13, 152 },
		{ 144, 71, 10, 38, 171, 213, 144, 34, 26 },
		{ 114, 26, 17, 163, 44, 195, 21, 10, 173 },
		{ 121, 24, 80, 195, 26, 62, 44, 64, 85 },
		{ 170, 46, 55, 19, 136, 160, 33, 206, 71 },
		{ 63, 20, 8, 114, 114, 208, 12, 9, 226 },
		{ 81, 40, 11, 96, 182, 84, 29, 16, 36 }
	},
	{
		{ 134, 183, 89, 137, 98, 101, 106, 165, 148 },
		{ 72, 187, 100, 130, 157, 111, 32, 75, 80 },
		{ 66, 102, 167, 99, 74, 62, 40, 234, 128 },
		{ 41, 53, 9, 178, 241, 141, 26, 8, 107 },
		{ 104, 79, 12, 27, 217, 255, 87, 17, 7 },
		{ 74, 43, 26, 146, 73, 166, 49, 23, 157 },
		{ 65, 38, 105, 160, 51, 52, 31, 115, 128 },
		{ 87, 68, 71, 44, 114, 51, 15, 186, 23 },
		{ 47, 41, 14, 110, 182, 183, 21, 17, 194 },
		{ 66, 45, 25, 102, 197, 189, 23, 18, 22 }
	},
	{
		{ 88, 88, 147, 150, 42, 46, 45, 196, 205 },
		{ 43, 97, 183, 117, 85, 38, 35, 179, 61 },
		{ 39, 53, 200, 87, 26, 21, 43, 232, 171 },
		{ 56, 34, 51, 104, 114, 102, 29, 93, 77 },
		{ 107, 54, 32, 26, 51, 1, 81, 43, 31 },
		{ 39, 28, 85, 171, 58, 165, 90, 98, 64 },
		{ 34, 22, 116, 206, 23, 34, 43, 166, 73 },
		{ 68, 25, 106, 22, 64, 171, 36, 225, 114 },
		{ 34, 19, 21, 102, 132, 188, 16, 76, 124 },
		{ 62, 18, 78, 95, 85, 57, 50, 48, 51 }
	},
	{
		{ 193, 101, 35, 159, 215, 111, 89, 46, 111 },
		{ 60, 148, 31, 172, 219, 228, 21, 18, 111 },
		{ 112, 113, 77, 85, 179, 255, 38, 120, 114 },
		{ 40, 42, 1, 196, 245, 209, 10, 25, 109 },
		{ 100, 80, 8, 43, 154, 1, 51, 26, 71 },
		{ 88, 43, 29, 140, 166, 213, 37, 43, 154 },
		{ 61, 63, 30, 155, 67, 45, 68, 1, 209 },
		{ 142, 78, 78, 16, 255, 128, 34, 197, 171 },
		{ 41, 40, 5, 102, 211, 183, 4, 1, 221 },
		{ 51, 50, 17, 168, 209, 192, 23, 25, 82 }
	},
	{
		{ 125, 98, 42, 88, 104, 85, 117, 175, 82 },
		{ 95, 84, 53, 89, 128, 100, 113, 101, 45 },
		{ 75, 79, 123, 47, 51, 128, 81, 171, 1 },
		{ 57, 17, 5, 71, 102, 57, 53, 41, 49 },
		{ 115, 21, 2, 10, 102, 255, 166, 23, 6 },
		{ 38, 33, 13, 121, 57, 73, 26, 1, 85 },
		{ 41, 10, 67, 138, 77, 110, 90, 47, 114 },
		{ 101, 29, 16, 10, 85, 128, 101, 196, 26 },
		{ 57, 18, 10, 102, 102, 213, 34, 20, 43 },
		{ 117, 20, 15, 36, 163, 128, 68, 1, 26 }
	},
	{
		{ 138, 31, 36, 171, 27, 166, 38, 44, 229 },
		{ 67, 87, 58, 169, 82, 115, 26, 59, 179 },
		{ 63, 59, 90, 180, 59, 166, 93, 73, 154 },
		{ 40, 40, 21, 116, 143, 209, 34, 39, 175 },
		{ 57, 46, 22, 24, 128, 1, 54, 17, 37 },
		{ 47, 15, 16, 183, 34, 223, 49, 45, 183 },
		{ 46, 17, 33, 183, 6, 98, 15, 32, 183 },
		{ 65, 32, 73, 115, 28, 128, 23, 128, 205 },
		{ 40, 3, 9, 115, 51, 192, 18, 6, 223 },
		{ 87, 37, 9, 115, 59, 77, 64, 21, 47 }
	},
	{
		{ 104, 55, 44, 218, 9, 54, 53, 130, 226 },
		{ 64, 90, 70, 205, 40, 41, 23, 26, 57 },
		{ 54, 57, 112, 184, 5, 41, 38, 166, 213 },
		{ 30, 34, 26, 133, 152, 116, 10, 32, 134 },
		{ 75, 32, 12, 51, 192, 255, 160, 43, 51 },
		{ 39, 19, 53, 221, 26, 114, 32, 73, 255 },
		{ 31, 9, 65, 234, 2, 15, 1, 118, 73 },
		{ 88, 31, 35, 67, 102, 85, 55, 186, 85 },
		{ 56, 21, 23, 111, 59, 205, 45, 37, 192 },
		{ 55, 38, 70, 124, 73, 102, 1, 34, 98 }
	},
	{
		{ 102, 61, 71, 37, 34, 53, 31, 243, 192 },
		{ 69, 60, 71, 38, 73, 119, 28, 222, 37 },
		{ 68, 45, 128, 34, 1, 47, 11, 245, 171 },
		{ 62, 17, 19, 70, 146, 85, 55, 62, 70 },
		{ 75, 15, 9, 9, 64, 255, 184, 119, 16 },
		{ 37, 43, 37, 154, 100, 163, 85, 160, 1 },
		{ 63, 9, 92, 136, 28, 64, 32, 201, 85 },
		{ 86, 6, 28, 5, 64, 255, 25, 248, 1 },
		{ 56, 8, 17, 132, 137, 255, 55, 116, 128 },
		{ 58, 15, 20, 82, 135, 57, 26, 121, 40 }
	},
	{
		{ 164, 50, 31, 137, 154, 133, 25, 35, 218 },
		{ 51, 103, 44, 131, 131, 123, 31, 6, 158 },
		{ 86, 40, 64, 135, 148, 224, 45, 183, 128 },
		{ 22, 26, 17, 131, 240, 154, 14, 1, 209 },
		{ 83, 12, 13, 54, 192, 255, 68, 47, 28 },
		{ 45, 16, 21, 91, 64, 222, 7, 1, 197 },
		{ 56, 21, 39, 155, 60, 138, 23, 102, 213 },
		{ 85, 26, 85, 85, 128, 128, 32, 146, 171 },
		{ 18, 11, 7, 63, 144, 171, 4, 4, 246 },
		{ 35, 27, 10, 146, 174, 171, 12, 26, 128 }
	},
	{
		{ 190, 80, 35, 99, 180, 80, 126, 54, 45 },
		{ 85, 126, 47, 87, 176, 51, 41, 20, 32 },
		{ 101, 75, 128, 139, 118, 146, 116, 128, 85 },
		{ 56, 41, 15, 176, 236, 85, 37, 9, 62 },
		{ 146, 36, 19, 30, 171, 255, 97, 27, 20 },
		{ 71, 30, 17, 119, 118, 255, 17, 18, 138 },
		{ 101, 38, 60, 138, 55, 70, 43, 26, 142 },
		{ 138, 45, 61, 62, 219, 1, 81, 188, 64 },
		{ 32, 41, 20, 117, 151, 142, 20, 21, 163 },
		{ 112, 19, 12, 61, 195, 128, 48, 4, 24 }
	}
};

// Token probability update probabilities [plane][band][context][node].
const char[11][3][8][4] COEFF_UPDATE_PROBS @private = {
	{
		{
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 176, 246, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 223, 241, 252, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 249, 253, 253, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 244, 252, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 234, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 253, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 246, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 239, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 254, 255, 254, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 248, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 251, 255, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 251, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 254, 255, 254, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 254, 253, 255, 254, 255, 255, 255, 255, 255, 255 },
			{ 250, 255, 254, 255, 254, 255, 255, 255, 255, 255, 255 },
			{ 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		}
	},
	{
		{
			{ 217, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 225, 252, 241, 253, 255, 255, 254, 255, 255, 255, 255 },
			{ 234, 250, 241, 250, 253, 255, 253, 254, 255, 255, 255 }
		},
		{
			{ 255, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 223, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 238, 253, 254, 254, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 248, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 249, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 253, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 247, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 252, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 253, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 254, 253, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 250, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		}
	},
	{
		{
			{ 186, 251, 250, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 234, 251, 244, 254, 255, 255, 255, 255, 255, 255, 255 },
			{ 251, 251, 243, 253, 254, 255, 254, 255, 255, 255, 255 }
		},
		{
			{ 255, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 236, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 251, 253, 253, 254, 254, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 254, 254, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 254, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		}
	},
	{
		{
			{ 248, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 250, 254, 252, 254, 255, 255, 255, 255, 255, 255, 255 },
			{ 248, 254, 249, 253, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 253, 253, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 246, 253, 253, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 252, 254, 251, 254, 254, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 254, 252, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 248, 254, 253, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 253, 255, 254, 254, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 251, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 245, 251, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 253, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 251, 253, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 252, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 252, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 249, 255, 254, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 254, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 255, 253, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 250, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		},
		{
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 },
			{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 }
		}
	}
};

// Default token probabilities [plane][band][context][node].
const char[11][3][8][4] COEFF_PROBS @private = {
	{
		{
			{ 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128 },
			{ 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128 },
			{ 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128 }
		},
		{
			{ 253, 136, 254, 255, 228, 219, 128, 128, 128, 128, 128 },
			{ 189, 129, 242, 255, 227, 213, 255, 219, 128, 128, 128 },
			{ 106, 126, 227, 252, 214, 209, 255, 255, 128, 128, 128 }
		},
		{
			{ 1, 98, 248, 255, 236, 226, 255, 255, 128, 128, 128 },
			{ 181, 133, 238, 254, 221, 234, 255, 154, 128, 128, 128 },
			{ 78, 134, 202, 247, 198, 180, 255, 219, 128, 128, 128 }
		},
		{
			{ 1, 185, 249, 255, 243, 255, 128, 128, 128, 128, 128 },
			{ 184, 150, 247, 255, 236, 224, 128, 128, 128, 128, 128 },
			{ 77, 110, 216, 255, 236, 230, 128, 128, 128, 128, 128 }
		},
		{
			{ 1, 101, 251, 255, 241, 255, 128, 128, 128, 128, 128 },
			{ 170, 139, 241, 252, 236, 209, 255, 255, 128, 128, 128 },
			{ 37, 116, 196, 243, 228, 255, 255, 255, 128, 128, 128 }
		},
		{
			{ 1, 204, 254, 255, 245, 255, 128, 128, 128, 128, 128 },
			{ 207, 160, 250, 255, 238, 128, 128, 128, 128, 128, 128 },
			{ 102, 103, 231, 255, 211, 171, 128, 128, 128, 128, 128 }
		},
		{
			{ 1, 152, 252, 255, 240, 255, 128, 128, 128, 128, 128 },
			{ 177, 135, 243, 255, 234, 225, 128, 128, 128, 128, 128 },
			{ 80, 129, 211, 255, 194, 224, 128, 128, 128, 128, 128 }
		},
		{
			{ 1, 1, 255, 128, 128, 128, 128, 128, 128, 128, 128 },
			{ 246, 1, 255, 128, 128, 128, 128, 128, 128, 128, 128 },
			{ 255, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128 }
		}
	},
	{
		{
			{ 198, 35, 237, 223, 193, 187, 162, 160, 145, 155, 62 },
			{ 131, 45, 198, 221, 172, 176, 220, 157, 252, 221, 1 },
			{ 68, 47, 146, 208, 149, 167, 221, 162, 255, 223, 128 }
		},
		{
			{ 1, 149, 241, 255, 221, 224, 255, 255, 128, 128, 128 },
			{ 184, 141, 234, 253, 222, 220, 255, 199, 128, 128, 128 },
			{ 81, 99, 181, 242, 176, 190, 249, 202, 255, 255, 128 }
		},
		{
			{ 1, 129, 232, 253, 214, 197, 242, 196, 255, 255, 128 },
			{ 99, 121, 210, 250, 201, 198, 255, 202, 128, 128, 128 },
			{ 23, 91, 163, 242, 170, 187, 247, 210, 255, 255, 128 }
		},
		{
			{ 1, 200, 246, 255, 234, 255, 128, 128, 128, 128, 128 },
			{ 109, 178, 241, 255, 231, 245, 255, 255, 128, 128, 128 },
			{ 44, 130, 201, 253, 205, 192, 255, 255, 128, 128, 128 }
		},
		{
			{ 1, 132, 239, 251, 219, 209, 255, 165, 128, 128, 128 },
			{ 94, 136, 225, 251, 218, 190, 255, 255, 128, 128, 128 },
			{ 22, 100, 174, 245, 186, 161, 255, 199, 128, 128, 128 }
		},
		{
			{ 1, 182, 249, 255, 232, 235, 128, 128, 128, 128, 128 },
			{ 124, 143, 241, 255, 227, 234, 128, 128, 128, 128, 128 },
			{ 35, 77, 181, 251, 193, 211, 255, 205, 128, 128, 128 }
		},
		{
			{ 1, 157, 247, 255, 236, 231, 255, 255, 128, 128, 128 },
			{ 121, 141, 235, 255, 225, 227, 255, 255, 128, 128, 128 },
			{ 45, 99, 188, 251, 195, 217, 255, 224, 128, 128, 128 }
		},
		{
			{ 1, 1, 251, 255, 213, 255, 128, 128, 128, 128, 128 },
			{ 203, 1, 248, 255, 255, 128, 128, 128, 128, 128, 128 },
			{ 137, 1, 177, 255, 224, 255, 128, 128, 128, 128, 128 }
		}
	},
	{
		{
			{ 253, 9, 248, 251, 207, 208, 255, 192, 128, 128, 128 },
			{ 175, 13, 224, 243, 193, 185, 249, 198, 255, 255, 128 },
			{ 73, 17, 171, 221, 161, 179, 236, 167, 255, 234, 128 }
		},
		{
			{ 1, 95, 247, 253, 212, 183, 255, 255, 128, 128, 128 },
			{ 239, 90, 244, 250, 211, 209, 255, 255, 128, 128, 128 },
			{ 155, 77, 195, 248, 188, 195, 255, 255, 128, 128, 128 }
		},
		{
			{ 1, 24, 239, 251, 218, 219, 255, 205, 128, 128, 128 },
			{ 201, 51, 219, 255, 196, 186, 128, 128, 128, 128, 128 },
			{ 69, 46, 190, 239, 201, 218, 255, 228, 128, 128, 128 }
		},
		{
			{ 1, 191, 251, 255, 255, 128, 128, 128, 128, 128, 128 },
			{ 223, 165, 249, 255, 213, 255, 128, 128, 128, 128, 128 },
			{ 141, 124, 248, 255, 255, 128, 128, 128, 128, 128, 128 }
		},
		{
			{ 1, 16, 248, 255, 255, 128, 128, 128, 128, 128, 128 },
			{ 190, 36, 230, 255, 236, 255, 128, 128, 128, 128, 128 },
			{ 149, 1, 255, 128, 128, 128, 128, 128, 128, 128, 128 }
		},
		{
			{ 1, 226, 255, 128, 128, 128, 128, 128, 128, 128, 128 },
			{ 247, 192, 255, 128, 128, 128, 128, 128, 128, 128, 128 },
			{ 240, 128, 255, 128, 128, 128, 128, 128, 128, 128, 128 }
		},
		{
			{ 1, 134, 252, 255, 255, 128, 128, 128, 128, 128, 128 },
			{ 213, 62, 250, 255, 255, 128, 128, 128, 128, 128, 128 },
			{ 55, 93, 255, 128, 128, 128, 128, 128, 128, 128, 128 }
		},
		{
			{ 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128 },
			{ 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128 },
			{ 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128 }
		}
	},
	{
		{
			{ 202, 24, 213, 235, 186, 191, 220, 160, 240, 175, 255 },
			{ 126, 38, 182, 232, 169, 184, 228, 174, 255, 187, 128 },
			{ 61, 46, 138, 219, 151, 178, 240, 170, 255, 216, 128 }
		},
		{
			{ 1, 112, 230, 250, 199, 191, 247, 159, 255, 255, 128 },
			{ 166, 109, 228, 252, 211, 215, 255, 174, 128, 128, 128 },
			{ 39, 77, 162, 232, 172, 180, 245, 178, 255, 255, 128 }
		},
		{
			{ 1, 52, 220, 246, 198, 199, 249, 220, 255, 255, 128 },
			{ 124, 74, 191, 243, 183, 193, 250, 221, 255, 255, 128 },
			{ 24, 71, 130, 219, 154, 170, 243, 182, 255, 255, 128 }
		},
		{
			{ 1, 182, 225, 249, 219, 240, 255, 224, 128, 128, 128 },
			{ 149, 150, 226, 252, 216, 205, 255, 171, 128, 128, 128 },
			{ 28, 108, 170, 242, 183, 194, 254, 223, 255, 255, 128 }
		},
		{
			{ 1, 81, 230, 252, 204, 203, 255, 192, 128, 128, 128 },
			{ 123, 102, 209, 247, 188, 196, 255, 233, 128, 128, 128 },
			{ 20, 95, 153, 243, 164, 173, 255, 203, 128, 128, 128 }
		},
		{
			{ 1, 222, 248, 255, 216, 213, 128, 128, 128, 128, 128 },
			{ 168, 175, 246, 252, 235, 205, 255, 255, 128, 128, 128 },
			{ 47, 116, 215, 255, 211, 212, 255, 255, 128, 128, 128 }
		},
		{
			{ 1, 121, 236, 253, 212, 214, 255, 255, 128, 128, 128 },
			{ 141, 84, 213, 252, 201, 202, 255, 219, 128, 128, 128 },
			{ 42, 80, 160, 240, 162, 185, 255, 205, 128, 128, 128 }
		},
		{
			{ 1, 1, 255, 128, 128, 128, 128, 128, 128, 128, 128 },
			{ 244, 1, 255, 128, 128, 128, 128, 128, 128, 128, 128 },
			{ 238, 1, 255, 128, 128, 128, 128, 128, 128, 128, 128 }
		}
	}
};

// DC dequantization factors.
const short[128] DC_QUANT @private = {
	4, 5, 6, 7, 8, 9, 10, 10, 11, 12, 13, 14, 15, 16, 17, 17,
	18, 19, 20, 20, 21, 21, 22, 22, 23, 23, 24, 25, 25, 26, 27, 28,
	29, 30, 31, 32, 33, 34, 35, 36, 37, 37, 38, 39, 40, 41, 42, 43,
	44, 45, 46, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58,
	59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74,
	75, 76, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89,
	91, 93, 95, 96, 98, 100, 101, 102, 104, 106, 108, 110, 112, 114, 116, 118,
	122, 124, 126, 128, 130, 132, 134, 136, 138, 140, 143, 145, 148, 151, 154, 157
};

// AC dequantization factors.
const short[128] AC_QUANT @private = {
	4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19,
	20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35,
	36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51,
	52, 53, 54, 55, 56, 57, 58, 60, 62, 64, 66, 68, 70, 72, 74, 76,
	78, 80, 82, 84, 86, 88, 90, 92, 94, 96, 98, 100, 102, 104, 106, 108,
	110, 112, 114, 116, 119, 122, 125, 128, 131, 134, 137, 140, 143, 146, 149, 152,
	155, 158, 161, 164, 167, 170, 173, 177, 181, 185, 189, 193, 197, 201, 205, 209,
	213, 217, 221, 225, 229, 234, 239, 245, 249, 254, 259, 264, 269, 274, 279, 284
};

<* The boolean entropy decoder of VP8 (Rust: `ArithmeticDecoder`). *>
struct BoolDecoder @private
{
	char[] data;
	sz pos;
	ulong value;
	uint range;
	int bit_count;
	bool zero_loaded;  // one zero byte may be read past the end
	bool eof;          // read past that: the data is truncated
}

fn void BoolDecoder.init(&self, char[] data)
{
	*self = { .data = data, .range = 255, .bit_count = -8 };
}

fn bool BoolDecoder.read_bool(&self, uint probability)
{
	if (self.bit_count < 0)
	{
		if (self.pos < self.data.len)
		{
			self.value = self.value << 8 | self.data[self.pos++];
		}
		else if (!self.zero_loaded)
		{
			self.zero_loaded = true;
			self.value <<= 8;
		}
		else
		{
			self.eof = true;
			return false;
		}
		self.bit_count += 8;
	}
	uint split = 1 + (((self.range - 1) * probability) >> 8);
	ulong bigsplit = (ulong)split << self.bit_count;
	bool result;
	if (self.value >= bigsplit)
	{
		self.range -= split;
		self.value -= bigsplit;
		result = true;
	}
	else
	{
		self.range = split;
	}
	int shift = self.range.clz() - 24;
	self.range <<= shift;
	self.bit_count -= shift;
	return result;
}

fn bool BoolDecoder.read_flag(&self) @inline => self.read_bool(128);

fn uint BoolDecoder.read_literal(&self, uint n)
{
	uint v = 0;
	for (uint i = 0; i < n; i++) v = v << 1 | (uint)self.read_flag();
	return v;
}

fn int BoolDecoder.read_optional_signed_value(&self, uint n)
{
	if (!self.read_flag()) return 0;
	int magnitude = (int)self.read_literal(n);
	return self.read_flag() ? -magnitude : magnitude;
}

<* Read a value with a tree and its node probabilities, starting at node `start`. *>
fn int BoolDecoder.read_tree(&self, ichar[] tree, char[] probs, uint start = 0)
{
	uint i = start * 2;
	while (true)
	{
		int t = tree[i + (uint)self.read_bool(probs[i >> 1])];
		if (t <= 0) return -t;
		i = (uint)t;
	}
}

struct Segment @private
{
	int ydc, yac, y2dc, y2ac, uvdc, uvac;
	bool delta_values;
	int quantizer_level;
	int loopfilter_level;
}

struct MacroBlock @private
{
	char[16] bpred;
	char luma_mode;
	char chroma_mode;
	char segment;
	bool coeffs_skipped;
	bool non_zero_dct;
}

<* What the next macroblock to the right or below needs from its neighbour. *>
struct PreviousMacroBlock @private
{
	char[4] bpred;
	char[9] complexity;  // non-zero flags: Y2, 4 luma, 2 U, 2 V
}

struct Vp8 @private
{
	BoolDecoder b;
	BoolDecoder[8] partitions;
	uint num_partitions;
	uint width;
	uint height;
	uint mbwidth;
	uint mbheight;
	char[] ybuf;
	char[] ubuf;
	char[] vbuf;
	bool filter_simple;
	uint filter_level;
	uint sharpness;
	bool segments_enabled;
	bool segments_update_map;
	Segment[4] segments;
	char[3] segment_probs;
	bool loop_filter_adjustments;
	int[4] ref_delta;
	int[4] mode_delta;
	char[11][3][8][4] token_probs;
	bool has_skip_prob;
	uint skip_prob;
	PreviousMacroBlock[] top;
	PreviousMacroBlock left;
	MacroBlock[] macroblocks;
	char[] top_border_y;
	char[] top_border_u;
	char[] top_border_v;
	char[17] left_border_y;
	char[9] left_border_u;
	char[9] left_border_v;
}

fn void? Vp8.read_segment_updates(&self)
{
	self.segments_update_map = self.b.read_flag();
	if (self.b.read_flag())
	{
		bool absolute = self.b.read_flag();
		foreach (&s : self.segments) s.delta_values = !absolute;
		foreach (&s : self.segments) s.quantizer_level = self.b.read_optional_signed_value(7);
		foreach (&s : self.segments) s.loopfilter_level = self.b.read_optional_signed_value(6);
	}
	if (self.segments_update_map)
	{
		for (uint i = 0; i < 3; i++) self.segment_probs[i] = self.b.read_flag() ? (char)self.b.read_literal(8) : 255;
	}
	if (self.b.eof) return CORRUPT_DATA~;
}

fn void? Vp8.read_loop_filter_adjustments(&self)
{
	if (self.b.read_flag())
	{
		for (uint i = 0; i < 4; i++) self.ref_delta[i] = self.b.read_optional_signed_value(6);
		for (uint i = 0; i < 4; i++) self.mode_delta[i] = self.b.read_optional_signed_value(6);
	}
	if (self.b.eof) return CORRUPT_DATA~;
}

fn int dc_quant(int index) @private @inline => DC_QUANT[math::clamp(index, 0, 127)];
fn int ac_quant(int index) @private @inline => AC_QUANT[math::clamp(index, 0, 127)];

fn void? Vp8.read_quantization_indices(&self)
{
	int yac_abs = (int)self.b.read_literal(7);
	int ydc_delta = self.b.read_optional_signed_value(4);
	int y2dc_delta = self.b.read_optional_signed_value(4);
	int y2ac_delta = self.b.read_optional_signed_value(4);
	int uvdc_delta = self.b.read_optional_signed_value(4);
	int uvac_delta = self.b.read_optional_signed_value(4);
	uint n = self.segments_enabled ? 4 : 1;
	for (uint i = 0; i < n; i++)
	{
		Segment* s = &self.segments[i];
		int base = yac_abs;
		if (self.segments_enabled) base = s.delta_values ? s.quantizer_level + yac_abs : s.quantizer_level;
		s.ydc = dc_quant(base + ydc_delta);
		s.yac = ac_quant(base);
		s.y2dc = dc_quant(base + y2dc_delta) * 2;
		s.y2ac = ac_quant(base + y2ac_delta) * 155 / 100;
		s.uvdc = dc_quant(base + uvdc_delta);
		s.uvac = ac_quant(base + uvac_delta);
		if (s.y2ac < 8) s.y2ac = 8;
		if (s.uvdc > 132) s.uvdc = 132;
	}
	if (self.b.eof) return CORRUPT_DATA~;
}

fn void? Vp8.update_token_probabilities(&self)
{
	for (uint i = 0; i < 4; i++)
	{
		for (uint j = 0; j < 8; j++)
		{
			for (uint k = 0; k < 3; k++)
			{
				for (uint t = 0; t < 11; t++)
				{
					if (self.b.read_bool(COEFF_UPDATE_PROBS[i][j][k][t])) self.token_probs[i][j][k][t] = (char)self.b.read_literal(8);
				}
			}
		}
	}
	if (self.b.eof) return CORRUPT_DATA~;
}

<* Parse the frame header and set up the partitions; `data` is the whole VP8 chunk. *>
fn void? Vp8.read_frame_header(&self, char[] data)
{
	if (data.len < 10) return INVALID_WEBP~;
	uint tag = le24(data, 0);
	if (tag & 1) return UNSUPPORTED_WEBP~;  // not a key frame
	if (data[3] != 0x9D || data[4] != 0x01 || data[5] != 0x2A) return INVALID_WEBP~;
	self.width = le16(data, 6) & 0x3FFF;
	self.height = le16(data, 8) & 0x3FFF;
	if (self.width == 0 || self.height == 0) return INVALID_WEBP~;
	self.mbwidth = (self.width + 15) / 16;
	self.mbheight = (self.height + 15) / 16;
	sz mbw = (sz)self.mbwidth;
	sz mbh = (sz)self.mbheight;
	self.top = alloc::new_array(tmem, PreviousMacroBlock, mbw);
	self.ybuf = alloc::new_array(tmem, char, mbw * 16 * mbh * 16);
	self.ubuf = alloc::new_array(tmem, char, mbw * 8 * mbh * 8);
	self.vbuf = alloc::new_array(tmem, char, mbw * 8 * mbh * 8);
	self.top_border_y = alloc::new_array(tmem, char, (sz)self.width + 4 + 16);
	self.top_border_y[..] = 127;
	self.top_border_u = alloc::new_array(tmem, char, 8 * mbw);
	self.top_border_u[..] = 127;
	self.top_border_v = alloc::new_array(tmem, char, 8 * mbw);
	self.top_border_v[..] = 127;
	self.left_border_y[..] = 129;
	self.left_border_u[..] = 129;
	self.left_border_v[..] = 129;
	self.macroblocks = alloc::new_array(tmem, MacroBlock, mbw * mbh);
	self.segment_probs = { 255, 255, 255 };
	self.token_probs = COEFF_PROBS;

	sz first_partition_size = (sz)(tag >> 5);
	sz at = 10;
	if (at + first_partition_size > data.len) return CORRUPT_DATA~;
	self.b.init(data[at : first_partition_size]);
	at += first_partition_size;

	BoolDecoder* b = &self.b;
	uint color_space = b.read_literal(1);
	b.read_literal(1);  // pixel type (clamping)
	if (color_space != 0) return INVALID_WEBP~;
	self.segments_enabled = b.read_flag();
	if (self.segments_enabled) self.read_segment_updates()!;
	self.filter_simple = b.read_flag();
	self.filter_level = b.read_literal(6);
	self.sharpness = b.read_literal(3);
	self.loop_filter_adjustments = b.read_flag();
	if (self.loop_filter_adjustments) self.read_loop_filter_adjustments()!;
	uint num_partitions = 1u << b.read_literal(2);
	if (b.eof) return CORRUPT_DATA~;
	self.num_partitions = num_partitions;

	// The sizes of all but the last partition follow the first partition.
	sz sizes_at = at;
	at += (sz)(3 * (num_partitions - 1));
	if (at > data.len) return CORRUPT_DATA~;
	for (uint i = 0; i + 1 < num_partitions; i++)
	{
		sz size = (sz)le24(data, sizes_at + 3 * (sz)i);
		if (at + size > data.len) return CORRUPT_DATA~;
		self.partitions[i].init(data[at : size]);
		at += size;
	}
	self.partitions[num_partitions - 1].init(data[at..]);

	self.read_quantization_indices()!;
	b.read_literal(1);  // refresh entropy probabilities: irrelevant for a single frame
	self.update_token_probabilities()!;
	self.has_skip_prob = b.read_literal(1) == 1;
	if (self.has_skip_prob) self.skip_prob = b.read_literal(8);
	if (b.eof) return CORRUPT_DATA~;
}

fn MacroBlock? Vp8.read_macroblock_header(&self, sz mbx)
{
	MacroBlock mb;
	BoolDecoder* b = &self.b;
	if (self.segments_enabled && self.segments_update_map)
	{
		mb.segment = (char)b.read_tree(&SEGMENT_ID_TREE, &self.segment_probs);
	}
	mb.coeffs_skipped = self.has_skip_prob ? b.read_bool(self.skip_prob) : false;
	mb.luma_mode = (char)b.read_tree(&KEYFRAME_YMODE_TREE, &KEYFRAME_YMODE_PROBS);
	if (mb.luma_mode == B_PRED)
	{
		for (uint y = 0; y < 4; y++)
		{
			for (uint x = 0; x < 4; x++)
			{
				char top = self.top[mbx].bpred[x];
				char left = self.left.bpred[y];
				char mode = (char)b.read_tree(&KEYFRAME_BPRED_MODE_TREE, &BPRED_MODE_PROBS[top][left]);
				mb.bpred[x + y * 4] = mode;
				self.top[mbx].bpred[x] = mode;
				self.left.bpred[y] = mode;
			}
		}
	}
	else
	{
		char mode;
		switch (mb.luma_mode)
		{
			case DC_PRED: mode = B_DC_PRED;
			case V_PRED: mode = B_VE_PRED;
			case H_PRED: mode = B_HE_PRED;
			default: mode = B_TM_PRED;
		}
		for (uint i = 0; i < 4; i++)
		{
			mb.bpred[12 + i] = mode;
			self.left.bpred[i] = mode;
		}
	}
	mb.chroma_mode = (char)b.read_tree(&KEYFRAME_UV_MODE_TREE, &KEYFRAME_UV_MODE_PROBS);
	self.top[mbx].bpred[..] = mb.bpred[12..15];
	if (b.eof) return CORRUPT_DATA~;
	return mb;
}

<* Read the tokens of one 4x4 block (dequantized, in raster order); returns whether any were coded. *>
fn bool? Vp8.read_coefficients(&self, int[] block, uint p, uint plane, uint complexity, int dcq, int acq)
{
	uint first_coeff = plane == PLANE_Y_AFTER_Y2 ? 1 : 0;
	BoolDecoder* d = &self.partitions[p];
	bool has_coefficients = false;
	bool skip = false;
	for (uint i = first_coeff; i < 16; i++)
	{
		char[] probs = &self.token_probs[plane][COEFF_BANDS[i]][complexity];
		int token = d.read_tree(&DCT_TOKEN_TREE, probs, skip ? 1 : 0);
		if (token == DCT_EOB) break;
		if (token == DCT_0)
		{
			// A zero is never followed by an end of block.
			skip = true;
			has_coefficients = true;
			complexity = 0;
			continue;
		}
		int abs_value;
		if (token <= DCT_4)
		{
			abs_value = token;
		}
		else
		{
			uint cat = (uint)(token - DCT_CAT1);
			int extra = 0;
			foreach (t : PROB_DCT_CAT[cat])
			{
				if (t == 0) break;
				extra = extra + extra + (int)d.read_bool(t);
			}
			abs_value = DCT_CAT_BASE[cat] + extra;
		}
		skip = false;
		complexity = abs_value == 0 ? 0 : abs_value == 1 ? 1 : 2;
		if (d.read_flag()) abs_value = -abs_value;
		uint zigzag = ZIGZAG[i];
		block[zigzag] = abs_value * (zigzag > 0 ? acq : dcq);
		has_coefficients = true;
	}
	if (d.eof) return CORRUPT_DATA~;
	return has_coefficients;
}

fn void? Vp8.read_residual_data(&self, MacroBlock* mb, sz mbx, uint p, int[] blocks)
{
	Segment* s = &self.segments[mb.segment];
	PreviousMacroBlock* top = &self.top[mbx];
	uint plane = PLANE_Y_WITH_DC;
	if (mb.luma_mode != B_PRED)
	{
		// The DCs of the luma blocks are coded in a separate Walsh-Hadamard transformed block.
		int[16] block;
		uint complexity = (uint)top.complexity[0] + self.left.complexity[0];
		bool n = self.read_coefficients(&block, p, PLANE_Y2, complexity, s.y2dc, s.y2ac)!;
		self.left.complexity[0] = (char)n;
		top.complexity[0] = (char)n;
		iwht4x4(&block);
		for (sz k = 0; k < 16; k++) blocks[16 * k] = block[k];
		plane = PLANE_Y_AFTER_Y2;
	}
	for (uint y = 0; y < 4; y++)
	{
		char left = self.left.complexity[y + 1];
		for (uint x = 0; x < 4; x++)
		{
			int[] block = blocks[(x + y * 4) * 16 : 16];
			uint complexity = (uint)top.complexity[x + 1] + left;
			bool n = self.read_coefficients(block, p, plane, complexity, s.ydc, s.yac)!;
			if (block[0] != 0 || n)
			{
				mb.non_zero_dct = true;
				idct4x4(block);
			}
			left = (char)n;
			top.complexity[x + 1] = (char)n;
		}
		self.left.complexity[y + 1] = left;
	}
	for (uint j = 5; j <= 7; j += 2)
	{
		for (uint y = 0; y < 2; y++)
		{
			char left = self.left.complexity[y + j];
			for (uint x = 0; x < 2; x++)
			{
				int[] block = blocks[(x + y * 2 + (j == 5 ? 16 : 20)) * 16 : 16];
				uint complexity = (uint)top.complexity[x + j] + left;
				bool n = self.read_coefficients(block, p, PLANE_CHROMA, complexity, s.uvdc, s.uvac)!;
				if (block[0] != 0 || n)
				{
					mb.non_zero_dct = true;
					idct4x4(block);
				}
				left = (char)n;
				top.complexity[x + j] = (char)n;
			}
			self.left.complexity[y + j] = left;
		}
	}
}

const long CONST1 @private = 20091;
const long CONST2 @private = 35468;

fn void idct4x4(int[] block) @private
{
	for (sz i = 0; i < 4; i++)
	{
		long a1 = (long)block[i] + block[8 + i];
		long b1 = (long)block[i] - block[8 + i];
		long t1 = (block[4 + i] * CONST2) >> 16;
		long t2 = block[12 + i] + ((block[12 + i] * CONST1) >> 16);
		long c1 = t1 - t2;
		t1 = block[4 + i] + ((block[4 + i] * CONST1) >> 16);
		t2 = (block[12 + i] * CONST2) >> 16;
		long d1 = t1 + t2;
		block[i] = (int)(a1 + d1);
		block[4 + i] = (int)(b1 + c1);
		block[12 + i] = (int)(a1 - d1);
		block[8 + i] = (int)(b1 - c1);
	}
	for (sz i = 0; i < 4; i++)
	{
		long a1 = (long)block[4 * i] + block[4 * i + 2];
		long b1 = (long)block[4 * i] - block[4 * i + 2];
		long t1 = (block[4 * i + 1] * CONST2) >> 16;
		long t2 = block[4 * i + 3] + ((block[4 * i + 3] * CONST1) >> 16);
		long c1 = t1 - t2;
		t1 = block[4 * i + 1] + ((block[4 * i + 1] * CONST1) >> 16);
		t2 = (block[4 * i + 3] * CONST2) >> 16;
		long d1 = t1 + t2;
		block[4 * i] = (int)((a1 + d1 + 4) >> 3);
		block[4 * i + 3] = (int)((a1 - d1 + 4) >> 3);
		block[4 * i + 1] = (int)((b1 + c1 + 4) >> 3);
		block[4 * i + 2] = (int)((b1 - c1 + 4) >> 3);
	}
}

fn void iwht4x4(int[] block) @private
{
	for (sz i = 0; i < 4; i++)
	{
		int a1 = block[i] + block[12 + i];
		int b1 = block[4 + i] + block[8 + i];
		int c1 = block[4 + i] - block[8 + i];
		int d1 = block[i] - block[12 + i];
		block[i] = a1 + b1;
		block[4 + i] = c1 + d1;
		block[8 + i] = a1 - b1;
		block[12 + i] = d1 - c1;
	}
	for (sz i = 0; i < 16; i += 4)
	{
		int a1 = block[i] + block[i + 3];
		int b1 = block[i + 1] + block[i + 2];
		int c1 = block[i + 1] - block[i + 2];
		int d1 = block[i] - block[i + 3];
		block[i] = (a1 + b1 + 3) >> 3;
		block[i + 1] = (c1 + d1 + 3) >> 3;
		block[i + 2] = (a1 - b1 + 3) >> 3;
		block[i + 3] = (d1 - c1 + 3) >> 3;
	}
}

// Prediction work spaces: a block with its top row and left column (and for luma 4 pixels to
// the right of the top row, for the sub-block modes).
const sz LUMA_STRIDE @private = 1 + 16 + 4;
const sz LUMA_BLOCK_SIZE @private = LUMA_STRIDE * (1 + 16);
const sz CHROMA_STRIDE @private = 8 + 1;
const sz CHROMA_BLOCK_SIZE @private = CHROMA_STRIDE * (8 + 1);

fn void create_border_luma(char[] ws, sz mbx, sz mby, sz mbw, char[] top, char[] left) @private
{
	sz stride = LUMA_STRIDE;
	if (mby == 0)
	{
		ws[1 : stride - 1] = 127;
	}
	else
	{
		ws[1 : 16] = top[mbx * 16 : 16];
		if (mbx == mbw - 1)
		{
			ws[17 : 4] = top[mbx * 16 + 15];
		}
		else
		{
			ws[17 : 4] = top[mbx * 16 + 16 : 4];
		}
	}
	for (sz i = 17; i < stride; i++)
	{
		ws[4 * stride + i] = ws[i];
		ws[8 * stride + i] = ws[i];
		ws[12 * stride + i] = ws[i];
	}
	for (sz i = 0; i < 16; i++) ws[(i + 1) * stride] = mbx == 0 ? 129 : left[i + 1];
	ws[0] = mby == 0 ? 127 : mbx == 0 ? 129 : left[0];
}

fn void create_border_chroma(char[] ws, sz mbx, sz mby, char[] top, char[] left) @private
{
	sz stride = CHROMA_STRIDE;
	if (mby == 0)
	{
		ws[1 : 8] = 127;
	}
	else
	{
		ws[1 : 8] = top[mbx * 8 : 8];
	}
	for (sz y = 0; y < 8; y++) ws[(y + 1) * stride] = mbx == 0 ? 129 : left[y + 1];
	ws[0] = mby == 0 ? 127 : mbx == 0 ? 129 : left[0];
}

fn void add_residue(char[] ws, int[] rblock, sz y0, sz x0, sz stride) @private
{
	sz pos = y0 * stride + x0;
	for (sz y = 0; y < 4; y++)
	{
		for (sz x = 0; x < 4; x++) ws[pos + x] = (char)math::clamp(rblock[y * 4 + x] + ws[pos + x], 0, 255);
		pos += stride;
	}
}

fn char avg3(char l, char m, char r) @private @inline => (char)(((uint)l + 2 * (uint)m + r + 2) >> 2);
fn char avg2(char m, char r) @private @inline => (char)(((uint)m + r + 1) >> 1);

fn void predict_vpred(char[] a, sz size, sz x0, sz y0, sz stride) @private
{
	for (sz y = 0; y < size; y++) a[(y0 + y) * stride + x0 : size] = a[(y0 - 1) * stride + x0 : size];
}

fn void predict_hpred(char[] a, sz size, sz x0, sz y0, sz stride) @private
{
	for (sz y = 0; y < size; y++) a[(y0 + y) * stride + x0 : size] = a[(y0 + y) * stride + x0 - 1];
}

fn void predict_dcpred(char[] a, sz size, sz stride, bool above, bool left) @private
{
	uint sum = 0;
	uint shf = size == 8 ? 2 : 3;
	if (left)
	{
		for (sz y = 0; y < size; y++) sum += a[(y + 1) * stride];
		shf++;
	}
	if (above)
	{
		for (sz x = 1; x <= size; x++) sum += a[x];
		shf++;
	}
	char dc = !left && !above ? 128 : (char)((sum + (1u << (shf - 1))) >> shf);
	for (sz y = 0; y < size; y++) a[1 + stride * (y + 1) : size] = dc;
}

fn void predict_tmpred(char[] a, sz size, sz x0, sz y0, sz stride) @private
{
	int p = a[(y0 - 1) * stride + x0 - 1];
	for (sz y = 0; y < size; y++)
	{
		int left_minus_p = (int)a[(y0 + y) * stride + x0 - 1] - p;
		for (sz x = 0; x < size; x++)
		{
			a[(y0 + y) * stride + x0 + x] = (char)math::clamp(left_minus_p + a[(y0 - 1) * stride + x0 + x], 0, 255);
		}
	}
}

<* Predict a 4x4 sub-block with `mode` (RFC 6386 section 12.3). *>
fn void predict_subblock(char[] a, char mode, sz x0, sz y0, sz stride) @private
{
	if (mode == B_TM_PRED)
	{
		predict_tmpred(a, 4, x0, y0, stride);
		return;
	}
	sz top = (y0 - 1) * stride + x0;  // first pixel above the block
	char p = a[top - 1];                // above left
	char[8] t = a[top : 8];             // above and above right
	char[4] l = { a[y0 * stride + x0 - 1], a[(y0 + 1) * stride + x0 - 1], a[(y0 + 2) * stride + x0 - 1], a[(y0 + 3) * stride + x0 - 1] };
	// The edge from bottom left to top right: l3 l2 l1 l0 p t0 t1 t2 t3.
	char[9] e = { l[3], l[2], l[1], l[0], p, t[0], t[1], t[2], t[3] };
	char[16] o;
	switch (mode)
	{
		case B_VE_PRED:
			char[4] avg = { avg3(p, t[0], t[1]), avg3(t[0], t[1], t[2]), avg3(t[1], t[2], t[3]), avg3(t[2], t[3], t[4]) };
			for (sz y = 0; y < 4; y++) o[y * 4 : 4] = avg[..];
		case B_HE_PRED:
			char[4] avg = { avg3(p, l[0], l[1]), avg3(l[0], l[1], l[2]), avg3(l[1], l[2], l[3]), avg3(l[2], l[3], l[3]) };
			for (sz y = 0; y < 4; y++) o[y * 4 : 4] = avg[y];
		case B_DC_PRED:
			uint v = 4;
			for (sz i = 0; i < 4; i++) v += (uint)t[i] + l[i];
			o[..] = (char)(v >> 3);
		case B_LD_PRED:
			char[7] avg;
			for (sz i = 0; i < 7; i++) avg[i] = avg3(t[i], t[i + 1], i + 2 < 8 ? t[i + 2] : t[7]);
			for (sz y = 0; y < 4; y++) o[y * 4 : 4] = avg[y : 4];
		case B_RD_PRED:
			char[7] avg;
			for (sz i = 0; i < 7; i++) avg[i] = avg3(e[i], e[i + 1], e[i + 2]);
			for (sz y = 0; y < 4; y++) o[y * 4 : 4] = avg[3 - y : 4];
		case B_VR_PRED:
			o[12] = avg3(e[1], e[2], e[3]);
			o[8] = avg3(e[2], e[3], e[4]);
			o[13] = o[4] = avg3(e[3], e[4], e[5]);
			o[9] = o[0] = avg2(e[4], e[5]);
			o[14] = o[5] = avg3(e[4], e[5], e[6]);
			o[10] = o[1] = avg2(e[5], e[6]);
			o[15] = o[6] = avg3(e[5], e[6], e[7]);
			o[11] = o[2] = avg2(e[6], e[7]);
			o[7] = avg3(e[6], e[7], e[8]);
			o[3] = avg2(e[7], e[8]);
		case B_VL_PRED:
			o[0] = avg2(t[0], t[1]);
			o[4] = avg3(t[0], t[1], t[2]);
			o[8] = o[1] = avg2(t[1], t[2]);
			o[5] = o[12] = avg3(t[1], t[2], t[3]);
			o[9] = o[2] = avg2(t[2], t[3]);
			o[13] = o[6] = avg3(t[2], t[3], t[4]);
			o[10] = o[3] = avg2(t[3], t[4]);
			o[14] = o[7] = avg3(t[3], t[4], t[5]);
			o[11] = avg3(t[4], t[5], t[6]);
			o[15] = avg3(t[5], t[6], t[7]);
		case B_HD_PRED:
			o[12] = avg2(e[0], e[1]);
			o[13] = avg3(e[0], e[1], e[2]);
			o[8] = o[14] = avg2(e[1], e[2]);
			o[9] = o[15] = avg3(e[1], e[2], e[3]);
			o[10] = o[4] = avg2(e[2], e[3]);
			o[11] = o[5] = avg3(e[2], e[3], e[4]);
			o[6] = o[0] = avg2(e[3], e[4]);
			o[7] = o[1] = avg3(e[3], e[4], e[5]);
			o[2] = avg3(e[4], e[5], e[6]);
			o[3] = avg3(e[5], e[6], e[7]);
		default:  // B_HU_PRED
			o[0] = avg2(l[0], l[1]);
			o[1] = avg3(l[0], l[1], l[2]);
			o[2] = o[4] = avg2(l[1], l[2]);
			o[3] = o[5] = avg3(l[1], l[2], l[3]);
			o[6] = o[8] = avg2(l[2], l[3]);
			o[7] = o[9] = avg3(l[2], l[3], l[3]);
			o[10] = o[11] = o[12] = o[13] = o[14] = o[15] = l[3];
	}
	for (sz y = 0; y < 4; y++) a[(y0 + y) * stride + x0 : 4] = o[y * 4 : 4];
}

fn void Vp8.intra_predict_luma(&self, sz mbx, sz mby, MacroBlock* mb, int[] resdata)
{
	sz stride = LUMA_STRIDE;
	sz mw = (sz)self.mbwidth;
	char[LUMA_BLOCK_SIZE] ws;
	create_border_luma(&ws, mbx, mby, mw, self.top_border_y, &self.left_border_y);
	switch (mb.luma_mode)
	{
		case V_PRED: predict_vpred(&ws, 16, 1, 1, stride);
		case H_PRED: predict_hpred(&ws, 16, 1, 1, stride);
		case TM_PRED: predict_tmpred(&ws, 16, 1, 1, stride);
		case DC_PRED: predict_dcpred(&ws, 16, stride, mby != 0, mbx != 0);
		default:
			for (sz sby = 0; sby < 4; sby++)
			{
				for (sz sbx = 0; sbx < 4; sbx++)
				{
					sz i = sbx + sby * 4;
					predict_subblock(&ws, mb.bpred[i], sbx * 4 + 1, sby * 4 + 1, stride);
					add_residue(&ws, resdata[i * 16 : 16], sby * 4 + 1, sbx * 4 + 1, stride);
				}
			}
	}
	if (mb.luma_mode != B_PRED)
	{
		for (sz y = 0; y < 4; y++)
		{
			for (sz x = 0; x < 4; x++) add_residue(&ws, resdata[(x + y * 4) * 16 : 16], 1 + y * 4, 1 + x * 4, stride);
		}
	}
	self.left_border_y[0] = ws[16];
	for (sz i = 0; i < 16; i++) self.left_border_y[i + 1] = ws[(i + 1) * stride + 16];
	self.top_border_y[mbx * 16 : 16] = ws[16 * stride + 1 : 16];
	for (sz y = 0; y < 16; y++)
	{
		self.ybuf[(mby * 16 + y) * mw * 16 + mbx * 16 : 16] = ws[(1 + y) * stride + 1 : 16];
	}
}

fn void set_chroma_border(char[] left, char[] top, char[] block, sz mbx) @private
{
	sz stride = CHROMA_STRIDE;
	left[0] = block[8];
	for (sz i = 0; i < 8; i++) left[i + 1] = block[(i + 1) * stride + 8];
	top[mbx * 8 : 8] = block[8 * stride + 1 : 8];
}

fn void Vp8.intra_predict_chroma(&self, sz mbx, sz mby, MacroBlock* mb, int[] resdata)
{
	sz stride = CHROMA_STRIDE;
	sz mw = (sz)self.mbwidth;
	char[CHROMA_BLOCK_SIZE] uws;
	char[CHROMA_BLOCK_SIZE] vws;
	create_border_chroma(&uws, mbx, mby, self.top_border_u, &self.left_border_u);
	create_border_chroma(&vws, mbx, mby, self.top_border_v, &self.left_border_v);
	switch (mb.chroma_mode)
	{
		case DC_PRED:
			predict_dcpred(&uws, 8, stride, mby != 0, mbx != 0);
			predict_dcpred(&vws, 8, stride, mby != 0, mbx != 0);
		case V_PRED:
			predict_vpred(&uws, 8, 1, 1, stride);
			predict_vpred(&vws, 8, 1, 1, stride);
		case H_PRED:
			predict_hpred(&uws, 8, 1, 1, stride);
			predict_hpred(&vws, 8, 1, 1, stride);
		default:
			predict_tmpred(&uws, 8, 1, 1, stride);
			predict_tmpred(&vws, 8, 1, 1, stride);
	}
	for (sz y = 0; y < 2; y++)
	{
		for (sz x = 0; x < 2; x++)
		{
			sz i = x + y * 2;
			add_residue(&uws, resdata[(16 + i) * 16 : 16], 1 + y * 4, 1 + x * 4, stride);
			add_residue(&vws, resdata[(20 + i) * 16 : 16], 1 + y * 4, 1 + x * 4, stride);
		}
	}
	set_chroma_border(&self.left_border_u, self.top_border_u, &uws, mbx);
	set_chroma_border(&self.left_border_v, self.top_border_v, &vws, mbx);
	for (sz y = 0; y < 8; y++)
	{
		sz index = (mby * 8 + y) * mw * 8 + mbx * 8;
		self.ubuf[index : 8] = uws[(1 + y) * stride + 1 : 8];
		self.vbuf[index : 8] = vws[(1 + y) * stride + 1 : 8];
	}
}

// Loop filters (RFC 6386 section 15). `point` is the first pixel after the edge (q0) and
// `stride` steps across the edge: 1 for a vertical edge, the row length for a horizontal one.

fn int clamp_s8(int v) @private @inline => math::clamp(v, -128, 127);
fn int u2s(char v) @private @inline => (int)v - 128;
fn char s2u(int v) @private @inline => (char)(clamp_s8(v) + 128);
fn uint diff(char a, char b) @private @inline => a > b ? (uint)a - b : (uint)b - a;

fn int common_adjust(bool use_outer_taps, char[] px, sz point, sz stride) @private
{
	int p1 = u2s(px[point - 2 * stride]);
	int p0 = u2s(px[point - stride]);
	int q0 = u2s(px[point]);
	int q1 = u2s(px[point + stride]);
	int outer = use_outer_taps ? clamp_s8(p1 - q1) : 0;
	int a = clamp_s8(outer + 3 * (q0 - p0));
	int b = clamp_s8(a + 3) >> 3;
	a = clamp_s8(a + 4) >> 3;
	px[point] = s2u(q0 - a);
	px[point - stride] = s2u(p0 + b);
	return a;
}

fn bool simple_threshold(uint filter_limit, char[] px, sz point, sz stride) @private @inline
	=> diff(px[point - stride], px[point]) * 2 + diff(px[point - 2 * stride], px[point + stride]) / 2 <= filter_limit;

fn bool should_filter(uint interior_limit, uint edge_limit, char[] px, sz point, sz stride) @private
	=> simple_threshold(edge_limit, px, point, stride)
		&& diff(px[point - 4 * stride], px[point - 3 * stride]) <= interior_limit
		&& diff(px[point - 3 * stride], px[point - 2 * stride]) <= interior_limit
		&& diff(px[point - 2 * stride], px[point - stride]) <= interior_limit
		&& diff(px[point + 3 * stride], px[point + 2 * stride]) <= interior_limit
		&& diff(px[point + 2 * stride], px[point + stride]) <= interior_limit
		&& diff(px[point + stride], px[point]) <= interior_limit;

fn bool high_edge_variance(uint threshold, char[] px, sz point, sz stride) @private @inline
	=> diff(px[point - 2 * stride], px[point - stride]) > threshold || diff(px[point + stride], px[point]) > threshold;

fn void simple_segment(uint edge_limit, char[] px, sz point, sz stride) @private
{
	if (simple_threshold(edge_limit, px, point, stride)) common_adjust(true, px, point, stride);
}

fn void subblock_filter(uint hev_threshold, uint interior_limit, uint edge_limit, char[] px, sz point, sz stride) @private
{
	if (!should_filter(interior_limit, edge_limit, px, point, stride)) return;
	bool hv = high_edge_variance(hev_threshold, px, point, stride);
	int a = (common_adjust(hv, px, point, stride) + 1) >> 1;
	if (!hv)
	{
		px[point + stride] = s2u(u2s(px[point + stride]) - a);
		px[point - 2 * stride] = s2u(u2s(px[point - 2 * stride]) + a);
	}
}

fn void macroblock_filter(uint hev_threshold, uint interior_limit, uint edge_limit, char[] px, sz point, sz stride) @private
{
	if (!should_filter(interior_limit, edge_limit, px, point, stride)) return;
	if (high_edge_variance(hev_threshold, px, point, stride))
	{
		common_adjust(true, px, point, stride);
		return;
	}
	int p2 = u2s(px[point - 3 * stride]);
	int p1 = u2s(px[point - 2 * stride]);
	int p0 = u2s(px[point - stride]);
	int q0 = u2s(px[point]);
	int q1 = u2s(px[point + stride]);
	int q2 = u2s(px[point + 2 * stride]);
	int w = clamp_s8(clamp_s8(p1 - q1) + 3 * (q0 - p0));
	int a = clamp_s8((27 * w + 63) >> 7);
	px[point] = s2u(q0 - a);
	px[point - stride] = s2u(p0 + a);
	a = clamp_s8((18 * w + 63) >> 7);
	px[point + stride] = s2u(q1 - a);
	px[point - 2 * stride] = s2u(p1 + a);
	a = clamp_s8((9 * w + 63) >> 7);
	px[point + 2 * stride] = s2u(q2 - a);
	px[point - 3 * stride] = s2u(p2 + a);
}

<* Filter level, interior limit and high edge variance threshold of a macroblock. *>
fn uint[3] Vp8.filter_parameters(&self, MacroBlock* mb)
{
	Segment* segment = &self.segments[mb.segment];
	int filter_level = (int)self.filter_level;
	if (filter_level == 0) return { 0, 0, 0 };
	if (self.segments_enabled)
	{
		filter_level = segment.delta_values ? filter_level + segment.loopfilter_level : segment.loopfilter_level;
	}
	filter_level = math::clamp(filter_level, 0, 63);
	if (self.loop_filter_adjustments)
	{
		filter_level += self.ref_delta[0];
		if (mb.luma_mode == B_PRED) filter_level += self.mode_delta[0];
	}
	uint level = (uint)math::clamp(filter_level, 0, 63);
	uint interior_limit = level;
	if (self.sharpness > 0)
	{
		interior_limit >>= self.sharpness > 4 ? 2 : 1;
		if (interior_limit > 9 - self.sharpness) interior_limit = 9 - self.sharpness;
	}
	if (interior_limit == 0) interior_limit = 1;
	uint hev_threshold = level >= 40 ? 2 : level >= 15 ? 1 : 0;
	return { level, interior_limit, hev_threshold };
}

fn void Vp8.loop_filter(&self, sz mbx, sz mby, MacroBlock* mb)
{
	sz luma_w = (sz)self.mbwidth * 16;
	sz chroma_w = (sz)self.mbwidth * 8;
	uint[3] params = self.filter_parameters(mb);
	uint filter_level = params[0];
	uint interior_limit = params[1];
	uint hev_threshold = params[2];
	if (filter_level == 0) return;
	uint mbedge_limit = (filter_level + 2) * 2 + interior_limit;
	uint sub_bedge_limit = filter_level * 2 + interior_limit;
	bool do_subblock_filtering = mb.luma_mode == B_PRED || (!mb.coeffs_skipped && mb.non_zero_dct);
	char[] ybuf = self.ybuf;
	char[] ubuf = self.ubuf;
	char[] vbuf = self.vbuf;
	// Vertical edges: the left macroblock edge, then the inner edges.
	if (mbx > 0)
	{
		for (sz y = 0; y < 16; y++)
		{
			sz point = (mby * 16 + y) * luma_w + mbx * 16;
			if (self.filter_simple)
			{
				simple_segment(mbedge_limit, ybuf, point, 1);
			}
			else
			{
				macroblock_filter(hev_threshold, interior_limit, mbedge_limit, ybuf, point, 1);
			}
		}
		if (!self.filter_simple)
		{
			for (sz y = 0; y < 8; y++)
			{
				sz point = (mby * 8 + y) * chroma_w + mbx * 8;
				macroblock_filter(hev_threshold, interior_limit, mbedge_limit, ubuf, point, 1);
				macroblock_filter(hev_threshold, interior_limit, mbedge_limit, vbuf, point, 1);
			}
		}
	}
	if (do_subblock_filtering)
	{
		for (sz x = 4; x < 16; x += 4)
		{
			for (sz y = 0; y < 16; y++)
			{
				sz point = (mby * 16 + y) * luma_w + mbx * 16 + x;
				if (self.filter_simple)
				{
					simple_segment(sub_bedge_limit, ybuf, point, 1);
				}
				else
				{
					subblock_filter(hev_threshold, interior_limit, sub_bedge_limit, ybuf, point, 1);
				}
			}
		}
		if (!self.filter_simple)
		{
			for (sz y = 0; y < 8; y++)
			{
				sz point = (mby * 8 + y) * chroma_w + mbx * 8 + 4;
				subblock_filter(hev_threshold, interior_limit, sub_bedge_limit, ubuf, point, 1);
				subblock_filter(hev_threshold, interior_limit, sub_bedge_limit, vbuf, point, 1);
			}
		}
	}
	// Horizontal edges: the top macroblock edge, then the inner edges.
	if (mby > 0)
	{
		for (sz x = 0; x < 16; x++)
		{
			sz point = mby * 16 * luma_w + mbx * 16 + x;
			if (self.filter_simple)
			{
				simple_segment(mbedge_limit, ybuf, point, luma_w);
			}
			else
			{
				macroblock_filter(hev_threshold, interior_limit, mbedge_limit, ybuf, point, luma_w);
			}
		}
		if (!self.filter_simple)
		{
			for (sz x = 0; x < 8; x++)
			{
				sz point = mby * 8 * chroma_w + mbx * 8 + x;
				macroblock_filter(hev_threshold, interior_limit, mbedge_limit, ubuf, point, chroma_w);
				macroblock_filter(hev_threshold, interior_limit, mbedge_limit, vbuf, point, chroma_w);
			}
		}
	}
	if (do_subblock_filtering)
	{
		for (sz y = 4; y < 16; y += 4)
		{
			for (sz x = 0; x < 16; x++)
			{
				sz point = (mby * 16 + y) * luma_w + mbx * 16 + x;
				if (self.filter_simple)
				{
					simple_segment(sub_bedge_limit, ybuf, point, luma_w);
				}
				else
				{
					subblock_filter(hev_threshold, interior_limit, sub_bedge_limit, ybuf, point, luma_w);
				}
			}
		}
		if (!self.filter_simple)
		{
			for (sz x = 0; x < 8; x++)
			{
				sz point = (mby * 8 + 4) * chroma_w + mbx * 8 + x;
				subblock_filter(hev_threshold, interior_limit, sub_bedge_limit, ubuf, point, chroma_w);
				subblock_filter(hev_threshold, interior_limit, sub_bedge_limit, vbuf, point, chroma_w);
			}
		}
	}
}

<* Decode a VP8 key frame into Y, U and V planes (of `tmem`). *>
fn void? Vp8.decode(&self, char[] data)
{
	self.read_frame_header(data)!;
	int[384] blocks;
	for (sz mby = 0; mby < (sz)self.mbheight; mby++)
	{
		uint p = (uint)mby % self.num_partitions;
		self.left = {};
		for (sz mbx = 0; mbx < (sz)self.mbwidth; mbx++)
		{
			MacroBlock mb = self.read_macroblock_header(mbx)!;
			blocks[..] = 0;
			if (!mb.coeffs_skipped)
			{
				self.read_residual_data(&mb, mbx, p, &blocks)!;
			}
			else
			{
				if (mb.luma_mode != B_PRED)
				{
					self.left.complexity[0] = 0;
					self.top[mbx].complexity[0] = 0;
				}
				self.left.complexity[1..8] = 0;
				self.top[mbx].complexity[1..8] = 0;
			}
			self.intra_predict_luma(mbx, mby, &mb, &blocks);
			self.intra_predict_chroma(mbx, mby, &mb, &blocks);
			self.macroblocks[mby * (sz)self.mbwidth + mbx] = mb;
		}
		self.left_border_y[..] = 129;
		self.left_border_u[..] = 129;
		self.left_border_v[..] = 129;
	}
	for (sz mby = 0; mby < (sz)self.mbheight; mby++)
	{
		for (sz mbx = 0; mbx < (sz)self.mbwidth; mbx++)
		{
			self.loop_filter(mbx, mby, &self.macroblocks[mby * (sz)self.mbwidth + mbx]);
		}
	}
}

fn int mulhi(char v, int coeff) @private @inline => (int)(((uint)v * (uint)coeff) >> 8);
fn char clip_yuv(int v) @private @inline => (char)math::clamp(v >> 6, 0, 255);

<* The upsampled chroma value: 9:3:3:1 weights of the nearest and the next chroma samples. *>
fn char fancy_chroma(char[] plane, sz stride, sz near_y, sz far_y, sz near_x, sz far_x) @private @inline
	=> (char)((9 * (uint)plane[near_y * stride + near_x] + 3 * (uint)plane[near_y * stride + far_x]
		+ 3 * (uint)plane[far_y * stride + near_x] + (uint)plane[far_y * stride + far_x] + 8) / 16);

<*
 Convert the decoded planes to RGBA with bilinear ("fancy") chroma upsampling, as image-webp's
 `fill_rgb_buffer_fancy` and libwebp's default; alpha is set to 255.
*>
fn void Vp8.fill_rgba(&self, char[] out)
{
	sz w = (sz)self.width;
	sz h = (sz)self.height;
	sz stride = (sz)self.mbwidth * 16;
	sz cstride = (sz)self.mbwidth * 8;
	sz cw = (w + 1) / 2;
	sz ch = (h + 1) / 2;
	for (sz y = 0; y < h; y++)
	{
		// The chroma row nearest to this row and the one on its other side.
		sz near_y = y / 2;
		sz far_y = near_y;
		if (y & 1)
		{
			far_y = near_y + 1;
			if (far_y >= ch) far_y = near_y;
		}
		else if (y > 0)
		{
			far_y = near_y - 1;
		}
		for (sz x = 0; x < w; x++)
		{
			sz near_x = x / 2;
			sz far_x = near_x;
			if (x & 1)
			{
				far_x = near_x + 1;
				if (far_x >= cw) far_x = near_x;
			}
			else if (x > 0)
			{
				far_x = near_x - 1;
			}
			char u = fancy_chroma(self.ubuf, cstride, near_y, far_y, near_x, far_x);
			char v = fancy_chroma(self.vbuf, cstride, near_y, far_y, near_x, far_x);
			int luma = mulhi(self.ybuf[y * stride + x], 19077);
			char[] o = out[(y * w + x) * 4 : 4];
			o[0] = clip_yuv(luma + mulhi(v, 26149) - 14234);
			o[1] = clip_yuv(luma - mulhi(u, 6419) - mulhi(v, 13320) + 8708);
			o[2] = clip_yuv(luma + mulhi(u, 33050) - 17685);
			o[3] = 255;
		}
	}
}

<* Decode a VP8 chunk of the given size to opaque RGBA pixels of `tmem`. *>
fn char[]? decode_lossy(char[] data, uint width, uint height) @private
{
	Vp8* d = mem::tnew(Vp8);
	d.decode(data)!;
	if (d.width != width || d.height != height) return INVALID_WEBP~;
	char[] rgba = alloc::new_array(tmem, char, (sz)width * (sz)height * 4);
	d.fill_rgba(rgba);
	return rgba;
}

// ---------------------------------------------------------------------------------------------
// Alpha (ALPH)
// ---------------------------------------------------------------------------------------------

<* The prediction of the alpha at (x, y) from the alphas already in `rgba`. *>
fn char alpha_predictor(sz x, sz y, sz width, uint filtering, char[] rgba) @private
{
	if (filtering == 0 || (x == 0 && y == 0)) return 0;
	char left = x > 0 ? rgba[(y * width + x - 1) * 4 + 3] : 0;
	char top = y > 0 ? rgba[((y - 1) * width + x) * 4 + 3] : 0;
	switch (filtering)
	{
		case 1:  // horizontal
			return x == 0 ? top : left;
		case 2:  // vertical
			return y == 0 ? left : top;
		default:  // gradient
			if (x == 0) return top;
			if (y == 0) return left;
			int top_left = rgba[((y - 1) * width + x - 1) * 4 + 3];
			return (char)math::clamp((int)left + top - top_left, 0, 255);
	}
}

<* Decode an ALPH chunk into the alpha bytes of `rgba`. *>
fn void? apply_alpha_chunk(char[] chunk, uint width, uint height, char[] rgba) @private
{
	if (chunk.len < 1) return INVALID_WEBP~;
	char info = chunk[0];
	uint preprocessing = (info >> 4) & 3;
	uint filtering = (info >> 2) & 3;
	uint compression = info & 3;
	if (preprocessing > 1 || compression > 1) return INVALID_WEBP~;
	sz n = (sz)width * (sz)height;
	char[] data;
	if (compression == 1)
	{
		char[] argb = alloc::new_array(tmem, char, n * 4);
		decode_lossless(chunk[1..], width, height, true, argb)!;
		data = alloc::new_array(tmem, char, n);
		for (sz i = 0; i < n; i++) data[i] = argb[i * 4 + 1];
	}
	else
	{
		if (chunk.len - 1 < n) return CORRUPT_DATA~;
		data = chunk[1 : n];
	}
	for (sz y = 0; y < (sz)height; y++)
	{
		for (sz x = 0; x < (sz)width; x++)
		{
			sz i = y * (sz)width + x;
			rgba[i * 4 + 3] = alpha_predictor(x, y, (sz)width, filtering, rgba) + data[i];
		}
	}
}

// ---------------------------------------------------------------------------------------------
// Animation
// ---------------------------------------------------------------------------------------------

fn uint div_by_255(uint v) @private @inline => (((v + 0x80) >> 8) + v + 0x80) >> 8;

<* Blend the unmultiplied pixel `src` over `dst` (libwebp's `BlendPixelNonPremult`, image-webp's rounding). *>
fn void blend_pixel(char[] src, char[] dst) @private
{
	uint src_a = src[3];
	if (src_a == 255)
	{
		dst[:4] = src[:4];
		return;
	}
	if (src_a == 0) return;
	uint dst_factor_a = div_by_255((uint)dst[3] * (255 - src_a));
	uint blend_a = src_a + dst_factor_a;
	uint scale = (1u << 24) / blend_a + 1;
	for (sz c = 0; c < 3; c++)
	{
		uint blend = (uint)src[c] * src_a + (uint)dst[c] * (dst_factor_a & 0xFF);
		dst[c] = (char)((blend * scale) >> 24);
	}
	dst[3] = (char)blend_a;
}

<* Place a decoded RGBA frame on the canvas (Rust: `extended::composite_frame`). *>
fn void composite_frame(char[] canvas, uint canvas_width, uint canvas_height, bool clear,
	char[] frame, uint fx, uint fy, uint fw, uint fh, bool blend, uint[4] previous) @private
{
	bool full_size = fx == 0 && fy == 0 && fw == canvas_width && fh == canvas_height;
	if (full_size && !blend)
	{
		canvas[..] = frame[..];
		return;
	}
	if (clear)
	{
		if (full_size)
		{
			canvas[..] = 0;
		}
		else
		{
			// previous: x, y, width, height of the previous frame.
			for (sz y = 0; y < (sz)previous[3]; y++)
			{
				canvas[((y + (sz)previous[1]) * (sz)canvas_width + (sz)previous[0]) * 4 : (sz)previous[2] * 4] = 0;
			}
		}
	}
	for (sz y = 0; y < (sz)fh; y++)
	{
		char[] src = frame[y * (sz)fw * 4 : (sz)fw * 4];
		char[] dst = canvas[((y + (sz)fy) * (sz)canvas_width + (sz)fx) * 4 : (sz)fw * 4];
		if (blend)
		{
			for (sz x = 0; x < (sz)fw * 4; x += 4) blend_pixel(src[x : 4], dst[x : 4]);
		}
		else
		{
			dst[..] = src[..];
		}
	}
}

<* Decode the image data of an ANMF chunk (after its 16 byte header) to RGBA of `tmem`. *>
fn char[]? decode_frame_data(char[] data, uint fw, uint fh) @private
{
	sz at = 0;
	char[] id;
	char[] payload;
	if (!next_chunk(data, data.len, &at, &id, &payload)) return INVALID_WEBP~;
	if (is_fourcc(id, "VP8 ")) return decode_lossy(payload, fw, fh);
	if (is_fourcc(id, "VP8L"))
	{
		char[] rgba = alloc::new_array(tmem, char, (sz)fw * (sz)fh * 4);
		decode_lossless(payload, fw, fh, false, rgba)!;
		return rgba;
	}
	if (!is_fourcc(id, "ALPH")) return INVALID_WEBP~;
	char[] alpha = payload;
	if (!next_chunk(data, data.len, &at, &id, &payload) || !is_fourcc(id, "VP8 ")) return INVALID_WEBP~;
	char[] rgba = decode_lossy(payload, fw, fh)!;
	apply_alpha_chunk(alpha, fw, fh, rgba)!;
	return rgba;
}

fn void set_opaque(char[] rgba) @private
{
	for (sz i = 3; i < rgba.len; i += 4) rgba[i] = 255;
}

// ---------------------------------------------------------------------------------------------
// Container
// ---------------------------------------------------------------------------------------------

<*
 Decode all frames of a WebP, each composed onto the full canvas; a still image gives one frame
 with delay 0. The frames (and their pixels) are allocated with `allocator`; free them with
 `free_frames`.

 @param allocator : `Allocator of the frames.`
 @param bytes : `The whole WebP file.`
 @param size_out : `Receives the canvas width and height.`
 @param animated_out : `Receives whether the file is an animation.`
 @return? INVALID_WEBP, UNSUPPORTED_WEBP, CORRUPT_DATA
*>
fn WebPFrame[]? decode_frames(Allocator allocator, char[] bytes, sz[<2>]* size_out, bool* animated_out)
{
	if (!is_webp(bytes) || bytes.len < 20) return INVALID_WEBP~;
	sz end = bytes.len;
	sz riff_end = (sz)le32(bytes, 4) + 8;
	if (riff_end >= 20 && riff_end < end) end = riff_end;
	sz at = 12;
	char[] id;
	char[] payload;
	if (!next_chunk(bytes, end, &at, &id, &payload)) return INVALID_WEBP~;

	List{WebPFrame} frames;
	frames.init(allocator);
	defer catch
	{
		foreach (f : frames) alloc::free(allocator, f.rgba.ptr);
		frames.free();
	}
	uint width;
	uint height;
	bool animated = false;
	@pool()
	{
		char[] rgba;
		if (is_fourcc(id, "VP8 "))
		{
			if (payload.len < 10) return INVALID_WEBP~;
			width = le16(payload, 6) & 0x3FFF;
			height = le16(payload, 8) & 0x3FFF;
			if (width == 0 || height == 0) return INVALID_WEBP~;
			if ((ulong)width * height > MAX_PIXELS) return UNSUPPORTED_WEBP~;
			rgba = decode_lossy(payload, width, height)!;
		}
		else if (is_fourcc(id, "VP8L"))
		{
			if (payload.len < 5 || payload[0] != 0x2F) return INVALID_WEBP~;
			uint header = le32(payload, 1);
			if (header >> 29 != 0) return INVALID_WEBP~;
			width = (header & 0x3FFF) + 1;
			height = ((header >> 14) & 0x3FFF) + 1;
			if ((ulong)width * height > MAX_PIXELS) return UNSUPPORTED_WEBP~;
			rgba = alloc::new_array(tmem, char, (sz)width * (sz)height * 4);
			decode_lossless(payload, width, height, false, rgba)!;
			if (!((header >> 28) & 1)) set_opaque(rgba);
		}
		else if (is_fourcc(id, "VP8X"))
		{
			if (payload.len < 10) return INVALID_WEBP~;
			char flags = payload[0];
			bool has_alpha = (flags & 0x10) != 0;
			animated = (flags & 0x02) != 0;
			width = le24(payload, 4) + 1;
			height = le24(payload, 7) + 1;
			if ((ulong)width * height > MAX_PIXELS) return UNSUPPORTED_WEBP~;
			// The first chunk of each kind counts.
			char[] vp8;
			char[] vp8l;
			char[] alph;
			char[] anim;
			bool has_vp8;
			bool has_vp8l;
			bool has_alph;
			bool has_anim;
			bool has_exif;
			bool has_xmp;
			List{char[]} anmf;
			anmf.init(tmem);
			while (next_chunk(bytes, end, &at, &id, &payload))
			{
				if (is_fourcc(id, "VP8 ") && !has_vp8) { vp8 = payload; has_vp8 = true; }
				if (is_fourcc(id, "VP8L") && !has_vp8l) { vp8l = payload; has_vp8l = true; }
				if (is_fourcc(id, "ALPH") && !has_alph) { alph = payload; has_alph = true; }
				if (is_fourcc(id, "ANIM") && !has_anim) { anim = payload; has_anim = true; }
				if (is_fourcc(id, "EXIF")) has_exif = true;
				if (is_fourcc(id, "XMP ")) has_xmp = true;
				if (is_fourcc(id, "ANMF"))
				{
					if (payload.len < 24) return INVALID_WEBP~;
					anmf.push(payload);
				}
			}
			if ((animated && (!has_anim || anmf.len() == 0)) || ((flags & 0x08) && !has_exif)
				|| ((flags & 0x04) && !has_xmp) || (!animated && has_vp8 == has_vp8l))
			{
				return INVALID_WEBP~;
			}
			if (animated)
			{
				if (anim.len != 6) return INVALID_WEBP~;
				char[] canvas = alloc::new_array(tmem, char, (sz)width * (sz)height * 4);
				bool dispose_previous = true;
				uint[4] previous;  // x, y, width, height of the previous frame
				foreach (frame : anmf)
				{
					uint fx = le24(frame, 0) * 2;
					uint fy = le24(frame, 3) * 2;
					uint fw = le24(frame, 6) + 1;
					uint fh = le24(frame, 9) + 1;
					if (fw > 16384 || fh > 16384) return UNSUPPORTED_WEBP~;
					if (fx + fw > width || fy + fh > height) return INVALID_WEBP~;
					uint duration = le24(frame, 12);
					char frame_flags = frame[15];
					@pool()
					{
						char[] pixels = decode_frame_data(frame[16..], fw, fh)!;
						composite_frame(canvas, width, height, dispose_previous, pixels, fx, fy, fw, fh,
							(frame_flags & 2) == 0, previous);
					};
					previous = { fx, fy, fw, fh };
					dispose_previous = (frame_flags & 1) != 0;
					char[] out = (char[])((String)canvas).copy(allocator);
					if (!has_alpha) set_opaque(out);
					frames.push({ out, duration });
				}
			}
			else if (has_vp8l)
			{
				rgba = alloc::new_array(tmem, char, (sz)width * (sz)height * 4);
				decode_lossless(vp8l, width, height, false, rgba)!;
				if (!has_alpha) set_opaque(rgba);
			}
			else
			{
				rgba = decode_lossy(vp8, width, height)!;
				if (has_alpha)
				{
					if (!has_alph) return INVALID_WEBP~;
					apply_alpha_chunk(alph, width, height, rgba)!;
				}
			}
		}
		else
		{
			return INVALID_WEBP~;
		}
		if (!animated) frames.push({ (char[])((String)rgba).copy(allocator), 0 });
	};
	*size_out = { (sz)width, (sz)height };
	*animated_out = animated;
	return frames.array_view();
}

<* Free frames returned by `decode_frames`. *>
fn void free_frames(Allocator allocator, WebPFrame[] frames)
{
	foreach (f : frames) alloc::free(allocator, f.rgba.ptr);
	alloc::free(allocator, frames.ptr);
}

<*
 Decode frame `frame_index` (composed) of a WebP to egui's premultiplied `ColorImage`.
 An index past the last frame wraps around, as in Rust's `AnimatedImage::get_image`.

 @param allocator : `Allocator of the returned pixels.`
 @param bytes : `The whole WebP file.`
 @return? INVALID_WEBP, UNSUPPORTED_WEBP, CORRUPT_DATA
*>
fn epaint::ColorImage? decode(Allocator allocator, char[] bytes, sz frame_index = 0)
{
	sz[<2>] size;
	bool animated;
	WebPFrame[] frames = decode_frames(mem, bytes, &size, &animated)!;
	defer free_frames(mem, frames);
	return color_image::from_rgba_unmultiplied(allocator, size, frames[frame_index % frames.len].rgba)!!;
}
