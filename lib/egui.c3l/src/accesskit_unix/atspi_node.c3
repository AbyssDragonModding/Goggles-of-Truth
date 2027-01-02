<*
 accesskit_atspi_common: node.rs without the text interface (which is in atspi_text.c3): `NodeWrapper` (how one
 AccessKit node looks to AT-SPI: role, states, interfaces, change notifications), `PlatformNode` (an accessible
 object as the D-Bus interfaces see it), `PlatformRoot` (the application object) and `CacheNode`.

 C3: `PlatformNode` / `PlatformRoot` hold the `AppContext` and the adapter id instead of Rust's `Weak` pointers: a
 node of an adapter that is gone resolves to DEFUNCT. Strings and slices they return are allocated with the
 allocator the caller passes.
*>
module accesskit_atspi_common @feat(LINUX);
import accesskit, accesskit_consumer, std::collections::list, std::io, std::math;


<* The node filter of AT-SPI (Rust: `filters::filter`, `accesskit_consumer::common_filter`). *>
fn FilterResult filter(NodeRef* node, void* user = null) => accesskit_consumer::common_filter(node, user);

<* A `name: value` pair of an attribute map (Rust: an entry of `HashMap<&'static str, String>`). *>
struct Attribute
{
	String name;    // static
	String value;   // allocated with the allocator the attributes were asked with
}

<* The value of the attribute named `name` in `attributes` (case-insensitive). @return? NOT_FOUND *>
fn String? find_attribute(Attribute[] attributes, String name)
{
	foreach (a : attributes)
	{
		if (a.name.len != name.len) continue;
		bool same = true;
		foreach (i, c : a.name)
		{
			char d = name[i];
			if (c.to_lower() != d.to_lower())
			{
				same = false;
				break;
			}
		}
		if (same) return a.value;
	}
	return NOT_FOUND~;
}

<* A relation of an object and its targets. Rust: an entry of `HashMap<RelationType, Vec<T>>`. *>
struct Relation
{
	RelationType relation_type;
	FullNodeId[] targets;
}

<* An adapter id and a node of its tree (Rust: `(usize, FullNodeId)`). *>
struct AdapterNodeId
{
	usz adapter_id;
	FullNodeId node;
}

<* What the AT-SPI cache knows of an object. Rust: `accesskit_atspi_common::CacheNode`. *>
struct CacheNode
{
	usz adapter_id;
	FullNodeId id;
	NodeIdOrRoot parent;
	int index_in_parent;
	int child_count;
	InterfaceSet interfaces;
	String name;          // allocated with the allocator the cache node was made with
	String description;   // allocated with the allocator the cache node was made with
	AtspiRole role;
	StateSet states;
}

// ---------------------------------------------------------------------------------------------------------------------
// NodeWrapper

<* An AccessKit node seen by AT-SPI. Rust: `NodeWrapper` (crate-private). *>
struct NodeWrapper
{
	NodeRef* node;
}

<* Rust: `NodeWrapper(&node)`. *>
fn NodeWrapper node_wrapper(NodeRef* node) => { node };

<* The accessible name (the value of labels). Rust: `NodeWrapper::name`. @return? accesskit_consumer::NO_NODE *>
fn String? NodeWrapper.name(&self, Allocator allocator)
	=> self.node.label_comes_from_value() ? self.node.value(allocator) : self.node.label(allocator);

<* Rust: `NodeWrapper::description`. @return? NOT_FOUND *>
fn String? NodeWrapper.description(&self, Allocator allocator)
{
	String description = self.node.description() ?? NOT_FOUND~!;
	return description.copy(allocator);
}

<* Rust: `NodeWrapper::parent_id`. *>
fn FullNodeId? NodeWrapper.parent_id(&self) => self.node.parent_id();

<* Rust: `NodeWrapper::id`. *>
fn FullNodeId NodeWrapper.id(&self) => self.node.full_id();

<* The filtered parent, or the application root. *>
fn NodeIdOrRoot NodeWrapper.filtered_parent_or_root(&self)
{
	if (try parent = self.node.filtered_parent(&filter)) return node_or_root(parent.full_id());
	return ROOT;
}

<* Rust: `NodeWrapper::cache_node`. *>
fn CacheNode NodeWrapper.cache_node(&self, Allocator allocator, usz adapter_id, int index_in_parent, int child_count, bool window_focused)
{
	return {
		.adapter_id = adapter_id,
		.id = self.id(),
		.parent = self.filtered_parent_or_root(),
		.index_in_parent = index_in_parent,
		.child_count = child_count,
		.interfaces = self.interfaces(),
		.name = self.name(allocator) ?? "",
		.description = self.description(allocator) ?? "",
		.role = self.role(),
		.states = self.state(window_focused),
	};
}

<* The ids of the filtered children. *>
fn FullNodeId[] NodeWrapper.filtered_child_ids(&self, Allocator allocator)
{
	NodeRef[] children = self.node.filtered_children(&filter, null, tmem);
	FullNodeId[] ids = alloc::new_array(allocator, FullNodeId, children.len);
	foreach (i, &child : children) ids[i] = child.full_id();
	return ids;
}

