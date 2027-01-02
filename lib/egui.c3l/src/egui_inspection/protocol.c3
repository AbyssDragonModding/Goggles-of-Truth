<*
 Request/response wire protocol for inspecting a running egui app (Rust: `egui_inspection::protocol`).

 Shared between an egui peer (a live `eframe` app running `InspectionPlugin`) and
 an external inspector (the `egui_mcp` server, or any other compatible tool).

 Every connection opens with a fixed binary handshake — `PROTOCOL_MAGIC` (4 bytes) plus
 `PROTOCOL_VERSION` (4 big-endian bytes), written by the peer when a client connects — so
 the client can reject a non-inspection or incompatible peer before decoding any
 `MessagePack`. After the handshake the inspector sends `Request`s and the peer replies
 with exactly one `Response` each.

 Messages are framed as a 4-byte big-endian length followed by a `MessagePack`-encoded body
 (Rust: `rmp-serde`; here `msgpack.c3`, byte-compatible). Transport-neutral: the same framing works on TCP and any
 byte stream.

 Living in its own module (rather than `egui_mcp`) lets eframe pull the protocol + plugin
 in without depending on the MCP server, and lets external tools depend on the protocol
 types directly.
*>
module egui_inspection;
import egui, emath, std::collections::list, std::io;

<*
 Wire-protocol version, sent in the connection handshake (see `write_handshake`).

 Bump on any non-additive change to `Request` / `Response`.
*>
const uint PROTOCOL_VERSION = 1;

<* Magic bytes that open every connection, identifying the egui inspection protocol. *>
const char[4] PROTOCOL_MAGIC = "eins";

<* Hard cap on a single framed message. Matches the sanity limit enforced by both ends. *>
const usz MAX_MESSAGE_BYTES = 256 * 1024 * 1024; // 256 MiB

<* `decode_frame_len`: the declared length exceeds `MAX_MESSAGE_BYTES` (Rust: `InvalidData`, "message too large"). *>
excuse MESSAGE_TOO_LARGE;
<* `decode_handshake`: not an egui_inspection peer (bad handshake magic) (Rust: `InvalidData`). *>
excuse BAD_HANDSHAKE;

<* Which `Request` this is (Rust: the variants of `enum Request`). *>
enum RequestKind : char
{
	<* Read the peer's label. Reply: `ResponseKind.INFO`. *>
	GET_INFO,
	<*
	 Read the current AccessKit tree. Reply: `ResponseKind.TREE`.
	 Servicing this triggers one repaint so the reply reflects the current frame.
	*>
	GET_TREE,
	<*
	 Capture the current framebuffer as PNG. Reply: `ResponseKind.SCREENSHOT`.

	 The peer issues a `ViewportCommand` screenshot and replies once the
	 callback delivers the pixels (one extra frame).

