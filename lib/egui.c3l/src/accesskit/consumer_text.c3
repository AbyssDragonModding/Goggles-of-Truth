<*
 Port of `accesskit_consumer::text` (0.39): text positions and ranges over the `TEXT_RUN` children of a text node
 (text inputs, labels, documents, terminals), with character / word / line / paragraph / page / document navigation,
 conversion to and from global UTF-32 (USV) and UTF-16 indices, bounding boxes, hit testing, the text selection and
 the inherited text attributes (font, colors, decorations, ...).

 Rust names: `Position` is exported by Rust as `accesskit_consumer::TextPosition` (kept as `Position` here so it does
 not clash with `accesskit::TextPosition`, the "weak" position stored in a `Node`), `TextRange` is Rust's
 `Range` / `TextRange`, `WeakTextRange` is `WeakRange` / `WeakTextRange` and `RangePropertyValue` is
 `TextRangePropertyValue`.

 C3: positions and ranges are views of a `TreeState`, like `NodeRef`, and are invalidated by the next update; a
 `WeakTextRange` survives updates (it owns its comparison paths: free it with `free`). Text and bounding boxes are
 allocated with the allocator the caller passes.
*>
module accesskit_consumer;
import accesskit, std::collections::list;

alias TextDirection @private = accesskit::TextDirection;
alias TextAlign @private = accesskit::TextAlign;
alias VerticalOffset @private = accesskit::VerticalOffset;
alias TextDecoration @private = accesskit::TextDecoration;
alias Color @private = accesskit::Color;
alias WeakPosition @private = accesskit::TextPosition;
alias TextSelection @private = accesskit::TextSelection;

// ---------------------------------------------------------------------------------------------------------------------
// Text runs

<* The next text run after this one under the text node `root_node`. Rust: `following_text_runs(root).next()`. *>
fn NodeRef? NodeRef.next_text_run(&self, NodeRef* root_node)
{
	FullNodeId root_id = root_node.full_id();
	return self.next_filtered_sibling(&text_node_filter, &root_id);
}

<* The text run before this one under the text node `root_node`. Rust: `preceding_text_runs(root).next()`. *>
fn NodeRef? NodeRef.previous_text_run(&self, NodeRef* root_node)
{
	FullNodeId root_id = root_node.full_id();
	return self.previous_filtered_sibling(&text_node_filter, &root_id);
}

<* The text runs after this one, nearest first (collected with `allocator`). Rust: `NodeRef::following_text_runs`. *>
fn NodeRef[] NodeRef.following_text_runs(&self, NodeRef* root_node, Allocator allocator = tmem)
{
	FullNodeId root_id = root_node.full_id();
	return self.following_filtered_siblings(&text_node_filter, &root_id, allocator);
}

<* The text runs before this one, nearest first (collected with `allocator`). Rust: `NodeRef::preceding_text_runs`. *>
fn NodeRef[] NodeRef.preceding_text_runs(&self, NodeRef* root_node, Allocator allocator = tmem)
{
	FullNodeId root_id = root_node.full_id();
	return self.preceding_filtered_siblings(&text_node_filter, &root_id, allocator);
}

fn NodeRef? NodeRef.first_text_run(&self) @private
{
	FullNodeId id = self.full_id();
	return self.first_filtered_child(&text_node_filter, &id);
}

fn NodeRef? NodeRef.last_text_run(&self) @private
{
	FullNodeId id = self.full_id();
	return self.last_filtered_child(&text_node_filter, &id);
}

<* The number of UTF-32 code points (Unicode scalar values) of valid UTF-8 `s`. *>
fn usz usv_count(String s) @private
{
	usz n;
	foreach (c : s) if ((c & 0xC0) != 0x80) n++;
	return n;
}

<* The number of UTF-16 code units of valid UTF-8 `s`. *>
fn usz utf16_count(String s) @private
{
	usz n;
	foreach (c : s)
	{
		if ((c & 0xC0) == 0x80) continue;
		n += c >= 0xF0 ? 2 : 1;
	}
	return n;
}

<* The byte length of the first `count` characters of a run. *>
fn usz byte_length(char[] character_lengths, usz count) @private
{
	usz n;
	for (usz i = 0; i < count; i++) n += character_lengths[i];
	return n;
}

// ---------------------------------------------------------------------------------------------------------------------
// InnerPosition

<* A position in one text run. Rust: `text::InnerPosition` (crate-private). *>
struct InnerPosition
{
	NodeRef node;
	usz character_index;
}

<* Rust: `InnerPosition::upgrade` (fails for a node that is not a text run or an index past its end). *>
fn InnerPosition? inner_position_upgrade(TreeState* tree_state, WeakPosition weak, FullNodeId node_id) @private
{
	NodeRef node = tree_state.node_by_id(node_id.with_same_tree(weak.node))!;
	if (node.role() != TEXT_RUN) return NO_NODE~;
	if (weak.character_index > node.data().character_lengths().len) return NO_NODE~;
	return { node, weak.character_index };
}

<* Rust: `InnerPosition::clamped_upgrade` (an index past the end of the run is clamped to it). *>
fn InnerPosition? inner_position_clamped_upgrade(TreeState* tree_state, WeakPosition weak, FullNodeId node_id) @private
{
	NodeRef node = tree_state.node_by_id(node_id.with_same_tree(weak.node))!;
	if (node.role() != TEXT_RUN) return NO_NODE~;
	usz len = node.data().character_lengths().len;
	return { node, weak.character_index < len ? weak.character_index : len };
}

fn bool InnerPosition.is_run_start(&self) => self.character_index == 0;

fn bool InnerPosition.is_line_start(&self) => self.is_run_start() && !@ok(self.node.data().previous_on_line());

fn bool InnerPosition.is_run_end(&self) => self.character_index == self.node.data().character_lengths().len;

fn bool InnerPosition.is_line_end(&self) => self.is_run_end() && !@ok(self.node.data().next_on_line());

fn bool InnerPosition.is_paragraph_end(&self) => self.is_line_end() && (self.node.data().value() ?? "").ends_with("\n");

fn bool InnerPosition.is_document_start(&self, NodeRef* root_node)
	=> self.is_run_start() && !@ok(self.node.previous_text_run(root_node));

fn bool InnerPosition.is_document_end(&self, NodeRef* root_node)
	=> self.is_run_end() && !@ok(self.node.next_text_run(root_node));

<* At the end of a run, the start of the next run instead. Rust: `InnerPosition::biased_to_start`. *>
fn InnerPosition InnerPosition.biased_to_start(&self, NodeRef* root_node)
{
	if (self.is_run_end())
	{
		if (try node = self.node.next_text_run(root_node)) return { node, 0 };
	}
	return *self;
}