<* The AT-SPI role of the node. Rust: `NodeWrapper::role`. *>
fn AtspiRole NodeWrapper.role(&self)
{
	if (self.node.has_role_description()) return EXTENDED;
	switch (self.node.role())
	{
		case ALERT: return NOTIFICATION;
		case ALERT_DIALOG: return AtspiRole.ALERT;
		case COMMENT:
		case SUGGESTION:
			return SECTION;
		// TODO: See how to represent ARIA role="application"
		case APPLICATION: return EMBEDDED;
		case ARTICLE: return AtspiRole.ARTICLE;
		case AUDIO: return AtspiRole.AUDIO;
		case BANNER:
		case HEADER:
			return LANDMARK;
		case BLOCKQUOTE: return BLOCK_QUOTE;
		case CARET: return AtspiRole.UNKNOWN;
		case BUTTON: return @ok(self.node.toggled()) ? TOGGLE_BUTTON : AtspiRole.BUTTON;
		case DEFAULT_BUTTON: return AtspiRole.BUTTON;
		case CANVAS: return AtspiRole.CANVAS;
		case CAPTION: return AtspiRole.CAPTION;
		case CELL:
		case GRID_CELL:
			return TABLE_CELL;
		case CHECK_BOX: return AtspiRole.CHECK_BOX;
		case SWITCH: return TOGGLE_BUTTON;
		case COLOR_WELL: return AtspiRole.BUTTON;
		case COLUMN_HEADER: return AtspiRole.COLUMN_HEADER;
		case COMBO_BOX:
		case EDITABLE_COMBO_BOX:
			return AtspiRole.COMBO_BOX;
		case COMPLEMENTARY: return LANDMARK;
		case CONTENT_DELETION: return AtspiRole.CONTENT_DELETION;
		case CONTENT_INSERTION: return AtspiRole.CONTENT_INSERTION;
		case CONTENT_INFO:
		case FOOTER:
			return LANDMARK;
		case DEFINITION: return DESCRIPTION_VALUE;
		case DESCRIPTION_LIST: return AtspiRole.DESCRIPTION_LIST;
		case DETAILS: return PANEL;
		case DIALOG: return AtspiRole.DIALOG;
		case DISCLOSURE_TRIANGLE: return TOGGLE_BUTTON;
		case DOC_COVER: return AtspiRole.IMAGE;
		case DOC_BACK_LINK:
		case DOC_BIBLIO_REF:
		case DOC_GLOSS_REF:
		case DOC_NOTE_REF:
			return AtspiRole.LINK;
		case DOC_BIBLIO_ENTRY:
		case DOC_ENDNOTE:
			return AtspiRole.LIST_ITEM;
		case DOC_NOTICE:
		case DOC_TIP:
			return AtspiRole.COMMENT;
		case DOC_FOOTNOTE: return FOOTNOTE;
		case DOC_PAGE_BREAK: return SEPARATOR;
		case DOC_PAGE_FOOTER: return AtspiRole.FOOTER;
		case DOC_PAGE_HEADER: return AtspiRole.HEADER;
		case DOC_ACKNOWLEDGEMENTS:
		case DOC_AFTERWORD:
		case DOC_APPENDIX:
		case DOC_BIBLIOGRAPHY:
		case DOC_CHAPTER:
		case DOC_CONCLUSION:
		case DOC_CREDITS:
		case DOC_ENDNOTES:
		case DOC_EPILOGUE:
		case DOC_ERRATA:
		case DOC_FOREWORD:
		case DOC_GLOSSARY:
		case DOC_INDEX:
		case DOC_INTRODUCTION:
		case DOC_PAGE_LIST:
		case DOC_PART:
		case DOC_PREFACE:
		case DOC_PROLOGUE:
		case DOC_TOC:
			return LANDMARK;
		case DOC_ABSTRACT:
		case DOC_COLOPHON:
		case DOC_CREDIT:
		case DOC_DEDICATION:
		case DOC_EPIGRAPH:
		case DOC_EXAMPLE:
		case DOC_PULLQUOTE:
		case DOC_QNA:
			return SECTION;
		case DOC_SUBTITLE: return AtspiRole.HEADING;
		case DOCUMENT: return DOCUMENT_FRAME;
		case EMBEDDED_OBJECT: return EMBEDDED;
		// TODO: Forms which lack an accessible name are no longer exposed as forms. Forms which have accessible names
		// should be exposed as `AtspiRole::Landmark` according to Core AAM.
		case FORM: return AtspiRole.FORM;
		case FIGURE:
		case FEED:
			return PANEL;
		case GENERIC_CONTAINER:
		case RUBY:
			return SECTION;
		case GRAPHICS_DOCUMENT: return DOCUMENT_FRAME;
		case GRAPHICS_OBJECT: return PANEL;
		case GRAPHICS_SYMBOL: return AtspiRole.IMAGE;
		case GRID: return AtspiRole.TABLE;
		case GROUP: return PANEL;
		case HEADING: return AtspiRole.HEADING;
		case IFRAME:
		case IFRAME_PRESENTATIONAL:
			return INTERNAL_FRAME;
		// TODO: If there are unignored children, then it should be AtspiRole::ImageMap.
		case IMAGE: return AtspiRole.IMAGE;
		case TEXT_RUN: return STATIC;
		case LEGEND: return AtspiRole.LABEL;
		// Layout table objects are treated the same as `Role::GenericContainer`.
		case LAYOUT_TABLE: return SECTION;
		case LAYOUT_TABLE_CELL: return SECTION;
		case LAYOUT_TABLE_ROW: return SECTION;
		// TODO: Having a separate accessible object for line breaks is inconsistent with other implementations.
		case LINE_BREAK: return STATIC;
		case LINK: return AtspiRole.LINK;
		case LIST: return AtspiRole.LIST;
		case LIST_BOX: return AtspiRole.LIST_BOX;
		// TODO: Use `AtspiRole::MenuItem' inside a combo box.
		case LIST_BOX_OPTION: return AtspiRole.LIST_ITEM;
		case LIST_GRID: return AtspiRole.TABLE;
		case LIST_ITEM: return AtspiRole.LIST_ITEM;
		// Regular list markers only expose their alternative text, but do not expose their descendants, and the
		// descendants should be ignored. This is because the alternative text depends on the counter style and can be
		// different from the actual (visual) marker text, and hence, inconsistent with the descendants. We treat a list
		// marker as non-text only if it still has non-ignored descendants, which happens only when:
		// - The list marker itself is ignored but the descendants are not
		// - Or the list marker contains images
		case LIST_MARKER: return STATIC;
		case LOG: return AtspiRole.LOG;
		case MAIN: return LANDMARK;
		case MARK: return STATIC;
		case MATH: return AtspiRole.MATH;
		case MARQUEE: return AtspiRole.MARQUEE;
		case MENU:
		case MENU_LIST_POPUP:
			return AtspiRole.MENU;
		case MENU_BAR: return AtspiRole.MENU_BAR;
		case MENU_ITEM:
		case MENU_LIST_OPTION:
			return AtspiRole.MENU_ITEM;
		case MENU_ITEM_CHECK_BOX: return CHECK_MENU_ITEM;
		case MENU_ITEM_RADIO: return RADIO_MENU_ITEM;
		case METER: return LEVEL_BAR;
		case NAVIGATION: return LANDMARK;
		case NOTE: return AtspiRole.COMMENT;
		case PANE:
		case SCROLL_VIEW:
			return PANEL;
		case PARAGRAPH: return AtspiRole.PARAGRAPH;
		case PDF_ACTIONABLE_HIGHLIGHT: return AtspiRole.BUTTON;
		case PDF_ROOT: return DOCUMENT_FRAME;
		case PLUGIN_OBJECT: return EMBEDDED;
		case PROGRESS_INDICATOR: return PROGRESS_BAR;
		case RADIO_BUTTON: return AtspiRole.RADIO_BUTTON;
		case RADIO_GROUP: return PANEL;
		case REGION: return LANDMARK;
		case ROOT_WEB_AREA: return DOCUMENT_WEB;
		case ROW: return TABLE_ROW;
		case ROW_GROUP: return PANEL;
		case ROW_HEADER: return AtspiRole.ROW_HEADER;
		// TODO: Generally exposed as description on <ruby> (`Role::Ruby`) element, not as its own object in the tree.
		// However, it's possible to make a `Role::RubyAnnotation` element show up in the tree, for example by adding
		// tabindex="0" to the source <rp> or <rt> element or making the source element the target of an aria-owns.
		// Therefore, we need to gracefully handle it if it actually shows up in the tree.
		case RUBY_ANNOTATION: return STATIC;
		case SECTION: return AtspiRole.SECTION;
		case SECTION_FOOTER: return AtspiRole.FOOTER;
		case SECTION_HEADER: return AtspiRole.HEADER;
		case SCROLL_BAR: return AtspiRole.SCROLL_BAR;
		case SEARCH: return LANDMARK;
		case SLIDER: return AtspiRole.SLIDER;
		case SPIN_BUTTON: return AtspiRole.SPIN_BUTTON;
		case SPLITTER: return SEPARATOR;
		case LABEL: return AtspiRole.LABEL;
		case STATUS: return STATUS_BAR;
		case SVG_ROOT: return DOCUMENT_FRAME;
		case TAB: return PAGE_TAB;
		case TABLE: return AtspiRole.TABLE;
		case TAB_LIST: return PAGE_TAB_LIST;
		case TAB_PANEL: return SCROLL_PANE;
		// TODO: This mapping should also be applied to the dfn element.
		case TERM: return DESCRIPTION_TERM;
		case TITLE_BAR: return AtspiRole.TITLE_BAR;
		case TEXT_INPUT:
		case MULTILINE_TEXT_INPUT:
		case SEARCH_INPUT:
		case EMAIL_INPUT:
		case NUMBER_INPUT:
		case PHONE_NUMBER_INPUT:
		case URL_INPUT:
			return ENTRY;
		case DATE_INPUT:
		case DATE_TIME_INPUT:
		case WEEK_INPUT:
		case MONTH_INPUT:
		case TIME_INPUT:
			return DATE_EDITOR;
		case PASSWORD_INPUT: return PASSWORD_TEXT;
		case ABBR:
		case CODE:
		case EMPHASIS:
		case STRONG:
		case TIME:
			return STATIC;
		case TIMER: return AtspiRole.TIMER;
		case TOOLBAR: return TOOL_BAR;
		case TOOLTIP: return TOOL_TIP;
		case TREE: return AtspiRole.TREE;
		case TREE_ITEM: return AtspiRole.TREE_ITEM;
		case TREE_GRID: return TREE_TABLE;
		case VIDEO: return AtspiRole.VIDEO;
		// In AT-SPI, elements with `AtspiRole::Frame` are windows with titles and buttons, while those with
		// `AtspiRole::Window` are windows without those elements.
		case WINDOW: return FRAME;
		case WEB_VIEW: return PANEL;
		case FIGURE_CAPTION: return AtspiRole.CAPTION;
		// TODO: Are there special cases to consider?
		case UNKNOWN: return AtspiRole.UNKNOWN;
		case IME_CANDIDATE:
		case KEYBOARD:
			return REDUNDANT_OBJECT;
		case TERMINAL: return AtspiRole.TERMINAL;
	}
}

