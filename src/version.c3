// The randomizer's name and versions (Zig src/version.zig).
//
// RELEASE_VERSION is the release (shown in the window, settings.txt, and the spoiler log). Zig: `version`.
//
// LOGIC_VERSION is what goes into every seed's random stream instead (with the seed number and the settings
// string): the same three always place every item, price, hint and starting item the same way. It only changes when
// a release changes where items go for the same seed and settings string: the fill, the logic, the item pool, the
// hints, the settings string's format, or anything else that reads the seed's random stream. A release that only
// fixes how the mod is patched (a cutscene, a softlock, a text) keeps it, so a seed made with an earlier release can
// be made again with the fix (the window's "Rebuild Seed") and its saves still fit. Zig: `placement_version`.
//
// Keep it equal to the release that last changed placements. To check a change, make a few seeds with
// `goggles_cli generate ... --dump-placement <file.json>` before and after it: the files must be the same, or
// LOGIC_VERSION must become the new release. During the C3 rewrite it stays equal to the Zig reference's
// placement_version, so seeds match the baseline corpus (docs/BASELINE.md) byte for byte.
module goggles::version;

const String RELEASE_VERSION = "0.8.9";
<* The release whose placements this one makes (see above). *>
const String LOGIC_VERSION = "0.8.8";
<* an OoT (2026 remake) randomizer mod. Zig: `name`. *>
const String RANDOMIZER_NAME = "Goggles of Truth Randomizer";

// why: a logic version is always a release that already exists, so it can't be newer than this one
$assert @semantic_version_order(LOGIC_VERSION, RELEASE_VERSION) <= 0 : "LOGIC_VERSION is newer than RELEASE_VERSION";

// --------------------------------------------------------------------------------- compile-time version checks

<*
 The number at `$part_index` (0: major, 1: minor, 2: patch) of a "Major.Minor.Patch" version, at compile time.
 Anything other than three dot-separated decimal numbers stops the build.
*>
macro long @semantic_version_part($version_text, $part_index) @const
{
	long $part_value = 0;
	int $dots_seen = 0;
	int $digits_in_current_part = 0;
	$foreach $character : $version_text:
		$if $character == '.':
			$if $digits_in_current_part == 0:
				$error "a version must be Major.Minor.Patch (an empty part)";
			$endif
			$dots_seen++;
			$digits_in_current_part = 0;
		$else
			$if $character < '0' || $character > '9':
				$error "a version must be Major.Minor.Patch (only digits and dots)";
			$endif
			$if $dots_seen == $part_index:
				$part_value = $part_value * 10 + ($character - '0');
			$endif
			$digits_in_current_part++;
		$endif
	$endforeach
	$if $dots_seen != 2 || $digits_in_current_part == 0:
		$error "a version must be Major.Minor.Patch (three parts)";
	$endif
	return $part_value;
}

<*
 How two "Major.Minor.Patch" versions compare, at compile time: -1 when `$left` is older, 0 when equal, 1 when newer
 (Zig std.SemanticVersion.order, without pre-release or build parts, which the randomizer's versions never have).
*>
macro int @semantic_version_order($left, $right) @const
{
	$for var $part_index = 0; $part_index < 3; $part_index++:
		$if @semantic_version_part($left, $part_index) < @semantic_version_part($right, $part_index):
			return -1;
		$endif
		$if @semantic_version_part($left, $part_index) > @semantic_version_part($right, $part_index):
			return 1;
		$endif
	$endfor
	return 0;
}
