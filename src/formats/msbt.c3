// MSBT message files (Mals/*.sarc.zs -> *.msbt): labels and texts, read and rewritten (Zig src/formats/msbt.zig).
//
// Texts are kept raw (with their control tags and terminator) for editing. `parse` decodes them to plain UTF-8
// (tags removed) for names shown in the spoiler log.
//
// Rewritten files go into the seed's romfs, so `set_raw` and `add_texts` must write the same bytes as the Zig
// reference: same section order, same 0xAB padding, same LBL1 hash-table layout.
//
// Faults: malformed data, a label `set_raw` can't find, or a file `add_texts` doesn't support return
// bytes::INVALID_DATA (Zig error.InvalidData). Zig's error.OutOfMemory has no C3 counterpart: C3 allocators stop the
// program when memory runs out.
module goggles::formats::msbt;
import goggles::core::bytes;
import std::collections::list;
import std::collections::map;

<* `Raw.index_of` / `Raw.text`: no label of that name (Zig returns null). *>
excuse MISSING_LABEL;

<* One section of a file: its 4-byte magic (a view into the file), header offset and body size. *>
struct Section
{
	char[] magic;
	sz offset;
	sz size;
}

<* A label and the index of its text. `name` points into the file (or into the caller's NewText for added labels). *>
struct Label
{
	char[] name;
	uint index;
}

<* A text to write under a label. `text` is raw: control tags and terminator included. *>
struct NewText
{
	char[] label;
	char[] text;
}

alias SectionList = List{Section};
alias LabelList = List{Label};
alias TextList = List{char[]};
<* {label: plain text}, as `parse` returns it. Release with `free_plain_texts`. *>
alias PlainTexts = HashMap{String, String};

<*
 The sections of a file, in order. The list belongs to `allocator` (`.free()` it); the magics point into `file`.
*>
fn SectionList? sections(Allocator allocator, char[] file)
{
	if (file.len < 0x20) return bytes::INVALID_DATA~;
	ushort section_count = bytes::u16_at(file, 0xE)!;
	SectionList found_sections;
	found_sections.init(allocator, initial_capacity: section_count);
	defer catch found_sections.free();
	sz section_offset = 0x20;
	for (ushort section_index = 0; section_index < section_count; section_index++)
	{
		Section section = {
			.magic = bytes::slice_at(file, section_offset, section_offset + 4)!,
			.offset = section_offset,
			.size = bytes::u32_at(file, section_offset + 4)!,
		};
		found_sections.push(section);
		section_offset = bytes::align_up(section_offset + 0x10 + section.size, 16);
	}
	return found_sections;
}

<*
 Labels (with their text index) and raw texts (terminator included). Slices point into the file.
 Owns only its two lists: release with `free()`.
*>
struct Raw
{
	LabelList labels;
	TextList texts;
}

fn void Raw.free(&self)
{
	self.labels.free();
	self.texts.free();
}

<* The text index of `label` (the first label of that name), or MISSING_LABEL. *>
fn uint? Raw.index_of(&self, char[] label)
{
	foreach (existing_label : self.labels)
	{
		if ((String)existing_label.name == (String)label) return existing_label.index;
	}
	return MISSING_LABEL~;
}

<* The raw text of `label`, or MISSING_LABEL (also when its index is past the last text). *>
fn char[]? Raw.text(&self, char[] label)
{
	uint text_index = self.index_of(label)!;
	if (text_index >= self.texts.len()) return MISSING_LABEL~;
	return self.texts[text_index];
}

<*
 Reads the LBL1 hash table at `body_offset` into one label list per bucket, in file order. Every list (the outer one
 and each bucket) belongs to `allocator`; release with `free_buckets`.
*>
fn List{LabelList}? read_label_buckets(Allocator allocator, char[] file, sz body_offset) @private
{
	uint bucket_count = bytes::u32_at(file, body_offset)!;
	List{LabelList} buckets;
	buckets.init(allocator);
	defer catch free_buckets(&buckets);
	for (sz bucket_index = 0; bucket_index < bucket_count; bucket_index++)
	{
		buckets.push({});
		LabelList* bucket = &buckets[bucket_index];
		bucket.init(allocator, initial_capacity: 0);
		uint label_count = bytes::u32_at(file, body_offset + 4 + bucket_index * 8)!;
		sz label_offset = body_offset + bytes::u32_at(file, body_offset + 8 + bucket_index * 8)!;
		for (uint label_number = 0; label_number < label_count; label_number++)
		{
			sz name_length = bytes::u8_at(file, label_offset)!;
			Label label = {
				.name = bytes::slice_at(file, label_offset + 1, label_offset + 1 + name_length)!,
				.index = bytes::u32_at(file, label_offset + 1 + name_length)!,
			};
			bucket.push(label);
			label_offset += 5 + name_length;
		}
	}
	return buckets;
}

fn void free_buckets(List{LabelList}* buckets) @private
{
	foreach (&bucket : *buckets) bucket.free();
	buckets.free();
}

<* All LBL1 labels at `body_offset`, bucket after bucket (Zig readLabels). *>
fn void? append_labels(char[] file, sz body_offset, LabelList* labels) @private
{
	uint bucket_count = bytes::u32_at(file, body_offset)!;
	for (sz bucket_index = 0; bucket_index < bucket_count; bucket_index++)
	{
		uint label_count = bytes::u32_at(file, body_offset + 4 + bucket_index * 8)!;
		sz label_offset = body_offset + bytes::u32_at(file, body_offset + 8 + bucket_index * 8)!;
		for (uint label_number = 0; label_number < label_count; label_number++)
		{
			sz name_length = bytes::u8_at(file, label_offset)!;
			Label label = {
				.name = bytes::slice_at(file, label_offset + 1, label_offset + 1 + name_length)!,
				.index = bytes::u32_at(file, label_offset + 1 + name_length)!,
			};
			labels.push(label);
			label_offset += 5 + name_length;
		}
	}
}

<* The labels and raw texts of `file` (see `Raw`). *>
fn Raw? raw(Allocator allocator, char[] file)
{
	Raw labels_and_texts;
	labels_and_texts.labels.init(allocator, initial_capacity: 0);
	labels_and_texts.texts.init(allocator, initial_capacity: 0);
	defer catch labels_and_texts.free();
	SectionList file_sections = sections(allocator, file)!;
	defer file_sections.free();
	foreach (section : file_sections)
	{
		sz body_offset = section.offset + 0x10;
		if ((String)section.magic == "LBL1")
		{
			append_labels(file, body_offset, &labels_and_texts.labels)!;
		}
		else if ((String)section.magic == "TXT2")
		{
			uint text_count = bytes::u32_at(file, body_offset)!;
			for (sz text_index = 0; text_index < text_count; text_index++)
			{
				sz text_start = bytes::u32_at(file, body_offset + 4 + text_index * 4)!;
				// the last text runs to the end of the section body
				sz text_end = text_index + 1 < text_count
					? (sz)bytes::u32_at(file, body_offset + 8 + text_index * 4)!
					: section.size;
				labels_and_texts.texts.push(bytes::slice_at(file, body_offset + text_start, body_offset + text_end)!);
			}
		}
	}
	return labels_and_texts;
}

<* True when the file's texts are UTF-8 (the byte at 0xC is 0); UTF-16 otherwise. *>
fn bool is_utf8(char[] file)
{
	return file.len > 0xC && file[0xC] == 0;
}

<* Writes a TXT2 body for `texts`: count, offsets from the body start, then the texts back to back. *>
fn void write_txt2_body(bytes::Buffer* body, char[][] texts) @private
{
	body.append_u32((uint)texts.len);
	uint text_offset = (uint)(4 + 4 * texts.len);
	foreach (text : texts)
	{
		body.append_u32(text_offset);
		text_offset += (uint)text.len;
	}
	foreach (text : texts) body.append(text);
}

<*
 The file with texts replaced by label (each label must exist, else INVALID_DATA); only TXT2 is rebuilt.
 The result belongs to `allocator` (free with `alloc::free(allocator, result)`).
*>
fn char[]? set_raw(Allocator allocator, char[] file, NewText[] new_texts)
{
	Raw labels_and_texts = raw(allocator, file)!;
	defer labels_and_texts.free();
	foreach (new_text : new_texts)
	{
		uint? text_index = labels_and_texts.index_of(new_text.label);
		if (catch text_index) return bytes::INVALID_DATA~;
		labels_and_texts.texts[text_index] = new_text.text;
	}
	return rebuild(allocator, file, null, labels_and_texts.texts.array_view());
}

<*
 The file with every section copied except TXT2 (written from `texts`) and LBL1 (replaced by `lbl1_body` when it is
 not null). Each section is padded to 16 bytes with 0xAB; the file size at 0x12 is updated.
*>
fn char[]? rebuild(Allocator allocator, char[] file, char[]* lbl1_body, char[][] texts) @private
{
	SectionList file_sections = sections(allocator, file)!;
	defer file_sections.free();
	bytes::Buffer rebuilt_file;
	rebuilt_file.init(allocator);
	defer catch rebuilt_file.free();
	rebuilt_file.append(file[:0x20]);
	bytes::Buffer section_body;
	section_body.init(allocator);
	defer section_body.free();
	foreach (section : file_sections)
	{
		section_body.written_bytes.clear();
		if ((String)section.magic == "TXT2")
		{
			write_txt2_body(&section_body, texts);
		}
		else if (lbl1_body != null && (String)section.magic == "LBL1")
		{
			section_body.append(*lbl1_body);
		}
		else
		{
			section_body.append(bytes::slice_at(file, section.offset + 0x10, section.offset + 0x10 + section.size)!);
		}
		rebuilt_file.append(section.magic);
		rebuilt_file.append_u32((uint)section_body.len());
		rebuilt_file.append(bytes::slice_at(file, section.offset + 8, section.offset + 0x10)!);
		rebuilt_file.append(section_body.bytes());
		rebuilt_file.align_with(16, 0xAB);
	}
	rebuilt_file.put_u32(0x12, (uint)rebuilt_file.len());
	return rebuilt_file.to_owned_slice();
}

<* The hash bucket of a label (LBL1 is a hash table). The hash wraps at 32 bits, as Zig's `*%` / `+%`. *>
fn sz label_bucket(char[] label, sz bucket_count) @private
{
	uint label_hash = 0;
	foreach (character : label) label_hash = label_hash * 0x492 + character;
	return (sz)label_hash % bucket_count;
}

<* An LBL1 body for `buckets`: bucket count, (label count, names offset) per bucket, then the names. *>
fn char[] write_lbl1_body(Allocator allocator, LabelList[] buckets) @private
{
	bytes::Buffer header;
	header.init(allocator);
	bytes::Buffer names;
	names.init(allocator);
	defer names.free();
	header.append_u32((uint)buckets.len);
	sz names_start = 4 + 8 * buckets.len;
	foreach (bucket : buckets)
	{
		header.append_u32((uint)bucket.len());
		header.append_u32((uint)(names_start + names.len()));
		foreach (label : bucket)
		{
			// Zig's @intCast would stop the program on a name longer than 255 bytes
			assert(label.name.len <= 255, "MSBT label longer than 255 bytes");
			names.append_byte((char)label.name.len);
			names.append(label.name);
			names.append_u32(label.index);
		}
	}
	header.append(names.bytes());
	return header.to_owned_slice();
}

<*
 Labels added (or replaced in place when they exist). Only files whose sections are LBL1 and TXT2 are supported
 (all EventFlowMsg files of the remake); anything else, or an LBL1 table that wouldn't rebuild to the same bytes,
 returns INVALID_DATA. The result belongs to `allocator` (free with `alloc::free(allocator, result)`).
*>
fn char[]? add_texts(Allocator allocator, char[] file, NewText[] new_texts)
{
	SectionList file_sections = sections(allocator, file)!;
	defer file_sections.free();
	if (file_sections.len() != 2) return bytes::INVALID_DATA~;
	Section* label_section = null;
	bool has_text_section = false;
	foreach (&section : file_sections)
	{
		if ((String)section.magic == "LBL1") label_section = section;
		if ((String)section.magic == "TXT2") has_text_section = true;
	}
	if (label_section == null) return bytes::INVALID_DATA~;
	if (!has_text_section) return bytes::INVALID_DATA~;

	Raw labels_and_texts = raw(allocator, file)!;
	defer labels_and_texts.free();

	// the buckets, read so that rebuilding them gives back the same bytes
	sz label_body_offset = label_section.offset + 0x10;
	List{LabelList} buckets = read_label_buckets(allocator, file, label_body_offset)!;
	defer free_buckets(&buckets);
	sz bucket_count = buckets.len();
	char[] original_label_body = bytes::slice_at(file, label_body_offset, label_body_offset + label_section.size)!;
	char[] reread_label_body = write_lbl1_body(allocator, buckets.array_view());
	bool label_body_rebuilds_exactly = (String)reread_label_body == (String)original_label_body;
	alloc::free(allocator, reread_label_body);
	if (!label_body_rebuilds_exactly) return bytes::INVALID_DATA~;

	foreach (new_text : new_texts)
	{
		if (try existing_index = labels_and_texts.index_of(new_text.label))
		{
			labels_and_texts.texts[existing_index] = new_text.text;
			continue;
		}
		uint new_index = (uint)labels_and_texts.texts.len();
		labels_and_texts.texts.push(new_text.text);
		labels_and_texts.labels.push({ .name = new_text.label, .index = new_index });
		if (bucket_count == 0) return bytes::INVALID_DATA~;
		buckets[label_bucket(new_text.label, bucket_count)].push({ .name = new_text.label, .index = new_index });
	}
	char[] new_label_body = write_lbl1_body(allocator, buckets.array_view());
	defer alloc::free(allocator, new_label_body);
	return rebuild(allocator, file, &new_label_body, labels_and_texts.texts.array_view());
}

<*
 {label: plain text} with control tags removed and spaces trimmed (Zig returns a StringHashMap). Keys are copied and
 values allocated with `allocator`; release them with `free_plain_texts`, or pass `tmem` inside a `@pool()` (as
 Zig's callers pass an arena). When a label appears twice the later text wins, as Zig's `put`.
*>
fn PlainTexts? parse(Allocator allocator, char[] file)
{
	if (file.len < 8 || (String)file[:8] != "MsgStdBn") return bytes::INVALID_DATA~;
	bool texts_are_utf8 = is_utf8(file);
	Raw labels_and_texts = raw(allocator, file)!;
	defer labels_and_texts.free();
	PlainTexts plain_texts;
	plain_texts.init(allocator);
	foreach (label : labels_and_texts.labels)
	{
		if (label.index >= labels_and_texts.texts.len()) continue;
		String plain = plain_text(allocator, labels_and_texts.texts[label.index], texts_are_utf8);
		if (try String* replaced_text = plain_texts.get_ref((String)label.name)) alloc::free(allocator, *replaced_text);
		plain_texts.set((String)label.name, plain);
	}
	return plain_texts;
}

<* Frees a `parse` result made with `allocator`: every value, then the map (which frees its key copies). *>
fn void free_plain_texts(Allocator allocator, PlainTexts* plain_texts)
{
	plain_texts.@each(; String label, String plain)
	{
		alloc::free(allocator, plain);
	};
	plain_texts.free();
}

<*
 Appends UTF-16 code unit `code_unit` as UTF-8. A lone surrogate half becomes U+FFFD (EF BF BD), as Zig's failed
 utf8Encode fallback (and Python's "replace" decoding before it). Texts are decoded one unit at a time, so both halves
 of a surrogate pair become U+FFFD each.
*>
fn void append_utf16_unit_as_utf8(List{char}* utf8_text, ushort code_unit) @private
{
	switch
	{
		case code_unit < 0x80:
			utf8_text.push((char)code_unit);
		case code_unit < 0x800:
			utf8_text.push((char)(0xC0 | (code_unit >> 6)));
			utf8_text.push((char)(0x80 | (code_unit & 0x3F)));
		case code_unit >= 0xD800 && code_unit <= 0xDFFF:
			utf8_text.push_all({ 0xEF, 0xBF, 0xBD });
		default:
			utf8_text.push((char)(0xE0 | (code_unit >> 12)));
			utf8_text.push((char)(0x80 | ((code_unit >> 6) & 0x3F)));
			utf8_text.push((char)(0x80 | (code_unit & 0x3F)));
	}
}

fn bool is_trimmed_whitespace(char character) @private
{
	return character == ' ' || character == '\t' || character == '\r' || character == '\n';
}

<*
 A raw text without its tags, as UTF-8, trimmed of " \t\r\n" (Zig plainText). Control tags: 0x0E starts a tag with a
 parameter block (its size is the u16 after group and type), 0x0F a closing tag; a 0 unit ends the text. A tag whose
 parameter size runs past the text stops decoding there, as Zig's `catch break`.
 The result belongs to `allocator`.
*>
fn String plain_text(Allocator allocator, char[] text, bool text_is_utf8) @private
{
	List{char} decoded_text;
	decoded_text.init(allocator, initial_capacity: 0);
	defer decoded_text.free();
	sz position = 0;
	if (text_is_utf8)
	{
		while (position < text.len)
		{
			char character = text[position];
			if (character == 0x0E)
			{
				ushort? parameter_size = bytes::u16_at(text, position + 5);
				if (catch parameter_size) break;
				position += 7 + (sz)parameter_size;
				continue;
			}
			if (character == 0x0F)
			{
				position += 5;
				continue;
			}
			if (character == 0) break;
			decoded_text.push(character);
			position += 1;
		}
	}
	else
	{
		while (position + 1 < text.len)
		{
			ushort code_unit = (ushort)text[position] | ((ushort)text[position + 1] << 8);
			if (code_unit == 0x0E)
			{
				ushort? parameter_size = bytes::u16_at(text, position + 6);
				if (catch parameter_size) break;
				position += 8 + (sz)parameter_size;
				continue;
			}
			if (code_unit == 0x0F)
			{
				position += 6;
				continue;
			}
			if (code_unit == 0) break;
			append_utf16_unit_as_utf8(&decoded_text, code_unit);
			position += 2;
		}
	}
	char[] decoded_bytes = decoded_text.array_view();
	sz trimmed_start = 0;
	sz trimmed_end = decoded_bytes.len;
	while (trimmed_start < trimmed_end && is_trimmed_whitespace(decoded_bytes[trimmed_start])) trimmed_start++;
	while (trimmed_end > trimmed_start && is_trimmed_whitespace(decoded_bytes[trimmed_end - 1])) trimmed_end--;
	return ((String)decoded_bytes[trimmed_start:trimmed_end - trimmed_start]).copy(allocator);
}