fn bool NodeWrapper.is_focused(&self) => self.node.is_focused();

<* The states of the node. Rust: `NodeWrapper::state`. *>
fn StateSet NodeWrapper.state(&self, bool is_window_focused)
{
	NodeRef* state = self.node;
	AtspiRole atspi_role = self.role();
	StateSet atspi_state;
	if (is_window_focused)
	{
		bool is_active = !@ok(state.parent_id()) && state.role() == WINDOW;
		if (!is_active && state.is_dialog())
		{
			if (try dialog = state.tree_state.active_dialog()) is_active = dialog.full_id() == state.full_id();
		}
		if (is_active) atspi_state.insert(ACTIVE);
	}
	if (state.is_text_input() && !state.is_read_only()) atspi_state.insert(EDITABLE);
	// TODO: Focus and selection.
	if (state.is_focusable(&filter)) atspi_state.insert(FOCUSABLE);
	if (filter(self.node) == INCLUDE)
	{
		atspi_state.insert(VISIBLE);
		atspi_state.insert(SHOWING);
	}
	if (state.is_required()) atspi_state.insert(REQUIRED);
	if (state.is_multiselectable()) atspi_state.insert(MULTISELECTABLE);
	if (try orientation = state.orientation()) atspi_state.insert(orientation == HORIZONTAL ? State.HORIZONTAL : State.VERTICAL);
	if (atspi_role != TOGGLE_BUTTON && @ok(state.toggled())) atspi_state.insert(CHECKABLE);
	if (state.is_busy()) atspi_state.insert(BUSY);
	if (state.is_modal()) atspi_state.insert(MODAL);
	if (try selected = state.is_selected())
	{
		if (!state.is_disabled()) atspi_state.insert(SELECTABLE);
		if (selected) atspi_state.insert(SELECTED);
	}
	if (state.is_text_input())
	{
		atspi_state.insert(SELECTABLE_TEXT);
		atspi_state.insert(state.is_multiline() ? State.MULTI_LINE : State.SINGLE_LINE);
	}

	// Special case for indeterminate progressbar.
	if (state.role() == PROGRESS_INDICATOR && !@ok(state.numeric_value())) atspi_state.insert(INDETERMINATE);

	// Toggled state
	if (try toggled = state.toggled())
	{
		switch (toggled)
		{
			case MIXED: atspi_state.insert(INDETERMINATE);
			case TRUE: atspi_state.insert(atspi_role == TOGGLE_BUTTON ? State.PRESSED : State.CHECKED);
			default: break;
		}
	}

	if (!state.is_disabled())
	{
		if (state.is_read_only_supported() && state.is_read_only())
		{
			atspi_state.insert(READ_ONLY);
		}
		else
		{
			atspi_state.insert(ENABLED);
			atspi_state.insert(SENSITIVE);
		}
	}

	if (self.is_focused()) atspi_state.insert(FOCUSED);
	return atspi_state;
}

<* Rust: `NodeWrapper::attributes`. *>
fn Attribute[] NodeWrapper.attributes(&self, Allocator allocator)
{
	List{Attribute} attributes;
	attributes.init(allocator);
	if (try placeholder = self.node.placeholder()) attributes.push({ "placeholder-text", placeholder.copy(allocator) });
	if (try position_in_set = self.node.position_in_set()) attributes.push({ "posinset", string::format(allocator, "%d", position_in_set + 1) });
	if (try size_of_set = self.node.size_of_set_from_container(&filter)) attributes.push({ "setsize", string::format(allocator, "%d", size_of_set) });
	if (try html_id = self.node.html_id()) attributes.push({ "id", html_id.copy(allocator) });
	if (try label = self.node.braille_label()) attributes.push({ "braillelabel", label.copy(allocator) });
	if (try role_description = self.node.braille_role_description()) attributes.push({ "brailleroledescription", role_description.copy(allocator) });
	return attributes.array_view();
}

fn bool NodeWrapper.is_root(&self) => self.node.is_root();

<* Rust: `NodeWrapper::supports_action`. *>
fn bool NodeWrapper.supports_action(&self) => self.node.is_clickable(&filter);
<* Rust: `NodeWrapper::supports_component`. *>
fn bool NodeWrapper.supports_component(&self) => @ok(self.node.raw_bounds()) || self.is_root();
<* Rust: `NodeWrapper::supports_document`. *>
fn bool NodeWrapper.supports_document(&self) => self.node.role() == ROOT_WEB_AREA || self.node.role() == PDF_ROOT;
<* Rust: `NodeWrapper::supports_editable_text`. *>
fn bool NodeWrapper.supports_editable_text(&self) => self.node.is_text_input() && self.node.supports_text_ranges();
<* Rust: `NodeWrapper::supports_hyperlink`. *>
fn bool NodeWrapper.supports_hyperlink(&self) => self.node.supports_url();

<* Rust: `NodeWrapper::supports_image`. *>
fn bool NodeWrapper.supports_image(&self)
{
	switch (self.node.role())
	{
		case CANVAS:
		case DOC_COVER:
		case GRAPHICS_SYMBOL:
		case IMAGE:
		case SVG_ROOT:
			return true;
		default:
			return false;
	}
}

<* Rust: `NodeWrapper::supports_selection`. *>
fn bool NodeWrapper.supports_selection(&self) => self.node.is_container_with_selectable_children();
<* Rust: `NodeWrapper::supports_text`. *>
fn bool NodeWrapper.supports_text(&self) => self.node.supports_text_ranges();
<* Rust: `NodeWrapper::supports_value`. *>
fn bool NodeWrapper.supports_value(&self) => @ok(self.current_value());

<* The AT-SPI interfaces the node implements. Rust: `NodeWrapper::interfaces`. *>
fn InterfaceSet NodeWrapper.interfaces(&self)
{
	InterfaceSet interfaces = interface_set_of(ACCESSIBLE);
	if (self.supports_action()) interfaces.insert(ACTION);
	if (self.supports_component()) interfaces.insert(COMPONENT);
	if (self.supports_document()) interfaces.insert(DOCUMENT);
	if (self.supports_editable_text()) interfaces.insert(EDITABLE_TEXT);
	if (self.supports_hyperlink()) interfaces.insert(HYPERLINK);
	if (self.supports_image()) interfaces.insert(IMAGE);
	if (self.supports_selection()) interfaces.insert(SELECTION);
	if (self.supports_text()) interfaces.insert(TEXT);
	if (self.supports_value()) interfaces.insert(VALUE);
	return interfaces;
}

<* Rust: `NodeWrapper::live`. *>
fn Politeness NodeWrapper.live(&self)
{
	switch (self.node.live())
	{
		case OFF: return NONE;
		case POLITE: return POLITE;
		case ASSERTIVE: return ASSERTIVE;
	}
}

fn int NodeWrapper.n_actions(&self) => self.node.is_clickable(&filter) ? 1 : 0;

fn String NodeWrapper.get_action_name(&self, int index)
{
	if (index != 0) return "";
	return self.node.is_clickable(&filter) ? "click" : "";
}

<* Rust: `NodeWrapper::raw_bounds_and_transform` compared between two versions of a node. *>
fn bool NodeWrapper.same_raw_bounds_and_transform(&self, NodeWrapper* other)
{
	if (self.node.direct_transform() != other.node.direct_transform()) return false;
	accesskit::Rect? a = self.node.raw_bounds();
	accesskit::Rect? b = other.node.raw_bounds();
	if (@ok(a) != @ok(b)) return false;
	if (try a && try b) return a == b;
	return true;
}

<* The extents of the node in `coord_type` coordinates. Rust: `NodeWrapper::extents`. @return? NOT_FOUND *>
fn accesskit::Rect? NodeWrapper.extents(&self, WindowBounds* window_bounds, CoordType coord_type)
{
	accesskit::Rect? bounds = self.node.bounding_box();
	if (self.is_root())
	{
		accesskit::Rect window = window_bounds.inner.with_origin(accesskit::point::ZERO);
		if (!window.is_empty())
		{
			if (try b = bounds)
			{
				bounds = (accesskit::Rect){
					math::min(b.x0, window.x1), math::min(b.y0, window.y1),
					math::min(b.x1, window.x1), math::min(b.y1, window.y1) };
			}
			else
			{
				bounds = window;
			}
		}
	}
	accesskit::Rect b = bounds ?? NOT_FOUND~!;
	NodeRef? parent = self.node.filtered_parent(&filter);
	NodeRef parent_value = parent ?? (NodeRef){};
	accesskit::Point new_origin = window_bounds.accesskit_point_to_atspi_point(b.origin(), @ok(parent) ? &parent_value : null, coord_type);
	return b.with_origin(new_origin);
}

