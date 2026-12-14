// The two mods' versions of a conflicting file, as two texts a diff view can lay side by side (the conflict resolver's
// comparison, src/ui/pages/mod_conflict_resolver.xml). Pure: no files, no threads. Written in C3 (0.9.0; the Zig
// reference has no such view).
//
// A file that is plain text in both versions (no control bytes but tabs and line ends, and not too long) is shown as it
// is, so the diff view compares its lines. Anything else (almost every game file: models, textures, tables) becomes a
// hexadecimal listing, 16 bytes a line, each line starting with its offset in the decompressed file:
//   00001A30  41 42 43 44 45 46 47 48 49 4A 4B 4C 4D 4E 4F 50  ABCDEFGHIJKLMNOP
// Why lines at fixed offsets: the same offset gives the same line start in both versions, so the diff view lines up
// the two versions line for line and marks exactly the bytes that differ. Only the lines where the versions differ
// are listed, with a few equal lines around each; the equal bytes in between become one line that both versions share
// ("... 4096 identical bytes ..."), so a large file stays a short listing. A version that ends sooner simply has no
// lines past its end, which the diff view shows as lines only the other version has.
module goggles::core::mod_manager::version_text;
import std::collections::list;
import std::core::mem::alloc;

<* Bytes on one line of the hexadecimal listing. *>
const sz BYTES_PER_LINE = 16;
<* Equal lines kept above and below each line where the versions differ, so a change is seen in its surroundings. *>
const sz CONTEXT_LINES = 2;
<* At most this many lines where the versions differ are listed; past that the listing says more differences follow. *>
const sz MAX_DIFFERING_LINES = 2048;
<* A text file longer than this is listed in hexadecimal too (a diff view of megabytes of text helps nobody). *>
const sz MAX_PLAIN_TEXT_BYTES = 1024 * 1024;

