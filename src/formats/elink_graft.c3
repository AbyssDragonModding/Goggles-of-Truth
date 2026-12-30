// ELink: copying a call tree of one user into another user (new in 0.9.2, written in C3; after OotrR's
// src/oot_rando/formats/xlink.py graft_call, checked against the game's elink2.Product.110.belnk). Ice Traps use it to
// give child Link adult Link's ice shell: child Link's own frozen calls play a blank effect.
//
// More of the layout than elink.c3 reads:
//   header       0x50 condition table position (u64), 0x58 name table position (u64), both absolute; the users lie
//                between the asset parameter records and the condition table, one after another
//   a user       0x38-byte header: 0x04 local property count (u16), 0x08 call count (u32), 0x0c asset count (u32),
//                0x30 trigger area position (u64, from the user's start); then the local property names (u64 each),
//                the user parameters (u32 each), the calls' order by key name (u16 each), 4-aligned the calls, the
//                container area, and the trigger area (triggers name calls by their place in the call table)
//   a call       0x30 bytes: 0x00 key (u64, name table), 0x08 asset index (i16, -1 for a container), 0x0a flags
//                (u16, bit 0 container), 0x0c emit count, 0x10 parent call (i32, -1 at the top), 0x14 GUID (u32),
//                0x18 CRC-32 of the key (u32), 0x20 parameters (u64: the asset parameter record, or for a container
//                its place in the container area), 0x28 condition (u64, from the condition table; 0xffffffff none)
//   a container  type (u32: 0 switch, 3 blend, 4 and 6 sequence kinds, 5 grid), first and last child call (i32),
//                then the type's data: 0x20 bytes in all for a switch, 0x10 for the others; a grid is 0x28 bytes
//                with its row and column counts at 0x26 and 0x27, then 4 bytes per row, per column and per cell
//                (the cells name calls, -1 for an empty one)
//
// A grafted call keeps the source's key, asset parameter record and condition offsets (shared tables), so only the
// target user grows: the users after it, the condition table and the name table move. Asset parameter records
// appended at the end of the file (navi_colors does that) would move as well, so a file with any is refused; the
// generator grafts before Navi's colors are tinted.
module goggles::formats::elink;
import goggles::core::bytes;
import std::collections::list;

const usz CONDITION_TABLE_FIELD @local = 0x50;
const usz NAME_TABLE_FIELD @local = 0x58;
const usz USER_CALL_COUNT @local = 0x08;
const usz USER_ASSET_COUNT @local = 0x0c;
const usz USER_TRIGGER_AREA @local = 0x30;
const usz CALL_KEY @local = 0x00;
const usz CALL_ASSET_INDEX @local = 0x08;
const usz CALL_FLAGS @local = 0x0a;
const usz CALL_PARENT @local = 0x10;
const usz CALL_GUID @local = 0x14;
const usz CALL_KEY_HASH @local = 0x18;
const usz CALL_PARAMS @local = 0x20;
const usz CALL_CONDITION @local = 0x28;
const ulong NO_CONDITION @local = 0xffff_ffff;
const uint CONTAINER_SWITCH @local = 0;
const uint CONTAINER_GRID @local = 5;
const usz GRID_HEAD_LENGTH @local = 0x28;

// (the same position helpers as elink.c3's, which are local to that file)
fn sz? read_offset(usz position) @local
{
	if (position > (usz)sz::max) return bytes::INVALID_DATA~;
	return (sz)position;
}
fn ushort? read_u16_at(char[] data, usz position) @local => bytes::u16_at(data, read_offset(position)!);
fn uint? read_u32_at(char[] data, usz position) @local => bytes::u32_at(data, read_offset(position)!);
fn ulong? read_u64_at(char[] data, usz position) @local => bytes::u64_at(data, read_offset(position)!);
fn char[]? read_c_string_at(char[] data, usz position) @local => bytes::c_string_at(data, read_offset(position)!);
fn usz align_position_up(usz n, usz alignment) @local => (n + alignment - 1) & ~(alignment - 1);

<* One call's 0x30 bytes. *>
struct CallRecord @local
{
	char[0x30] raw;
}