<* At the start of a run, the end of the previous run instead. Rust: `InnerPosition::biased_to_end`. *>
fn InnerPosition InnerPosition.biased_to_end(&self, NodeRef* root_node)
{
	if (self.is_run_start())
	{
		if (try node = self.node.previous_text_run(root_node)) return { node, node.data().character_lengths().len };
	}
	return *self;
}

<*
 The value that orders positions under `root_node` (the index path of the start-biased run and the character
 index), allocated with `allocator`. Rust: `InnerPosition::comparable`.
*>
fn Comparable InnerPosition.comparable(&self, NodeRef* root_node, Allocator allocator = tmem)
{
	InnerPosition normalized = self.biased_to_start(root_node);
	return { normalized.node.relative_index_path(root_node.full_id(), allocator), normalized.character_index };
}

<* The order of two positions under `root_node`: -1, 0 or 1 (Rust: `comparable().cmp(..)`). *>
fn int InnerPosition.compare(&self, InnerPosition* other, NodeRef* root_node)
{
	@pool()
	{
		Comparable a = self.comparable(root_node, tmem);
		Comparable b = other.comparable(root_node, tmem);
		return a.compare(&b);
	};
}

<* The start of the line, following `previous_on_line`. Rust: `InnerPosition::line_start`. *>
fn InnerPosition InnerPosition.line_start(&self)
{
	NodeRef node = self.node;
	while (try id = node.data().previous_on_line()) node = node.same_tree_node(id)!!;
	return { node, 0 };
}

<* The end of the line, following `next_on_line`. Rust: `InnerPosition::line_end`. *>
fn InnerPosition InnerPosition.line_end(&self)
{
	NodeRef node = self.node;
	while (try id = node.data().next_on_line()) node = node.same_tree_node(id)!!;
	return { node, node.data().character_lengths().len };
}

<* The tree-local position as stored in a node. Rust: `InnerPosition::downgrade`. *>
fn WeakPosition InnerPosition.downgrade(&self) => { .node = self.node.id_, .character_index = self.character_index };

<* Rust: `PartialEq for InnerPosition`. *>
fn bool InnerPosition.eq(self, InnerPosition other) @operator(==)
	=> self.node.full_id() == other.node.full_id() && self.character_index == other.character_index;

<* The ordering key of a position: Rust's `(Vec<usize>, usize)` from `comparable`. *>
struct Comparable
{
	usz[] path;
	usz character_index;
}

<* Lexicographic order, as Rust's tuple and `Vec` `Ord`: -1, 0 or 1. *>
fn int Comparable.compare(&self, Comparable* other)
{
	usz n = self.path.len < other.path.len ? self.path.len : other.path.len;
	for (usz i = 0; i < n; i++)
	{
		if (self.path[i] != other.path[i]) return self.path[i] < other.path[i] ? -1 : 1;
	}
	if (self.path.len != other.path.len) return self.path.len < other.path.len ? -1 : 1;
	if (self.character_index != other.character_index) return self.character_index < other.character_index ? -1 : 1;
	return 0;
}

<* Rust: `PartialEq for (Vec<usize>, usize)`. *>
fn bool Comparable.eq(self, Comparable other) @operator(==) => self.compare(&other) == 0;

// ---------------------------------------------------------------------------------------------------------------------
// Position

<* A position in the text of a text node. Rust: `accesskit_consumer::TextPosition` (`text::Position`). *>
struct Position
{
	NodeRef root_node;
	InnerPosition inner;
}

<* The position as stored in a node's `text_selection`. Rust: `Position::to_raw`. *>
fn WeakPosition Position.to_raw(self) => self.inner.downgrade();

<* The text run the position is in. Rust: `Position::inner_node`. *>
fn NodeRef Position.inner_node(&self) => self.inner.node;

<* The word starts of a run, none in password inputs. Rust: `Position::word_starts`. *>
fn char[] Position.word_starts(&self, NodeRef* node) @private
{
	if (self.root_node.is_password_input()) return {};
	return node.data().word_starts();
}

<* Rust's `binary_search` on sorted word starts: the index of `value` (`found` set) or where it would be inserted. *>
fn usz binary_search(char[] items, usz value, bool* found) @private
{
	usz lo = 0;
	usz hi = items.len;
	while (lo < hi)
	{
		usz mid = lo + (hi - lo) / 2;
		if ((usz)items[mid] == value)
		{
			*found = true;
			return mid;
		}
		if ((usz)items[mid] < value)
		{
			lo = mid + 1;
		}
		else
		{
			hi = mid;
		}
	}
	*found = false;
	return lo;
}

fn Position Position.with_inner(&self, InnerPosition inner) @private => { self.root_node, inner };

<* Rust: `Position::is_format_start`. *>
fn bool Position.is_format_start(&self)
{
	if (self.is_document_start()) return true;
	if (self.inner.character_index != 0) return false;
	NodeRef previous = self.inner.node.previous_text_run(&self.root_node)!!;
	return self.inner.node.text_attributes_differ(&previous);
}

<* Rust: `Position::is_word_start`. *>
fn bool Position.is_word_start(&self)
{
	if (self.is_paragraph_start()) return true;
	bool found;
	binary_search(self.word_starts(&self.inner.node), self.inner.character_index, &found);
	return found;
}

<* Rust: `Position::is_line_start`. *>
fn bool Position.is_line_start(&self) => self.inner.is_line_start();

<* Rust: `Position::is_line_end`. *>
fn bool Position.is_line_end(&self) => self.inner.is_line_end();

<* Rust: `Position::is_paragraph_start`. *>
fn bool Position.is_paragraph_start(&self)
	=> self.is_document_start() || (self.is_line_start() && self.inner.biased_to_end(&self.root_node).is_paragraph_end());

<* Rust: `Position::is_paragraph_end`. *>
fn bool Position.is_paragraph_end(&self) => self.is_document_end() || self.inner.is_paragraph_end();

<* Rust: `Position::is_paragraph_separator`. *>
fn bool Position.is_paragraph_separator(&self)
{
	if (self.is_document_end()) return false;
	Position next = self.forward_to_character_end();
	return !next.is_document_end() && next.is_paragraph_end();
}

<* Rust: `Position::is_page_start`. *>
fn bool Position.is_page_start(&self) => self.is_document_start();

<* Rust: `Position::is_document_start`. *>
fn bool Position.is_document_start(&self) => self.inner.is_document_start(&self.root_node);

<* Rust: `Position::is_document_end`. *>
fn bool Position.is_document_end(&self) => self.inner.is_document_end(&self.root_node);

<* Rust: `Position::to_degenerate_range`. *>
fn TextRange Position.to_degenerate_range(&self) => text_range_new(self.root_node, self.inner, self.inner);