<* The two versions as texts (both owned by the allocator given to `make_version_texts`; `free` frees them). *>
struct VersionTexts
{
	String left_text;
	String right_text;
	<* true: a hexadecimal listing (the file isn't plain text); false: the files' own text *>
	bool is_hexadecimal;
	<* the listing stopped after MAX_DIFFERING_LINES differing lines *>
	bool is_cut_short;
}

fn void VersionTexts.free(&self, Allocator allocator)
{
	self.left_text.free(allocator);
	self.right_text.free(allocator);
	*self = {};
}

<*
 Whether `content` reads as plain text: no byte below a space but tab, line feed and carriage return, no DEL, and at
 most MAX_PLAIN_TEXT_BYTES. Bytes from 0x80 up are allowed (UTF-8 letters); a binary file almost always has a zero or
 another control byte somewhere.
*>
fn bool looks_like_plain_text(char[] content)
{
	if (content.len > MAX_PLAIN_TEXT_BYTES) return false;
	foreach (byte : content)
	{
		if (byte == '\t' || byte == '\n' || byte == '\r') continue;
		if (byte < 0x20 || byte == 0x7F) return false;
	}
	return true;
}

<*
 The left and right versions as texts to compare: the files' own text when both are plain text, otherwise the
 hexadecimal listing of the lines where they differ (see the top of this file). Allocated with `allocator`.
*>
fn VersionTexts make_version_texts(Allocator allocator, char[] left, char[] right)
{
	if (looks_like_plain_text(left) && looks_like_plain_text(right))
	{
		return { .left_text = ((String)left).copy(allocator), .right_text = ((String)right).copy(allocator) };
	}
	return make_hexadecimal_listings(allocator, left, right);
}

<* Whether line `line_index` (BYTES_PER_LINE bytes from line_index * BYTES_PER_LINE) differs between the versions. *>
fn bool line_differs(char[] left, char[] right, sz line_index) @local
{
	sz start = line_index * BYTES_PER_LINE;
	sz left_end = min(start + BYTES_PER_LINE, left.len);
	sz right_end = min(start + BYTES_PER_LINE, right.len);
	// a line one version doesn't have in full (it ends inside or before the line) differs
	if (left_end != right_end) return true;
	if (start >= left_end) return false;
	return !mem::equals(left[start:left_end - start], right[start:right_end - start]);
}

fn VersionTexts make_hexadecimal_listings(Allocator allocator, char[] left, char[] right) @local => @pool()
{
	sz line_count = (max(left.len, right.len) + BYTES_PER_LINE - 1) / BYTES_PER_LINE;

	// the lines where the versions differ (in order; at most MAX_DIFFERING_LINES of them, plus one to know it was cut)
	List{sz} differing_lines;
	differing_lines.init(tmem);
	for (sz line_index = 0; line_index < line_count; line_index++)
	{
		if (!line_differs(left, right, line_index)) continue;
		differing_lines.push(line_index);
		if (differing_lines.len() > MAX_DIFFERING_LINES) break;
	}
	bool is_cut_short = differing_lines.len() > MAX_DIFFERING_LINES;
	if (is_cut_short) differing_lines.pop()!!; // why it can't fail: it holds MAX_DIFFERING_LINES + 1 lines

	DString left_text = dstring::new(tmem);
	DString right_text = dstring::new(tmem);
	sz next_unlisted_line = 0;
	sz index = 0;
	while (index < differing_lines.len())
	{
		// one block: the differing lines close enough together that their context lines touch, with their context
		sz block_first = differing_lines[index] > CONTEXT_LINES ? differing_lines[index] - CONTEXT_LINES : 0;
		sz block_last_differing = differing_lines[index];
		index += 1;
		while (index < differing_lines.len() && differing_lines[index] <= block_last_differing + 2 * CONTEXT_LINES + 1)
		{
			block_last_differing = differing_lines[index];
			index += 1;
		}
		sz block_end = min(block_last_differing + CONTEXT_LINES + 1, line_count);
		block_first = max(block_first, next_unlisted_line);
		append_skipped_bytes(&left_text, &right_text, next_unlisted_line, block_first);
		for (sz line_index = block_first; line_index < block_end; line_index++)
		{
			append_listing_line(&left_text, left, line_index);
			append_listing_line(&right_text, right, line_index);
		}
		next_unlisted_line = block_end;
	}
	if (is_cut_short)
	{
		String note = "... more differences follow: the two versions are too different to list them all\n";
		left_text.append(note);
		right_text.append(note);
	}
	else
	{
		// the equal lines after the last difference (they are in both versions: a longer one would differ there)
		append_skipped_bytes(&left_text, &right_text, next_unlisted_line, line_count);
	}
	return {
		.left_text = left_text.copy_str(allocator),
		.right_text = right_text.copy_str(allocator),
		.is_hexadecimal = true,
		.is_cut_short = is_cut_short,
	};
}

<* The equal lines [first_line, end_line) left out: one line, the same in both versions (nothing when there are none). *>
fn void append_skipped_bytes(DString* left_text, DString* right_text, sz first_line, sz end_line) @local
{
	if (end_line <= first_line) return;
	sz byte_count = (end_line - first_line) * BYTES_PER_LINE;
	String note = string::tformat("... %d identical bytes ...\n", byte_count);
	left_text.append(note);
	right_text.append(note);
}

<* "00001A30  41 42 ...  AB..." for line `line_index` of `content`; nothing when the content ends before the line. *>
fn void append_listing_line(DString* text, char[] content, sz line_index) @local
{
	sz start = line_index * BYTES_PER_LINE;
	if (start >= content.len) return;
	sz end = min(start + BYTES_PER_LINE, content.len);
	text.appendf("%08X ", start);
	for (sz column = 0; column < BYTES_PER_LINE; column++)
	{
		if (start + column < end)
		{
			text.appendf(" %02X", content[start + column]);
		}
		else
		{
			text.append("   ");
		}
	}
	text.append("  ");
	foreach (byte : content[start..end - 1]) text.append_char(byte >= 0x20 && byte < 0x7F ? byte : '.');
	text.append_char('\n');
}