// (every read below stays inside the record's fixed 0x30 bytes, so these can't fail)
fn uint CallRecord.u32(&self, usz at) @local => self.raw[at] | (uint)self.raw[at + 1] << 8 | (uint)self.raw[at + 2] << 16 | (uint)self.raw[at + 3] << 24;
fn ulong CallRecord.u64(&self, usz at) @local => self.u32(at) | (ulong)self.u32(at + 4) << 32;
fn void CallRecord.put_u32(&self, usz at, uint value) @local
{
	for (usz k = 0; k < 4; k++) self.raw[at + k] = (char)(value >> (8 * k));
}
fn void CallRecord.put_u64(&self, usz at, ulong value) @local
{
	self.put_u32(at, (uint)value);
	self.put_u32(at + 4, (uint)(value >> 32));
}
fn bool CallRecord.is_container(&self) @local => (self.raw[CALL_FLAGS] & CONTAINER_FLAG) != 0;
fn int CallRecord.parent(&self) @local => (int)self.u32(CALL_PARENT);
fn short CallRecord.asset_index(&self) @local => (short)(self.raw[CALL_ASSET_INDEX] | (ushort)self.raw[CALL_ASSET_INDEX + 1] << 8);
fn void CallRecord.set_asset_index(&self, short index) @local
{
	self.raw[CALL_ASSET_INDEX] = (char)(ushort)index;
	self.raw[CALL_ASSET_INDEX + 1] = (char)((ushort)index >> 8);
}

<* A user taken apart: what graft_call changes, and the rest as it is. *>
struct XlinkUser @local
{
	usz start;
	usz end;
	char[USER_HEADER_LENGTH] header;
	<* the local property names and user parameters *>
	char[] prefix;
	List{ushort} key_order;
	List{CallRecord} calls;
	char[] containers;
	char[] triggers;
}

<* The file's users: where each starts, and the tables after them. *>
struct XlinkLayout @local
{
	usz user_count;
	usz user_pos_table_pos;
	usz condition_pos;
	usz name_pos;
	usz user_param_count;
}

fn XlinkLayout? layout_of(char[] data) @local
{
	ElinkTable table = parse(data)!;
	return {
		.user_count = table.user_count,
		.user_pos_table_pos = table.user_pos_table_pos,
		.condition_pos = bytes::u64_at(data, CONDITION_TABLE_FIELD)!,
		.name_pos = table.name_table_pos,
		.user_param_count = table.user_param_count,
	};
}

fn usz? user_start_at(char[] data, XlinkLayout* layout, usz user_index) @local
{
	return (usz)read_u64_at(data, layout.user_pos_table_pos + 8 * user_index)!;
}

<* The user called `user_name`, taken apart (copies in `allocator`). *>
fn XlinkUser? read_user(Allocator allocator, char[] data, XlinkLayout* layout, String user_name) @local
{
	ElinkTable table = parse(data)!;
	usz start = table.find_user(user_name)!;
	// it ends where the next user starts, or at the condition table
	usz end = layout.condition_pos;
	for (usz index = 0; index < layout.user_count; index++)
	{
		usz other = user_start_at(data, layout, index)!;
		if (other > start && other < end) end = other;
	}
	if (end > (usz)data.len || start + USER_HEADER_LENGTH > end) return bytes::INVALID_DATA~;
	XlinkUser user = { .start = start, .end = end };
	user.header[..] = data[start : USER_HEADER_LENGTH];
	usz local_count = read_u16_at(data, start + 0x04)!;
	usz call_count = read_u32_at(data, start + USER_CALL_COUNT)!;
	usz order_pos = start + USER_HEADER_LENGTH + 8 * local_count + 4 * layout.user_param_count;
	usz call_pos = start + align_position_up(order_pos + 2 * call_count - start, 4);
	usz container_pos = call_pos + ASSET_CALL_LENGTH * call_count;
	usz trigger_pos = start + (usz)read_u64_at(data, start + USER_TRIGGER_AREA)!;
	if (container_pos > trigger_pos || trigger_pos > end) return bytes::INVALID_DATA~;
	user.prefix = data[start + USER_HEADER_LENGTH : order_pos - start - USER_HEADER_LENGTH];
	user.key_order.init(allocator);
	for (usz k = 0; k < call_count; k++) user.key_order.push(read_u16_at(data, order_pos + 2 * k)!);
	user.calls.init(allocator);
	for (usz k = 0; k < call_count; k++)
	{
		CallRecord call;
		call.raw[..] = data[call_pos + ASSET_CALL_LENGTH * k : ASSET_CALL_LENGTH];
		user.calls.push(call);
	}
	user.containers = data[container_pos : trigger_pos - container_pos];
	user.triggers = data[trigger_pos : end - trigger_pos];
	return user;
}

fn String? key_of(char[] data, XlinkLayout* layout, CallRecord* call) @local
{
	return (String)read_c_string_at(data, layout.name_pos + (usz)call.u64(CALL_KEY))!;
}

