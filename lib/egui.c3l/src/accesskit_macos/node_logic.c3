<*
 accesskit_macos: the platform-independent part of node.rs (and filters.rs): the role and subrole mapping, the
 `NodeWrapper` that decides what NSAccessibility sees (title, label, value), and the logic behind every
 NSAccessibility method of `PlatformNode` (what it returns, which `ActionRequest` it sends, which selectors are
 allowed). The Objective-C class that answers AppKit (node.c3) only converts these results to Cocoa objects.

 C3: the AppKit constants (`NSAccessibilityButtonRole`, ...) are their string values here ("AXButton", ...), so this
 file builds and is unit tested on every OS (feature ACCESSKIT_MACOS_LOGIC; it is always part of a macOS build).
 Rust's `Option` results are optionals failing with NOT_FOUND.
*>
module accesskit_macos @feat(MACOS | ACCESSKIT_MACOS_LOGIC);
import accesskit, accesskit_consumer, std::collections::list;

alias NodeRef @local = accesskit_consumer::NodeRef;
alias FilterResult @local = accesskit_consumer::FilterResult;
alias Role @local = accesskit::Role;
alias Action @local = accesskit::Action;
alias ActionData @local = accesskit::ActionData;
alias ActionRequest @local = accesskit::ActionRequest;
alias ActionHandler @local = accesskit::ActionHandler;
alias TextSelection @local = accesskit::TextSelection;
alias Toggled @local = accesskit::Toggled;

<* The AppKit action name of `Action::ScrollIntoView` (Rust: `SCROLL_TO_VISIBLE_ACTION`). *>
const String SCROLL_TO_VISIBLE_ACTION = "AXScrollToVisible";

// ---------------------------------------------------------------------------------------------------------------------
// filters.rs

<* The filter of the macOS adapter (Rust: `filters::filter`, which is `accesskit_consumer::common_filter`). *>
fn FilterResult filter(NodeRef* node, void* user = null) => accesskit_consumer::common_filter(node, user);

// ---------------------------------------------------------------------------------------------------------------------
// NSAccessibilityRole / NSAccessibilitySubrole values

