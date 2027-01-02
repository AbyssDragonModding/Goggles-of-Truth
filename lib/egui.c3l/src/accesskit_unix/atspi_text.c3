<*
 accesskit_atspi_common: the Text interface of `PlatformNode` (node.rs), the text helpers of util.rs, the text
 attributes of text_attributes.rs and the text selection / caret events of adapter.rs, on top of
 `accesskit_consumer`'s text ranges (consumer_text.c3).

 Offsets are global USV (code point) indices, as AT-SPI expects. Strings and attribute lists are allocated with the
 allocator the caller passes.
*>
module accesskit_atspi_common @feat(LINUX);
import accesskit, accesskit_consumer, std::collections::list, std::io;

// ---------------------------------------------------------------------------------------------------------------------
// text_attributes.rs

fn String color_to_string(Allocator allocator, accesskit::Color color) @private
	=> string::format(allocator, "%d,%d,%d", color.r, color.g, color.b);

<* The text attribute names AT-SPI knows (Rust: the keys of `ATTRIBUTE_GETTERS`). *>
const String[] TEXT_ATTRIBUTE_NAMES = {
	"family-name", "size", "weight", "style", "strikethrough", "underline", "bg-color", "fg-color", "language",
	"justification",
};

<* The value of the text attribute `name` of `node`. Rust: `ATTRIBUTE_GETTERS[name](node)`. @return? NOT_FOUND *>
fn String? text_attribute(Allocator allocator, NodeRef* node, String name)
{
	switch (name)
	{
		case "family-name":
			return node.font_family()!.copy(allocator);
		case "size":
			return string::format(allocator, "%s", node.font_size()!);
		case "weight":
			return string::format(allocator, "%s", node.font_weight()!);
		case "style":
			if (!node.is_italic()) return NOT_FOUND~;
			return "italic".copy(allocator);
		case "strikethrough":
			node.strikethrough()!;
			return "true".copy(allocator);
		case "underline":
			accesskit::TextDecoration deco = node.underline()!;
			return (deco.style == DOUBLE ? "double" : "single").copy(allocator);
		case "bg-color":
			return color_to_string(allocator, node.background_color()!);
		case "fg-color":
			return color_to_string(allocator, node.foreground_color()!);
		case "language":
			return node.language()!.copy(allocator);
		case "justification":
			switch (node.text_align()!)
			{
				case LEFT: return "left".copy(allocator);
				case CENTER: return "center".copy(allocator);
				case RIGHT: return "right".copy(allocator);
				case JUSTIFY: return "fill".copy(allocator);
			}
		default:
			return NOT_FOUND~;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// util.rs

<* Rust: `text_position_from_offset`. @return? NOT_FOUND *>
fn Position? text_position_from_offset(NodeRef* node, int offset)
{
	if (offset < 0) return NOT_FOUND~;
	return node.text_position_from_global_usv_index((usz)offset) ?? NOT_FOUND~!;
}

<* Rust: `text_range_from_offset`. @return? INDEX_OUT_OF_RANGE, UNSUPPORTED_TEXT_GRANULARITY *>
fn TextRange? text_range_from_offset(NodeRef* node, int offset, Granularity granularity)
{
	Position start_offset = text_position_from_offset(node, offset) ?? INDEX_OUT_OF_RANGE~!;
	Position start;
	switch (granularity)
	{
		case CHAR: start = start_offset;
		case LINE: start = start_offset.is_line_start() ? start_offset : start_offset.backward_to_line_start();
		case PARAGRAPH: start = start_offset.is_paragraph_start() ? start_offset : start_offset.backward_to_paragraph_start();
		case SENTENCE: return UNSUPPORTED_TEXT_GRANULARITY~;
		case WORD: start = start_offset.is_word_start() ? start_offset : start_offset.backward_to_word_start();
	}
	Position end;
	switch (granularity)
	{
		case CHAR: end = start_offset.is_document_end() ? start_offset : start.forward_to_character_end();
		case LINE: end = start.forward_to_line_end();
		case PARAGRAPH: end = start.forward_to_paragraph_end();
		case SENTENCE: return UNSUPPORTED_TEXT_GRANULARITY~;
		case WORD: end = start.forward_to_word_end();
	}
	TextRange range = start.to_degenerate_range();
	range.set_end(end);
	return range;
}

<* Rust: `text_range_from_offsets` (`end_offset` -1: the end of the document). @return? NOT_FOUND *>
fn TextRange? text_range_from_offsets(NodeRef* node, int start_offset, int end_offset)
{
	Position start = text_position_from_offset(node, start_offset)!;
	Position end = end_offset == -1 ? node.document_range().end_position() : text_position_from_offset(node, end_offset)!;
	TextRange range = start.to_degenerate_range();
	range.set_end(end);
	return range;
}

<* Rust: `text_range_bounds_from_offsets` (the union of the boxes). @return? NOT_FOUND *>
fn accesskit::Rect? text_range_bounds_from_offsets(NodeRef* node, int start_offset, int end_offset)
{
	TextRange range = text_range_from_offsets(node, start_offset, end_offset)!;
	@pool()
	{
		accesskit::Rect[] boxes = range.bounding_boxes(tmem);
		if (!boxes.len) return NOT_FOUND~;
		accesskit::Rect result = boxes[0];
		foreach (b : boxes[1..]) result = result.union_(b);
		return result;
	};
}

<* A USV index as an AT-SPI offset. @return? TOO_MANY_CHARACTERS *>
fn int? usv_offset(usz index) @private
{
	if (index > int::max) return TOO_MANY_CHARACTERS~;
	return (int)index;
}

// ---------------------------------------------------------------------------------------------------------------------
// PlatformNode: Text

<* The node, if it implements the Text interface (Rust: `resolve_for_text`). @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn NodeRef? PlatformNode.resolve_for_text(&self)
{
	NodeRef node = self.resolve()!;
	if (!node_wrapper(&node).supports_text()) return UNSUPPORTED_INTERFACE~;
	return node;
}

fn void? PlatformNode.set_text_selection_of(&self, NodeRef* node, accesskit::TextSelection selection)
	=> self.do_action_internal(node.full_id(), SET_TEXT_SELECTION, true, accesskit::action_data::set_text_selection(selection));

<* Rust: `PlatformNode::character_count`. @return? DEFUNCT, UNSUPPORTED_INTERFACE, TOO_MANY_CHARACTERS *>
fn int? PlatformNode.character_count(&self)
{
	NodeRef node = self.resolve_for_text()!;
	return usv_offset(node.document_range().end_position().to_global_usv_index());
}

<* Rust: `PlatformNode::caret_offset` (-1: no caret). @return? DEFUNCT, UNSUPPORTED_INTERFACE, TOO_MANY_CHARACTERS *>
fn int? PlatformNode.caret_offset(&self)
{
	NodeRef node = self.resolve_for_text()!;
	Position? focus = node.text_selection_focus();
	if (catch focus) return -1;
	return usv_offset(focus.to_global_usv_index());
}

<* The text of a unit and its start and end offsets. Rust: the `(String, i32, i32)` of `string_at_offset`. *>
struct TextAtOffset
{
	String text;
	int start;
	int end;
}

<*
 Rust: `PlatformNode::string_at_offset`.
 @return? DEFUNCT, UNSUPPORTED_INTERFACE, INDEX_OUT_OF_RANGE, UNSUPPORTED_TEXT_GRANULARITY, TOO_MANY_CHARACTERS
*>
fn TextAtOffset? PlatformNode.string_at_offset(&self, Allocator allocator, int offset, Granularity granularity)
{
	NodeRef node = self.resolve_for_text()!;
	TextRange range = text_range_from_offset(&node, offset, granularity)!;
	int start = usv_offset(range.start_position().to_global_usv_index())!;
	int end = usv_offset(range.end_position().to_global_usv_index())!;
	return { range.text(allocator), start, end };
}

<* Rust: `PlatformNode::text`. @return? DEFUNCT, UNSUPPORTED_INTERFACE, INDEX_OUT_OF_RANGE *>
fn String? PlatformNode.text(&self, Allocator allocator, int start_offset, int end_offset)
{
	NodeRef node = self.resolve_for_text()!;
	TextRange range = text_range_from_offsets(&node, start_offset, end_offset) ?? INDEX_OUT_OF_RANGE~!;
	return range.text(allocator);
}

<* Rust: `PlatformNode::set_caret_offset`. @return? DEFUNCT, UNSUPPORTED_INTERFACE, INDEX_OUT_OF_RANGE *>
fn bool? PlatformNode.set_caret_offset(&self, int offset)
{
	NodeRef node = self.resolve_for_text()!;
	Position position = text_position_from_offset(&node, offset) ?? INDEX_OUT_OF_RANGE~!;
	self.set_text_selection_of(&node, position.to_degenerate_range().to_text_selection())!;
	return true;
}

<* Rust: `PlatformNode::text_attribute_value` ("" when unset). @return? DEFUNCT, UNSUPPORTED_INTERFACE, INDEX_OUT_OF_RANGE *>
fn String? PlatformNode.text_attribute_value(&self, Allocator allocator, int offset, String attribute_name)
{
	NodeRef node = self.resolve_for_text()!;
	Position pos = text_position_from_offset(&node, offset) ?? INDEX_OUT_OF_RANGE~!;
	NodeRef inner = pos.inner_node();
	return text_attribute(allocator, &inner, attribute_name) ?? "".copy(allocator);
}

<* Text attributes and the offsets of the run they apply to. Rust: the tuple of `text_attribute_run`. *>
struct TextAttributeRun
{
	Attribute[] attributes;
	int start;
	int end;
}

<* Rust: `PlatformNode::text_attributes` (without defaults). @return? DEFUNCT, UNSUPPORTED_INTERFACE, INDEX_OUT_OF_RANGE, TOO_MANY_CHARACTERS *>
fn TextAttributeRun? PlatformNode.text_attributes(&self, Allocator allocator, int offset)
	=> self.text_attribute_run(allocator, offset, false);

<* Rust: `PlatformNode::default_text_attributes`. @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn Attribute[]? PlatformNode.default_text_attributes(&self, Allocator allocator)
{
	NodeRef node = self.resolve_for_text()!;
	List{Attribute} result;
	result.init(allocator);
	foreach (name : TEXT_ATTRIBUTE_NAMES)
	{
		if (try value = text_attribute(allocator, &node, name)) result.push({ name, value });
	}
	return result.array_view();
}

<* Rust: `PlatformNode::character_extents`. @return? DEFUNCT, UNSUPPORTED_INTERFACE, INDEX_OUT_OF_RANGE, UNSUPPORTED_TEXT_GRANULARITY *>
fn Rect? PlatformNode.character_extents(&self, int offset, CoordType coord_type)
{
	NodeRef node = self.resolve_for_text()!;
	Context* context = self.upgrade_context()!;
	TextRange range = text_range_from_offset(&node, offset, CHAR)!;
	@pool()
	{
		accesskit::Rect[] boxes = range.bounding_boxes(tmem);
		if (!boxes.len) return rect::INVALID;
		accesskit::Point new_origin = context.root_window_bounds.accesskit_point_to_atspi_point(boxes[0].origin(), &node, coord_type);
		return from_accesskit_rect(boxes[0].with_origin(new_origin));
	};
}

<* Rust: `PlatformNode::offset_at_point`. @return? DEFUNCT, UNSUPPORTED_INTERFACE, TOO_MANY_CHARACTERS *>
fn int? PlatformNode.offset_at_point(&self, int x, int y, CoordType coord_type)
{
	NodeRef node = self.resolve_for_text()!;
	Context* context = self.upgrade_context()!;
	accesskit::Point point = context.root_window_bounds.atspi_point_to_accesskit_point({ x, y }, &node, coord_type);
	point = node.transform().inverse().mul_point(point);
	return usv_offset(node.text_position_at_point(point).to_global_usv_index());
}

<* Rust: `PlatformNode::n_selections`. @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn int? PlatformNode.n_selections(&self)
{
	NodeRef node = self.resolve_for_text()!;
	TextRange? range = node.text_selection();
	if (catch range) return 0;
	return range.is_degenerate() ? 0 : 1;
}

<* Rust: `PlatformNode::selection` ({-1, -1}: none). @return? DEFUNCT, UNSUPPORTED_INTERFACE, TOO_MANY_CHARACTERS *>
fn int[<2>]? PlatformNode.selection(&self, int selection_num)
{
	if (selection_num != 0) return { -1, -1 };
	NodeRef node = self.resolve_for_text()!;
	TextRange? range = node.text_selection();
	if (catch range) return { -1, -1 };
	if (range.is_degenerate()) return { -1, -1 };
	int start = usv_offset(range.start_position().to_global_usv_index())!;
	int end = usv_offset(range.end_position().to_global_usv_index())!;
	return { start, end };
}

<* We only support one selection. Rust: `PlatformNode::add_selection`. @return? DEFUNCT, UNSUPPORTED_INTERFACE, INDEX_OUT_OF_RANGE *>
fn bool? PlatformNode.add_selection(&self, int start_offset, int end_offset) => self.set_selection(0, start_offset, end_offset);

<* Rust: `PlatformNode::remove_selection`. @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn bool? PlatformNode.remove_selection(&self, int selection_num)
{
	if (selection_num != 0) return false;
	NodeRef node = self.resolve_for_text()!;
	// Simply collapse the selection to the position of the caret if a caret is visible, otherwise set the selection
	// to 0.
	Position selection_end = node.text_selection_focus() ?? node.document_range().start_position();
	self.set_text_selection_of(&node, selection_end.to_degenerate_range().to_text_selection())!;
	return true;
}

<* Rust: `PlatformNode::set_selection`. @return? DEFUNCT, UNSUPPORTED_INTERFACE, INDEX_OUT_OF_RANGE *>
fn bool? PlatformNode.set_selection(&self, int selection_num, int start_offset, int end_offset)
{
	if (selection_num != 0) return false;
	NodeRef node = self.resolve_for_text()!;
	TextRange range = text_range_from_offsets(&node, start_offset, end_offset) ?? INDEX_OUT_OF_RANGE~!;
	self.set_text_selection_of(&node, range.to_text_selection())!;
	return true;
}

<* Rust: `PlatformNode::range_extents`. @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn Rect? PlatformNode.range_extents(&self, int start_offset, int end_offset, CoordType coord_type)
{
	NodeRef node = self.resolve_for_text()!;
	Context* context = self.upgrade_context()!;
	accesskit::Rect? rect = text_range_bounds_from_offsets(&node, start_offset, end_offset);
	if (catch rect) return rect::INVALID;
	accesskit::Point new_origin = context.root_window_bounds.accesskit_point_to_atspi_point(rect.origin(), &node, coord_type);
	return from_accesskit_rect(rect.with_origin(new_origin));
}

<* Rust: `PlatformNode::text_attribute_run`. @return? DEFUNCT, UNSUPPORTED_INTERFACE, INDEX_OUT_OF_RANGE, TOO_MANY_CHARACTERS *>
fn TextAttributeRun? PlatformNode.text_attribute_run(&self, Allocator allocator, int offset, bool include_defaults)
{
	NodeRef node = self.resolve_for_text()!;
	Position pos = text_position_from_offset(&node, offset) ?? INDEX_OUT_OF_RANGE~!;
	NodeRef inner = pos.inner_node();
	List{Attribute} result;
	result.init(allocator);
	foreach (name : TEXT_ATTRIBUTE_NAMES)
	{
		String? value = text_attribute(allocator, &inner, name);
		if (catch value) continue;
		if (!include_defaults)
		{
			bool same;
			@pool()
			{
				if (try default_value = text_attribute(tmem, &node, name)) same = default_value == value;
			};
			if (same)
			{
				value.free(allocator);
				continue;
			}
		}
		result.push({ name, value });
	}
	Position start = pos.is_format_start() ? pos : pos.backward_to_format_start();
	Position end = pos.forward_to_format_end();
	int start_offset = usv_offset(start.to_global_usv_index())!;
	int end_offset = usv_offset(end.to_global_usv_index())!;
	return { result.array_view(), start_offset, end_offset };
}

<* Rust: `PlatformNode::scroll_substring_to`. @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn bool? PlatformNode.scroll_substring_to(&self, int start_offset, int end_offset, ScrollType scroll_type)
{
	NodeRef node = self.resolve_for_text()!;
	TextRange? range = text_range_from_offsets(&node, start_offset, end_offset);
	if (catch range) return false;
	Position position;
	switch (scroll_type)
	{
		case BOTTOM_RIGHT:
		case BOTTOM_EDGE:
		case RIGHT_EDGE:
			position = range.end_position();
		default:
			position = range.start_position();
	}
	FullNodeId target = position.inner_node().full_id();
	accesskit::ScrollHint? hint = atspi_scroll_type_to_scroll_hint(scroll_type);
	if (try hint)
	{
		self.do_action_internal(target, SCROLL_INTO_VIEW, true, accesskit::action_data::scroll_hint(hint))!;
	}
	else
	{
		self.do_action_internal(target, SCROLL_INTO_VIEW)!;
	}
	return true;
}

<* Rust: `PlatformNode::scroll_substring_to_point`. @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn bool? PlatformNode.scroll_substring_to_point(&self, int start_offset, int end_offset, CoordType coord_type, int x, int y)
{
	NodeRef node = self.resolve_for_text()!;
	Context* context = self.upgrade_context()!;
	accesskit::Point target_point = context.root_window_bounds.atspi_point_to_accesskit_point({ x, y }, &node, coord_type);
	accesskit::Rect? rect = text_range_bounds_from_offsets(&node, start_offset, end_offset);
	if (catch rect) return false;
	accesskit::Point point = { target_point.x - rect.x0, target_point.y - rect.y0 };
	self.do_action_internal(node.full_id(), SCROLL_TO_POINT, true, accesskit::action_data::scroll_to_point(point))!;
	return true;
}

// ---------------------------------------------------------------------------------------------------------------------
// adapter.rs: text selection and caret events

fn bool same_raw_selection(NodeRef* a, NodeRef* b) @private
{
	accesskit::TextSelection? sa = a.raw_text_selection();
	accesskit::TextSelection? sb = b.raw_text_selection();
	if (@ok(sa) != @ok(sb)) return false;
	if (try x = sa && try y = sb)
	{
		return x.anchor.node == y.anchor.node && x.anchor.character_index == y.anchor.character_index
			&& x.focus.node == y.focus.node && x.focus.character_index == y.focus.character_index;
	}
	return true;
}

fn bool same_caret(NodeRef* a, NodeRef* b) @private
{
	accesskit::TextSelection? sa = a.raw_text_selection();
	accesskit::TextSelection? sb = b.raw_text_selection();
	if (@ok(sa) != @ok(sb)) return false;
	if (try x = sa && try y = sb) return x.focus.node == y.focus.node && x.focus.character_index == y.focus.character_index;
	return true;
}

fn void AdapterChangeHandler.emit_caret_moved(&self, NodeRef* node)
{
	if (try focus = node.text_selection_focus())
	{
		if (try offset = usv_offset(focus.to_global_usv_index()))
		{
			self.adapter.emit_object_event(node.full_id(), { .kind = CARET_MOVED, .offset = offset });
		}
	}
}

<* Rust: `AdapterChangeHandler::emit_text_selection_change` (`old_node` null: `None`). *>
fn void AdapterChangeHandler.emit_text_selection_change(&self, NodeRef* old_node, NodeRef* new_node)
{
	if (!new_node.supports_text_ranges()) return;
	if (!old_node)
	{
		if (try selection = new_node.text_selection())
		{
			if (!selection.is_degenerate()) self.adapter.emit_object_event(new_node.full_id(), { .kind = TEXT_SELECTION_CHANGED });
		}
		self.emit_caret_moved(new_node);
		return;
	}
	if (!old_node.is_focused() || same_raw_selection(new_node, old_node)) return;

	if (try selection = new_node.text_selection())
	{
		bool old_not_degenerate = false;
		if (try old_selection = old_node.text_selection()) old_not_degenerate = !old_selection.is_degenerate();
		if (!selection.is_degenerate() || old_not_degenerate)
		{
			self.adapter.emit_object_event(new_node.full_id(), { .kind = TEXT_SELECTION_CHANGED });
		}
	}
	if (!same_caret(old_node, new_node)) self.emit_caret_moved(new_node);
}
