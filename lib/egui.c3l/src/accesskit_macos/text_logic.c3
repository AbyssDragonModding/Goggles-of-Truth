<*
 accesskit_macos: the platform-independent text support of util.rs and node.rs: conversion between NSRange (UTF-16
 code units of the whole text) and accesskit_consumer text ranges, and the answers of PlatformNode's NSAccessibility
 text methods (number of characters, selected text range, insertion point line, range for line / index / style,
 string for range, the runs of an attributed string). The ObjC glue (node.c3) turns them into Cocoa values.

 Built on every OS with feature ACCESSKIT_MACOS_LOGIC (unit tests), always on macOS.
*>
module accesskit_macos @feat(MACOS | ACCESSKIT_MACOS_LOGIC);
import accesskit, accesskit_consumer, std::collections::list;

alias NodeRef @local = accesskit_consumer::NodeRef;
alias Position @local = accesskit_consumer::Position;
alias TextRange @local = accesskit_consumer::TextRange;
alias Rect @local = accesskit::Rect;
alias Point @local = accesskit::Point;
alias Color @local = accesskit::Color;
alias TextAlign @local = accesskit::TextAlign;
alias ActionHandler @local = accesskit::ActionHandler;
alias ActionData @local = accesskit::ActionData;

<* NSRange: a range of UTF-16 code units of a node's whole text (same layout as Foundation's `NSRange`). *>
struct NSRange
{
	ulong location;
	ulong length;
}

<* Rust: `NSRange::from(start..end)`. *>
fn NSRange ns_range_from(usz start, usz end) => { start, end - start };

// ---------------------------------------------------------------------------------------------------------------------
// util.rs

<*
 The text range of `node` covered by `ns_range` (Rust: `util::from_ns_range`).
 @return? NOT_FOUND : "an end of the range is past the end of the text (Rust: `None`)"
*>
fn TextRange? from_ns_range(NodeRef* node, NSRange ns_range)
{
	Position pos = (node.text_position_from_global_utf16_index((usz)ns_range.location) ?? NOT_FOUND~)!;
	TextRange range = pos.to_degenerate_range();
	if (ns_range.length > 0)
	{
		Position end = (node.text_position_from_global_utf16_index((usz)(ns_range.location + ns_range.length)) ?? NOT_FOUND~)!;
		range.set_end(end);
	}
	return range;
}

<* Rust: `util::to_ns_range`. *>
fn NSRange to_ns_range(TextRange* range)
{
	usz start = range.start_position().to_global_utf16_index();
	usz end = range.end_position().to_global_utf16_index();
	return ns_range_from(start, end);
}

<* The NSRange of the character at `pos` (empty at the end of the document). Rust: `util::to_ns_range_for_character`. *>
fn NSRange to_ns_range_for_character(Position* pos)
{
	TextRange range = pos.to_degenerate_range();
	if (!pos.is_document_end()) range.set_end(pos.forward_to_character_end());
	return to_ns_range(&range);
}

// ---------------------------------------------------------------------------------------------------------------------
// The answers of PlatformNode's NSAccessibility text methods (Rust: node.rs)

<* `accessibilityNumberOfCharacters`. *>
fn long number_of_characters(NodeRef* node)
{
	if (!node.supports_text_ranges()) return 0;
	return (long)node.document_range().end_position().to_global_utf16_index();
}

<*
 `accessibilitySelectedText` (allocated with `allocator`).
 @return? NOT_FOUND
*>
fn String? selected_text(NodeRef* node, Allocator allocator = tmem)
{
	if (!node.supports_text_ranges()) return NOT_FOUND~;
	TextRange range = (node.text_selection() ?? NOT_FOUND~)!;
	return range.text(allocator);
}

<* `accessibilitySelectedTextRange`. *>
fn NSRange selected_text_range(NodeRef* node)
{
	if (node.supports_text_ranges())
	{
		if (try range = node.text_selection()) return to_ns_range(&range);
	}
	return { 0, 0 };
}

