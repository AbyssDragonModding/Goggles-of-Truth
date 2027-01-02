<*
 egui input events as MessagePack, as Rust's `#[derive(serde::Serialize, serde::Deserialize)]` on `egui::Event`
 encodes them with `rmp-serde` (egui's `serde` feature). The C3 egui has no serde, so the inspection protocol's
 `Request::ApplyEvents` carries its events through these functions.

 Not encodable: `Event::PasteImage` (it carries an image the protocol never sends); decoding one is an
 `INVALID_DATA` fault. `Event::AccessKitActionRequest` carries the request in its own serde form (see
 `accesskit::ActionRequest.to_msgpack`).
*>
module egui_inspection;
import egui, emath, epaint, std::collections::list, std::io;

<* The serde name of a key: its Rust variant name, e.g. `ArrowDown` for `Key.ARROW_DOWN`. *>
fn String key_serde_name(Key key) @private
{
	typeid t = Key;
	String name = t.names[key.ordinal];
	char[] out = mem::talloc_array(char, name.len);
	usz n = 0;
	bool upper = true;
	foreach (c : name)
	{
		if (c == '_')
		{
			upper = true;
			continue;
		}
		out[n++] = upper ? c : c.to_lower();
		upper = false;
	}
	return (String)out[:n];
}

<*
 The key with this serde name (Rust variant name).
 @return? INVALID_DATA
*>
fn Key? key_from_serde_name(String name) @private
{
	typeid t = Key;
	for (usz i = 0; i < t.names.len; i++) if (key_serde_name((Key)i) == name) return (Key)i;
	return INVALID_DATA~;
}

<* `Modifiers { alt, ctrl, shift, mac_cmd, command }`. *>
fn void write_modifiers(MsgpackWriter* w, Modifiers m) @private
{
	w.begin_struct(5);
	w.write_bool(m.alt);
	w.write_bool(m.ctrl);
	w.write_bool(m.shift);
	w.write_bool(m.mac_cmd);
	w.write_bool(m.command);
}

<* @return? INVALID_DATA, io::UNEXPECTED_EOF *>
fn Modifiers? read_modifiers(MsgpackReader* r) @private
{
	StructReader s = r.begin_struct({ "alt", "ctrl", "shift", "mac_cmd", "command" })!;
	Modifiers m;
	s.field()!; m.alt = r.read_bool()!;
	s.field()!; m.ctrl = r.read_bool()!;
	s.field()!; m.shift = r.read_bool()!;
	s.field()!; m.mac_cmd = r.read_bool()!;
	s.field()!; m.command = r.read_bool()!;
	return m;
}

<* `Pos2 { x, y }` / `Vec2 { x, y }`. *>
fn void write_vec2(MsgpackWriter* w, float[<2>] v) @private
{
	w.begin_struct(2);
	w.write_f32(v.x);
	w.write_f32(v.y);
}

<* @return? INVALID_DATA, io::UNEXPECTED_EOF *>
fn float[<2>]? read_vec2(MsgpackReader* r) @private
{
	StructReader s = r.begin_struct({ "x", "y" })!;
	float[<2>] v;
	s.field()!; v.x = (float)r.read_float()!;
	s.field()!; v.y = (float)r.read_float()!;
	return v;
}

<* Serde names of `PointerButton`, `MouseWheelUnit`, `MouseWheelSource`, `TouchPhase`, in enum order. *>
const String[5] POINTER_BUTTON_NAMES @private = { "Primary", "Secondary", "Middle", "Extra1", "Extra2" };
const String[3] WHEEL_UNIT_NAMES @private = { "Point", "Line", "Page" };
const String[4] WHEEL_SOURCE_NAMES @private = { "Unknown", "Wheel", "Trackpad", "Momentum" };
const String[4] TOUCH_PHASE_NAMES @private = { "Start", "Move", "End", "Cancel" };

<*
 The index of a unit variant name in `names`.
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn usz? read_unit_variant(MsgpackReader* r, String[] names) @private
{
	String s = r.read_str()!;
	foreach (i, n : names) if (n == s) return (usz)i;
	return INVALID_DATA~;
}

<*
 Write an egui input event (Rust: `<egui::Event as Serialize>` with `rmp-serde`).
 @return? INVALID_DATA : "for PASTE_IMAGE, which the protocol does not carry"
*>
fn void? write_event(MsgpackWriter* w, Event* e)
{
	switch (e.kind)
	{
		case COPY: w.write_unit_variant("Copy");
		case CUT: w.write_unit_variant("Cut");
		case PASTE: w.begin_variant("Paste"); w.write_str(e.text);
		case PASTE_IMAGE: return INVALID_DATA~;
		case MIDDLE_CLICK_PASTE:
			w.begin_variant("MiddleClickPaste");
			w.begin_struct(2);
			write_vec2(w, e.middle_click_paste.pos);
			w.write_str(e.middle_click_paste.text);
		case TEXT: w.begin_variant("Text"); w.write_str(e.text);
		case KEY:
			w.begin_variant("Key");
			w.begin_struct(5);
			w.write_unit_variant(key_serde_name(e.key.key));
			if (e.key.has_physical_key)
			{
				w.write_unit_variant(key_serde_name(e.key.physical_key));
			}
			else
			{
				w.write_nil();
			}
			w.write_bool(e.key.pressed);
			w.write_bool(e.key.repeat);
			write_modifiers(w, e.key.modifiers);
		case MODIFIERS_CHANGED: w.begin_variant("ModifiersChanged"); write_modifiers(w, e.modifiers);
		case POINTER_MOVED: w.begin_variant("PointerMoved"); write_vec2(w, e.pos);
		case MOUSE_MOVED: w.begin_variant("MouseMoved"); write_vec2(w, e.delta);
		case POINTER_BUTTON:
			w.begin_variant("PointerButton");
			w.begin_struct(4);
			write_vec2(w, e.button.pos);
			w.write_unit_variant(POINTER_BUTTON_NAMES[e.button.button.ordinal]);
			w.write_bool(e.button.pressed);
			write_modifiers(w, e.button.modifiers);
		case POINTER_GONE: w.write_unit_variant("PointerGone");
		case ZOOM: w.begin_variant("Zoom"); w.write_f32(e.zoom);
		case ROTATE: w.begin_variant("Rotate"); w.write_f32(e.rotation);
		case IME:
			w.begin_variant("Ime");
			switch (e.ime.kind)
			{
				case ENABLED: w.write_unit_variant("Enabled");
				case DISABLED: w.write_unit_variant("Disabled");
				case COMMIT: w.begin_variant("Commit"); w.write_str(e.ime.text);
				case PREEDIT:
					w.begin_variant("Preedit");
					w.begin_struct(2);
					w.write_str(e.ime.text);
					if (e.ime.has_active_range)
					{
						w.begin_struct(2); // Range { start, end }
						w.write_uint(e.ime.active_range_chars_start);
						w.write_uint(e.ime.active_range_chars_end);
					}
					else
					{
						w.write_nil();
					}
				case DELETE_SURROUNDING:
					w.begin_variant("DeleteSurrounding");
					w.begin_struct(2);
					w.write_uint(e.ime.before_chars);
					w.write_uint(e.ime.after_chars);
			}
		case TOUCH:
			w.begin_variant("Touch");
			w.begin_struct(5);
			w.write_uint((ulong)e.touch.device_id);
			w.write_uint((ulong)e.touch.id);
			w.write_unit_variant(TOUCH_PHASE_NAMES[e.touch.phase.ordinal]);
			write_vec2(w, e.touch.pos);
			if (e.touch.has_force)
			{
				w.write_f32(e.touch.force);
			}
			else
			{
				w.write_nil();
			}
		case MOUSE_WHEEL:
			w.begin_variant("MouseWheel");
			w.begin_struct(5);
			w.write_unit_variant(WHEEL_UNIT_NAMES[e.wheel.unit.ordinal]);
			write_vec2(w, e.wheel.delta);
			w.write_unit_variant(TOUCH_PHASE_NAMES[e.wheel.phase.ordinal]);
			w.write_unit_variant(WHEEL_SOURCE_NAMES[e.wheel.source.ordinal]);
			write_modifiers(w, e.wheel.modifiers);
		case WINDOW_FOCUSED: w.begin_variant("WindowFocused"); w.write_bool(e.focused);
		case ACCESSKIT_ACTION_REQUEST:
			w.begin_variant("AccessKitActionRequest");
			e.accesskit.to_msgpack(&w.buf);
	}
}

<*
 Read an egui input event (Rust: `<egui::Event as Deserialize>` with `rmp-serde`). Its texts are allocated with
 `allocator` (the one the RawInput that gets the event frees them with).
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn Event? read_event(Allocator allocator, MsgpackReader* r)
{
	bool payload;
	String name = r.read_variant(&payload)!;
	if (!payload)
	{
		switch (name)
		{
			case "Copy": return event::copy();
			case "Cut": return event::cut();
			case "PointerGone": return event::pointer_gone();
			default: return INVALID_DATA~;
		}
	}
	switch (name)
	{
		case "Paste": return event::paste(r.read_str()!.copy(allocator));
		case "Text": return event::text(r.read_str()!.copy(allocator));
		case "MiddleClickPaste":
			StructReader s = r.begin_struct({ "pos", "text" })!;
			s.field()!;
			Pos2 pos = read_vec2(r)!;
			s.field()!;
			return event::middle_click_paste(pos, r.read_str()!.copy(allocator));
		case "Key":
			StructReader s = r.begin_struct({ "key", "physical_key", "pressed", "repeat", "modifiers" })!;
			s.field()!;
			Key key = key_from_serde_name(r.read_str()!)!;
			s.field()!;
			bool has_physical = !r.read_nil();
			Key physical = key;
			if (has_physical) physical = key_from_serde_name(r.read_str()!)!;
			s.field()!;
			bool pressed = r.read_bool()!;
			s.field()!;
			bool repeat = r.read_bool()!;
			s.field()!;
			Modifiers modifiers = read_modifiers(r)!;
			return has_physical
				? event::key_with_physical(key, physical, pressed, repeat, modifiers)
				: event::key(key, pressed, repeat, modifiers);
		case "ModifiersChanged": return event::modifiers_changed(read_modifiers(r)!);
		case "PointerMoved": return event::pointer_moved(read_vec2(r)!);
		case "MouseMoved": return event::mouse_moved(read_vec2(r)!);
		case "PointerButton":
			StructReader s = r.begin_struct({ "pos", "button", "pressed", "modifiers" })!;
			s.field()!;
			Pos2 pos = read_vec2(r)!;
			s.field()!;
			PointerButton button = PointerButton::from_ordinal(read_unit_variant(r, &POINTER_BUTTON_NAMES)!);
			s.field()!;
			bool pressed = r.read_bool()!;
			s.field()!;
			return event::pointer_button(pos, button, pressed, read_modifiers(r)!);
		case "Zoom": return event::zoom((float)r.read_float()!);
		case "Rotate": return event::rotate((float)r.read_float()!);
		case "WindowFocused": return event::window_focused(r.read_bool()!);
		case "Ime":
			bool ime_payload;
			String ime = r.read_variant(&ime_payload)!;
			if (!ime_payload)
			{
				switch (ime)
				{
					case "Enabled": return event::ime(ime_event::enabled());
					case "Disabled": return event::ime(ime_event::disabled());
					default: return INVALID_DATA~;
				}
			}
			switch (ime)
			{
				case "Commit": return event::ime(ime_event::commit(r.read_str()!.copy(allocator)));
				case "Preedit":
					StructReader s = r.begin_struct({ "text", "active_range_chars" })!;
					s.field()!;
					String text = r.read_str()!;
					s.field()!;
					if (r.read_nil()) return event::ime(ime_event::preedit(text.copy(allocator)));
					StructReader range = r.begin_struct({ "start", "end" })!;
					range.field()!;
					usz start = (usz)r.read_uint()!;
					range.field()!;
					usz end = (usz)r.read_uint()!;
					return event::ime(ime_event::preedit_with_range(text.copy(allocator), start, end));
				case "DeleteSurrounding":
					StructReader s = r.begin_struct({ "before_chars", "after_chars" })!;
					s.field()!;
					usz before = (usz)r.read_uint()!;
					s.field()!;
					return event::ime(ime_event::delete_surrounding(before, (usz)r.read_uint()!));
				default: return INVALID_DATA~;
			}
		case "Touch":
			StructReader s = r.begin_struct({ "device_id", "id", "phase", "pos", "force" })!;
			s.field()!;
			TouchDeviceId device = (TouchDeviceId)r.read_uint()!;
			s.field()!;
			TouchId id = (TouchId)r.read_uint()!;
			s.field()!;
			TouchPhase phase = TouchPhase::from_ordinal(read_unit_variant(r, &TOUCH_PHASE_NAMES)!);
			s.field()!;
			Pos2 pos = read_vec2(r)!;
			s.field()!;
			if (r.read_nil()) return event::touch(device, id, phase, pos);
			return event::touch_with_force(device, id, phase, pos, (float)r.read_float()!);
		case "MouseWheel":
			StructReader s = r.begin_struct({ "unit", "delta", "phase", "source", "modifiers" })!;
			s.field()!;
			MouseWheelUnit unit = MouseWheelUnit::from_ordinal(read_unit_variant(r, &WHEEL_UNIT_NAMES)!);
			s.field()!;
			Vec2 delta = read_vec2(r)!;
			s.field()!;
			TouchPhase phase = TouchPhase::from_ordinal(read_unit_variant(r, &TOUCH_PHASE_NAMES)!);
			s.field()!;
			MouseWheelSource source = MouseWheelSource::from_ordinal(read_unit_variant(r, &WHEEL_SOURCE_NAMES)!);
			s.field()!;
			return event::mouse_wheel(unit, delta, read_modifiers(r)!, phase, source);
		case "AccessKitActionRequest":
			return { .kind = ACCESSKIT_ACTION_REQUEST, .accesskit = read_accesskit_action_request(allocator, r)! };
		default:
			return INVALID_DATA~; // PasteImage
	}
}

<* A copy of an event whose texts are allocated with `allocator`. *>
fn Event clone_event(Allocator allocator, Event* e)
{
	Event out = *e;
	switch (e.kind)
	{
		case PASTE:
		case TEXT: out.text = e.text.copy(allocator);
		case MIDDLE_CLICK_PASTE: out.middle_click_paste.text = e.middle_click_paste.text.copy(allocator);
		case IME: if (e.ime.text.ptr) out.ime.text = e.ime.text.copy(allocator);
		case ACCESSKIT_ACTION_REQUEST: out.accesskit = e.accesskit.copy(allocator);
		case PASTE_IMAGE:
			if (e.image)
			{
				out.image = alloc::new(allocator, ColorImage);
				*out.image = e.image.clone(allocator);
			}
		default: break;
	}
	return out;
}

module egui_inspection;
import accesskit, std::io;

<*
 An `accesskit::ActionRequest` (its `VALUE` string allocated with `allocator`).
 @return? INVALID_DATA, io::UNEXPECTED_EOF
*>
fn accesskit::ActionRequest? read_accesskit_action_request(Allocator allocator, MsgpackReader* r) @private
{
	usz used;
	accesskit::ActionRequest request = accesskit::action_request_from_msgpack(r.data[r.pos..], &used, allocator) ?? INVALID_DATA~!;
	r.pos += used;
	return request;
}
