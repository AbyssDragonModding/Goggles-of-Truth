// Reading GitHub's "latest release" answer and comparing versions, for goggles::platform::updater (updater.c3).
//
// Zig read the answer with std.json.parseFromSliceLeaky(GitHubRelease, .{ .ignore_unknown_fields = true }) and
// compared versions with std.SemanticVersion. This file ports both, as far as the updater uses them:
// - SemanticVersion.parse / .order, exactly (pre-release and build parts included, as GitHub's tag could hold them);
// - the typed JSON read on top of the program's Zig-compatible JSON reader (longshot_json.c3, `parse_json`): the same
//   documents are refused (anything that isn't RFC 8259 JSON), the five fields must have Zig's types, unknown fields
//   are skipped, a field missing keeps its default.
module goggles::platform::updater;
import std::collections::list, std::math, libc;
import goggles::platform::longshot;

// ---------------------------------------------------------------------------------------------------------------------
// Versions (Zig std.SemanticVersion)
// ---------------------------------------------------------------------------------------------------------------------

<* A version "major.minor.patch[-pre][+build]" (Zig: std.SemanticVersion). Texts are views into the parsed text. *>
struct SemanticVersion
{
	ulong major;
	ulong minor;
	ulong patch;
	// "" with has_pre false: no pre-release part (Zig: null). The same for the build part.
	String pre;
	bool has_pre;
	String build;
	bool has_build;
}

// Zig's error.InvalidVersion and error.Overflow: the text isn't a semantic version.
excuse NOT_A_VERSION;

<*
 Zig's std.fmt.parseUnsigned(T, text, 10) for a T whose largest value is `max_value`: decimal digits, with single or
 repeated '_' allowed between them (not first or last); NOT_A_VERSION when it isn't such a number or exceeds max.
*>
fn ulong? parse_zig_unsigned(String text, ulong max_value) @local
{
	if (text.len == 0) return NOT_A_VERSION~;
	if (text[0] == '_' || text[^1] == '_') return NOT_A_VERSION~;
	ulong value = 0;
	foreach (character : text)
	{
		if (character == '_') continue;
		if (character < '0' || character > '9') return NOT_A_VERSION~;
		ulong digit = (ulong)(character - '0');
		if (value > (max_value - digit) / 10) return NOT_A_VERSION~;
		value = value * 10 + digit;
	}
	return value;
}

<* Zig's SemanticVersion.parseNum: no leading zero, then a usize (parseUnsigned, '_' allowed). *>
fn ulong? parse_version_number(String text) @local
{
	if (text.len > 1 && text[0] == '0') return NOT_A_VERSION~;
	return parse_zig_unsigned(text, ulong::max);
}

fn bool is_ascii_alphanumeric(char character) @local @inline
	=> (character >= '0' && character <= '9') || (character >= 'a' && character <= 'z') || (character >= 'A' && character <= 'Z');

<* Zig: the identifier checks of SemanticVersion.parse (non-empty, [0-9A-Za-z-]; numbers checked by parseNum). *>
fn void? check_version_identifiers(String identifiers, bool numbers_without_leading_zero) @local
{
	sz start = 0;
	for (sz index = 0; index <= identifiers.len; index++)
	{
		if (index < identifiers.len && identifiers[index] != '.') continue;
		String identifier = identifiers[start:index - start];
		start = index + 1;
		if (identifier.len == 0) return NOT_A_VERSION~;
		bool all_digits = true;
		foreach (character : identifier)
		{
			if (!is_ascii_alphanumeric(character) && character != '-') return NOT_A_VERSION~;
			if (character < '0' || character > '9') all_digits = false;
		}
		if (numbers_without_leading_zero && all_digits) parse_version_number(identifier)!;
	}
}

