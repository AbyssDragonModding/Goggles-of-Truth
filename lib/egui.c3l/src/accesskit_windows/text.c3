<*
 The UIA text pattern (Rust: text.rs and the `UIA_TextPatternId` part of node.rs): `ITextProvider` on the
 `PlatformNode` of every node that supports text ranges, and `PlatformRange`, the `ITextRangeProvider` of a
 `WeakTextRange`.

 C3: Rust keeps each range in an `RwLock` next to a `Weak<Context>`; here the range is guarded by the context's lock
 (every method takes it) and the range holds a context reference, checking `Context.alive` like the node providers.
 Some text range methods take another text range interface pointer as a parameter. Like Rust, we assume that
 AccessKit is the only UIA provider within this process (a pointer with another vtable is rejected with E_INVALIDARG).
*>
module accesskit_windows @feat(WIN32);
import accesskit, accesskit_consumer, accesskit_windows::ffi, std::atomic, std::collections::list;

alias Position @local = accesskit_consumer::Position;
alias TextRange @local = accesskit_consumer::TextRange;
alias WeakTextRange @local = accesskit_consumer::WeakTextRange;

// ---------------------------------------------------------------------------------------------------------------------
// Moving positions (Rust: the free functions of text.rs)

<* Rust: `position_from_endpoint`. *>
fn Position? position_from_endpoint(TextRange* range, int endpoint) @private
{
	switch (endpoint)
	{
		case ffi::TEXT_PATTERN_RANGE_ENDPOINT_START: return range.start_position();
		case ffi::TEXT_PATTERN_RANGE_ENDPOINT_END: return range.end_position();
		default: return INVALID_ARG~;
	}
}

<* Rust: `weak_comparable_position_from_endpoint`. *>
fn accesskit_consumer::Comparable? weak_comparable_position_from_endpoint(WeakTextRange* range, int endpoint) @private
{
	switch (endpoint)
	{
		case ffi::TEXT_PATTERN_RANGE_ENDPOINT_START: return range.get_start_comparable();
		case ffi::TEXT_PATTERN_RANGE_ENDPOINT_END: return range.get_end_comparable();
		default: return INVALID_ARG~;
	}
}

<* Rust: `set_endpoint_position`. *>
fn void? set_endpoint_position(TextRange* range, int endpoint, Position pos) @private
{
	switch (endpoint)
	{
		case ffi::TEXT_PATTERN_RANGE_ENDPOINT_START: range.set_start(pos);
		case ffi::TEXT_PATTERN_RANGE_ENDPOINT_END: range.set_end(pos);
		default: return INVALID_ARG~;
	}
}

<* Rust: `back_to_unit_start`. *>
fn Position? back_to_unit_start(Position start, int unit) @private
{
	switch (unit)
	{
		case ffi::TEXT_UNIT_CHARACTER:
			// If we get here, this position is at the start of a non-degenerate
			// range, so it's always at the start of a character.
			return start;
		case ffi::TEXT_UNIT_FORMAT: return start.is_format_start() ? start : start.backward_to_format_start();
		case ffi::TEXT_UNIT_WORD: return start.is_word_start() ? start : start.backward_to_word_start();
		case ffi::TEXT_UNIT_LINE: return start.is_line_start() ? start : start.backward_to_line_start();
		case ffi::TEXT_UNIT_PARAGRAPH: return start.is_paragraph_start() ? start : start.backward_to_paragraph_start();
		case ffi::TEXT_UNIT_PAGE: return start.is_page_start() ? start : start.backward_to_page_start();
		case ffi::TEXT_UNIT_DOCUMENT: return start.is_document_start() ? start : start.document_start();
		default: return INVALID_ARG~;
	}
}

<* Rust: `move_forward_to_start`. *>
fn Position? move_forward_to_start(Position pos, int unit) @private
{
	switch (unit)
	{
		case ffi::TEXT_UNIT_CHARACTER: return pos.forward_to_character_start();
		case ffi::TEXT_UNIT_FORMAT: return pos.forward_to_format_start();
		case ffi::TEXT_UNIT_WORD: return pos.forward_to_word_start();
		case ffi::TEXT_UNIT_LINE: return pos.forward_to_line_start();
		case ffi::TEXT_UNIT_PARAGRAPH: return pos.forward_to_paragraph_start();
		case ffi::TEXT_UNIT_PAGE: return pos.forward_to_page_start();
		case ffi::TEXT_UNIT_DOCUMENT: return pos.document_end();
		default: return INVALID_ARG~;
	}
}