<* Rust: `NodeWrapper::document_attributes`. *>
fn Attribute[] NodeWrapper.document_attributes(&self, Allocator allocator)
{
	List{Attribute} attributes;
	attributes.init(allocator);
	if (try title = self.node.label(allocator)) attributes.push({ "Title", title });
	if (try uri = self.node.url()) attributes.push({ "URI", uri.copy(allocator) });
	return attributes.array_view();
}

<* Rust: `NodeWrapper::document_attribute_value`. @return? NOT_FOUND *>
fn String? NodeWrapper.document_attribute_value(&self, Allocator allocator, String name)
	=> find_attribute(self.document_attributes(allocator), name);

<* Rust: `NodeWrapper::current_value`. *>
fn double? NodeWrapper.current_value(&self) => self.node.numeric_value();

<* Tell `adapter` what changed since `old`. Rust: `NodeWrapper::notify_changes`. *>
fn void NodeWrapper.notify_changes(&self, WindowBounds* window_bounds, Adapter* adapter, NodeWrapper* old)
{
	@pool()
	{
		self.notify_state_changes(adapter, old);
		self.notify_property_changes(adapter, old);
		self.notify_bounds_changes(window_bounds, adapter, old);
		self.notify_children_changes(adapter, old);
		self.notify_document_changes(adapter, old);
	};
}

fn void NodeWrapper.notify_state_changes(&self, Adapter* adapter, NodeWrapper* old)
{
	StateSet old_state = old.state(true);
	StateSet new_state = self.state(true);
	StateSet changed_states = (StateSet)((ulong)old_state ^ (ulong)new_state);
	foreach (state : State::values)
	{
		if (!changed_states.contains(state)) continue;
		// This is handled specially in `focus_moved`.
		if (state == FOCUSED) continue;
		adapter.emit_object_event(self.id(), { .kind = STATE_CHANGED, .state = state, .enabled = new_state.contains(state) });
	}
}

<* Rust: `Option<String> == Option<String>` (`has_a` / `has_b`: `Some`). *>
fn bool same_optional_string(bool has_a, String a, bool has_b, String b) @private
	=> has_a == has_b && (!has_a || a == b);

fn void NodeWrapper.notify_property_changes(&self, Adapter* adapter, NodeWrapper* old)
{
	String? name = self.name(tmem);
	String? old_name = old.name(tmem);
	if (!same_optional_string(@ok(name), name ?? "", @ok(old_name), old_name ?? ""))
	{
		String value = name ?? "";
		adapter.emit_object_event(self.id(), { .kind = PROPERTY_CHANGED, .property = { .kind = NAME, .text = value } });
		Politeness live = self.live();
		if (live != NONE) adapter.emit_object_event(self.id(), { .kind = ANNOUNCEMENT, .text = value, .politeness = live });
	}
	String? description = self.description(tmem);
	String? old_description = old.description(tmem);
	if (!same_optional_string(@ok(description), description ?? "", @ok(old_description), old_description ?? ""))
	{
		adapter.emit_object_event(self.id(), { .kind = PROPERTY_CHANGED, .property = { .kind = DESCRIPTION, .text = description ?? "" } });
	}
	FullNodeId? parent_id = self.parent_id();
	FullNodeId? old_parent_id = old.parent_id();
	bool parent_changed = @ok(parent_id) != @ok(old_parent_id);
	if (try parent_id && try old_parent_id) parent_changed = parent_id != old_parent_id;
	if (parent_changed)
	{
		adapter.emit_object_event(self.id(), { .kind = PROPERTY_CHANGED, .property = { .kind = PARENT, .parent = self.filtered_parent_or_root() } });
	}
	AtspiRole role = self.role();
	if (role != old.role()) adapter.emit_object_event(self.id(), { .kind = PROPERTY_CHANGED, .property = { .kind = ROLE, .role = role } });
	if (try value = self.current_value())
	{
		double? old_value = old.current_value();
		if (!@ok(old_value) || old_value!! != value)
		{
			adapter.emit_object_event(self.id(), { .kind = PROPERTY_CHANGED, .property = { .kind = VALUE, .value = value } });
		}
	}
}

fn void NodeWrapper.notify_bounds_changes(&self, WindowBounds* window_bounds, Adapter* adapter, NodeWrapper* old)
{
	if (self.same_raw_bounds_and_transform(old)) return;
	if (try extents = self.extents(window_bounds, WINDOW))
	{
		adapter.emit_object_event(self.id(), { .kind = BOUNDS_CHANGED, .bounds = from_accesskit_rect(extents) });
	}
}

fn void NodeWrapper.notify_document_changes(&self, Adapter* adapter, NodeWrapper* old)
{
	if (self.supports_document() && old.node.is_busy() && !self.node.is_busy()) adapter.emit_document_event(self.id(), LOAD_COMPLETE);
}

fn void NodeWrapper.notify_children_changes(&self, Adapter* adapter, NodeWrapper* old)
{
	FullNodeId[] old_filtered_children = old.filtered_child_ids(tmem);
	FullNodeId[] new_filtered_children = self.filtered_child_ids(tmem);
	foreach (index, child : new_filtered_children)
	{
		if (!contains_id(old_filtered_children, child))
		{
			adapter.emit_object_event(self.id(), { .kind = CHILD_ADDED, .index = (usz)index, .child = child });
		}
	}
	foreach (child : old_filtered_children)
	{
		if (!contains_id(new_filtered_children, child))
		{
			adapter.emit_object_event(self.id(), { .kind = CHILD_REMOVED, .child = child });
		}
	}
}

fn bool contains_id(FullNodeId[] ids, FullNodeId id) @private
{
	foreach (candidate : ids) if (candidate == id) return true;
	return false;
}

// ---------------------------------------------------------------------------------------------------------------------
// PlatformNode

<*
 An accessible object of an adapter's tree, as the D-Bus interfaces see it. Rust: `PlatformNode`. Every query
 fails with DEFUNCT once the adapter or the node is gone.
*>
struct PlatformNode
{
	AppContext* app_context;
	usz adapter_id_;   // Rust: `adapter_id` (C3 cannot have a method named like a field: see `adapter_id()`)
	FullNodeId id_;    // Rust: `id` (see `id()`)
}

<* Rust: `PartialEq for PlatformNode`. *>
fn bool PlatformNode.eq(self, PlatformNode other) @operator(==) => self.adapter_id_ == other.adapter_id_ && self.id_ == other.id_;

<* The adapter's context (Rust: `PlatformNode::upgrade_context`). @return? DEFUNCT *>
fn Context*? PlatformNode.upgrade_context(&self) => self.app_context.context_of(self.adapter_id_);

<* The node in the current tree (Rust: `PlatformNode::resolve`). @return? DEFUNCT *>
fn NodeRef? PlatformNode.resolve(&self)
{
	Context* context = self.upgrade_context()!;
	return context.tree.get_state().node_by_id(self.id_) ?? DEFUNCT~!;
}

<* The node, if it implements the Selection interface (Rust: `resolve_for_selection`). @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn NodeRef? PlatformNode.resolve_for_selection(&self)
{
	NodeRef node = self.resolve()!;
	if (!node_wrapper(&node).supports_selection()) return UNSUPPORTED_INTERFACE~;
	return node;
}

<* Send an action request for the node `target` (Rust: `PlatformNode::do_action_internal`). @return? DEFUNCT *>
fn void? PlatformNode.do_action_internal(&self, FullNodeId target, accesskit::Action action, bool has_data = false, accesskit::ActionData data = {})
{
	Context* context = self.upgrade_context()!;
	NodeLocation location = context.tree.get_state().locate_node(target) ?? DEFUNCT~!;
	ActionRequest request = { .action = action, .target_tree = location.tree_id, .target_node = location.node_id,
	                          .has_data = has_data, .data = data };
	context.do_action(&request);
}

