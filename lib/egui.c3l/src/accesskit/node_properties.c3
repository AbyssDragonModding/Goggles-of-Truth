<*
 The properties and flags of an AccessKit `Node` (generated from the property macros of accesskit/src/lib.rs:
 `flag_methods!`, `node_id_vec_property_methods!`, `string_property_methods!`, ...). Do not edit by hand:
 regenerate with the scratch script gen_accesskit.py.

 Getters of optional properties return an Optional that fails with `NOT_SET` (Rust: `None`); vector properties
 return an empty slice when unset, as in Rust. Setters copy their argument into the node's allocator; the slices
 and strings that getters return belong to the node and stay valid until the property is set or cleared again.
*>
module accesskit;
import std::io;
<* Bit flags of a node (Rust: the private `accesskit::Flag`). *>
enum Flag : char @private
{
	HIDDEN,
	MULTISELECTABLE,
	REQUIRED,
	VISITED,
	BUSY,
	LIVE_ATOMIC,
	MODAL,
	TOUCH_TRANSPARENT,
	READ_ONLY,
	DISABLED,
	ITALIC,
	CLIPS_CHILDREN,
	IS_LINE_BREAKING_OBJECT,
	IS_PAGE_BREAKING_OBJECT,
	IS_SPELLING_ERROR,
	IS_GRAMMAR_ERROR,
	IS_SEARCH_MATCH,
	IS_SUGGESTION,
}

<* The bit of the flag in `Node.flags_`. *>
fn uint Flag.mask(self) @private => 1u << self.ordinal;

<* Property identifiers, in Rust order (Rust: the private `accesskit::PropertyId`). *>
enum PropertyId : char @private
{
	CHILDREN,
	CONTROLS,
	DETAILS,
	DESCRIBED_BY,
	FLOW_TO,
	LABELLED_BY,
	OWNS,
	RADIO_GROUP,
	ACTIVE_DESCENDANT,
	ERROR_MESSAGE,
	IN_PAGE_LINK_TARGET,
	MEMBER_OF,
	NEXT_ON_LINE,
	PREVIOUS_ON_LINE,
	POPUP_FOR,
	LABEL,
	DESCRIPTION,
	VALUE,
	ACCESS_KEY,
	AUTHOR_ID,
	CLASS_NAME,
	FONT_FAMILY,
	HTML_ID,
	HTML_TAG,
	INNER_HTML,
	KEYBOARD_SHORTCUT,
	LANGUAGE,
	PLACEHOLDER,
	ROLE_DESCRIPTION,
	STATE_DESCRIPTION,
	TOOLTIP,
	URL,
	ROW_INDEX_TEXT,
	COLUMN_INDEX_TEXT,
	BRAILLE_LABEL,
	BRAILLE_ROLE_DESCRIPTION,
	SCROLL_X,
	SCROLL_XMIN,
	SCROLL_XMAX,
	SCROLL_Y,
	SCROLL_YMIN,
	SCROLL_YMAX,
	NUMERIC_VALUE,
	MIN_NUMERIC_VALUE,
	MAX_NUMERIC_VALUE,
	NUMERIC_VALUE_STEP,
	NUMERIC_VALUE_JUMP,
	FONT_SIZE,
	FONT_WEIGHT,
	ROW_COUNT,
	COLUMN_COUNT,
	ROW_INDEX,
	COLUMN_INDEX,
	ROW_SPAN,
	COLUMN_SPAN,
	LEVEL,
	SIZE_OF_SET,
	POSITION_IN_SET,
	COLOR_VALUE,
	BACKGROUND_COLOR,
	FOREGROUND_COLOR,
	OVERLINE,
	STRIKETHROUGH,
	UNDERLINE,
	CHARACTER_LENGTHS,
	WORD_STARTS,
	CHARACTER_POSITIONS,
	CHARACTER_WIDTHS,
	EXPANDED,
	SELECTED,
	INVALID,
	TOGGLED,
	LIVE,
	TEXT_DIRECTION,
	ORIENTATION,
	SORT_DIRECTION,
	ARIA_CURRENT,
	AUTO_COMPLETE,
	HAS_POPUP,
	LIST_STYLE,
	TEXT_ALIGN,
	VERTICAL_OFFSET,
	TRANSFORM,
	BOUNDS,
	TEXT_SELECTION,
	CUSTOM_ACTIONS,
	TREE_ID,
}

<* The serde (camelCase) names of the properties, by `PropertyId` ordinal. *>
const String[*] PROPERTY_SERDE_NAMES @private = {
	"children",
	"controls",
	"details",
	"describedBy",
	"flowTo",
	"labelledBy",
	"owns",
	"radioGroup",
	"activeDescendant",
	"errorMessage",
	"inPageLinkTarget",
	"memberOf",
	"nextOnLine",
	"previousOnLine",
	"popupFor",
	"label",
	"description",
	"value",
	"accessKey",
	"authorId",
	"className",
	"fontFamily",
	"htmlId",
	"htmlTag",
	"innerHtml",
	"keyboardShortcut",
	"language",
	"placeholder",
	"roleDescription",
	"stateDescription",
	"tooltip",
	"url",
	"rowIndexText",
	"columnIndexText",
	"brailleLabel",
	"brailleRoleDescription",
	"scrollX",
	"scrollXMin",
	"scrollXMax",
	"scrollY",
	"scrollYMin",
	"scrollYMax",
	"numericValue",
	"minNumericValue",
	"maxNumericValue",
	"numericValueStep",
	"numericValueJump",
	"fontSize",
	"fontWeight",
	"rowCount",
	"columnCount",
	"rowIndex",
	"columnIndex",
	"rowSpan",
	"columnSpan",
	"level",
	"sizeOfSet",
	"positionInSet",
	"colorValue",
	"backgroundColor",
	"foregroundColor",
	"overline",
	"strikethrough",
	"underline",
	"characterLengths",
	"wordStarts",
	"characterPositions",
	"characterWidths",
	"expanded",
	"selected",
	"invalid",
	"toggled",
	"live",
	"textDirection",
	"orientation",
	"sortDirection",
	"ariaCurrent",
	"autoComplete",
	"hasPopup",
	"listStyle",
	"textAlign",
	"verticalOffset",
	"transform",
	"bounds",
	"textSelection",
	"customActions",
	"treeId",
};

<* The value kind each property holds, by `PropertyId` ordinal. *>
const PropertyKind[*] PROPERTY_KINDS @private = {
	NODE_ID_VEC,
	NODE_ID_VEC,
	NODE_ID_VEC,
	NODE_ID_VEC,
	NODE_ID_VEC,
	NODE_ID_VEC,
	NODE_ID_VEC,
	NODE_ID_VEC,
	NODE_ID,
	NODE_ID,
	NODE_ID,
	NODE_ID,
	NODE_ID,
	NODE_ID,
	NODE_ID,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	STRING,
	F64,
	F64,
	F64,
	F64,
	F64,
	F64,
	F64,
	F64,
	F64,
	F64,
	F64,
	F32,
	F32,
	USIZE,
	USIZE,
	USIZE,
	USIZE,
	USIZE,
	USIZE,
	USIZE,
	USIZE,
	USIZE,
	COLOR,
	COLOR,
	COLOR,
	TEXT_DECORATION,
	TEXT_DECORATION,
	TEXT_DECORATION,
	LENGTH_VEC,
	LENGTH_VEC,
	COORD_VEC,
	COORD_VEC,
	BOOL,
	BOOL,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	UNIQUE_ENUM,
	AFFINE,
	RECT,
	TEXT_SELECTION,
	CUSTOM_ACTION_VEC,
	TREE_ID,
};

<* For UNIQUE_ENUM properties: the number of values of the enum, by `PropertyId` ordinal (0 for the rest). *>
const char[*] PROPERTY_ENUM_LENS @private = {
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	Invalid::values.len,
	Toggled::values.len,
	Live::values.len,
	TextDirection::values.len,
	Orientation::values.len,
	SortDirection::values.len,
	AriaCurrent::values.len,
	AutoComplete::values.len,
	HasPopup::values.len,
	ListStyle::values.len,
	TextAlign::values.len,
	VerticalOffset::values.len,
	0,
	0,
	0,
	0,
	0,
};

<*
 Whether this node and its descendants are excluded from the tree
 presented to assistive technologies and from hit testing. ARIA
 equivalent: `aria-hidden`.

 **Difference with ARIA:** `aria-hidden` controls exposure to assistive
 technologies, while this property also excludes the node from hit
 testing.

 `aria-hidden`: https://www.w3.org/TR/wai-aria-1.2/#aria-hidden

 Rust: `Node::is_hidden`.
*>
fn bool Node.is_hidden(&self) => (self.flags_ & Flag.HIDDEN.mask()) != 0;
<* Rust: `Node::set_hidden`. *>
fn void Node.set_hidden(&self) => self.flags_ |= Flag.HIDDEN.mask();
<* Rust: `Node::clear_hidden`. *>
fn void Node.clear_hidden(&self) => self.flags_ &= ~Flag.HIDDEN.mask();

<*
 Whether users may select more than one selectable descendant. ARIA
 equivalent: `aria-multiselectable`.

 `aria-multiselectable`: https://www.w3.org/TR/wai-aria-1.2/#aria-multiselectable

 Rust: `Node::is_multiselectable`.
*>
fn bool Node.is_multiselectable(&self) => (self.flags_ & Flag.MULTISELECTABLE.mask()) != 0;
<* Rust: `Node::set_multiselectable`. *>
fn void Node.set_multiselectable(&self) => self.flags_ |= Flag.MULTISELECTABLE.mask();
<* Rust: `Node::clear_multiselectable`. *>
fn void Node.clear_multiselectable(&self) => self.flags_ &= ~Flag.MULTISELECTABLE.mask();

<*
 Whether user input or selection is required on this node. ARIA
 equivalent: `aria-required`.

 `aria-required`: https://www.w3.org/TR/wai-aria-1.2/#aria-required

 Rust: `Node::is_required`.
*>
fn bool Node.is_required(&self) => (self.flags_ & Flag.REQUIRED.mask()) != 0;
<* Rust: `Node::set_required`. *>
fn void Node.set_required(&self) => self.flags_ |= Flag.REQUIRED.mask();
<* Rust: `Node::clear_required`. *>
fn void Node.clear_required(&self) => self.flags_ &= ~Flag.REQUIRED.mask();

<*
 Whether this node represents a link that has been visited.

 Rust: `Node::is_visited`.
*>
fn bool Node.is_visited(&self) => (self.flags_ & Flag.VISITED.mask()) != 0;
<* Rust: `Node::set_visited`. *>
fn void Node.set_visited(&self) => self.flags_ |= Flag.VISITED.mask();
<* Rust: `Node::clear_visited`. *>
fn void Node.clear_visited(&self) => self.flags_ &= ~Flag.VISITED.mask();

<*
 Whether this node is being modified and updates should be withheld until
 it is ready. ARIA equivalent: `aria-busy`.

 `aria-busy`: https://www.w3.org/TR/wai-aria-1.2/#aria-busy

 Rust: `Node::is_busy`.
*>
fn bool Node.is_busy(&self) => (self.flags_ & Flag.BUSY.mask()) != 0;
<* Rust: `Node::set_busy`. *>
fn void Node.set_busy(&self) => self.flags_ |= Flag.BUSY.mask();
<* Rust: `Node::clear_busy`. *>
fn void Node.clear_busy(&self) => self.flags_ &= ~Flag.BUSY.mask();

<*
 Whether updates to this live region should be presented as a whole. ARIA
 equivalent: `aria-atomic`.

 `aria-atomic`: https://www.w3.org/TR/wai-aria-1.2/#aria-atomic

 Rust: `Node::is_live_atomic`.
