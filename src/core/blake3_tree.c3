// goggles::core::blake3_tree: BLAKE3 of a large input on every CPU core. Same digest as std::hash::blake3.
//
// Why: the file cache checks each finished file it reuses with BLAKE3 (the title-screen archive alone is 67 MB), and the
// game files and the Mod Manager hash large files with it too. The standard library's BLAKE3 hashes one block at a time
// on one thread, about 580 MB/s here, so that one cache check took about 110 ms of every seed.
//
// How: BLAKE3 hashes 1 KB chunks on their own and joins them in a binary tree whose shape depends only on the input's
// length. Every aligned run of a power-of-two number of chunks is one whole subtree, so the input is cut into 1 MB
// pieces (1024 chunks), each piece's subtree is hashed on its own thread, and the pieces are joined the way the tree
// joins them. Inputs below PARALLEL_MIN_LENGTH keep the standard library's code: starting threads costs more there.
// test/core/blake3_tree_test.c3 compares the digest with the standard library's on many lengths and piece sizes.
module goggles::core::blake3_tree;
import goggles::core::threads;
import std::hash::blake3, std::thread, std::atomic, std::bits;

const usz CHUNK_LENGTH = 1024;
const usz BLOCK_LENGTH = 64;
<* Inputs at least this long are hashed on several threads. *>
const usz PARALLEL_MIN_LENGTH = 4 * 1024 * 1024;
<* The chunks in one piece: a power of two, so each piece is one whole subtree (1 MB). *>
const usz PIECE_CHUNK_COUNT = 1024;

const char CHUNK_START = 1;
const char CHUNK_END = 2;
const char PARENT = 4;
const char ROOT = 8;

