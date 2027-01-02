<*
 The MessagePack form of a `TreeUpdate` and an `ActionRequest` (Rust: the `serde` feature of accesskit, as encoded by `rmp_serde::to_vec`
 and decoded by `rmp_serde::from_slice`, which is how `egui_inspection` sends the tree over the wire).

 The shapes follow serde's derive with rmp_serde's default (compact) config:
 - structs are arrays of their fields in declaration order (`TreeUpdate` = `[nodes, tree, tree_id, focus]`,
   `Node` = `[role, actions, child_actions, flags, properties]`, `TreeInfo` = `[root, toolkit_name, toolkit_version]`,
   `Rect` = `[x0, y0, x1, y1]`, `Color` = `[red, green, blue, alpha]`, ...);
 - newtypes are their inner value (`NodeId` = u64, `Affine` = 6 f64, `TreeId` = the 16 UUID bytes as `bin`);
 - unit enum variants are their camelCase name (`"button"`), `Option::None` is nil;
 - the properties of a node are a map from the camelCase `PropertyId` name to the value, in `PropertyId` order.
*>
module accesskit;
import std::io, std::collections::list;

<* The data is not a valid MessagePack encoding of the expected AccessKit value. *>
excuse INVALID_MSGPACK;

// ---------------------------------------------------------------------------------------------------------------------
// Encoding

<* A MessagePack encoder appending to a byte list (the subset of `rmp::encode` the AccessKit types need). *>
struct MsgpackOut @private
{
	List{char}* buf;
}

fn void MsgpackOut.be(&self, ulong v, int n) @private
{
	for (int i = n - 1; i >= 0; i--) self.buf.push((char)(v >> (8 * i)));
}

fn void MsgpackOut.nil(&self) @private => self.buf.push(0xc0);
fn void MsgpackOut.boolean(&self, bool v) @private => self.buf.push(v ? 0xc3 : 0xc2);

fn void MsgpackOut.u64(&self, ulong v) @private
{
	switch
	{
		case v < 128: self.buf.push((char)v);
		case v < 256: self.buf.push(0xcc); self.be(v, 1);
		case v < 65536: self.buf.push(0xcd); self.be(v, 2);
		case v <= 0xFFFF_FFFF: self.buf.push(0xce); self.be(v, 4);
		default: self.buf.push(0xcf); self.be(v, 8);
	}
}

fn void MsgpackOut.sint(&self, long v) @private
{
	if (v >= 0)
	{
		self.u64((ulong)v);
		return;
	}
	switch
	{
		case v >= -32: self.buf.push((char)(v & 0xff));
		case v >= -128: self.buf.push(0xd0); self.be((ulong)v, 1);
		case v >= -32768: self.buf.push(0xd1); self.be((ulong)v, 2);
		case v >= -2147483648: self.buf.push(0xd2); self.be((ulong)v, 4);
		default: self.buf.push(0xd3); self.be((ulong)v, 8);
	}
}

fn void MsgpackOut.f32(&self, float v) @private
{
	self.buf.push(0xca);
	self.be(bitcast(v, uint), 4);
}

fn void MsgpackOut.f64(&self, double v) @private
{
	self.buf.push(0xcb);
	self.be(bitcast(v, ulong), 8);
}

fn void MsgpackOut.str(&self, String s) @private
{
	usz n = s.len;
	switch
	{
		case n < 32: self.buf.push((char)(0xa0 | n));
		case n < 256: self.buf.push(0xd9); self.be(n, 1);
		case n < 65536: self.buf.push(0xda); self.be(n, 2);
		default: self.buf.push(0xdb); self.be(n, 4);
	}
	self.buf.push_all((char[])s);
}

fn void MsgpackOut.bin(&self, char[] b) @private
{
	usz n = b.len;
	switch
	{
		case n < 256: self.buf.push(0xc4); self.be(n, 1);
		case n < 65536: self.buf.push(0xc5); self.be(n, 2);
		default: self.buf.push(0xc6); self.be(n, 4);
	}
	self.buf.push_all(b);
}

fn void MsgpackOut.array(&self, usz n) @private
{
	switch
	{
		case n < 16: self.buf.push((char)(0x90 | n));
		case n < 65536: self.buf.push(0xdc); self.be(n, 2);
		default: self.buf.push(0xdd); self.be(n, 4);
	}
}

