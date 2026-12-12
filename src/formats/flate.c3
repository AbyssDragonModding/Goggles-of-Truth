// goggles::formats::flate: zlib/deflate compression and decompression, bit-exact to Zig 0.17.1's std.compress.flate.
//
// Why a port and not C3's std::compression::deflate: the settings string (settings.c3 to_string) is the zlib stream of
// the settings JSON, and it goes into every seed's random stream and spoiler log. The Zig build made it with
// `std.compress.flate.Compress` at level `.best`, so the compressor here is a line-by-line port of
// lib/std/compress/flate/Compress.zig (the chained-hash LZ77 matcher with lazy matching, the token buffer, and the
// block writer that picks stored, fixed or dynamic Huffman blocks with zlib-style tree building), so it writes the
// same bytes for every input and level. The wallpaper's PNG (ui/wallpaper.zig, level `.default`) can use it too.
//
// The decompressor follows Zig's `std.compress.flate.Decompress` where it decides what is accepted: the zlib header
// must have CM = 8 and CINFO <= 7 (FCHECK and FDICT are not checked), the 4-byte Adler-32 footer must be present but is
// not compared, bytes after the stream are ignored, and a distance reaching before the start is an error.
//
// Only what the program uses is ported: the `zlib` and `raw` containers with `write_all` + `finish` (Zig's `flush`
// and the gzip container are not used by any Zig module of the randomizer).
module goggles::formats::flate;
import std::collections::list;
import std::hash::adler32;

<* The data is not a valid zlib/deflate stream (Zig: the Decompress errors, BadZlibHeader, EndOfStream, ...). *>
excuse INVALID_STREAM;

<* The compressor's history: the window a match may reach back into (Zig: flate.history_len). *>
const usz HISTORY_LEN = 32768;
<* The buffer the compressor keeps: history plus as much again of new input (Zig: flate.max_window_len). *>
const usz MAX_WINDOW_LEN = HISTORY_LEN * 2;

const usz MIN_MATCH_LENGTH @private = 3;
const usz MAX_MATCH_LENGTH @private = 258;

<* Stream framing (Zig: flate.Container; gzip is not ported). *>
enum Container : char
{
	RAW,
	ZLIB,
}

<*
 Trades speed for size (Zig: Compress.Options; the levels are zlib's).
*>
struct Options
{
	<* Fewer lookups once a match of at least this length is found. *>
	ushort good;
	<* Stop once a match of at least this length is found. *>
	ushort nice;
	<* No lazy (next-byte) match search once a match of at least this length is found. *>
	ushort lazy;
	<* How many earlier positions with the same hash are checked. *>
	ushort chain;
}

const Options LEVEL_1 = { .good = 4, .nice = 8, .lazy = 0, .chain = 4 };
const Options LEVEL_2 = { .good = 4, .nice = 16, .lazy = 0, .chain = 8 };
const Options LEVEL_3 = { .good = 4, .nice = 32, .lazy = 0, .chain = 32 };
const Options LEVEL_4 = { .good = 4, .nice = 16, .lazy = 4, .chain = 16 };
const Options LEVEL_5 = { .good = 8, .nice = 32, .lazy = 16, .chain = 32 };
const Options LEVEL_6 = { .good = 8, .nice = 128, .lazy = 16, .chain = 128 };
const Options LEVEL_7 = { .good = 8, .nice = 128, .lazy = 32, .chain = 256 };
const Options LEVEL_8 = { .good = 32, .nice = 258, .lazy = 128, .chain = 1024 };
const Options LEVEL_9 = { .good = 32, .nice = 258, .lazy = 258, .chain = 4096 };
const Options FASTEST = LEVEL_1;
const Options DEFAULT = LEVEL_6;
const Options BEST = LEVEL_9;

// ------------------------------------------------------------------------------------------- one-call helpers

<*
 `data` compressed into a `container` stream with `options`, allocated with `allocator`: the bytes Zig writes with
 `Compress.init(writer, window, container, options)`, `writer.writeAll(data)`, `finish()`.
*>
fn char[] compress(Allocator allocator, char[] data, Container container, Options options)
{
	Compressor* compressor = alloc::new(allocator, Compressor);
	defer alloc::free(allocator, compressor);
	compressor.init(allocator, container, options);
	defer compressor.free();
	compressor.write_all(data);
	compressor.finish();
	return compressor.output.to_array(allocator);
}

<*
 `data` compressed as zlib at level `.best` (what the settings string uses).
*>
fn char[] zlib_compress_best(Allocator allocator, char[] data) => compress(allocator, data, ZLIB, BEST);

// ============================================================================================== the compressor

// Number of tokens gathered before they are written as a block (Zig: block_tokens). One is kept for end-of-block.
const usz BLOCK_TOKENS @private = 1 << 15;
const uint LOOKUP_HASH_BITS @private = 15;
const usz SEQ_BYTES @private = 3;
// What a rebase (a full buffer) leaves unmatched at the end, so a match can still grow there (Zig:
// rebase_reserved_capacity = (max_length + 1) + seq_bytes).
const usz REBASE_RESERVED_CAPACITY @private = (MAX_MATCH_LENGTH + 1) + SEQ_BYTES;

// A 15-bit chain value with a null flag in bit 15 (Zig: PackedOptionalU15).
const ushort NULL_BIT @private = 0x8000;
const ushort VALUE_MASK @private = 0x7FFF;

// The deflate block kinds (Zig: BlockHeader.kind).
const uint BLOCK_STORED @private = 0;
const uint BLOCK_FIXED @private = 1;
const uint BLOCK_DYNAMIC @private = 2;

<* The order code-length code lengths are written in (RFC 1951; Zig: token.codegen_order). *>
const char[19] CODEGEN_ORDER @private = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 };

<*
 The bit writer (Zig: Compress.BitWriter): bits go out least significant first; whole bytes are appended at once and
 up to 7 stay buffered.
*>
struct BitWriter @private
{
	List{char}* output;
	ulong buffered;
	uint buffered_count;
}