<* The index of the position in the whole text, in UTF-32 code points. Rust: `Position::to_global_usv_index`. *>
fn usz Position.to_global_usv_index(&self)
{
	bool is_masked = self.root_node.text_runs_need_masking();
	usz total_length;
	FullNodeId target = self.inner.node.full_id();
	@pool()
	{
		foreach (node : self.root_node.text_runs(tmem))
		{
			char[] character_lengths = node.data().character_lengths();
			if (is_masked)
			{
				if (node.full_id() == target) return total_length + self.inner.character_index;
				total_length += character_lengths.len;
				continue;
			}
			String node_text = node.data().value() ?? "";
			if (node.full_id() == target)
			{
				usz slice_end = byte_length(character_lengths, self.inner.character_index);
				return total_length + usv_count(node_text[:slice_end]);
			}
			total_length += usv_count(node_text);
		}
	};
	abort("invalid position");
}

<* The index of the position in the whole text, in UTF-16 code units. Rust: `Position::to_global_utf16_index`. *>
fn usz Position.to_global_utf16_index(&self)
{
	bool is_masked = self.root_node.text_runs_need_masking();
	usz total_length;
	FullNodeId target = self.inner.node.full_id();
	usz mask_len = utf16_count(PASSWORD_MASKING_CHARACTER);
	@pool()
	{
		foreach (node : self.root_node.text_runs(tmem))
		{
			char[] character_lengths = node.data().character_lengths();
			if (is_masked)
			{
				if (node.full_id() == target) return total_length + self.inner.character_index * mask_len;
				total_length += character_lengths.len * mask_len;
				continue;
			}
			String node_text = node.data().value() ?? "";
			if (node.full_id() == target)
			{
				usz slice_end = byte_length(character_lengths, self.inner.character_index);
				return total_length + utf16_count(node_text[:slice_end]);
			}
			total_length += utf16_count(node_text);
		}
	};
	abort("invalid position");
}

<* The index of the line the position is on. Rust: `Position::to_line_index`. *>
fn usz Position.to_line_index(&self)
{
	Position pos = *self;
	if (!pos.is_line_start()) pos = pos.backward_to_line_start();
	usz lines_before_current;
	while (!pos.is_document_start())
	{
		pos = pos.backward_to_line_start();
		lines_before_current++;
	}
	return lines_before_current;
}

<* Rust: `Position::biased_to_start`. *>
fn Position Position.biased_to_start(&self) => self.with_inner(self.inner.biased_to_start(&self.root_node));

<* Rust: `Position::biased_to_end`. *>
fn Position Position.biased_to_end(&self) => self.with_inner(self.inner.biased_to_end(&self.root_node));

<* Rust: `Position::forward_to_character_start`. *>
fn Position Position.forward_to_character_start(&self)
{
	InnerPosition pos = self.inner.biased_to_start(&self.root_node);
	InnerPosition next = { pos.node, pos.character_index + 1 };
	return self.with_inner(next.biased_to_start(&self.root_node));
}

<* Rust: `Position::forward_to_character_end`. *>
fn Position Position.forward_to_character_end(&self)
{
	InnerPosition pos = self.inner.biased_to_start(&self.root_node);
	return self.with_inner({ pos.node, pos.character_index + 1 });
}

<* Rust: `Position::backward_to_character_start`. *>
fn Position Position.backward_to_character_start(&self)
{
	InnerPosition pos = self.inner.biased_to_end(&self.root_node);
	InnerPosition previous = { pos.node, pos.character_index - 1 };
	return self.with_inner(previous.biased_to_start(&self.root_node));
}

<* Rust: `Position::forward_to_format_start`. *>
fn Position Position.forward_to_format_start(&self)
{
	NodeRef current = self.inner.node;
	while (try node = current.next_text_run(&self.root_node))
	{
		if (self.inner.node.text_attributes_differ(&node)) return self.with_inner({ node, 0 });
		current = node;
	}
	return self.document_end();
}

<* Rust: `Position::forward_to_format_end`. *>
fn Position Position.forward_to_format_end(&self) => self.forward_to_format_start().biased_to_end();

<* Rust: `Position::backward_to_format_start`. *>
fn Position Position.backward_to_format_start(&self)
{
	if (self.inner.character_index != 0)
	{
		Position test_pos = self.with_inner({ self.inner.node, 0 });
		if (test_pos.is_format_start()) return test_pos;
	}
	NodeRef current = self.inner.node;
	while (try node = current.previous_text_run(&self.root_node))
	{
		Position test_pos = self.with_inner({ node, 0 });
		if (test_pos.is_format_start()) return test_pos;
		current = node;
	}
	return self.document_start();
}

<* Rust: `Position::forward_to_word_start`. *>
fn Position Position.forward_to_word_start(&self)
{
	InnerPosition pos = self.inner.biased_to_start(&self.root_node);
	char[] word_starts = self.word_starts(&pos.node);
	bool found;
	usz index = binary_search(word_starts, pos.character_index, &found);
	if (found) index++;
	if (index < word_starts.len) return self.with_inner({ pos.node, word_starts[index] });
	NodeRef current = pos.node;
	while (try node = current.next_text_run(&self.root_node))
	{
		Position start_pos = self.with_inner({ node, 0 });
		if (start_pos.is_paragraph_start()) return start_pos;
		char[] starts = self.word_starts(&node);
		if (starts.len) return self.with_inner({ node, starts[0] });
		current = node;
	}
	return self.document_end();
}

<* Rust: `Position::forward_to_word_end`. *>
fn Position Position.forward_to_word_end(&self) => self.forward_to_word_start().biased_to_end();

<* Rust: `Position::backward_to_word_start`. *>
fn Position Position.backward_to_word_start(&self)
{
	char[] word_starts = self.word_starts(&self.inner.node);
	bool found;
	usz index = binary_search(word_starts, self.inner.character_index, &found);
	if (index > 0) return self.with_inner({ self.inner.node, word_starts[index - 1] });
	if (self.inner.character_index != 0)
	{
		Position start_pos = self.with_inner({ self.inner.node, 0 });
		if (start_pos.is_paragraph_start()) return start_pos;
	}
	NodeRef current = self.inner.node;
	while (try node = current.previous_text_run(&self.root_node))
	{
		char[] starts = self.word_starts(&node);
		if (starts.len) return self.with_inner({ node, starts[^1] });
		Position start_pos = self.with_inner({ node, 0 });
		if (start_pos.is_paragraph_start()) return start_pos;
		current = node;
	}
	return self.document_start();
}

<* Rust: `Position::forward_to_line_start`. *>
fn Position Position.forward_to_line_start(&self) => self.with_inner(self.inner.line_end().biased_to_start(&self.root_node));

<* Rust: `Position::forward_to_line_end`. *>
fn Position Position.forward_to_line_end(&self) => self.with_inner(self.inner.biased_to_start(&self.root_node).line_end());