fn void MsgpackOut.map(&self, usz n) @private
{
	switch
	{
		case n < 16: self.buf.push((char)(0x80 | n));
		case n < 65536: self.buf.push(0xde); self.be(n, 2);
		default: self.buf.push(0xdf); self.be(n, 4);
	}
}

<* A unit enum variant: its serde (camelCase) name. *>
fn void MsgpackOut.variant(&self, String rust_name) @private
{
	@pool()
	{
		self.str(serde_name_of(rust_name, tmem));
	};
}

fn void MsgpackOut.tree_id(&self, TreeId id) @private
{
	char[16] b = id.to_bytes();
	self.bin(&b);
}

fn void MsgpackOut.text_position(&self, TextPosition p) @private
{
	self.array(2);
	self.u64((ulong)p.node);
	self.u64((ulong)p.character_index);
}

fn void MsgpackOut.color(&self, Color c) @private
{
	self.array(4);
	for (int i = 0; i < 4; i++) self.u64(c[i]);
}

<* A property value (Rust: `Serialize` of the inner value of each `PropertyValue` variant). *>
fn void MsgpackOut.property(&self, PropertyId id, PropertyValue* v) @private
{
	switch (v.kind)
	{
		case NONE: self.nil();
		case NODE_ID_VEC:
			self.array(v.node_ids.len);
			foreach (n : v.node_ids) self.u64((ulong)n);
		case NODE_ID: self.u64((ulong)v.node_id);
		case STRING: self.str(v.str);
		case F64: self.f64(v.num_f64);
		case F32: self.f32(v.num_f32);
		case USIZE: self.u64((ulong)v.usize);
		case COLOR: self.color(v.color);
		case TEXT_DECORATION:
			self.array(2);
			self.variant(v.text_decoration.style.rust_name());
			self.color(v.text_decoration.color);
		case LENGTH_VEC:
			// `Box<[u8]>` is a sequence for serde, not bytes.
			self.array(v.lengths.len);
			foreach (l : v.lengths) self.u64(l);
		case COORD_VEC:
			self.array(v.coords.len);
			foreach (c : v.coords) self.f32(c);
		case BOOL: self.boolean(v.boolean);
		case UNIQUE_ENUM: self.variant(unique_enum_rust_name(id, v.enum_value));
		case AFFINE:
			self.array(6);
			foreach (c : v.affine.c) self.f64(c);
		case RECT:
			self.array(4);
			self.f64(v.rect.x0);
			self.f64(v.rect.y0);
			self.f64(v.rect.x1);
			self.f64(v.rect.y1);
		case TEXT_SELECTION:
			self.array(2);
			self.text_position(v.text_selection.anchor);
			self.text_position(v.text_selection.focus);
		case CUSTOM_ACTION_VEC:
			self.array(v.custom_actions.len);
			foreach (a : v.custom_actions)
			{
				self.array(2);
				self.sint(a.id);
				self.str(a.description);
			}
		case TREE_ID: self.tree_id(v.tree_id);
	}
}

<* Rust: `Serialize for Node` (derived; the properties through `Serialize for Properties`). *>
fn void MsgpackOut.node(&self, Node* node) @private
{
	self.array(5);
	self.variant(node.role_.rust_name());
	self.u64(node.actions_);
	self.u64(node.child_actions_);
	self.u64(node.flags_);
	usz len;
	foreach (&v : node.values) if (v.kind != NONE) len++;
	self.map(len);
	foreach (i, index : node.indices)
	{
		if (!index) continue;
		PropertyValue* v = &node.values[index - 1];
		if (v.kind == NONE) continue;
		PropertyId id = PropertyId::from_ordinal(i);
		self.str(PROPERTY_SERDE_NAMES[i]);
		self.property(id, v);
	}
}

<*
 Append the MessagePack encoding of the update to `out` (Rust: `rmp_serde::to_vec(&tree_update)`).