*>
fn bool Node.is_live_atomic(&self) => (self.flags_ & Flag.LIVE_ATOMIC.mask()) != 0;
<* Rust: `Node::set_live_atomic`. *>
fn void Node.set_live_atomic(&self) => self.flags_ |= Flag.LIVE_ATOMIC.mask();
<* Rust: `Node::clear_live_atomic`. *>
fn void Node.clear_live_atomic(&self) => self.flags_ &= ~Flag.LIVE_ATOMIC.mask();

<*
 Whether this dialog is modal. ARIA equivalent: `aria-modal`.

 `aria-modal`: https://www.w3.org/TR/wai-aria-1.2/#aria-modal

 Rust: `Node::is_modal`.
*>
fn bool Node.is_modal(&self) => (self.flags_ & Flag.MODAL.mask()) != 0;
<* Rust: `Node::set_modal`. *>
fn void Node.set_modal(&self) => self.flags_ |= Flag.MODAL.mask();
<* Rust: `Node::clear_modal`. *>
fn void Node.clear_modal(&self) => self.flags_ &= ~Flag.MODAL.mask();

<*
 Whether touches pass through this node when a screen reader is in touch
 exploration mode, as they normally do on a virtual keyboard.

 Rust: `Node::is_touch_transparent`.
*>
fn bool Node.is_touch_transparent(&self) => (self.flags_ & Flag.TOUCH_TRANSPARENT.mask()) != 0;
<* Rust: `Node::set_touch_transparent`. *>
fn void Node.set_touch_transparent(&self) => self.flags_ |= Flag.TOUCH_TRANSPARENT.mask();
<* Rust: `Node::clear_touch_transparent`. *>
fn void Node.clear_touch_transparent(&self) => self.flags_ &= ~Flag.TOUCH_TRANSPARENT.mask();

<*
 Whether this text widget permits focus and selection but not editing.
 ARIA equivalent: `aria-readonly`.

 `aria-readonly`: https://www.w3.org/TR/wai-aria-1.2/#aria-readonly

 Rust: `Node::is_read_only`.
*>
fn bool Node.is_read_only(&self) => (self.flags_ & Flag.READ_ONLY.mask()) != 0;
<* Rust: `Node::set_read_only`. *>
fn void Node.set_read_only(&self) => self.flags_ |= Flag.READ_ONLY.mask();
<* Rust: `Node::clear_read_only`. *>
fn void Node.clear_read_only(&self) => self.flags_ &= ~Flag.READ_ONLY.mask();

<*
 Whether this control or group of controls is unavailable for interaction.
 ARIA equivalent: `aria-disabled`.

 `aria-disabled`: https://www.w3.org/TR/wai-aria-1.2/#aria-disabled

 Rust: `Node::is_disabled`.
*>
fn bool Node.is_disabled(&self) => (self.flags_ & Flag.DISABLED.mask()) != 0;
<* Rust: `Node::set_disabled`. *>
fn void Node.set_disabled(&self) => self.flags_ |= Flag.DISABLED.mask();
<* Rust: `Node::clear_disabled`. *>
fn void Node.clear_disabled(&self) => self.flags_ &= ~Flag.DISABLED.mask();

<*
 Whether this node's text is italic.

 Rust: `Node::is_italic`.
*>
fn bool Node.is_italic(&self) => (self.flags_ & Flag.ITALIC.mask()) != 0;
<* Rust: `Node::set_italic`. *>
fn void Node.set_italic(&self) => self.flags_ |= Flag.ITALIC.mask();
<* Rust: `Node::clear_italic`. *>
fn void Node.clear_italic(&self) => self.flags_ &= ~Flag.ITALIC.mask();

<*
 Whether this node clips child content outside its bounds.

 Rust: `Node::clips_children`.
*>
fn bool Node.clips_children(&self) => (self.flags_ & Flag.CLIPS_CHILDREN.mask()) != 0;
<* Rust: `Node::set_clips_children`. *>
fn void Node.set_clips_children(&self) => self.flags_ |= Flag.CLIPS_CHILDREN.mask();
<* Rust: `Node::clear_clips_children`. *>
fn void Node.clear_clips_children(&self) => self.flags_ &= ~Flag.CLIPS_CHILDREN.mask();

<*
 Whether this node causes a hard line break.

 Rust: `Node::is_line_breaking_object`.
*>
fn bool Node.is_line_breaking_object(&self) => (self.flags_ & Flag.IS_LINE_BREAKING_OBJECT.mask()) != 0;
<* Rust: `Node::set_is_line_breaking_object`. *>
fn void Node.set_is_line_breaking_object(&self) => self.flags_ |= Flag.IS_LINE_BREAKING_OBJECT.mask();
<* Rust: `Node::clear_is_line_breaking_object`. *>
fn void Node.clear_is_line_breaking_object(&self) => self.flags_ &= ~Flag.IS_LINE_BREAKING_OBJECT.mask();

<*
 Whether this node causes a page break.

 Rust: `Node::is_page_breaking_object`.
*>
fn bool Node.is_page_breaking_object(&self) => (self.flags_ & Flag.IS_PAGE_BREAKING_OBJECT.mask()) != 0;
<* Rust: `Node::set_is_page_breaking_object`. *>
fn void Node.set_is_page_breaking_object(&self) => self.flags_ |= Flag.IS_PAGE_BREAKING_OBJECT.mask();
<* Rust: `Node::clear_is_page_breaking_object`. *>
fn void Node.clear_is_page_breaking_object(&self) => self.flags_ &= ~Flag.IS_PAGE_BREAKING_OBJECT.mask();

<*
 Whether this node's text is marked as a spelling error.

 Rust: `Node::is_spelling_error`.
*>
fn bool Node.is_spelling_error(&self) => (self.flags_ & Flag.IS_SPELLING_ERROR.mask()) != 0;
<* Rust: `Node::set_is_spelling_error`. *>
fn void Node.set_is_spelling_error(&self) => self.flags_ |= Flag.IS_SPELLING_ERROR.mask();
<* Rust: `Node::clear_is_spelling_error`. *>
fn void Node.clear_is_spelling_error(&self) => self.flags_ &= ~Flag.IS_SPELLING_ERROR.mask();

<*
 Whether this node's text is marked as a grammar error.

 Rust: `Node::is_grammar_error`.
*>
fn bool Node.is_grammar_error(&self) => (self.flags_ & Flag.IS_GRAMMAR_ERROR.mask()) != 0;
<* Rust: `Node::set_is_grammar_error`. *>
fn void Node.set_is_grammar_error(&self) => self.flags_ |= Flag.IS_GRAMMAR_ERROR.mask();
<* Rust: `Node::clear_is_grammar_error`. *>
fn void Node.clear_is_grammar_error(&self) => self.flags_ &= ~Flag.IS_GRAMMAR_ERROR.mask();

<*
 Whether this node represents text matching the current search.

 Rust: `Node::is_search_match`.
*>
fn bool Node.is_search_match(&self) => (self.flags_ & Flag.IS_SEARCH_MATCH.mask()) != 0;
<* Rust: `Node::set_is_search_match`. *>
fn void Node.set_is_search_match(&self) => self.flags_ |= Flag.IS_SEARCH_MATCH.mask();
<* Rust: `Node::clear_is_search_match`. *>
fn void Node.clear_is_search_match(&self) => self.flags_ &= ~Flag.IS_SEARCH_MATCH.mask();

<*
 Whether this node's text is a suggested replacement.

 Rust: `Node::is_suggestion`.
*>
fn bool Node.is_suggestion(&self) => (self.flags_ & Flag.IS_SUGGESTION.mask()) != 0;
<* Rust: `Node::set_is_suggestion`. *>
fn void Node.set_is_suggestion(&self) => self.flags_ |= Flag.IS_SUGGESTION.mask();
<* Rust: `Node::clear_is_suggestion`. *>
fn void Node.clear_is_suggestion(&self) => self.flags_ &= ~Flag.IS_SUGGESTION.mask();

<*
 The ordered list of this node's direct children in the tree. The order
 should match the intended reading and navigation order.

 Rust: `Node::children`.
*>
fn NodeId[] Node.children(&self) => self.get_node_id_vec(PropertyId.CHILDREN);
<* Rust: `Node::set_children` (copies `value`). *>
fn void Node.set_children(&self, NodeId[] value) => self.set_node_id_vec(PropertyId.CHILDREN, value);
<* Rust: `Node::push_child`. *>
fn void Node.push_child(&self, NodeId item) => self.push_to_node_id_vec(PropertyId.CHILDREN, item);
<* Rust: `Node::clear_children`. *>
fn void Node.clear_children(&self) => self.clear_property(PropertyId.CHILDREN);

<*
 The nodes whose contents or presence are controlled by this node. ARIA
 equivalent: `aria-controls`.

 `aria-controls`: https://www.w3.org/TR/wai-aria-1.2/#aria-controls

 Rust: `Node::controls`.
*>
fn NodeId[] Node.controls(&self) => self.get_node_id_vec(PropertyId.CONTROLS);
<* Rust: `Node::set_controls` (copies `value`). *>
fn void Node.set_controls(&self, NodeId[] value) => self.set_node_id_vec(PropertyId.CONTROLS, value);
<* Rust: `Node::push_controlled`. *>
fn void Node.push_controlled(&self, NodeId item) => self.push_to_node_id_vec(PropertyId.CONTROLS, item);
<* Rust: `Node::clear_controls`. *>
fn void Node.clear_controls(&self) => self.clear_property(PropertyId.CONTROLS);

<*
 The nodes that provide detailed, structured descriptions for this node
 and that users may navigate to. Use `Node::described_by` when a
 plain-text description is sufficient. ARIA equivalent: `aria-details`.

 **Difference with ARIA:** `aria-details` references a single element,
 while this property may reference multiple nodes.

 `aria-details`: https://www.w3.org/TR/wai-aria-1.2/#aria-details

 Rust: `Node::details`.
*>
fn NodeId[] Node.details(&self) => self.get_node_id_vec(PropertyId.DETAILS);
<* Rust: `Node::set_details` (copies `value`). *>
fn void Node.set_details(&self, NodeId[] value) => self.set_node_id_vec(PropertyId.DETAILS, value);
<* Rust: `Node::push_detail`. *>
fn void Node.push_detail(&self, NodeId item) => self.push_to_node_id_vec(PropertyId.DETAILS, item);
<* Rust: `Node::clear_details`. *>
fn void Node.clear_details(&self) => self.clear_property(PropertyId.DETAILS);

<*
 The nodes whose contents provide a plain-text description for this node.
 Use `Node::details` for structured content that users may need to
 navigate. ARIA equivalent: `aria-describedby`.

 `aria-describedby`: https://www.w3.org/TR/wai-aria-1.2/#aria-describedby

 Rust: `Node::described_by`.
*>
fn NodeId[] Node.described_by(&self) => self.get_node_id_vec(PropertyId.DESCRIBED_BY);
<* Rust: `Node::set_described_by` (copies `value`). *>
fn void Node.set_described_by(&self, NodeId[] value) => self.set_node_id_vec(PropertyId.DESCRIBED_BY, value);
<* Rust: `Node::push_described_by`. *>
fn void Node.push_described_by(&self, NodeId item) => self.push_to_node_id_vec(PropertyId.DESCRIBED_BY, item);
<* Rust: `Node::clear_described_by`. *>
fn void Node.clear_described_by(&self) => self.clear_property(PropertyId.DESCRIBED_BY);

<*
 The nodes that follow this node in an alternate reading order. ARIA
 equivalent: `aria-flowto`.

 `aria-flowto`: https://www.w3.org/TR/wai-aria-1.2/#aria-flowto

 Rust: `Node::flow_to`.
