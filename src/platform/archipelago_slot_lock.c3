// Who is joined to an Archipelago room as which slot right now: the window's Archipelago tab or the in-game overlay.
// The two must never be joined as the same slot at once (the server would drop one of them again and again, and
// both would send the same checks and hand the game the same items).
//
// A small file in the randomizer's folder, `archipelago/slot_in_use.toml` (next to last_room.toml), holds the
// holder that is joined: which program (window or overlay), its process id, the server and slot, and when it last
// said it was still there (its heartbeat, written every HEARTBEAT_INTERVAL_MS while it stays joined). A holder that
// stops writing it (closed, crashed, the game quit) is forgotten after STALE_AFTER_MS, so a crash never locks a slot
// for good.
//
// How a holder joins, so two that press Connect at the same moment never both stay joined:
//   1. it reads the file: another holder's fresh claim on the same server and slot refuses (`blocks`);
//   2. it writes its own claim, and joins;
//   3. at every heartbeat it reads the file first: when the claim there is no longer its own (another holder wrote
//      over it at the same moment), it leaves the room (`lost_to_other`). The last writer keeps the slot.
// Leaving deletes the file only when the claim in it is the leaver's own.
module goggles::platform::archipelago_slot_lock;
import goggles::core::fs, goggles::formats::toml;

<* The lock's file, in the randomizer's `archipelago` folder (where last_room.toml is). *>
const String LOCK_FILE_NAME = "slot_in_use.toml";
<* The randomizer's folder's subfolder the room files live in. *>
const String ARCHIPELAGO_FOLDER_NAME = "archipelago";
<* How often a joined holder writes its heartbeat. *>
const long HEARTBEAT_INTERVAL_MS = 2_000;
<* A claim whose heartbeat is older than this is a holder that went away (closed or crashed): it holds nothing. *>
const long STALE_AFTER_MS = 12_000;

<* The two programs that can join a room. *>
enum SlotHolderKind : char (String tag, String display_name)
{
	WINDOW { "window", "the randomizer window's Archipelago tab" },
	OVERLAY { "overlay", "the in-game overlay" },
}

<* One holder: a program, and which running copy of it. *>
struct SlotHolder
{
	SlotHolderKind kind;
	uint process_id;
}

<* A claim on a slot, as the lock file holds it. *>
struct SlotClaim
{
	SlotHolder holder;
	String server;
	String slot_name;
	<* the holder's last heartbeat, milliseconds of the wall clock *>
	long heartbeat_ms;
}

<* This running program as a holder of `kind`. *>
fn SlotHolder this_program(SlotHolderKind kind) => { .kind = kind, .process_id = own_process_id() };

<* The lock file's path for the randomizer folder `app_folder`, in `allocator`. *>
fn String lock_path(Allocator allocator, String app_folder) => @pool()
{
	return fs::join(allocator, fs::join(tmem, app_folder, ARCHIPELAGO_FOLDER_NAME), LOCK_FILE_NAME);
}

<* Wall-clock milliseconds, as heartbeats are written. *>
fn long now_ms(int128 now_nanoseconds) => (long)(now_nanoseconds / 1_000_000);

<* The same room address: compared without case and surrounding spaces ("Archipelago.gg:38281" is archipelago.gg:38281). *>
fn bool same_server(String a, String b) => @pool()
{
	return a.trim().to_lower_copy(tmem) == b.trim().to_lower_copy(tmem);
}

<* The same slot: slot names are compared as the server does (case matters there) without surrounding spaces. *>
fn bool same_slot(SlotClaim claim, String server, String slot_name)
{
	return same_server(claim.server, server) && claim.slot_name.trim() == slot_name.trim();
}

fn bool SlotHolder.same(self, SlotHolder other) => self.kind == other.kind && self.process_id == other.process_id;

<* The claim still counts: its holder wrote a heartbeat recently. *>
fn bool SlotClaim.is_fresh(self, long now) => now - self.heartbeat_ms < STALE_AFTER_MS;

