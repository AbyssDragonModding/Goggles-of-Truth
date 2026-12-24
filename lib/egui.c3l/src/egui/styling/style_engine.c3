<*
 The widget styling framework: the engine that resolves styles (a C3 extension).

 `StyleEngine` is owned by the `Context` (created on the first `Context.set_style_sheet`). It matches the
 installed sheet's rules against a widget and its `UiStack`, cascades them, caches the result by a hash of
 everything that can change it (kind, classes, states, the relevant features of every enclosing Ui), and runs
 the transitions of widgets whose look changed.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list, std::collections::map;

<* Deepest `UiStack` considered when matching ancestors. *>
const STYLE_MAX_DEPTH = 48;
<* Most scope classes (`Ui.@with_class`) collected for one widget. *>
const STYLE_MAX_SCOPE_CLASSES = 24;
<* The resolution cache is emptied when it grows past this many entries. *>
const STYLE_CACHE_LIMIT = 8192;
<* The `UiTags` key marking a style-class scope (see `Ui.@with_class`). *>
const String STYLE_SCOPE_TAG = "egui::styling::scope";

<*
 The `UiTags` key giving a `Ui` a style kind of its own (a `WidgetKind`; see `UiStackInfo.with_style_kind`): a
 toolbar's row is matched as `toolbar`, a command palette's area as `command_palette`.
*>
const String STYLE_KIND_TAG = "egui::styling::kind";

<* One `WidgetKind` per kind, for the borrowed tag values of `UiStackInfo.with_style_kind`. *>
WidgetKind[*] style_kind_values @private = WidgetKind::values;

<*
 Match the `Ui` as `kind` in selectors (`toolbar > button`) and as the kind of the frame shown directly in it
 (`Frame.show`, see `container_kind_of`), instead of the kind its `UiKind` gives. A C3 extension.
*>
fn UiStackInfo UiStackInfo.with_style_kind(self, WidgetKind kind)
{
	self.tags.insert(STYLE_KIND_TAG, &style_kind_values[kind.ordinal]);
	return self;
}

<* The kind the `Ui` is matched as: its `with_style_kind`, else the kind of its `UiKind`, else `ui`. *>
fn WidgetKind UiStack.style_kind(&self)
{
	if (try k = self.info.tags.get_downcast(STYLE_KIND_TAG, WidgetKind)) return *k;
	return self.info.has_kind ? self.info.kind.widget_kind() : WidgetKind.UI;
}

<* A texture usable as `background-image: texture(name)`. *>
struct StyleTexture
{
	TextureId id;
	Vec2 size;   // in texture pixels
}

<* A running (or finished) transition of one widget's look. *>
struct StyleTransition
{
	LookValues from;
	LookValues to;
	double start;        // input time the transition began
	float duration;      // seconds
	StyleEasing easing;
	ulong last_frame;    // last pass it was used (for garbage collection)
}

<* The values at input time `now` (eased), and whether the transition is still running. *>
fn LookValues StyleTransition.current(&self, double now, bool* running)
{
	*running = false;
	if (self.duration <= 0.0f) return self.to;
	float p = (float)((now - self.start) / (double)self.duration);
	if (p >= 1.0f) return self.to;
	*running = true;
	return self.from.lerp(&self.to, self.easing.apply(math::max(p, 0.0f)));
}

<* What is being styled: the subject and where it is. *>
struct StyleQuery
{
	WidgetKind kind;
	Id id;
	ClassName[] classes;   // its own classes
	StyleStates states;
	UiStack* parent;       // the Ui it is in (its ancestors start here); may be null
	bool is_ui;            // the subject is a container Ui (window, panel, frame, ...)
}

<* Resolves styles for one `Context`. Owns its caches; `free` releases them. *>
struct StyleEngine
{
	Allocator allocator;
	StyleSheet* sheet;                          // borrowed; null: styling off
	uint sheet_generation;                      // generation of `sheet` the cache was built for
	HashMap{ulong, StyleProps} cache;
	HashMap{Id, StyleTransition} transitions;
	HashMap{Id, StyleTexture} textures;         // by `id::new(name)`
	ulong cache_hits;
	ulong cache_misses;
	ulong last_gc_frame;
}

<* Set up empty caches allocated with `allocator`. *>
fn void StyleEngine.init(&self, Allocator allocator)
{
	*self = { .allocator = allocator };
	self.cache.init(allocator);
	self.transitions.init(allocator);
	self.textures.init(allocator);
}

<* Release the caches. *>
fn void StyleEngine.free(&self)
{
	self.cache.free();
	self.transitions.free();
	self.textures.free();
	self.sheet = null;
}

