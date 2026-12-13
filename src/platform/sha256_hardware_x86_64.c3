// goggles::platform::sha256_hardware, x86-64: SHA-256 with the SHA instructions (SHA-NI) when the processor has them.
// core/hash's sha256_digest calls it; sha256_hardware_other.c3 is the same module for every other processor.
//
// Why: the game check, the .nup reader and the file cache hash about 95 MB for every seed (the game's 30 MB program
// three times, among others). The standard library's SHA-256 is plain code, about 260 MB/s here; the SHA instructions
// do several GB/s. Intel added them with Goldmont (2016) and Ice Lake (2019), AMD with Zen (2017); every other
// processor keeps the standard library's code. The digest is the same either way (test/platform/sha256_hardware_test.c3
// compares both on many lengths), so nothing a seed holds can change.
//
// How: C3's asm blocks don't take the SSE moves and shuffles around the SHA instructions, and c3c can't switch LLVM's
// "sha" feature on for its intrinsics, so the 64 rounds are an assembly string in a naked function, as in Intel's
// SHA extensions paper (the well-known public-domain intrinsics version). Its two halves of the state are kept in
// memory in the order the instructions want (ABEF and CDGH), so the function needs only xmm0..xmm7; the two of those
// Windows asks a function to keep (xmm6, xmm7) are saved in the same struct, so the stack is never touched.
module goggles::platform::sha256_hardware @feat(X86_64);
import std::hash::sha256, std::thread, std::core::cpudetect;

<*
 The 64 round constants, then the byte mask that turns each 32-bit word of a block big-endian (pshufb). 16-byte
 aligned: the rounds add and shuffle with them straight from memory.
*>
uint[68] round_constants_and_byte_swap_mask @local @align(16) = {
	0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
	0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
	0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
	0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
	0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
	0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
	0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
	0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
	0x00010203, 0x04050607, 0x08090A0B, 0x0C0D0E0F,
};

<*
 The state as the rounds keep it. `abef` holds F, E, B, A (lane 0 first) and `cdgh` holds H, G, D, C;
 `saved_xmm6_xmm7` is where the Windows entry keeps the caller's xmm6 and xmm7. 16-byte aligned for the same reason.
*>
struct RoundState @align(16)
{
	uint[4] abef;
	uint[4] cdgh;
	char[32] saved_xmm6_xmm7;
}