*>
fn void TreeUpdate.to_msgpack(&self, List{char}* out)
{
	MsgpackOut w = { out };
	w.array(4);
	w.array((usz)self.nodes.len());
	foreach (&entry : self.nodes)
	{
		w.array(2);
		w.u64((ulong)entry.id);
		w.node(&entry.node);
	}
	if (self.has_tree)
	{
		w.array(3);
		w.u64((ulong)self.tree.root);
		if (self.tree.has_toolkit_name) { w.str(self.tree.toolkit_name); } else { w.nil(); }
		if (self.tree.has_toolkit_version) { w.str(self.tree.toolkit_version); } else { w.nil(); }
	}
	else
	{
		w.nil();
	}
	w.tree_id(self.tree_id);
	w.u64((ulong)self.focus);
}

// ---------------------------------------------------------------------------------------------------------------------
// Decoding

<* A MessagePack decoder over a byte slice (the subset of `rmp::decode` the AccessKit types need). *>
struct MsgpackIn @private
{
	char[] data;
	usz pos;
}

fn char? MsgpackIn.next(&self) @private
{
	if (self.pos >= self.data.len) return io::UNEXPECTED_EOF~;
	return self.data[self.pos++];
}

fn char? MsgpackIn.peek(&self) @private
{
	if (self.pos >= self.data.len) return io::UNEXPECTED_EOF~;
	return self.data[self.pos];
}

fn char[]? MsgpackIn.take(&self, usz n) @private
{
	if (n > self.data.len - self.pos) return io::UNEXPECTED_EOF~;
	char[] out = self.data[self.pos:n];
	self.pos += n;
	return out;
}

fn ulong? MsgpackIn.be(&self, usz n) @private
{
	ulong v;
	foreach (c : self.take(n)!) v = v << 8 | c;
	return v;
}

fn bool MsgpackIn.nil(&self) @private
{
	if (self.pos < self.data.len && self.data[self.pos] == 0xc0)
	{
		self.pos++;
		return true;
	}
	return false;
}

fn bool? MsgpackIn.boolean(&self) @private
{
	switch (self.next()!)
	{
		case 0xc2: return false;
		case 0xc3: return true;
		default: return INVALID_MSGPACK~;
	}
}

fn long? MsgpackIn.sint(&self) @private
{
	char m = self.next()!;
	switch
	{
		case m < 0x80: return m;
		case m >= 0xe0: return (long)(ichar)m;
		case m == 0xcc: return (long)self.be(1)!;
		case m == 0xcd: return (long)self.be(2)!;
		case m == 0xce: return (long)self.be(4)!;
		case m == 0xcf: return (long)self.be(8)!;
		case m == 0xd0: return (long)(ichar)self.be(1)!;
		case m == 0xd1: return (long)(short)self.be(2)!;
		case m == 0xd2: return (long)(int)self.be(4)!;
		case m == 0xd3: return (long)self.be(8)!;
		default: return INVALID_MSGPACK~;
	}
}

fn ulong? MsgpackIn.u64(&self) @private
{
	if (try m = self.peek())
	{
		if (m == 0xcf)
		{
			self.pos++;
			return self.be(8);
		}
	}
	long v = self.sint()!;
	if (v < 0) return INVALID_MSGPACK~;
	return (ulong)v;
}

fn double? MsgpackIn.f64_value(&self) @private
{
	switch (self.peek()!)
	{
		case 0xca:
			self.pos++;
			return (double)bitcast((uint)self.be(4)!, float);
		case 0xcb:
			self.pos++;
			return bitcast(self.be(8)!, double);
		default:
			return (double)self.sint()!;
	}
}

<* A string (a view into the data). *>
fn String? MsgpackIn.str(&self) @private
{
	char m = self.next()!;
	usz n;
	switch
	{
		case m >= 0xa0 && m <= 0xbf: n = (usz)(m & 0x1f);
		case m == 0xd9: n = (usz)self.be(1)!;
		case m == 0xda: n = (usz)self.be(2)!;
		case m == 0xdb: n = (usz)self.be(4)!;
		default: return INVALID_MSGPACK~;
	}
	return (String)self.take(n)!;
}