<* Rust: `Position::backward_to_line_start`. *>
fn Position Position.backward_to_line_start(&self)
	=> self.with_inner(self.inner.biased_to_end(&self.root_node).line_start().biased_to_start(&self.root_node));

<* Rust: `Position::forward_to_paragraph_start`. *>
fn Position Position.forward_to_paragraph_start(&self)
{
	Position current = *self;
	while (true)
	{
		current = current.forward_to_line_start();
		if (current.is_document_end() || current.inner.biased_to_end(&self.root_node).is_paragraph_end()) break;
	}
	return current;
}

<* Rust: `Position::forward_to_paragraph_end`. *>
fn Position Position.forward_to_paragraph_end(&self)
{
	Position current = *self;
	while (true)
	{
		current = current.forward_to_line_end();
		if (current.is_document_end() || current.inner.is_paragraph_end()) break;
	}
	return current;
}

<* Rust: `Position::backward_to_paragraph_start`. *>
fn Position Position.backward_to_paragraph_start(&self)
{
	Position current = *self;
	while (true)
	{
		current = current.backward_to_line_start();
		if (current.is_paragraph_start()) break;
	}
	return current;
}

<* Rust: `Position::forward_to_page_start` (a document is one page). *>
fn Position Position.forward_to_page_start(&self) => self.document_end();

<* Rust: `Position::forward_to_page_end`. *>
fn Position Position.forward_to_page_end(&self) => self.document_end();

<* Rust: `Position::backward_to_page_start`. *>
fn Position Position.backward_to_page_start(&self) => self.document_start();

<* Rust: `Position::document_end`. *>
fn Position Position.document_end(&self) => self.root_node.document_end();

<* Rust: `Position::document_start`. *>
fn Position Position.document_start(&self) => self.root_node.document_start();

<* Rust: `PartialEq for Position`. *>
fn bool Position.eq(self, Position other) @operator(==)
	=> self.root_node.full_id() == other.root_node.full_id() && self.inner == other.inner;

<*
 The order of two positions of the same text node: -1, 0 or 1. Rust: `PartialOrd for Position`.
 @return? NO_NODE : "the positions belong to different text nodes"
*>
fn int? Position.partial_cmp(&self, Position* other)
{
	if (self.root_node.full_id() != other.root_node.full_id()) return NO_NODE~;
	return self.inner.compare(&other.inner, &self.root_node);
}

<* `self < other` for positions of the same text node (false otherwise). *>
fn bool Position.lt(&self, Position* other) => (self.partial_cmp(other) ?? 0) < 0;

// ---------------------------------------------------------------------------------------------------------------------
// TextRange

<* A range of the text of a text node. Rust: `accesskit_consumer::TextRange` (`text::Range`). *>
struct TextRange
{
	NodeRef node;
	InnerPosition start;
	InnerPosition end;
}

<* Rust: `Range::new` (the endpoints are swapped when `start` is after `end`). *>
fn TextRange text_range_new(NodeRef node, InnerPosition start, InnerPosition end) @private
{
	if (start.compare(&end, &node) > 0) return { node, end, start };
	return { node, start, end };
}

<* The text node. Rust: `Range::node`. *>
fn NodeRef TextRange.get_node(&self) => self.node;

<* Rust: `Range::start`. *>
fn Position TextRange.start_position(&self) => { self.node, self.start };

<* Rust: `Range::end`. *>
fn Position TextRange.end_position(&self) => { self.node, self.end };

<* Rust: `Range::is_degenerate`. *>
fn bool TextRange.is_degenerate(&self) => self.start.compare(&self.end, &self.node) == 0;

<*
 The text runs the range covers, in order (allocated with `allocator`). A degenerate range is not normalized, so the
 caret at the end of a wrapped line stays on that line. Rust: the private `Range::walk`.
*>
fn NodeRef[] TextRange.walk_nodes(&self, Allocator allocator = tmem)
{
	InnerPosition start = self.start;
	InnerPosition end = self.start;
	if (!self.is_degenerate())
	{
		start = self.start.biased_to_start(&self.node);
		end = self.end.biased_to_end(&self.node);
	}
	List{NodeRef} out;
	out.init(allocator);
	out.push(start.node);
	if (start.node.full_id() == end.node.full_id()) return out.array_view();
	NodeRef current = start.node;
	while (try node = current.next_text_run(&self.node))
	{
		out.push(node);
		if (node.full_id() == end.node.full_id()) break;
		current = node;
	}
	return out.array_view();
}

<* The character range of `node` that the range covers. *>
fn void TextRange.run_bounds(&self, NodeRef* node, usz* start_index, usz* end_index) @private
{
	*start_index = node.full_id() == self.start.node.full_id() ? self.start.character_index : 0;
	*end_index = node.full_id() == self.end.node.full_id() ? self.end.character_index : node.data().character_lengths().len;
}

<* Receives each piece of a range's text; returns true to stop. Rust: the `FnMut(&NodeRef, &str) -> Option<T>` of `traverse_text`. *>
alias TextVisitor = fn bool(NodeRef* node, String text, void* user);

<*
 Call `f` with each text run of the range and its part of the text (masked in password inputs) until it returns
 true; returns whether it stopped early. Rust: `Range::traverse_text`.
*>
fn bool TextRange.traverse_text(&self, TextVisitor f, void* user = null)
{
	bool is_masked = self.node.text_runs_need_masking();
	@pool()
	{
		foreach (node : self.walk_nodes(tmem))
		{
			usz start_index;
			usz end_index;
			self.run_bounds(&node, &start_index, &end_index);
			if (is_masked)
			{
				DString masked;
				masked.init(tmem);
				for (usz i = start_index; i < end_index; i++) masked.append(PASSWORD_MASKING_CHARACTER);
				if (f(&node, masked.str_view(), user)) return true;
				continue;
			}
			String value = node.data().value() ?? "";
			char[] character_lengths = node.data().character_lengths();
			String s;
			if (start_index == end_index)
			{
				s = "";
			}
			else if (start_index == 0 && end_index == character_lengths.len)
			{
				s = value;
			}
			else
			{
				usz slice_start = byte_length(character_lengths, start_index);
				usz slice_end = byte_length(character_lengths, end_index);
				s = value[slice_start..slice_end - 1];
			}
			if (f(&node, s, user)) return true;
		}
	};
	return false;
}

<* Append the range's text to `out`. Rust: `Range::write_text`. *>
fn void TextRange.write_text(&self, DString* out)
{
	self.traverse_text(fn bool(NodeRef* node, String text, void* user) {
		((DString*)user).append(text);
		return false;
	}, out);
}

<*
 The range's text: a single allocation from `allocator` (even when empty) that the caller frees with
 `text.free(allocator)`. Rust: `Range::text`.