*>
fn NodeId[] Node.flow_to(&self) => self.get_node_id_vec(PropertyId.FLOW_TO);
<* Rust: `Node::set_flow_to` (copies `value`). *>
fn void Node.set_flow_to(&self, NodeId[] value) => self.set_node_id_vec(PropertyId.FLOW_TO, value);
<* Rust: `Node::push_flow_to`. *>
fn void Node.push_flow_to(&self, NodeId item) => self.push_to_node_id_vec(PropertyId.FLOW_TO, item);
<* Rust: `Node::clear_flow_to`. *>
fn void Node.clear_flow_to(&self) => self.clear_property(PropertyId.FLOW_TO);

<*
 The nodes that label this node. ARIA equivalent: `aria-labelledby`.

 `aria-labelledby`: https://www.w3.org/TR/wai-aria-1.2/#aria-labelledby

 Rust: `Node::labelled_by`.
*>
fn NodeId[] Node.labelled_by(&self) => self.get_node_id_vec(PropertyId.LABELLED_BY);
<* Rust: `Node::set_labelled_by` (copies `value`). *>
fn void Node.set_labelled_by(&self, NodeId[] value) => self.set_node_id_vec(PropertyId.LABELLED_BY, value);
<* Rust: `Node::push_labelled_by`. *>
fn void Node.push_labelled_by(&self, NodeId item) => self.push_to_node_id_vec(PropertyId.LABELLED_BY, item);
<* Rust: `Node::clear_labelled_by`. *>
fn void Node.clear_labelled_by(&self) => self.clear_property(PropertyId.LABELLED_BY);

<*
 Nodes owned by this node that are not already its descendants in the
 tree. This property is unnecessary for direct children or other
 descendants. ARIA equivalent: `aria-owns`.

 `aria-owns`: https://www.w3.org/TR/wai-aria-1.2/#aria-owns

 Rust: `Node::owns`.
*>
fn NodeId[] Node.owns(&self) => self.get_node_id_vec(PropertyId.OWNS);
<* Rust: `Node::set_owns` (copies `value`). *>
fn void Node.set_owns(&self, NodeId[] value) => self.set_node_id_vec(PropertyId.OWNS, value);
<* Rust: `Node::push_owned`. *>
fn void Node.push_owned(&self, NodeId item) => self.push_to_node_id_vec(PropertyId.OWNS, item);
<* Rust: `Node::clear_owns`. *>
fn void Node.clear_owns(&self) => self.clear_property(PropertyId.OWNS);

<*
 For a radio button, the list of all radio buttons in the same group,
 including this node.

 Rust: `Node::radio_group`.
*>
fn NodeId[] Node.radio_group(&self) => self.get_node_id_vec(PropertyId.RADIO_GROUP);
<* Rust: `Node::set_radio_group` (copies `value`). *>
fn void Node.set_radio_group(&self, NodeId[] value) => self.set_node_id_vec(PropertyId.RADIO_GROUP, value);
<* Rust: `Node::push_to_radio_group`. *>
fn void Node.push_to_radio_group(&self, NodeId item) => self.push_to_node_id_vec(PropertyId.RADIO_GROUP, item);
<* Rust: `Node::clear_radio_group`. *>
fn void Node.clear_radio_group(&self) => self.clear_property(PropertyId.RADIO_GROUP);

<*
 For a composite widget such as a listbox, tree, or grid, identifies
 the currently active descendant. Used when focus remains on the container
 while the active item changes. ARIA equivalent: `aria-activedescendant`.

 `aria-activedescendant`: https://www.w3.org/TR/wai-aria-1.2/#aria-activedescendant

 Rust: `Node::active_descendant`.
 @return? NOT_SET
*>
fn NodeId? Node.active_descendant(&self)
{
	PropertyValue* v = self.get_property(PropertyId.ACTIVE_DESCENDANT);
	if (!v || v.kind != NODE_ID) return NOT_SET~;
	return v.node_id;
}
<* Rust: `Node::set_active_descendant`. *>
fn void Node.set_active_descendant(&self, NodeId value) => self.set_property(PropertyId.ACTIVE_DESCENDANT, { .kind = NODE_ID, .node_id = value });
<* Rust: `Node::clear_active_descendant`. *>
fn void Node.clear_active_descendant(&self) => self.clear_property(PropertyId.ACTIVE_DESCENDANT);

<*
 The node that provides an error message for this node. This should
 normally be used with `Node::invalid`. ARIA equivalent:
 `aria-errormessage`.

 `aria-errormessage`: https://www.w3.org/TR/wai-aria-1.2/#aria-errormessage

 Rust: `Node::error_message`.
 @return? NOT_SET
*>
fn NodeId? Node.error_message(&self)
{
	PropertyValue* v = self.get_property(PropertyId.ERROR_MESSAGE);
	if (!v || v.kind != NODE_ID) return NOT_SET~;
	return v.node_id;
}
<* Rust: `Node::set_error_message`. *>
fn void Node.set_error_message(&self, NodeId value) => self.set_property(PropertyId.ERROR_MESSAGE, { .kind = NODE_ID, .node_id = value });
<* Rust: `Node::clear_error_message`. *>
fn void Node.clear_error_message(&self) => self.clear_property(PropertyId.ERROR_MESSAGE);

<*
 The target of this link when it points to another location in the same
 document.

 Rust: `Node::in_page_link_target`.
 @return? NOT_SET
*>
fn NodeId? Node.in_page_link_target(&self)
{
	PropertyValue* v = self.get_property(PropertyId.IN_PAGE_LINK_TARGET);
	if (!v || v.kind != NODE_ID) return NOT_SET~;
	return v.node_id;
}
<* Rust: `Node::set_in_page_link_target`. *>
fn void Node.set_in_page_link_target(&self, NodeId value) => self.set_property(PropertyId.IN_PAGE_LINK_TARGET, { .kind = NODE_ID, .node_id = value });
<* Rust: `Node::clear_in_page_link_target`. *>
fn void Node.clear_in_page_link_target(&self) => self.clear_property(PropertyId.IN_PAGE_LINK_TARGET);

<*
 The group to which this node belongs.

 Rust: `Node::member_of`.
 @return? NOT_SET
*>
fn NodeId? Node.member_of(&self)
{
	PropertyValue* v = self.get_property(PropertyId.MEMBER_OF);
	if (!v || v.kind != NODE_ID) return NOT_SET~;
	return v.node_id;
}
<* Rust: `Node::set_member_of`. *>
fn void Node.set_member_of(&self, NodeId value) => self.set_property(PropertyId.MEMBER_OF, { .kind = NODE_ID, .node_id = value });
<* Rust: `Node::clear_member_of`. *>
fn void Node.clear_member_of(&self) => self.clear_property(PropertyId.MEMBER_OF);

<*
 The next text run on the same visual line. The target's
 `Node::previous_on_line` should point back to this node.

 Rust: `Node::next_on_line`.
 @return? NOT_SET
*>
fn NodeId? Node.next_on_line(&self)
{
	PropertyValue* v = self.get_property(PropertyId.NEXT_ON_LINE);
	if (!v || v.kind != NODE_ID) return NOT_SET~;
	return v.node_id;
}
<* Rust: `Node::set_next_on_line`. *>
fn void Node.set_next_on_line(&self, NodeId value) => self.set_property(PropertyId.NEXT_ON_LINE, { .kind = NODE_ID, .node_id = value });
<* Rust: `Node::clear_next_on_line`. *>
fn void Node.clear_next_on_line(&self) => self.clear_property(PropertyId.NEXT_ON_LINE);

<*
 The previous text run on the same visual line. The target's
 `Node::next_on_line` should point back to this node.

 Rust: `Node::previous_on_line`.
 @return? NOT_SET
*>
fn NodeId? Node.previous_on_line(&self)
{
	PropertyValue* v = self.get_property(PropertyId.PREVIOUS_ON_LINE);
	if (!v || v.kind != NODE_ID) return NOT_SET~;
	return v.node_id;
}
<* Rust: `Node::set_previous_on_line`. *>
fn void Node.set_previous_on_line(&self, NodeId value) => self.set_property(PropertyId.PREVIOUS_ON_LINE, { .kind = NODE_ID, .node_id = value });
<* Rust: `Node::clear_previous_on_line`. *>
fn void Node.clear_previous_on_line(&self) => self.clear_property(PropertyId.PREVIOUS_ON_LINE);

<*
 The node for which this node is a popup.

 Rust: `Node::popup_for`.
 @return? NOT_SET
*>
fn NodeId? Node.popup_for(&self)
{
	PropertyValue* v = self.get_property(PropertyId.POPUP_FOR);
	if (!v || v.kind != NODE_ID) return NOT_SET~;
	return v.node_id;
}
<* Rust: `Node::set_popup_for`. *>
fn void Node.set_popup_for(&self, NodeId value) => self.set_property(PropertyId.POPUP_FOR, { .kind = NODE_ID, .node_id = value });
<* Rust: `Node::clear_popup_for`. *>
fn void Node.clear_popup_for(&self) => self.clear_property(PropertyId.POPUP_FOR);

<*
 The label of this node. If the label is specified via the
 `Node::labelled_by` relation, this doesn't need to be set. The text
 content of a node with the `Role::Label` role should be provided via
 `Node::value`, not this property. ARIA equivalent: `aria-label`.

 `aria-label`: https://www.w3.org/TR/wai-aria-1.2/#aria-label

 Rust: `Node::label`.
 @return? NOT_SET
*>
fn String? Node.label(&self) => self.get_string_property(PropertyId.LABEL);
<* Rust: `Node::set_label` (copies `value`). *>
fn void Node.set_label(&self, String value) => self.set_string_property(PropertyId.LABEL, value);
<* Rust: `Node::clear_label`. *>
fn void Node.clear_label(&self) => self.clear_property(PropertyId.LABEL);

<*
 Additional information that supplements this node's label. ARIA 1.3
 draft equivalent: `aria-description`.

 `aria-description`: https://www.w3.org/TR/wai-aria-1.3/#aria-description

 Rust: `Node::description`.
 @return? NOT_SET
*>
fn String? Node.description(&self) => self.get_string_property(PropertyId.DESCRIPTION);
<* Rust: `Node::set_description` (copies `value`). *>
fn void Node.set_description(&self, String value) => self.set_string_property(PropertyId.DESCRIPTION, value);
<* Rust: `Node::clear_description`. *>
fn void Node.clear_description(&self) => self.clear_property(PropertyId.DESCRIPTION);

<*
 The text content or string value of this node. ARIA equivalent:
 `aria-valuetext` for range widgets.

 **Difference with ARIA:** Unlike `aria-valuetext`, this property is also
 used for text controls and the text content of nodes such as `Role::Label`
 and `Role::TextRun`.

 Within a `Role::PasswordInput`, this property must only contain
 masking characters. When the password is revealed, use
 `Role::TextInput` instead.

 `aria-valuetext`: https://www.w3.org/TR/wai-aria-1.2/#aria-valuetext

 Rust: `Node::value`.
 @return? NOT_SET
*>
fn String? Node.value(&self) => self.get_string_property(PropertyId.VALUE);
<* Rust: `Node::set_value` (copies `value`). *>
fn void Node.set_value(&self, String value) => self.set_string_property(PropertyId.VALUE, value);
<* Rust: `Node::clear_value`. *>
fn void Node.clear_value(&self) => self.clear_property(PropertyId.VALUE);

<*
 A single character, usually part of this node's name, that can be pressed,
 possibly along with a platform-specific modifier, to perform
 this node's default action. For menu items, the access key is only active
 while the menu is active, in contrast with `keyboard_shortcut`;
 a single menu item may in fact have both properties.

 `keyboard_shortcut`: Node::keyboard_shortcut

 Rust: `Node::access_key`.
 @return? NOT_SET