<* Install `sheet` (borrowed; null turns styling off) and drop everything cached for the previous one. *>
fn void StyleEngine.set_sheet(&self, StyleSheet* sheet)
{
	self.sheet = sheet;
	self.cache.clear();
	self.sheet_generation = sheet ? sheet.generation : 0;
}

<* Is this Ui a `MenuBar` (matched by `menu_bar`, and by `menu` as before)? *>
fn bool UiStack.is_menu_bar(&self)
{
	if (!self.info.has_kind || self.info.kind != MENU) return false;
	if (try config = self.tags().get_downcast(menu_config::MENU_CONFIG_TAG, MenuConfig)) return config.bar;
	return false;
}

<* Hash of a class list, independent of order. *>
fn ulong classes_hash(ClassName[] classes) @private
{
	ulong h;
	foreach (c : classes) h ^= (ulong)id::new(c);
	return h;
}

<*
 The cascaded properties for `q`: inherited properties of the rules matching each enclosing Ui (outermost
 first), then every rule matching the subject, in (specificity, source order). Cached.
*>
fn StyleProps StyleEngine.resolve(&self, StyleQuery* q)
{
	StyleSheet* sheet = self.sheet;
	if (!sheet) return {};
	if (sheet.generation != self.sheet_generation)
	{
		self.cache.clear();
		self.sheet_generation = sheet.generation;
	}
	StyleNode[STYLE_MAX_DEPTH] anc;
	usz n = 0;
	ClassName[STYLE_MAX_SCOPE_CLASSES] scope;
	usz sn = 0;
	StyleStates states = q.states.with_inactive();
	Id key = id::new(q.kind.css).with_int((ulong)(char)states).with_int(classes_hash(q.classes)).with_int(q.is_ui ? 1 : 2);
	if (sheet.uses_ids) key = key.with_int((ulong)q.id);
	for (UiStack* s = q.parent; s && n < STYLE_MAX_DEPTH; s = s.parent)
	{
		bool is_scope = s.info.tags.contains(STYLE_SCOPE_TAG);
		StyleNode node = {
			.kind = s.style_kind(),
			.menu_bar = s.is_menu_bar(),
			.is_ui = true,
			.id = s.scope_id,
			.classes = s.classes.as_slice(),
			.scope = is_scope,
		};
		anc[n++] = node;
		ulong sig = (ulong)node.kind.ordinal * 0x9E3779B97F4A7C15UL ^ classes_hash(node.classes) ^ (is_scope ? 0x5555UL : 0UL) ^ (node.menu_bar ? 0xA0A0UL : 0UL);
		if (sheet.uses_ids) sig ^= (ulong)node.id * 31;
		key = key.with_int(sig);
		if (is_scope)
		{
			foreach (c : node.classes) if (sn < STYLE_MAX_SCOPE_CLASSES) scope[sn++] = c;
		}
	}
	if (try hit = self.cache.get((ulong)key))
	{
		self.cache_hits++;
		return hit;
	}
	self.cache_misses++;
	StyleProps out;
	StylePropBits inherited = inherited_prop_mask();
	// Inherited properties, from the outermost Ui inwards. `acc` holds the scope classes above level i.
	ClassName[STYLE_MAX_SCOPE_CLASSES] acc;
	usz an = 0;
	for (usz level = n; level > 0; level--)
	{
		usz i = level - 1;
		StyleNode* node = &anc[i];
		foreach (&r : sheet.rules)
		{
			if (!r.has_inherited) continue;
			if (r.selector.matches(node, acc[:an], {}, anc[i + 1:n - i - 1])) out.apply(&r.props, inherited);
		}
		if (node.scope)
		{
			foreach (c : node.classes) if (an < STYLE_MAX_SCOPE_CLASSES) acc[an++] = c;
		}
	}
	StyleNode subject = { .kind = q.kind, .is_ui = q.is_ui, .id = q.id, .classes = q.classes };
	foreach (&r : sheet.rules)
	{
		if (r.selector.matches(&subject, scope[:sn], states, anc[:n])) out.apply(&r.props);
	}
	if (self.cache.len() >= STYLE_CACHE_LIMIT) self.cache.clear();
	self.cache.set((ulong)key, out);
	return out;
}

<*
 Move the look of widget `id` towards `target` over `duration` seconds (from wherever it currently is), using
 the context's input time like `Context.animate_value_with_time`, and request a repaint while it runs. A
 duration of 0 jumps (and forgets the widget).