	 `pixels_per_point` is the requested output resolution in pixels per logical point: the
	 captured framebuffer (native resolution = the app's `pixels_per_point` px per point) is
	 downscaled to this many px per point before encoding. `1.0` yields a logical-point-sized
	 image so screenshot pixels align with the logical coordinates used everywhere else. Never
	 upscaled beyond native, so values above the app's `pixels_per_point` have no effect.
	 None (`has_pixels_per_point == false`) captures at the framebuffer's native resolution, with no downscaling.
	*>
	GET_SCREENSHOT,
	<*
	 Inject raw egui input events and run a frame. Reply: `ResponseKind.DONE`, returned only
	 *after* the events have been applied by a frame — so a subsequent `GET_TREE`
	 observes their effect. This is the single channel for all interaction
	 (click / hover / drag / scroll / type / keypress): the inspector synthesizes the
	 appropriate `egui::Event`s and sends them here.
	*>
	APPLY_EVENTS,
	<*
	 Resize the peer's viewport to the given logical-point dimensions
	 (via `viewport_command::inner_size`). Reply: `ResponseKind.DONE`. This is the one
	 action that isn't expressible as an `egui::Event`.
	*>
	RESIZE,
	<*
	 Wait until the app goes idle, then reply `ResponseKind.SETTLED`.

	 Will wait for at most `max_steps`.
	*>
	SETTLE,
}

<*
 Sent inspector → peer. The peer replies with exactly one `Response` (Rust: `enum Request`).
 The fields used depend on `kind`; build one with `request::...`. Owns its events (see `Request.free`).
*>
struct Request
{
	RequestKind kind;
	<* GET_SCREENSHOT: is `pixels_per_point` set (Rust: `Option<f32>`). *>
	bool has_pixels_per_point;
	<* GET_SCREENSHOT: the requested output resolution in pixels per logical point. *>
	float pixels_per_point;
	<* APPLY_EVENTS: the events (owned, texts made with `allocator`). *>
	List{Event} events;
	<* RESIZE: logical-point width. *>
	uint width;
	<* RESIZE: logical-point height. *>
	uint height;
	<* SETTLE: the most frames to wait. *>
	ulong max_steps;
	<* The allocator of the event texts (zero: `mem`). *>
	Allocator allocator;
}

<* Release the events and their texts, with the allocator they were made with. *>
fn void Request.free(&self)
{
	Allocator allocator = self.allocator ?: mem;
	foreach (&e : self.events) e.free(allocator);
	self.events.free();
	*self = {};
}

<* A deep copy, its event texts made with `allocator` (Rust: `Clone`). *>
fn Request Request.clone(&self, Allocator allocator = mem)
{
	Request out = *self;
	out.events = {};
	out.allocator = allocator;
	if (self.kind == APPLY_EVENTS)
	{
		out.events.init(allocator);
		foreach (&e : self.events) out.events.push(clone_event(allocator, e));
	}
	return out;
}

<*
 Write as MessagePack (Rust: `<Request as Serialize>` with `rmp-serde`).
 @return? INVALID_DATA : "for an event the protocol can't carry"
*>
fn void? Request.serialize(&self, MsgpackWriter* w)
{
	switch (self.kind)
	{
		case GET_INFO: w.write_unit_variant("GetInfo");
		case GET_TREE: w.write_unit_variant("GetTree");
		case GET_SCREENSHOT:
			w.begin_variant("GetScreenshot");
			w.begin_struct(1);
			if (self.has_pixels_per_point)
			{
				w.write_f32(self.pixels_per_point);
			}
			else
			{
				w.write_nil();
			}
		case APPLY_EVENTS:
			w.begin_variant("ApplyEvents");
			w.begin_struct(1);
			w.write_array_len((usz)self.events.len());
			foreach (&e : self.events) write_event(w, e)!;
		case RESIZE:
			w.begin_variant("Resize");
			w.begin_struct(2);
			w.write_uint(self.width);
			w.write_uint(self.height);
		case SETTLE:
			w.begin_variant("Settle");
			w.begin_struct(1);
			w.write_uint(self.max_steps);
	}
}

<*
 Read from MessagePack (Rust: `<Request as Deserialize>` with `rmp-serde`), event texts made with `allocator`.
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn void? Request.deserialize(&self, MsgpackReader* r, Allocator allocator = mem)
{
	*self = {};
	bool payload;
	String name = r.read_variant(&payload)!;
	if (!payload)
	{
		switch (name)
		{
			case "GetInfo": self.kind = GET_INFO;
			case "GetTree": self.kind = GET_TREE;
			default: return INVALID_DATA~;
		}
		return;
	}
	switch (name)
	{
		case "GetScreenshot":
			self.kind = GET_SCREENSHOT;
			StructReader s = r.begin_struct({ "pixels_per_point" })!;
			s.field()!;
			if (!r.read_nil())
			{
				self.has_pixels_per_point = true;
				self.pixels_per_point = (float)r.read_float()!;
			}
		case "ApplyEvents":
			self.kind = APPLY_EVENTS;
			StructReader s = r.begin_struct({ "events" })!;
			s.field()!;
			usz n = r.read_array_len()!;
			self.allocator = allocator;
			self.events.init(allocator);
			defer catch self.free();
			for (usz i = 0; i < n; i++) self.events.push(read_event(allocator, r)!);
		case "Resize":
			self.kind = RESIZE;
			StructReader s = r.begin_struct({ "width", "height" })!;
			s.field()!;
			ulong w = r.read_uint()!;
			s.field()!;
			ulong h = r.read_uint()!;
			if (w > 0xFFFF_FFFF || h > 0xFFFF_FFFF) return INVALID_DATA~;
			self.width = (uint)w;
			self.height = (uint)h;
		case "Settle":
			self.kind = SETTLE;
			StructReader s = r.begin_struct({ "max_steps" })!;
			s.field()!;
			self.max_steps = r.read_uint()!;
		default:
			return INVALID_DATA~;
	}
}

<* Constructors of `Request` (Rust: `Request::...`). *>
module egui_inspection::request;
import egui_inspection, egui, std::collections::list;

<* Rust: `Request::GetInfo`. *>
fn Request get_info() => { .kind = GET_INFO };
<* Rust: `Request::GetTree`. *>
fn Request get_tree() => { .kind = GET_TREE };
<* At native resolution. Rust: `Request::GetScreenshot { pixels_per_point: None }`. *>
fn Request get_screenshot() => { .kind = GET_SCREENSHOT };
<* Downscaled to `pixels_per_point`. Rust: `Request::GetScreenshot { pixels_per_point: Some(..) }`. *>
fn Request get_screenshot_scaled(float pixels_per_point) => { .kind = GET_SCREENSHOT, .has_pixels_per_point = true, .pixels_per_point = pixels_per_point };
<* Copies the events (texts with `allocator`). Rust: `Request::ApplyEvents`. *>
fn Request apply_events(Event[] events, Allocator allocator = mem)
{
	Request r = { .kind = APPLY_EVENTS };
	r.allocator = allocator;
	r.events.init(allocator);
	foreach (&e : events) r.events.push(egui_inspection::clone_event(allocator, e));
	return r;
}
<* Rust: `Request::Resize`. *>
fn Request resize(uint width, uint height) => { .kind = RESIZE, .width = width, .height = height };
<* Rust: `Request::Settle`. *>
fn Request settle(ulong max_steps) => { .kind = SETTLE, .max_steps = max_steps };

module egui_inspection;
import egui, accesskit, std::collections::list, std::io;

<* Which `Response` this is (Rust: the variants of `enum Response`). *>
enum ResponseKind : char
{
	<* Reply to `RequestKind.GET_INFO`. *>
	INFO,
	<* Reply to `RequestKind.GET_TREE`. *>
	TREE,
	<* Reply to `RequestKind.GET_SCREENSHOT`. *>
	SCREENSHOT,
	<*
	 Reply to `RequestKind.APPLY_EVENTS` / `RequestKind.RESIZE` — the action was *executed*
	 (not merely received): the events were processed by a frame, or the resize dispatched.
	*>
	DONE,
	<* Reply to `RequestKind.SETTLE`. *>
	SETTLED,
	<* The peer failed to service the request (recoverable; the connection stays open). *>
	ERROR,
}

<*
 Sent peer → inspector, exactly one per `Request` (Rust: `enum Response`).
 The fields used depend on `kind`; build one with `response::...`. Owns its strings and bytes (see `Response.free`).
*>
struct Response
{
	ResponseKind kind;
	<* INFO: is `label` set (Rust: `Option<String>`). *>
	bool has_label;
	<* INFO: human-readable identifier (app name), if the peer set one. *>
	String label;
	<* INFO: egui version string (e.g. `"0.31.0"`). *>
	String egui_version;
	<* TREE: monotonically increasing frame counter. *>
	ulong step;
	<*
	 TREE: `physical_pixel = logical_point * pixels_per_point`. AccessKit bounds are in
	 logical coords; a screenshot is in physical pixels — multiply to align them.
	*>
	float pixels_per_point;
	<*
	 TREE: the current full AccessKit tree (Rust: `Option<accesskit::TreeUpdate>`), kept in its MessagePack
	 encoding (`accesskit::TreeUpdate.to_msgpack`); `Response.accesskit_tree` decodes it.
	 egui rebuilds the complete node set every pass, so this is a full snapshot, not an incremental update.
	 Empty (None) if AccessKit hasn't produced a tree yet.
	*>
	char[] accesskit;
	<* SCREENSHOT: the PNG. *>
	EncodedPng screenshot;
	<* SETTLED: did we settle within `max_steps`? *>
	bool settled;
	<* SETTLED: how many frames did we run until we settled? *>
	ulong steps;
	<* ERROR: what went wrong. *>
	String message;
	<* The allocator of the strings and `accesskit` (zero: `mem`); `screenshot` remembers its own. *>
	Allocator allocator;
}

<* Release the strings and bytes, with the allocators they were made with. *>
fn void Response.free(&self)
{
	Allocator allocator = self.allocator ?: mem;
	if (self.label.ptr) alloc::free(allocator, self.label.ptr);
	if (self.egui_version.ptr) alloc::free(allocator, self.egui_version.ptr);
	if (self.accesskit.ptr) alloc::free(allocator, self.accesskit.ptr);
	if (self.message.ptr) alloc::free(allocator, self.message.ptr);
	self.screenshot.free();
	*self = {};
}

<*
 The AccessKit tree of a TREE reply, decoded (allocated with `allocator`; free it with `TreeUpdate.free`).
 @return? NOT_FOUND : "if the reply has no tree"
 @return? INVALID_DATA : "if the tree is not a valid encoding"
*>
fn AccessKitTreeUpdate? Response.accesskit_tree(&self, Allocator allocator = mem)
{
	if (self.kind != TREE || !self.accesskit.len) return NOT_FOUND~;
	return accesskit::tree_update_from_msgpack(self.accesskit, allocator: allocator) ?? INVALID_DATA~;
}

<* Write as MessagePack (Rust: `<Response as Serialize>` with `rmp-serde`). *>
fn void? Response.serialize(&self, MsgpackWriter* w)
{
	switch (self.kind)
	{
		case INFO:
			w.begin_variant("Info");
			w.begin_struct(2);
			if (self.has_label)
			{
				w.write_str(self.label);
			}
			else
			{
				w.write_nil();
			}
			w.write_str(self.egui_version);
		case TREE:
			w.begin_variant("Tree");
			w.begin_struct(3);
			w.write_uint(self.step);
			w.write_f32(self.pixels_per_point);
			if (self.accesskit.len)
			{
				w.write_raw(self.accesskit);
			}
			else
			{
				w.write_nil();
			}
		case SCREENSHOT:
			w.begin_variant("Screenshot");
			self.screenshot.serialize(w);
		case DONE: w.write_unit_variant("Done");
		case SETTLED:
			w.begin_variant("Settled");
			w.begin_struct(2);
			w.write_bool(self.settled);
			w.write_uint(self.steps);
		case ERROR:
			w.begin_variant("Error");
			w.begin_struct(1);
			w.write_str(self.message);
	}
}

<*
 Read from MessagePack (Rust: `<Response as Deserialize>` with `rmp-serde`); strings and bytes made with `allocator`.
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn void? Response.deserialize(&self, MsgpackReader* r, Allocator allocator = mem)
{
	*self = {};
	bool payload;
	String name = r.read_variant(&payload)!;
	if (!payload)
	{
		if (name != "Done") return INVALID_DATA~;
		self.kind = DONE;
		return;
	}
	self.allocator = allocator;
	defer catch self.free();
	switch (name)
	{
		case "Info":
			self.kind = INFO;
			StructReader s = r.begin_struct({ "label", "egui_version" })!;
			s.field()!;
			if (!r.read_nil())
			{
				self.has_label = true;
				self.label = r.read_str()!.copy(allocator);
			}
			s.field()!;
			self.egui_version = r.read_str()!.copy(allocator);
		case "Tree":
			self.kind = TREE;
			StructReader s = r.begin_struct({ "step", "pixels_per_point", "accesskit" })!;
			s.field()!;
			self.step = r.read_uint()!;
			s.field()!;
			self.pixels_per_point = (float)r.read_float()!;
			s.field()!;
			if (!r.read_nil())
			{
				char[] raw = r.read_raw()!;
				self.accesskit = alloc::clone_slice(allocator, raw);
			}
		case "Screenshot":
			self.kind = SCREENSHOT;
			self.screenshot.deserialize(r, allocator)!;
		case "Settled":
			self.kind = SETTLED;
			StructReader s = r.begin_struct({ "settled", "steps" })!;
			s.field()!;
			self.settled = r.read_bool()!;
			s.field()!;
			self.steps = r.read_uint()!;
		case "Error":
			self.kind = ERROR;
			StructReader s = r.begin_struct({ "message" })!;
			s.field()!;
			self.message = r.read_str()!.copy(allocator);
		default:
			return INVALID_DATA~;
	}
}

<* Constructors of `Response` (Rust: `Response::...`). Strings are copied with `allocator`. *>
module egui_inspection::response;
import egui_inspection, accesskit, std::collections::list;

<* Rust: `Response::Info { label: Some(..), .. }`. *>
fn Response info(String label, String egui_version, Allocator allocator = mem)
	=> { .kind = INFO, .has_label = true, .label = label.copy(allocator), .egui_version = egui_version.copy(allocator), .allocator = allocator };
<* Rust: `Response::Info { label: None, .. }`. *>
fn Response info_unlabeled(String egui_version, Allocator allocator = mem)
	=> { .kind = INFO, .egui_version = egui_version.copy(allocator), .allocator = allocator };
<* Without an AccessKit tree. Rust: `Response::Tree { accesskit: None, .. }`. *>
fn Response tree(ulong step, float pixels_per_point) => { .kind = TREE, .step = step, .pixels_per_point = pixels_per_point };

<*
 With the AccessKit tree `update` (encoded with `allocator`; null: none). Rust: `Response::Tree { accesskit: Some(..), .. }`.
*>
fn Response tree_with_update(ulong step, float pixels_per_point, accesskit::TreeUpdate* update, Allocator allocator = mem)
{
	Response r = tree(step, pixels_per_point);
	if (!update) return r;
	List{char} bytes;
	bytes.init(allocator);
	update.to_msgpack(&bytes);
	r.accesskit = bytes.array_view();
	r.allocator = allocator;
	return r;
}
<* Takes over `png`. Rust: `Response::Screenshot`. *>
fn Response screenshot(EncodedPng png) => { .kind = SCREENSHOT, .screenshot = png };
<* Rust: `Response::Done`. *>
fn Response done() => { .kind = DONE };
<* Rust: `Response::Settled`. *>
fn Response settled(bool settled, ulong steps) => { .kind = SETTLED, .settled = settled, .steps = steps };
<* Rust: `Response::Error`. *>
fn Response error(String message, Allocator allocator = mem) => { .kind = ERROR, .message = message.copy(allocator), .allocator = allocator };

module egui_inspection;
import egui, std::collections::list, std::io;

<*
 A PNG-encoded image with its pixel dimensions (Rust: `EncodedPng`).