*>
fn String? Node.access_key(&self) => self.get_string_property(PropertyId.ACCESS_KEY);
<* Rust: `Node::set_access_key` (copies `value`). *>
fn void Node.set_access_key(&self, String value) => self.set_string_property(PropertyId.ACCESS_KEY, value);
<* Rust: `Node::clear_access_key`. *>
fn void Node.clear_access_key(&self) => self.clear_property(PropertyId.ACCESS_KEY);

<*
 A way for application authors to identify this node for automated
 testing purposes. The value must be unique among this node's siblings.

 Rust: `Node::author_id`.
 @return? NOT_SET
*>
fn String? Node.author_id(&self) => self.get_string_property(PropertyId.AUTHOR_ID);
<* Rust: `Node::set_author_id` (copies `value`). *>
fn void Node.set_author_id(&self, String value) => self.set_string_property(PropertyId.AUTHOR_ID, value);
<* Rust: `Node::clear_author_id`. *>
fn void Node.clear_author_id(&self) => self.clear_property(PropertyId.AUTHOR_ID);

<*
 The platform control class name for this node.

 Rust: `Node::class_name`.
 @return? NOT_SET
*>
fn String? Node.class_name(&self) => self.get_string_property(PropertyId.CLASS_NAME);
<* Rust: `Node::set_class_name` (copies `value`). *>
fn void Node.set_class_name(&self, String value) => self.set_string_property(PropertyId.CLASS_NAME, value);
<* Rust: `Node::clear_class_name`. *>
fn void Node.clear_class_name(&self) => self.clear_property(PropertyId.CLASS_NAME);

<*
 The font family used for this node's text. Only set this when it differs
 from the parent.

 Rust: `Node::font_family`.
 @return? NOT_SET
*>
fn String? Node.font_family(&self) => self.get_string_property(PropertyId.FONT_FAMILY);
<* Rust: `Node::set_font_family` (copies `value`). *>
fn void Node.set_font_family(&self, String value) => self.set_string_property(PropertyId.FONT_FAMILY, value);
<* Rust: `Node::clear_font_family`. *>
fn void Node.clear_font_family(&self) => self.clear_property(PropertyId.FONT_FAMILY);

<*
 The ID of the HTML element represented by this node. On platforms
 where both are mapped to the same platform property, this takes
 precedence over `author_id`.

 `author_id`: Node::author_id

 Rust: `Node::html_id`.
 @return? NOT_SET
*>
fn String? Node.html_id(&self) => self.get_string_property(PropertyId.HTML_ID);
<* Rust: `Node::set_html_id` (copies `value`). *>
fn void Node.set_html_id(&self, String value) => self.set_string_property(PropertyId.HTML_ID, value);
<* Rust: `Node::clear_html_id`. *>
fn void Node.clear_html_id(&self) => self.clear_property(PropertyId.HTML_ID);

<*
 The name of the HTML element represented by this node.

 Rust: `Node::html_tag`.
 @return? NOT_SET
*>
fn String? Node.html_tag(&self) => self.get_string_property(PropertyId.HTML_TAG);
<* Rust: `Node::set_html_tag` (copies `value`). *>
fn void Node.set_html_tag(&self, String value) => self.set_string_property(PropertyId.HTML_TAG, value);
<* Rust: `Node::clear_html_tag`. *>
fn void Node.clear_html_tag(&self) => self.clear_property(PropertyId.HTML_TAG);

<*
 Inner HTML of an element. Only used for a top-level math element,
 to support third-party math accessibility products that parse MathML.

 Rust: `Node::inner_html`.
 @return? NOT_SET
*>
fn String? Node.inner_html(&self) => self.get_string_property(PropertyId.INNER_HTML);
<* Rust: `Node::set_inner_html` (copies `value`). *>
fn void Node.set_inner_html(&self, String value) => self.set_string_property(PropertyId.INNER_HTML, value);
<* Rust: `Node::clear_inner_html`. *>
fn void Node.clear_inner_html(&self) => self.clear_property(PropertyId.INNER_HTML);

<*
 A keystroke or sequence of keystrokes, complete with any required
 modifiers(s), that will perform this node's default action.
 The value of this property should be in a human-friendly format. ARIA
 equivalent: `aria-keyshortcuts`.

 `aria-keyshortcuts`: https://www.w3.org/TR/wai-aria-1.2/#aria-keyshortcuts

 Rust: `Node::keyboard_shortcut`.
 @return? NOT_SET
*>
fn String? Node.keyboard_shortcut(&self) => self.get_string_property(PropertyId.KEYBOARD_SHORTCUT);
<* Rust: `Node::set_keyboard_shortcut` (copies `value`). *>
fn void Node.set_keyboard_shortcut(&self, String value) => self.set_string_property(PropertyId.KEYBOARD_SHORTCUT, value);
<* Rust: `Node::clear_keyboard_shortcut`. *>
fn void Node.clear_keyboard_shortcut(&self) => self.clear_property(PropertyId.KEYBOARD_SHORTCUT);