<* A container's type, first and last child, and its bytes in the user's container area. *>
struct ContainerInfo @local
{
	uint kind;
	int first;
	int last;
	char[] raw;
}

fn ContainerInfo? container_of(XlinkUser* user, usz index) @local
{
	CallRecord* call = &user.calls[(sz)(index)];
	usz at = (usz)call.u64(CALL_PARAMS);
	// the type and the two children first; the type's own size is checked below
	if (at + 12 > (usz)user.containers.len) return bytes::INVALID_DATA~;
	uint kind = bytes::u32_at(user.containers, (sz)at)!;
	usz size;
	switch (kind)
	{
		case CONTAINER_SWITCH: size = 0x20;
		case 3:
		case 4:
		case 6: size = 0x10;
		case CONTAINER_GRID:
			if (at + GRID_HEAD_LENGTH > (usz)user.containers.len) return bytes::INVALID_DATA~;
			usz rows = user.containers[at + 0x26];
			usz columns = user.containers[at + 0x27];
			size = GRID_HEAD_LENGTH + 4 * (rows + columns + rows * columns);
		default:
			// the random kinds keep counts elsewhere in the user header: not copied
			return bytes::INVALID_DATA~;
	}
	if (at + size > (usz)user.containers.len) return bytes::INVALID_DATA~;
	return {
		.kind = kind,
		.first = bytes::i32_at(user.containers, (sz)at + 4)!,
		.last = bytes::i32_at(user.containers, (sz)at + 8)!,
		.raw = user.containers[at : size],
	};
}

<* The children of call `index` (none for an asset). INVALID_DATA when a child doesn't name it as its parent. *>
fn usz[]? children_of(Allocator allocator, XlinkUser* user, usz index) @local
{
	if (!user.calls[(sz)(index)].is_container()) return {};
	ContainerInfo container = container_of(user, index)!;
	if (container.first < 0 || container.last < container.first || (usz)container.last >= (usz)user.calls.len()) return bytes::INVALID_DATA~;
	usz[] children = alloc::new_array(allocator, usz, (usz)(container.last - container.first + 1));
	foreach (usz k, &child : children)
	{
		*child = (usz)container.first + k;
		if (user.calls[(sz)(*child)].parent() != (int)index) return bytes::INVALID_DATA~;
	}
	return children;
}

<* The top-level call keyed `key`; NOT_FOUND unless there is exactly one. *>
fn usz? top_call(char[] data, XlinkLayout* layout, XlinkUser* user, String key) @local
{
	usz found_count = 0;
	usz found;
	foreach (usz index, &call : user.calls)
	{
		if (call.parent() != -1 || key_of(data, layout, call)! != key) continue;
		found = index;
		found_count++;
	}
	if (found_count != 1) return NOT_FOUND~;
	return found;
}

<* The call at `path`: a top-level key, then one child key per level. NOT_FOUND when one isn't there once. *>
fn usz? call_at(Allocator allocator, char[] data, XlinkLayout* layout, XlinkUser* user, String[] path) @local
{
	usz index = top_call(data, layout, user, path[0])!;
	foreach (key : path[1..])
	{
		usz found_count = 0;
		usz found;
		foreach (child : children_of(allocator, user, index)!)
		{
			if (key_of(data, layout, &user.calls[(sz)(child)])! != key) continue;
			found = child;
			found_count++;
		}
		if (found_count != 1) return NOT_FOUND~;
		index = found;
	}
	return index;
}

<*
 `data` where `target_user`'s top-level call `target_key` plays a copy of `source_user`'s call at `source_path` (a
 top-level key, then a child key per level) and everything under it. The target call keeps its key, GUID and lack of
 a condition (its triggers name it by place); the copied calls under it are added after the target's calls. Allocated
 in `allocator` (meant to be an arena).

 @require source_path.len > 0
 @return? NOT_FOUND : "a user or call isn't there (once)"
 @return? bytes::INVALID_DATA : "the file isn't laid out as expected, a container kind this code doesn't copy, a GUID the target already uses, or asset parameter records past the target user (see the module comment)"