<* BLAKE3's starting chaining value (SHA-256's starting values). *>
const uint[8] IV = { 0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A, 0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19 };
<* The order the message words are taken in, one row per round. *>
const char[16][7] MESSAGE_SCHEDULE = {
	{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
	{ 2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8 },
	{ 3, 4, 10, 12, 13, 2, 7, 14, 6, 5, 9, 0, 11, 15, 8, 1 },
	{ 10, 7, 12, 9, 14, 3, 13, 15, 4, 0, 11, 2, 5, 8, 1, 6 },
	{ 12, 13, 9, 11, 15, 10, 14, 8, 7, 2, 5, 3, 0, 1, 6, 4 },
	{ 9, 14, 11, 5, 8, 12, 15, 1, 13, 3, 0, 10, 2, 6, 4, 7 },
	{ 11, 15, 5, 0, 1, 9, 8, 6, 14, 10, 2, 12, 3, 4, 7, 13 },
};

<*
 BLAKE3 of `data`: on several threads when it is long enough, else the standard library's code. The same digest
 either way.
*>
fn char[32] digest(char[] data)
{
	if (data.len < PARALLEL_MIN_LENGTH) return blake3::hash(data);
	return digest_in_pieces(data, PIECE_CHUNK_COUNT, threads::target_thread_count());
}

<*
 BLAKE3 of `data` cut into pieces of `piece_chunk_count` chunks, on at most `thread_count` threads (this one counted).
 Kept apart so the tests can use small pieces and one thread.

 @require piece_chunk_count > 0 && (piece_chunk_count & (piece_chunk_count - 1)) == 0 : "a power of two"
*>
fn char[32] digest_in_pieces(char[] data, usz piece_chunk_count, usz thread_count)
{
	usz piece_length = piece_chunk_count * CHUNK_LENGTH;
	// one piece is the whole tree, whose top node is the root: the standard library does that case
	if (data.len <= piece_length) return blake3::hash(data);

	usz piece_count = (data.len + piece_length - 1) / piece_length;
	uint[8][] piece_values = mem::alloc_array(uint[8], (sz)piece_count);
	defer free(piece_values);
	PieceWork work = { .data = data, .piece_length = piece_length, .piece_values = piece_values };

	usz extra_thread_count = min(max(thread_count, (usz)1), piece_count) - 1;
	Thread[] worker_threads = mem::alloc_array(Thread, (sz)extra_thread_count);
	defer free(worker_threads);
	usz started_count = 0;
	while (started_count < extra_thread_count)
	{
		// a thread the system won't start is left out: the others (and this one) take its pieces
		if (catch worker_threads[started_count].create(&work_on_worker_thread, &work)) break;
		started_count++;
	}
	work.hash_pieces();
	foreach (worker_thread : worker_threads[:started_count]) (void)worker_thread.join();

	uint[8] root_words = join_pieces(&work, 0, data.len, true);
	char[32] result;
	foreach (index, word : root_words) store_little_endian(result[index * 4:4], word);
	return result;
}

struct PieceWork @local
{
	char[] data;
	usz piece_length;
	uint[8][] piece_values;
	<* the next piece no thread has taken yet *>
	Atomic{usz} next_piece;
}

fn int work_on_worker_thread(void* argument) @local
{
	((PieceWork*)argument).hash_pieces();
	return 0;
}

<* Hashes pieces until none is left. Each piece's chaining value goes to its own slot, so no two threads share one. *>
fn void PieceWork.hash_pieces(&self)
{
	while (true)
	{
		usz piece = self.next_piece.add(1);
		if (piece >= self.piece_values.len) return;
		usz start = piece * self.piece_length;
		usz length = min(self.piece_length, self.data.len - start);
		self.piece_values[piece] = subtree_value(self.data[start:length], (ulong)(start / CHUNK_LENGTH));
	}
}

<*
 The chaining value of bytes `start`..`start + length` of the input, from the pieces' values, as the tree joins them.
 `start` is a piece boundary and the range is longer than one piece, or exactly one piece.
*>
fn uint[8] join_pieces(PieceWork* work, usz start, usz length, bool is_root) @local
{
	if (length <= work.piece_length) return work.piece_values[start / work.piece_length];
	// the left subtree is a power of two of chunks of at least one piece, so the split falls on a piece boundary
	usz left_length = left_subtree_length(length);
	uint[8] left_value = join_pieces(work, start, left_length, false);
	uint[8] right_value = join_pieces(work, start + left_length, length - left_length, false);
	return parent_value(left_value, right_value, is_root);
}

<*
 The (non-root) chaining value of the subtree of `input`, whose first chunk is chunk `first_chunk` of the whole input.
 `input` is not empty.
*>
fn uint[8] subtree_value(char[] input, ulong first_chunk) @local
{
	if (input.len <= CHUNK_LENGTH) return chunk_value(input, first_chunk);
	usz left_length = left_subtree_length(input.len);
	uint[8] left_value = subtree_value(input[:left_length], first_chunk);
	uint[8] right_value = subtree_value(input[left_length..], first_chunk + (ulong)(left_length / CHUNK_LENGTH));
	return parent_value(left_value, right_value, false);
}

<* BLAKE3's split: the left subtree holds the largest power of two of whole chunks that leaves at least one byte. *>
fn usz left_subtree_length(usz input_length) @local
{
	usz full_chunk_count = (input_length - 1) / CHUNK_LENGTH;
	usz power_of_two = 1;
	while (power_of_two * 2 <= full_chunk_count) power_of_two *= 2;
	return power_of_two * CHUNK_LENGTH;
}

<* The (non-root) chaining value of one chunk of up to 1024 bytes, chunk number `chunk_counter` of the input. *>
fn uint[8] chunk_value(char[] chunk, ulong chunk_counter) @local
{
	uint[8] value = IV;
	usz block_count = max((chunk.len + BLOCK_LENGTH - 1) / BLOCK_LENGTH, (usz)1);
	for (usz block = 0; block < block_count; block++)
	{
		usz block_start = block * BLOCK_LENGTH;
		usz block_length = min(BLOCK_LENGTH, chunk.len - block_start);
		// the last block is padded with zeros; its real length goes into the compression
		char[BLOCK_LENGTH] block_bytes;
		block_bytes[:block_length] = chunk[block_start:block_length];
		uint[16] message;
		foreach (index, &word : message) *word = load_little_endian(block_bytes[index * 4:4]);
		char flags = 0;
		if (block == 0) flags |= CHUNK_START;
		if (block == block_count - 1) flags |= CHUNK_END;
		value = compress(value, message, chunk_counter, (uint)block_length, flags);
	}
	return value;
}

<* The chaining value of a parent node over two children (the root's, when `is_root`). *>
fn uint[8] parent_value(uint[8] left_value, uint[8] right_value, bool is_root) @local
{
	uint[16] message;
	message[:8] = left_value[..];
	message[8:8] = right_value[..];
	return compress(IV, message, 0, (uint)BLOCK_LENGTH, is_root ? PARENT | ROOT : PARENT);
}

<* BLAKE3's compression function; returns the first 8 words of its output (the chaining value). *>
fn uint[8] compress(uint[8] chaining_value, uint[16] message, ulong counter, uint block_length, char flags) @local
{
	uint[16] state = {
		chaining_value[0], chaining_value[1], chaining_value[2], chaining_value[3],
		chaining_value[4], chaining_value[5], chaining_value[6], chaining_value[7],
		IV[0], IV[1], IV[2], IV[3],
		(uint)counter, (uint)(counter >> 32), block_length, (uint)flags,
	};
	foreach (schedule : MESSAGE_SCHEDULE)
	{
		// the columns, then the diagonals
		mix(&state, 0, 4, 8, 12, message[schedule[0]], message[schedule[1]]);
		mix(&state, 1, 5, 9, 13, message[schedule[2]], message[schedule[3]]);
		mix(&state, 2, 6, 10, 14, message[schedule[4]], message[schedule[5]]);
		mix(&state, 3, 7, 11, 15, message[schedule[6]], message[schedule[7]]);
		mix(&state, 0, 5, 10, 15, message[schedule[8]], message[schedule[9]]);
		mix(&state, 1, 6, 11, 12, message[schedule[10]], message[schedule[11]]);
		mix(&state, 2, 7, 8, 13, message[schedule[12]], message[schedule[13]]);
		mix(&state, 3, 4, 9, 14, message[schedule[14]], message[schedule[15]]);
	}
	uint[8] result;
	for (usz index = 0; index < 8; index++) result[index] = state[index] ^ state[index + 8];
	return result;
}

<* BLAKE3's G function on four words of the state. (Unsigned C3 math wraps, as BLAKE3's additions do.) *>
macro void mix(uint[16]* state, usz a, usz b, usz c, usz d, uint first_word, uint second_word) @local
{
	(*state)[a] = (*state)[a] + (*state)[b] + first_word;
	(*state)[d] = ((*state)[d] ^ (*state)[a]).rotr(16);
	(*state)[c] = (*state)[c] + (*state)[d];
	(*state)[b] = ((*state)[b] ^ (*state)[c]).rotr(12);
	(*state)[a] = (*state)[a] + (*state)[b] + second_word;
	(*state)[d] = ((*state)[d] ^ (*state)[a]).rotr(8);
	(*state)[c] = (*state)[c] + (*state)[d];
	(*state)[b] = ((*state)[b] ^ (*state)[c]).rotr(7);
}

macro uint load_little_endian(char[] four_bytes) @local
{
	return (uint)four_bytes[0] | (uint)four_bytes[1] << 8 | (uint)four_bytes[2] << 16 | (uint)four_bytes[3] << 24;
}

macro void store_little_endian(char[] four_bytes, uint word) @local
{
	four_bytes[0] = (char)word;
	four_bytes[1] = (char)(word >> 8);
	four_bytes[2] = (char)(word >> 16);
	four_bytes[3] = (char)(word >> 24);
}