<* `bin` bytes, or an array of byte values (how serde writes a byte sequence that is not `serde_bytes`). *>
fn char[]? MsgpackIn.bytes(&self, Allocator allocator) @private
{
	char m = self.peek()!;
	usz n;
	switch (m)
	{
		case 0xc4: self.pos++; n = (usz)self.be(1)!;
		case 0xc5: self.pos++; n = (usz)self.be(2)!;
		case 0xc6: self.pos++; n = (usz)self.be(4)!;
		default:
			n = self.array()!;
			char[] out = alloc::new_array(allocator, char, (sz)n);
			for (usz i = 0; i < n; i++) out[i] = (char)self.u64()!;
			return out;
	}
	return alloc::clone_slice(allocator, self.take(n)!);
}

fn usz? MsgpackIn.array(&self) @private
{
	char m = self.next()!;
	switch
	{
		case m >= 0x90 && m <= 0x9f: return (usz)(m & 0x0f);
		case m == 0xdc: return (usz)self.be(2)!;
		case m == 0xdd: return (usz)self.be(4)!;
		default: return INVALID_MSGPACK~;
	}
}

<* An array of exactly `n` values (a struct or tuple). *>
fn void? MsgpackIn.expect_array(&self, usz n) @private
{
	if (self.array()! != n) return INVALID_MSGPACK~;
}

fn usz? MsgpackIn.map(&self) @private
{
	char m = self.next()!;
	switch
	{
		case m >= 0x80 && m <= 0x8f: return (usz)(m & 0x0f);
		case m == 0xde: return (usz)self.be(2)!;
		case m == 0xdf: return (usz)self.be(4)!;
		default: return INVALID_MSGPACK~;
	}
}

fn TreeId? MsgpackIn.tree_id(&self) @private
{
	@pool()
	{
		char[] b = self.bytes(tmem)!;
		if (b.len != 16) return INVALID_MSGPACK~;
		char[16] a;
		a[..] = b[..];
		return tree_id::from_bytes(a);
	};
}

fn TextPosition? MsgpackIn.text_position(&self) @private
{
	self.expect_array(2)!;
	NodeId node = (NodeId)self.u64()!;
	return { node, (usz)self.u64()! };
}

fn Color? MsgpackIn.color(&self) @private
{
	self.expect_array(4)!;
	Color c;
	for (int i = 0; i < 4; i++) c[i] = (char)self.u64()!;
	return c;
}

<* The ordinal of the value of the UNIQUE_ENUM property `id` with this serde name. *>
fn char? unique_enum_from_serde_name(PropertyId id, String name) @private
{
	for (char i = 0; i < PROPERTY_ENUM_LENS[id.ordinal]; i++)
	{
		if (serde_name_matches(unique_enum_rust_name(id, i), name)) return i;
	}
	return INVALID_MSGPACK~;
}

<* A property value of the kind of `id`, its buffers allocated with `allocator`. *>
fn PropertyValue? MsgpackIn.property(&self, Allocator allocator, PropertyId id) @private
{
	PropertyKind kind = PROPERTY_KINDS[id.ordinal];
	PropertyValue v = { .kind = kind };
	switch (kind)
	{
		case NONE:
			return INVALID_MSGPACK~;
		case NODE_ID_VEC:
			usz n = self.array()!;
			v.node_ids = alloc::new_array(allocator, NodeId, (sz)n);
			v.cap = (sz)n;
			for (usz i = 0; i < n; i++) v.node_ids[i] = (NodeId)self.u64()!;
		case NODE_ID: v.node_id = (NodeId)self.u64()!;
		case STRING:
			v.str = self.str()!.copy(allocator);
			v.cap = (sz)v.str.len;
		case F64: v.num_f64 = self.f64_value()!;
		case F32: v.num_f32 = (float)self.f64_value()!;
		case USIZE: v.usize = (usz)self.u64()!;
		case COLOR: v.color = self.color()!;
		case TEXT_DECORATION:
			self.expect_array(2)!;
			String style = self.str()!;
			bool found;
			foreach (s : TextDecorationStyle::values)
			{
				if (serde_name_matches(s.rust_name(), style))
				{
					v.text_decoration.style = s;
					found = true;
				}
			}
			if (!found) return INVALID_MSGPACK~;
			v.text_decoration.color = self.color()!;
		case LENGTH_VEC:
			v.lengths = self.bytes(allocator)!;
			v.cap = (sz)v.lengths.len;
		case COORD_VEC:
			usz n = self.array()!;
			v.coords = alloc::new_array(allocator, float, (sz)n);
			v.cap = (sz)n;
			for (usz i = 0; i < n; i++) v.coords[i] = (float)self.f64_value()!;
		case BOOL: v.boolean = self.boolean()!;
		case UNIQUE_ENUM: v.enum_value = unique_enum_from_serde_name(id, self.str()!)!;
		case AFFINE:
			self.expect_array(6)!;
			v.affine = alloc::new(allocator, Affine);
			for (int i = 0; i < 6; i++) v.affine.c[i] = self.f64_value()!;
		case RECT:
			self.expect_array(4)!;
			v.rect = { self.f64_value()!, self.f64_value()!, self.f64_value()!, self.f64_value()! };
		case TEXT_SELECTION:
			self.expect_array(2)!;
			TextPosition anchor = self.text_position()!;
			TextPosition focus = self.text_position()!;
			v.text_selection = alloc::new(allocator, TextSelection);
			*v.text_selection = { anchor, focus };
		case CUSTOM_ACTION_VEC:
			usz n = self.array()!;
			v.custom_actions = alloc::new_array(allocator, CustomAction, (sz)n);
			v.cap = (sz)n;
			for (usz i = 0; i < n; i++)
			{
				self.expect_array(2)!;
				int action_id = (int)self.sint()!;
				v.custom_actions[i] = { action_id, self.str()!.copy(allocator) };
			}
		case TREE_ID: v.tree_id = self.tree_id()!;
	}
	return v;
}

