<*
 Saving and restoring the persistent parts of egui::Memory (what Rust egui serializes with the
 `persistence` feature): window/area positions and sizes, window collapsed states and sizes,
 collapsing header states and panel sizes. Focus, popups, scroll offsets and other per-frame
 state are not kept.

 The format is plain text, one record per line, ids as decimal u64:
   area <id> <x> <y> <w> <h> <has_size>
   window <id> <collapsed> <w> <h>
   collapsing <id> <open>
   panel <id> <size>
 eframe stores it under the "egui" key of its Storage.
*>
module egui;
import std::io;

<* Append the persistent state as text lines to `out` (Rust: `Memory`'s serde Serialize). *>
fn void Memory.save(&self, DString* out)
{
	self.areas.states.@each(; Id id, AreaState st) {
		out.appendf("area %d %.2f %.2f %.2f %.2f %d\n", (ulong)id, st.pivot_pos.x, st.pivot_pos.y, st.size.x, st.size.y, st.has_size ? 1 : 0);
	};
	self.data.map.@each(; IdTypeKey key, IdTypeEntry entry) {
		void* value = entry.value;
		switch (key.type)
		{
			case WindowState::typeid:
				WindowState* ws = value;
				if (ws.initialized) out.appendf("window %d %d %.2f %.2f\n", (ulong)key.id, ws.collapsed ? 1 : 0, ws.size.x, ws.size.y);
			case CollapsingState::typeid:
				CollapsingState* cs = value;
				if (cs.initialized) out.appendf("collapsing %d %d\n", (ulong)key.id, cs.open ? 1 : 0);
			case PanelState::typeid:
				PanelState* ps = value;
				if (ps.initialized) out.appendf("panel %d %.2f\n", (ulong)key.id, ps.size);
			default:
				break;
		}
	};
}

<*
 The persistent state as text, a single allocation from `allocator` that the caller frees with
 `text.free(allocator)` (never empty or a literal, even when there is nothing to save).
*>
fn String Memory.save_to_string(&self, Allocator allocator)
{
	DString out;
	out.init(tmem);
	self.save(&out);
	return out.str_view().copy(allocator);
}

<* Restore what `save` wrote; unknown or malformed lines are skipped (Rust: `Memory`'s serde Deserialize). *>
fn void Memory.load(&self, String text)
{
	@pool()
	{
		foreach (line : text.tsplit("\n"))
		{
			String[] f = line.trim().tsplit(" ");
			if (f.len < 3) continue;
			Id? id = (Id)f[1].to_ulong();
			if (catch id) continue;
			switch (f[0])
			{
				case "area":
					if (f.len < 7) continue;
					AreaState st = {
						.pivot_pos = { f[2].to_float() ?? 0, f[3].to_float() ?? 0 },
						.size = { f[4].to_float() ?? 0, f[5].to_float() ?? 0 },
						.has_size = f[6] == "1",
						.interactable = true,
					};
					self.areas.states.set(id, st);
				case "window":
					if (f.len < 5) continue;
					WindowState* ws = self.data.get_or_default(id, WindowState);
					*ws = { .initialized = true, .collapsed = f[2] == "1", .size = { f[3].to_float() ?? 0, f[4].to_float() ?? 0 } };
				case "collapsing":
					CollapsingState* cs = self.data.get_or_default(id, CollapsingState);
					*cs = { .initialized = true, .open = f[2] == "1" };
				case "panel":
					PanelState* ps = self.data.get_or_default(id, PanelState);
					*ps = { .initialized = true, .size = f[2].to_float() ?? 0 };
				default:
					break;
			}
		}
	};
}