<* `accessibilityInsertionPointLineNumber`. *>
fn long insertion_point_line_number(NodeRef* node)
{
	if (node.supports_text_ranges())
	{
		if (try pos = node.text_selection_focus()) return (long)pos.to_line_index();
	}
	return 0;
}

<* `accessibilityRangeForLine:`. *>
fn NSRange range_for_line(NodeRef* node, long line_index)
{
	if (node.supports_text_ranges() && line_index >= 0)
	{
		if (try range = node.line_range_from_index((usz)line_index)) return to_ns_range(&range);
	}
	return { 0, 0 };
}

<* `accessibilityRangeForPosition:` with the point already in the node's coordinate space. *>
fn NSRange range_for_point(NodeRef* node, Point point)
{
	if (!node.supports_text_ranges()) return { 0, 0 };
	Position pos = node.text_position_at_point(point);
	return to_ns_range_for_character(&pos);
}

<*
 `accessibilityStringForRange:` (allocated with `allocator`).
 @return? NOT_FOUND
*>
fn String? string_for_range(NodeRef* node, NSRange range, Allocator allocator = tmem)
{
	if (!node.supports_text_ranges()) return NOT_FOUND~;
	TextRange text_range = from_ns_range(node, range)!;
	return text_range.text(allocator);
}

<*
 `accessibilityFrameForRange:` before the conversion to screen coordinates: the union of the range's bounding boxes.
 @return? NOT_FOUND
*>
fn Rect? frame_for_range(NodeRef* node, NSRange range)
{
	if (!node.supports_text_ranges()) return NOT_FOUND~;
	TextRange text_range = from_ns_range(node, range)!;
	@pool()
	{
		Rect[] rects = text_range.bounding_boxes(tmem);
		if (!rects.len) return NOT_FOUND~;
		Rect result = rects[0];
		foreach (rect : rects[1..]) result = result.union_(rect);
		return result;
	};
}

<* `accessibilityLineForIndex:`. *>
fn long line_for_index(NodeRef* node, long index)
{
	if (node.supports_text_ranges() && index >= 0)
	{
		if (try pos = node.text_position_from_global_utf16_index((usz)index)) return (long)pos.to_line_index();
	}
	return 0;
}

<* `accessibilityRangeForIndex:`. *>
fn NSRange range_for_index(NodeRef* node, long index)
{
	if (node.supports_text_ranges() && index >= 0)
	{
		if (try pos = node.text_position_from_global_utf16_index((usz)index)) return to_ns_range_for_character(&pos);
	}
	return { 0, 0 };
}

<* `accessibilityStyleRangeForIndex:`: the range of the text run with the same format around `index`. *>
fn NSRange style_range_for_index(NodeRef* node, long index)
{
	if (node.supports_text_ranges() && index >= 0)
	{
		if (try pos = node.text_position_from_global_utf16_index((usz)index))
		{
			Position start = pos.is_format_start() ? pos : pos.backward_to_format_start();
			TextRange range = start.to_degenerate_range();
			range.set_end(pos.forward_to_format_end());
			return to_ns_range(&range);
		}
	}
	return { 0, 0 };
}

