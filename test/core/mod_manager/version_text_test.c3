// Tests for goggles::core::mod_manager::version_text (src/core/mod_manager/version_text.c3): the two versions of a
// conflicting file as the texts the conflict resolver's diff view compares. Written in C3 (0.9.0; no Zig counterpart).
module goggles::tests::core::mod_manager::version_text @test;
import goggles::core::mod_manager::version_text;

fn void plain_text_files_are_compared_as_they_are()
{
	VersionTexts texts = version_text::make_version_texts(mem, "name = Link\nhearts = 3\n", "name = Link\nhearts = 20\n");
	defer texts.free(mem);
	assert(!texts.is_hexadecimal);
	assert(!texts.is_cut_short);
	assert(texts.left_text == "name = Link\nhearts = 3\n");
	assert(texts.right_text == "name = Link\nhearts = 20\n");
}

fn void a_control_byte_or_a_zero_makes_a_file_binary()
{
	assert(version_text::looks_like_plain_text("tabs\tand\r\nline ends\n"));
	assert(version_text::looks_like_plain_text("caf\xC3\xA9"));
	assert(!version_text::looks_like_plain_text("SARC\x00\x01"));
	assert(!version_text::looks_like_plain_text("bell\x07"));
	// one binary version is enough for both to be listed in hexadecimal (the lines must line up)
	VersionTexts texts = version_text::make_version_texts(mem, "text", "te\x00t");
	defer texts.free(mem);
	assert(texts.is_hexadecimal);
}

fn void a_binary_file_lists_only_the_lines_that_differ_with_their_neighbours()
{
	// 10 lines of 16 bytes; the versions differ in line 5 only (offset 0x50)
	char[160] left;
	foreach (index, &byte : left) *byte = (char)index;
	char[160] right = left;
	right[0x53] = 0xFF;
	VersionTexts texts = version_text::make_version_texts(mem, &left, &right);
	defer texts.free(mem);
	assert(texts.is_hexadecimal);
	String[] left_lines = texts.left_text.tsplit("\n");
	String[] right_lines = texts.right_text.tsplit("\n");
	// skipped lines 0..2, lines 3..7 (2 of context around line 5), skipped lines 8..9, and the empty piece after the last "\n"
	assert(left_lines.len == 8, "%s", texts.left_text);
	assert(left_lines[0] == "... 48 identical bytes ...");
	assert(left_lines[1].starts_with("00000030  30 31 32"), "%s", left_lines[1]);
	assert(left_lines[3] == "00000050  50 51 52 53 54 55 56 57 58 59 5A 5B 5C 5D 5E 5F  PQRSTUVWXYZ[\\]^_", "%s", left_lines[3]);
	assert(right_lines[3] == "00000050  50 51 52 FF 54 55 56 57 58 59 5A 5B 5C 5D 5E 5F  PQR.TUVWXYZ[\\]^_", "%s", right_lines[3]);
	assert(left_lines[6] == "... 32 identical bytes ...");
	// every other line is the same in both versions, so the diff view lines them up and marks one line
	foreach (index, line : left_lines)
	{
		if (index != 3) assert(line == right_lines[index], "line %d: %s / %s", index, line, right_lines[index]);
	}
}

fn void a_longer_version_has_lines_the_other_has_not()
{
	char[20] left = { [0..19] = 'A' };
	char[40] right = { [0..39] = 'A' };
	left[0] = 0; // binary
	right[0] = 0;
	VersionTexts texts = version_text::make_version_texts(mem, &left, &right);
	defer texts.free(mem);
	// line 1 (bytes 16..) is 4 bytes on the left and 16 on the right, line 2 only on the right
	assert(texts.left_text == "00000000  00 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41  .AAAAAAAAAAAAAAA\n"
		"00000010  41 41 41 41                                      AAAA\n", "%s", texts.left_text);
	assert(texts.right_text.ends_with("00000020  41 41 41 41 41 41 41 41                          AAAAAAAA\n"), "%s", texts.right_text);
}

fn void too_many_differences_are_cut_short_with_a_note()
{
	sz size = (version_text::MAX_DIFFERING_LINES + 10) * version_text::BYTES_PER_LINE;
	char[] left = mem::new_array(char, size);
	defer mem::free(left.ptr);
	char[] right = mem::new_array(char, size);
	defer mem::free(right.ptr);
	foreach (&byte : right) *byte = 1;
	VersionTexts texts = version_text::make_version_texts(mem, left, right);
	defer texts.free(mem);
	assert(texts.is_cut_short);
	assert(texts.left_text.ends_with("too different to list them all\n"));
	// every listed line differs; the last listed one has 2 lines after it, then the note and the empty piece after it
	assert(texts.left_text.tsplit("\n").len == version_text::MAX_DIFFERING_LINES + 4);
}

fn void identical_versions_are_one_shared_line()
{
	char[64] same;
	VersionTexts texts = version_text::make_version_texts(mem, &same, &same);
	defer texts.free(mem);
	assert(texts.left_text == "... 64 identical bytes ...\n");
	assert(texts.right_text == texts.left_text);
}