*>
fn LookValues StyleEngine.transition(&self, Context* ctx, Id id, LookValues target, float duration, StyleEasing easing)
{
	double now = ctx.input_.time;
	StyleTransition*? t = self.transitions.get_ref(id);
	if (catch t)
	{
		if (duration > 0.0f) self.transitions.set(id, { target, target, now, 0.0f, easing, ctx.frame_nr });
		return target;
	}
	t.last_frame = ctx.frame_nr;
	if (!t.to.eq(&target))
	{
		bool was_running;
		LookValues cur = t.current(now, &was_running);
		t.from = cur;
		t.to = target;
		t.start = now;
		t.duration = duration;
		t.easing = easing;
	}
	bool running;
	LookValues v = t.current(now, &running);
	if (running) ctx.request_repaint();
	self.collect_garbage(ctx);
	return v;
}

<* Forget transitions not used for a while (checked every 300 passes). *>
fn void StyleEngine.collect_garbage(&self, Context* ctx)
{
	if (ctx.frame_nr < self.last_gc_frame + 300) return;
	self.last_gc_frame = ctx.frame_nr;
	@pool()
	{
		List{Id} stale;
		stale.tinit();
		self.transitions.@each(; Id id, StyleTransition tr) {
			if (tr.last_frame + 300 < ctx.frame_nr) stale.push(id);
		};
		foreach (id : stale) self.transitions.remove(id);
	};
}

<* Register `id` (`size` texture pixels) as `texture(name)` for `background-image`. *>
fn void StyleEngine.register_texture(&self, String name, TextureId tex, Vec2 size) => self.textures.set(id::new(name), { tex, size });

<* The texture of a `background-image` value (`texture:<name>`, or a uri loaded through the image loaders). @return? NOT_FOUND *>
fn StyleTexture? StyleEngine.texture(&self, Context* ctx, String image)
{
	if (image.starts_with("texture:")) return self.textures.get(id::new(image[8..]));
	TextureHandle h = ctx.try_load_texture({ .uri = image })!;
	return { h.id, h.resolution_vec2() };
}

// ---------------------------------------------------------------------------
// WidgetLook

<* What a styled widget paints: its kind and states, the animated values and the cascaded properties. *>
struct WidgetLook
{
	WidgetKind kind;
	StyleStates states;
	LookValues v;
	StyleProps props;
}

<*
 Does painting this look need more than egui's own rect painting (a gradient, shadows, per-side borders, a
 background image, an outline)? If not, widgets keep painting with the `WidgetVisuals` it wrote.
*>
fn bool WidgetLook.is_rich(&self)
{
	if (self.v.fill.is_gradient() || self.v.shadow_count > 0 || !self.v.uniform_border()) return true;
	if (self.props.has(BACKGROUND_IMAGE) && self.props.background_image.len > 0) return true;
	return self.v.outline_width > 0 && self.v.outline_color[3] != 0;
}

<* The solid fill color the widget's own painting should use (a gradient's middle color), opacity applied. *>
fn Color32 WidgetLook.fill_color(&self) => self.v.fade(self.v.fill.average_color());
<* The text color, opacity applied. *>
fn Color32 WidgetLook.text_color(&self) => self.v.fade(self.v.text_color);
<* The accent color (check marks, knobs, handles), opacity applied. *>
fn Color32 WidgetLook.accent_color(&self) => self.v.fade(self.v.accent_color);

<* Write the look into egui visuals: fills, border, corner radius, foreground stroke, expansion. *>
fn void WidgetLook.write_visuals(&self, WidgetVisuals* w)
{
	Color32 fill = self.fill_color();
	w.bg_fill = fill;
	w.weak_bg_fill = fill;
	w.bg_stroke = { self.v.border_width[0], self.v.fade(self.v.border_color[0]) };
	w.corner_radius = self.v.corner_radius();
	w.fg_stroke = { self.v.stroke_width, self.text_color() };
	w.expansion = self.v.expansion;
}

<* Write the look into a frame: fill, uniform border, corner radius and (if representable) the first outer shadow. *>
fn void WidgetLook.write_frame(&self, Frame* f)
{
	f.fill_ = self.fill_color();
	f.stroke_ = { self.v.border_width[0], self.v.fade(self.v.border_color[0]) };
	f.corner_radius_ = self.v.corner_radius();
	f.shadow_ = epaint::SHADOW_NONE;
}

<* Lay the layout properties (padding, margin) over a frame's margins. *>
fn void WidgetLook.write_frame_margins(&self, Frame* f)
{
	f.inner_margin_ = self.props.padding_or(f.inner_margin_);
	f.outer_margin_ = self.props.margin_or(f.outer_margin_);
}