<* Rust: `move_forward_to_end`. *>
fn Position? move_forward_to_end(Position pos, int unit) @private
{
	switch (unit)
	{
		case ffi::TEXT_UNIT_CHARACTER: return pos.forward_to_character_end();
		case ffi::TEXT_UNIT_FORMAT: return pos.forward_to_format_end();
		case ffi::TEXT_UNIT_WORD: return pos.forward_to_word_end();
		case ffi::TEXT_UNIT_LINE: return pos.forward_to_line_end();
		case ffi::TEXT_UNIT_PARAGRAPH: return pos.forward_to_paragraph_end();
		case ffi::TEXT_UNIT_PAGE: return pos.forward_to_page_end();
		case ffi::TEXT_UNIT_DOCUMENT: return pos.document_end();
		default: return INVALID_ARG~;
	}
}

<* Rust: `move_backward`. *>
fn Position? move_backward(Position pos, int unit) @private
{
	switch (unit)
	{
		case ffi::TEXT_UNIT_CHARACTER: return pos.backward_to_character_start();
		case ffi::TEXT_UNIT_FORMAT: return pos.backward_to_format_start();
		case ffi::TEXT_UNIT_WORD: return pos.backward_to_word_start();
		case ffi::TEXT_UNIT_LINE: return pos.backward_to_line_start();
		case ffi::TEXT_UNIT_PARAGRAPH: return pos.backward_to_paragraph_start();
		case ffi::TEXT_UNIT_PAGE: return pos.backward_to_page_start();
		case ffi::TEXT_UNIT_DOCUMENT: return pos.document_start();
		default: return INVALID_ARG~;
	}
}

<* Move `pos` by `count` units (negative: backward); `moved` gets the units actually moved. Rust: `move_position`. *>
fn Position? move_position(Position pos, int unit, bool to_end, int count, int* moved) @private
{
	bool forward = count > 0;
	int n = forward ? count : -count;
	int done = 0;
	for (int i = 0; i < n; i++)
	{
		bool at_end = forward ? pos.is_document_end() : pos.is_document_start();
		if (at_end) break;
		if (forward)
		{
			pos = to_end ? move_forward_to_end(pos, unit)! : move_forward_to_start(pos, unit)!;
		}
		else
		{
			pos = move_backward(pos, unit)!;
		}
		done++;
	}
	*moved = forward ? done : -done;
	return pos;
}

// ---------------------------------------------------------------------------------------------------------------------
// Attribute values (Rust: the `From<...> for Variant` impls of util.rs)

<* UIA's reserved "mixed attribute" value. *>
fn Variant mixed_attribute_value() @private
{
	void* value;
	ffi::uia_get_reserved_mixed_attribute_value(&value);
	return { .vt = ffi::VT_UNKNOWN, .punk_val = value };
}

<* UIA's reserved "not supported" value. *>
fn Variant not_supported_value() @private
{
	void* value;
	ffi::uia_get_reserved_not_supported_value(&value);
	return { .vt = ffi::VT_UNKNOWN, .punk_val = value };
}