*>
fn String TextRange.text(&self, Allocator allocator = tmem)
{
	DString out;
	out.init(tmem);
	self.write_text(&out);
	return out.str_view().copy(allocator);
}

<* The per-character metrics of a run (normalized in password inputs). Rust: `text::CharacterMetrics`. *>
struct CharacterMetrics @private
{
	float[] positions;
	float[] widths;
	bool is_password;
}

fn CharacterMetrics? character_metrics(NodeRef* node, NodeRef* root_node) @private
{
	float[] positions = node.data().character_positions()!;
	float[] widths = node.data().character_widths()!;
	return { positions, widths, root_node.is_password_input() };
}

fn usz CharacterMetrics.len(&self) @private => self.positions.len < self.widths.len ? self.positions.len : self.widths.len;

fn float CharacterMetrics.position(&self, usz index) @private
{
	if (!self.is_password) return self.positions[index];
	float step = self.positions.len >= 2 ? self.positions[1] - self.positions[0] : self.widths[0];
	return self.positions[0] + (float)index * step;
}

fn float CharacterMetrics.width(&self, usz index) @private => self.is_password ? self.widths[0] : self.widths[index];

<*
 The range's transformed bounding boxes relative to the tree's container (e.g. window), allocated with `allocator`.

 If the return value is empty, it means that the source tree doesn't provide enough information to calculate bounding
 boxes. Otherwise, there will always be at least one box, even if it's zero-width, as it is for a degenerate range.
 Rust: `Range::bounding_boxes`.
*>
fn Rect[] TextRange.bounding_boxes(&self, Allocator allocator = tmem)
{
	List{Rect} result;
	result.init(allocator);
	@pool()
	{
		foreach (node : self.walk_nodes(tmem))
		{
			Rect? bounds = node.data().bounds();
			CharacterMetrics? metrics = character_metrics(&node, &self.node);
			TextDirection? direction = node.text_direction();
			if (catch bounds, metrics, direction)
			{
				result.free();
				return {};
			}
			Rect rect = bounds;
			char[] character_lengths = node.data().character_lengths();
			usz start_index;
			usz end_index;
			self.run_bounds(&node, &start_index, &end_index);
			if (start_index != 0 || end_index != character_lengths.len)
			{
				float pixel_start_f = start_index < character_lengths.len
					? metrics.position(start_index)
					: metrics.position(start_index - 1) + metrics.width(start_index - 1);
				float pixel_end_f = end_index == start_index
					? pixel_start_f
					: metrics.position(end_index - 1) + metrics.width(end_index - 1);
				double pixel_start = (double)pixel_start_f;
				double pixel_end = (double)pixel_end_f;
				switch (direction)
				{
					case LEFT_TO_RIGHT:
						double orig_left = rect.x0;
						rect.x0 = orig_left + pixel_start;
						rect.x1 = orig_left + pixel_end;
					case RIGHT_TO_LEFT:
						double orig_right = rect.x1;
						rect.x1 = orig_right - pixel_start;
						rect.x0 = orig_right - pixel_end;
					// Note: The following directions assume that the rectangle, in the node's coordinate space, is y-down.
					case TOP_TO_BOTTOM:
						double orig_top = rect.y0;
						rect.y0 = orig_top + pixel_start;
						rect.y1 = orig_top + pixel_end;
					case BOTTOM_TO_TOP:
						double orig_bottom = rect.y1;
						rect.y1 = orig_bottom - pixel_start;
						rect.y0 = orig_bottom - pixel_end;
				}
			}
			result.push(node.transform().transform_rect_bbox(rect));
		}
	};
	return result.array_view();
}

fn void TextRange.fix_start_bias(&self) @private
{
	if (!self.is_degenerate()) self.start = self.start.biased_to_start(&self.node);
}

<*
 Move the start (and the end too when it would come before the start). Rust: `Range::set_start`.
 @require pos.root_node.full_id() == self.node.full_id() : "the position must belong to the range's text node"
*>
fn void TextRange.set_start(&self, Position pos)
{
	self.start = pos.inner;
	// `>=` because if the two endpoints are equivalent but with a different bias, we want to normalize the bias.
	if (self.start.compare(&self.end, &self.node) >= 0) self.end = self.start;
	self.fix_start_bias();
}

<*
 Move the end (and the start too when it would come after the end). Rust: `Range::set_end`.
 @require pos.root_node.full_id() == self.node.full_id() : "the position must belong to the range's text node"
*>
fn void TextRange.set_end(&self, Position pos)
{
	self.end = pos.inner;
	if (self.start.compare(&self.end, &self.node) >= 0) self.start = self.end;
	self.fix_start_bias();
}

<* The range as a node's `text_selection`. Rust: `Range::to_text_selection`. *>
fn TextSelection TextRange.to_text_selection(&self) => { .anchor = self.start.downgrade(), .focus = self.end.downgrade() };

<* A copy that survives tree updates (its comparison paths are allocated with `allocator`). Rust: `Range::downgrade`. *>
fn WeakTextRange TextRange.downgrade(&self, Allocator allocator)
{
	return {
		.node_id = self.node.full_id(),
		.start = self.start.downgrade(),
		.end = self.end.downgrade(),
		.start_comparable = self.start.comparable(&self.node, allocator),
		.end_comparable = self.end.comparable(&self.node, allocator),
		.allocator = allocator,
	};
}

<* Rust: `PartialEq for Range`. *>
fn bool TextRange.eq(self, TextRange other) @operator(==)
	=> self.node.full_id() == other.node.full_id() && self.start == other.start && self.end == other.end;

// ---------------------------------------------------------------------------------------------------------------------
// WeakTextRange

<* A text range that survives tree updates. Rust: `accesskit_consumer::WeakTextRange` (`text::WeakRange`). Free with `free`. *>
struct WeakTextRange
{
	FullNodeId node_id;
	WeakPosition start;
	WeakPosition end;
	Comparable start_comparable;
	Comparable end_comparable;
	Allocator allocator;
}

<* Rust: `WeakRange::node_id`. *>
fn FullNodeId WeakTextRange.get_node_id(&self) => self.node_id;

<* Rust: `WeakRange::start_comparable`. *>
fn Comparable WeakTextRange.get_start_comparable(&self) => self.start_comparable;

<* Rust: `WeakRange::end_comparable`. *>
fn Comparable WeakTextRange.get_end_comparable(&self) => self.end_comparable;

<* The text node, if it still exists and supports text ranges. Rust: `WeakRange::upgrade_node`. *>
fn NodeRef? WeakTextRange.upgrade_node(&self, TreeState* tree_state)
{
	NodeRef node = tree_state.node_by_id(self.node_id)!;
	if (!node.supports_text_ranges()) return NO_NODE~;
	return node;
}

