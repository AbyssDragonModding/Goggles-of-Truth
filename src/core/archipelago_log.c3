// The Archipelago server log as the window's Archipelago tab keeps it and the in-game overlay's Archipelago window
// shows it: each line with its kind (chat, an item sent or received, the server, an error...), so the overlay can
// colour them. The tab writes the log's last lines into the seed's folder (platform/overlayinstall's
// ARCHIPELAGO_LOG_FILE_NAME), one line each as "<kind tag><TAB><text>"; the overlay reads the file back. A line without
// a known tag (a file from before 0.9.0's kinds) is an INFO line with its whole text.
//
// Plain data, no network: in every build (the overlay is built without the Archipelago client).
module goggles::core::archipelago_log;
import std::collections::list;

enum LogKind : char (String tag)
{
	<* the window's own lines: what the tab did (joining, the seed, checks sent, items handed to the game) *>
	INFO { "info" },
	<* something went wrong (the room refused the slot, a seed or file that couldn't be made) *>
	ERROR { "error" },
	<* the Archipelago client's own lines: connecting, the connection's state *>
	CLIENT { "client" },
	<* the server's plain messages: players joining and leaving, releases, goals, countdowns *>
	SERVER { "server" },
	<* a player's or the server's chat *>
	CHAT { "chat" },
	<* this player found another player's item *>
	ITEM_SENT { "sent" },
	<* another player found one of this player's items *>
	ITEM_RECEIVED { "received" },
	<* this player found one of their own items *>
	ITEM_OWN { "own" },
	<* an item between two other players *>
	ITEM_OTHER { "other" },
	<* a hint *>
	HINT { "hint" },
}

<* The client's kind numbers (goggles_archipelago.h's goggles_ap_log_kind), in its order. *>
const LogKind[*] CLIENT_KINDS = { CLIENT, SERVER, CHAT, ITEM_SENT, ITEM_RECEIVED, ITEM_OWN, ITEM_OTHER, HINT };

<* The kind of the client's kind number `number` (an unknown one is the server's). *>
fn LogKind kind_of_client_number(int number)
{
	if (number < 0 || number >= CLIENT_KINDS.len) return SERVER;
	return CLIENT_KINDS[number];
}

<* One line of the log: its text and kind. *>
struct LogLine
{
	String text;
	LogKind kind;
}

<* The kind whose tag is `tag`, or NO_SUCH_KIND. *>
fn LogKind? kind_of_tag(String tag)
{
	foreach (kind : LogKind::values) if (kind.tag == tag) return kind;
	return NO_SUCH_KIND~;
}

excuse NO_SUCH_KIND;

<*
 The log file's text for `lines` (oldest first): the last `limit` of them, one per line as "<tag><TAB><text>"; a line
 break or tab in a text (a chat line) becomes a space, so each stays one line. In `allocator`.
*>
fn String file_text(Allocator allocator, LogLine[] lines, usz limit) => @pool()
{
	DString text;
	text.tinit();
	usz first = lines.len > limit ? lines.len - limit : 0;
	foreach (line : lines[first..])
	{
		text.append(line.kind.tag);
		text.append_char('\t');
		foreach (c : line.text) text.append_char(c == '\n' || c == '\r' || c == '\t' ? ' ' : c);
		text.append_char('\n');
	}
	return text.copy_str(allocator);
}

<* One line of the log file (without its line break) as a LogLine; its text is a slice of `line`. *>
fn LogLine parse_file_line(String line)
{
	sz? tab_at = line.index_of_char('\t');
	if (try tab_at)
	{
		if (try kind = kind_of_tag(line[:tab_at])) return { .text = line[tab_at + 1..], .kind = kind };
	}
	return { .text = line, .kind = INFO };
}

<* The lines of a log file's `text` (empty ones dropped), oldest first; texts copied into `allocator`. *>
fn LogLine[] parse_file_text(Allocator allocator, String text) => @pool()
{
	List{LogLine} lines;
	lines.tinit();
	foreach (raw_line : text.tsplit("\n"))
	{
		LogLine line = parse_file_line(raw_line.trim_right("\r"));
		if (line.text.len == 0) continue;
		lines.push({ .text = line.text.copy(allocator), .kind = line.kind });
	}
	LogLine[] kept = alloc::new_array(allocator, LogLine, (usz)lines.len());
	foreach (usz index, line : lines) kept[index] = line;
	return kept;
}
