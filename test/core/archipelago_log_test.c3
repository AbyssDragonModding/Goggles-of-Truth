// Tests for goggles::core::archipelago_log (src/core/archipelago_log.c3): the Archipelago server log's lines and
// kinds, as the window's Archipelago tab writes them for the in-game overlay and the overlay reads them back.
module goggles::tests::core::archipelago_log_test;
import goggles::core::archipelago_log;

fn void the_clients_kind_numbers_follow_its_header() @test
{
	// goggles_archipelago.h's goggles_ap_log_kind
	assert(archipelago_log::kind_of_client_number(0) == CLIENT);
	assert(archipelago_log::kind_of_client_number(2) == CHAT);
	assert(archipelago_log::kind_of_client_number(3) == ITEM_SENT);
	assert(archipelago_log::kind_of_client_number(4) == ITEM_RECEIVED);
	assert(archipelago_log::kind_of_client_number(7) == HINT);
	// a newer client's kind this build doesn't know: shown as the server's
	assert(archipelago_log::kind_of_client_number(99) == SERVER);
	assert(archipelago_log::kind_of_client_number(-1) == SERVER);
}

fn void the_overlays_file_keeps_the_last_lines_with_their_kinds() @test => @pool()
{
	LogLine[] lines = {
		{ "Joining 127.0.0.1:38281 as Link...", INFO },
		{ "Connected as your slot", CLIENT },
		{ "Zelda: hello\nsecond line", CHAT },
		{ "You found Malon's Hookshot", ITEM_SENT },
	};
	// the last three only; a line break in a chat line stays on its line
	String text = archipelago_log::file_text(tmem, lines, 3);
	assert(text == "client\tConnected as your slot\nchat\tZelda: hello second line\nsent\tYou found Malon's Hookshot\n", "%s", text);
	LogLine[] read_back = archipelago_log::parse_file_text(tmem, text);
	assert(read_back.len == 3);
	foreach (index, line : read_back) assert(line.kind == lines[index + 1].kind);
	assert(read_back[1].text == "Zelda: hello second line");
	// more room than lines: all of them
	assert(archipelago_log::parse_file_text(tmem, archipelago_log::file_text(tmem, lines, 100)).len == 4);
}

fn void a_line_without_a_known_kind_is_the_windows_own() @test => @pool()
{
	// from before the kinds, or a tab inside the text
	LogLine plain = archipelago_log::parse_file_line("Items: Hookshot arrived in the game.");
	assert(plain.kind == INFO && plain.text == "Items: Hookshot arrived in the game.");
	LogLine tabbed = archipelago_log::parse_file_line("Seed\tmaybe");
	assert(tabbed.kind == INFO && tabbed.text == "Seed\tmaybe");
	LogLine error = archipelago_log::parse_file_line("error\tSeed: making it failed.");
	assert(error.kind == ERROR && error.text == "Seed: making it failed.");
	// empty lines are dropped, Windows line ends too
	assert(archipelago_log::parse_file_text(tmem, "\r\n\nhint\tHint: x\r\n").len == 1);
}