<* Zig: std.SemanticVersion.parse. *>
fn SemanticVersion? parse_semantic_version(String text)
{
	sz extra_index = text.len;
	foreach (index, character : text)
	{
		if (character == '-' || character == '+')
		{
			extra_index = index;
			break;
		}
	}
	String required = text[:extra_index];
	// exactly three dot-separated numbers
	String[3] parts;
	sz part_count = 0;
	sz start = 0;
	for (sz index = 0; index <= required.len; index++)
	{
		if (index < required.len && required[index] != '.') continue;
		if (part_count == 3) return NOT_A_VERSION~;
		parts[part_count++] = required[start:index - start];
		start = index + 1;
	}
	SemanticVersion version = { .major = parse_version_number(parts[0])! };
	if (part_count < 2) return NOT_A_VERSION~;
	version.minor = parse_version_number(parts[1])!;
	if (part_count < 3) return NOT_A_VERSION~;
	version.patch = parse_version_number(parts[2])!;
	if (extra_index == text.len) return version;

	// the optional pre-release or build parts
	String extra = text[extra_index..];
	if (extra[0] == '-')
	{
		sz build_index = extra.len;
		foreach (index, character : extra)
		{
			if (character == '+')
			{
				build_index = index;
				break;
			}
		}
		version.pre = extra[1:build_index - 1];
		version.has_pre = true;
		if (build_index < extra.len)
		{
			version.build = extra[build_index + 1..];
			version.has_build = true;
		}
	}
	else
	{
		version.build = extra[1..];
		version.has_build = true;
	}
	// https://semver.org/#spec-item-9 and -10: non-empty identifiers of [0-9A-Za-z-]; numbers without leading zeroes
	if (version.has_pre) check_version_identifiers(version.pre, true)!;
	if (version.has_build) check_version_identifiers(version.build, false)!;
	return version;
}

<* Zig's std.mem.order on bytes: -1, 0 or 1. *>
fn int compare_bytes(String first, String second) @local
{
	sz shorter = first.len < second.len ? first.len : second.len;
	for (sz index = 0; index < shorter; index++)
	{
		if (first[index] != second[index]) return first[index] < second[index] ? -1 : 1;
	}
	if (first.len == second.len) return 0;
	return first.len < second.len ? -1 : 1;
}

<* The next '.'-separated identifier of `text` from `*position`, or false when there is none left (Zig: splitScalar). *>
fn bool next_identifier(String text, sz* position, bool* finished, String* identifier) @local
{
	if (*finished) return false;
	sz start = *position;
	sz end = start;
	while (end < text.len && text[end] != '.') end++;
	*identifier = text[start:end - start];
	if (end >= text.len)
	{
		*finished = true;
	}
	else
	{
		*position = end + 1;
	}
	return true;
}

