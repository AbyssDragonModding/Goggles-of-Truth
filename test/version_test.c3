// Tests for goggles::version (src/version.c3).
module goggles::tests::version @test;
import goggles::version;

fn void logic_version_is_the_first_release_with_these_placements()
{
	// why: LOGIC_VERSION goes into every seed's random stream. It was the Zig reference's placement_version (0.8.8)
	// until parity was reached; 0.9.0 changed the placements, so it is 0.9.0 (a change here changes every seed)
	assert(version::LOGIC_VERSION == "0.9.0");
}

fn void release_and_name_match_the_spoiler_log_header()
{
	// the first line of every spoiler.txt and settings.txt is "<name> <release>"
	assert(version::RANDOMIZER_NAME == "Goggles of Truth Randomizer");
	assert(version::RELEASE_VERSION == "0.9.2");
}

fn void semantic_versions_compare_by_number_not_by_text()
{
	$assert version::@semantic_version_order("0.8.10", "0.8.9") == 1;
	$assert version::@semantic_version_order("0.8.9", "0.8.10") == -1;
	$assert version::@semantic_version_order("1.0.0", "0.99.99") == 1;
	$assert version::@semantic_version_order("0.8.8", "0.8.8") == 0;
	$assert version::@semantic_version_part("12.34.56", 1) == 34;
}