// The arguments go to r10 (state), r11 (blocks), rax (block count) and r9 (constants), which both calling
// conventions let a function change freely.
const String ENTRY_WINDOWS = `
.intel_syntax noprefix
	mov r10, rcx
	mov r11, rdx
	mov rax, r8
	movdqa [r10 + 32], xmm6
	movdqa [r10 + 48], xmm7
`;
const String ENTRY_SYSTEM_V = `
.intel_syntax noprefix
	mov r10, rdi
	mov r11, rsi
	mov rax, rdx
	mov r9, rcx
`;
const String LOAD_STATE = `
	movdqa xmm1, [r10]
	movdqa xmm2, [r10 + 16]
`;
// One 64-byte block per pass: xmm1/xmm2 are ABEF/CDGH, xmm3..xmm6 the last 16 message words, xmm0 the message plus
// the round constants for the next 4 rounds, xmm7 scratch. The state in memory is the value before the block, so
// adding it back at the end is SHA-256's "add the block's result to the state".
const String ROUNDS = `
1:
	movdqu xmm0, [r11 + 0]
	pshufb xmm0, [r9 + 256]
	movdqa xmm3, xmm0
	paddd xmm0, [r9 + 0]
	sha256rnds2 xmm2, xmm1
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	movdqu xmm0, [r11 + 16]
	pshufb xmm0, [r9 + 256]
	movdqa xmm4, xmm0
	paddd xmm0, [r9 + 16]
	sha256rnds2 xmm2, xmm1
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm3, xmm4
	movdqu xmm0, [r11 + 32]
	pshufb xmm0, [r9 + 256]
	movdqa xmm5, xmm0
	paddd xmm0, [r9 + 32]
	sha256rnds2 xmm2, xmm1
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm4, xmm5
	movdqu xmm0, [r11 + 48]
	pshufb xmm0, [r9 + 256]
	movdqa xmm6, xmm0
	paddd xmm0, [r9 + 48]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm6
	palignr xmm7, xmm5, 4
	paddd xmm3, xmm7
	sha256msg2 xmm3, xmm6
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm5, xmm6
	movdqa xmm0, xmm3
	paddd xmm0, [r9 + 64]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm3
	palignr xmm7, xmm6, 4
	paddd xmm4, xmm7
	sha256msg2 xmm4, xmm3
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm6, xmm3
	movdqa xmm0, xmm4
	paddd xmm0, [r9 + 80]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm4
	palignr xmm7, xmm3, 4
	paddd xmm5, xmm7
	sha256msg2 xmm5, xmm4
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm3, xmm4
	movdqa xmm0, xmm5
	paddd xmm0, [r9 + 96]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm5
	palignr xmm7, xmm4, 4
	paddd xmm6, xmm7
	sha256msg2 xmm6, xmm5
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm4, xmm5
	movdqa xmm0, xmm6
	paddd xmm0, [r9 + 112]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm6
	palignr xmm7, xmm5, 4
	paddd xmm3, xmm7
	sha256msg2 xmm3, xmm6
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm5, xmm6
	movdqa xmm0, xmm3
	paddd xmm0, [r9 + 128]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm3
	palignr xmm7, xmm6, 4
	paddd xmm4, xmm7
	sha256msg2 xmm4, xmm3
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm6, xmm3
	movdqa xmm0, xmm4
	paddd xmm0, [r9 + 144]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm4
	palignr xmm7, xmm3, 4
	paddd xmm5, xmm7
	sha256msg2 xmm5, xmm4
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm3, xmm4
	movdqa xmm0, xmm5
	paddd xmm0, [r9 + 160]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm5
	palignr xmm7, xmm4, 4
	paddd xmm6, xmm7
	sha256msg2 xmm6, xmm5
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm4, xmm5
	movdqa xmm0, xmm6
	paddd xmm0, [r9 + 176]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm6
	palignr xmm7, xmm5, 4
	paddd xmm3, xmm7
	sha256msg2 xmm3, xmm6
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm5, xmm6
	movdqa xmm0, xmm3
	paddd xmm0, [r9 + 192]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm3
	palignr xmm7, xmm6, 4
	paddd xmm4, xmm7
	sha256msg2 xmm4, xmm3
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	sha256msg1 xmm6, xmm3
	movdqa xmm0, xmm4
	paddd xmm0, [r9 + 208]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm4
	palignr xmm7, xmm3, 4
	paddd xmm5, xmm7
	sha256msg2 xmm5, xmm4
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	movdqa xmm0, xmm5
	paddd xmm0, [r9 + 224]
	sha256rnds2 xmm2, xmm1
	movdqa xmm7, xmm5
	palignr xmm7, xmm4, 4
	paddd xmm6, xmm7
	sha256msg2 xmm6, xmm5
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	movdqa xmm0, xmm6
	paddd xmm0, [r9 + 240]
	sha256rnds2 xmm2, xmm1
	pshufd xmm0, xmm0, 0x0E
	sha256rnds2 xmm1, xmm2
	paddd xmm1, [r10]
	paddd xmm2, [r10 + 16]
	movdqa [r10], xmm1
	movdqa [r10 + 16], xmm2
	add r11, 64
	dec rax
	jnz 1b
`;
const String EXIT_WINDOWS = `
	movdqa xmm6, [r10 + 32]
	movdqa xmm7, [r10 + 48]
	ret
.att_syntax prefix
`;
const String EXIT_SYSTEM_V = `
	ret
.att_syntax prefix
`;

<* Runs the 64 rounds on `block_count` (at least 1) whole 64-byte blocks from `blocks`. *>
fn void compress_blocks(RoundState* state, char* blocks, usz block_count, uint* constants) @naked @noinline @local
{
	$if env::WIN32:
		asm(ENTRY_WINDOWS +++ LOAD_STATE +++ ROUNDS +++ EXIT_WINDOWS);
	$else
		asm(ENTRY_SYSTEM_V +++ LOAD_STATE +++ ROUNDS +++ EXIT_SYSTEM_V);
	$endif
}

bool processor_has_sha_instructions @local;