<*
 An [IETF language tag](https://www.rfc-editor.org/info/bcp47).
 Only set this when it differs from the parent.

 Rust: `Node::language`.
 @return? NOT_SET
*>
fn String? Node.language(&self) => self.get_string_property(PropertyId.LANGUAGE);
<* Rust: `Node::set_language` (copies `value`). *>
fn void Node.set_language(&self, String value) => self.set_string_property(PropertyId.LANGUAGE, value);
<* Rust: `Node::clear_language`. *>
fn void Node.clear_language(&self) => self.clear_property(PropertyId.LANGUAGE);

<*
 A short hint that helps the user with data entry when the node has no
 `Node::value`. This property should not be used instead of
 `Node::label`. ARIA equivalent: `aria-placeholder`.

 `aria-placeholder`: https://www.w3.org/TR/wai-aria-1.2/#aria-placeholder

 Rust: `Node::placeholder`.
 @return? NOT_SET
*>
fn String? Node.placeholder(&self) => self.get_string_property(PropertyId.PLACEHOLDER);
<* Rust: `Node::set_placeholder` (copies `value`). *>
fn void Node.set_placeholder(&self, String value) => self.set_string_property(PropertyId.PLACEHOLDER, value);
<* Rust: `Node::clear_placeholder`. *>
fn void Node.clear_placeholder(&self) => self.clear_property(PropertyId.PLACEHOLDER);

<*
 An optional string that may override an assistive technology's
 description of the node's role. Only provide this for custom control types.
 The value should be human-friendly and localized. ARIA equivalent:
 `aria-roledescription`.

 `aria-roledescription`: https://www.w3.org/TR/wai-aria-1.2/#aria-roledescription

 Rust: `Node::role_description`.
 @return? NOT_SET
*>
fn String? Node.role_description(&self) => self.get_string_property(PropertyId.ROLE_DESCRIPTION);
<* Rust: `Node::set_role_description` (copies `value`). *>
fn void Node.set_role_description(&self, String value) => self.set_string_property(PropertyId.ROLE_DESCRIPTION, value);
<* Rust: `Node::clear_role_description`. *>
fn void Node.clear_role_description(&self) => self.clear_property(PropertyId.ROLE_DESCRIPTION);

<*
 An optional string that may override an assistive technology's
 description of the node's state, replacing default strings such as
 "checked" or "selected". Note that most platform accessibility APIs
 and assistive technologies do not support this feature.

 Rust: `Node::state_description`.
 @return? NOT_SET
*>
fn String? Node.state_description(&self) => self.get_string_property(PropertyId.STATE_DESCRIPTION);
<* Rust: `Node::set_state_description` (copies `value`). *>
fn void Node.set_state_description(&self, String value) => self.set_string_property(PropertyId.STATE_DESCRIPTION, value);
<* Rust: `Node::clear_state_description`. *>
fn void Node.clear_state_description(&self) => self.clear_property(PropertyId.STATE_DESCRIPTION);

<*
 If a node's only label comes from a tooltip, it should be exposed through
 this property rather than `label`.

 `label`: Node::label

 Rust: `Node::tooltip`.
 @return? NOT_SET
*>
fn String? Node.tooltip(&self) => self.get_string_property(PropertyId.TOOLTIP);
<* Rust: `Node::set_tooltip` (copies `value`). *>
fn void Node.set_tooltip(&self, String value) => self.set_string_property(PropertyId.TOOLTIP, value);
<* Rust: `Node::clear_tooltip`. *>
fn void Node.clear_tooltip(&self) => self.clear_property(PropertyId.TOOLTIP);

<*
 The target URL of a link.

 Rust: `Node::url`.
 @return? NOT_SET
*>
fn String? Node.url(&self) => self.get_string_property(PropertyId.URL);
<* Rust: `Node::set_url` (copies `value`). *>
fn void Node.set_url(&self, String value) => self.set_string_property(PropertyId.URL, value);
<* Rust: `Node::clear_url`. *>
fn void Node.clear_url(&self) => self.clear_property(PropertyId.URL);

<*
 A human-readable alternative to the numeric row index. ARIA 1.3 draft
 equivalent: `aria-rowindextext`.

 `aria-rowindextext`: https://www.w3.org/TR/wai-aria-1.3/#aria-rowindextext

 Rust: `Node::row_index_text`.
 @return? NOT_SET
*>
fn String? Node.row_index_text(&self) => self.get_string_property(PropertyId.ROW_INDEX_TEXT);
<* Rust: `Node::set_row_index_text` (copies `value`). *>
fn void Node.set_row_index_text(&self, String value) => self.set_string_property(PropertyId.ROW_INDEX_TEXT, value);
<* Rust: `Node::clear_row_index_text`. *>
fn void Node.clear_row_index_text(&self) => self.clear_property(PropertyId.ROW_INDEX_TEXT);

<*
 A human-readable alternative to the numeric column index. ARIA 1.3 draft
 equivalent: `aria-colindextext`.

 `aria-colindextext`: https://www.w3.org/TR/wai-aria-1.3/#aria-colindextext

 Rust: `Node::column_index_text`.
 @return? NOT_SET
*>
fn String? Node.column_index_text(&self) => self.get_string_property(PropertyId.COLUMN_INDEX_TEXT);
<* Rust: `Node::set_column_index_text` (copies `value`). *>
fn void Node.set_column_index_text(&self, String value) => self.set_string_property(PropertyId.COLUMN_INDEX_TEXT, value);
<* Rust: `Node::clear_column_index_text`. *>
fn void Node.clear_column_index_text(&self) => self.clear_property(PropertyId.COLUMN_INDEX_TEXT);

<*
 An alternative to `Node::label` that assistive technologies may present
 on a Braille display instead of speaking it. The value is ordinary text,
 not Unicode Braille characters. ARIA 1.3 draft equivalent:
 `aria-braillelabel`.

 `aria-braillelabel`: https://www.w3.org/TR/wai-aria-1.3/#aria-braillelabel

 Rust: `Node::braille_label`.
 @return? NOT_SET
*>
fn String? Node.braille_label(&self) => self.get_string_property(PropertyId.BRAILLE_LABEL);
<* Rust: `Node::set_braille_label` (copies `value`). *>
fn void Node.set_braille_label(&self, String value) => self.set_string_property(PropertyId.BRAILLE_LABEL, value);
<* Rust: `Node::clear_braille_label`. *>
fn void Node.clear_braille_label(&self) => self.clear_property(PropertyId.BRAILLE_LABEL);

<*
 An alternative to `Node::role_description` that assistive technologies
 may present on a Braille display instead of speaking it. The value is
 ordinary text, not Unicode Braille characters. ARIA 1.3 draft equivalent:
 `aria-brailleroledescription`.

 `aria-brailleroledescription`: https://www.w3.org/TR/wai-aria-1.3/#aria-brailleroledescription

 Rust: `Node::braille_role_description`.
 @return? NOT_SET
*>
fn String? Node.braille_role_description(&self) => self.get_string_property(PropertyId.BRAILLE_ROLE_DESCRIPTION);
<* Rust: `Node::set_braille_role_description` (copies `value`). *>
fn void Node.set_braille_role_description(&self, String value) => self.set_string_property(PropertyId.BRAILLE_ROLE_DESCRIPTION, value);
<* Rust: `Node::clear_braille_role_description`. *>
fn void Node.clear_braille_role_description(&self) => self.clear_property(PropertyId.BRAILLE_ROLE_DESCRIPTION);

<*
 The current horizontal scroll position of this scrollable container.

 Rust: `Node::scroll_x`.
 @return? NOT_SET
*>
fn double? Node.scroll_x(&self)
{
	PropertyValue* v = self.get_property(PropertyId.SCROLL_X);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_scroll_x`. *>
fn void Node.set_scroll_x(&self, double value) => self.set_property(PropertyId.SCROLL_X, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_scroll_x`. *>
fn void Node.clear_scroll_x(&self) => self.clear_property(PropertyId.SCROLL_X);

<*
 The minimum horizontal scroll position of this scrollable container.

 Rust: `Node::scroll_x_min`.
 @return? NOT_SET
*>
fn double? Node.scroll_x_min(&self)
{
	PropertyValue* v = self.get_property(PropertyId.SCROLL_XMIN);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_scroll_x_min`. *>
fn void Node.set_scroll_x_min(&self, double value) => self.set_property(PropertyId.SCROLL_XMIN, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_scroll_x_min`. *>
fn void Node.clear_scroll_x_min(&self) => self.clear_property(PropertyId.SCROLL_XMIN);

<*
 The maximum horizontal scroll position of this scrollable container.

 Rust: `Node::scroll_x_max`.
 @return? NOT_SET
*>
fn double? Node.scroll_x_max(&self)
{
	PropertyValue* v = self.get_property(PropertyId.SCROLL_XMAX);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_scroll_x_max`. *>
fn void Node.set_scroll_x_max(&self, double value) => self.set_property(PropertyId.SCROLL_XMAX, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_scroll_x_max`. *>
fn void Node.clear_scroll_x_max(&self) => self.clear_property(PropertyId.SCROLL_XMAX);

<*
 The current vertical scroll position of this scrollable container.

 Rust: `Node::scroll_y`.
 @return? NOT_SET
*>
fn double? Node.scroll_y(&self)
{
	PropertyValue* v = self.get_property(PropertyId.SCROLL_Y);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_scroll_y`. *>
fn void Node.set_scroll_y(&self, double value) => self.set_property(PropertyId.SCROLL_Y, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_scroll_y`. *>
fn void Node.clear_scroll_y(&self) => self.clear_property(PropertyId.SCROLL_Y);

<*
 The minimum vertical scroll position of this scrollable container.

 Rust: `Node::scroll_y_min`.
 @return? NOT_SET
*>
fn double? Node.scroll_y_min(&self)
{
	PropertyValue* v = self.get_property(PropertyId.SCROLL_YMIN);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_scroll_y_min`. *>
fn void Node.set_scroll_y_min(&self, double value) => self.set_property(PropertyId.SCROLL_YMIN, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_scroll_y_min`. *>
fn void Node.clear_scroll_y_min(&self) => self.clear_property(PropertyId.SCROLL_YMIN);

<*
 The maximum vertical scroll position of this scrollable container.

 Rust: `Node::scroll_y_max`.
 @return? NOT_SET
*>
fn double? Node.scroll_y_max(&self)
{
	PropertyValue* v = self.get_property(PropertyId.SCROLL_YMAX);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_scroll_y_max`. *>
fn void Node.set_scroll_y_max(&self, double value) => self.set_property(PropertyId.SCROLL_YMAX, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_scroll_y_max`. *>
fn void Node.clear_scroll_y_max(&self) => self.clear_property(PropertyId.SCROLL_YMAX);

<*
 The current numeric value of this range widget. ARIA equivalent:
 `aria-valuenow`.

 `aria-valuenow`: https://www.w3.org/TR/wai-aria-1.2/#aria-valuenow

 Rust: `Node::numeric_value`.
 @return? NOT_SET
*>
fn double? Node.numeric_value(&self)
{
	PropertyValue* v = self.get_property(PropertyId.NUMERIC_VALUE);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_numeric_value`. *>
fn void Node.set_numeric_value(&self, double value) => self.set_property(PropertyId.NUMERIC_VALUE, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_numeric_value`. *>
fn void Node.clear_numeric_value(&self) => self.clear_property(PropertyId.NUMERIC_VALUE);

<*
 The minimum allowed numeric value of this range widget. ARIA equivalent:
 `aria-valuemin`.

 `aria-valuemin`: https://www.w3.org/TR/wai-aria-1.2/#aria-valuemin

 Rust: `Node::min_numeric_value`.
 @return? NOT_SET
*>
fn double? Node.min_numeric_value(&self)
{
	PropertyValue* v = self.get_property(PropertyId.MIN_NUMERIC_VALUE);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_min_numeric_value`. *>
fn void Node.set_min_numeric_value(&self, double value) => self.set_property(PropertyId.MIN_NUMERIC_VALUE, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_min_numeric_value`. *>
fn void Node.clear_min_numeric_value(&self) => self.clear_property(PropertyId.MIN_NUMERIC_VALUE);

<*
 The maximum allowed numeric value of this range widget. ARIA equivalent:
 `aria-valuemax`.

 `aria-valuemax`: https://www.w3.org/TR/wai-aria-1.2/#aria-valuemax

 Rust: `Node::max_numeric_value`.
 @return? NOT_SET
*>
fn double? Node.max_numeric_value(&self)
{
	PropertyValue* v = self.get_property(PropertyId.MAX_NUMERIC_VALUE);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_max_numeric_value`. *>
fn void Node.set_max_numeric_value(&self, double value) => self.set_property(PropertyId.MAX_NUMERIC_VALUE, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_max_numeric_value`. *>
fn void Node.clear_max_numeric_value(&self) => self.clear_property(PropertyId.MAX_NUMERIC_VALUE);

<*
 The amount by which the numeric value changes when incremented or
 decremented by one step.

 Rust: `Node::numeric_value_step`.
 @return? NOT_SET
*>
fn double? Node.numeric_value_step(&self)
{
	PropertyValue* v = self.get_property(PropertyId.NUMERIC_VALUE_STEP);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_numeric_value_step`. *>
fn void Node.set_numeric_value_step(&self, double value) => self.set_property(PropertyId.NUMERIC_VALUE_STEP, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_numeric_value_step`. *>
fn void Node.clear_numeric_value_step(&self) => self.clear_property(PropertyId.NUMERIC_VALUE_STEP);

<*
 The amount by which the numeric value changes for a large increment or
 decrement.

 Rust: `Node::numeric_value_jump`.
 @return? NOT_SET
*>
fn double? Node.numeric_value_jump(&self)
{
	PropertyValue* v = self.get_property(PropertyId.NUMERIC_VALUE_JUMP);
	if (!v || v.kind != F64) return NOT_SET~;
	return v.num_f64;
}
<* Rust: `Node::set_numeric_value_jump`. *>
fn void Node.set_numeric_value_jump(&self, double value) => self.set_property(PropertyId.NUMERIC_VALUE_JUMP, { .kind = F64, .num_f64 = value });
<* Rust: `Node::clear_numeric_value_jump`. *>
fn void Node.clear_numeric_value_jump(&self) => self.clear_property(PropertyId.NUMERIC_VALUE_JUMP);

<*
 Font size is in pixels.

 Rust: `Node::font_size`.
 @return? NOT_SET
*>
fn float? Node.font_size(&self)
{
	PropertyValue* v = self.get_property(PropertyId.FONT_SIZE);
	if (!v || v.kind != F32) return NOT_SET~;
	return v.num_f32;
}
<* Rust: `Node::set_font_size`. *>
fn void Node.set_font_size(&self, float value) => self.set_property(PropertyId.FONT_SIZE, { .kind = F32, .num_f32 = value });
<* Rust: `Node::clear_font_size`. *>
fn void Node.clear_font_size(&self) => self.clear_property(PropertyId.FONT_SIZE);

<*
 Font weight can take on any arbitrary numeric value. Increments of 100 in
 range `[0, 900]` represent keywords such as light, normal, bold, etc.

 Rust: `Node::font_weight`.
 @return? NOT_SET
*>
fn float? Node.font_weight(&self)
{
	PropertyValue* v = self.get_property(PropertyId.FONT_WEIGHT);
	if (!v || v.kind != F32) return NOT_SET~;
	return v.num_f32;
}
<* Rust: `Node::set_font_weight`. *>
fn void Node.set_font_weight(&self, float value) => self.set_property(PropertyId.FONT_WEIGHT, { .kind = F32, .num_f32 = value });
<* Rust: `Node::clear_font_weight`. *>
fn void Node.clear_font_weight(&self) => self.clear_property(PropertyId.FONT_WEIGHT);

<*
 The total number of rows in a table, grid, or tree grid. ARIA equivalent:
 `aria-rowcount`.

 `aria-rowcount`: https://www.w3.org/TR/wai-aria-1.2/#aria-rowcount

 Rust: `Node::row_count`.
 @return? NOT_SET
*>
fn usz? Node.row_count(&self)
{
	PropertyValue* v = self.get_property(PropertyId.ROW_COUNT);
	if (!v || v.kind != USIZE) return NOT_SET~;
	return v.usize;
}
<* Rust: `Node::set_row_count`. *>
fn void Node.set_row_count(&self, usz value) => self.set_property(PropertyId.ROW_COUNT, { .kind = USIZE, .usize = value });
<* Rust: `Node::clear_row_count`. *>
fn void Node.clear_row_count(&self) => self.clear_property(PropertyId.ROW_COUNT);

<*
 The total number of columns in a table, grid, or tree grid. ARIA
 equivalent: `aria-colcount`.

 `aria-colcount`: https://www.w3.org/TR/wai-aria-1.2/#aria-colcount

 Rust: `Node::column_count`.
 @return? NOT_SET
*>
fn usz? Node.column_count(&self)
{
	PropertyValue* v = self.get_property(PropertyId.COLUMN_COUNT);
	if (!v || v.kind != USIZE) return NOT_SET~;
	return v.usize;
}
<* Rust: `Node::set_column_count`. *>
fn void Node.set_column_count(&self, usz value) => self.set_property(PropertyId.COLUMN_COUNT, { .kind = USIZE, .usize = value });
<* Rust: `Node::clear_column_count`. *>
fn void Node.clear_column_count(&self) => self.clear_property(PropertyId.COLUMN_COUNT);

<*
 The row index of this node within a table, grid, or tree grid. ARIA
 equivalent: `aria-rowindex`.

 **Difference with ARIA:** `aria-rowindex` is one-based, while this
 property is zero-based.

 `aria-rowindex`: https://www.w3.org/TR/wai-aria-1.2/#aria-rowindex

 Rust: `Node::row_index`.
 @return? NOT_SET
*>
fn usz? Node.row_index(&self)
{
	PropertyValue* v = self.get_property(PropertyId.ROW_INDEX);
	if (!v || v.kind != USIZE) return NOT_SET~;
	return v.usize;
}
<* Rust: `Node::set_row_index`. *>
fn void Node.set_row_index(&self, usz value) => self.set_property(PropertyId.ROW_INDEX, { .kind = USIZE, .usize = value });
<* Rust: `Node::clear_row_index`. *>
fn void Node.clear_row_index(&self) => self.clear_property(PropertyId.ROW_INDEX);

<*
 The column index of this node within a table, grid, or tree grid. ARIA
 equivalent: `aria-colindex`.

 **Difference with ARIA:** `aria-colindex` is one-based, while this
 property is zero-based.

 `aria-colindex`: https://www.w3.org/TR/wai-aria-1.2/#aria-colindex

 Rust: `Node::column_index`.
 @return? NOT_SET
*>
fn usz? Node.column_index(&self)
{
	PropertyValue* v = self.get_property(PropertyId.COLUMN_INDEX);
	if (!v || v.kind != USIZE) return NOT_SET~;
	return v.usize;
}
<* Rust: `Node::set_column_index`. *>
fn void Node.set_column_index(&self, usz value) => self.set_property(PropertyId.COLUMN_INDEX, { .kind = USIZE, .usize = value });
<* Rust: `Node::clear_column_index`. *>
fn void Node.clear_column_index(&self) => self.clear_property(PropertyId.COLUMN_INDEX);

<*
 The number of rows spanned by a cell or grid cell. ARIA equivalent:
 `aria-rowspan`.

 `aria-rowspan`: https://www.w3.org/TR/wai-aria-1.2/#aria-rowspan

 Rust: `Node::row_span`.
 @return? NOT_SET
*>
fn usz? Node.row_span(&self)
{
	PropertyValue* v = self.get_property(PropertyId.ROW_SPAN);
	if (!v || v.kind != USIZE) return NOT_SET~;
	return v.usize;
}
<* Rust: `Node::set_row_span`. *>
fn void Node.set_row_span(&self, usz value) => self.set_property(PropertyId.ROW_SPAN, { .kind = USIZE, .usize = value });
<* Rust: `Node::clear_row_span`. *>
fn void Node.clear_row_span(&self) => self.clear_property(PropertyId.ROW_SPAN);

<*
 The number of columns spanned by a cell or grid cell. ARIA equivalent:
 `aria-colspan`.

 `aria-colspan`: https://www.w3.org/TR/wai-aria-1.2/#aria-colspan

 Rust: `Node::column_span`.
 @return? NOT_SET
*>
fn usz? Node.column_span(&self)
{
	PropertyValue* v = self.get_property(PropertyId.COLUMN_SPAN);
	if (!v || v.kind != USIZE) return NOT_SET~;
	return v.usize;
}
<* Rust: `Node::set_column_span`. *>
fn void Node.set_column_span(&self, usz value) => self.set_property(PropertyId.COLUMN_SPAN, { .kind = USIZE, .usize = value });
<* Rust: `Node::clear_column_span`. *>
fn void Node.clear_column_span(&self) => self.clear_property(PropertyId.COLUMN_SPAN);

<*
 The hierarchical level of this node within a structure. ARIA equivalent:
 `aria-level`.

 **Difference with ARIA:** `aria-level` is one-based, while this property
 is zero-based.

 `aria-level`: https://www.w3.org/TR/wai-aria-1.2/#aria-level

 Rust: `Node::level`.
 @return? NOT_SET
*>
fn usz? Node.level(&self)
{
	PropertyValue* v = self.get_property(PropertyId.LEVEL);
	if (!v || v.kind != USIZE) return NOT_SET~;
	return v.usize;
}
<* Rust: `Node::set_level`. *>
fn void Node.set_level(&self, usz value) => self.set_property(PropertyId.LEVEL, { .kind = USIZE, .usize = value });
<* Rust: `Node::clear_level`. *>
fn void Node.clear_level(&self) => self.clear_property(PropertyId.LEVEL);

<*
 For containers like `Role::ListBox`, specifies the total number of items.
 ARIA equivalent: `aria-setsize`.

 **Difference with ARIA:** `aria-setsize` is set on each item, while this
 property is set on the container.

 `aria-setsize`: https://www.w3.org/TR/wai-aria-1.2/#aria-setsize

 Rust: `Node::size_of_set`.
 @return? NOT_SET
*>
fn usz? Node.size_of_set(&self)
{
	PropertyValue* v = self.get_property(PropertyId.SIZE_OF_SET);
	if (!v || v.kind != USIZE) return NOT_SET~;
	return v.usize;
}
<* Rust: `Node::set_size_of_set`. *>
fn void Node.set_size_of_set(&self, usz value) => self.set_property(PropertyId.SIZE_OF_SET, { .kind = USIZE, .usize = value });
<* Rust: `Node::clear_size_of_set`. *>
fn void Node.clear_size_of_set(&self) => self.clear_property(PropertyId.SIZE_OF_SET);

<*
 For items like `Role::ListBoxOption`, specifies their index in the item list.
 This must be less than the value of `size_of_set` as set on the container.
 ARIA equivalent: `aria-posinset`.

 **Difference with ARIA:** `aria-posinset` is one-based, while this
 property is zero-based.

 `size_of_set`: Node::size_of_set
 `aria-posinset`: https://www.w3.org/TR/wai-aria-1.2/#aria-posinset

 Rust: `Node::position_in_set`.
 @return? NOT_SET
*>
fn usz? Node.position_in_set(&self)
{
	PropertyValue* v = self.get_property(PropertyId.POSITION_IN_SET);
	if (!v || v.kind != USIZE) return NOT_SET~;
	return v.usize;
}
<* Rust: `Node::set_position_in_set`. *>
fn void Node.set_position_in_set(&self, usz value) => self.set_property(PropertyId.POSITION_IN_SET, { .kind = USIZE, .usize = value });
<* Rust: `Node::clear_position_in_set`. *>
fn void Node.clear_position_in_set(&self) => self.clear_property(PropertyId.POSITION_IN_SET);

<*
 For `Role::ColorWell`, specifies the selected color.

 Rust: `Node::color_value`.
 @return? NOT_SET
*>
fn Color? Node.color_value(&self)
{
	PropertyValue* v = self.get_property(PropertyId.COLOR_VALUE);
	if (!v || v.kind != COLOR) return NOT_SET~;
	return v.color;
}
<* Rust: `Node::set_color_value`. *>
fn void Node.set_color_value(&self, Color value) => self.set_property(PropertyId.COLOR_VALUE, { .kind = COLOR, .color = value });
<* Rust: `Node::clear_color_value`. *>
fn void Node.clear_color_value(&self) => self.clear_property(PropertyId.COLOR_VALUE);

<*
 Background color.

 Rust: `Node::background_color`.
 @return? NOT_SET
*>
fn Color? Node.background_color(&self)
{
	PropertyValue* v = self.get_property(PropertyId.BACKGROUND_COLOR);
	if (!v || v.kind != COLOR) return NOT_SET~;
	return v.color;
}
<* Rust: `Node::set_background_color`. *>
fn void Node.set_background_color(&self, Color value) => self.set_property(PropertyId.BACKGROUND_COLOR, { .kind = COLOR, .color = value });
<* Rust: `Node::clear_background_color`. *>
fn void Node.clear_background_color(&self) => self.clear_property(PropertyId.BACKGROUND_COLOR);

<*
 Foreground color.

 Rust: `Node::foreground_color`.
 @return? NOT_SET
*>
fn Color? Node.foreground_color(&self)
{
	PropertyValue* v = self.get_property(PropertyId.FOREGROUND_COLOR);
	if (!v || v.kind != COLOR) return NOT_SET~;
	return v.color;
}
<* Rust: `Node::set_foreground_color`. *>
fn void Node.set_foreground_color(&self, Color value) => self.set_property(PropertyId.FOREGROUND_COLOR, { .kind = COLOR, .color = value });
<* Rust: `Node::clear_foreground_color`. *>
fn void Node.clear_foreground_color(&self) => self.clear_property(PropertyId.FOREGROUND_COLOR);

<*
 The style and color of the overline applied to this node's text.

 Rust: `Node::overline`.
 @return? NOT_SET
*>
fn TextDecoration? Node.overline(&self)
{
	PropertyValue* v = self.get_property(PropertyId.OVERLINE);
	if (!v || v.kind != TEXT_DECORATION) return NOT_SET~;
	return v.text_decoration;
}
<* Rust: `Node::set_overline`. *>
fn void Node.set_overline(&self, TextDecoration value) => self.set_property(PropertyId.OVERLINE, { .kind = TEXT_DECORATION, .text_decoration = value });
<* Rust: `Node::clear_overline`. *>
fn void Node.clear_overline(&self) => self.clear_property(PropertyId.OVERLINE);

<*
 The style and color of the strikethrough applied to this node's text.

 Rust: `Node::strikethrough`.
 @return? NOT_SET
*>
fn TextDecoration? Node.strikethrough(&self)
{
	PropertyValue* v = self.get_property(PropertyId.STRIKETHROUGH);
	if (!v || v.kind != TEXT_DECORATION) return NOT_SET~;
	return v.text_decoration;
}
<* Rust: `Node::set_strikethrough`. *>
fn void Node.set_strikethrough(&self, TextDecoration value) => self.set_property(PropertyId.STRIKETHROUGH, { .kind = TEXT_DECORATION, .text_decoration = value });
<* Rust: `Node::clear_strikethrough`. *>
fn void Node.clear_strikethrough(&self) => self.clear_property(PropertyId.STRIKETHROUGH);

<*
 The style and color of the underline applied to this node's text.

 Rust: `Node::underline`.
 @return? NOT_SET
*>
fn TextDecoration? Node.underline(&self)
{
	PropertyValue* v = self.get_property(PropertyId.UNDERLINE);
	if (!v || v.kind != TEXT_DECORATION) return NOT_SET~;
	return v.text_decoration;
}
<* Rust: `Node::set_underline`. *>
fn void Node.set_underline(&self, TextDecoration value) => self.set_property(PropertyId.UNDERLINE, { .kind = TEXT_DECORATION, .text_decoration = value });
<* Rust: `Node::clear_underline`. *>
fn void Node.clear_underline(&self) => self.clear_property(PropertyId.UNDERLINE);

<*
 For text runs, the length (non-inclusive) of each character
 in UTF-8 code units (bytes). The sum of these lengths must equal
 the length of `value`, also in bytes.

 A character is defined as the smallest unit of text that
 can be selected. This isn't necessarily a single Unicode
 scalar value (code point). This is why AccessKit can't compute
 the lengths of the characters from the text itself; this information
 must be provided by the text editing implementation.

 If this node is the last text run in a line that ends with a hard
 line break, that line break should be included at the end of this
 node's value as either a CRLF or LF; in both cases, the line break
 should be counted as a single character for the sake of this slice.
 When the caret is at the end of such a line, the focus of the text
 selection should be on the line break, not after it.

 `value`: Node::value

 Rust: `Node::character_lengths`.
*>
fn char[] Node.character_lengths(&self) => self.get_length_vec_property(PropertyId.CHARACTER_LENGTHS);
<* Rust: `Node::set_character_lengths` (copies `value`). *>
fn void Node.set_character_lengths(&self, char[] value) => self.set_length_vec_property(PropertyId.CHARACTER_LENGTHS, value);
<* Rust: `Node::clear_character_lengths`. *>
fn void Node.clear_character_lengths(&self) => self.clear_property(PropertyId.CHARACTER_LENGTHS);

<*
 For text runs, the start index of each word in characters, as defined
 in `character_lengths`. This list must be sorted.

 If this text run doesn't contain the start of any words, but only
 the middle or end of a word, this list must be empty.

 If this text run is the first in the document or the first in a paragraph
 (that is, the previous run ends with a newline character), then the first
 character of the run is implicitly the start of a word. In this case,
 beginning this list with `0` is permitted but not necessary.

 The end of each word is the beginning of the next word; there are no
 characters that are not considered part of a word. Trailing whitespace
 is typically considered part of the word that precedes it, while
 a line's leading whitespace is considered its own word. Whether
 punctuation is considered a separate word or part of the preceding
 word depends on the particular text editing implementation.
 Some editors may have their own definition of a word; for example,
 in an IDE, words may correspond to programming language tokens.

 Not all assistive technologies require information about word
 boundaries, and not all platform accessibility APIs even expose
 this information, but for assistive technologies that do use
 this information, users will get unpredictable results if the word
 boundaries exposed by the accessibility tree don't match
 the editor's behavior. This is why AccessKit does not determine
 word boundaries itself.

 `character_lengths`: Node::character_lengths

 Rust: `Node::word_starts`.
*>
fn char[] Node.word_starts(&self) => self.get_length_vec_property(PropertyId.WORD_STARTS);
<* Rust: `Node::set_word_starts` (copies `value`). *>
fn void Node.set_word_starts(&self, char[] value) => self.set_length_vec_property(PropertyId.WORD_STARTS, value);
<* Rust: `Node::clear_word_starts`. *>
fn void Node.clear_word_starts(&self) => self.clear_property(PropertyId.WORD_STARTS);

<*
 For text runs, this is the position of each character within
 the node's bounding box, in the direction given by
 `text_direction`, in the coordinate space of this node.

 When present, the length of this slice should be the same as the length
 of `character_lengths`, including for lines that end
 with a hard line break. The position of such a line break should
 be the position where an end-of-paragraph marker would be rendered.

 This property is optional. Without it, AccessKit can't support some
 use cases, such as screen magnifiers that track the caret position
 or screen readers that display a highlight cursor. However,
 most text functionality still works without this information.

 `text_direction`: Node::text_direction
 `character_lengths`: Node::character_lengths

 Rust: `Node::character_positions`.
 @return? NOT_SET
*>
fn float[]? Node.character_positions(&self) => self.get_coord_vec_property(PropertyId.CHARACTER_POSITIONS);
<* Rust: `Node::set_character_positions` (copies `value`). *>
fn void Node.set_character_positions(&self, float[] value) => self.set_coord_vec_property(PropertyId.CHARACTER_POSITIONS, value);
<* Rust: `Node::clear_character_positions`. *>
fn void Node.clear_character_positions(&self) => self.clear_property(PropertyId.CHARACTER_POSITIONS);

<*
 For text runs, this is the advance width of each character,
 in the direction given by `text_direction`, in the coordinate
 space of this node.

 When present, the length of this slice should be the same as the length
 of `character_lengths`, including for lines that end
 with a hard line break. The width of such a line break should
 be non-zero if selecting the line break by itself results in
 a visible highlight (as in Microsoft Word), or zero if not
 (as in Windows Notepad).

 This property is optional. Without it, AccessKit can't support some
 use cases, such as screen magnifiers that track the caret position
 or screen readers that display a highlight cursor. However,
 most text functionality still works without this information.

 `text_direction`: Node::text_direction
 `character_lengths`: Node::character_lengths

 Rust: `Node::character_widths`.
 @return? NOT_SET
*>
fn float[]? Node.character_widths(&self) => self.get_coord_vec_property(PropertyId.CHARACTER_WIDTHS);
<* Rust: `Node::set_character_widths` (copies `value`). *>
fn void Node.set_character_widths(&self, float[] value) => self.set_coord_vec_property(PropertyId.CHARACTER_WIDTHS, value);
<* Rust: `Node::clear_character_widths`. *>
fn void Node.clear_character_widths(&self) => self.clear_property(PropertyId.CHARACTER_WIDTHS);

<*
 Whether this node is expanded, collapsed, or neither. ARIA equivalent:
 `aria-expanded`.

 Setting this to `false` means the node is collapsed; omitting it means this state
 isn't applicable.

 `aria-expanded`: https://www.w3.org/TR/wai-aria-1.2/#aria-expanded

 Rust: `Node::is_expanded`.
 @return? NOT_SET
*>
fn bool? Node.is_expanded(&self)
{
	PropertyValue* v = self.get_property(PropertyId.EXPANDED);
	if (!v || v.kind != BOOL) return NOT_SET~;
	return v.boolean;
}
<* Rust: `Node::set_expanded`. *>
fn void Node.set_expanded(&self, bool value) => self.set_property(PropertyId.EXPANDED, { .kind = BOOL, .boolean = value });
<* Rust: `Node::clear_expanded`. *>
fn void Node.clear_expanded(&self) => self.clear_property(PropertyId.EXPANDED);

<*
 Indicates whether this node is selected or unselected. ARIA equivalent:
 `aria-selected`.

 The absence of this flag (as opposed to a `false` setting)
 means that the concept of "selected" doesn't apply.
 When deciding whether to set the flag to false or omit it,
 consider whether it would be appropriate for a screen reader
 to announce "not selected". The ambiguity of this flag
 in platform accessibility APIs has made extraneous
 "not selected" announcements a common annoyance.

 `aria-selected`: https://www.w3.org/TR/wai-aria-1.2/#aria-selected

 Rust: `Node::is_selected`.
 @return? NOT_SET
*>
fn bool? Node.is_selected(&self)
{
	PropertyValue* v = self.get_property(PropertyId.SELECTED);
	if (!v || v.kind != BOOL) return NOT_SET~;
	return v.boolean;
}
<* Rust: `Node::set_selected`. *>
fn void Node.set_selected(&self, bool value) => self.set_property(PropertyId.SELECTED, { .kind = BOOL, .boolean = value });
<* Rust: `Node::clear_selected`. *>
fn void Node.clear_selected(&self) => self.clear_property(PropertyId.SELECTED);

<*
 Whether this node's input is invalid, and whether the error is related
 to spelling or grammar. ARIA equivalent: `aria-invalid`.

 `aria-invalid`: https://www.w3.org/TR/wai-aria-1.2/#aria-invalid

 Rust: `Node::invalid`.
 @return? NOT_SET
*>
fn Invalid? Node.invalid(&self)
{
	PropertyValue* v = self.get_property(PropertyId.INVALID);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return Invalid::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_invalid`. *>
fn void Node.set_invalid(&self, Invalid value) => self.set_property(PropertyId.INVALID, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_invalid`. *>
fn void Node.clear_invalid(&self) => self.clear_property(PropertyId.INVALID);

<*
 The checked or pressed state of a toggle control. ARIA equivalents:
 `aria-checked` and `aria-pressed`.

 **Difference with ARIA:** ARIA uses separate states for checked and
 pressed controls, while this property is interpreted based on the
 node's role.

 `aria-checked`: https://www.w3.org/TR/wai-aria-1.2/#aria-checked
 `aria-pressed`: https://www.w3.org/TR/wai-aria-1.2/#aria-pressed

 Rust: `Node::toggled`.
 @return? NOT_SET
*>
fn Toggled? Node.toggled(&self)
{
	PropertyValue* v = self.get_property(PropertyId.TOGGLED);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return Toggled::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_toggled`. *>
fn void Node.set_toggled(&self, Toggled value) => self.set_property(PropertyId.TOGGLED, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_toggled`. *>
fn void Node.clear_toggled(&self) => self.clear_property(PropertyId.TOGGLED);

<*
 The priority with which updates to this live region should be announced.
 ARIA equivalent: `aria-live`.

 `aria-live`: https://www.w3.org/TR/wai-aria-1.2/#aria-live

 Rust: `Node::live`.
 @return? NOT_SET
*>
fn Live? Node.live(&self)
{
	PropertyValue* v = self.get_property(PropertyId.LIVE);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return Live::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_live`. *>
fn void Node.set_live(&self, Live value) => self.set_property(PropertyId.LIVE, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_live`. *>
fn void Node.clear_live(&self) => self.clear_property(PropertyId.LIVE);

<*
 The direction in which this node's text is laid out.

 Rust: `Node::text_direction`.
 @return? NOT_SET
*>
fn TextDirection? Node.text_direction(&self)
{
	PropertyValue* v = self.get_property(PropertyId.TEXT_DIRECTION);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return TextDirection::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_text_direction`. *>
fn void Node.set_text_direction(&self, TextDirection value) => self.set_property(PropertyId.TEXT_DIRECTION, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_text_direction`. *>
fn void Node.clear_text_direction(&self) => self.clear_property(PropertyId.TEXT_DIRECTION);

<*
 Whether this node is oriented horizontally or vertically. ARIA
 equivalent: `aria-orientation`.

 `aria-orientation`: https://www.w3.org/TR/wai-aria-1.2/#aria-orientation

 Rust: `Node::orientation`.
 @return? NOT_SET
*>
fn Orientation? Node.orientation(&self)
{
	PropertyValue* v = self.get_property(PropertyId.ORIENTATION);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return Orientation::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_orientation`. *>
fn void Node.set_orientation(&self, Orientation value) => self.set_property(PropertyId.ORIENTATION, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_orientation`. *>
fn void Node.clear_orientation(&self) => self.clear_property(PropertyId.ORIENTATION);

<*
 The direction in which items are sorted by this row or column header.
 ARIA equivalent: `aria-sort`.

 `aria-sort`: https://www.w3.org/TR/wai-aria-1.2/#aria-sort

 Rust: `Node::sort_direction`.
 @return? NOT_SET
*>
fn SortDirection? Node.sort_direction(&self)
{
	PropertyValue* v = self.get_property(PropertyId.SORT_DIRECTION);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return SortDirection::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_sort_direction`. *>
fn void Node.set_sort_direction(&self, SortDirection value) => self.set_property(PropertyId.SORT_DIRECTION, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_sort_direction`. *>
fn void Node.clear_sort_direction(&self) => self.clear_property(PropertyId.SORT_DIRECTION);

<*
 Whether and how this node represents the current item within a set. ARIA
 equivalent: `aria-current`.

 `aria-current`: https://www.w3.org/TR/wai-aria-1.2/#aria-current

 Rust: `Node::aria_current`.
 @return? NOT_SET
*>
fn AriaCurrent? Node.aria_current(&self)
{
	PropertyValue* v = self.get_property(PropertyId.ARIA_CURRENT);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return AriaCurrent::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_aria_current`. *>
fn void Node.set_aria_current(&self, AriaCurrent value) => self.set_property(PropertyId.ARIA_CURRENT, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_aria_current`. *>
fn void Node.clear_aria_current(&self) => self.clear_property(PropertyId.ARIA_CURRENT);

<*
 How predictions are presented while the user enters text. ARIA
 equivalent: `aria-autocomplete`.

 `aria-autocomplete`: https://www.w3.org/TR/wai-aria-1.2/#aria-autocomplete

 Rust: `Node::auto_complete`.
 @return? NOT_SET
*>
fn AutoComplete? Node.auto_complete(&self)
{
	PropertyValue* v = self.get_property(PropertyId.AUTO_COMPLETE);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return AutoComplete::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_auto_complete`. *>
fn void Node.set_auto_complete(&self, AutoComplete value) => self.set_property(PropertyId.AUTO_COMPLETE, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_auto_complete`. *>
fn void Node.clear_auto_complete(&self) => self.clear_property(PropertyId.AUTO_COMPLETE);

<*
 The type of interactive popup that can be triggered by this node. ARIA
 equivalent: `aria-haspopup`.

 `aria-haspopup`: https://www.w3.org/TR/wai-aria-1.2/#aria-haspopup

 Rust: `Node::has_popup`.
 @return? NOT_SET
*>
fn HasPopup? Node.has_popup(&self)
{
	PropertyValue* v = self.get_property(PropertyId.HAS_POPUP);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return HasPopup::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_has_popup`. *>
fn void Node.set_has_popup(&self, HasPopup value) => self.set_property(PropertyId.HAS_POPUP, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_has_popup`. *>
fn void Node.clear_has_popup(&self) => self.clear_property(PropertyId.HAS_POPUP);

<*
 The list marker style. Only available on list items.

 Rust: `Node::list_style`.
 @return? NOT_SET
*>
fn ListStyle? Node.list_style(&self)
{
	PropertyValue* v = self.get_property(PropertyId.LIST_STYLE);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return ListStyle::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_list_style`. *>
fn void Node.set_list_style(&self, ListStyle value) => self.set_property(PropertyId.LIST_STYLE, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_list_style`. *>
fn void Node.clear_list_style(&self) => self.clear_property(PropertyId.LIST_STYLE);

<*
 How this node's text is aligned horizontally.

 Rust: `Node::text_align`.
 @return? NOT_SET
*>
fn TextAlign? Node.text_align(&self)
{
	PropertyValue* v = self.get_property(PropertyId.TEXT_ALIGN);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return TextAlign::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_text_align`. *>
fn void Node.set_text_align(&self, TextAlign value) => self.set_property(PropertyId.TEXT_ALIGN, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_text_align`. *>
fn void Node.clear_text_align(&self) => self.clear_property(PropertyId.TEXT_ALIGN);

<*
 Whether this node's text is rendered as subscript or superscript.

 Rust: `Node::vertical_offset`.
 @return? NOT_SET
*>
fn VerticalOffset? Node.vertical_offset(&self)
{
	PropertyValue* v = self.get_property(PropertyId.VERTICAL_OFFSET);
	if (!v || v.kind != UNIQUE_ENUM) return NOT_SET~;
	return VerticalOffset::from_ordinal(v.enum_value);
}
<* Rust: `Node::set_vertical_offset`. *>
fn void Node.set_vertical_offset(&self, VerticalOffset value) => self.set_property(PropertyId.VERTICAL_OFFSET, { .kind = UNIQUE_ENUM, .enum_value = (char)value.ordinal });
<* Rust: `Node::clear_vertical_offset`. *>
fn void Node.clear_vertical_offset(&self) => self.clear_property(PropertyId.VERTICAL_OFFSET);

<*
 An affine transform to apply to any coordinates within this node
 and its descendants, including the `bounds` property of this node.
 The combined transforms of this node and its ancestors define
 the coordinate space of this node. /// This should be `None` if
 it would be set to the identity transform, which should be the case
 for most nodes.

 AccessKit expects the final transformed coordinates to be relative
 to the origin of the tree's container (e.g. window), in physical
 pixels, with the y coordinate being top-down.

 `bounds`: Node::bounds

 Rust: `Node::transform`.
 @return? NOT_SET
*>
fn Affine? Node.transform(&self)
{
	PropertyValue* v = self.get_property(PropertyId.TRANSFORM);
	if (!v || v.kind != AFFINE) return NOT_SET~;
	return *v.affine;
}
<* Rust: `Node::set_transform`. *>
fn void Node.set_transform(&self, Affine value) => self.set_affine_property(PropertyId.TRANSFORM, value);
<* Rust: `Node::clear_transform`. *>
fn void Node.clear_transform(&self) => self.clear_property(PropertyId.TRANSFORM);

<*
 The bounding box of this node, in the node's coordinate space.
 This property does not affect the coordinate space of either this node
 or its descendants; only the `transform` property affects that.
 This, along with the recommendation that most nodes should have
 a `transform` of `None`, implies that the `bounds` property
 of most nodes should be in the coordinate space of the nearest ancestor
 with a non-`None` `transform`, or if there is no such ancestor,
 the tree's container (e.g. window).

 `transform`: Node::transform

 Rust: `Node::bounds`.
 @return? NOT_SET
*>
fn Rect? Node.bounds(&self)
{
	PropertyValue* v = self.get_property(PropertyId.BOUNDS);
	if (!v || v.kind != RECT) return NOT_SET~;
	return v.rect;
}
<* Rust: `Node::set_bounds`. *>
fn void Node.set_bounds(&self, Rect value) => self.set_property(PropertyId.BOUNDS, { .kind = RECT, .rect = value });
<* Rust: `Node::clear_bounds`. *>
fn void Node.clear_bounds(&self) => self.clear_property(PropertyId.BOUNDS);

<*
 The current text selection or caret position within this node's text.

 Rust: `Node::text_selection`.
 @return? NOT_SET
*>
fn TextSelection? Node.text_selection(&self)
{
	PropertyValue* v = self.get_property(PropertyId.TEXT_SELECTION);
	if (!v || v.kind != TEXT_SELECTION) return NOT_SET~;
	return *v.text_selection;
}
<* Rust: `Node::set_text_selection`. *>
fn void Node.set_text_selection(&self, TextSelection value) => self.set_text_selection_property(PropertyId.TEXT_SELECTION, value);
<* Rust: `Node::clear_text_selection`. *>
fn void Node.clear_text_selection(&self) => self.clear_property(PropertyId.TEXT_SELECTION);

<*
 The application-defined actions supported by this node.

 Rust: `Node::custom_actions`.
*>
fn CustomAction[] Node.custom_actions(&self) => self.get_custom_action_vec(PropertyId.CUSTOM_ACTIONS);
<* Rust: `Node::set_custom_actions` (copies `value`). *>
fn void Node.set_custom_actions(&self, CustomAction[] value) => self.set_custom_action_vec(PropertyId.CUSTOM_ACTIONS, value);
<* Rust: `Node::push_custom_action` (copies `item`). *>
fn void Node.push_custom_action(&self, CustomAction item) => self.push_to_custom_action_vec(PropertyId.CUSTOM_ACTIONS, item);
<* Rust: `Node::clear_custom_actions`. *>
fn void Node.clear_custom_actions(&self) => self.clear_property(PropertyId.CUSTOM_ACTIONS);

<*
 The tree that this node grafts. When set, this node acts as a graft
 point, and its child is the root of the specified subtree.

 A graft node must be created before its subtree is pushed.

 Removing a graft node or clearing this property removes its subtree,
 unless a new graft node is provided in the same update.

 Rust: `Node::tree_id`.
 @return? NOT_SET
*>
fn TreeId? Node.tree_id(&self)
{
	PropertyValue* v = self.get_property(PropertyId.TREE_ID);
	if (!v || v.kind != TREE_ID) return NOT_SET~;
	return v.tree_id;
}
<* Rust: `Node::set_tree_id`. *>
fn void Node.set_tree_id(&self, TreeId value) => self.set_property(PropertyId.TREE_ID, { .kind = TREE_ID, .tree_id = value });
<* Rust: `Node::clear_tree_id`. *>
fn void Node.clear_tree_id(&self) => self.clear_property(PropertyId.TREE_ID);

<* The properties in the order Rust's `Debug for Node` lists them (custom actions are last). *>
const PropertyId[*] DEBUG_ORDER @private = {
	CHILDREN,
	CONTROLS,
	DETAILS,
	DESCRIBED_BY,
	FLOW_TO,
	LABELLED_BY,
	OWNS,
	RADIO_GROUP,
	ACTIVE_DESCENDANT,
	ERROR_MESSAGE,
	IN_PAGE_LINK_TARGET,
	MEMBER_OF,
	NEXT_ON_LINE,
	PREVIOUS_ON_LINE,
	POPUP_FOR,
	LABEL,
	DESCRIPTION,
	VALUE,
	ACCESS_KEY,
	AUTHOR_ID,
	CLASS_NAME,
	FONT_FAMILY,
	HTML_ID,
	HTML_TAG,
	INNER_HTML,
	KEYBOARD_SHORTCUT,
	LANGUAGE,
	PLACEHOLDER,
	ROLE_DESCRIPTION,
	STATE_DESCRIPTION,
	TOOLTIP,
	URL,
	ROW_INDEX_TEXT,
	COLUMN_INDEX_TEXT,
	BRAILLE_LABEL,
	BRAILLE_ROLE_DESCRIPTION,
	SCROLL_X,
	SCROLL_XMIN,
	SCROLL_XMAX,
	SCROLL_Y,
	SCROLL_YMIN,
	SCROLL_YMAX,
	NUMERIC_VALUE,
	MIN_NUMERIC_VALUE,
	MAX_NUMERIC_VALUE,
	NUMERIC_VALUE_STEP,
	NUMERIC_VALUE_JUMP,
	FONT_SIZE,
	FONT_WEIGHT,
	ROW_COUNT,
	COLUMN_COUNT,
	ROW_INDEX,
	COLUMN_INDEX,
	ROW_SPAN,
	COLUMN_SPAN,
	LEVEL,
	SIZE_OF_SET,
	POSITION_IN_SET,
	COLOR_VALUE,
	BACKGROUND_COLOR,
	FOREGROUND_COLOR,
	OVERLINE,
	STRIKETHROUGH,
	UNDERLINE,
	CHARACTER_LENGTHS,
	WORD_STARTS,
	CHARACTER_POSITIONS,
	CHARACTER_WIDTHS,
	EXPANDED,
	SELECTED,
	INVALID,
	TOGGLED,
	LIVE,
	TEXT_DIRECTION,
	ORIENTATION,
	SORT_DIRECTION,
	ARIA_CURRENT,
	AUTO_COMPLETE,
	HAS_POPUP,
	LIST_STYLE,
	TEXT_ALIGN,
	VERTICAL_OFFSET,
	TRANSFORM,
	BOUNDS,
	TEXT_SELECTION,
	TREE_ID,
};

<* The Rust getter names of the properties, by `PropertyId` ordinal (the `Debug` field names). *>
const String[*] PROPERTY_GETTER_NAMES @private = {
	"children",
	"controls",
	"details",
	"described_by",
	"flow_to",
	"labelled_by",
	"owns",
	"radio_group",
	"active_descendant",
	"error_message",
	"in_page_link_target",
	"member_of",
	"next_on_line",
	"previous_on_line",
	"popup_for",
	"label",
	"description",
	"value",
	"access_key",
	"author_id",
	"class_name",
	"font_family",
	"html_id",
	"html_tag",
	"inner_html",
	"keyboard_shortcut",
	"language",
	"placeholder",
	"role_description",
	"state_description",
	"tooltip",
	"url",
	"row_index_text",
	"column_index_text",
	"braille_label",
	"braille_role_description",
	"scroll_x",
	"scroll_x_min",
	"scroll_x_max",
	"scroll_y",
	"scroll_y_min",
	"scroll_y_max",
	"numeric_value",
	"min_numeric_value",
	"max_numeric_value",
	"numeric_value_step",
	"numeric_value_jump",
	"font_size",
	"font_weight",
	"row_count",
	"column_count",
	"row_index",
	"column_index",
	"row_span",
	"column_span",
	"level",
	"size_of_set",
	"position_in_set",
	"color_value",
	"background_color",
	"foreground_color",
	"overline",
	"strikethrough",
	"underline",
	"character_lengths",
	"word_starts",
	"character_positions",
	"character_widths",
	"is_expanded",
	"is_selected",
	"invalid",
	"toggled",
	"live",
	"text_direction",
	"orientation",
	"sort_direction",
	"aria_current",
	"auto_complete",
	"has_popup",
	"list_style",
	"text_align",
	"vertical_offset",
	"transform",
	"bounds",
	"text_selection",
	"custom_actions",
	"tree_id",
};

<* The Rust getter names of the flags, by `Flag` ordinal (the `Debug` field names). *>
const String[*] FLAG_GETTER_NAMES @private = {
	"is_hidden",
	"is_multiselectable",
	"is_required",
	"is_visited",
	"is_busy",
	"is_live_atomic",
	"is_modal",
	"is_touch_transparent",
	"is_read_only",
	"is_disabled",
	"is_italic",
	"clips_children",
	"is_line_breaking_object",
	"is_page_breaking_object",
	"is_spelling_error",
	"is_grammar_error",
	"is_search_match",
	"is_suggestion",
};
<* The serde (camelCase) names of the flags, by `Flag` ordinal. *>
const String[*] FLAG_SERDE_NAMES @private = {
	"hidden",
	"multiselectable",
	"required",
	"visited",
	"busy",
	"liveAtomic",
	"modal",
	"touchTransparent",
	"readOnly",
	"disabled",
	"italic",
	"clipsChildren",
	"isLineBreakingObject",
	"isPageBreakingObject",
	"isSpellingError",
	"isGrammarError",
	"isSearchMatch",
	"isSuggestion",
};