<* `setAccessibilitySelectedTextRange:`: ask the app to select `range`. *>
fn void set_selected_text_range(NodeRef* node, NSRange range, ActionHandler handler)
{
	if (!node.supports_text_ranges()) return;
	if (try text_range = from_ns_range(node, range))
	{
		ActionData data = action_data::set_text_selection(text_range.to_text_selection());
		request_action(node, handler, SET_TEXT_SELECTION, &data);
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// accessibilityAttributedStringForRange:

<* NSTextAlignment values (iOS values on arm64, AppKit's own on x86_64, as in objc2-app-kit). *>
const long NS_TEXT_ALIGNMENT_LEFT = 0;
const long NS_TEXT_ALIGNMENT_CENTER = env::AARCH64 ??? 1 : 2;
const long NS_TEXT_ALIGNMENT_RIGHT = env::AARCH64 ??? 2 : 1;
const long NS_TEXT_ALIGNMENT_JUSTIFIED = 3;

<* The NSTextAlignment of an AccessKit text alignment. *>
fn long ns_text_alignment(TextAlign align)
{
	switch (align)
	{
		case LEFT: return NS_TEXT_ALIGNMENT_LEFT;
		case CENTER: return NS_TEXT_ALIGNMENT_CENTER;
		case RIGHT: return NS_TEXT_ALIGNMENT_RIGHT;
		case JUSTIFY: return NS_TEXT_ALIGNMENT_JUSTIFIED;
	}
}

<*
 One piece of an attributed string: the text of one run inside the range and the NSAccessibility text attributes of
 that run (Rust: the body of the `traverse_text` closure of `accessibilityAttributedStringForRange:`).
 `text`, `font_family` and `language` are allocated with the allocator given to `attributed_string_runs`.
*>
struct AttributedRun
{
	String text;
	bool has_background_color;
	Color background_color;      // AXBackgroundColor
	bool has_foreground_color;
	Color foreground_color;      // AXForegroundColor
	bool has_font_family;
	String font_family;          // AXFont / AXFontFamily
	bool has_font_size;
	float font_size;             // AXFont / AXFontSize
	bool bold;                   // AXFont / AXFontBold (font weight >= 700)
	bool italic;                 // AXFont / AXFontItalic
	bool has_underline;
	Color underline_color;       // AXUnderline + AXUnderlineColor
	bool has_strikethrough;
	Color strikethrough_color;   // AXStrikethrough + AXStrikethroughColor
	bool has_language;
	String language;             // AXLanguageText
	bool has_text_align;
	long ns_text_align;          // AXTextAlignment (NSTextAlignment)
}

<* Does the run have any font attribute (Rust: `!font_attrs.is_empty()`)? *>
fn bool AttributedRun.has_font_attributes(&self)
	=> self.has_font_family || self.has_font_size || self.bold || self.italic;

struct RunCollector @local
{
	List{AttributedRun}* runs;
	Allocator allocator;
}

<*
 The runs of `accessibilityAttributedStringForRange:` (the list and the strings allocated with `allocator`).
 @return? NOT_FOUND
*>
fn AttributedRun[]? attributed_string_runs(NodeRef* node, NSRange range, Allocator allocator = tmem)
{
	if (!node.supports_text_ranges()) return NOT_FOUND~;
	TextRange text_range = from_ns_range(node, range)!;
	List{AttributedRun} runs;
	runs.init(allocator);
	RunCollector collector = { &runs, allocator };
	text_range.traverse_text(fn bool(NodeRef* run_node, String text, void* user) {
		RunCollector* c = user;
		AttributedRun run = { .text = text.copy(c.allocator) };
		if (try color = run_node.background_color())
		{
			run.has_background_color = true;
			run.background_color = color;
		}
		if (try color = run_node.foreground_color())
		{
			run.has_foreground_color = true;
			run.foreground_color = color;
		}
		if (try family = run_node.font_family())
		{
			run.has_font_family = true;
			run.font_family = family.copy(c.allocator);
		}
		if (try size = run_node.font_size())
		{
			run.has_font_size = true;
			run.font_size = size;
		}
		if (try weight = run_node.font_weight()) run.bold = weight >= 700.0f;
		run.italic = run_node.is_italic();
		if (try deco = run_node.underline())
		{
			run.has_underline = true;
			run.underline_color = deco.color;
		}
		if (try deco = run_node.strikethrough())
		{
			run.has_strikethrough = true;
			run.strikethrough_color = deco.color;
		}
		if (try language = run_node.language())
		{
			run.has_language = true;
			run.language = language.copy(c.allocator);
		}
		if (try align = run_node.text_align())
		{
			run.has_text_align = true;
			run.ns_text_align = ns_text_alignment(align);
		}
		c.runs.push(run);
		return false;
	}, &collector);
	return runs.array_view();
}

<* A color channel as a CGFloat in 0..=1 (Rust: `util::color_channel_to_f64`). *>
fn double color_channel_to_f64(char channel) => (double)channel / 255.0;