<* How `left` compares with `right`: -1 older, 0 equal, 1 newer (build parts don't count). Zig: SemanticVersion.order. *>
fn int compare_semantic_versions(SemanticVersion left, SemanticVersion right)
{
	if (left.major != right.major) return left.major < right.major ? -1 : 1;
	if (left.minor != right.minor) return left.minor < right.minor ? -1 : 1;
	if (left.patch != right.patch) return left.patch < right.patch ? -1 : 1;
	if (left.has_pre && !right.has_pre) return -1;
	if (!left.has_pre && !right.has_pre) return 0;
	if (!left.has_pre && right.has_pre) return 1;

	// pre-release identifiers, one by one until one differs
	sz left_position = 0;
	sz right_position = 0;
	bool left_finished = false;
	bool right_finished = false;
	while (true)
	{
		String left_identifier;
		String right_identifier;
		bool has_left = next_identifier(left.pre, &left_position, &left_finished, &left_identifier);
		bool has_right = next_identifier(right.pre, &right_position, &right_finished, &right_identifier);
		// a larger set of pre-release fields has a higher precedence than a smaller set
		if (!has_left && has_right) return -1;
		if (!has_left && !has_right) return 0;
		if (has_left && !has_right) return 1;

		ulong? left_number = parse_zig_unsigned(left_identifier, ulong::max);
		ulong? right_number = parse_zig_unsigned(right_identifier, ulong::max);
		bool left_is_number = @ok(left_number);
		bool right_is_number = @ok(right_number);
		// numeric identifiers always have lower precedence than non-numeric identifiers
		if (left_is_number && !right_is_number) return -1;
		if (!left_is_number && right_is_number) return 1;
		if (left_is_number && right_is_number)
		{
			ulong left_value = left_number!!;
			ulong right_value = right_number!!;
			if (left_value != right_value) return left_value < right_value ? -1 : 1;
		}
		else
		{
			int order = compare_bytes(left_identifier, right_identifier);
			if (order != 0) return order;
		}
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// GitHub's answer (Zig: GitHubRelease and GitHubAsset, read with std.json)
// ---------------------------------------------------------------------------------------------------------------------

<* One file of a release (Zig: GitHubAsset; a field GitHub didn't send keeps the default "" or 0). *>
struct GitHubAsset @private
{
	String name;
	String browser_download_url;
	ulong size;
}

<* The fields of GitHub's answer the updater uses (Zig: GitHubRelease). *>
struct GitHubRelease @private
{
	String tag_name;
	String html_url;
	bool draft;
	bool prerelease;
	GitHubAsset[] assets;
}

<*
 Whether `text` is a decimal number Zig's std.fmt.parseFloat would read: an optional sign, digits with at most one
 '.', and an optional exponent. (parseFloat also reads "inf", "nan", hexadecimal and '_'; see docs/api/updater.md.)
*>
fn bool looks_like_decimal_float(String text) @local
{
	sz index = 0;
	if (index < text.len && (text[index] == '+' || text[index] == '-')) index++;
	sz digits = 0;
	while (index < text.len && text[index] >= '0' && text[index] <= '9') { index++; digits++; }
	if (index < text.len && text[index] == '.')
	{
		index++;
		while (index < text.len && text[index] >= '0' && text[index] <= '9') { index++; digits++; }
	}
	if (digits == 0) return false;
	if (index < text.len && (text[index] == 'e' || text[index] == 'E'))
	{
		index++;
		if (index < text.len && (text[index] == '+' || text[index] == '-')) index++;
		sz exponent_digits = 0;
		while (index < text.len && text[index] >= '0' && text[index] <= '9') { index++; exponent_digits++; }
		if (exponent_digits == 0) return false;
	}
	return index == text.len;
}

<* Zig's sliceToInt float branch: a whole number from 0 to `max_value`, else BAD_RELEASE. *>
fn ulong? whole_number_from_float(double value, ulong max_value) @local
{
	// why: NaN fails the first test (NaN != NaN); +-infinity fails the range test
	if (math::round(value) != value) return BAD_RELEASE~;
	if (value < 0 || value >= (double)max_value + 1.0) return BAD_RELEASE~;
	return (ulong)value;
}

<*
 Zig's sliceToInt(T, text) for an unsigned T up to `max_value` (a JSON number's text, or a string): integer-looking
 text (no '.', 'e', 'E', and not "-0") through std.fmt.parseInt ('+'/'-' sign, '_' between digits), anything else
 as a float that must be whole.
*>
fn ulong? unsigned_from_text(String text, ulong max_value) @local
{
	bool looks_like_integer = text != "-0";
	foreach (character : text) if (character == '.' || character == 'e' || character == 'E') looks_like_integer = false;
	if (looks_like_integer)
	{
		if (text.len == 0) return BAD_RELEASE~;
		if (text[0] == '+')
		{
			ulong? value = parse_zig_unsigned(text[1..], max_value);
			if (catch value) return BAD_RELEASE~;
			return value;
		}
		if (text[0] == '-')
		{
			// why: a negative number fits an unsigned type only when it is 0 ("-00", "-0_0")
			ulong? magnitude = parse_zig_unsigned(text[1..], max_value);
			if (catch magnitude) return BAD_RELEASE~;
			if (magnitude != 0) return BAD_RELEASE~;
			return 0;
		}
		ulong? value = parse_zig_unsigned(text, max_value);
		if (catch value) return BAD_RELEASE~;
		return value;
	}
	if (!looks_like_decimal_float(text)) return BAD_RELEASE~;
	double value;
	@pool()
	{
		value = libc::strtod(text.zstr_tcopy(), null);
	};
	return whole_number_from_float(value, max_value);
}

<* A JSON value read as Zig reads an unsigned integer field (u8 or u64): a number, or a string holding one. *>
fn ulong? json_unsigned(JsonValue value, ulong max_value) @local
{
	switch (value.kind)
	{
		case INTEGER:
			if (value.integer < 0 || (ulong)value.integer > max_value) return BAD_RELEASE~;
			return (ulong)value.integer;
		case FLOAT:
			return whole_number_from_float(value.float_number, max_value);
		case NUMBER_STRING:
		case STRING:
			return unsigned_from_text(value.string, max_value);
		default:
			return BAD_RELEASE~;
	}
}

<* A JSON value read as Zig reads a `[]const u8` field: a string, or an array of byte values. *>
fn String? json_bytes(JsonValue value) @local
{
	switch (value.kind)
	{
		case STRING:
			return value.string;
		case ARRAY:
			char[] bytes = alloc::new_array(tmem, char, value.array.len());
			foreach (index, element : value.array.items) bytes[index] = (char)json_unsigned(element, char::max)!;
			return (String)bytes;
		default:
			return BAD_RELEASE~;
	}
}

fn bool? json_boolean(JsonValue value) @local
{
	if (value.kind != BOOL) return BAD_RELEASE~;
	return value.boolean;
}

<* Zig's struct parse: each known field once at most (a repeat is an error); unknown fields skipped. *>
fn GitHubAsset? github_asset_from_json(JsonValue value) @local
{
	if (value.kind != OBJECT) return BAD_RELEASE~;
	GitHubAsset asset;
	bool[3] seen;
	foreach (member : value.object.members)
	{
		switch (member.name)
		{
			case "name":
				if (seen[0]) return BAD_RELEASE~;
				seen[0] = true;
				asset.name = json_bytes(member.value)!;
			case "browser_download_url":
				if (seen[1]) return BAD_RELEASE~;
				seen[1] = true;
				asset.browser_download_url = json_bytes(member.value)!;
			case "size":
				if (seen[2]) return BAD_RELEASE~;
				seen[2] = true;
				asset.size = json_unsigned(member.value, ulong::max)!;
		}
	}
	return asset;
}

<*
 GitHub's answer as Zig's parseFromSliceLeaky(GitHubRelease, .ignore_unknown_fields = true) read it; BAD_RELEASE
 when Zig refused it. Everything is in scratch memory (`tmem`): call it inside a `@pool()`.
*>
fn GitHubRelease? parse_github_release(String json) @private
{
	JsonValue? document = longshot::parse_json(tmem, json);
	if (catch document) return BAD_RELEASE~;
	if (document.kind != OBJECT) return BAD_RELEASE~;
	GitHubRelease release;
	bool[5] seen;
	foreach (member : document.object.members)
	{
		switch (member.name)
		{
			case "tag_name":
				if (seen[0]) return BAD_RELEASE~;
				seen[0] = true;
				release.tag_name = json_bytes(member.value)!;
			case "html_url":
				if (seen[1]) return BAD_RELEASE~;
				seen[1] = true;
				release.html_url = json_bytes(member.value)!;
			case "draft":
				if (seen[2]) return BAD_RELEASE~;
				seen[2] = true;
				release.draft = json_boolean(member.value)!;
			case "prerelease":
				if (seen[3]) return BAD_RELEASE~;
				seen[3] = true;
				release.prerelease = json_boolean(member.value)!;
			case "assets":
				if (seen[4]) return BAD_RELEASE~;
				seen[4] = true;
				if (member.value.kind != ARRAY) return BAD_RELEASE~;
				GitHubAsset[] assets = alloc::new_array(tmem, GitHubAsset, member.value.array.len());
				foreach (index, element : member.value.array.items) assets[index] = github_asset_from_json(element)!;
				release.assets = assets;
		}
	}
	return release;
}