<*
 Step 1 of joining: true when `found` (the file's claim) stops `me` joining `server` as `slot_name`: another holder's
 fresh claim on the same slot.
*>
fn bool blocks(SlotClaim found, SlotHolder me, String server, String slot_name, long now)
{
	if (found.holder.same(me)) return false;
	if (!found.is_fresh(now)) return false;
	return same_slot(found, server, slot_name);
}

<*
 Step 3: true when the claim in the file (`found`; `has_found` false when there is no file) is no longer `me`'s: a
 fresh claim of another holder wrote over it. A missing or stale file is not lost: the heartbeat writes it again.
*>
fn bool lost_to_other(bool has_found, SlotClaim found, SlotHolder me, long now)
{
	if (!has_found) return false;
	if (found.holder.same(me)) return false;
	return found.is_fresh(now);
}

<* The lock file's text for `claim`, in `allocator`. *>
fn String claim_text(Allocator allocator, SlotClaim claim) => @pool()
{
	DString text;
	text.tinit();
	text.append("# Who is joined to an Archipelago room as which slot (Goggles of Truth). Deleted when they leave;\n");
	text.append("# a claim not refreshed for a few seconds is ignored (its program closed).\n");
	text.appendf("holder = \"%s\"\n", claim.holder.kind.tag);
	text.appendf("process_id = %d\n", claim.holder.process_id);
	text.append("server = ");
	append_toml_string(&text, claim.server.trim());
	text.append("\nslot_name = ");
	append_toml_string(&text, claim.slot_name.trim());
	text.appendf("\nheartbeat_ms = %d\n", claim.heartbeat_ms);
	return text.copy_str(allocator);
}

fn void append_toml_string(DString* out, String text) @local
{
	out.append_char('"');
	foreach (c : text)
	{
		if (c == '"' || c == '\\') out.append_char('\\');
		if (c >= 0x20) out.append_char(c);
	}
	out.append_char('"');
}

<* The file isn't a claim this program can read. *>
excuse NOT_A_CLAIM;

<* The claim in the lock file's `text`, its texts in `allocator`. Faults: NOT_A_CLAIM. *>
fn SlotClaim? claim_from(Allocator allocator, String text)
{
	toml::Document? document = toml::parse(allocator, text);
	if (catch document) return NOT_A_CLAIM~;
	toml::Table*? table = document.table("");
	if (catch table) return NOT_A_CLAIM~;
	SlotClaim claim;
	bool has_holder;
	bool has_heartbeat;
	if (try holder = table.get("holder"))
	{
		if (holder.kind == STRING)
		{
			foreach (kind : SlotHolderKind::values)
			{
				if (kind.tag != holder.string) continue;
				claim.holder.kind = kind;
				has_holder = true;
			}
		}
	}
	if (try process_id = table.get("process_id")) if (process_id.kind == INT) claim.holder.process_id = (uint)process_id.integer;
	if (try server = table.get("server")) if (server.kind == STRING) claim.server = server.string.copy(allocator);
	if (try slot_name = table.get("slot_name")) if (slot_name.kind == STRING) claim.slot_name = slot_name.string.copy(allocator);
	if (try heartbeat = table.get("heartbeat_ms"))
	{
		if (heartbeat.kind == INT)
		{
			claim.heartbeat_ms = heartbeat.integer;
			has_heartbeat = true;
		}
	}
	if (!has_holder || !has_heartbeat) return NOT_A_CLAIM~;
	return claim;
}

<* The claim in `app_folder`'s lock file, in `allocator`. Faults: NOT_FOUND (no file, or one being replaced right now), NOT_A_CLAIM. *>
fn SlotClaim? read_claim(Allocator allocator, String app_folder) => @pool()
{
	char[]? bytes = fs::read_all(tmem, lock_path(tmem, app_folder));
	if (catch bytes) return NOT_FOUND~;
	return claim_from(allocator, (String)bytes);
}

<* Writes `claim` into `app_folder`'s lock file (making the folder). *>
fn void? write_claim(String app_folder, SlotClaim claim) => @pool()
{
	String folder = fs::join(tmem, app_folder, ARCHIPELAGO_FOLDER_NAME);
	fs::make_path(folder)!;
	fs::write_atomic(fs::join(tmem, folder, LOCK_FILE_NAME), claim_text(tmem, claim))!;
}

<* Deletes `app_folder`'s lock file when the claim in it is `me`'s (another holder's is never removed). *>
fn void release(String app_folder, SlotHolder me) => @pool()
{
	SlotClaim? found = read_claim(tmem, app_folder);
	if (catch found) return;
	if (!found.holder.same(me)) return;
	(void)fs::delete_file(lock_path(tmem, app_folder));
}

// ------------------------------------------------------------------------------------------- this process's id

extern fn uint win32_current_process_id() @cname("GetCurrentProcessId") @local @feat(WIN32);
extern fn CInt posix_getpid() @cname("getpid") @local @feat(!WIN32);

<* This program's process id (the lock tells two running copies apart by it). *>
fn uint own_process_id()
{
	$if env::WIN32:
		return win32_current_process_id();
	$else
		return (uint)posix_getpid();
	$endif
}