<* Rust: `PlatformNode::name`. @return? DEFUNCT *>
fn String? PlatformNode.name(&self, Allocator allocator)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).name(allocator) ?? "";
}

<* Rust: `PlatformNode::description`. @return? DEFUNCT *>
fn String? PlatformNode.description(&self, Allocator allocator)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).description(allocator) ?? "";
}

<* Another node of the same adapter. Rust: `PlatformNode::relative`. *>
fn PlatformNode PlatformNode.relative(&self, FullNodeId id) => { self.app_context, self.adapter_id_, id };

<* Rust: `PlatformNode::root`. @return? DEFUNCT *>
fn PlatformRoot? PlatformNode.root(&self)
{
	self.upgrade_context()!;
	return { self.app_context };
}

<* Rust: `PlatformNode::toolkit_name`. @return? DEFUNCT *>
fn String? PlatformNode.toolkit_name(&self, Allocator allocator)
{
	Context* context = self.upgrade_context()!;
	return context.tree.get_state().toolkit_name().copy(allocator);
}

<* Rust: `PlatformNode::toolkit_version`. @return? DEFUNCT *>
fn String? PlatformNode.toolkit_version(&self, Allocator allocator)
{
	Context* context = self.upgrade_context()!;
	return (context.tree.get_state().toolkit_version() ?? "").copy(allocator);
}

<* The filtered parent, or the application root. Rust: `PlatformNode::parent`. @return? DEFUNCT *>
fn NodeIdOrRoot? PlatformNode.parent(&self)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).filtered_parent_or_root();
}

<* Rust: `PlatformNode::child_count`. @return? DEFUNCT, TOO_MANY_CHILDREN *>
fn int? PlatformNode.child_count(&self)
{
	NodeRef node = self.resolve()!;
	usz count;
	@pool()
	{
		count = node.filtered_children(&filter, null, tmem).len;
	};
	if (count > int::max) return TOO_MANY_CHILDREN~;
	return (int)count;
}

<* Rust: `PlatformNode::adapter_id`. *>
fn usz PlatformNode.adapter_id(&self) => self.adapter_id_;

<* Rust: `PlatformNode::id`. *>
fn FullNodeId PlatformNode.id(&self) => self.id_;

<* Rust: `PlatformNode::accessible_id`. @return? DEFUNCT *>
fn String? PlatformNode.accessible_id(&self, Allocator allocator)
{
	NodeRef node = self.resolve()!;
	return (node.author_id() ?? "").copy(allocator);
}

<* The id of the filtered child at `index`. Rust: `PlatformNode::child_at_index`. @return? DEFUNCT, NOT_FOUND *>
fn FullNodeId? PlatformNode.child_at_index(&self, usz index)
{
	NodeRef node = self.resolve()!;
	@pool()
	{
		NodeRef[] children = node.filtered_children(&filter, null, tmem);
		if (index >= children.len) return NOT_FOUND~;
		return children[index].full_id();
	};
}

<* What `PlatformNode.map_children` calls for each child (Rust: the `f: impl Fn(FullNodeId) -> I`). *>
alias ChildIdFn = fn void(FullNodeId child, void* user);

<*
 Call `f` with the id of each filtered child, in order. Rust: `PlatformNode::map_children` (which collects what `f`
 returns; here `f` puts it wherever `user` says). @return? DEFUNCT
*>
fn void? PlatformNode.map_children(&self, ChildIdFn f, void* user = null)
{
	NodeRef node = self.resolve()!;
	@pool()
	{
		foreach (&child : node.filtered_children(&filter, null, tmem)) f(child.full_id(), user);
	};
}

<* The ids of the filtered children, allocated with `allocator` (`map_children` collected into a slice). @return? DEFUNCT *>
fn FullNodeId[]? PlatformNode.children(&self, Allocator allocator)
{
	NodeRef node = self.resolve()!;
	@pool()
	{
		return node_wrapper(&node).filtered_child_ids(allocator);
	};
}

<* The index in the filtered parent, or of the adapter among the windows of the application. @return? DEFUNCT, INDEX_OUT_OF_RANGE *>
fn int? PlatformNode.index_in_parent(&self)
{
	NodeRef node = self.resolve()!;
	return self.index_in_parent_of(&node);
}

fn int? PlatformNode.index_in_parent_of(&self, NodeRef* node)
{
	usz index;
	if (@ok(node.filtered_parent(&filter)))
	{
		@pool()
		{
			index = node.preceding_filtered_siblings(&filter, null, tmem).len;
		};
	}
	else
	{
		index = self.app_context.adapter_index(self.adapter_id_) ?? DEFUNCT~!;
	}
	if (index > int::max) return INDEX_OUT_OF_RANGE~;
	return (int)index;
}

<* Rust: `PlatformNode::cache_node`. @return? DEFUNCT, INDEX_OUT_OF_RANGE, TOO_MANY_CHILDREN *>
fn CacheNode? PlatformNode.cache_node(&self, Allocator allocator)
{
	NodeRef node = self.resolve()!;
	int index_in_parent = self.index_in_parent_of(&node)!;
	int child_count = self.child_count()!;
	Context* context = self.upgrade_context()!;
	return node_wrapper(&node).cache_node(allocator, self.adapter_id_, index_in_parent,
	                                      child_count, @ok(context.tree.get_state().focus_id()));
}

<* The relations of the node (CONTROLLER_FOR). Rust: `PlatformNode::relation_set`. @return? DEFUNCT *>
fn Relation[]? PlatformNode.relation_set(&self, Allocator allocator)
{
	NodeRef node = self.resolve()!;
	List{Relation} relations;
	relations.init(allocator);
	@pool()
	{
		List{FullNodeId} controls;
		controls.init(allocator);
		foreach (&controlled : node.controls(tmem))
		{
			if (filter(controlled) == INCLUDE) controls.push(controlled.full_id());
		}
		if (controls.len())
		{
			relations.push({ CONTROLLER_FOR, controls.array_view() });
		}
		else
		{
			controls.free();
		}
	};
	return relations.array_view();
}

<* Rust: `PlatformNode::role`. @return? DEFUNCT *>
fn AtspiRole? PlatformNode.role(&self)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).role();
}

<* Rust: `PlatformNode::localized_role_name`. @return? DEFUNCT *>
fn String? PlatformNode.localized_role_name(&self, Allocator allocator)
{
	NodeRef node = self.resolve()!;
	return (node.role_description() ?? "").copy(allocator);
}

<* The states, or just DEFUNCT when the node is gone. Rust: `PlatformNode::state`. *>
fn StateSet PlatformNode.state(&self)
{
	NodeRef? node = self.resolve();
	if (catch node) return state_set_of(State.DEFUNCT);
	Context* context = self.upgrade_context()!!;
	return node_wrapper(&node).state(@ok(context.tree.get_state().focus_id()));
}

<* Rust: `PlatformNode::attributes`. @return? DEFUNCT *>
fn Attribute[]? PlatformNode.attributes(&self, Allocator allocator)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).attributes(allocator);
}