fn void BitWriter.write(&self, ulong bits, uint count)
{
	ulong combined = (bits << self.buffered_count) | self.buffered;
	uint combined_count = self.buffered_count + count;
	for (uint byte_index = 0; byte_index < combined_count / 8; byte_index++)
	{
		self.output.push((char)(combined >> (8 * byte_index)));
	}
	self.buffered_count = combined_count % 8;
	self.buffered = (combined >> (combined_count - self.buffered_count)) & 0x7F;
}

<* Pads the buffered bits with zeros up to a byte boundary. *>
fn void BitWriter.byte_align(&self)
{
	if (self.buffered_count != 0) self.output.push((char)self.buffered);
	self.buffered = 0;
	self.buffered_count = 0;
}

<* Writes the code-length code: its lengths in codegen order, then each code length with its extra bits. *>
fn void BitWriter.write_code_lengths(&self, uint hclen, char[] clen_values, char[] clen_extra, ushort[19]* clen_codes,
	char[19]* clen_bits)
{
	// The first four entries are always present; written separately because all of them at once is too many bits.
	self.write((ulong)(*clen_bits)[CODEGEN_ORDER[0]] | ((ulong)(*clen_bits)[CODEGEN_ORDER[1]] << 3)
		| ((ulong)(*clen_bits)[CODEGEN_ORDER[2]] << 6) | ((ulong)(*clen_bits)[CODEGEN_ORDER[3]] << 9), 12);

	ulong table_bits = 0;
	uint index = hclen;
	while (index != 0)
	{
		index--;
		table_bits <<= 3;
		table_bits |= (*clen_bits)[CODEGEN_ORDER[4 + index]];
	}
	self.write(table_bits, hclen * 3);

	foreach (usz k, value : clen_values)
	{
		uint extra_bit_count;
		switch (value)
		{
			case 16: extra_bit_count = 2;
			case 17: extra_bit_count = 3;
			case 18: extra_bit_count = 7;
			default: extra_bit_count = 0;
		}
		self.write((ulong)(*clen_codes)[value] | ((ulong)clen_extra[k] << (*clen_bits)[value]),
			(*clen_bits)[value] + extra_bit_count);
	}
}

<*
 The tokens waiting to be written as one block (Zig: Compress.buffered_tokens). `list` holds entries: a 2-byte
 little-endian header (bit 0: 0 = literal bytes, 1 = match; bits 1..15: the byte count or the match distance - 1),
 followed by the bytes or by the match length - 3.
*>
struct TokenBuffer @private
{
	char[BLOCK_TOKENS * 3] list;
	uint pos;
	uint count;
	ushort[286] lit_freqs;
	ushort[30] dist_freqs;
}

fn void TokenBuffer.clear(&self)
{
	self.pos = 0;
	self.count = 0;
	self.lit_freqs = {};
	self.dist_freqs = {};
}

<*
 A zlib/raw deflate compressor, byte for byte the same as Zig 0.17.1's `std.compress.flate.Compress`.
 Large (about 330 KB): allocate it with `alloc::new`, then `init`, `write_all` as often as needed, `finish`, and
 `free`. The compressed bytes are in `output`.
*>
struct Compressor
{
	<* The compressed stream so far. *>
	List{char} output;
	// The input window (Zig: the writer's buffer): history first, then input not yet tokenized.
	char[MAX_WINDOW_LEN] window;
	usz window_end;
	usz history_len;
	BitWriter bits;
	TokenBuffer tokens;
	// Indexes are hashes of 3-byte sequences; values are positions in `chain` (Zig: lookup.head).
	ushort[1 << LOOKUP_HASH_BITS] head;
	// Values are the distances back to the previous position with the same hash (Zig: lookup.chain).
	ushort[32768] chain;
	// The chain index of the newest history byte (a u15 in Zig: wraps at 32768).
	ushort chain_pos;
	Container container;
	Adler32 checksum;
	Options options;
}

<*
 Starts a stream: writes the container header.
 @require options.chain != 0 && options.good >= 3 && options.nice >= 3 && options.good <= 258 && options.nice <= 258
 @require options.lazy <= options.nice
*>
fn void Compressor.init(&self, Allocator allocator, Container container, Options options)
{
	self.output.init(allocator, 256);
	self.window_end = 0;
	self.history_len = 0;
	self.bits = { .output = &self.output };
	self.tokens.clear();
	// Every head starts as the null bit with the value all ones (Zig: .{ .value = maxInt(u15), .is_null = true }).
	foreach (&entry : self.head) *entry = 0xFFFF;
	self.chain_pos = VALUE_MASK;
	self.container = container;
	self.checksum.init();
	self.options = options;
	// CINFO = 7, CM = 8, FLEVEL = 2 (default), FDICT = 0, FCHECK = 28: the header Zig writes for every level.
	if (container == ZLIB) self.output.push_all({ 0x78, 0b10_0_11100 });
}