<* A `RangePropertyValue` as a VARIANT: the reserved mixed value, VT_EMPTY for none, else `#value`. *>
macro Variant @range_attribute(rv, #value) @private
{
	if (rv.is_mixed) return mixed_attribute_value();
	if (!rv.is_some) return variant::empty();
	return #value;
}

<* Rust: `From<Color> for Variant` (0x00BBGGRR). *>
fn Variant color_variant(accesskit::Color c) @private
	=> variant::from_i32((int)c.r | ((int)c.g << 8) | ((int)c.b << 16));

<* Rust: `From<TextDecorationStyle> for Variant`. *>
fn int decoration_style(accesskit::TextDecorationStyle style) @private
{
	switch (style)
	{
		case SOLID: return ffi::TEXT_DECORATION_LINE_STYLE_SINGLE;
		case DOTTED: return ffi::TEXT_DECORATION_LINE_STYLE_DOT;
		case DASHED: return ffi::TEXT_DECORATION_LINE_STYLE_DASH;
		case DOUBLE: return ffi::TEXT_DECORATION_LINE_STYLE_DOUBLE;
		case WAVY: return ffi::TEXT_DECORATION_LINE_STYLE_WAVY;
	}
}

<* Rust: `From<TextAlign> for Variant`. *>
fn int horizontal_alignment(accesskit::TextAlign align) @private
{
	switch (align)
	{
		case LEFT: return ffi::HORIZONTAL_TEXT_ALIGNMENT_LEFT;
		case RIGHT: return ffi::HORIZONTAL_TEXT_ALIGNMENT_RIGHT;
		case CENTER: return ffi::HORIZONTAL_TEXT_ALIGNMENT_CENTERED;
		case JUSTIFY: return ffi::HORIZONTAL_TEXT_ALIGNMENT_JUSTIFIED;
	}
}

<* The value of text attribute `id` over `range`. Rust: `GetAttributeValue`. *>
fn Variant text_attribute_value(TextRange* range, int id) @private
{
	switch (id)
	{
		case ffi::UIA_IS_READ_ONLY_ATTRIBUTE_ID:
			// TBD: do we ever want to support mixed read-only/editable text?
			return variant::from_bool(range.get_node().is_read_only());
		case ffi::UIA_CARET_POSITION_ATTRIBUTE_ID:
			int value = ffi::CARET_POSITION_UNKNOWN;
			if (range.is_degenerate())
			{
				Position pos = range.start_position();
				if (pos.is_line_start())
				{
					value = ffi::CARET_POSITION_BEGINNING_OF_LINE;
				}
				else if (pos.is_line_end())
				{
					value = ffi::CARET_POSITION_END_OF_LINE;
				}
			}
			return variant::from_i32(value);
		case ffi::UIA_CULTURE_ATTRIBUTE_ID:
			var rv @safeinfer = range.language();
			return @range_attribute(rv, locale_name_variant(rv.value));
		case ffi::UIA_FONT_NAME_ATTRIBUTE_ID:
			var rv @safeinfer = range.font_family();
			return @range_attribute(rv, variant::from_str(rv.value));
		case ffi::UIA_FONT_SIZE_ATTRIBUTE_ID:
			var rv @safeinfer = range.font_size();
			return @range_attribute(rv, variant::from_f64((double)rv.value));
		case ffi::UIA_FONT_WEIGHT_ATTRIBUTE_ID:
			var rv @safeinfer = range.font_weight();
			return @range_attribute(rv, variant::from_i32((int)rv.value));
		case ffi::UIA_IS_ITALIC_ATTRIBUTE_ID:
			var rv @safeinfer = range.is_italic();
			return @range_attribute(rv, variant::from_bool(rv.value));
		case ffi::UIA_BACKGROUND_COLOR_ATTRIBUTE_ID:
			var rv @safeinfer = range.background_color();
			return @range_attribute(rv, color_variant(rv.value));
		case ffi::UIA_FOREGROUND_COLOR_ATTRIBUTE_ID:
			var rv @safeinfer = range.foreground_color();
			return @range_attribute(rv, color_variant(rv.value));
		case ffi::UIA_OVERLINE_STYLE_ATTRIBUTE_ID:
			var rv @safeinfer = range.overline();
			return @range_attribute(rv, variant::from_i32(decoration_style(rv.value.style)));
		case ffi::UIA_OVERLINE_COLOR_ATTRIBUTE_ID:
			var rv @safeinfer = range.overline();
			return @range_attribute(rv, color_variant(rv.value.color));
		case ffi::UIA_STRIKETHROUGH_STYLE_ATTRIBUTE_ID:
			var rv @safeinfer = range.strikethrough();
			return @range_attribute(rv, variant::from_i32(decoration_style(rv.value.style)));
		case ffi::UIA_STRIKETHROUGH_COLOR_ATTRIBUTE_ID:
			var rv @safeinfer = range.strikethrough();
			return @range_attribute(rv, color_variant(rv.value.color));
		case ffi::UIA_UNDERLINE_STYLE_ATTRIBUTE_ID:
			var rv @safeinfer = range.underline();
			return @range_attribute(rv, variant::from_i32(decoration_style(rv.value.style)));
		case ffi::UIA_UNDERLINE_COLOR_ATTRIBUTE_ID:
			var rv @safeinfer = range.underline();
			return @range_attribute(rv, color_variant(rv.value.color));
		case ffi::UIA_HORIZONTAL_TEXT_ALIGNMENT_ATTRIBUTE_ID:
			var rv @safeinfer = range.text_align();
			return @range_attribute(rv, variant::from_i32(horizontal_alignment(rv.value)));
		case ffi::UIA_IS_SUBSCRIPT_ATTRIBUTE_ID:
			var rv @safeinfer = range.vertical_offset();
			return @range_attribute(rv, variant::from_bool(rv.value == SUBSCRIPT));
		case ffi::UIA_IS_SUPERSCRIPT_ATTRIBUTE_ID:
			var rv @safeinfer = range.vertical_offset();
			return @range_attribute(rv, variant::from_bool(rv.value == SUPERSCRIPT));
		default:
			// TODO: implement more attributes
			return not_supported_value();
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// PlatformRange: ITextRangeProvider

alias TextRangeCompareFn = fn int(void* this, void* range, int* out);
alias TextRangeCompareEndpointsFn = fn int(void* this, int endpoint, void* target, int target_endpoint, int* out);
alias TextRangeFindAttributeFn = fn int(void* this, int attribute_id, Variant value, int backward, void** out);
alias TextRangeFindTextFn = fn int(void* this, Bstr text, int backward, int ignore_case, void** out);
alias TextRangeMoveFn = fn int(void* this, int unit, int count, int* out);
alias TextRangeMoveEndpointByUnitFn = fn int(void* this, int endpoint, int unit, int count, int* out);
alias TextRangeMoveEndpointByRangeFn = fn int(void* this, int endpoint, void* target, int target_endpoint);

<* The vtable of ITextRangeProvider (UIAutomationCore.h order). *>
struct ITextRangeProviderVtbl
{
	inline ffi::IUnknownVtbl unknown;
	ffi::ComGetPtrFn clone;
	TextRangeCompareFn compare;
	TextRangeCompareEndpointsFn compare_endpoints;
	ffi::ComSetIntFn expand_to_enclosing_unit;
	TextRangeFindAttributeFn find_attribute;
	TextRangeFindTextFn find_text;
	ffi::ComIntGetVariantFn get_attribute_value;
	ffi::ComGetSafeArrayFn get_bounding_rectangles;
	ffi::ComGetPtrFn get_enclosing_element;
	ffi::ComIntGetPtrFn get_text;
	TextRangeMoveFn move;
	TextRangeMoveEndpointByUnitFn move_endpoint_by_unit;
	TextRangeMoveEndpointByRangeFn move_endpoint_by_range;
	ffi::ComCallFn select;
	ffi::ComCallFn add_to_selection;
	ffi::ComCallFn remove_from_selection;
	ffi::ComSetIntFn scroll_into_view;
	ffi::ComGetSafeArrayFn get_children;
}

<*
 The ITextRangeProvider of a text range. Rust: `text::PlatformRange`. Reference counted (COM); holds a reference to
 its `Context` and a `WeakTextRange` allocated with the context's allocator (guarded by the context's lock).
*>
struct PlatformRange
{
	ITextRangeProviderVtbl* vtbl;
	Atomic{uint} ref_count;
	Context* context;
	WeakTextRange state;
}

<* A new range provider with one reference (the caller's). Call with the context's lock held. Rust: `PlatformRange::new`. *>
fn PlatformRange* new_platform_range(Context* context, TextRange* range)
{
	context.retain();
	PlatformRange* r = alloc::new(context.allocator, PlatformRange, {
		.vtbl = &g_text_range_vtbl,
		.context = context,
		.state = range.downgrade(context.allocator),
	});
	r.ref_count.store(1);
	return r;
}

fn uint PlatformRange.add_ref(&self) => self.ref_count.add(1) + 1;

fn uint PlatformRange.release(&self)
{
	uint count = self.ref_count.sub(1) - 1;
	if (count) return count;
	Context* context = self.context;
	self.state.free();
	alloc::free(context.allocator, self);
	context.release();
	return 0;
}

<* The PlatformRange behind an ITextRangeProvider pointer, if it is one of ours. *>
fn PlatformRange*? range_from_interface(void* other) @private
{
	if (!other) return INVALID_ARG~;
	PlatformRange* r = other;
	if (r.vtbl != &g_text_range_vtbl) return INVALID_ARG~;
	return r;
}

<* Lock the context if the adapter still exists; the caller unlocks. *>
fn void? PlatformRange.lock_context(&self)
{
	self.context.lock_tree();
	if (!self.context.alive)
	{
		self.context.unlock_tree();
		return ELEMENT_NOT_AVAILABLE~;
	}
}

<* The range in the current tree (call with the lock held). Rust: `upgrade_for_read`. *>
fn TextRange? PlatformRange.upgrade(&self)
	=> self.state.upgrade(self.context.state()) ?? ELEMENT_NOT_AVAILABLE~;

<* Store `range` as the new state (call with the lock held). Rust: `*state = range.downgrade()`. *>
fn void PlatformRange.store(&self, TextRange* range)
{
	WeakTextRange next = range.downgrade(self.context.allocator);
	self.state.free();
	self.state = next;
}

<* Lock and upgrade (Rust: `read`); the caller unlocks. *>
fn TextRange? PlatformRange.lock_range(&self)
{
	self.lock_context()!;
	TextRange? range = self.upgrade();
	if (catch f = range)
	{
		self.context.unlock_tree();
		return f~;
	}
	return range;
}

<* Rust: `Clone`. *>
fn PlatformRange* PlatformRange.clone_range(&self)
{
	self.context.lock_tree();
	defer self.context.unlock_tree();
	self.context.retain();
	PlatformRange* r = alloc::new(self.context.allocator, PlatformRange, {
		.vtbl = &g_text_range_vtbl,
		.context = self.context,
		.state = self.state.clone(self.context.allocator),
	});
	r.ref_count.store(1);
	return r;
}

<* Rust: `Compare` (a BOOL). *>
fn int? PlatformRange.compare(&self, void* other_ptr)
{
	PlatformRange* other = range_from_interface(other_ptr)!;
	self.context.lock_tree();
	defer self.context.unlock_tree();
	return self.context == other.context && self.state == other.state ? ffi::TRUE : ffi::FALSE;
}

<* Rust: `CompareEndpoints`. *>
fn int? PlatformRange.compare_endpoints(&self, int endpoint, void* other_ptr, int other_endpoint)
{
	PlatformRange* other = range_from_interface(other_ptr)!;
	if (other == self)
	{
		// Comparing endpoints within the same range can be done
		// safely without upgrading the range. This allows ATs
		// to determine whether an old range is degenerate even if
		// that range is no longer valid.
		self.context.lock_tree();
		defer self.context.unlock_tree();
		accesskit_consumer::Comparable pos = weak_comparable_position_from_endpoint(&self.state, endpoint)!;
		accesskit_consumer::Comparable other_pos = weak_comparable_position_from_endpoint(&other.state, other_endpoint)!;
		return pos.compare(&other_pos);
	}
	if (self.context != other.context) return INVALID_ARG~;
	TextRange range = self.lock_range()!;
	defer self.context.unlock_tree();
	TextRange other_range = other.upgrade()!;
	if (range.get_node().full_id() != other_range.get_node().full_id()) return INVALID_ARG~;
	Position pos = position_from_endpoint(&range, endpoint)!;
	Position other_pos = position_from_endpoint(&other_range, other_endpoint)!;
	return pos.partial_cmp(&other_pos) ?? INVALID_ARG~;
}

<* Rust: `ExpandToEnclosingUnit`. *>
fn void? PlatformRange.expand_to_enclosing_unit(&self, int unit)
{
	if (unit == ffi::TEXT_UNIT_DOCUMENT)
	{
		// Handle document as a special case so we can get to a document
		// range even if the current endpoints are now invalid.
		// Based on observed behavior, Narrator needs this ability.
		self.lock_context()!;
		defer self.context.unlock_tree();
		NodeRef node = self.state.upgrade_node(self.context.state()) ?? ELEMENT_NOT_AVAILABLE~!;
		TextRange range = node.document_range();
		self.store(&range);
		return;
	}
	TextRange range = self.lock_range()!;
	defer self.context.unlock_tree();
	Position start = range.start_position();
	// We know from experimentation that some Windows ATs
	// expect ExpandToEnclosingUnit(TextUnit_Character)
	// to do nothing if the range is degenerate at the end
	// of the document.
	if (unit == ffi::TEXT_UNIT_CHARACTER && start.is_document_end()) return;
	start = back_to_unit_start(start, unit)!;
	range.set_start(start);
	if (!start.is_document_end())
	{
		Position end = move_forward_to_end(start, unit)!;
		range.set_end(end);
	}
	self.store(&range);
}

<* Rust: `GetAttributeValue`. *>
fn Variant? PlatformRange.get_attribute_value(&self, int id)
{
	TextRange range = self.lock_range()!;
	defer self.context.unlock_tree();
	@pool()
	{
		return text_attribute_value(&range, id);
	};
}

<* Rust: `GetBoundingRectangles` (null for none). *>
fn ffi::SafeArray*? PlatformRange.get_bounding_rectangles(&self)
{
	TextRange range = self.lock_range()!;
	defer self.context.unlock_tree();
	@pool()
	{
		accesskit::Rect[] rects = range.bounding_boxes(tmem);
		if (!rects.len) return null;
		accesskit::Point client_top_left = self.context.client_top_left();
		double[] result = mem::temp_array(double, rects.len * 4);
		foreach (i, rect : rects)
		{
			result[i * 4] = rect.x0 + client_top_left.x;
			result[i * 4 + 1] = rect.y0 + client_top_left.y;
			result[i * 4 + 2] = rect.width();
			result[i * 4 + 3] = rect.height();
		}
		return safe_array_from_f64_slice(result);
	};
}

<* Rust: `GetEnclosingElement` (an IRawElementProviderSimple). *>
fn void*? PlatformRange.get_enclosing_element(&self)
{
	// Revisit this if we eventually support embedded objects.
	self.lock_context()!;
	defer self.context.unlock_tree();
	NodeRef node = self.state.upgrade_node(self.context.state()) ?? ELEMENT_NOT_AVAILABLE~!;
	return self.context.get_or_create_platform_node(node.full_id()).as_simple();
}

<*
 Rust: `GetText`. The Microsoft docs imply that the provider isn't _required_
 to truncate text at the max length, so we just ignore it.
*>
fn Bstr? PlatformRange.get_text(&self)
{
	TextRange range = self.lock_range()!;
	defer self.context.unlock_tree();
	@pool()
	{
		return bstr_from_str(range.text(tmem));
	};
}

<* Rust: `Move`. *>
fn int? PlatformRange.move(&self, int unit, int count)
{
	TextRange range = self.lock_range()!;
	defer self.context.unlock_tree();
	bool degenerate = range.is_degenerate();
	Position start = range.start_position();
	if (!degenerate) start = back_to_unit_start(start, unit)!;
	int moved;
	start = move_position(start, unit, false, count, &moved)!;
	if (moved != 0)
	{
		range.set_start(start);
		Position end = degenerate || start.is_document_end() ? start : move_forward_to_end(start, unit)!;
		range.set_end(end);
	}
	self.store(&range);
	return moved;
}

<* Rust: `MoveEndpointByUnit`. *>
fn int? PlatformRange.move_endpoint_by_unit(&self, int endpoint, int unit, int count)
{
	TextRange range = self.lock_range()!;
	defer self.context.unlock_tree();
	Position pos = position_from_endpoint(&range, endpoint)!;
	int moved;
	pos = move_position(pos, unit, endpoint == ffi::TEXT_PATTERN_RANGE_ENDPOINT_END, count, &moved)!;
	set_endpoint_position(&range, endpoint, pos)!;
	self.store(&range);
	return moved;
}

<* Rust: `MoveEndpointByRange`. *>
fn void? PlatformRange.move_endpoint_by_range(&self, int endpoint, void* other_ptr, int other_endpoint)
{
	PlatformRange* other = range_from_interface(other_ptr)!;
	if (self.context != other.context) return INVALID_ARG~;
	TextRange range = self.lock_range()!;
	defer self.context.unlock_tree();
	TextRange other_range = other.upgrade()!;
	if (range.get_node().full_id() != other_range.get_node().full_id()) return INVALID_ARG~;
	Position pos = position_from_endpoint(&other_range, other_endpoint)!;
	set_endpoint_position(&range, endpoint, pos)!;
	self.store(&range);
}

<* Rust: `Select` (a SET_TEXT_SELECTION request). *>
fn void? PlatformRange.select(&self)
{
	TextRange range = self.lock_range()!;
	accesskit_consumer::NodeLocation location = range.get_node().locate();
	accesskit::ActionRequest request = {
		.action = SET_TEXT_SELECTION,
		.target_tree = location.tree_id,
		.target_node = location.node_id,
		.has_data = true,
		.data = accesskit::action_data::set_text_selection(range.to_text_selection()),
	};
	self.context.unlock_tree();
	self.context.do_action(&request);
}

<* Rust: `ScrollIntoView` (a SCROLL_INTO_VIEW request for the run of the start or end). *>
fn void? PlatformRange.scroll_into_view(&self, bool align_to_top)
{
	TextRange range = self.lock_range()!;
	Position position = align_to_top ? range.start_position() : range.end_position();
	accesskit_consumer::NodeLocation location = position.inner_node().locate();
	accesskit::ActionRequest request = {
		.action = SCROLL_INTO_VIEW,
		.target_tree = location.tree_id,
		.target_node = location.node_id,
		.has_data = true,
		.data = accesskit::action_data::scroll_hint(align_to_top ? TOP_EDGE : BOTTOM_EDGE),
	};
	self.context.unlock_tree();
	self.context.do_action(&request);
}

// ---- The ITextRangeProvider vtable

fn int text_range_qi(void* this, ffi::Guid* riid, void** out) @local
{
	if (!out) return ffi::E_POINTER;
	if (riid.eq(&ffi::IID_IUNKNOWN) || riid.eq(&ffi::IID_ITEXTRANGEPROVIDER) || riid.eq(&ffi::IID_IAGILEOBJECT))
	{
		((PlatformRange*)this).add_ref();
		*out = this;
		return ffi::S_OK;
	}
	*out = null;
	return ffi::E_NOINTERFACE;
}
fn uint text_range_add_ref(void* this) @local => ((PlatformRange*)this).add_ref();
fn uint text_range_release(void* this) @local => ((PlatformRange*)this).release();
fn int text_range_clone(void* this, void** out) @local
{
	if (!out) return ffi::E_POINTER;
	*out = ((PlatformRange*)this).clone_range();
	return ffi::S_OK;
}
fn int text_range_compare(void* this, void* range, int* out) @local
{
	return @out(out, ((PlatformRange*)this).compare(range));
}
fn int text_range_compare_endpoints(void* this, int endpoint, void* target, int target_endpoint, int* out) @local
	=> @out(out, ((PlatformRange*)this).compare_endpoints(endpoint, target, target_endpoint));
fn int text_range_expand_to_enclosing_unit(void* this, int unit) @local
	=> @com(((PlatformRange*)this).expand_to_enclosing_unit(unit));
fn int text_range_find_attribute(void* this, int attribute_id, Variant value, int backward, void** out) @local
{
	// TODO: implement when we support variable formatting (part of rich text)
	// Justification: JUCE doesn't implement this.
	if (!out) return ffi::E_POINTER;
	*out = null;
	return ffi::S_OK;
}
fn int text_range_find_text(void* this, Bstr text, int backward, int ignore_case, void** out) @local
{
	// TODO: implement when there's a real-world use case that requires it
	// Justification: Quorum doesn't implement this and is being used
	// by blind students.
	if (!out) return ffi::E_POINTER;
	*out = null;
	return ffi::S_OK;
}
fn int text_range_get_attribute_value(void* this, int id, Variant* out) @local
	=> @out(out, ((PlatformRange*)this).get_attribute_value(id));
fn int text_range_get_bounding_rectangles(void* this, ffi::SafeArray** out) @local
	=> @out(out, ((PlatformRange*)this).get_bounding_rectangles());
fn int text_range_get_enclosing_element(void* this, void** out) @local
	=> @out(out, ((PlatformRange*)this).get_enclosing_element());
fn int text_range_get_text(void* this, int max_length, void** out) @local
	=> @out(out, (void*)((PlatformRange*)this).get_text());
fn int text_range_move(void* this, int unit, int count, int* out) @local
	=> @out(out, ((PlatformRange*)this).move(unit, count));
fn int text_range_move_endpoint_by_unit(void* this, int endpoint, int unit, int count, int* out) @local
	=> @out(out, ((PlatformRange*)this).move_endpoint_by_unit(endpoint, unit, count));
fn int text_range_move_endpoint_by_range(void* this, int endpoint, void* target, int target_endpoint) @local
	=> @com(((PlatformRange*)this).move_endpoint_by_range(endpoint, target, target_endpoint));
fn int text_range_select(void* this) @local => @com(((PlatformRange*)this).select());
// AccessKit doesn't support multiple text selections.
fn int text_range_add_to_selection(void* this) @local => ffi::UIA_E_INVALIDOPERATION;
fn int text_range_remove_from_selection(void* this) @local => ffi::UIA_E_INVALIDOPERATION;
fn int text_range_scroll_into_view(void* this, int align_to_top) @local
	=> @com(((PlatformRange*)this).scroll_into_view(align_to_top != 0));
fn int text_range_get_children(void* this, ffi::SafeArray** out) @local
{
	// We don't support embedded objects in text.
	if (!out) return ffi::E_POINTER;
	*out = safe_array_from_com_slice({});
	return ffi::S_OK;
}

ITextRangeProviderVtbl g_text_range_vtbl @local = {
	{ &text_range_qi, &text_range_add_ref, &text_range_release },
	&text_range_clone, &text_range_compare, &text_range_compare_endpoints, &text_range_expand_to_enclosing_unit,
	&text_range_find_attribute, &text_range_find_text, &text_range_get_attribute_value,
	&text_range_get_bounding_rectangles, &text_range_get_enclosing_element, &text_range_get_text, &text_range_move,
	&text_range_move_endpoint_by_unit, &text_range_move_endpoint_by_range, &text_range_select,
	&text_range_add_to_selection, &text_range_remove_from_selection, &text_range_scroll_into_view,
	&text_range_get_children,
};

// ---------------------------------------------------------------------------------------------------------------------
// ITextProvider on PlatformNode

<* Lock and find the node, which must support text ranges (Rust: `resolve_for_text_pattern`); the caller unlocks. *>
fn NodeRef? PlatformNode.lock_text_node(&self)
{
	NodeRef node = self.lock_node()!;
	if (!node.supports_text_ranges())
	{
		self.context.unlock_tree();
		return ELEMENT_NOT_AVAILABLE~;
	}
	return node;
}

<* Rust: `ITextProvider::GetSelection` (null for no selection). *>
fn ffi::SafeArray*? PlatformNode.text_get_selection(&self)
{
	NodeRef node = self.lock_text_node()!;
	defer self.context.unlock_tree();
	TextRange? range = node.text_selection();
	if (catch range) return null;
	PlatformRange* platform_range = new_platform_range(self.context, &range);
	defer platform_range.release();
	ffi::IUnknown*[1] items = { (ffi::IUnknown*)platform_range };
	return safe_array_from_com_slice(&items);
}

<* Rust: `ITextProvider::RangeFromPoint`. *>
fn void*? PlatformNode.text_range_from_point(&self, ffi::UiaPoint point)
{
	NodeRef node = self.lock_text_node()!;
	defer self.context.unlock_tree();
	accesskit::Point client_top_left = self.context.client_top_left();
	accesskit::Point p = { point.x - client_top_left.x, point.y - client_top_left.y };
	p = node.transform().inverse().mul_point(p);
	Position pos = node.text_position_at_point(p);
	TextRange range = pos.to_degenerate_range();
	return new_platform_range(self.context, &range);
}

<* Rust: `ITextProvider::DocumentRange`. *>
fn void*? PlatformNode.text_document_range(&self)
{
	NodeRef node = self.lock_text_node()!;
	defer self.context.unlock_tree();
	TextRange range = node.document_range();
	return new_platform_range(self.context, &range);
}

<* Rust: `ITextProvider::SupportedTextSelection`. *>
fn int? PlatformNode.text_supported_text_selection(&self)
{
	NodeRef node = self.lock_text_node()!;
	defer self.context.unlock_tree();
	return node.has_text_selection() ? ffi::SUPPORTED_TEXT_SELECTION_SINGLE : ffi::SUPPORTED_TEXT_SELECTION_NONE;
}

fn int text_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_TEXT).query_interface(riid, out);
fn uint text_add_ref(void* this) @local => @from_slot(this, SLOT_TEXT).add_ref();
fn uint text_release(void* this) @local => @from_slot(this, SLOT_TEXT).release();
fn int text_get_selection(void* this, ffi::SafeArray** out) @local => @out(out, @from_slot(this, SLOT_TEXT).text_get_selection());
fn int text_get_visible_ranges(void* this, ffi::SafeArray** out) @local
{
	// TBD: Do we need this? The Quorum GUI toolkit, which is our
	// current point of comparison for text functionality,
	// doesn't implement it.
	if (!out) return ffi::E_POINTER;
	*out = null;
	return ffi::S_OK;
}
// We don't support embedded objects in text.
fn int text_range_from_child(void* this, void* child, void** out) @local => ffi::E_NOTIMPL;
fn int text_range_from_point(void* this, ffi::UiaPoint point, void** out) @local
	=> @out(out, @from_slot(this, SLOT_TEXT).text_range_from_point(point));
fn int text_get_document_range(void* this, void** out) @local => @out(out, @from_slot(this, SLOT_TEXT).text_document_range());
fn int text_get_supported_text_selection(void* this, int* out) @local
	=> @out(out, @from_slot(this, SLOT_TEXT).text_supported_text_selection());

ffi::ITextProviderVtbl g_text_vtbl = {
	{ &text_qi, &text_add_ref, &text_release },
	&text_get_selection, &text_get_visible_ranges, &text_range_from_child, &text_range_from_point,
	&text_get_document_range, &text_get_supported_text_selection,
};