<* Rust: `PlatformNode::supports_action`. @return? DEFUNCT *>
fn bool? PlatformNode.supports_action(&self) { NodeRef node = self.resolve()!; return node_wrapper(&node).supports_action(); }
<* Rust: `PlatformNode::supports_component`. @return? DEFUNCT *>
fn bool? PlatformNode.supports_component(&self) { NodeRef node = self.resolve()!; return node_wrapper(&node).supports_component(); }
<* Rust: `PlatformNode::supports_document`. @return? DEFUNCT *>
fn bool? PlatformNode.supports_document(&self) { NodeRef node = self.resolve()!; return node_wrapper(&node).supports_document(); }
<* Rust: `PlatformNode::supports_editable_text`. @return? DEFUNCT *>
fn bool? PlatformNode.supports_editable_text(&self) { NodeRef node = self.resolve()!; return node_wrapper(&node).supports_editable_text(); }
<* Rust: `PlatformNode::supports_hyperlink`. @return? DEFUNCT *>
fn bool? PlatformNode.supports_hyperlink(&self) { NodeRef node = self.resolve()!; return node_wrapper(&node).supports_hyperlink(); }
<* Rust: `PlatformNode::supports_image`. @return? DEFUNCT *>
fn bool? PlatformNode.supports_image(&self) { NodeRef node = self.resolve()!; return node_wrapper(&node).supports_image(); }
<* Rust: `PlatformNode::supports_selection`. @return? DEFUNCT *>
fn bool? PlatformNode.supports_selection(&self) { NodeRef node = self.resolve()!; return node_wrapper(&node).supports_selection(); }
<* Rust: `PlatformNode::supports_text`. @return? DEFUNCT *>
fn bool? PlatformNode.supports_text(&self) { NodeRef node = self.resolve()!; return node_wrapper(&node).supports_text(); }
<* Rust: `PlatformNode::supports_value`. @return? DEFUNCT *>
fn bool? PlatformNode.supports_value(&self) { NodeRef node = self.resolve()!; return node_wrapper(&node).supports_value(); }

<* Rust: `PlatformNode::document_attributes`. @return? DEFUNCT *>
fn Attribute[]? PlatformNode.document_attributes(&self, Allocator allocator)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).document_attributes(allocator);
}

<* Rust: `PlatformNode::document_attribute_value`. @return? DEFUNCT *>
fn String? PlatformNode.document_attribute_value(&self, Allocator allocator, String name)
{
	NodeRef node = self.resolve()!;
	@pool()
	{
		return (node_wrapper(&node).document_attribute_value(tmem, name) ?? "").copy(allocator);
	};
}

<* Rust: `PlatformNode::interfaces`. @return? DEFUNCT *>
fn InterfaceSet? PlatformNode.interfaces(&self)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).interfaces();
}

<* Rust: `PlatformNode::n_actions`. @return? DEFUNCT *>
fn int? PlatformNode.n_actions(&self)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).n_actions();
}

<* Rust: `PlatformNode::action_name`. @return? DEFUNCT *>
fn String? PlatformNode.action_name(&self, int index)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).get_action_name(index);
}

<* Rust: `PlatformNode::actions` (the strings are static). @return? DEFUNCT *>
fn Action[]? PlatformNode.actions(&self, Allocator allocator)
{
	NodeRef node = self.resolve()!;
	NodeWrapper wrapper = node_wrapper(&node);
	int n_actions = wrapper.n_actions();
	Action[] actions = alloc::new_array(allocator, Action, (usz)n_actions);
	for (int i = 0; i < n_actions; i++) actions[i] = { .localized_name = wrapper.get_action_name(i), .description = "", .key_binding = "" };
	return actions;
}

<* Click the node (index 0). Rust: `PlatformNode::do_action`. @return? DEFUNCT *>
fn bool? PlatformNode.do_action(&self, int index)
{
	if (index != 0) return false;
	self.do_action_internal(self.id_, CLICK)!;
	return true;
}

<* Rust: `PlatformNode::contains`. @return? DEFUNCT *>
fn bool? PlatformNode.contains(&self, int x, int y, CoordType coord_type)
{
	NodeRef node = self.resolve()!;
	Context* context = self.upgrade_context()!;
	accesskit::Rect? extents = node_wrapper(&node).extents(&context.root_window_bounds, coord_type);
	if (catch extents) return false;
	return extents.contains({ x, y });
}

<* The id of the deepest object at the point. Rust: `PlatformNode::accessible_at_point`. @return? DEFUNCT, NOT_FOUND *>
fn FullNodeId? PlatformNode.accessible_at_point(&self, int x, int y, CoordType coord_type)
{
	NodeRef node = self.resolve()!;
	Context* context = self.upgrade_context()!;
	accesskit::Point point = context.root_window_bounds.atspi_point_to_accesskit_point({ x, y }, &node, coord_type);
	point = node.transform().inverse().mul_point(point);
	NodeRef hit = node.node_at_point(point, &filter) ?? NOT_FOUND~!;
	return hit.full_id();
}

<* Rust: `PlatformNode::extents`. @return? DEFUNCT *>
fn Rect? PlatformNode.extents(&self, CoordType coord_type)
{
	NodeRef node = self.resolve()!;
	Context* context = self.upgrade_context()!;
	accesskit::Rect? extents = node_wrapper(&node).extents(&context.root_window_bounds, coord_type);
	if (catch extents) return rect::INVALID;
	return from_accesskit_rect(extents);
}

<* Rust: `PlatformNode::layer`. @return? DEFUNCT *>
fn Layer? PlatformNode.layer(&self)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).role() == AtspiRole.WINDOW ? Layer.WINDOW : Layer.WIDGET;
}

<* Rust: `PlatformNode::grab_focus`. @return? DEFUNCT *>
fn bool? PlatformNode.grab_focus(&self)
{
	self.do_action_internal(self.id_, FOCUS)!;
	return true;
}

<* Rust: `PlatformNode::scroll_to`. @return? DEFUNCT *>
fn bool? PlatformNode.scroll_to(&self, ScrollType scroll_type)
{
	accesskit::ScrollHint? hint = atspi_scroll_type_to_scroll_hint(scroll_type);
	if (try hint)
	{
		self.do_action_internal(self.id_, SCROLL_INTO_VIEW, true, accesskit::action_data::scroll_hint(hint))!;
	}
	else
	{
		self.do_action_internal(self.id_, SCROLL_INTO_VIEW)!;
	}
	return true;
}

<* Rust: `PlatformNode::scroll_to_point`. @return? DEFUNCT *>
fn bool? PlatformNode.scroll_to_point(&self, CoordType coord_type, int x, int y)
{
	NodeRef node = self.resolve()!;
	Context* context = self.upgrade_context()!;
	NodeRef? parent = node.filtered_parent(&filter);
	NodeRef parent_value = parent ?? (NodeRef){};
	accesskit::Point point = context.root_window_bounds.atspi_point_to_accesskit_point({ x, y }, @ok(parent) ? &parent_value : null, coord_type);
	self.do_action_internal(self.id_, SCROLL_TO_POINT, true, accesskit::action_data::scroll_to_point(point))!;
	return true;
}

<* Rust: `PlatformNode::set_text_contents` (`value` is borrowed for the call). @return? DEFUNCT *>
fn bool? PlatformNode.set_text_contents(&self, String value)
{
	NodeRef node = self.resolve()!;
	if (node.is_read_only()) return false;
	self.do_action_internal(self.id_, SET_VALUE, true, accesskit::action_data::value(value))!;
	return true;
}

<* Rust: `PlatformNode::n_anchors`. @return? DEFUNCT *>
fn int? PlatformNode.n_anchors(&self)
{
	NodeRef node = self.resolve()!;
	return @ok(node.url()) ? 1 : 0;
}

<* Rust: `PlatformNode::hyperlink_start_index` (TODO: Support rich text). @return? DEFUNCT *>
fn int? PlatformNode.hyperlink_start_index(&self)
{
	self.resolve()!;
	return -1;
}

<* Rust: `PlatformNode::hyperlink_end_index` (TODO: Support rich text). @return? DEFUNCT *>
fn int? PlatformNode.hyperlink_end_index(&self)
{
	self.resolve()!;
	return -1;
}

<* Rust: `PlatformNode::hyperlink_object` (the node itself for index 0). @return? DEFUNCT, NOT_FOUND *>
fn FullNodeId? PlatformNode.hyperlink_object(&self, int index)
{
	self.resolve()!;
	if (index == 0) return self.id_;
	return NOT_FOUND~;
}

<* Rust: `PlatformNode::uri`. @return? DEFUNCT *>
fn String? PlatformNode.uri(&self, Allocator allocator, int index)
{
	NodeRef node = self.resolve()!;
	if (index != 0) return "";
	return (node.url() ?? "").copy(allocator);
}

<* Rust: `PlatformNode::hyperlink_is_valid`. @return? DEFUNCT *>
fn bool? PlatformNode.hyperlink_is_valid(&self)
{
	NodeRef node = self.resolve()!;
	return @ok(node.url());
}