 Construct one with `encoded_png::from_color_image` / `encoded_png::from_rgba`. The data type itself is always
 available so the inspector side can carry it without the encoder. Owns `bytes`.
*>
struct EncodedPng
{
	<* `[width, height]` in physical pixels. *>
	uint[<2>] size;
	<*
	 PNG-encoded image bytes. Encoded as a msgpack `bin` blob (one type tag + raw bytes)
	 instead of the per-byte array path (Rust: `serde_bytes`).
	*>
	char[] bytes;
	<* The allocator of `bytes` (zero: `mem`). *>
	Allocator allocator;
}

<* Release the bytes, with the allocator they were made with. *>
fn void EncodedPng.free(&self)
{
	if (self.bytes.ptr) alloc::free(self.allocator ?: mem, self.bytes.ptr);
	self.bytes = {};
}

<* Write as MessagePack: `[[width, height], bin]`. *>
fn void EncodedPng.serialize(&self, MsgpackWriter* w)
{
	w.begin_struct(2);
	w.write_array_len(2);
	w.write_uint(self.size.x);
	w.write_uint(self.size.y);
	w.write_bin(self.bytes);
}

<*
 Read from MessagePack, the bytes copied with `allocator`.
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn void? EncodedPng.deserialize(&self, MsgpackReader* r, Allocator allocator = mem)
{
	StructReader s = r.begin_struct({ "size", "bytes" })!;
	s.field()!;
	if (r.read_array_len()! != 2) return INVALID_DATA~;
	ulong w = r.read_uint()!;
	ulong h = r.read_uint()!;
	if (w > 0xFFFF_FFFF || h > 0xFFFF_FFFF) return INVALID_DATA~;
	self.size = { (uint)w, (uint)h };
	s.field()!;
	self.bytes = alloc::clone_slice(allocator, r.read_bin()!);
	self.allocator = allocator;
}

// ---------------------------------------------------------------------------------------------------------------------
// Handshake and framing

<*
 Write the connection handshake: `PROTOCOL_MAGIC` followed by `PROTOCOL_VERSION`
 (big-endian). The peer sends this first thing on every accepted connection.
 @return? io::INCOMPLETE_WRITE : "or another I/O fault"
*>
fn void? write_handshake(OutStream writer)
{
	char[8] bytes;
	bytes[:4] = PROTOCOL_MAGIC[..];
	for (int i = 0; i < 4; i++) bytes[4 + i] = (char)(PROTOCOL_VERSION >> (24 - 8 * i));
	io::write_all(writer, &bytes)!;
	if (&writer.flush) writer.flush()!;
}

<*
 Validate the 8 handshake bytes and return the peer's protocol version.