*>
fn char[]? graft_call(Allocator allocator, char[] data, String source_user, String target_user, String target_key, String[] source_path)
{
	XlinkLayout layout = layout_of(data)!;
	ElinkTable table = parse(data)!;
	XlinkUser source = read_user(allocator, data, &layout, source_user)!;
	XlinkUser target = read_user(allocator, data, &layout, target_user)!;
	usz root = call_at(allocator, data, &layout, &source, source_path)!;
	usz slot = top_call(data, &layout, &target, target_key)!;
	refuse_records_after(data, &layout, &table, target.start)!;

	// the copied tree, each container's children in a row (as the game's own trees are)
	List{usz} order;
	order.init(allocator);
	order.push(root);
	for (usz k = 0; k < (usz)order.len(); k++)
	{
		foreach (child : children_of(allocator, &source, order[(sz)(k)])!) order.push(child);
	}
	// where each copied call goes in the target: the root takes the target call's place
	usz old_call_count = (usz)target.calls.len();
	usz[] new_index = alloc::new_array(allocator, usz, (usz)source.calls.len());
	new_index[root] = slot;
	for (usz k = 1; k < (usz)order.len(); k++) new_index[order[(sz)(k)]] = old_call_count + k - 1;

	short freed_asset = target.calls[(sz)(slot)].asset_index();
	bool has_freed_asset = !target.calls[(sz)(slot)].is_container() && freed_asset >= 0;
	uint asset_count = bytes::u32_at(&target.header, (sz)USER_ASSET_COUNT)!;
	bytes::Buffer containers;
	containers.init(allocator);
	containers.append(target.containers);
	foreach (usz k, call_index : order)
	{
		CallRecord record = source.calls[(sz)(call_index)];
		if (call_index == root)
		{
			CallRecord* kept = &target.calls[(sz)(slot)];
			record.put_u64(CALL_KEY, kept.u64(CALL_KEY));
			record.put_u32(CALL_GUID, kept.u32(CALL_GUID));
			record.put_u32(CALL_KEY_HASH, kept.u32(CALL_KEY_HASH));
			record.put_u64(CALL_CONDITION, NO_CONDITION);
			record.put_u32(CALL_PARENT, (uint)-1);
		}
		else
		{
			foreach (&existing : target.calls) if (existing.u32(CALL_GUID) == record.u32(CALL_GUID)) return bytes::INVALID_DATA~;
			record.put_u32(CALL_PARENT, (uint)new_index[(usz)record.parent()]);
		}
		if (record.is_container())
		{
			ContainerInfo container = container_of(&source, call_index)!;
			char[] copied = alloc::clone_slice(allocator, container.raw);
			bytes::put_i32(copied, 4, (int)new_index[(usz)container.first]);
			bytes::put_i32(copied, 8, (int)new_index[(usz)container.last]);
			if (container.kind == CONTAINER_GRID)
			{
				usz rows = copied[0x26];
				usz columns = copied[0x27];
				usz cells_at = GRID_HEAD_LENGTH + 4 * (rows + columns);
				for (usz cell = 0; cell < rows * columns; cell++)
				{
					int named = bytes::i32_at(copied, (sz)(cells_at + 4 * cell))!;
					if (named >= 0) bytes::put_i32(copied, (sz)(cells_at + 4 * cell), (int)new_index[(usz)named]);
				}
			}
			containers.align_to(4);
			record.put_u64(CALL_PARAMS, (ulong)containers.len());
			containers.append(copied);
		}
		else if (has_freed_asset)
		{
			record.set_asset_index(freed_asset);
			has_freed_asset = false;
		}
		else
		{
			record.set_asset_index((short)asset_count);
			asset_count++;
		}
		if (call_index == root)
		{
			target.calls[(sz)(slot)] = record;
		}
		else
		{
			target.calls.push(record);
		}
	}
	bytes::put_u32(&target.header, (sz)USER_CALL_COUNT, (uint)target.calls.len());
	bytes::put_u32(&target.header, (sz)USER_ASSET_COUNT, asset_count);
	for (usz k = old_call_count; k < (usz)target.calls.len(); k++) target.key_order.push((ushort)k);
	sort_by_key(data, &layout, &target)!;

	// the user again: the triggers keep the same alignment, so everything after the user moves by a multiple of 8
	usz head_length = align_position_up(USER_HEADER_LENGTH + (usz)target.prefix.len + 2 * (usz)target.key_order.len(), 4)
		+ ASSET_CALL_LENGTH * (usz)target.calls.len();
	usz old_trigger_area = (usz)bytes::u64_at(&target.header, (sz)USER_TRIGGER_AREA)!;
	usz trigger_area = head_length + (usz)containers.len();
	containers.append_zeros((sz)((old_trigger_area - trigger_area) & 7));
	bytes::put_u64(&target.header, (sz)USER_TRIGGER_AREA, (ulong)(head_length + (usz)containers.len()));
	bytes::Buffer user_bytes;
	user_bytes.init(allocator);
	user_bytes.append(&target.header);
	user_bytes.append(target.prefix);
	foreach (place : target.key_order) user_bytes.append_u16(place);
	user_bytes.align_to(4);
	foreach (&call : target.calls) user_bytes.append(&call.raw);
	user_bytes.append(containers.bytes());
	user_bytes.append(target.triggers);
	usz old_size = target.end - target.start;
	usz new_size = (usz)user_bytes.len();
	usz delta = new_size - old_size;
	if (new_size < old_size || delta % 8 != 0) return bytes::INVALID_DATA~;

	bytes::Buffer out;
	out.init(allocator);
	out.append(data[:target.start]);
	out.append(user_bytes.bytes());
	out.append(data[target.end..]);
	char[] result = out.bytes();
	bytes::put_u32(result, 0x04, (uint)result.len);
	bytes::put_u64(result, (sz)CONDITION_TABLE_FIELD, (ulong)(layout.condition_pos + delta));
	bytes::put_u64(result, (sz)NAME_TABLE_FIELD, (ulong)(layout.name_pos + delta));
	for (usz index = 0; index < layout.user_count; index++)
	{
		usz start = user_start_at(data, &layout, index)!;
		if (start > target.start) bytes::put_u64(result, (sz)(layout.user_pos_table_pos + 8 * index), (ulong)(start + delta));
	}
	return result;
}