<* Rust: `PlatformNode::image_description`. @return? DEFUNCT *>
fn String? PlatformNode.image_description(&self, Allocator allocator) => self.description(allocator);

<* Rust: `PlatformNode::image_extents`. @return? DEFUNCT *>
fn Rect? PlatformNode.image_extents(&self, CoordType coord_type) => self.extents(coord_type);

<* Rust: `PlatformNode::image_position`. @return? DEFUNCT *>
fn int[<2>]? PlatformNode.image_position(&self, CoordType coord_type)
{
	Rect extents = self.image_extents(coord_type)!;
	return { extents.x, extents.y };
}

<* Rust: `PlatformNode::image_size`. @return? DEFUNCT *>
fn int[<2>]? PlatformNode.image_size(&self)
{
	Rect extents = self.image_extents(WINDOW)!;
	return { extents.width, extents.height };
}

<* The selected items of a selection container. *>
fn NodeRef[] selected_items(Allocator allocator, NodeRef* node) @private
{
	List{NodeRef} out;
	out.init(allocator);
	foreach (item : node.items(&filter, null, tmem)) if (item.is_selected() ?? false) out.push(item);
	return out.array_view();
}

<* Rust: `PlatformNode::n_selected_children`. @return? DEFUNCT, UNSUPPORTED_INTERFACE, TOO_MANY_CHILDREN *>
fn int? PlatformNode.n_selected_children(&self)
{
	NodeRef node = self.resolve_for_selection()!;
	@pool()
	{
		usz count = selected_items(tmem, &node).len;
		if (count > int::max) return TOO_MANY_CHILDREN~;
		return (int)count;
	};
}

<* Rust: `PlatformNode::selected_child`. @return? DEFUNCT, UNSUPPORTED_INTERFACE, NOT_FOUND *>
fn FullNodeId? PlatformNode.selected_child(&self, usz selected_child_index)
{
	NodeRef node = self.resolve_for_selection()!;
	@pool()
	{
		NodeRef[] selected = selected_items(tmem, &node);
		if (selected_child_index >= selected.len) return NOT_FOUND~;
		return selected[selected_child_index].full_id();
	};
}

<* Click the filtered child `child_index` when `select` differs from its state. *>
fn bool? PlatformNode.toggle_child_selection(&self, usz child_index, bool select)
{
	NodeRef node = self.resolve_for_selection()!;
	NodeRef child;
	@pool()
	{
		NodeRef[] children = node.filtered_children(&filter, null, tmem);
		if (child_index >= children.len) return DEFUNCT~;
		child = children[child_index];
	};
	bool? selected = child.is_selected();
	if (try selected)
	{
		if (selected == select) return true;
	}
	if (child.is_selectable() && child.is_clickable(&filter))
	{
		self.do_action_internal(child.full_id(), CLICK)!;
		return true;
	}
	return false;
}

<* Rust: `PlatformNode::select_child`. @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn bool? PlatformNode.select_child(&self, usz child_index) => self.toggle_child_selection(child_index, true);

<* Rust: `PlatformNode::deselect_selected_child`. @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn bool? PlatformNode.deselect_selected_child(&self, usz selected_child_index)
{
	NodeRef node = self.resolve_for_selection()!;
	NodeRef child;
	@pool()
	{
		NodeRef[] selected = selected_items(tmem, &node);
		if (selected_child_index >= selected.len) return DEFUNCT~;
		child = selected[selected_child_index];
	};
	if (!child.is_clickable(&filter)) return false;
	self.do_action_internal(child.full_id(), CLICK)!;
	return true;
}

<* Rust: `PlatformNode::is_child_selected`. @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn bool? PlatformNode.is_child_selected(&self, usz child_index)
{
	NodeRef node = self.resolve_for_selection()!;
	@pool()
	{
		NodeRef[] children = node.filtered_children(&filter, null, tmem);
		if (child_index >= children.len) return DEFUNCT~;
		return children[child_index].is_item_like() && (children[child_index].is_selected() ?? false);
	};
}

<* We don't support selecting all children at once. Rust: `PlatformNode::select_all`. *>
fn bool? PlatformNode.select_all(&self) => false;

<* We don't support deselecting all children at once. Rust: `PlatformNode::clear_selection`. *>
fn bool? PlatformNode.clear_selection(&self) => false;

<* Rust: `PlatformNode::deselect_child`. @return? DEFUNCT, UNSUPPORTED_INTERFACE *>
fn bool? PlatformNode.deselect_child(&self, usz child_index) => self.toggle_child_selection(child_index, false);

<* Rust: `PlatformNode::minimum_value`. @return? DEFUNCT *>
fn double? PlatformNode.minimum_value(&self)
{
	NodeRef node = self.resolve()!;
	return node.min_numeric_value() ?? -double::max;
}

<* Rust: `PlatformNode::maximum_value`. @return? DEFUNCT *>
fn double? PlatformNode.maximum_value(&self)
{
	NodeRef node = self.resolve()!;
	return node.max_numeric_value() ?? double::max;
}

<* Rust: `PlatformNode::minimum_increment`. @return? DEFUNCT *>
fn double? PlatformNode.minimum_increment(&self)
{
	NodeRef node = self.resolve()!;
	return node.numeric_value_step() ?? 0.0;
}

<* Rust: `PlatformNode::current_value`. @return? DEFUNCT *>
fn double? PlatformNode.current_value(&self)
{
	NodeRef node = self.resolve()!;
	return node_wrapper(&node).current_value() ?? 0.0;
}

<* Rust: `PlatformNode::set_current_value`. @return? DEFUNCT *>
fn void? PlatformNode.set_current_value(&self, double value)
	=> self.do_action_internal(self.id_, SET_VALUE, true, accesskit::action_data::numeric_value(value));

// ---------------------------------------------------------------------------------------------------------------------
// PlatformRoot

<*
 The application object (the parent of the windows). Rust: `PlatformRoot`. Make it with `platform_root::new`; it
 borrows the `AppContext`, which must outlive it.
*>
struct PlatformRoot
{
	AppContext* app_context;
}

<* What `PlatformRoot.map_children` calls for each window root (Rust: `f: impl Fn(PlatformNode) -> I`). *>
alias PlatformNodeFn = fn void(PlatformNode child, void* user);
<* What `PlatformRoot.map_child_ids` calls for each window root (Rust: `f: impl Fn((usize, FullNodeId)) -> I`). *>
alias AdapterNodeIdFn = fn void(AdapterNodeId child, void* user);
<*
 What `PlatformRoot.map_descendants` calls for each object: the object, its index in its parent and its number of
 filtered children (Rust: `f: impl Fn(PlatformNode, usize, usize) -> I`).
*>
alias DescendantFn = fn void(PlatformNode node, usz index_in_parent, usz child_count, void* user);
<*
 What `PlatformRoot.map_descendant_cache_nodes` calls for each object (Rust: `f: impl Fn(CacheNode) -> I`). The cache
 node and its strings are borrowed for the call: copy what must outlive it.
*>
alias CacheNodeFn = fn void(CacheNode* node, void* user);

<* Rust: `PartialEq for PlatformRoot`. *>
fn bool PlatformRoot.eq(self, PlatformRoot other) @operator(==) => self.app_context == other.app_context;

fn AppContext*? PlatformRoot.resolve_app_context(&self)
{
	if (!self.app_context) return DEFUNCT~;
	return self.app_context;
}

<* Rust: `PlatformRoot::name`. @return? DEFUNCT *>
fn String? PlatformRoot.name(&self, Allocator allocator) => self.resolve_app_context()!.name.copy(allocator);

<* Rust: `PlatformRoot::description`. *>
fn String? PlatformRoot.description(&self, Allocator allocator) => "".copy(allocator);

<* Rust: `PlatformRoot::child_count`. @return? DEFUNCT, TOO_MANY_CHILDREN *>
fn int? PlatformRoot.child_count(&self)
{
	usz count = (usz)self.resolve_app_context()!.adapters.len();
	if (count > int::max) return TOO_MANY_CHILDREN~;
	return (int)count;
}

<* Rust: `PlatformRoot::interfaces`. *>
fn InterfaceSet PlatformRoot.interfaces(&self)
{
	InterfaceSet set = interface_set_of(ACCESSIBLE);
	set.insert(APPLICATION);
	return set;
}