<* The range in `tree_state`, if its node and endpoints still exist. Rust: `WeakRange::upgrade`. *>
fn TextRange? WeakTextRange.upgrade(&self, TreeState* tree_state)
{
	NodeRef node = self.upgrade_node(tree_state)!;
	InnerPosition start = inner_position_upgrade(tree_state, self.start, self.node_id)!;
	InnerPosition end = inner_position_upgrade(tree_state, self.end, self.node_id)!;
	return { node, start, end };
}

<* A copy allocated with `allocator`. Rust: `Clone for WeakRange`. *>
fn WeakTextRange WeakTextRange.clone(&self, Allocator allocator)
{
	WeakTextRange out = *self;
	out.start_comparable.path = alloc::clone_slice(allocator, self.start_comparable.path);
	out.end_comparable.path = alloc::clone_slice(allocator, self.end_comparable.path);
	out.allocator = allocator;
	return out;
}

<* Rust: `PartialEq for WeakRange`. *>
fn bool WeakTextRange.eq(self, WeakTextRange other) @operator(==)
	=> self.node_id == other.node_id && self.start.node == other.start.node && self.start.character_index == other.start.character_index
	&& self.end.node == other.end.node && self.end.character_index == other.end.character_index
	&& self.start_comparable == other.start_comparable && self.end_comparable == other.end_comparable;

<* Release the comparison paths. *>
fn void WeakTextRange.free(&self)
{
	if (self.allocator)
	{
		if (self.start_comparable.path.len) alloc::free(self.allocator, self.start_comparable.path.ptr);
		if (self.end_comparable.path.len) alloc::free(self.allocator, self.end_comparable.path.ptr);
	}
	*self = {};
}

// ---------------------------------------------------------------------------------------------------------------------
// NodeRef: text

<* Rust: `NodeRef::text_attributes_differ`. *>
fn bool NodeRef.text_attributes_differ(&self, NodeRef* other)
{
	return @optionals_differ(self.font_family(), other.font_family())
		|| @optionals_differ(self.language(), other.language())
		|| @optionals_differ(self.font_size(), other.font_size())
		|| @optionals_differ(self.font_weight(), other.font_weight())
		|| @optionals_differ(self.background_color(), other.background_color())
		|| @optionals_differ(self.foreground_color(), other.foreground_color())
		|| @optionals_differ(self.overline(), other.overline())
		|| @optionals_differ(self.strikethrough(), other.strikethrough())
		|| @optionals_differ(self.underline(), other.underline())
		|| @optionals_differ(self.text_align(), other.text_align())
		|| @optionals_differ(self.vertical_offset(), other.vertical_offset());
	// TODO (as in Rust): more attributes
}