<* INVALID_DATA when any user's asset call names a parameter record after `position` (see the module comment). *>
fn void? refuse_records_after(char[] data, XlinkLayout* layout, ElinkTable* table, usz position) @local
{
	for (usz index = 0; index < layout.user_count; index++)
	{
		usz user_pos = user_start_at(data, layout, index)!;
		usz call_count = table.asset_call_count(user_pos)!;
		for (usz k = 0; k < call_count; k++)
		{
			AssetCall call = table.asset_call(user_pos, k)!;
			if (!call.is_container && table.asset_param_base + (usz)call.param_start >= position) return bytes::INVALID_DATA~;
		}
	}
}

<* The calls' order by key name, byte by byte; calls with the same key keep their order (OotrR: Python's stable sort). *>
fn void? sort_by_key(char[] data, XlinkLayout* layout, XlinkUser* user) @local
{
	usz count = (usz)user.key_order.len();
	for (usz k = 1; k < count; k++)
	{
		ushort moving = user.key_order[(sz)(k)];
		String moving_key = key_of(data, layout, &user.calls[(sz)(moving)])!;
		usz place = k;
		while (place > 0)
		{
			String before = key_of(data, layout, &user.calls[(sz)user.key_order[(sz)(place - 1)]])!;
			if (compare_key_bytes(before, moving_key) <= 0) break;
			user.key_order[(sz)(place)] = user.key_order[(sz)(place - 1)];
			place--;
		}
		user.key_order[(sz)(place)] = moving;
	}
}

fn int compare_key_bytes(String a, String b) @local
{
	usz shorter = a.len < b.len ? a.len : b.len;
	for (usz k = 0; k < shorter; k++)
	{
		if (a[k] != b[k]) return a[k] < b[k] ? -1 : 1;
	}
	if (a.len == b.len) return 0;
	return a.len < b.len ? -1 : 1;
}

<* The keys of the call tree at `path` of `user_name`, depth first ("" for none): for tests and checks. *>
fn String[]? call_tree_keys(Allocator allocator, char[] data, String user_name, String[] path)
{
	XlinkLayout layout = layout_of(data)!;
	XlinkUser user = read_user(allocator, data, &layout, user_name)!;
	usz root = call_at(allocator, data, &layout, &user, path)!;
	List{String} keys;
	keys.init(allocator);
	List{usz} order;
	order.init(allocator);
	order.push(root);
	for (usz k = 0; k < (usz)order.len(); k++)
	{
		keys.push(key_of(data, &layout, &user.calls[(sz)order[(sz)k]])!);
		foreach (child : children_of(allocator, &user, order[(sz)(k)])!) order.push(child);
	}
	return keys.array_view();
}

<* The parameter record of the asset call at `path` of `user_name` (from the asset parameter records); INVALID_DATA
   for a container: for tests and checks. *>
fn ulong? asset_record_at(Allocator allocator, char[] data, String user_name, String[] path)
{
	XlinkLayout layout = layout_of(data)!;
	XlinkUser user = read_user(allocator, data, &layout, user_name)!;
	CallRecord* call = &user.calls[(sz)call_at(allocator, data, &layout, &user, path)!];
	if (call.is_container()) return bytes::INVALID_DATA~;
	return call.u64(CALL_PARAMS);
}