<* Reads the processor's features once. SSSE3 and SSE4.1 are needed for the shuffles around the SHA instructions. *>
fn bool can_use_sha_instructions()
{
	static OnceFlag checked;
	checked.call(fn () {
		cpudetect::x86_initialize_cpu_features();
		processor_has_sha_instructions = cpudetect::has_cpu_flag(SHA) && cpudetect::has_cpu_flag(SSSE3)
			&& cpudetect::has_cpu_flag(SSE4_1);
	});
	return processor_has_sha_instructions;
}

<* SHA-256 of `data`: the SHA instructions when the processor has them, else the standard library's code. *>
fn char[32] sha256_digest(char[] data)
{
	Sha256Hasher hasher;
	hasher.init();
	hasher.update(data);
	return hasher.final();
}

<*
 SHA-256 fed in parts (init, update as often as needed, final), as std::hash::sha256's Sha256: the same digest, with
 the SHA instructions when the processor has them. The file cache's keys hash whole files this way (the largest is
 244 MB).
*>
struct Sha256Hasher
{
	bool uses_sha_instructions;
	<* the standard library's hasher, when the processor has no SHA instructions *>
	Sha256 fallback;
	RoundState state;
	<* the bytes of a block not yet complete *>
	char[64] pending;
	usz pending_count;
	ulong total_length;
}

fn void Sha256Hasher.init(&self)
{
	*self = { .uses_sha_instructions = can_use_sha_instructions() };
	if (!self.uses_sha_instructions)
	{
		self.fallback.init();
		return;
	}
	// SHA-256's starting values A..H, kept as ABEF / CDGH (see RoundState)
	self.state.abef = { 0x9B05688C, 0x510E527F, 0xBB67AE85, 0x6A09E667 };
	self.state.cdgh = { 0x5BE0CD19, 0x1F83D9AB, 0xA54FF53A, 0x3C6EF372 };
}

fn void Sha256Hasher.update(&self, char[] data)
{
	if (!self.uses_sha_instructions)
	{
		self.fallback.update(data);
		return;
	}
	self.total_length += (ulong)data.len;
	uint* constants = &round_constants_and_byte_swap_mask;
	// first the block started by an earlier update
	if (self.pending_count > 0)
	{
		usz taken = min((usz)data.len, 64 - self.pending_count);
		self.pending[self.pending_count:taken] = data[:taken];
		self.pending_count += taken;
		data = data[taken..];
		if (self.pending_count < 64) return;
		compress_blocks(&self.state, &self.pending, 1, constants);
		self.pending_count = 0;
	}
	// then the whole blocks straight from `data`, and the rest kept for later
	usz whole_block_count = data.len / 64;
	if (whole_block_count > 0) compress_blocks(&self.state, data.ptr, whole_block_count, constants);
	usz leftover_count = data.len % 64;
	self.pending[:leftover_count] = data[data.len - leftover_count:leftover_count];
	self.pending_count = leftover_count;
}

fn char[32] Sha256Hasher.final(&self)
{
	if (!self.uses_sha_instructions) return self.fallback.final();
	// the padding: the leftover bytes, 0x80, zeros, and the length in bits as a big-endian 64-bit number at the end of
	// the last block; one block when the leftover leaves room for the 9 bytes, else two
	char[128] last_blocks;
	last_blocks[:self.pending_count] = self.pending[:self.pending_count];
	last_blocks[self.pending_count] = 0x80;
	usz last_block_count = self.pending_count + 9 <= 64 ? 1 : 2;
	usz length_end = last_block_count * 64;
	ulong length_in_bits = self.total_length * 8;
	for (usz index = 0; index < 8; index++)
	{
		last_blocks[length_end - 1 - index] = (char)(length_in_bits >> (8 * index));
	}
	compress_blocks(&self.state, &last_blocks, last_block_count, &round_constants_and_byte_swap_mask);

	uint[8] a_to_h = {
		self.state.abef[3], self.state.abef[2], self.state.cdgh[3], self.state.cdgh[2],
		self.state.abef[1], self.state.abef[0], self.state.cdgh[1], self.state.cdgh[0],
	};
	char[32] digest;
	foreach (index, word : a_to_h)
	{
		digest[index * 4] = (char)(word >> 24);
		digest[index * 4 + 1] = (char)(word >> 16);
		digest[index * 4 + 2] = (char)(word >> 8);
		digest[index * 4 + 3] = (char)word;
	}
	return digest;
}