<* Rust's `Option<T> != Option<T>`. *>
macro bool @optionals_differ(#a, #b) @private
{
	bool a_some = @ok(#a);
	bool b_some = @ok(#b);
	if (a_some != b_some) return true;
	if (!a_some) return false;
	return !((#a)!! == (#b)!!);
}

<* The start of the text. Rust: `NodeRef::document_start`. *>
fn Position NodeRef.document_start(&self) => { *self, { self.first_text_run()!!, 0 } };

<* The end of the text. Rust: `NodeRef::document_end`. *>
fn Position NodeRef.document_end(&self)
{
	NodeRef node = self.last_text_run()!!;
	return { *self, { node, node.data().character_lengths().len } };
}

<* The whole text. Rust: `NodeRef::document_range`. *>
fn TextRange NodeRef.document_range(&self)
	=> text_range_new(*self, self.document_start().inner, self.document_end().inner);

<* Rust: `NodeRef::has_text_selection`. *>
fn bool NodeRef.has_text_selection(&self) => @ok(self.data().text_selection());

<*
 The selection (or caret) as a range, its endpoints clamped to their runs. Rust: `NodeRef::text_selection` (which
 panics on an endpoint that is not a text run of the tree; that is `NO_NODE` here).
*>
fn TextRange? NodeRef.text_selection(&self)
{
	TextSelection selection = self.data().text_selection()!;
	InnerPosition anchor = inner_position_clamped_upgrade(self.tree_state, selection.anchor, self.full_id())!;
	InnerPosition focus = inner_position_clamped_upgrade(self.tree_state, selection.focus, self.full_id())!;
	return text_range_new(*self, anchor, focus);
}

<* Rust: `NodeRef::text_selection_anchor`. *>
fn Position? NodeRef.text_selection_anchor(&self)
{
	TextSelection selection = self.data().text_selection()!;
	return { *self, inner_position_clamped_upgrade(self.tree_state, selection.anchor, self.full_id())! };
}

<* Rust: `NodeRef::text_selection_focus`. *>
fn Position? NodeRef.text_selection_focus(&self)
{
	TextSelection selection = self.data().text_selection()!;
	return { *self, inner_position_clamped_upgrade(self.tree_state, selection.focus, self.full_id())! };
}

<* The index of the character of a text run at `point` (in the run's coordinate space). *>
fn usz character_index_at_point(NodeRef* node, NodeRef* root_node, Point point) @private
{
	// We know the node has a bounding rectangle because it was returned by a hit test.
	Rect rect = node.data().bounds()!!;
	char[] character_lengths = node.data().character_lengths();
	CharacterMetrics? metrics = character_metrics(node, root_node);
	if (catch metrics) return 0;
	TextDirection? direction = node.text_direction();
	if (catch direction) return 0;
	for (usz i = metrics.len(); i > 0; i--)
	{
		float position = metrics.position(i - 1);
		float width = metrics.width(i - 1);
		double relative_pos;
		switch (direction)
		{
			case LEFT_TO_RIGHT: relative_pos = point.x - rect.x0;
			case RIGHT_TO_LEFT: relative_pos = rect.x1 - point.x;
			// Note: The following directions assume that the rectangle, in the node's coordinate space, is y-down.
			case TOP_TO_BOTTOM: relative_pos = point.y - rect.y0;
			case BOTTOM_TO_TOP: relative_pos = rect.y1 - point.y;
		}
		if (relative_pos >= (double)position && relative_pos < (double)(position + width)) return i - 1;
	}
	return character_lengths.len;
}

<* The nearest text position to `point` in this node's coordinate space. Rust: `NodeRef::text_position_at_point`. *>
fn Position NodeRef.text_position_at_point(&self, Point point)
{
	FullNodeId id = self.full_id();
	Point node_point;
	if (try node = self.hit_test(point, &text_node_filter, &id, &node_point))
	{
		if (node.role() == TEXT_RUN) return { *self, { node, character_index_at_point(&node, self, node_point) } };
	}

	// The following tests can assume that the point is not within any text run.

	if (try node = self.first_text_run())
	{
		if (try rect = node.bounding_box_in_coordinate_space(self))
		{
			Point origin = rect.origin();
			if (point.x < origin.x || point.y < origin.y) return self.document_start();
		}
	}

	NodeRef? current = self.last_text_run();
	while (try node = current)
	{
		Rect? rect = node.bounding_box_in_coordinate_space(self);
		TextDirection? direction = node.text_direction();
		if (try rect && try direction)
		{
			bool is_past_end;
			switch (direction)
			{
				case LEFT_TO_RIGHT: is_past_end = point.y >= rect.y0 && point.y < rect.y1 && point.x >= rect.x1;
				case RIGHT_TO_LEFT: is_past_end = point.y >= rect.y0 && point.y < rect.y1 && point.x < rect.x0;
				// Note: The following directions assume that the rectangle, in the root node's coordinate space, is y-down.
				case TOP_TO_BOTTOM: is_past_end = point.x >= rect.x0 && point.x < rect.x1 && point.y >= rect.y1;
				case BOTTOM_TO_TOP: is_past_end = point.x >= rect.x0 && point.x < rect.x1 && point.y < rect.y0;
			}
			if (is_past_end) return { *self, { node, node.data().character_lengths().len } };
		}
		current = node.previous_text_run(self);
	}

	return self.document_end();
}

<* The range of line `line_index` (0-based). Rust: `NodeRef::line_range_from_index`. *>
fn TextRange? NodeRef.line_range_from_index(&self, usz line_index)
{
	Position pos = self.document_start();
	if (line_index > 0)
	{
		if (pos.is_document_end() || pos.forward_to_line_end().is_document_end()) return NO_NODE~;
		for (usz i = 0; i < line_index; i++)
		{
			if (pos.is_document_end()) return NO_NODE~;
			pos = pos.forward_to_line_start();
		}
	}
	Position end = pos.is_document_end() ? pos : pos.forward_to_line_end();
	return text_range_new(*self, pos.inner, end.inner);
}

<* The position at a UTF-32 code point index of the whole text. Rust: `NodeRef::text_position_from_global_usv_index`. *>
fn Position? NodeRef.text_position_from_global_usv_index(&self, usz index)
{
	bool is_masked = self.text_runs_need_masking();
	usz total_length;
	@pool()
	{
		foreach (node : self.text_runs(tmem))
		{
			char[] character_lengths = node.data().character_lengths();
			if (is_masked)
			{
				usz new_total_length = total_length + character_lengths.len;
				if (index >= total_length && index < new_total_length) return { *self, { node, index - total_length } };
				total_length = new_total_length;
				continue;
			}
			String node_text = node.data().value() ?? "";
			usz new_total_length = total_length + usv_count(node_text);
			if (index >= total_length && index < new_total_length)
			{
				usz local = index - total_length;
				usz utf8_length;
				usz usv_length;
				foreach (character_index, utf8_char_length : character_lengths)
				{
					usz new_utf8_length = utf8_length + utf8_char_length;
					usz new_usv_length = usv_length + usv_count(node_text[utf8_length..new_utf8_length - 1]);
					if (local >= usv_length && local < new_usv_length) return { *self, { node, (usz)character_index } };
					utf8_length = new_utf8_length;
					usv_length = new_usv_length;
				}
				abort("index out of range");
			}
			total_length = new_total_length;
		}
	};
	if (index == total_length) return self.document_end();
	return NO_NODE~;
}

<* The position at a UTF-16 code unit index of the whole text. Rust: `NodeRef::text_position_from_global_utf16_index`. *>
fn Position? NodeRef.text_position_from_global_utf16_index(&self, usz index)
{
	bool is_masked = self.text_runs_need_masking();
	usz mask_len = utf16_count(PASSWORD_MASKING_CHARACTER);
	usz total_length;
	@pool()
	{
		foreach (node : self.text_runs(tmem))
		{
			char[] character_lengths = node.data().character_lengths();
			if (is_masked)
			{
				usz new_total_length = total_length + character_lengths.len * mask_len;
				if (index >= total_length && index < new_total_length) return { *self, { node, (index - total_length) / mask_len } };
				total_length = new_total_length;
				continue;
			}
			String node_text = node.data().value() ?? "";
			usz new_total_length = total_length + utf16_count(node_text);
			if (index >= total_length && index < new_total_length)
			{
				usz local = index - total_length;
				usz utf8_length;
				usz utf16_length;
				foreach (character_index, utf8_char_length : character_lengths)
				{
					usz new_utf8_length = utf8_length + utf8_char_length;
					usz new_utf16_length = utf16_length + utf16_count(node_text[utf8_length..new_utf8_length - 1]);
					if (local >= utf16_length && local < new_utf16_length) return { *self, { node, (usz)character_index } };
					utf8_length = new_utf8_length;
					utf16_length = new_utf16_length;
				}
				abort("index out of range");
			}
			total_length = new_total_length;
		}
	};
	if (index == total_length) return self.document_end();
	return NO_NODE~;
}

// ---------------------------------------------------------------------------------------------------------------------
// Inherited text attributes (Rust: the `inherited_properties!` / `inherited_flags!` macros)

<* Rust: `NodeRef::text_direction` (inherited from ancestors). *>
fn TextDirection? NodeRef.text_direction(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().text_direction()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::font_family` (inherited from ancestors). *>
fn String? NodeRef.font_family(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().font_family()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::language` (inherited from ancestors). *>
fn String? NodeRef.language(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().language()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::font_size` (inherited from ancestors). *>
fn float? NodeRef.font_size(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().font_size()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::font_weight` (inherited from ancestors). *>
fn float? NodeRef.font_weight(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().font_weight()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::background_color` (inherited from ancestors). *>
fn Color? NodeRef.background_color(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().background_color()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::foreground_color` (inherited from ancestors). *>
fn Color? NodeRef.foreground_color(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().foreground_color()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::overline` (inherited from ancestors). *>
fn TextDecoration? NodeRef.overline(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().overline()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::strikethrough` (inherited from ancestors). *>
fn TextDecoration? NodeRef.strikethrough(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().strikethrough()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::underline` (inherited from ancestors). *>
fn TextDecoration? NodeRef.underline(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().underline()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::text_align` (inherited from ancestors). *>
fn TextAlign? NodeRef.text_align(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().text_align()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::vertical_offset` (inherited from ancestors). *>
fn VerticalOffset? NodeRef.vertical_offset(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (try value = node.data().vertical_offset()) return value;
		node = node.parent()!;
	}
}

<* Rust: `NodeRef::is_italic` (set on the node or an ancestor). *>
fn bool NodeRef.is_italic(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (node.data().is_italic()) return true;
		NodeRef? parent = node.parent();
		if (catch parent) return false;
		node = parent;
	}
}

<* Rust: `Position::text_direction`. *>
fn TextDirection? Position.text_direction(&self) => self.inner.node.text_direction();
<* Rust: `Position::font_family`. *>
fn String? Position.font_family(&self) => self.inner.node.font_family();
<* Rust: `Position::language`. *>
fn String? Position.language(&self) => self.inner.node.language();
<* Rust: `Position::font_size`. *>
fn float? Position.font_size(&self) => self.inner.node.font_size();
<* Rust: `Position::font_weight`. *>
fn float? Position.font_weight(&self) => self.inner.node.font_weight();
<* Rust: `Position::background_color`. *>
fn Color? Position.background_color(&self) => self.inner.node.background_color();
<* Rust: `Position::foreground_color`. *>
fn Color? Position.foreground_color(&self) => self.inner.node.foreground_color();
<* Rust: `Position::overline`. *>
fn TextDecoration? Position.overline(&self) => self.inner.node.overline();
<* Rust: `Position::strikethrough`. *>
fn TextDecoration? Position.strikethrough(&self) => self.inner.node.strikethrough();
<* Rust: `Position::underline`. *>
fn TextDecoration? Position.underline(&self) => self.inner.node.underline();
<* Rust: `Position::text_align`. *>
fn TextAlign? Position.text_align(&self) => self.inner.node.text_align();
<* Rust: `Position::vertical_offset`. *>
fn VerticalOffset? Position.vertical_offset(&self) => self.inner.node.vertical_offset();
<* Rust: `Position::is_italic`. *>
fn bool Position.is_italic(&self) => self.inner.node.is_italic();

<*
 The value of an optional property over the runs of a range: the same everywhere (`single`, possibly none) or mixed.
 Rust: `Range::fetch_property`.
*>
macro TextRange.fetch_property(&self, $Type, getter) @private
{
	RangePropertyValue{$Type} result;
	bool have_value;
	@pool()
	{
		foreach (&node : self.walk_nodes(tmem))
		{
			$Type? value = getter(node);
			RangePropertyValue{$Type} current = { .is_some = @ok(value), .value = value ?? ($Type){} };
			if (!have_value)
			{
				result = current;
				have_value = true;
			}
			else if (!(current == result))
			{
				result = { .is_mixed = true };
				break;
			}
		}
	};
	return result;
}

<* Rust: `Range::text_direction`. *>
fn RangePropertyValue{TextDirection} TextRange.text_direction(&self) => self.fetch_property(TextDirection, &NodeRef.text_direction);
<* Rust: `Range::font_family`. *>
fn RangePropertyValue{String} TextRange.font_family(&self) => self.fetch_property(String, &NodeRef.font_family);
<* Rust: `Range::language`. *>
fn RangePropertyValue{String} TextRange.language(&self) => self.fetch_property(String, &NodeRef.language);
<* Rust: `Range::font_size`. *>
fn RangePropertyValue{float} TextRange.font_size(&self) => self.fetch_property(float, &NodeRef.font_size);
<* Rust: `Range::font_weight`. *>
fn RangePropertyValue{float} TextRange.font_weight(&self) => self.fetch_property(float, &NodeRef.font_weight);
<* Rust: `Range::background_color`. *>
fn RangePropertyValue{Color} TextRange.background_color(&self) => self.fetch_property(Color, &NodeRef.background_color);
<* Rust: `Range::foreground_color`. *>
fn RangePropertyValue{Color} TextRange.foreground_color(&self) => self.fetch_property(Color, &NodeRef.foreground_color);
<* Rust: `Range::overline`. *>
fn RangePropertyValue{TextDecoration} TextRange.overline(&self) => self.fetch_property(TextDecoration, &NodeRef.overline);
<* Rust: `Range::strikethrough`. *>
fn RangePropertyValue{TextDecoration} TextRange.strikethrough(&self) => self.fetch_property(TextDecoration, &NodeRef.strikethrough);
<* Rust: `Range::underline`. *>
fn RangePropertyValue{TextDecoration} TextRange.underline(&self) => self.fetch_property(TextDecoration, &NodeRef.underline);
<* Rust: `Range::text_align`. *>
fn RangePropertyValue{TextAlign} TextRange.text_align(&self) => self.fetch_property(TextAlign, &NodeRef.text_align);
<* Rust: `Range::vertical_offset`. *>
fn RangePropertyValue{VerticalOffset} TextRange.vertical_offset(&self) => self.fetch_property(VerticalOffset, &NodeRef.vertical_offset);

<* Rust: `Range::is_italic` (a `RangePropertyValue<bool>`: `is_some` is always set unless mixed). *>
fn RangePropertyValue{bool} TextRange.is_italic(&self)
{
	RangePropertyValue{bool} result;
	bool have_value;
	@pool()
	{
		foreach (&node : self.walk_nodes(tmem))
		{
			RangePropertyValue{bool} current = { .is_some = true, .value = node.is_italic() };
			if (!have_value)
			{
				result = current;
				have_value = true;
			}
			else if (!(current == result))
			{
				result = { .is_mixed = true };
				break;
			}
		}
	};
	return result;
}

<*
 The value of a text attribute over a range. Rust: `accesskit_consumer::TextRangePropertyValue<Option<T>>`
 (`RangePropertyValue`): `Single(Some(value))` is `{ .is_some, .value }`, `Single(None)` is `{}` and `Mixed` is
 `{ .is_mixed }`.
*>
module accesskit_consumer::range_property_value <Type>;
import accesskit_consumer;

struct RangePropertyValue
{
	bool is_mixed;
	bool is_some;
	Type value;
}

<* Rust: `RangePropertyValue::Single(Some(value))`. *>
fn RangePropertyValue single(Type value) => { .is_some = true, .value = value };

<* Rust: `RangePropertyValue::Single(None)`. *>
fn RangePropertyValue single_none() => { };

<* Rust: `RangePropertyValue::Mixed`. *>
fn RangePropertyValue mixed() => { .is_mixed = true };

<* The single value, if the range has one. *>
fn Type? RangePropertyValue.get(self)
{
	if (self.is_mixed || !self.is_some) return accesskit_consumer::NO_NODE~;
	return self.value;
}

<* Rust: `PartialEq for RangePropertyValue`. *>
fn bool RangePropertyValue.eq(self, RangePropertyValue other) @operator(==)
{
	if (self.is_mixed || other.is_mixed) return self.is_mixed == other.is_mixed;
	if (self.is_some != other.is_some) return false;
	return !self.is_some || self.value == other.value;
}

<* Map the single value with `f` (`fn Out(Type)`), keeping none and mixed. Rust: `RangePropertyValue::map`. *>
macro RangePropertyValue.map(self, $Out, f)
{
	RangePropertyValue{$Out} out = { .is_mixed = self.is_mixed, .is_some = self.is_some };
	if (self.is_some && !self.is_mixed) out.value = f(self.value);
	return out;
}