<* NSAccessibility role values (the strings behind AppKit's `NSAccessibility*Role` constants). *>
const String ROLE_UNKNOWN = "AXUnknown";
const String ROLE_CELL = "AXCell";
const String ROLE_STATIC_TEXT = "AXStaticText";
const String ROLE_IMAGE = "AXImage";
const String ROLE_LINK = "AXLink";
const String ROLE_ROW = "AXRow";
const String ROLE_GROUP = "AXGroup";
const String ROLE_MENU_ITEM = "AXMenuItem";
const String ROLE_CHECK_BOX = "AXCheckBox";
const String ROLE_RADIO_BUTTON = "AXRadioButton";
const String ROLE_TEXT_FIELD = "AXTextField";
const String ROLE_BUTTON = "AXButton";
const String ROLE_LIST = "AXList";
const String ROLE_TABLE = "AXTable";
const String ROLE_MENU = "AXMenu";
const String ROLE_TEXT_AREA = "AXTextArea";
const String ROLE_WINDOW = "AXWindow";
const String ROLE_COLOR_WELL = "AXColorWell";
const String ROLE_POP_UP_BUTTON = "AXPopUpButton";
const String ROLE_COMBO_BOX = "AXComboBox";
const String ROLE_MENU_BAR = "AXMenuBar";
const String ROLE_LEVEL_INDICATOR = "AXLevelIndicator";
const String ROLE_PROGRESS_INDICATOR = "AXProgressIndicator";
const String ROLE_RADIO_GROUP = "AXRadioGroup";
const String ROLE_SCROLL_BAR = "AXScrollBar";
const String ROLE_SLIDER = "AXSlider";
const String ROLE_INCREMENTOR = "AXIncrementor";
const String ROLE_SPLITTER = "AXSplitter";
const String ROLE_TAB_GROUP = "AXTabGroup";
const String ROLE_TOOLBAR = "AXToolbar";
const String ROLE_OUTLINE = "AXOutline";

<* NSAccessibility subrole values used by `ns_sub_role` (AppKit's `NSAccessibility*Subrole` constants). *>
const String SUBROLE_DIALOG = "AXDialog";
const String SUBROLE_TOGGLE = "AXToggle";
const String SUBROLE_SECURE_TEXT_FIELD = "AXSecureTextField";
const String SUBROLE_SEARCH_FIELD = "AXSearchField";
const String SUBROLE_SWITCH = "AXSwitch";
const String SUBROLE_TAB_BUTTON = "AXTabButton";
const String SUBROLE_OUTLINE_ROW = "AXOutlineRow";

<* The NSAccessibilityRole of a node (Rust: `node::ns_role`). *>
fn String ns_role(NodeRef* node)
{
	Role role = node.role();
	// TODO: Handle special cases.
	switch (role)
	{
		case UNKNOWN: return ROLE_UNKNOWN;
		case TEXT_RUN: return ROLE_UNKNOWN;
		case CELL:
		case GRID_CELL: return ROLE_CELL;
		case LABEL: return ROLE_STATIC_TEXT;
		case IMAGE: return ROLE_IMAGE;
		case LINK: return ROLE_LINK;
		case ROW: return ROLE_ROW;
		case LIST_ITEM: return ROLE_GROUP;
		case LIST_MARKER: return "AXListMarker";
		case TREE_ITEM: return ROLE_ROW;
		case LIST_BOX_OPTION: return ROLE_STATIC_TEXT;
		case MENU_ITEM: return ROLE_MENU_ITEM;
		case MENU_LIST_OPTION: return ROLE_MENU_ITEM;
		case PARAGRAPH: return ROLE_GROUP;
		case GENERIC_CONTAINER: return ROLE_UNKNOWN;
		case CHECK_BOX: return ROLE_CHECK_BOX;
		case RADIO_BUTTON: return ROLE_RADIO_BUTTON;
		case TEXT_INPUT:
		case SEARCH_INPUT:
		case EMAIL_INPUT:
		case NUMBER_INPUT:
		case PASSWORD_INPUT:
		case PHONE_NUMBER_INPUT:
		case URL_INPUT: return ROLE_TEXT_FIELD;
		case BUTTON: return @ok(node.toggled()) ? ROLE_CHECK_BOX : ROLE_BUTTON;
		case DEFAULT_BUTTON: return ROLE_BUTTON;
		case PANE: return ROLE_UNKNOWN;
		case ROW_HEADER: return ROLE_CELL;
		case COLUMN_HEADER: return ROLE_CELL;
		case ROW_GROUP: return ROLE_GROUP;
		case LIST: return ROLE_LIST;
		case TABLE: return ROLE_TABLE;
		case LAYOUT_TABLE_CELL: return ROLE_GROUP;
		case LAYOUT_TABLE_ROW: return ROLE_GROUP;
		case LAYOUT_TABLE: return ROLE_GROUP;
		case SWITCH: return ROLE_CHECK_BOX;
		case MENU: return ROLE_MENU;
		case MULTILINE_TEXT_INPUT: return ROLE_TEXT_AREA;
		case DATE_INPUT:
		case DATE_TIME_INPUT:
		case WEEK_INPUT:
		case MONTH_INPUT: return "AXDateField";
		case TIME_INPUT: return "AXTimeField";
		case ABBR: return ROLE_GROUP;
		case ALERT: return ROLE_GROUP;
		case ALERT_DIALOG: return ROLE_WINDOW;
		case APPLICATION: return ROLE_GROUP;
		case ARTICLE: return ROLE_GROUP;
		case AUDIO: return ROLE_GROUP;
		case BANNER: return ROLE_GROUP;
		case BLOCKQUOTE: return ROLE_GROUP;
		case CANVAS: return ROLE_IMAGE;
		case CAPTION: return ROLE_GROUP;
		case CARET: return ROLE_UNKNOWN;
		case CODE: return ROLE_GROUP;
		case COLOR_WELL: return ROLE_COLOR_WELL;
		case COMBO_BOX: return ROLE_POP_UP_BUTTON;
		case EDITABLE_COMBO_BOX: return ROLE_COMBO_BOX;
		case COMPLEMENTARY: return ROLE_GROUP;
		case COMMENT: return ROLE_GROUP;
		case CONTENT_DELETION: return ROLE_GROUP;
		case CONTENT_INSERTION: return ROLE_GROUP;
		case CONTENT_INFO: return ROLE_GROUP;
		case DEFINITION: return ROLE_GROUP;
		case DESCRIPTION_LIST: return ROLE_LIST;
		case DETAILS: return ROLE_GROUP;
		case DIALOG: return ROLE_WINDOW;
		case DISCLOSURE_TRIANGLE: return ROLE_BUTTON;
		case DOCUMENT: return ROLE_GROUP;
		case EMBEDDED_OBJECT: return ROLE_GROUP;
		case EMPHASIS: return ROLE_GROUP;
		case FEED: return ROLE_UNKNOWN;
		case FIGURE_CAPTION: return ROLE_GROUP;
		case FIGURE: return ROLE_GROUP;
		case FOOTER: return ROLE_GROUP;
		case FORM: return ROLE_GROUP;
		case GRID: return ROLE_TABLE;
		case GROUP: return ROLE_GROUP;
		case HEADER: return ROLE_GROUP;
		case HEADING: return "Heading";
		case IFRAME: return ROLE_GROUP;
		case IFRAME_PRESENTATIONAL: return ROLE_GROUP;
		case IME_CANDIDATE: return ROLE_UNKNOWN;
		case KEYBOARD: return ROLE_UNKNOWN;
		case LEGEND: return ROLE_GROUP;
		case LINE_BREAK: return ROLE_GROUP;
		case LIST_BOX: return ROLE_LIST;
		case LOG: return ROLE_GROUP;
		case MAIN: return ROLE_GROUP;
		case MARK: return ROLE_GROUP;
		case MARQUEE: return ROLE_GROUP;
		case MATH: return ROLE_GROUP;
		case MENU_BAR: return ROLE_MENU_BAR;
		case MENU_ITEM_CHECK_BOX: return ROLE_MENU_ITEM;
		case MENU_ITEM_RADIO: return ROLE_MENU_ITEM;
		case MENU_LIST_POPUP: return ROLE_MENU;
		case METER: return ROLE_LEVEL_INDICATOR;
		case NAVIGATION: return ROLE_GROUP;
		case NOTE: return ROLE_GROUP;
		case PLUGIN_OBJECT: return ROLE_GROUP;
		case PROGRESS_INDICATOR: return ROLE_PROGRESS_INDICATOR;
		case RADIO_GROUP: return ROLE_RADIO_GROUP;
		case REGION: return ROLE_GROUP;
		case ROOT_WEB_AREA: return "AXWebArea";
		case RUBY: return ROLE_GROUP;
		case RUBY_ANNOTATION: return ROLE_UNKNOWN;
		case SCROLL_BAR: return ROLE_SCROLL_BAR;
		case SCROLL_VIEW: return ROLE_UNKNOWN;
		case SEARCH: return ROLE_GROUP;
		case SECTION: return ROLE_GROUP;
		case SECTION_FOOTER: return ROLE_GROUP;
		case SECTION_HEADER: return ROLE_GROUP;
		case SLIDER: return ROLE_SLIDER;
		case SPIN_BUTTON: return ROLE_INCREMENTOR;
		case SPLITTER: return ROLE_SPLITTER;
		case STATUS: return ROLE_GROUP;
		case STRONG: return ROLE_GROUP;
		case SUGGESTION: return ROLE_GROUP;
		case SVG_ROOT: return ROLE_GROUP;
		case TAB: return ROLE_RADIO_BUTTON;
		case TAB_LIST: return ROLE_TAB_GROUP;
		case TAB_PANEL: return ROLE_GROUP;
		case TERM: return ROLE_GROUP;
		case TIME: return ROLE_GROUP;
		case TIMER: return ROLE_GROUP;
		case TITLE_BAR: return ROLE_STATIC_TEXT;
		case TOOLBAR: return ROLE_TOOLBAR;
		case TOOLTIP: return ROLE_GROUP;
		case TREE: return ROLE_OUTLINE;
		case TREE_GRID: return ROLE_TABLE;
		case VIDEO: return ROLE_GROUP;
		case WEB_VIEW: return ROLE_UNKNOWN;
		// Use the group role for Role::Window, since the NSWindow
		// provides the top-level accessibility object for the window.
		case WINDOW: return ROLE_GROUP;
		case PDF_ACTIONABLE_HIGHLIGHT: return ROLE_BUTTON;
		case PDF_ROOT: return ROLE_GROUP;
		case GRAPHICS_DOCUMENT: return ROLE_GROUP;
		case GRAPHICS_OBJECT: return ROLE_GROUP;
		case GRAPHICS_SYMBOL: return ROLE_IMAGE;
		case DOC_ABSTRACT: return ROLE_GROUP;
		case DOC_ACKNOWLEDGEMENTS: return ROLE_GROUP;
		case DOC_AFTERWORD: return ROLE_GROUP;
		case DOC_APPENDIX: return ROLE_GROUP;
		case DOC_BACK_LINK: return ROLE_LINK;
		case DOC_BIBLIO_ENTRY: return ROLE_GROUP;
		case DOC_BIBLIOGRAPHY: return ROLE_GROUP;
		case DOC_BIBLIO_REF: return ROLE_GROUP;
		case DOC_CHAPTER: return ROLE_GROUP;
		case DOC_COLOPHON: return ROLE_GROUP;
		case DOC_CONCLUSION: return ROLE_GROUP;
		case DOC_COVER: return ROLE_IMAGE;
		case DOC_CREDIT: return ROLE_GROUP;
		case DOC_CREDITS: return ROLE_GROUP;
		case DOC_DEDICATION: return ROLE_GROUP;
		case DOC_ENDNOTE: return ROLE_GROUP;
		case DOC_ENDNOTES: return ROLE_GROUP;
		case DOC_EPIGRAPH: return ROLE_GROUP;
		case DOC_EPILOGUE: return ROLE_GROUP;
		case DOC_ERRATA: return ROLE_GROUP;
		case DOC_EXAMPLE: return ROLE_GROUP;
		case DOC_FOOTNOTE: return ROLE_GROUP;
		case DOC_FOREWORD: return ROLE_GROUP;
		case DOC_GLOSSARY: return ROLE_GROUP;
		case DOC_GLOSS_REF: return ROLE_LINK;
		case DOC_INDEX: return ROLE_GROUP;
		case DOC_INTRODUCTION: return ROLE_GROUP;
		case DOC_NOTE_REF: return ROLE_LINK;
		case DOC_NOTICE: return ROLE_GROUP;
		case DOC_PAGE_BREAK: return ROLE_SPLITTER;
		case DOC_PAGE_FOOTER: return ROLE_GROUP;
		case DOC_PAGE_HEADER: return ROLE_GROUP;
		case DOC_PAGE_LIST: return ROLE_GROUP;
		case DOC_PART: return ROLE_GROUP;
		case DOC_PREFACE: return ROLE_GROUP;
		case DOC_PROLOGUE: return ROLE_GROUP;
		case DOC_PULLQUOTE: return ROLE_GROUP;
		case DOC_QNA: return ROLE_GROUP;
		case DOC_SUBTITLE: return "AXHeading";
		case DOC_TIP: return ROLE_GROUP;
		case DOC_TOC: return ROLE_GROUP;
		case LIST_GRID: return ROLE_UNKNOWN;
		case TERMINAL: return ROLE_TEXT_AREA;
	}
}

<* Roles whose label is exposed as the NSAccessibility value instead of the title (Rust: `label_is_exposed_in_value`). *>
fn bool label_is_exposed_in_value(Role role)
{
	switch (role)
	{
		case LABEL:
		case LIST_BOX_OPTION:
		case LIST_MARKER:
		case MENU_LIST_OPTION:
		case TITLE_BAR:
			return true;
		default:
			return false;
	}
}

<*
 The NSAccessibilitySubrole of a node (Rust: `node::ns_sub_role`).
 @return? NOT_FOUND : "the node has no subrole (Rust: `None`)"
*>
fn String? ns_sub_role(NodeRef* node)
{
	switch (node.role())
	{
		case ALERT: return "AXApplicationAlert";
		case ALERT_DIALOG: return SUBROLE_DIALOG;
		case APPLICATION: return "AXWebApplication";
		case ARTICLE: return "AXDocumentArticle";
		case BANNER: return "AXLandmarkBanner";
		case BUTTON:
			if (@ok(node.toggled())) return SUBROLE_TOGGLE;
			return NOT_FOUND~;
		case CODE: return "AXCodeStyleGroup";
		case COMPLEMENTARY: return "AXLandmarkComplementary";
		case CONTENT_DELETION: return "AXDeleteStyleGroup";
		case CONTENT_INSERTION: return "AXInsertStyleGroup";
		case CONTENT_INFO: return "AXLandmarkContentInfo";
		case DEFINITION: return "AXDefinition";
		case DIALOG: return SUBROLE_DIALOG;
		case DOCUMENT: return "AXDocument";
		case EMPHASIS: return "AXEmphasisStyleGroup";
		case FEED: return "AXApplicationGroup";
		case FOOTER: return "AXLandmarkContentInfo";
		case FORM: return "AXLandmarkForm";
		case GRAPHICS_DOCUMENT: return "AXDocument";
		case GROUP: return "AXApplicationGroup";
		case HEADER: return "AXLandmarkBanner";
		case LOG: return "AXApplicationLog";
		case MAIN: return "AXLandmarkMain";
		case MARQUEE: return "AXApplicationMarquee";
		case MATH: return "AXDocumentMath";
		case METER: return "AXMeter";
		case NAVIGATION: return "AXLandmarkNavigation";
		case NOTE: return "AXDocumentNote";
		case PASSWORD_INPUT: return SUBROLE_SECURE_TEXT_FIELD;
		case REGION: return "AXLandmarkRegion";
		case SEARCH: return "AXLandmarkSearch";
		case SEARCH_INPUT: return SUBROLE_SEARCH_FIELD;
		case SECTION_FOOTER: return "AXSectionFooter";
		case SECTION_HEADER: return "AXSectionHeader";
		case STATUS: return "AXApplicationStatus";
		case STRONG: return "AXStrongStyleGroup";
		case SWITCH: return SUBROLE_SWITCH;
		case TAB: return SUBROLE_TAB_BUTTON;
		case TAB_PANEL: return "AXTabPanel";
		case TERM: return "AXTerm";
		case TIME: return "AXTimeGroup";
		case TIMER: return "AXApplicationTimer";
		case TREE_ITEM: return SUBROLE_OUTLINE_ROW;
		case TOOLTIP: return "AXUserInterfaceTooltip";
		default: return NOT_FOUND~;
	}
}

<* Can the node be the focused NSAccessibility element? (Rust: `node::can_be_focused`) *>
fn bool can_be_focused(NodeRef* node) => filter(node) == INCLUDE && node.role() != WINDOW;

// ---------------------------------------------------------------------------------------------------------------------
// Value

<* The kind of a `Value`. *>
enum ValueKind : char
{
	BOOL,
	NUMBER,
	STRING,
}

<*
 The NSAccessibility value of a node (Rust: `node::Value`). `string` is owned by whoever asked for the value (see
 `NodeWrapper.value`).
*>
struct Value
{
	ValueKind kind;
	bool bool_value;   // BOOL
	double number;     // NUMBER
	String string;     // STRING
}

<* Rust: `#[derive(PartialEq)] for Value`. *>
fn bool Value.eq(self, Value other) @operator(==)
{
	if (self.kind != other.kind) return false;
	switch (self.kind)
	{
		case BOOL: return self.bool_value == other.bool_value;
		case NUMBER: return self.number == other.number;
		case STRING: return self.string == other.string;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// NodeWrapper

<* A node seen the way the macOS adapter exposes it (Rust: `node::NodeWrapper`). *>
struct NodeWrapper
{
	NodeRef* node;
}

fn bool NodeWrapper.is_root(&self) => self.node.is_root();

<*
 The NSAccessibility title (allocated with `allocator`). Rust: `NodeWrapper::title`.
 @return? NOT_FOUND
*>
fn String? NodeWrapper.title(&self, Allocator allocator = tmem)
{
	if (self.is_root() && self.node.role() == WINDOW)
	{
		// If the group element that we expose for the top-level window
		// includes a title, VoiceOver behavior is broken.
		return NOT_FOUND~;
	}
	if (label_is_exposed_in_value(self.node.role())) return NOT_FOUND~;
	return self.node.label(allocator) ?? NOT_FOUND~;
}

<*
 The label as announced (the value of a `LABEL`), allocated with `allocator`. Rust: `NodeWrapper::label`.
 @return? NOT_FOUND
*>
fn String? NodeWrapper.label(&self, Allocator allocator = tmem)
{
	if (self.node.label_comes_from_value()) return self.node.value(allocator) ?? NOT_FOUND~;
	return self.node.label(allocator) ?? NOT_FOUND~;
}

<*
 Rust: `NodeWrapper::description` (borrowed from the node).
 @return? NOT_FOUND
*>
fn String? NodeWrapper.description(&self) => self.node.description() ?? NOT_FOUND~;

<*
 Rust: `NodeWrapper::placeholder` (borrowed from the node).
 @return? NOT_FOUND
*>
fn String? NodeWrapper.placeholder(&self) => self.node.placeholder() ?? NOT_FOUND~;

<*
 The NSAccessibility value; a STRING value is allocated with `allocator`. Rust: `NodeWrapper::value`.
 @return? NOT_FOUND
*>
fn Value? NodeWrapper.value(&self, Allocator allocator = tmem)
{
	if (try toggled = self.node.toggled()) return { .kind = BOOL, .bool_value = toggled != Toggled.FALSE };
	if (self.node.role() == TAB)
	{
		// On Mac, tabs are exposed as radio buttons, and are treated as checkable.
		// Also, `Node::is_selected` is mapped to checked via `accessibilityValue`.
		return { .kind = BOOL, .bool_value = self.node.is_selected() ?? false };
	}
	if (label_is_exposed_in_value(self.node.role()))
	{
		if (try label = self.node.label(allocator)) return { .kind = STRING, .string = label };
	}
	if (try value = self.node.value(allocator)) return { .kind = STRING, .string = value };
	if (try number = self.node.numeric_value()) return { .kind = NUMBER, .number = number };
	return NOT_FOUND~;
}

<* Rust: `NodeWrapper::supports_text_ranges`. *>
fn bool NodeWrapper.supports_text_ranges(&self) => self.node.supports_text_ranges();

<*
 Rust: `NodeWrapper::raw_text_selection`.
 @return? NOT_FOUND
*>
fn TextSelection? NodeWrapper.raw_text_selection(&self) => self.node.raw_text_selection() ?? NOT_FOUND~;

<* Rust: `NodeWrapper::is_container_with_selectable_children` (a tab list is not one on macOS). *>
fn bool NodeWrapper.is_container_with_selectable_children(&self)
	=> self.node.is_container_with_selectable_children() && self.node.role() != TAB_LIST;

<* Rust: `NodeWrapper::is_item_like` (a tab is a radio button on macOS, not an item). *>
fn bool NodeWrapper.is_item_like(&self) => self.node.is_item_like() && self.node.role() != TAB;

// ---------------------------------------------------------------------------------------------------------------------
// The answers of PlatformNode's NSAccessibility methods (Rust: the bodies of the `declare_class!` methods)

<* `isAccessibilityElement`. *>
fn bool is_accessibility_element(NodeRef* node) => filter(node) == INCLUDE;

<* `isAccessibilityFocused`. *>
fn bool is_accessibility_focused(NodeRef* node) => node.is_focused() && can_be_focused(node);

<* `isAccessibilityEnabled`. *>
fn bool is_accessibility_enabled(NodeRef* node) => !node.is_disabled();

<* `isAccessibilityRequired`. *>
fn bool is_accessibility_required(NodeRef* node) => node.is_required();

<* `isAccessibilityModal`. *>
fn bool is_accessibility_modal(NodeRef* node) => node.is_modal();

<* `isAccessibilitySelected`. *>
fn bool is_accessibility_selected(NodeRef* node)
{
	NodeWrapper wrapper = { node };
	return wrapper.is_item_like() && node.is_selectable() && (node.is_selected() ?? false);
}

<* NSAccessibilityOrientation values. *>
const long NS_ORIENTATION_UNKNOWN = 0;
const long NS_ORIENTATION_VERTICAL = 1;
const long NS_ORIENTATION_HORIZONTAL = 2;

<* `accessibilityOrientation` (an NSAccessibilityOrientation). *>
fn long ns_orientation(NodeRef* node)
{
	if (try orientation = node.orientation())
	{
		switch (orientation)
		{
			case HORIZONTAL: return NS_ORIENTATION_HORIZONTAL;
			case VERTICAL: return NS_ORIENTATION_VERTICAL;
		}
	}
	return NS_ORIENTATION_UNKNOWN;
}

<*
 `accessibilityURL`: the node's URL, if its role has one (borrowed from the node).
 @return? NOT_FOUND
*>
fn String? url(NodeRef* node)
{
	if (!node.supports_url()) return NOT_FOUND~;
	return node.url() ?? NOT_FOUND~;
}

<*
 `accessibilitySelectedChildren` / `accessibilitySelectedRows`: the selected items of a container with selectable
 children (collected with `allocator`).
 @return? NOT_FOUND : "the node is not such a container (Rust: `None`)"
*>
fn NodeRef[]? selected_items(NodeRef* node, Allocator allocator = tmem)
{
	NodeWrapper wrapper = { node };
	if (!wrapper.is_container_with_selectable_children()) return NOT_FOUND~;
	List{NodeRef} out;
	out.init(allocator);
	@pool()
	{
		foreach (item : node.items(&filter, null, tmem))
		{
			if (item.is_selected() ?? false) out.push(item);
		}
	};
	return out.array_view();
}

<*
 `accessibilityRows`: the items of a container with selectable children (collected with `allocator`).
 @return? NOT_FOUND : "the node is not such a container (Rust: `None`)"
*>
fn NodeRef[]? rows(NodeRef* node, Allocator allocator = tmem)
{
	NodeWrapper wrapper = { node };
	if (!wrapper.is_container_with_selectable_children()) return NOT_FOUND~;
	return node.items(&filter, null, allocator);
}

<*
 `accessibilityLinkedUIElements`: the included nodes this node controls (collected with `allocator`).
 @return? NOT_FOUND : "there are none (Rust: `None`)"
*>
fn NodeRef[]? linked_ui_elements(NodeRef* node, Allocator allocator = tmem)
{
	List{NodeRef} out;
	out.init(allocator);
	@pool()
	{
		foreach (controlled : node.controls(tmem))
		{
			if (filter(&controlled) == INCLUDE) out.push(controlled);
		}
	};
	if (!out.len())
	{
		out.free();
		return NOT_FOUND~;
	}
	return out.array_view();
}

<*
 `accessibilityTabs`: the tabs of a tab list (collected with `allocator`).
 @return? NOT_FOUND : "the node is not a tab list (Rust: `None`)"
*>
fn NodeRef[]? tabs(NodeRef* node, Allocator allocator = tmem)
{
	if (node.role() != TAB_LIST) return NOT_FOUND~;
	List{NodeRef} out;
	out.init(allocator);
	@pool()
	{
		foreach (child : node.filtered_children(&filter, null, tmem))
		{
			if (child.role() == TAB) out.push(child);
		}
	};
	return out.array_view();
}

<* `accessibilityActionNames`: does the node list `SCROLL_TO_VISIBLE_ACTION`? (the only legacy action exposed) *>
fn bool has_scroll_to_visible_action(NodeRef* node) => node.supports_action(SCROLL_INTO_VIEW, &filter);

<*
 `accessibilityAttributeValue:`: the braille label, braille role description or HTML id asked for by `attribute`
 (borrowed from the node).
 @return? NOT_FOUND
*>
fn String? attribute_value(NodeRef* node, String attribute)
{
	if (attribute == "AXBrailleLabel" && node.has_braille_label()) return node.braille_label();
	if (attribute == "AXBrailleRoleDescription" && node.has_braille_role_description()) return node.braille_role_description();
	if (attribute == "AXDOMIdentifier" && node.has_html_id()) return node.html_id();
	return NOT_FOUND~;
}

<* Can the node be picked / selected (`accessibilityPerformPick`, `setAccessibilitySelected:`)? *>
fn bool is_pickable(NodeRef* node) @local
{
	NodeWrapper wrapper = { node };
	return node.is_clickable(&filter) && wrapper.is_item_like() && node.is_selectable();
}

<*
 `isAccessibilitySelectorAllowed:`: which NSAccessibility methods apply to the node, by selector name.
 We discovered through experimentation that when mixing the newer NSAccessibility protocols with the older informal
 protocol, the platform uses both protocols to discover which actions are available and then perform actions.
*>
fn bool is_selector_allowed(NodeRef* node, String selector)
{
	switch (selector)
	{
		case "setAccessibilityFocused:": return node.is_focusable(&filter);
		case "accessibilityPerformPress": return node.is_clickable(&filter);
		case "accessibilityPerformIncrement": return node.supports_increment(&filter);
		case "accessibilityPerformDecrement": return node.supports_decrement(&filter);
		case "accessibilityNumberOfCharacters":
		case "accessibilitySelectedText":
		case "accessibilitySelectedTextRange":
		case "accessibilityInsertionPointLineNumber":
		case "accessibilityRangeForLine:":
		case "accessibilityRangeForPosition:":
		case "accessibilityStringForRange:":
		case "accessibilityAttributedStringForRange:":
		case "accessibilityFrameForRange:":
		case "accessibilityLineForIndex:":
		case "accessibilityRangeForIndex:":
		case "accessibilityStyleRangeForIndex:":
		case "setAccessibilitySelectedTextRange:":
			return node.supports_text_ranges();
		case "setAccessibilityValue:":
			return (node.supports_text_ranges() && !node.is_read_only()) || node.supports_action(SET_VALUE, &filter);
		case "isAccessibilitySelected":
			NodeWrapper wrapper = { node };
			return wrapper.is_item_like();
		case "accessibilityRows":
		case "accessibilitySelectedRows":
			NodeWrapper wrapper = { node };
			return wrapper.is_container_with_selectable_children();
		case "setAccessibilitySelected:":
		case "accessibilityPerformPick":
			return is_pickable(node);
		case "accessibilityTabs": return node.role() == TAB_LIST;
		case "isAccessibilityModal": return node.is_dialog();
		case "accessibilityAttributeValue:":
			return node.has_braille_label() || node.has_braille_role_description() || node.has_html_id();
		case "accessibilityURL": return node.supports_url();
		case "accessibilityParent":
		case "accessibilityChildren":
		case "accessibilityChildrenInNavigationOrder":
		case "accessibilitySelectedChildren":
		case "accessibilityFrame":
		case "accessibilityRole":
		case "accessibilitySubrole":
		case "isAccessibilityEnabled":
		case "accessibilityWindow":
		case "accessibilityTopLevelUIElement":
		case "accessibilityLinkedUIElements":
		case "accessibilityRoleDescription":
		case "accessibilityIdentifier":
		case "accessibilityTitle":
		case "accessibilityHelp":
		case "accessibilityPlaceholderValue":
		case "accessibilityValue":
		case "accessibilityMinValue":
		case "accessibilityMaxValue":
		case "isAccessibilityRequired":
		case "accessibilityOrientation":
		case "isAccessibilityElement":
		case "isAccessibilityFocused":
		case "accessibilityNotifiesWhenDestroyed":
		case "isAccessibilitySelectorAllowed:":
		case "accessibilityActionNames":
		case "accessibilityPerformAction:":
			return true;
		default:
			return false;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Actions: what PlatformNode's NSAccessibility setters and `accessibilityPerform*` methods send to the app

<* Send `action` (with `data`, if not null) for `node` to `handler` (Rust: `context.do_action(ActionRequest { .. })`). *>
fn void request_action(NodeRef* node, ActionHandler handler, Action action, ActionData* data = null)
{
	if (!handler) return;
	if (try location = node.tree_state.locate_node(node.full_id()))
	{
		ActionRequest request = { .action = action, .target_tree = location.tree_id, .target_node = location.node_id };
		if (data)
		{
			request.has_data = true;
			request.data = *data;
		}
		handler.do_action(&request);
	}
}

<* `accessibilityPerformPress`: click the node if it is clickable; returns whether it is. *>
fn bool perform_press(NodeRef* node, ActionHandler handler)
{
	bool clickable = node.is_clickable(&filter);
	if (clickable) request_action(node, handler, CLICK);
	return clickable;
}

<* `accessibilityPerformIncrement`; returns whether the node supports it. *>
fn bool perform_increment(NodeRef* node, ActionHandler handler)
{
	bool supports_increment = node.supports_increment(&filter);
	if (supports_increment) request_action(node, handler, INCREMENT);
	return supports_increment;
}

<* `accessibilityPerformDecrement`; returns whether the node supports it. *>
fn bool perform_decrement(NodeRef* node, ActionHandler handler)
{
	bool supports_decrement = node.supports_decrement(&filter);
	if (supports_decrement) request_action(node, handler, DECREMENT);
	return supports_decrement;
}

<* `accessibilityPerformPick`: click a selectable item; returns whether it is one. *>
fn bool perform_pick(NodeRef* node, ActionHandler handler)
{
	bool selectable = is_pickable(node);
	if (selectable) request_action(node, handler, CLICK);
	return selectable;
}

<* `setAccessibilityFocused:`: focus the node, or (unfocusing) the root, if focusable. *>
fn void set_focused(NodeRef* node, bool focused, ActionHandler handler)
{
	if (focused)
	{
		if (node.is_focusable(&filter)) request_action(node, handler, FOCUS);
		return;
	}
	NodeRef root = node.tree_state.root_node();
	if (root.is_focusable(&filter)) request_action(&root, handler, FOCUS);
}

<* `setAccessibilitySelected:`: click a selectable item whose selection differs from `selected`. *>
fn void set_selected(NodeRef* node, bool selected, ActionHandler handler)
{
	if (!is_pickable(node)) return;
	if (try is_selected = node.is_selected())
	{
		if (is_selected == selected) return;
	}
	request_action(node, handler, CLICK);
}

<* `setAccessibilityValue:` with an NSString (the string is borrowed for the call). *>
fn void set_string_value(NodeRef* node, String value, ActionHandler handler)
{
	ActionData data = action_data::value(value);
	request_action(node, handler, SET_VALUE, &data);
}

<* `setAccessibilityValue:` with an NSNumber. *>
fn void set_numeric_value(NodeRef* node, double value, ActionHandler handler)
{
	ActionData data = action_data::numeric_value(value);
	request_action(node, handler, SET_VALUE, &data);
}

<* `accessibilityPerformAction:`: only `SCROLL_TO_VISIBLE_ACTION` is handled here. *>
fn void perform_action(NodeRef* node, String action, ActionHandler handler)
{
	if (action == SCROLL_TO_VISIBLE_ACTION) request_action(node, handler, SCROLL_INTO_VIEW);
}