<* Rust: `Deserialize for Node`. Unknown property names are skipped only if their value is a scalar. *>
fn Node? MsgpackIn.node(&self, Allocator allocator) @private
{
	self.expect_array(5)!;
	Role role = role_from_serde_name(self.str()!) ?? INVALID_MSGPACK~!;
	Node node = node::new(role, allocator);
	node.actions_ = (uint)self.u64()!;
	node.child_actions_ = (uint)self.u64()!;
	node.flags_ = (uint)self.u64()!;
	usz n = self.map()!;
	for (usz i = 0; i < n; i++)
	{
		String name = self.str()!;
		bool known;
		foreach (j, serde_name : PROPERTY_SERDE_NAMES)
		{
			if (serde_name != name) continue;
			PropertyId id = PropertyId::from_ordinal(j);
			PropertyValue? v = self.property(allocator, id);
			if (catch err = v)
			{
				node.free();
				return err~;
			}
			node.set_property(id, v);
			known = true;
			break;
		}
		if (!known)
		{
			node.free();
			return INVALID_MSGPACK~;
		}
	}
	return node;
}

<*
 Decode a `TreeUpdate` from its MessagePack encoding (Rust: `rmp_serde::from_slice::<TreeUpdate>`). The update and
 its nodes are allocated with `allocator` (free with `TreeUpdate.free`). `used`, if given, gets the number of bytes
 the encoding took (the data may go on with other values).
 @return? INVALID_MSGPACK, io::UNEXPECTED_EOF
*>
fn TreeUpdate? tree_update_from_msgpack(char[] data, usz* used = null, Allocator allocator = mem)
{
	MsgpackIn r = { data, 0 };
	TreeUpdate update;
	update.init(allocator);
	if (catch err = r.read_tree_update(allocator, &update))
	{
		update.free();
		return err~;
	}
	if (used) *used = r.pos;
	return update;
}

<*
 Append the MessagePack encoding of the request to `out` (Rust: `rmp_serde::to_vec(&action_request)`):
 `[action, target_tree, target_node, data]`, `data` being nil or a one-entry map `{ variant: payload }`.