 The bytes are `PROTOCOL_MAGIC` (4) followed by a big-endian version (4). Pure (no I/O) so
 sync (`read_handshake`) and async readers share the validation, mirroring `decode_frame_len`.
 @return? BAD_HANDSHAKE : "If the magic bytes don't match (not an egui inspection peer)"
*>
fn uint? decode_handshake(char[8] bytes)
{
	if (bytes[:4] != PROTOCOL_MAGIC[..]) return BAD_HANDSHAKE~;
	return (uint)bytes[4] << 24 | (uint)bytes[5] << 16 | (uint)bytes[6] << 8 | bytes[7];
}

<*
 Read and validate the connection handshake, returning the peer's protocol version.
 @return? BAD_HANDSHAKE, io::UNEXPECTED_EOF : "or another I/O fault"
*>
fn uint? read_handshake(InStream reader)
{
	char[8] bytes;
	io::read_all(reader, &bytes)!;
	return decode_handshake(bytes);
}

<*
 Encode a value (a `Request` or `Response`) into a length-prefixed `MessagePack` frame
 (4-byte big-endian length + body), allocated with `allocator`.

 This is the wire format; sync (`read_message`/`write_message`) and async transports
 share it via these helpers so the framing stays in lockstep.
 @return? INVALID_DATA, MESSAGE_TOO_LARGE : "On encode failure or a body exceeding `uint.max`"
*>
macro char[]? encode_frame(value, Allocator allocator = mem)
{
	MsgpackWriter w;
	w.init(allocator);
	w.buf.push_all({ 0, 0, 0, 0 });
	if (catch err = value.serialize(&w))
	{
		w.free();
		return err~;
	}
	usz len = (usz)w.buf.len() - 4;
	if (len > 0xFFFF_FFFF)
	{
		w.free();
		return MESSAGE_TOO_LARGE~;
	}
	for (int i = 0; i < 4; i++) w.buf[i] = (char)(len >> (24 - 8 * i));
	return w.buf.array_view();
}

<*
 Decode a 4-byte frame header into a body length, rejecting anything over `MAX_MESSAGE_BYTES`.
 @return? MESSAGE_TOO_LARGE : "When the declared length exceeds the cap"
*>
fn usz? decode_frame_len(char[4] header)
{
	usz len = (usz)header[0] << 24 | (usz)header[1] << 16 | (usz)header[2] << 8 | header[3];
	if (len > MAX_MESSAGE_BYTES) return MESSAGE_TOO_LARGE~;
	return len;
}

<*
 Decode a frame body (the bytes after the length prefix) into a value of `$Type` (`Request` or `Response`),
 its strings made with `allocator`.
 @return? INVALID_DATA, io::UNEXPECTED_EOF : "On decode failure"
*>
macro decode_frame_body($Type, char[] body, Allocator allocator = mem) => decode_body($Type, body, allocator);

<*
 Encode a value as a bare `MessagePack` body, *without* the 4-byte length prefix of `encode_frame`.