<* Frees the output list (call after taking `output`'s bytes). *>
fn void Compressor.free(&self)
{
	self.output.free();
}

<*
 Adds `data` to the stream (Zig: `writer.writeAll`). Input stays in the window until the window is full; then the
 window is tokenized up to its last few bytes, as Zig's `drain` does.
*>
fn void Compressor.write_all(&self, char[] data)
{
	usz index = 0;
	while (index < data.len)
	{
		char[] rest = data[index..];
		if (self.window_end + rest.len <= MAX_WINDOW_LEN)
		{
			self.window[self.window_end:rest.len] = rest[..];
			self.window_end += rest.len;
			index += rest.len;
			continue;
		}
		// Zig's drain: fill the window, then tokenize it (keeping the history and the reserved tail).
		usz fitting = MAX_WINDOW_LEN - self.window_end;
		if (fitting > 0) self.window[self.window_end:fitting] = rest[:fitting];
		self.window_end = MAX_WINDOW_LEN;
		self.rebase(0, false, false);
		index += fitting;
	}
}

<* Ends the stream: tokenizes the rest, writes the final block, pads to a byte and writes the footer. *>
fn void Compressor.finish(&self)
{
	self.rebase(0, true, true);
	self.bits.byte_align();
	if (self.container == ZLIB)
	{
		// ZLIB's footer is the big-endian Adler-32 of the uncompressed data.
		uint adler = self.checksum.final();
		self.output.push_all({ (char)(adler >> 24), (char)(adler >> 16), (char)(adler >> 8), (char)adler });
	}
}

fn uint hash_sequence(uint sequence) @private
{
	return (sequence * 0x9E3779B1) >> (32 - LOOKUP_HASH_BITS);
}

<*
 Tokenizes the window (Zig: rebaseInner, without the `flush` path's `history_end_unhashed` resume, which only `flush`
 sets). Not finishing, it stops REBASE_RESERVED_CAPACITY bytes before the end; finishing, it writes the final block.
*>
fn void Compressor.rebase(&self, usz preserve, bool is_flush, bool is_finish)
{
	char[] buffered = self.window[:self.window_end];
	usz start = self.history_len;
	usz hashable_len = buffered.len > SEQ_BYTES - 1 ? buffered.len - (SEQ_BYTES - 1) : 0;
	usz matching_end;
	if (!is_flush)
	{
		usz preserved_beyond_history = preserve > HISTORY_LEN ? preserve - HISTORY_LEN : 0;
		matching_end = buffered.len - REBASE_RESERVED_CAPACITY - preserved_beyond_history;
	}
	else
	{
		matching_end = hashable_len;
	}

	usz i = start;
	usz last_unmatched = i;
	// The last 3 bytes read, big-endian (Zig: a u24 `seq`).
	uint sequence = 0;
	if (i < hashable_len) sequence = ((uint)buffered[i] << 8) | buffered[i + 1];

	while (i < matching_end)
	{
		usz match_start = i;
		sequence = ((sequence << 8) | buffered[i + (SEQ_BYTES - 1)]) & 0xFFFFFF;
		Match found = self.match_and_add_hash(i, hash_sequence(sequence), (ushort)(MIN_MATCH_LENGTH - 1),
			self.options.chain, self.options.good);
		i++;
		if (found.len < MIN_MATCH_LENGTH) continue;

		usz match_unadded = (usz)found.len - 1;
		do LAZY:
		{
			if (found.len >= self.options.lazy) break LAZY;
			// Only at the end of the stream.
			if (found.len >= self.window_end - i) break LAZY;

			ushort chain_limit = self.options.chain;
			ushort good = self.options.good;
			if (found.len >= good)
			{
				chain_limit >>= 2;
				good = 255; // reduce only once
			}

			sequence = ((sequence << 8) | buffered[i + (SEQ_BYTES - 1)]) & 0xFFFFFF;
			Match lazy = self.match_and_add_hash(i, hash_sequence(sequence), found.len, chain_limit, good);
			match_unadded--;
			i++;

			if (lazy.len > found.len)
			{
				match_start++;
				found = lazy;
				match_unadded = (usz)found.len - 1;
			}
		};

		self.output_bytes(buffered[last_unmatched:match_start - last_unmatched]);
		self.output_match(found.dist, (char)(found.len - 3));
		last_unmatched = match_start + found.len;

		// Hash the rest of the match's bytes (Zig's while/else: running out of hashable bytes ends the matching).
		bool ran_out = true;
		while (i < hashable_len)
		{
			sequence = ((sequence << 8) | buffered[i + (SEQ_BYTES - 1)]) & 0xFFFFFF;
			self.add_hash(i, hash_sequence(sequence));
			i++;
			match_unadded--;
			if (match_unadded == 0)
			{
				ran_out = false;
				break;
			}
		}
		if (ran_out) break;
	}

	if (is_flush)
	{
		self.output_bytes(buffered[last_unmatched..]);
		self.checksum.update(buffered[start..]);
		if (is_finish)
		{
			self.write_block(true);
			return;
		}
		// `flush` without `finish` is not ported (see the module comment).
		unreachable("flate: flush without finish is not ported");
	}
	self.output_bytes(buffered[last_unmatched:i - last_unmatched]);
	self.checksum.update(buffered[start:i - start]);

	self.history_len = i < HISTORY_LEN ? i : HISTORY_LEN;
	usz preserved_start = i - self.history_len;
	usz preserved_len = buffered.len - preserved_start;
	mem::move(&self.window[0], &self.window[preserved_start], (sz)preserved_len);
	self.window_end = preserved_len;
}

fn void Compressor.add_hash(&self, usz i, uint hash)
{
	self.chain_pos = (self.chain_pos + 1) & VALUE_MASK;

	if (i >= HISTORY_LEN)
	{
		// The byte leaving the window: its head becomes null if it still points at the slot being reused.
		usz replaced_i = i - HISTORY_LEN;
		uint replaced_sequence = ((uint)self.window[replaced_i] << 16) | ((uint)self.window[replaced_i + 1] << 8)
			| self.window[replaced_i + 2];
		uint replaced_hash = hash_sequence(replaced_sequence);
		if (self.head[replaced_hash] == self.chain_pos) self.head[replaced_hash] |= NULL_BIT;
	}

	ushort previous = self.head[hash];
	self.chain[self.chain_pos] = ((self.chain_pos - (previous & VALUE_MASK)) & VALUE_MASK) | (previous & NULL_BIT);
	self.head[hash] = self.chain_pos;
}

struct Match @private
{
	// The distance - 1.
	ushort dist;
	ushort len;
}

<*
 The length of the common start of `previous` and `bytes`, at most MAX_MATCH_LENGTH (Zig: betterMatchLen, which
 returns that length when it is longer than `old` and any value up to `old` otherwise; callers only compare it
 against `old`, so the exact length is returned here).
*>
fn ushort better_match_len(ushort old, char[] previous, char[] bytes) @private
{
	usz limit = bytes.len < MAX_MATCH_LENGTH ? bytes.len : MAX_MATCH_LENGTH;
	usz length = 0;
	while (length < limit && previous[length] == bytes[length]) length++;
	return (ushort)length;
}

fn Match Compressor.match_and_add_hash(&self, usz i, uint hash, ushort greater_than, ushort max_chain,
	ushort good_length)
{
	char[] buffered = self.window[:self.window_end];
	ushort chain_limit = max_chain;
	ushort best_dist = 0;
	ushort best_len = greater_than;
	usz remaining = buffered.len - i;
	ushort nice = (usz)self.options.nice < remaining ? self.options.nice : (ushort)remaining;
	ushort good = good_length;

	if ((self.head[hash] & NULL_BIT) == 0)
	{
		ushort dist = (self.chain_pos - (self.head[hash] & VALUE_MASK)) & VALUE_MASK;
		while (true)
		{
			chain_limit--;
			ushort match_len = better_match_len(best_len, buffered[i - 1 - dist..], buffered[i..]);
			if (match_len > best_len)
			{
				best_dist = dist;
				best_len = match_len;
				if (best_len >= nice) break;
				if (best_len >= good)
				{
					chain_limit >>= 2;
					good = 255; // reduce only once
				}
			}

			if (chain_limit == 0) break;
			ushort next_chain_index = (self.chain_pos - dist) & VALUE_MASK;
			ushort link = self.chain[next_chain_index];
			dist += link; // wrapping: the null bit (0x8000) ends the walk below
			if (((dist | link) & (ushort)HISTORY_LEN) != 0) break;
		}
	}

	self.add_hash(i, hash);
	return { .dist = best_dist, .len = best_len };
}

fn void Compressor.output_match(&self, ushort dist, char len)
{
	// Must come first: a full block is written only when more is coming, so the last one can be marked final.
	if (self.tokens.count == BLOCK_TOKENS) self.write_block(false);
	ushort header = (ushort)(1 | (dist << 1));
	self.tokens.list[self.tokens.pos] = (char)header;
	self.tokens.list[self.tokens.pos + 1] = (char)(header >> 8);
	self.tokens.list[self.tokens.pos + 2] = len;
	self.tokens.pos += 3;
	self.tokens.count++;

	self.tokens.lit_freqs[257 + len_code_of(len)]++;
	self.tokens.dist_freqs[dist_code_of(dist)]++;
}

fn void Compressor.output_bytes(&self, char[] bytes)
{
	char[] remaining = bytes;
	while (remaining.len != 0)
	{
		if (self.tokens.count == BLOCK_TOKENS) self.write_block(false);

		usz n = remaining.len;
		usz room = BLOCK_TOKENS - self.tokens.count;
		if (room < n) n = room;
		if (n > 0x7FFF) n = 0x7FFF;
		ushort header = (ushort)(n << 1);
		self.tokens.list[self.tokens.pos] = (char)header;
		self.tokens.list[self.tokens.pos + 1] = (char)(header >> 8);
		self.tokens.list[self.tokens.pos + 2:n] = remaining[:n];
		self.tokens.pos += (uint)(2 + n);
		self.tokens.count += (uint)n;

		foreach (b : remaining[:n]) self.tokens.lit_freqs[b]++;
		remaining = remaining[n..];
	}
}

// ------------------------------------------------------------------------------------- length and distance codes

<*
 The length code (0..28) of a match length - 3 (Zig: token.LenCode, a 2-bit high part and a 3-bit log).
*>
fn uint len_code_of(char value) @private
{
	if (value == 255) return 28;
	uint bit_count = 8 - (uint)value.clz();
	if (bit_count <= 3) return value;
	uint high = (uint)value >> (bit_count - 3);
	return (high & 3) | ((bit_count - 2) << 2);
}

fn uint len_code_base(uint code) @private
{
	if (code == 28) return 255;
	uint high_log2 = code >> 2;
	if (high_log2 <= 1) return code;
	return ((uint)4 | (code & 3)) << (high_log2 - 1);
}

fn uint len_code_extra_bits(uint code) @private
{
	if (code == 28) return 0;
	uint high_log2 = code >> 2;
	return high_log2 > 0 ? high_log2 - 1 : 0;
}

<*
 The distance code (0..29) of a distance - 1 (Zig: token.DistCode, a 1-bit high part and a 4-bit log).
*>
fn uint dist_code_of(ushort value) @private
{
	uint bit_count = 16 - (uint)value.clz();
	if (bit_count <= 2) return value;
	uint high = (uint)value >> (bit_count - 2);
	return (high & 1) | ((bit_count - 1) << 1);
}

fn uint dist_code_base(uint code) @private
{
	uint high_log2 = code >> 1;
	if (high_log2 <= 1) return code;
	return ((uint)2 | (code & 1)) << (high_log2 - 1);
}

fn uint dist_code_extra_bits(uint code) @private
{
	uint high_log2 = code >> 1;
	return high_log2 > 0 ? high_log2 - 1 : 0;
}

fn ushort reverse_bits(ushort value, uint width) @private
{
	ushort reversed = 0;
	for (uint bit = 0; bit < width; bit++)
	{
		if (value & (1 << bit)) reversed |= (ushort)(1 << (width - 1 - bit));
	}
	return reversed;
}

<* The fixed Huffman literal/length codes (bit-reversed, as written) and their lengths (Zig: token.fixed_lit_*). *>
fn void fixed_literal_codes(ushort[286]* codes, char[286]* bit_lengths) @private
{
	for (uint i = 0; i <= 143; i++)
	{
		(*codes)[i] = reverse_bits((ushort)(0b00110000 + i), 8);
		(*bit_lengths)[i] = 8;
	}
	for (uint i = 144; i <= 255; i++)
	{
		(*codes)[i] = reverse_bits((ushort)(0b110010000 + (i - 144)), 9);
		(*bit_lengths)[i] = 9;
	}
	for (uint i = 256; i <= 279; i++)
	{
		(*codes)[i] = reverse_bits((ushort)(i - 256), 7);
		(*bit_lengths)[i] = 7;
	}
	for (uint i = 280; i <= 285; i++)
	{
		(*codes)[i] = reverse_bits((ushort)(0b11000000 + (i - 280)), 8);
		(*bit_lengths)[i] = 8;
	}
}

// ------------------------------------------------------------------------------------------------ block writing

<* The highest code-length-code index (past the first 4) that is used (Zig: clenHlen). *>
fn uint clen_hlen(ushort[19]* freqs) @private
{
	uint highest = 0;
	for (uint len = 1; len <= 15; len++)
	{
		if ((*freqs)[CODEGEN_ORDER[3 + len]] != 0) highest = len;
	}
	return highest;
}

<*
 The run-length coding of the code lengths (Zig: buildClen): fills `out_values`/`out_extra`, counts `out_freqs`.
 Returns the entry count; `extra_bit_total` gets the extra bits' total size.
*>
fn usz build_clen(char[] dyn_bits, char[] out_values, char[] out_extra, ushort[19]* out_freqs, uint* extra_bit_total)
	@private
{
	usz len = 0;
	uint extra_bitsize = 0;
	usz at = 0;
	char previous = 0;
	while (true)
	{
		char b = dyn_bits[at];
		usz remaining = dyn_bits.len - at;
		usz n_max = b != 0 ? (b != previous ? 1 : 6) : 138;
		if (n_max > remaining) n_max = remaining;
		previous = b;

		usz n = 0;
		while (true)
		{
			at++;
			n++;
			if (n == n_max || dyn_bits[at] != b) break;
		}
		char code;
		char extra;
		uint extra_size;
		switch
		{
			case n <= 2:
				code = b;
				extra = 0;
				extra_size = 0;
			case n <= 10:
				code = b == 0 ? 17 : 16;
				extra = (char)(n - 3);
				extra_size = b == 0 ? 3 : 2;
			default:
				code = 18;
				extra = (char)(n - 11);
				extra_size = 7;
		}
		while (true)
		{
			out_values[len] = code;
			out_extra[len] = extra;
			(*out_freqs)[code]++;
			extra_bitsize += extra_size;
			len++;
			if (n != 2) break;
			// A run of two is the code written twice.
			n = 1;
		}
		if (at == dyn_bits.len) break;
	}
	*extra_bit_total = extra_bitsize;
	return len;
}

fn void Compressor.write_block(&self, bool eos)
{
	TokenBuffer* toks = &self.tokens;
	toks.lit_freqs[256] = 1;

	ushort[286 + 30] dyn_codes;
	char[286 + 30] dyn_bits;

	ushort dyn_last_lit;
	uint dyn_lit_codes_bitsize = huffman_build(&toks.lit_freqs, dyn_codes[0:286], dyn_bits[0:286], 15, true,
		&dyn_last_lit);
	usz dyn_lit_len = dyn_last_lit + 1 > 257 ? (usz)dyn_last_lit + 1 : 257;

	ushort dyn_last_dist;
	uint dyn_dist_codes_bitsize = huffman_build(&toks.dist_freqs, dyn_codes[dyn_lit_len:30], dyn_bits[dyn_lit_len:30],
		15, true, &dyn_last_dist);
	usz dyn_dist_len = (usz)dyn_last_dist + 1;

	char[288 + 30] clen_values;
	char[288 + 30] clen_extra;
	ushort[19] clen_freqs;
	uint clen_extra_bitsize;
	usz clen_len = build_clen(dyn_bits[:dyn_lit_len + dyn_dist_len], &clen_values, &clen_extra, &clen_freqs,
		&clen_extra_bitsize);

	ushort[19] clen_codes;
	char[19] clen_bits;
	ushort unused_last;
	uint clen_codes_bitsize = huffman_build(&clen_freqs, &clen_codes, &clen_bits, 7, false, &unused_last);
	uint hclen = clen_hlen(&clen_freqs);

	uint dynamic_bitsize = 14 + (4 + hclen) * 3 + clen_codes_bitsize + clen_extra_bitsize
		+ dyn_lit_codes_bitsize + dyn_dist_codes_bitsize;
	uint fixed_bitsize;
	{
		uint freq8;
		uint freq9;
		uint freq12; // 7 + 5: a match's length code always comes with a 5-bit distance code
		uint freq13; // 8 + 5
		for (usz k = 0; k < 144; k++) freq8 += toks.lit_freqs[k];
		for (usz k = 144; k < 256; k++) freq9 += toks.lit_freqs[k];
		for (usz k = 257; k < 280; k++) freq12 += toks.lit_freqs[k];
		for (usz k = 280; k < 286; k++) freq13 += toks.lit_freqs[k];
		fixed_bitsize = 1 * 7 + freq8 * 8 + freq9 * 9 + freq12 * 12 + freq13 * 13;
	}

	// No matches: a stored block when that is no bigger than the Huffman-coded one.
	bool has_match = false;
	foreach (n : toks.dist_freqs) if (n != 0) has_match = true;
	if (!has_match)
	{
		uint stored_align_bits = (uint)(-(int)((self.bits.buffered_count + 3) & 7)) & 7;
		uint stored_bitsize = stored_align_bits + 32 + toks.count * 8;
		uint huffman_bitsize = dynamic_bitsize < fixed_bitsize ? dynamic_bitsize : fixed_bitsize;
		if (huffman_bitsize >= stored_bitsize)
		{
			self.bits.write((ulong)(eos ? 1 : 0) | (BLOCK_STORED << 1), 3);
			self.bits.byte_align();
			ushort length = (ushort)toks.count;
			self.output.push_all({ (char)length, (char)(length >> 8), (char)~length, (char)(~length >> 8) });
			usz at = 0;
			while (at != toks.pos)
			{
				usz byte_count = ((usz)toks.list[at] | ((usz)toks.list[at + 1] << 8)) >> 1;
				at += 2;
				self.output.push_all(toks.list[at:byte_count]);
				at += byte_count;
			}
			toks.clear();
			return;
		}
	}

	ushort[] lit_codes;
	char[] lit_bits;
	ushort[] dist_codes;
	char[] dist_bits;
	ushort[286] fixed_lit_codes;
	char[286] fixed_lit_bits;
	ushort[30] fixed_dist_codes;
	char[30] fixed_dist_bits;
	if (dynamic_bitsize < fixed_bitsize)
	{
		ulong header = (ulong)(eos ? 1 : 0) | (BLOCK_DYNAMIC << 1) | ((ulong)(dyn_lit_len - 257) << 3)
			| ((ulong)(dyn_dist_len - 1) << 8) | ((ulong)hclen << 13);
		self.bits.write(header, 17);
		self.bits.write_code_lengths(hclen, clen_values[:clen_len], clen_extra[:clen_len], &clen_codes, &clen_bits);
		lit_codes = dyn_codes[:dyn_lit_len];
		lit_bits = dyn_bits[:dyn_lit_len];
		dist_codes = dyn_codes[dyn_lit_len:dyn_dist_len];
		dist_bits = dyn_bits[dyn_lit_len:dyn_dist_len];
	}
	else
	{
		self.bits.write((ulong)(eos ? 1 : 0) | (BLOCK_FIXED << 1), 3);
		fixed_literal_codes(&fixed_lit_codes, &fixed_lit_bits);
		for (uint k = 0; k < 30; k++)
		{
			fixed_dist_codes[k] = reverse_bits((ushort)k, 5);
			fixed_dist_bits[k] = 5;
		}
		lit_codes = &fixed_lit_codes;
		lit_bits = &fixed_lit_bits;
		dist_codes = &fixed_dist_codes;
		dist_bits = &fixed_dist_bits;
	}

	usz at = 0;
	while (at != toks.pos)
	{
		uint header = (uint)toks.list[at] | ((uint)toks.list[at + 1] << 8);
		at += 2;
		if ((header & 1) == 0)
		{
			usz byte_count = (usz)(header >> 1);
			foreach (b : toks.list[at:byte_count]) self.bits.write(lit_codes[b], lit_bits[b]);
			at += byte_count;
		}
		else
		{
			uint dist = header >> 1;
			uint len = toks.list[at];
			at++;
			uint dist_code = dist_code_of((ushort)dist);
			uint len_code = len_code_of((char)len);
			uint lit_value = 257 + len_code;

			ulong out = lit_codes[lit_value];
			uint out_bits = lit_bits[lit_value];
			out |= (ulong)(len - len_code_base(len_code)) << out_bits;
			out_bits += len_code_extra_bits(len_code);

			out |= (ulong)dist_codes[dist_code] << out_bits;
			out_bits += dist_bits[dist_code];
			out |= (ulong)(dist - dist_code_base(dist_code)) << out_bits;
			out_bits += dist_code_extra_bits(dist_code);

			self.bits.write(out, out_bits);
		}
	}
	self.bits.write(lit_codes[256], lit_bits[256]);

	toks.clear();
}

// ---------------------------------------------------------------------------------------- Huffman tree building

// Zig: huffman.max_leafs / max_nodes. Indexes below MAX_LEAFS are leaves, the rest internal nodes.
const usz MAX_LEAFS @private = 286;
const usz MAX_NODES @private = MAX_LEAFS * 2;

// A node's sort key (Zig: huffman.Node, packed { depth: u16, freq: u16 }): frequency first, then depth.
macro uint node_key(ushort[MAX_NODES]* freq, ushort[MAX_NODES]* depth, ushort index) @private
	=> ((uint)(*freq)[index] << 16) | (*depth)[index];

fn void heap_sift_down(ushort[MAX_NODES]* freq, ushort[MAX_NODES]* depth, ushort[] heap, usz start) @private
{
	usz i = start;
	while (true)
	{
		usz min = i;
		usz l = i * 2 + 1;
		usz r = l + 1;
		if (l < heap.len && node_key(freq, depth, heap[l]) < node_key(freq, depth, heap[min])) min = l;
		if (r < heap.len && node_key(freq, depth, heap[r]) < node_key(freq, depth, heap[min])) min = r;
		if (i == min) break;
		ushort swap = heap[i];
		heap[i] = heap[min];
		heap[min] = swap;
		i = min;
	}
}

<*
 Builds length-limited Huffman codes for `freqs` (Zig: huffman.build, zlib's method). `out_bits` must be zero.
 Returns the total bits to code `freqs`; `last_nonzero` gets the index of the last symbol with a code.
*>
fn uint huffman_build(ushort[] freqs, ushort[] out_codes, char[] out_bits, uint max_bits, bool incomplete_allowed,
	ushort* last_nonzero) @private
{
	ushort[MAX_NODES] tree_freq;
	ushort[MAX_NODES] tree_depth;
	ushort[MAX_NODES] tree_parent;
	usz nodes_end = MAX_LEAFS;
	// Dual-purpose: the start is a min heap of level-zero nodes; the end the merged nodes, greatest first.
	ushort[MAX_NODES] node_buf;
	usz heap_end = 0;
	usz sorted_start = MAX_NODES;

	foreach (usz n, freq : freqs)
	{
		tree_freq[n] = freq;
		tree_depth[n] = 0;
		node_buf[heap_end] = (ushort)n;
		if (freq != 0) heap_end++;
	}

	// At least one code,
	node_buf[heap_end] = 0;
	if (heap_end == 0) heap_end++;
	// and at least two when an incomplete code must be avoided.
	if (heap_end == 1 && incomplete_allowed)
	{
		// Codes need at least one bit: a special case.
		out_bits[node_buf[0]] = 1;
		out_codes[node_buf[0]] = 0;
		*last_nonzero = node_buf[0];
		return freqs[node_buf[0]];
	}
	ushort last = node_buf[heap_end - 1];
	*last_nonzero = last > 1 ? last : 1;
	node_buf[heap_end] = node_buf[0] == 0 ? 1 : 0;
	if (heap_end == 1) heap_end++;

	// Heapify.
	usz heapify_final = heap_end - 1;
	usz heapify_i = (heapify_final - 1) / 2;
	while (true)
	{
		heap_sift_down(&tree_freq, &tree_depth, node_buf[:heap_end], heapify_i);
		if (heapify_i == 0) break;
		heapify_i--;
	}

	// The optimal tree (`max_bits` is enforced afterwards).
	while (heap_end > 1)
	{
		ushort a = node_buf[0];
		node_buf[0] = node_buf[heap_end - 1];
		heap_sift_down(&tree_freq, &tree_depth, node_buf[:heap_end - 1], 0);
		heap_end--;
		ushort b = node_buf[0];

		sorted_start -= 2;
		node_buf[sorted_start] = b;
		node_buf[sorted_start + 1] = a;

		tree_freq[nodes_end] = tree_freq[a] + tree_freq[b];
		tree_depth[nodes_end] = (tree_depth[a] > tree_depth[b] ? tree_depth[a] : tree_depth[b]) + 1;
		tree_parent[a] = (ushort)nodes_end;
		tree_parent[b] = (ushort)nodes_end;

		node_buf[0] = (ushort)nodes_end;
		heap_sift_down(&tree_freq, &tree_depth, node_buf[:heap_end], 0);
		nodes_end++;
	}
	sorted_start--;
	node_buf[sorted_start] = node_buf[0];

	ushort[16] bit_counts;
	build_bits(out_bits, &bit_counts, &tree_parent, node_buf[sorted_start..], max_bits);
	return build_values(freqs, out_codes, out_bits, &bit_counts);
}

fn void build_bits(char[] out_bits, ushort[16]* bit_counts, ushort[MAX_NODES]* parent_nodes, ushort[] sorted,
	uint max_bits) @private
{
	char[MAX_NODES - MAX_LEAFS] internal_node_bits;
	uint overflowed = 0;

	internal_node_bits[sorted[0] - MAX_LEAFS] = 0; // the root
	foreach (i : sorted[1..])
	{
		uint parent_bits = internal_node_bits[(*parent_nodes)[i] - MAX_LEAFS];
		if (parent_bits == max_bits) overflowed++;
		uint bits = parent_bits + (parent_bits != max_bits ? 1 : 0);
		if (i < MAX_LEAFS) (*bit_counts)[bits]++;
		if (i >= MAX_LEAFS)
		{
			internal_node_bits[i - MAX_LEAFS] = (char)bits;
		}
		else
		{
			out_bits[i] = (char)bits;
		}
	}

	if (overflowed == 0) return;

	while OUTER: (true)
	{
		uint deepest = max_bits - 1;
		while ((*bit_counts)[deepest] == 0) deepest--;
		while (overflowed != 0)
		{
			// Put an internal node under the leaf and move an overflow beside it.
			(*bit_counts)[deepest]--;
			(*bit_counts)[deepest + 1] += 2;
			// Only the overflow moved; its sibling is one less deep but still at least as deep.
			(*bit_counts)[max_bits]--;
			overflowed -= 2;

			if (overflowed == 0) break OUTER;
			deepest++;
			if (deepest == max_bits) continue OUTER;
		}
	}

	// Reassign the bit lengths, shortest to the most frequent.
	usz i = 0;
	for (uint bits = 1; bits < 16; bits++)
	{
		uint remaining = (*bit_counts)[bits];
		while (remaining != 0)
		{
			ushort node = sorted[i];
			i++;
			if (node >= MAX_LEAFS) continue;
			out_bits[node] = (char)bits;
			remaining--;
		}
	}
}

fn uint build_values(ushort[] freqs, ushort[] out_codes, char[] bits, ushort[16]* bit_counts) @private
{
	ushort code = 0;
	ushort[16] base;
	for (usz b = 1; b < 16; b++)
	{
		base[b] = code;
		code += (*bit_counts)[b];
		code <<= 1;
	}
	uint[16] freq_sums;
	foreach (usz k, b : bits)
	{
		// Codes are written least significant bit first, so each is stored bit-reversed.
		out_codes[k] = b == 0 ? 0 : reverse_bits(base[b], b);
		base[b]++;
		freq_sums[b] += freqs[k];
	}
	uint total = 0;
	for (uint b = 0; b < 16; b++) total += freq_sums[b] * b;
	return total;
}

// ============================================================================================ the decompressor

<*
 The data of a `container` stream, allocated with `allocator` (accepts what Zig's `Decompress` accepts: see the
 module comment).
*>
fn char[]? decompress(Allocator allocator, char[] data, Container container)
{
	Inflater inflater = { .input = data };
	inflater.output.init(allocator, 512);
	defer catch inflater.output.free();
	if (container == ZLIB)
	{
		if (data.len < 2) return INVALID_STREAM~;
		char cmf = data[0];
		if ((cmf & 0x0F) != 8 || (cmf >> 4) > 7) return INVALID_STREAM~;
		inflater.byte_pos = 2;
	}
	inflater.inflate_blocks()!;
	if (container == ZLIB)
	{
		// The Adler-32 footer must be there; Zig reads it without comparing it.
		inflater.bit_count = 0;
		if (inflater.input.len - inflater.byte_pos < 4) return INVALID_STREAM~;
	}
	char[] result = inflater.output.to_array(allocator);
	inflater.output.free();
	return result;
}

struct Inflater @private
{
	char[] input;
	usz byte_pos;
	uint bit_buffer;
	uint bit_count;
	List{char} output;
}

fn uint? Inflater.take_bits(&self, uint count)
{
	while (self.bit_count < count)
	{
		if (self.byte_pos >= self.input.len) return INVALID_STREAM~;
		self.bit_buffer |= (uint)self.input[self.byte_pos] << self.bit_count;
		self.byte_pos++;
		self.bit_count += 8;
	}
	uint value = count == 0 ? 0 : self.bit_buffer & (uint)((1 << count) - 1);
	self.bit_buffer = count >= 32 ? 0 : self.bit_buffer >> count;
	self.bit_count -= count;
	return value;
}

// A canonical Huffman decoding table (puff.c style): counts per length and symbols in code order.
struct HuffmanTable @private
{
	ushort[16] count;
	ushort[288] symbol;
}

<* Builds `table` from code lengths; fails on an over-subscribed set (incomplete sets are allowed). *>
fn void? HuffmanTable.build(&self, char[] lengths)
{
	self.count = {};
	foreach (len : lengths) self.count[len]++;
	if (self.count[0] == lengths.len) return;
	int left = 1;
	for (usz len = 1; len < 16; len++)
	{
		left <<= 1;
		left -= self.count[len];
		if (left < 0) return INVALID_STREAM~;
	}
	ushort[16] offsets;
	for (usz len = 1; len < 15; len++) offsets[len + 1] = offsets[len] + self.count[len];
	foreach (usz symbol, len : lengths)
	{
		if (len != 0) self.symbol[offsets[len]++] = (ushort)symbol;
	}
}

fn uint? Inflater.decode(&self, HuffmanTable* table)
{
	int code = 0;
	int first = 0;
	int index = 0;
	for (usz len = 1; len < 16; len++)
	{
		code |= (int)self.take_bits(1)!;
		int count = table.count[len];
		if (code - count < first) return table.symbol[index + (code - first)];
		index += count;
		first += count;
		first <<= 1;
		code <<= 1;
	}
	return INVALID_STREAM~;
}

const ushort[29] LENGTH_BASE @private = {
	3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 };
const char[29] LENGTH_EXTRA @private = {
	0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
const ushort[30] DIST_BASE @private = {
	1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
	8193, 12289, 16385, 24577 };
const char[30] DIST_EXTRA @private = {
	0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 };

fn void? Inflater.inflate_blocks(&self)
{
	bool final_block = false;
	while (!final_block)
	{
		final_block = self.take_bits(1)! != 0;
		switch (self.take_bits(2)!)
		{
			case 0: self.stored_block()!;
			case 1:
				HuffmanTable literals;
				HuffmanTable distances;
				char[288] fixed_lengths;
				for (usz k = 0; k < 144; k++) fixed_lengths[k] = 8;
				for (usz k = 144; k < 256; k++) fixed_lengths[k] = 9;
				for (usz k = 256; k < 280; k++) fixed_lengths[k] = 7;
				for (usz k = 280; k < 288; k++) fixed_lengths[k] = 8;
				literals.build(&fixed_lengths)!;
				char[30] fixed_distance_lengths;
				foreach (&len : fixed_distance_lengths) *len = 5;
				distances.build(&fixed_distance_lengths)!;
				self.codes(&literals, &distances)!;
			case 2: self.dynamic_block()!;
			default: return INVALID_STREAM~;
		}
	}
}

fn void? Inflater.stored_block(&self)
{
	// Byte-align: drop the buffered bits of the current byte.
	self.bit_buffer = 0;
	self.bit_count = 0;
	if (self.input.len - self.byte_pos < 4) return INVALID_STREAM~;
	uint length = (uint)self.input[self.byte_pos] | ((uint)self.input[self.byte_pos + 1] << 8);
	uint complement = (uint)self.input[self.byte_pos + 2] | ((uint)self.input[self.byte_pos + 3] << 8);
	self.byte_pos += 4;
	if (length != (~complement & 0xFFFF)) return INVALID_STREAM~;
	if (self.input.len - self.byte_pos < length) return INVALID_STREAM~;
	self.output.push_all(self.input[self.byte_pos:length]);
	self.byte_pos += length;
}

fn void? Inflater.dynamic_block(&self)
{
	uint literal_count = self.take_bits(5)! + 257;
	uint distance_count = self.take_bits(5)! + 1;
	uint code_length_count = self.take_bits(4)! + 4;
	if (literal_count > 286 || distance_count > 30) return INVALID_STREAM~;

	char[19] code_length_lengths;
	for (uint k = 0; k < code_length_count; k++) code_length_lengths[CODEGEN_ORDER[k]] = (char)self.take_bits(3)!;
	HuffmanTable code_lengths;
	code_lengths.build(&code_length_lengths)!;

	char[286 + 30] lengths;
	uint at = 0;
	while (at < literal_count + distance_count)
	{
		uint symbol = self.decode(&code_lengths)!;
		if (symbol < 16)
		{
			lengths[at++] = (char)symbol;
			continue;
		}
		char repeated = 0;
		uint times;
		switch (symbol)
		{
			case 16:
				if (at == 0) return INVALID_STREAM~;
				repeated = lengths[at - 1];
				times = 3 + self.take_bits(2)!;
			case 17: times = 3 + self.take_bits(3)!;
			default: times = 11 + self.take_bits(7)!;
		}
		if (at + times > literal_count + distance_count) return INVALID_STREAM~;
		while (times-- > 0) lengths[at++] = repeated;
	}
	// The end-of-block code must have a length.
	if (lengths[256] == 0) return INVALID_STREAM~;

	HuffmanTable literals;
	HuffmanTable distances;
	literals.build(lengths[:literal_count])!;
	distances.build(lengths[literal_count:distance_count])!;
	self.codes(&literals, &distances)!;
}

fn void? Inflater.codes(&self, HuffmanTable* literals, HuffmanTable* distances)
{
	while (true)
	{
		uint symbol = self.decode(literals)!;
		if (symbol < 256)
		{
			self.output.push((char)symbol);
			continue;
		}
		if (symbol == 256) return;
		symbol -= 257;
		if (symbol >= 29) return INVALID_STREAM~;
		uint length = LENGTH_BASE[symbol] + self.take_bits(LENGTH_EXTRA[symbol])!;
		uint distance_symbol = self.decode(distances)!;
		if (distance_symbol >= 30) return INVALID_STREAM~;
		uint distance = DIST_BASE[distance_symbol] + self.take_bits(DIST_EXTRA[distance_symbol])!;
		if (distance > self.output.len()) return INVALID_STREAM~;
		// Byte by byte: a match may overlap the bytes it writes.
		for (uint k = 0; k < length; k++) self.output.push(self.output[self.output.len() - distance]);
	}
}