*>
fn void ActionRequest.to_msgpack(&self, List{char}* out)
{
	MsgpackOut w = { out };
	w.array(4);
	w.variant(self.action.rust_name());
	w.tree_id(self.target_tree);
	w.u64((ulong)self.target_node);
	if (!self.has_data)
	{
		w.nil();
		return;
	}
	ActionData* d = &self.data;
	w.map(1);
	switch (d.kind)
	{
		case CUSTOM_ACTION:
			w.str("customAction");
			w.sint(d.custom_action);
		case VALUE:
			w.str("value");
			w.str(d.value);
		case NUMERIC_VALUE:
			w.str("numericValue");
			w.f64(d.numeric_value);
		case SCROLL_UNIT:
			w.str("scrollUnit");
			w.variant(d.scroll_unit.rust_name());
		case SCROLL_HINT:
			w.str("scrollHint");
			w.variant(d.scroll_hint.rust_name());
		case SCROLL_TO_POINT:
			w.str("scrollToPoint");
			w.array(2);
			w.f64(d.scroll_to_point.x);
			w.f64(d.scroll_to_point.y);
		case SET_SCROLL_OFFSET:
			w.str("setScrollOffset");
			w.array(2);
			w.f64(d.set_scroll_offset.x);
			w.f64(d.set_scroll_offset.y);
		case SET_TEXT_SELECTION:
			w.str("setTextSelection");
			w.array(2);
			w.text_position(d.set_text_selection.anchor);
			w.text_position(d.set_text_selection.focus);
	}
}

fn Point? MsgpackIn.point(&self) @private
{
	self.expect_array(2)!;
	double x = self.f64_value()!;
	return point::new(x, self.f64_value()!);
}

<*
 Decode an `ActionRequest` from its MessagePack encoding (Rust: `rmp_serde::from_slice::<ActionRequest>`). A `VALUE`
 string is allocated with `allocator` (free with `ActionRequest.free`). `used`, if given, gets the number of bytes
 the encoding took.
 @return? INVALID_MSGPACK, io::UNEXPECTED_EOF
*>
fn ActionRequest? action_request_from_msgpack(char[] data, usz* used = null, Allocator allocator = mem)
{
	MsgpackIn r = { data, 0 };
	r.expect_array(4)!;
	ActionRequest request;
	request.action = action_from_serde_name(r.str()!) ?? INVALID_MSGPACK~!;
	request.target_tree = r.tree_id()!;
	request.target_node = (NodeId)r.u64()!;
	if (!r.nil())
	{
		if (r.map()! != 1) return INVALID_MSGPACK~;
		request.has_data = true;
		ActionData* d = &request.data;
		switch (r.str()!)
		{
			case "customAction":
				*d = { .kind = CUSTOM_ACTION, .custom_action = (int)r.sint()! };
			case "value":
				*d = { .kind = VALUE, .value = r.str()!.copy(allocator) };
			case "numericValue":
				*d = { .kind = NUMERIC_VALUE, .numeric_value = r.f64_value()! };
			case "scrollUnit":
				*d = { .kind = SCROLL_UNIT, .scroll_unit = scroll_unit_from_serde_name(r.str()!) ?? INVALID_MSGPACK~! };
			case "scrollHint":
				*d = { .kind = SCROLL_HINT, .scroll_hint = scroll_hint_from_serde_name(r.str()!) ?? INVALID_MSGPACK~! };
			case "scrollToPoint":
				*d = { .kind = SCROLL_TO_POINT, .scroll_to_point = r.point()! };
			case "setScrollOffset":
				*d = { .kind = SET_SCROLL_OFFSET, .set_scroll_offset = r.point()! };
			case "setTextSelection":
				r.expect_array(2)!;
				TextPosition anchor = r.text_position()!;
				*d = { .kind = SET_TEXT_SELECTION, .set_text_selection = { anchor, r.text_position()! } };
			default:
				return INVALID_MSGPACK~;
		}
	}
	if (used) *used = r.pos;
	return request;
}

fn void? MsgpackIn.read_tree_update(&self, Allocator allocator, TreeUpdate* update) @private
{
	self.expect_array(4)!;
	usz n = self.array()!;
	for (usz i = 0; i < n; i++)
	{
		self.expect_array(2)!;
		NodeId id = (NodeId)self.u64()!;
		update.push(id, self.node(allocator)!);
	}
	if (!self.nil())
	{
		self.expect_array(3)!;
		update.has_tree = true;
		update.tree = tree_info::new((NodeId)self.u64()!);
		if (!self.nil())
		{
			update.tree.has_toolkit_name = true;
			update.tree.toolkit_name = self.str()!.copy(allocator);
		}
		if (!self.nil())
		{
			update.tree.has_toolkit_version = true;
			update.tree.toolkit_version = self.str()!.copy(allocator);
		}
	}
	update.tree_id = self.tree_id()!;
	update.focus = (NodeId)self.u64()!;
}