 For transports that delimit messages themselves — e.g. a gRPC unary call carrying the
 bytes in a `bytes` field — the length prefix is redundant. Pair with `decode_body`.
 @return? INVALID_DATA : "On encode failure"
*>
macro char[]? encode_body(value, Allocator allocator = mem)
{
	MsgpackWriter w;
	w.init(allocator);
	if (catch err = value.serialize(&w))
	{
		w.free();
		return err~;
	}
	return w.buf.array_view();
}

<*
 Decode a bare `MessagePack` body produced by `encode_body` into a value of `$Type`.
 Trailing bytes are ignored, as in `rmp_serde::from_slice`.
 @return? INVALID_DATA, io::UNEXPECTED_EOF : "On decode failure"
*>
macro decode_body($Type, char[] body, Allocator allocator = mem) @safemacro
{
	MsgpackReader r = msgpack_reader(body);
	$Type value;
	value.deserialize(&r, allocator)!;
	return value;
}

<*
 Read one length-prefixed `MessagePack` message of `$Type` (`Request` or `Response`).
 @return? INVALID_DATA, MESSAGE_TOO_LARGE, io::UNEXPECTED_EOF : "I/O or decode failures"
*>
macro read_message($Type, InStream reader, Allocator allocator = mem) @safemacro
{
	char[4] header;
	io::read_all(reader, &header)!;
	usz len = decode_frame_len(header)!;
	char[] body = mem::new_array(char, (sz)len);
	defer mem::free(body.ptr);
	io::read_all(reader, body)!;
	return decode_frame_body($Type, body, allocator);
}

<*
 Write one length-prefixed `MessagePack` message.
 @return? INVALID_DATA, MESSAGE_TOO_LARGE : "I/O or encode failures"
*>
macro void? write_message(OutStream writer, value)
{
	char[] frame = encode_frame(value, mem)!;
	defer mem::free(frame.ptr);
	io::write_all(writer, frame)!;
	if (&writer.flush) writer.flush()!;
}