<* Rust: `PlatformRoot::role`. *>
fn AtspiRole PlatformRoot.role(&self) => AtspiRole.APPLICATION;

<* Rust: `PlatformRoot::index_in_parent`. *>
fn int PlatformRoot.index_in_parent(&self) => -1;

<* Rust: `PlatformRoot::state`. *>
fn StateSet PlatformRoot.state(&self) => STATE_SET_EMPTY;

<* The root object of the window at `index`. Rust: `PlatformRoot::child_at_index`. @return? DEFUNCT, NOT_FOUND *>
fn PlatformNode? PlatformRoot.child_at_index(&self, usz index)
{
	AdapterNodeId id = self.child_id_at_index(index)!;
	return { self.app_context, id.adapter_id, id.node };
}

<* Rust: `PlatformRoot::child_id_at_index`. @return? DEFUNCT, NOT_FOUND *>
fn AdapterNodeId? PlatformRoot.child_id_at_index(&self, usz index)
{
	AppContext* context = self.resolve_app_context()!;
	if (index >= (usz)context.adapters.len()) return NOT_FOUND~;
	AdapterSlot slot = context.adapters[(sz)index];
	return { slot.id, slot.context.tree.get_state().root_id() };
}

<*
 Call `f` with the root object of each window, in adapter order. Rust: `PlatformRoot::map_children`. `f` must not add
 or remove adapters. @return? DEFUNCT
*>
fn void? PlatformRoot.map_children(&self, PlatformNodeFn f, void* user = null)
{
	AppContext* context = self.resolve_app_context()!;
	foreach (slot : context.adapters) f({ context, slot.id, slot.context.tree.get_state().root_id() }, user);
}

<*
 Call `f` with the adapter id and the root id of each window, in adapter order. Rust: `PlatformRoot::map_child_ids`.
 `f` must not add or remove adapters. @return? DEFUNCT
*>
fn void? PlatformRoot.map_child_ids(&self, AdapterNodeIdFn f, void* user = null)
{
	AppContext* context = self.resolve_app_context()!;
	foreach (slot : context.adapters) f({ slot.id, slot.context.tree.get_state().root_id() }, user);
}

<*
 Call `f` with every exposed object of every window, depth first with each window root first; a window root's index
 is its adapter's slot. Rust: `PlatformRoot::map_descendants`. `f` must not change the trees. @return? DEFUNCT
*>
fn void? PlatformRoot.map_descendants(&self, DescendantFn f, void* user = null)
{
	AppContext* context = self.resolve_app_context()!;
	foreach (adapter_slot, slot : context.adapters)
	{
		NodeRef root = slot.context.tree.get_state().root_node();
		map_descendants_of(context, &root, (usz)adapter_slot, slot.id, f, user);
	}
}

fn void map_descendants_of(AppContext* app_context, NodeRef* node, usz index_in_parent, usz adapter_id, DescendantFn f,
	void* user) @private
{
	@pool()
	{
		NodeRef[] children = node.filtered_children(&filter, null, tmem);
		f({ app_context, adapter_id, node.full_id() }, index_in_parent, children.len, user);
		foreach (child_index, &child : children) map_descendants_of(app_context, child, (usz)child_index, adapter_id, f, user);
	};
}

<*
 Call `f` with the cache node of every exposed object of every window, depth first with each window root first.
 Rust: `PlatformRoot::map_descendant_cache_nodes` (which fails if any node fails; here the walk stops at the first
 failure, after `f` saw the nodes before it). `f` must not change the trees.
 @return? DEFUNCT, INDEX_OUT_OF_RANGE, TOO_MANY_CHILDREN
*>
fn void? PlatformRoot.map_descendant_cache_nodes(&self, CacheNodeFn f, void* user = null)
{
	AppContext* context = self.resolve_app_context()!;
	foreach (adapter_slot, slot : context.adapters)
	{
		TreeState* state = slot.context.tree.get_state();
		NodeRef root = state.root_node();
		if (adapter_slot > int::max) return INDEX_OUT_OF_RANGE~;
		map_cache_nodes_of(&root, (int)adapter_slot, slot.id, @ok(state.focus_id()), f, user)!;
	}
}

fn void? map_cache_nodes_of(NodeRef* node, int index_in_parent, usz adapter_id, bool window_focused, CacheNodeFn f,
	void* user) @private
{
	@pool()
	{
		NodeRef[] children = node.filtered_children(&filter, null, tmem);
		if (children.len > int::max) return TOO_MANY_CHILDREN~;
		CacheNode cache_node = node_wrapper(node).cache_node(tmem, adapter_id, index_in_parent, (int)children.len, window_focused);
		f(&cache_node, user);
		foreach (child_index, &child : children)
		{
			if (child_index > int::max) return INDEX_OUT_OF_RANGE~;
			map_cache_nodes_of(child, (int)child_index, adapter_id, window_focused, f, user)!;
		}
	};
}

<* The root objects of the windows, allocated with `allocator` (`map_child_ids` collected into a slice). @return? DEFUNCT *>
fn AdapterNodeId[]? PlatformRoot.child_ids(&self, Allocator allocator)
{
	AppContext* context = self.resolve_app_context()!;
	AdapterNodeId[] out = alloc::new_array(allocator, AdapterNodeId, (usz)context.adapters.len());
	foreach (i, slot : context.adapters) out[i] = { slot.id, slot.context.tree.get_state().root_id() };
	return out;
}

<* Rust: `PlatformRoot::toolkit_name`. @return? DEFUNCT *>
fn String? PlatformRoot.toolkit_name(&self, Allocator allocator) => self.resolve_app_context()!.toolkit_name.copy(allocator);

<* Rust: `PlatformRoot::toolkit_version`. @return? DEFUNCT *>
fn String? PlatformRoot.toolkit_version(&self, Allocator allocator) => self.resolve_app_context()!.toolkit_version.copy(allocator);

<* The id the registry gave the application (-1: none). Rust: `PlatformRoot::id`. @return? DEFUNCT *>
fn int? PlatformRoot.id(&self)
{
	AppContext* context = self.resolve_app_context()!;
	return context.has_id ? context.id : -1;
}

<* Rust: `PlatformRoot::set_id`. @return? DEFUNCT *>
fn void? PlatformRoot.set_id(&self, int id)
{
	AppContext* context = self.resolve_app_context()!;
	context.has_id = true;
	context.id = id;
}

<*
 Every exposed object of every window, depth first with the window roots first (`map_descendant_cache_nodes`
 collected into a slice). The slice and the strings are allocated with `allocator`: free them with
 `free_cache_nodes`. @return? DEFUNCT, INDEX_OUT_OF_RANGE, TOO_MANY_CHILDREN
*>
fn CacheNode[]? PlatformRoot.descendant_cache_nodes(&self, Allocator allocator)
{
	CacheNodeCollector collector = { .allocator = allocator };
	collector.results.init(allocator);
	if (catch err = self.map_descendant_cache_nodes(fn (node, user) {
		CacheNodeCollector* c = user;
		CacheNode copy = *node;
		copy.name = node.name.len ? node.name.copy(c.allocator) : "";
		copy.description = node.description.len ? node.description.copy(c.allocator) : "";
		c.results.push(copy);
	}, &collector))
	{
		free_cache_nodes(allocator, collector.results.array_view());
		return err~;
	}
	return collector.results.array_view();
}

struct CacheNodeCollector @private
{
	List{CacheNode} results;
	Allocator allocator;
}

<* Free cache nodes made with `allocator` (their strings and the slice). *>
fn void free_cache_nodes(Allocator allocator, CacheNode[] nodes)
{
	foreach (&node : nodes)
	{
		if (node.name.len) node.name.free(allocator);
		if (node.description.len) node.description.free(allocator);
	}
	if (nodes.ptr) alloc::free(allocator, nodes.ptr);
}

<* Constructors of `PlatformRoot`. *>
module accesskit_atspi_common::platform_root @feat(LINUX);
import accesskit_atspi_common;

<* The application object of `app_context` (borrowed, must outlive it). Rust: `PlatformRoot::new`. *>
fn PlatformRoot new(AppContext* app_context) => { app_context };
