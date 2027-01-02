<*
 The UIA providers of the Windows adapter (Rust: node.rs). Derived from Chromium's accessibility abstraction.

 `NodeWrapper` maps an AccessKit node to UIA: control type, ARIA role, the property values (as VARIANTs) and which
 control patterns it supports. `PlatformNode` is the COM object UIA talks to: one per node (cached by the `Context`),
 implementing IRawElementProviderSimple, IRawElementProviderFragment, IRawElementProviderFragmentRoot and the control
 patterns IToggleProvider, IInvokeProvider, IValueProvider, IRangeValueProvider, IScrollItemProvider,
 ISelectionItemProvider, ISelectionProvider, IExpandCollapseProvider, IWindowProvider and ITextProvider.

 C3: Rust's `#[implement(...)]` builds the COM object; here it is hand written, like C++ multiple inheritance: the
 object starts with one vtable pointer per interface (`PlatformNode.vtbls`), an interface pointer is the address of
 its slot, and every method finds the object by subtracting the slot's offset. All interfaces share one atomic
 reference count. The provider is free threaded (`ProviderOptions_ServerSideProvider`, no COM threading): UIA calls it
 from its own threads, so every method takes the context's lock.

 The text pattern (ITextProvider / ITextRangeProvider, Rust: text.rs) is in text.c3.
*>
module accesskit_windows @feat(WIN32);
import accesskit, accesskit_consumer, accesskit_windows::ffi, std::atomic, std::collections::list;

alias FilterResult @local = accesskit_consumer::FilterResult;
alias TreeState @local = accesskit_consumer::TreeState;
alias FullNodeId @local = accesskit_consumer::FullNodeId;

<* The node filter of the adapter. Rust: `filters::filter` (`accesskit_consumer::common_filter`). *>
fn FilterResult filter(NodeRef* node, void* user = null) => accesskit_consumer::common_filter(node, user);
<* Rust: `filters::filter_with_root_exception`. *>
fn FilterResult filter_with_root_exception(NodeRef* node, void* user = null) => accesskit_consumer::common_filter_with_root_exception(node, user);

<* Rust: `RUNTIME_ID_SIZE`. *>
const usz RUNTIME_ID_SIZE = 5;

<*
 The UIA runtime id of a node: `UiaAppendRuntimeId` followed by the 128-bit full node id in four 32-bit parts.
 Rust: `runtime_id_from_node_id`.
*>
fn int[RUNTIME_ID_SIZE] runtime_id_from_node_id(FullNodeId id)
{
	uint128 v = (uint128)id;
	return { ffi::UIA_APPEND_RUNTIME_ID, (int)(uint)(v >> 96), (int)(uint)(v >> 64), (int)(uint)(v >> 32), (int)(uint)v };
}

<* Is the text pattern implemented (text.c3)? *>
const bool TEXT_PATTERN_SUPPORTED = true;

// ---------------------------------------------------------------------------------------------------------------------
// NodeWrapper

<*
 An AccessKit node seen through UIA. Rust: `node::NodeWrapper` (its string buffer is `tmem`: call the string methods
 inside an `@pool()`).
*>
struct NodeWrapper
{
	NodeRef* node;
}

<* Rust: `NodeWrapper::control_type`. *>
fn int NodeWrapper.control_type(&self)
{
	// TODO: Handle special cases. (#14)
	switch (self.node.role())
	{
		case UNKNOWN: return ffi::UIA_CUSTOM_CONTROL_TYPE_ID;
		case TEXT_RUN: return ffi::UIA_CUSTOM_CONTROL_TYPE_ID;
		case CELL:
		case GRID_CELL: return ffi::UIA_DATA_ITEM_CONTROL_TYPE_ID;
		case LABEL: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case IMAGE: return ffi::UIA_IMAGE_CONTROL_TYPE_ID;
		case LINK: return ffi::UIA_HYPERLINK_CONTROL_TYPE_ID;
		case ROW: return ffi::UIA_DATA_ITEM_CONTROL_TYPE_ID;
		case LIST_ITEM: return ffi::UIA_LIST_ITEM_CONTROL_TYPE_ID;
		case LIST_MARKER: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case TREE_ITEM: return ffi::UIA_TREE_ITEM_CONTROL_TYPE_ID;
		case LIST_BOX_OPTION: return ffi::UIA_LIST_ITEM_CONTROL_TYPE_ID;
		case MENU_ITEM: return ffi::UIA_MENU_ITEM_CONTROL_TYPE_ID;
		case MENU_LIST_OPTION: return ffi::UIA_LIST_ITEM_CONTROL_TYPE_ID;
		case PARAGRAPH: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case GENERIC_CONTAINER: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case CHECK_BOX: return ffi::UIA_CHECK_BOX_CONTROL_TYPE_ID;
		case RADIO_BUTTON: return ffi::UIA_RADIO_BUTTON_CONTROL_TYPE_ID;
		case TEXT_INPUT:
		case MULTILINE_TEXT_INPUT:
		case SEARCH_INPUT:
		case DATE_INPUT:
		case DATE_TIME_INPUT:
		case WEEK_INPUT:
		case MONTH_INPUT:
		case TIME_INPUT:
		case EMAIL_INPUT:
		case NUMBER_INPUT:
		case PASSWORD_INPUT:
		case PHONE_NUMBER_INPUT:
		case URL_INPUT: return ffi::UIA_EDIT_CONTROL_TYPE_ID;
		case BUTTON:
		case DEFAULT_BUTTON: return ffi::UIA_BUTTON_CONTROL_TYPE_ID;
		case PANE: return ffi::UIA_PANE_CONTROL_TYPE_ID;
		case ROW_HEADER: return ffi::UIA_DATA_ITEM_CONTROL_TYPE_ID;
		case COLUMN_HEADER: return ffi::UIA_DATA_ITEM_CONTROL_TYPE_ID;
		case ROW_GROUP: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case LIST: return ffi::UIA_LIST_CONTROL_TYPE_ID;
		case TABLE: return ffi::UIA_TABLE_CONTROL_TYPE_ID;
		case LAYOUT_TABLE_CELL: return ffi::UIA_DATA_ITEM_CONTROL_TYPE_ID;
		case LAYOUT_TABLE_ROW: return ffi::UIA_DATA_ITEM_CONTROL_TYPE_ID;
		case LAYOUT_TABLE: return ffi::UIA_TABLE_CONTROL_TYPE_ID;
		case SWITCH: return ffi::UIA_BUTTON_CONTROL_TYPE_ID;
		case MENU: return ffi::UIA_MENU_CONTROL_TYPE_ID;
		case ABBR: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case ALERT: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case ALERT_DIALOG: return ffi::UIA_WINDOW_CONTROL_TYPE_ID;
		case APPLICATION: return ffi::UIA_PANE_CONTROL_TYPE_ID;
		case ARTICLE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case AUDIO: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case BANNER: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case BLOCKQUOTE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case CANVAS: return ffi::UIA_IMAGE_CONTROL_TYPE_ID;
		case CAPTION: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case CARET: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case CODE: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case COLOR_WELL: return ffi::UIA_BUTTON_CONTROL_TYPE_ID;
		case COMBO_BOX:
		case EDITABLE_COMBO_BOX: return ffi::UIA_COMBO_BOX_CONTROL_TYPE_ID;
		case COMPLEMENTARY: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case COMMENT: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case CONTENT_DELETION: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case CONTENT_INSERTION: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case CONTENT_INFO: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DEFINITION: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DESCRIPTION_LIST: return ffi::UIA_LIST_CONTROL_TYPE_ID;
		case DETAILS: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DIALOG: return ffi::UIA_WINDOW_CONTROL_TYPE_ID;
		case DISCLOSURE_TRIANGLE: return ffi::UIA_BUTTON_CONTROL_TYPE_ID;
		case DOCUMENT:
		case TERMINAL: return ffi::UIA_DOCUMENT_CONTROL_TYPE_ID;
		case EMBEDDED_OBJECT: return ffi::UIA_PANE_CONTROL_TYPE_ID;
		case EMPHASIS: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case FEED: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case FIGURE_CAPTION: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case FIGURE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case FOOTER: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case FORM: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case GRID: return ffi::UIA_DATA_GRID_CONTROL_TYPE_ID;
		case GROUP: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case HEADER: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case HEADING: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case IFRAME: return ffi::UIA_DOCUMENT_CONTROL_TYPE_ID;
		case IFRAME_PRESENTATIONAL: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case IME_CANDIDATE: return ffi::UIA_PANE_CONTROL_TYPE_ID;
		case KEYBOARD: return ffi::UIA_PANE_CONTROL_TYPE_ID;
		case LEGEND: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case LINE_BREAK: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case LIST_BOX: return ffi::UIA_LIST_CONTROL_TYPE_ID;
		case LOG: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case MAIN: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case MARK: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case MARQUEE: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case MATH: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case MENU_BAR: return ffi::UIA_MENU_BAR_CONTROL_TYPE_ID;
		case MENU_ITEM_CHECK_BOX: return ffi::UIA_CHECK_BOX_CONTROL_TYPE_ID;
		case MENU_ITEM_RADIO: return ffi::UIA_RADIO_BUTTON_CONTROL_TYPE_ID;
		case MENU_LIST_POPUP: return ffi::UIA_LIST_CONTROL_TYPE_ID;
		case METER: return ffi::UIA_PROGRESS_BAR_CONTROL_TYPE_ID;
		case NAVIGATION: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case NOTE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case PLUGIN_OBJECT: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case PROGRESS_INDICATOR: return ffi::UIA_PROGRESS_BAR_CONTROL_TYPE_ID;
		case RADIO_GROUP: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case REGION: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case ROOT_WEB_AREA: return ffi::UIA_DOCUMENT_CONTROL_TYPE_ID;
		case RUBY: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case RUBY_ANNOTATION: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case SCROLL_BAR: return ffi::UIA_SCROLL_BAR_CONTROL_TYPE_ID;
		case SCROLL_VIEW: return ffi::UIA_PANE_CONTROL_TYPE_ID;
		case SEARCH: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case SECTION: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case SECTION_FOOTER: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case SECTION_HEADER: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case SLIDER: return ffi::UIA_SLIDER_CONTROL_TYPE_ID;
		case SPIN_BUTTON: return ffi::UIA_SPINNER_CONTROL_TYPE_ID;
		case SPLITTER: return ffi::UIA_SEPARATOR_CONTROL_TYPE_ID;
		case STATUS: return ffi::UIA_STATUS_BAR_CONTROL_TYPE_ID;
		case STRONG: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case SUGGESTION: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case SVG_ROOT: return ffi::UIA_IMAGE_CONTROL_TYPE_ID;
		case TAB: return ffi::UIA_TAB_ITEM_CONTROL_TYPE_ID;
		case TAB_LIST: return ffi::UIA_TAB_CONTROL_TYPE_ID;
		case TAB_PANEL: return ffi::UIA_PANE_CONTROL_TYPE_ID;
		case TERM: return ffi::UIA_LIST_ITEM_CONTROL_TYPE_ID;
		case TIME: return ffi::UIA_TEXT_CONTROL_TYPE_ID;
		case TIMER: return ffi::UIA_PANE_CONTROL_TYPE_ID;
		case TITLE_BAR: return ffi::UIA_PANE_CONTROL_TYPE_ID;
		case TOOLBAR: return ffi::UIA_TOOL_BAR_CONTROL_TYPE_ID;
		case TOOLTIP: return ffi::UIA_TOOL_TIP_CONTROL_TYPE_ID;
		case TREE: return ffi::UIA_TREE_CONTROL_TYPE_ID;
		case TREE_GRID: return ffi::UIA_DATA_GRID_CONTROL_TYPE_ID;
		case VIDEO: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case WEB_VIEW: return ffi::UIA_DOCUMENT_CONTROL_TYPE_ID;
		case WINDOW: return ffi::UIA_WINDOW_CONTROL_TYPE_ID;
		case PDF_ACTIONABLE_HIGHLIGHT: return ffi::UIA_CUSTOM_CONTROL_TYPE_ID;
		case PDF_ROOT: return ffi::UIA_DOCUMENT_CONTROL_TYPE_ID;
		case GRAPHICS_DOCUMENT: return ffi::UIA_DOCUMENT_CONTROL_TYPE_ID;
		case GRAPHICS_OBJECT: return ffi::UIA_PANE_CONTROL_TYPE_ID;
		case GRAPHICS_SYMBOL: return ffi::UIA_IMAGE_CONTROL_TYPE_ID;
		case DOC_ABSTRACT: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_ACKNOWLEDGEMENTS: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_AFTERWORD: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_APPENDIX: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_BACK_LINK: return ffi::UIA_HYPERLINK_CONTROL_TYPE_ID;
		case DOC_BIBLIO_ENTRY: return ffi::UIA_LIST_ITEM_CONTROL_TYPE_ID;
		case DOC_BIBLIOGRAPHY: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_BIBLIO_REF: return ffi::UIA_HYPERLINK_CONTROL_TYPE_ID;
		case DOC_CHAPTER: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_COLOPHON: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_CONCLUSION: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_COVER: return ffi::UIA_IMAGE_CONTROL_TYPE_ID;
		case DOC_CREDIT: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_CREDITS: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_DEDICATION: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_ENDNOTE: return ffi::UIA_LIST_ITEM_CONTROL_TYPE_ID;
		case DOC_ENDNOTES: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_EPIGRAPH: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_EPILOGUE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_ERRATA: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_EXAMPLE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_FOOTNOTE: return ffi::UIA_LIST_ITEM_CONTROL_TYPE_ID;
		case DOC_FOREWORD: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_GLOSSARY: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_GLOSS_REF: return ffi::UIA_HYPERLINK_CONTROL_TYPE_ID;
		case DOC_INDEX: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_INTRODUCTION: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_NOTE_REF: return ffi::UIA_HYPERLINK_CONTROL_TYPE_ID;
		case DOC_NOTICE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_PAGE_BREAK: return ffi::UIA_SEPARATOR_CONTROL_TYPE_ID;
		case DOC_PAGE_FOOTER: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_PAGE_HEADER: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_PAGE_LIST: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_PART: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_PREFACE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_PROLOGUE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_PULLQUOTE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_QNA: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_SUBTITLE: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_TIP: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case DOC_TOC: return ffi::UIA_GROUP_CONTROL_TYPE_ID;
		case LIST_GRID: return ffi::UIA_DATA_GRID_CONTROL_TYPE_ID;
	}
}

<* Rust: `NodeWrapper::localized_control_type` (the role description). *>
fn String? NodeWrapper.localized_control_type(&self) => self.node.role_description();

<* The ARIA role, for UIA_AriaRolePropertyId. Rust: `NodeWrapper::aria_role`. *>
fn String? NodeWrapper.aria_role(&self)
{
	switch (self.node.role())
	{
		case ALERT: return "alert";
		case ALERT_DIALOG: return "alertdialog";
		case APPLICATION: return "application";
		case ARTICLE: return "article";
		case BANNER:
		case HEADER: return "banner";
		case BUTTON:
		case DEFAULT_BUTTON: return "button";
		case BLOCKQUOTE: return "blockquote";
		case CAPTION:
		case FIGURE_CAPTION: return "caption";
		case CELL: return "cell";
		case CHECK_BOX: return "checkbox";
		case CODE: return "code";
		case COLUMN_HEADER: return "columnheader";
		case COMBO_BOX:
		case EDITABLE_COMBO_BOX: return "combobox";
		case COMMENT: return "comment";
		case COMPLEMENTARY: return "complementary";
		case CONTENT_INFO:
		case FOOTER: return "contentinfo";
		case DEFINITION: return "definition";
		case CONTENT_DELETION: return "deletion";
		case DIALOG: return "dialog";
		case DOCUMENT:
		case IFRAME:
		case WEB_VIEW:
		case ROOT_WEB_AREA:
		case TERMINAL:
		case PDF_ROOT: return "document";
		case EMPHASIS: return "emphasis";
		case FEED: return "feed";
		case FIGURE: return "figure";
		case FORM: return "form";
		case GENERIC_CONTAINER: return "generic";
		case GRAPHICS_DOCUMENT: return "graphics-document";
		case GRAPHICS_OBJECT: return "graphics-object";
		case GRAPHICS_SYMBOL: return "graphics-symbol";
		case GRID:
		case LIST_GRID: return "grid";
		case GRID_CELL: return "gridcell";
		case GROUP:
		case DETAILS:
		case IFRAME_PRESENTATIONAL:
		case TITLE_BAR:
		case LAYOUT_TABLE:
		case LAYOUT_TABLE_CELL:
		case LAYOUT_TABLE_ROW:
		case AUDIO:
		case VIDEO:
		case LIST_MARKER:
		case EMBEDDED_OBJECT:
		case IME_CANDIDATE: return "group";
		case HEADING: return "heading";
		case IMAGE:
		case CANVAS: return "img";
		case CONTENT_INSERTION: return "insertion";
		case LINK: return "link";
		case LIST:
		case DESCRIPTION_LIST:
		case MENU_LIST_POPUP: return "list";
		case LIST_BOX: return "listbox";
		case LIST_ITEM: return "listitem";
		case LOG: return "log";
		case MAIN: return "main";
		case MARK: return "marker";
		case MARQUEE: return "marquee";
		case MATH: return "math";
		case MENU: return "menu";
		case MENU_BAR: return "menubar";
		case MENU_ITEM: return "menuitem";
		case MENU_ITEM_CHECK_BOX: return "menuitemcheckbox";
		case MENU_ITEM_RADIO: return "menuitemradio";
		case METER: return "meter";
		case NAVIGATION: return "navigation";
		case NOTE: return "note";
		case LIST_BOX_OPTION:
		case MENU_LIST_OPTION: return "option";
		case PARAGRAPH: return "paragraph";
		case PROGRESS_INDICATOR: return "progressbar";
		case RADIO_BUTTON: return "radio";
		case RADIO_GROUP: return "radiogroup";
		case REGION:
		case PANE:
		case WINDOW:
		case KEYBOARD:
		case UNKNOWN:
		case SCROLL_VIEW:
		case CARET: return "region";
		case ROW: return "row";
		case ROW_GROUP: return "rowgroup";
		case ROW_HEADER: return "rowheader";
		case SCROLL_BAR: return "scrollbar";
		case SEARCH: return "search";
		case SEARCH_INPUT: return "searchbox";
		case SECTION_FOOTER: return "sectionfooter";
		case SECTION_HEADER: return "sectionheader";
		case SPLITTER: return "separator";
		case SLIDER: return "slider";
		case SPIN_BUTTON: return "spinbutton";
		case STATUS: return "status";
		case STRONG: return "strong";
		case SUGGESTION: return "suggestion";
		case SWITCH: return "switch";
		case TAB: return "tab";
		case TABLE: return "table";
		case TAB_LIST: return "tablist";
		case TAB_PANEL: return "tabpanel";
		case TERM: return "term";
		case TEXT_INPUT:
		case MULTILINE_TEXT_INPUT:
		case DATE_INPUT:
		case DATE_TIME_INPUT:
		case WEEK_INPUT:
		case MONTH_INPUT:
		case TIME_INPUT:
		case EMAIL_INPUT:
		case NUMBER_INPUT:
		case PASSWORD_INPUT:
		case PHONE_NUMBER_INPUT:
		case URL_INPUT:
		case COLOR_WELL: return "textbox";
		case TIME: return "time";
		case TIMER: return "timer";
		case TOOLBAR: return "toolbar";
		case TOOLTIP: return "tooltip";
		case TREE: return "tree";
		case TREE_GRID: return "treegrid";
		case TREE_ITEM: return "treeitem";
		default:
			// TODO: Expose more ARIA roles.
			return NOT_FOUND~;
	}
}

<* The name: the value for labels, the label otherwise (in `tmem`). Rust: `NodeWrapper::name`. *>
fn String? NodeWrapper.name(&self)
{
	if (self.node.label_comes_from_value()) return self.node.value(tmem);
	return self.node.label(tmem);
}

<* Rust: `NodeWrapper::description`. *>
fn String? NodeWrapper.description(&self) => self.node.description();

<* The language tag (Rust: `NodeWrapper::culture`, turned into an LCID by `locale_name_variant`). *>
fn String? NodeWrapper.culture(&self) => self.node.data().language();

<* The placeholder, for UIA_HelpTextPropertyId. Rust: `NodeWrapper::placeholder`. *>
fn String? NodeWrapper.placeholder(&self) => self.node.placeholder();

<* Rust: `NodeWrapper::is_content_element`. *>
fn bool NodeWrapper.is_content_element(&self) => filter(self.node) == INCLUDE;

<* The `name=value;...` ARIA properties (in `tmem`). Rust: `NodeWrapper::aria_properties`. *>
fn String? NodeWrapper.aria_properties(&self)
{
	DString result;
	result.init(tmem);
	AriaProperties properties = { .inner = &result };

	// TODO: Atomic, and busy flags should include false when explicitly set to that
	if (self.node.is_live_atomic()) properties.write_bool_property("atomic", true);
	if (try label = self.node.braille_label()) properties.write_property("braillelabel", label);
	if (try description = self.node.braille_role_description()) properties.write_property("brailleroledescription", description);
	if (self.node.is_busy()) properties.write_bool_property("busy", true);
	if (try colindextext = self.node.column_index_text()) properties.write_property("colindextext", colindextext);
	if (try current = self.node.aria_current())
	{
		switch (current)
		{
			case FALSE: break;
			case TRUE: properties.write_property("current", "true");
			case PAGE: properties.write_property("current", "page");
			case STEP: properties.write_property("current", "step");
			case LOCATION: properties.write_property("current", "location");
			case DATE: properties.write_property("current", "date");
			case TIME: properties.write_property("current", "time");
		}
	}
	if (try has_popup = self.node.has_popup())
	{
		switch (has_popup)
		{
			case MENU: properties.write_property("haspopup", "menu");
			case LISTBOX: properties.write_property("haspopup", "listbox");
			case TREE: properties.write_property("haspopup", "tree");
			case GRID: properties.write_property("haspopup", "grid");
			case DIALOG: properties.write_property("haspopup", "dialog");
		}
	}
	if (try level = self.node.level()) properties.write_usize_property("level", level);
	if (self.node.is_multiline()) properties.write_bool_property("multiline", true);
	if (try rowindextext = self.node.row_index_text()) properties.write_property("rowindextext", rowindextext);
	if (try sort_direction = self.node.sort_direction())
	{
		switch (sort_direction)
		{
			case ASCENDING: properties.write_property("sort", "ascending");
			case DESCENDING: properties.write_property("sort", "descending");
			case OTHER: properties.write_property("sort", "other");
		}
	}
	if (!properties.has_properties()) return NOT_FOUND~;
	return result.str_view();
}

<* Rust: `NodeWrapper::is_enabled`. *>
fn bool NodeWrapper.is_enabled(&self) => !self.node.is_disabled();
<* Rust: `NodeWrapper::is_focusable`. *>
fn bool NodeWrapper.is_focusable(&self) => self.node.is_focusable(&filter);
<* Rust: `NodeWrapper::is_focused`. *>
fn bool NodeWrapper.is_focused(&self) => self.node.is_focused();

<* Rust: `NodeWrapper::live_setting`. *>
fn int NodeWrapper.live_setting(&self)
{
	switch (self.node.live())
	{
		case OFF: return ffi::LIVE_SETTING_OFF;
		case POLITE: return ffi::LIVE_SETTING_POLITE;
		case ASSERTIVE: return ffi::LIVE_SETTING_ASSERTIVE;
	}
}

<* The HTML id, else the author id. Rust: `NodeWrapper::automation_id`. *>
fn String? NodeWrapper.automation_id(&self)
{
	if (try id = self.node.html_id()) return id;
	return self.node.author_id();
}

<* Rust: `NodeWrapper::class_name`. *>
fn String? NodeWrapper.class_name(&self) => self.node.class_name();

<* Rust: `NodeWrapper::orientation`. *>
fn int NodeWrapper.orientation(&self)
{
	accesskit::Orientation? orientation = self.node.orientation();
	if (catch orientation) return ffi::ORIENTATION_TYPE_NONE;
	return orientation == HORIZONTAL ? ffi::ORIENTATION_TYPE_HORIZONTAL : ffi::ORIENTATION_TYPE_VERTICAL;
}

<* Rust: `NodeWrapper::is_toggle_pattern_supported`. *>
fn bool NodeWrapper.is_toggle_pattern_supported(&self) => @ok(self.node.toggled()) && !self.is_selection_item_pattern_supported();

<* Rust: `NodeWrapper::toggle_state`. @require @ok(self.node.toggled()) *>
fn int NodeWrapper.toggle_state(&self)
{
	switch (self.node.toggled()!!)
	{
		case FALSE: return ffi::TOGGLE_STATE_OFF;
		case TRUE: return ffi::TOGGLE_STATE_ON;
		case MIXED: return ffi::TOGGLE_STATE_INDETERMINATE;
	}
}

<* Rust: `NodeWrapper::is_invoke_pattern_supported`. *>
fn bool NodeWrapper.is_invoke_pattern_supported(&self) => self.node.is_invocable(&filter);

<* Rust: `NodeWrapper::is_value_pattern_supported`. *>
fn bool NodeWrapper.is_value_pattern_supported(&self)
{
	if (self.node.supports_url()) return true;
	return self.node.has_value() && !self.node.label_comes_from_value();
}

<* Rust: `NodeWrapper::is_range_value_pattern_supported`. *>
fn bool NodeWrapper.is_range_value_pattern_supported(&self) => @ok(self.node.numeric_value());

<* The value (the URL of links), in `tmem`. Rust: `NodeWrapper::value`. *>
fn String NodeWrapper.value(&self)
{
	if (self.node.supports_url())
	{
		if (try url = self.node.url()) return url;
	}
	return self.node.value(tmem) ?? "";
}

<* Rust: `NodeWrapper::is_read_only`. *>
fn bool NodeWrapper.is_read_only(&self) => self.node.is_read_only();
<* Rust: `NodeWrapper::numeric_value`. *>
fn double NodeWrapper.numeric_value(&self) => self.node.numeric_value() ?? 0.0;
<* Rust: `NodeWrapper::min_numeric_value`. *>
fn double NodeWrapper.min_numeric_value(&self) => self.node.min_numeric_value() ?? 0.0;
<* Rust: `NodeWrapper::max_numeric_value`. *>
fn double NodeWrapper.max_numeric_value(&self) => self.node.max_numeric_value() ?? 0.0;
<* Rust: `NodeWrapper::numeric_value_step`. *>
fn double NodeWrapper.numeric_value_step(&self) => self.node.numeric_value_step() ?? 0.0;
<* Rust: `NodeWrapper::numeric_value_jump`. *>
fn double NodeWrapper.numeric_value_jump(&self) => self.node.numeric_value_jump() ?? self.numeric_value_step();
<* Rust: `NodeWrapper::is_required`. *>
fn bool NodeWrapper.is_required(&self) => self.node.is_required();

<* Rust: `NodeWrapper::is_scroll_item_pattern_supported`. *>
fn bool NodeWrapper.is_scroll_item_pattern_supported(&self) => self.node.supports_action(SCROLL_INTO_VIEW, &filter);

<* Rust: `NodeWrapper::is_selection_item_pattern_supported`. *>
fn bool NodeWrapper.is_selection_item_pattern_supported(&self)
{
	switch (self.node.role())
	{
		// TODO: tables (#29)
		// https://www.w3.org/TR/core-aam-1.1/#mapping_state-property_table
		// SelectionItem.IsSelected is exposed when aria-checked is True or
		// False, for 'radio' and 'menuitemradio' roles.
		case RADIO_BUTTON:
		case MENU_ITEM_RADIO:
			accesskit::Toggled? toggled = self.node.toggled();
			if (catch toggled) return false;
			return toggled == TRUE || toggled == FALSE;
		// https://www.w3.org/TR/wai-aria-1.1/#aria-selected
		// SelectionItem.IsSelected is exposed when aria-select is True or False.
		case LIST_BOX_OPTION:
		case LIST_ITEM:
		case MENU_LIST_OPTION:
		case TAB:
		case TREE_ITEM:
			return @ok(self.node.is_selected());
		case GRID_CELL:
			return true;
		default:
			return false;
	}
}

<* Rust: `NodeWrapper::is_selected`. *>
fn bool NodeWrapper.is_selected(&self)
{
	switch (self.node.role())
	{
		// https://www.w3.org/TR/core-aam-1.1/#mapping_state-property_table
		// SelectionItem.IsSelected is set according to the True or False
		// value of aria-checked for 'radio' and 'menuitemradio' roles.
		case RADIO_BUTTON:
		case MENU_ITEM_RADIO:
			return (self.node.toggled() ?? accesskit::Toggled.FALSE) == accesskit::Toggled.TRUE;
		// https://www.w3.org/TR/wai-aria-1.1/#aria-selected
		// SelectionItem.IsSelected is set according to the True or False
		// value of aria-selected.
		default:
			return self.node.is_selected() ?? false;
	}
}

<* 1-based. Rust: `NodeWrapper::position_in_set`. *>
fn int? NodeWrapper.position_in_set(&self)
{
	usz p = self.node.position_in_set()!;
	if (p >= (usz)int::max) return NOT_FOUND~;
	return (int)p + 1;
}

<* Rust: `NodeWrapper::size_of_set`. *>
fn int? NodeWrapper.size_of_set(&self)
{
	usz s = self.node.size_of_set_from_container(&filter)!;
	if (s > (usz)int::max) return NOT_FOUND~;
	return (int)s;
}

<* 1-based. Rust: `NodeWrapper::level`. *>
fn int? NodeWrapper.level(&self)
{
	usz level = self.node.level()!;
	if (level >= (usz)int::max) return NOT_FOUND~;
	return (int)level + 1;
}

<* Rust: `NodeWrapper::is_selection_pattern_supported`. *>
fn bool NodeWrapper.is_selection_pattern_supported(&self) => self.node.is_container_with_selectable_children();
<* Rust: `NodeWrapper::is_multiselectable`. *>
fn bool NodeWrapper.is_multiselectable(&self) => self.node.is_multiselectable();
<* Rust: `NodeWrapper::is_text_pattern_supported`. *>
fn bool NodeWrapper.is_text_pattern_supported(&self) => TEXT_PATTERN_SUPPORTED && self.node.supports_text_ranges();
<* Rust: `NodeWrapper::is_expand_collapse_pattern_supported`. *>
fn bool NodeWrapper.is_expand_collapse_pattern_supported(&self) => self.node.supports_expand_collapse();

<* Rust: `NodeWrapper::expand_collapse_state`. *>
fn int NodeWrapper.expand_collapse_state(&self)
{
	bool? expanded = self.node.data().is_expanded();
	// TODO: Handle the menu button case. (#27)
	if (catch expanded) return ffi::EXPAND_COLLAPSE_STATE_LEAF_NODE;
	return expanded ? ffi::EXPAND_COLLAPSE_STATE_EXPANDED : ffi::EXPAND_COLLAPSE_STATE_COLLAPSED;
}

<* Rust: `NodeWrapper::is_password`. *>
fn bool NodeWrapper.is_password(&self) => self.node.is_password_input();
<* Rust: `NodeWrapper::is_dialog`. *>
fn bool NodeWrapper.is_dialog(&self) => self.node.is_dialog();
<* Rust: `NodeWrapper::is_window_pattern_supported`. *>
fn bool NodeWrapper.is_window_pattern_supported(&self) => self.node.is_dialog();
<* Rust: `NodeWrapper::is_modal`. *>
fn bool NodeWrapper.is_modal(&self) => self.node.is_modal();

// ---- Properties (Rust: the `properties!` macro)

<* The properties every node has, in the order Rust lists them (Rust: `properties!`). *>
const int[*] SIMPLE_PROPERTIES = {
	ffi::UIA_CONTROL_TYPE_PROPERTY_ID,
	ffi::UIA_LOCALIZED_CONTROL_TYPE_PROPERTY_ID,
	ffi::UIA_ARIA_ROLE_PROPERTY_ID,
	ffi::UIA_NAME_PROPERTY_ID,
	ffi::UIA_FULL_DESCRIPTION_PROPERTY_ID,
	ffi::UIA_CULTURE_PROPERTY_ID,
	ffi::UIA_HELP_TEXT_PROPERTY_ID,
	ffi::UIA_IS_CONTENT_ELEMENT_PROPERTY_ID,
	ffi::UIA_IS_CONTROL_ELEMENT_PROPERTY_ID,
	ffi::UIA_IS_ENABLED_PROPERTY_ID,
	ffi::UIA_IS_KEYBOARD_FOCUSABLE_PROPERTY_ID,
	ffi::UIA_HAS_KEYBOARD_FOCUS_PROPERTY_ID,
	ffi::UIA_LIVE_SETTING_PROPERTY_ID,
	ffi::UIA_AUTOMATION_ID_PROPERTY_ID,
	ffi::UIA_CLASS_NAME_PROPERTY_ID,
	ffi::UIA_ORIENTATION_PROPERTY_ID,
	ffi::UIA_IS_REQUIRED_FOR_FORM_PROPERTY_ID,
	ffi::UIA_IS_PASSWORD_PROPERTY_ID,
	ffi::UIA_LEVEL_PROPERTY_ID,
	ffi::UIA_POSITION_IN_SET_PROPERTY_ID,
	ffi::UIA_SIZE_OF_SET_PROPERTY_ID,
	ffi::UIA_ARIA_PROPERTIES_PROPERTY_ID,
	ffi::UIA_IS_DIALOG_PROPERTY_ID,
};

<*
 The value of one of `SIMPLE_PROPERTIES` (VT_EMPTY for any other property, or when the node has no value for it).
 The caller owns the variant. Rust: `NodeWrapper::get_property_value`.
*>
fn Variant NodeWrapper.get_property_value(&self, int property_id)
{
	@pool()
	{
		switch (property_id)
		{
			case ffi::UIA_CONTROL_TYPE_PROPERTY_ID: return variant::from_i32(self.control_type());
			case ffi::UIA_LOCALIZED_CONTROL_TYPE_PROPERTY_ID: return variant::@from_opt_str(self.localized_control_type());
			case ffi::UIA_ARIA_ROLE_PROPERTY_ID: return variant::@from_opt_str(self.aria_role());
			case ffi::UIA_NAME_PROPERTY_ID: return variant::@from_opt_str(self.name());
			case ffi::UIA_FULL_DESCRIPTION_PROPERTY_ID: return variant::@from_opt_str(self.description());
			case ffi::UIA_CULTURE_PROPERTY_ID:
				if (try culture = self.culture()) return locale_name_variant(culture);
				return variant::empty();
			case ffi::UIA_HELP_TEXT_PROPERTY_ID: return variant::@from_opt_str(self.placeholder());
			case ffi::UIA_IS_CONTENT_ELEMENT_PROPERTY_ID:
			case ffi::UIA_IS_CONTROL_ELEMENT_PROPERTY_ID: return variant::from_bool(self.is_content_element());
			case ffi::UIA_IS_ENABLED_PROPERTY_ID: return variant::from_bool(self.is_enabled());
			case ffi::UIA_IS_KEYBOARD_FOCUSABLE_PROPERTY_ID: return variant::from_bool(self.is_focusable());
			case ffi::UIA_HAS_KEYBOARD_FOCUS_PROPERTY_ID: return variant::from_bool(self.is_focused());
			case ffi::UIA_LIVE_SETTING_PROPERTY_ID: return variant::from_i32(self.live_setting());
			case ffi::UIA_AUTOMATION_ID_PROPERTY_ID: return variant::@from_opt_str(self.automation_id());
			case ffi::UIA_CLASS_NAME_PROPERTY_ID: return variant::@from_opt_str(self.class_name());
			case ffi::UIA_ORIENTATION_PROPERTY_ID: return variant::from_i32(self.orientation());
			case ffi::UIA_IS_REQUIRED_FOR_FORM_PROPERTY_ID: return variant::from_bool(self.is_required());
			case ffi::UIA_IS_PASSWORD_PROPERTY_ID: return variant::from_bool(self.is_password());
			case ffi::UIA_LEVEL_PROPERTY_ID: return variant::@from_opt_i32(self.level());
			case ffi::UIA_POSITION_IN_SET_PROPERTY_ID: return variant::@from_opt_i32(self.position_in_set());
			case ffi::UIA_SIZE_OF_SET_PROPERTY_ID: return variant::@from_opt_i32(self.size_of_set());
			case ffi::UIA_ARIA_PROPERTIES_PROPERTY_ID: return variant::@from_opt_str(self.aria_properties());
			case ffi::UIA_IS_DIALOG_PROPERTY_ID: return variant::from_bool(self.is_dialog());
			default: return variant::empty();
		}
	};
}

// ---- Patterns (Rust: the `patterns!` macro)

<* The control patterns, in the order Rust lists them (Rust: `patterns!`). *>
const int[*] PATTERNS = {
	ffi::UIA_TOGGLE_PATTERN_ID,
	ffi::UIA_INVOKE_PATTERN_ID,
	ffi::UIA_VALUE_PATTERN_ID,
	ffi::UIA_RANGE_VALUE_PATTERN_ID,
	ffi::UIA_SCROLL_ITEM_PATTERN_ID,
	ffi::UIA_SELECTION_ITEM_PATTERN_ID,
	ffi::UIA_SELECTION_PATTERN_ID,
	ffi::UIA_TEXT_PATTERN_ID,
	ffi::UIA_EXPAND_COLLAPSE_PATTERN_ID,
	ffi::UIA_WINDOW_PATTERN_ID,
};

<* Does the node support control pattern `pattern_id` (Rust: the `$is_supported` of each pattern)? *>
fn bool NodeWrapper.is_pattern_supported(&self, int pattern_id)
{
	switch (pattern_id)
	{
		case ffi::UIA_TOGGLE_PATTERN_ID: return self.is_toggle_pattern_supported();
		case ffi::UIA_INVOKE_PATTERN_ID: return self.is_invoke_pattern_supported();
		case ffi::UIA_VALUE_PATTERN_ID: return self.is_value_pattern_supported();
		case ffi::UIA_RANGE_VALUE_PATTERN_ID: return self.is_range_value_pattern_supported();
		case ffi::UIA_SCROLL_ITEM_PATTERN_ID: return self.is_scroll_item_pattern_supported();
		case ffi::UIA_SELECTION_ITEM_PATTERN_ID: return self.is_selection_item_pattern_supported();
		case ffi::UIA_SELECTION_PATTERN_ID: return self.is_selection_pattern_supported();
		case ffi::UIA_TEXT_PATTERN_ID: return self.is_text_pattern_supported();
		case ffi::UIA_EXPAND_COLLAPSE_PATTERN_ID: return self.is_expand_collapse_pattern_supported();
		case ffi::UIA_WINDOW_PATTERN_ID: return self.is_window_pattern_supported();
		default: return false;
	}
}

int[*] g_toggle_properties @local = { ffi::UIA_TOGGLE_TOGGLE_STATE_PROPERTY_ID };
int[*] g_value_properties @local = { ffi::UIA_VALUE_VALUE_PROPERTY_ID, ffi::UIA_VALUE_IS_READ_ONLY_PROPERTY_ID };
int[*] g_range_value_properties @local = {
	ffi::UIA_RANGE_VALUE_VALUE_PROPERTY_ID, ffi::UIA_RANGE_VALUE_IS_READ_ONLY_PROPERTY_ID,
	ffi::UIA_RANGE_VALUE_MINIMUM_PROPERTY_ID, ffi::UIA_RANGE_VALUE_MAXIMUM_PROPERTY_ID,
	ffi::UIA_RANGE_VALUE_SMALL_CHANGE_PROPERTY_ID, ffi::UIA_RANGE_VALUE_LARGE_CHANGE_PROPERTY_ID,
};
int[*] g_selection_properties @local = { ffi::UIA_SELECTION_CAN_SELECT_MULTIPLE_PROPERTY_ID, ffi::UIA_SELECTION_IS_SELECTION_REQUIRED_PROPERTY_ID };
int[*] g_expand_collapse_properties @local = { ffi::UIA_EXPAND_COLLAPSE_EXPAND_COLLAPSE_STATE_PROPERTY_ID };
int[*] g_window_properties @local = { ffi::UIA_WINDOW_IS_MODAL_PROPERTY_ID };

<* The properties of control pattern `pattern_id` that raise property-changed events (Rust: `patterns!`). *>
fn int[] pattern_properties(int pattern_id)
{
	switch (pattern_id)
	{
		case ffi::UIA_TOGGLE_PATTERN_ID: return &g_toggle_properties;
		case ffi::UIA_VALUE_PATTERN_ID: return &g_value_properties;
		case ffi::UIA_RANGE_VALUE_PATTERN_ID: return &g_range_value_properties;
		case ffi::UIA_SELECTION_PATTERN_ID: return &g_selection_properties;
		case ffi::UIA_EXPAND_COLLAPSE_PATTERN_ID: return &g_expand_collapse_properties;
		case ffi::UIA_WINDOW_PATTERN_ID: return &g_window_properties;
		default: return {};
	}
}

<* The value of a pattern property (Rust: the `$getter` of each pattern property). The caller owns the variant. *>
fn Variant NodeWrapper.get_pattern_property_value(&self, int property_id)
{
	@pool()
	{
		switch (property_id)
		{
			case ffi::UIA_TOGGLE_TOGGLE_STATE_PROPERTY_ID: return variant::from_i32(self.toggle_state());
			case ffi::UIA_VALUE_VALUE_PROPERTY_ID: return variant::from_str(self.value());
			case ffi::UIA_VALUE_IS_READ_ONLY_PROPERTY_ID:
			case ffi::UIA_RANGE_VALUE_IS_READ_ONLY_PROPERTY_ID: return variant::from_bool(self.is_read_only());
			case ffi::UIA_RANGE_VALUE_VALUE_PROPERTY_ID: return variant::from_f64(self.numeric_value());
			case ffi::UIA_RANGE_VALUE_MINIMUM_PROPERTY_ID: return variant::from_f64(self.min_numeric_value());
			case ffi::UIA_RANGE_VALUE_MAXIMUM_PROPERTY_ID: return variant::from_f64(self.max_numeric_value());
			case ffi::UIA_RANGE_VALUE_SMALL_CHANGE_PROPERTY_ID: return variant::from_f64(self.numeric_value_step());
			case ffi::UIA_RANGE_VALUE_LARGE_CHANGE_PROPERTY_ID: return variant::from_f64(self.numeric_value_jump());
			case ffi::UIA_SELECTION_CAN_SELECT_MULTIPLE_PROPERTY_ID: return variant::from_bool(self.is_multiselectable());
			case ffi::UIA_SELECTION_IS_SELECTION_REQUIRED_PROPERTY_ID: return variant::from_bool(self.is_required());
			case ffi::UIA_EXPAND_COLLAPSE_EXPAND_COLLAPSE_STATE_PROPERTY_ID: return variant::from_i32(self.expand_collapse_state());
			case ffi::UIA_WINDOW_IS_MODAL_PROPERTY_ID: return variant::from_bool(self.is_modal());
			default: return variant::empty();
		}
	};
}

// ---- Change events

<* Queue a property-changed event (takes over both values). Rust: `enqueue_property_change`. *>
fn void enqueue_property_change(List{QueuedEvent}* queue, PlatformNode* element, int property_id, Variant old_value, Variant new_value)
{
	queue.push(property_changed_event(element, property_id, old_value, new_value));
}

<* Queue the events implied by the change from `old` to this node. Rust: `NodeWrapper::enqueue_property_changes`. *>
fn void NodeWrapper.enqueue_property_changes(&self, List{QueuedEvent}* queue, Context* context, PlatformNode* element, NodeWrapper* old)
{
	self.enqueue_simple_property_changes(queue, context, element, old);
	self.enqueue_pattern_property_changes(queue, element, old);
	self.enqueue_property_implied_events(queue, element, old);
}

<* Rust: `NodeWrapper::enqueue_property_implied_events`. *>
fn void NodeWrapper.enqueue_property_implied_events(&self, List{QueuedEvent}* queue, PlatformNode* element, NodeWrapper* old)
{
	if (!self.is_text_pattern_supported() || !old.is_text_pattern_supported()) return;
	accesskit::TextSelection? a = self.node.raw_text_selection();
	accesskit::TextSelection? b = old.node.raw_text_selection();
	bool changed = @ok(a) != @ok(b);
	if (!changed && @ok(a)) changed = !((a!!) == (b!!));
	if (changed) queue.push(simple_event(element, ffi::UIA_TEXT_TEXT_SELECTION_CHANGED_EVENT_ID));
}

<* Rust: `NodeWrapper::enqueue_simple_property_changes` (the `properties!` part and the ControllerFor list). *>
fn void NodeWrapper.enqueue_simple_property_changes(&self, List{QueuedEvent}* queue, Context* context, PlatformNode* element, NodeWrapper* old)
{
	foreach (id : SIMPLE_PROPERTIES)
	{
		Variant old_value = old.get_property_value(id);
		Variant new_value = self.get_property_value(id);
		if (!old_value.eq(&new_value))
		{
			enqueue_property_change(queue, element, id, old_value, new_value);
		}
		else
		{
			old_value.clear();
			new_value.clear();
		}
	}
	@pool()
	{
		NodeRef[] old_controls = included_controls(old.node);
		NodeRef[] new_controls = included_controls(self.node);
		bool are_equal = old_controls.len == new_controls.len;
		if (are_equal)
		{
			foreach (i, c : new_controls) if (c.full_id() != old_controls[i].full_id()) are_equal = false;
		}
		if (!are_equal)
		{
			enqueue_property_change(queue, element, ffi::UIA_CONTROLLER_FOR_PROPERTY_ID, variant::empty(), controls_variant(context, new_controls));
		}
	};
}

<* The nodes `node` controls that the filter includes (in `tmem`). *>
fn NodeRef[] included_controls(NodeRef* node) @private
{
	List{NodeRef} out;
	out.init(tmem);
	foreach (c : node.controls(tmem)) if (filter(&c) == INCLUDE) out.push(c);
	return out.array_view();
}

<* The providers of `nodes` as VT_ARRAY | VT_UNKNOWN (VT_EMPTY for none). Call with the lock held. *>
fn Variant controls_variant(Context* context, NodeRef[] nodes) @private
{
	if (!nodes.len) return variant::empty();
	@pool()
	{
		PlatformNode*[] providers = mem::temp_array(PlatformNode*, nodes.len);
		ffi::IUnknown*[] unknowns = mem::temp_array(ffi::IUnknown*, nodes.len);
		foreach (i, n : nodes)
		{
			providers[i] = context.get_or_create_platform_node(n.full_id());
			unknowns[i] = providers[i].as_unknown();
		}
		Variant result = variant::from_unknowns(unknowns);
		foreach (p : providers) p.release();
		return result;
	};
}

<* Rust: `NodeWrapper::enqueue_pattern_property_changes`. *>
fn void NodeWrapper.enqueue_pattern_property_changes(&self, List{QueuedEvent}* queue, PlatformNode* element, NodeWrapper* old)
{
	foreach (pattern : PATTERNS)
	{
		if (!self.is_pattern_supported(pattern) || !old.is_pattern_supported(pattern)) continue;
		foreach (id : pattern_properties(pattern))
		{
			Variant old_value = old.get_pattern_property_value(id);
			Variant new_value = self.get_pattern_property_value(id);
			if (!old_value.eq(&new_value))
			{
				enqueue_property_change(queue, element, id, old_value, new_value);
			}
			else
			{
				old_value.clear();
				new_value.clear();
			}
		}
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// PlatformNode: the COM object

<* The interface slots of a `PlatformNode` (each holds the vtable of one interface). *>
const usz SLOT_SIMPLE = 0;
const usz SLOT_FRAGMENT = 1;
const usz SLOT_FRAGMENT_ROOT = 2;
const usz SLOT_TOGGLE = 3;
const usz SLOT_INVOKE = 4;
const usz SLOT_VALUE = 5;
const usz SLOT_RANGE_VALUE = 6;
const usz SLOT_SCROLL_ITEM = 7;
const usz SLOT_SELECTION_ITEM = 8;
const usz SLOT_SELECTION = 9;
const usz SLOT_EXPAND_COLLAPSE = 10;
const usz SLOT_WINDOW = 11;
const usz SLOT_TEXT = 12;
const usz SLOT_COUNT = 13;

<*
 The UIA provider of one node. Rust: `node::PlatformNode` (with `#[implement(IRawElementProviderSimple, ...)]`).
 Reference counted (COM); holds a reference to its `Context`.
*>
struct PlatformNode
{
	<* One vtable per interface: the interface pointer of slot `i` is `&vtbls[i]`. *>
	void*[SLOT_COUNT] vtbls;
	Atomic{uint} ref_count;
	Context* context;
	<* false: the unspecified root, which is whatever node is the root of the current tree (Rust: `node_id: None`). *>
	bool has_node_id;
	FullNodeId node_id;
}

<* The object of interface pointer `this` (the address of slot `$slot`). *>
macro PlatformNode* @from_slot(void* this, usz $slot) => (PlatformNode*)((char*)this - $slot * 8);

<* The IRawElementProviderSimple pointer (also the COM identity, the IUnknown). *>
fn void* PlatformNode.as_simple(&self) => &self.vtbls[SLOT_SIMPLE];
<* The COM identity. *>
fn ffi::IUnknown* PlatformNode.as_unknown(&self) => (ffi::IUnknown*)&self.vtbls[SLOT_SIMPLE];
<* The interface pointer of slot `slot`. *>
fn void* PlatformNode.slot(&self, usz slot) => &self.vtbls[slot];

<* IUnknown::AddRef *>
fn uint PlatformNode.add_ref(&self) => self.ref_count.add(1) + 1;

<* IUnknown::Release: the last reference frees the node and drops its context reference. *>
fn uint PlatformNode.release(&self)
{
	uint count = self.ref_count.sub(1) - 1;
	if (count) return count;
	Context* context = self.context;
	alloc::free(context.allocator, self);
	context.release();
	return 0;
}

<* IUnknown::QueryInterface: every interface of the object answers (patterns are gated by GetPatternProvider). *>
fn int PlatformNode.query_interface(&self, ffi::Guid* riid, void** out)
{
	if (!out) return ffi::E_POINTER;
	void* result;
	if (riid.eq(&ffi::IID_IUNKNOWN) || riid.eq(&ffi::IID_IRAWELEMENTPROVIDERSIMPLE) || riid.eq(&ffi::IID_IAGILEOBJECT))
	{
		result = self.slot(SLOT_SIMPLE);
	}
	else if (riid.eq(&ffi::IID_IRAWELEMENTPROVIDERFRAGMENT)) { result = self.slot(SLOT_FRAGMENT); }
	else if (riid.eq(&ffi::IID_IRAWELEMENTPROVIDERFRAGMENTROOT)) { result = self.slot(SLOT_FRAGMENT_ROOT); }
	else if (riid.eq(&ffi::IID_ITOGGLEPROVIDER)) { result = self.slot(SLOT_TOGGLE); }
	else if (riid.eq(&ffi::IID_IINVOKEPROVIDER)) { result = self.slot(SLOT_INVOKE); }
	else if (riid.eq(&ffi::IID_IVALUEPROVIDER)) { result = self.slot(SLOT_VALUE); }
	else if (riid.eq(&ffi::IID_IRANGEVALUEPROVIDER)) { result = self.slot(SLOT_RANGE_VALUE); }
	else if (riid.eq(&ffi::IID_ISCROLLITEMPROVIDER)) { result = self.slot(SLOT_SCROLL_ITEM); }
	else if (riid.eq(&ffi::IID_ISELECTIONITEMPROVIDER)) { result = self.slot(SLOT_SELECTION_ITEM); }
	else if (riid.eq(&ffi::IID_ISELECTIONPROVIDER)) { result = self.slot(SLOT_SELECTION); }
	else if (riid.eq(&ffi::IID_IEXPANDCOLLAPSEPROVIDER)) { result = self.slot(SLOT_EXPAND_COLLAPSE); }
	else if (riid.eq(&ffi::IID_IWINDOWPROVIDER)) { result = self.slot(SLOT_WINDOW); }
	else if (riid.eq(&ffi::IID_ITEXTPROVIDER)) { result = self.slot(SLOT_TEXT); }
	if (!result)
	{
		*out = null;
		return ffi::E_NOINTERFACE;
	}
	self.add_ref();
	*out = result;
	return ffi::S_OK;
}

<* The interface pointer that implements control pattern `pattern_id` (null for none). *>
fn void* PlatformNode.pattern_interface(&self, int pattern_id)
{
	switch (pattern_id)
	{
		case ffi::UIA_TOGGLE_PATTERN_ID: return self.slot(SLOT_TOGGLE);
		case ffi::UIA_INVOKE_PATTERN_ID: return self.slot(SLOT_INVOKE);
		case ffi::UIA_VALUE_PATTERN_ID: return self.slot(SLOT_VALUE);
		case ffi::UIA_RANGE_VALUE_PATTERN_ID: return self.slot(SLOT_RANGE_VALUE);
		case ffi::UIA_SCROLL_ITEM_PATTERN_ID: return self.slot(SLOT_SCROLL_ITEM);
		case ffi::UIA_SELECTION_ITEM_PATTERN_ID: return self.slot(SLOT_SELECTION_ITEM);
		case ffi::UIA_SELECTION_PATTERN_ID: return self.slot(SLOT_SELECTION);
		case ffi::UIA_EXPAND_COLLAPSE_PATTERN_ID: return self.slot(SLOT_EXPAND_COLLAPSE);
		case ffi::UIA_WINDOW_PATTERN_ID: return self.slot(SLOT_WINDOW);
		case ffi::UIA_TEXT_PATTERN_ID: return self.slot(SLOT_TEXT);
		default: return null;
	}
}

// ---- Resolving the node (Rust: `PlatformNode::resolve` & co.)

<* The node in the current tree (call with the lock held). Rust: `PlatformNode::node`. *>
fn NodeRef? PlatformNode.node(&self)
{
	TreeState* state = self.context.state();
	if (self.has_node_id) return state.node_by_id(self.node_id) ?? ELEMENT_NOT_AVAILABLE~;
	return state.root_node();
}

<* Lock the context if the adapter still exists (Rust: `upgrade_context` + `read_tree`); the caller unlocks. *>
fn void? PlatformNode.lock_context(&self)
{
	Context* context = self.context;
	context.lock_tree();
	if (!context.alive)
	{
		context.unlock_tree();
		return ELEMENT_NOT_AVAILABLE~;
	}
}

<* Lock the context and find the node (Rust: `resolve`); the caller unlocks (`context.unlock_tree()`). *>
fn NodeRef? PlatformNode.lock_node(&self)
{
	self.lock_context()!;
	NodeRef? node = self.node();
	if (catch f = node)
	{
		self.context.unlock_tree();
		return f~;
	}
	return node;
}

<* Is this the provider of the current root (Rust: `PlatformNode::is_root`; false for the unspecified root)? *>
fn bool PlatformNode.is_root(&self, TreeState* state) => self.has_node_id && self.node_id == state.root_id();

<*
 Lock the context and find the node for an action (Rust: `do_complex_action`): fails while the tree is a placeholder.
 The caller unlocks.
*>
fn NodeRef? PlatformNode.lock_node_for_action(&self)
{
	self.lock_context()!;
	if (self.context.is_placeholder)
	{
		self.context.unlock_tree();
		return ELEMENT_NOT_ENABLED~;
	}
	NodeRef? node = self.node();
	if (catch f = node)
	{
		self.context.unlock_tree();
		return f~;
	}
	return node;
}

<* A request for `action` on `node` (its tree-local id and tree id, Rust: `node.locate()`). *>
fn accesskit::ActionRequest action_request(NodeRef* node, accesskit::Action action, bool has_data = false, accesskit::ActionData data = {}) @private
{
	accesskit_consumer::NodeLocation location = node.locate();
	return { .action = action, .target_tree = location.tree_id, .target_node = location.node_id, .has_data = has_data, .data = data };
}

<* Send `request` for this node to the action handler, without the lock. *>
fn void PlatformNode.send_action(&self, accesskit::ActionRequest* request) => self.context.do_action(request);

<*
 Request `action` (with `data`) unless the node is disabled. Rust: `PlatformNode::do_action`.
*>
fn void? PlatformNode.do_action(&self, accesskit::Action action, bool has_data = false, accesskit::ActionData data = {})
{
	NodeRef node = self.lock_node_for_action()!;
	bool disabled = node.is_disabled();
	accesskit::ActionRequest request = action_request(&node, action, has_data, data);
	self.context.unlock_tree();
	if (disabled) return ELEMENT_NOT_ENABLED~;
	self.send_action(&request);
}

<* Rust: `PlatformNode::click`. *>
fn void? PlatformNode.click(&self) => self.do_action(CLICK);

<* Rust: `PlatformNode::set_expanded`. *>
fn void? PlatformNode.set_expanded(&self, bool expanded)
{
	NodeRef node = self.lock_node_for_action()!;
	bool disabled = node.is_disabled();
	bool? current = node.data().is_expanded();
	accesskit::ActionRequest request = action_request(&node, expanded ? EXPAND : COLLAPSE);
	self.context.unlock_tree();
	if (disabled) return ELEMENT_NOT_ENABLED~;
	if (catch current) return INVALID_OPERATION~;
	if (current == expanded) return INVALID_OPERATION~;
	self.send_action(&request);
}

<* Rust: `PlatformNode::set_selected` (a click, unless the node already is in that state). *>
fn void? PlatformNode.set_selected(&self, bool selected)
{
	NodeRef node = self.lock_node_for_action()!;
	bool disabled = node.is_disabled();
	NodeWrapper wrapper = { &node };
	bool is_selected = wrapper.is_selected();
	accesskit::ActionRequest request = action_request(&node, CLICK);
	self.context.unlock_tree();
	if (disabled) return ELEMENT_NOT_ENABLED~;
	if (selected == is_selected) return;
	self.send_action(&request);
}

<* Rust: `ScrollIntoView` (no disabled check). *>
fn void? PlatformNode.scroll_into_view(&self)
{
	NodeRef node = self.lock_node_for_action()!;
	accesskit::ActionRequest request = action_request(&node, SCROLL_INTO_VIEW);
	self.context.unlock_tree();
	self.send_action(&request);
}

// ---- IRawElementProviderSimple (Rust: `IRawElementProviderSimple_Impl for PlatformNode_Impl`)

<* Rust: `GetPatternProvider` (null for a pattern the node does not support). *>
fn void*? PlatformNode.get_pattern_provider(&self, int pattern_id)
{
	NodeRef node = self.lock_node()!;
	defer self.context.unlock_tree();
	NodeWrapper wrapper = { &node };
	if (!wrapper.is_pattern_supported(pattern_id)) return null;
	void* result = self.pattern_interface(pattern_id);
	if (result) self.add_ref();
	return result;
}

<* Rust: `GetPropertyValue`. *>
fn Variant? PlatformNode.get_property_value(&self, int property_id)
{
	NodeRef node = self.lock_node()!;
	defer self.context.unlock_tree();
	Context* context = self.context;
	NodeWrapper wrapper = { &node };
	Variant result = wrapper.get_property_value(property_id);
	if (!result.is_empty()) return result;
	if (node.is_root())
	{
		switch (property_id)
		{
			case ffi::UIA_NAME_PROPERTY_ID:
				Bstr title = window_title(context.hwnd);
				if (title) return variant::from_bstr(title);
			case ffi::UIA_NATIVE_WINDOW_HANDLE_PROPERTY_ID:
				return variant::from_i32((int)(iptr)context.hwnd);
		}
	}
	switch (property_id)
	{
		case ffi::UIA_FRAMEWORK_ID_PROPERTY_ID:
			return variant::from_str(context.state().toolkit_name());
		case ffi::UIA_PROVIDER_DESCRIPTION_PROPERTY_ID:
			@pool()
			{
				return variant::from_str(toolkit_description(context.state()));
			};
		case ffi::UIA_CONTROLLER_FOR_PROPERTY_ID:
			@pool()
			{
				return controls_variant(context, included_controls(&node));
			};
	}
	return result;
}

<* Rust: `HostRawElementProvider` (the window's own provider for the root, null otherwise). *>
fn void*? PlatformNode.host_raw_element_provider(&self)
{
	self.lock_context()!;
	bool is_root = self.is_root(self.context.state());
	Hwnd hwnd = self.context.hwnd;
	self.context.unlock_tree();
	if (!is_root) return null;
	void* result;
	if (ffi::uia_host_provider_from_hwnd(hwnd, &result) != ffi::S_OK) return FAILED~;
	return result;
}

// ---- IRawElementProviderFragment

<* Rust: `Navigate` (null when there is no such element). The result is a fragment interface pointer. *>
fn void*? PlatformNode.navigate(&self, int direction)
{
	NodeRef node = self.lock_node()!;
	defer self.context.unlock_tree();
	NodeRef? result;
	switch (direction)
	{
		case ffi::NAVIGATE_DIRECTION_PARENT: result = node.filtered_parent(&filter_with_root_exception);
		case ffi::NAVIGATE_DIRECTION_NEXT_SIBLING: result = node.next_filtered_sibling(&filter);
		case ffi::NAVIGATE_DIRECTION_PREVIOUS_SIBLING: result = node.previous_filtered_sibling(&filter);
		case ffi::NAVIGATE_DIRECTION_FIRST_CHILD: result = node.first_filtered_child(&filter);
		case ffi::NAVIGATE_DIRECTION_LAST_CHILD: result = node.last_filtered_child(&filter);
		default: result = NOT_FOUND~;
	}
	if (catch result) return null;
	return self.context.get_or_create_platform_node(result.full_id()).slot(SLOT_FRAGMENT);
}

<*
 Rust: `GetRuntimeId`. The unspecified root has none (E_NOTIMPL): it is always whatever node is the root, and UIA does
 not seem to ask the root for it.
*>
fn ffi::SafeArray*? PlatformNode.get_runtime_id(&self)
{
	if (!self.has_node_id) return NOT_IMPLEMENTED~;
	int[RUNTIME_ID_SIZE] runtime_id = runtime_id_from_node_id(self.node_id);
	return safe_array_from_i32_slice(&runtime_id);
}

<* Rust: `BoundingRectangle` (screen pixels; empty for a node without bounds). *>
fn ffi::UiaRect? PlatformNode.bounding_rectangle(&self)
{
	NodeRef node = self.lock_node()!;
	defer self.context.unlock_tree();
	accesskit::Rect? rect = node.bounding_box();
	if (catch rect) return {};
	accesskit::Point client_top_left = self.context.client_top_left();
	return { rect.x0 + client_top_left.x, rect.y0 + client_top_left.y, rect.width(), rect.height() };
}

<* Rust: `FragmentRoot` (a fragment-root interface pointer). *>
fn void*? PlatformNode.fragment_root(&self)
{
	self.lock_context()!;
	defer self.context.unlock_tree();
	TreeState* state = self.context.state();
	if (self.is_root(state))
	{
		self.add_ref();
		return self.slot(SLOT_FRAGMENT_ROOT);
	}
	return self.context.get_or_create_platform_node(state.root_id()).slot(SLOT_FRAGMENT_ROOT);
}

// ---- IRawElementProviderFragmentRoot

<* Rust: `ElementProviderFromPoint` (screen pixels; null when no node is there). *>
fn void*? PlatformNode.element_provider_from_point(&self, double x, double y)
{
	NodeRef node = self.lock_node()!;
	defer self.context.unlock_tree();
	accesskit::Point client_top_left = self.context.client_top_left();
	accesskit::Point point = { x - client_top_left.x, y - client_top_left.y };
	point = node.transform().inverse().mul_point(point);
	NodeRef? found = node.node_at_point(point, &filter);
	if (catch found) return null;
	return self.context.get_or_create_platform_node(found.full_id()).slot(SLOT_FRAGMENT);
}

<* Rust: `GetFocus` (null when the focus is this node or nowhere). *>
fn void*? PlatformNode.get_focus(&self)
{
	self.lock_context()!;
	defer self.context.unlock_tree();
	TreeState* state = self.context.state();
	if (try node = state.focus_node())
	{
		FullNodeId self_id = self.has_node_id ? self.node_id : state.root_id();
		if (node.full_id() != self_id) return self.context.get_or_create_platform_node(node.full_id()).slot(SLOT_FRAGMENT);
	}
	return null;
}

// ---- Patterns

<* Rust: `IValueProvider::Value`. *>
fn Bstr? PlatformNode.value(&self)
{
	NodeRef node = self.lock_node()!;
	defer self.context.unlock_tree();
	NodeWrapper wrapper = { &node };
	@pool()
	{
		return bstr_from_str(wrapper.value());
	};
}

<* A pattern property of the node (Rust: the generated getters of `patterns!`). *>
fn Variant? PlatformNode.pattern_property(&self, int property_id)
{
	NodeRef node = self.lock_node()!;
	defer self.context.unlock_tree();
	NodeWrapper wrapper = { &node };
	return wrapper.get_pattern_property_value(property_id);
}

<* A BOOL pattern property (TRUE / FALSE). *>
fn int? PlatformNode.pattern_bool(&self, int property_id)
{
	Variant v = self.pattern_property(property_id)!;
	return v.bool_val ? ffi::TRUE : ffi::FALSE;
}

<* An enum (VT_I4) pattern property. *>
fn int? PlatformNode.pattern_int(&self, int property_id)
{
	Variant v = self.pattern_property(property_id)!;
	return v.l_val;
}

<* A double pattern property. *>
fn double? PlatformNode.pattern_double(&self, int property_id)
{
	Variant v = self.pattern_property(property_id)!;
	return v.dbl_val;
}

<* Rust: `ISelectionItemProvider::IsSelected` (as a BOOL). *>
fn int? PlatformNode.is_selected(&self)
{
	NodeRef node = self.lock_node()!;
	defer self.context.unlock_tree();
	NodeWrapper wrapper = { &node };
	return wrapper.is_selected() ? ffi::TRUE : ffi::FALSE;
}

<* Rust: `ISelectionItemProvider::SelectionContainer` (a simple interface pointer). *>
fn void*? PlatformNode.selection_container(&self)
{
	NodeRef node = self.lock_node()!;
	defer self.context.unlock_tree();
	NodeRef? container = node.selection_container(&filter);
	if (catch container) return FAILED~;
	return self.context.get_or_create_platform_node(container.full_id()).as_simple();
}

<* Rust: `ISelectionProvider::GetSelection`. *>
fn ffi::SafeArray*? PlatformNode.get_selection(&self)
{
	NodeRef node = self.lock_node()!;
	defer self.context.unlock_tree();
	@pool()
	{
		List{PlatformNode*} selection;
		selection.init(tmem);
		foreach (item : node.items(&filter))
		{
			if (item.is_selected() ?? false) selection.push(self.context.get_or_create_platform_node(item.full_id()));
		}
		ffi::IUnknown*[] unknowns = mem::temp_array(ffi::IUnknown*, selection.len());
		foreach (i, p : selection) unknowns[i] = p.as_unknown();
		ffi::SafeArray* result = safe_array_from_com_slice(unknowns);
		foreach (p : selection) p.release();
		return result;
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// The vtables. Each function finds its object from the interface pointer and forwards to the methods above.

<* Write a value the method computed to `out` (null pointers are E_POINTER), with a temp allocator (see `@with_temp`). *>
macro int @out(out, #value)
{
	if (!out) return ffi::E_POINTER;
	mem::clear(out, $Typeof(*out)::size);
	int result = ffi::S_OK;
	@with_temp()
	{
		var v = #value;
		if (catch f = v)
		{
			result = hresult(f);
		}
		else
		{
			*out = v;
		}
	};
	return result;
}

// IUnknown of each slot
fn int simple_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_SIMPLE).query_interface(riid, out);
fn uint simple_add_ref(void* this) @local => @from_slot(this, SLOT_SIMPLE).add_ref();
fn uint simple_release(void* this) @local => @from_slot(this, SLOT_SIMPLE).release();
fn int fragment_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_FRAGMENT).query_interface(riid, out);
fn uint fragment_add_ref(void* this) @local => @from_slot(this, SLOT_FRAGMENT).add_ref();
fn uint fragment_release(void* this) @local => @from_slot(this, SLOT_FRAGMENT).release();
fn int fragment_root_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_FRAGMENT_ROOT).query_interface(riid, out);
fn uint fragment_root_add_ref(void* this) @local => @from_slot(this, SLOT_FRAGMENT_ROOT).add_ref();
fn uint fragment_root_release(void* this) @local => @from_slot(this, SLOT_FRAGMENT_ROOT).release();
fn int toggle_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_TOGGLE).query_interface(riid, out);
fn uint toggle_add_ref(void* this) @local => @from_slot(this, SLOT_TOGGLE).add_ref();
fn uint toggle_release(void* this) @local => @from_slot(this, SLOT_TOGGLE).release();
fn int invoke_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_INVOKE).query_interface(riid, out);
fn uint invoke_add_ref(void* this) @local => @from_slot(this, SLOT_INVOKE).add_ref();
fn uint invoke_release(void* this) @local => @from_slot(this, SLOT_INVOKE).release();
fn int value_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_VALUE).query_interface(riid, out);
fn uint value_add_ref(void* this) @local => @from_slot(this, SLOT_VALUE).add_ref();
fn uint value_release(void* this) @local => @from_slot(this, SLOT_VALUE).release();
fn int range_value_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_RANGE_VALUE).query_interface(riid, out);
fn uint range_value_add_ref(void* this) @local => @from_slot(this, SLOT_RANGE_VALUE).add_ref();
fn uint range_value_release(void* this) @local => @from_slot(this, SLOT_RANGE_VALUE).release();
fn int scroll_item_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_SCROLL_ITEM).query_interface(riid, out);
fn uint scroll_item_add_ref(void* this) @local => @from_slot(this, SLOT_SCROLL_ITEM).add_ref();
fn uint scroll_item_release(void* this) @local => @from_slot(this, SLOT_SCROLL_ITEM).release();
fn int selection_item_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_SELECTION_ITEM).query_interface(riid, out);
fn uint selection_item_add_ref(void* this) @local => @from_slot(this, SLOT_SELECTION_ITEM).add_ref();
fn uint selection_item_release(void* this) @local => @from_slot(this, SLOT_SELECTION_ITEM).release();
fn int selection_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_SELECTION).query_interface(riid, out);
fn uint selection_add_ref(void* this) @local => @from_slot(this, SLOT_SELECTION).add_ref();
fn uint selection_release(void* this) @local => @from_slot(this, SLOT_SELECTION).release();
fn int expand_collapse_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_EXPAND_COLLAPSE).query_interface(riid, out);
fn uint expand_collapse_add_ref(void* this) @local => @from_slot(this, SLOT_EXPAND_COLLAPSE).add_ref();
fn uint expand_collapse_release(void* this) @local => @from_slot(this, SLOT_EXPAND_COLLAPSE).release();
fn int window_qi(void* this, ffi::Guid* riid, void** out) @local => @from_slot(this, SLOT_WINDOW).query_interface(riid, out);
fn uint window_add_ref(void* this) @local => @from_slot(this, SLOT_WINDOW).add_ref();
fn uint window_release(void* this) @local => @from_slot(this, SLOT_WINDOW).release();

// IRawElementProviderSimple
fn int simple_get_provider_options(void* this, int* out) @local
{
	if (!out) return ffi::E_POINTER;
	*out = ffi::PROVIDER_OPTIONS_SERVER_SIDE_PROVIDER;
	return ffi::S_OK;
}
fn int simple_get_pattern_provider(void* this, int pattern_id, void** out) @local
	=> @out(out, @from_slot(this, SLOT_SIMPLE).get_pattern_provider(pattern_id));
fn int simple_get_property_value(void* this, int property_id, Variant* out) @local
	=> @out(out, @from_slot(this, SLOT_SIMPLE).get_property_value(property_id));
fn int simple_get_host_raw_element_provider(void* this, void** out) @local
	=> @out(out, @from_slot(this, SLOT_SIMPLE).host_raw_element_provider());

// IRawElementProviderFragment
fn int fragment_navigate(void* this, int direction, void** out) @local
	=> @out(out, @from_slot(this, SLOT_FRAGMENT).navigate(direction));
fn int fragment_get_runtime_id(void* this, ffi::SafeArray** out) @local
	=> @out(out, @from_slot(this, SLOT_FRAGMENT).get_runtime_id());
fn int fragment_get_bounding_rectangle(void* this, ffi::UiaRect* out) @local
	=> @out(out, @from_slot(this, SLOT_FRAGMENT).bounding_rectangle());
fn int fragment_get_embedded_fragment_roots(void* this, ffi::SafeArray** out) @local
{
	if (!out) return ffi::E_POINTER;
	*out = null;
	return ffi::S_OK;
}
fn int fragment_set_focus(void* this) @local => @com(@from_slot(this, SLOT_FRAGMENT).do_action(FOCUS));
fn int fragment_get_fragment_root(void* this, void** out) @local
	=> @out(out, @from_slot(this, SLOT_FRAGMENT).fragment_root());

// IRawElementProviderFragmentRoot
fn int fragment_root_element_provider_from_point(void* this, double x, double y, void** out) @local
	=> @out(out, @from_slot(this, SLOT_FRAGMENT_ROOT).element_provider_from_point(x, y));
fn int fragment_root_get_focus(void* this, void** out) @local
	=> @out(out, @from_slot(this, SLOT_FRAGMENT_ROOT).get_focus());

// IToggleProvider
fn int toggle_toggle(void* this) @local => @com(@from_slot(this, SLOT_TOGGLE).click());
fn int toggle_get_toggle_state(void* this, int* out) @local
	=> @out(out, @from_slot(this, SLOT_TOGGLE).pattern_int(ffi::UIA_TOGGLE_TOGGLE_STATE_PROPERTY_ID));

// IInvokeProvider
fn int invoke_invoke(void* this) @local => @com(@from_slot(this, SLOT_INVOKE).click());

// IValueProvider
fn int value_set_value(void* this, Char16* value) @local
{
	PlatformNode* self = @from_slot(this, SLOT_VALUE);
	int result;
	@with_temp()
	{
		@pool()
		{
			String text = string_from_wide(value, wide_len(value));
			result = @com(self.do_action(SET_VALUE, true, accesskit::action_data::value(text)));
		};
	};
	return result;
}
fn int value_get_value(void* this, Bstr* out) @local => @out(out, @from_slot(this, SLOT_VALUE).value());
fn int value_get_is_read_only(void* this, int* out) @local
	=> @out(out, @from_slot(this, SLOT_VALUE).pattern_bool(ffi::UIA_VALUE_IS_READ_ONLY_PROPERTY_ID));

// IRangeValueProvider
fn int range_value_set_value(void* this, double value) @local
	=> @com(@from_slot(this, SLOT_RANGE_VALUE).do_action(SET_VALUE, true, accesskit::action_data::numeric_value(value)));
fn double? range_value_double(void* this, int property_id) @local => @from_slot(this, SLOT_RANGE_VALUE).pattern_double(property_id);
fn int range_value_get_value(void* this, double* out) @local => @out(out, range_value_double(this, ffi::UIA_RANGE_VALUE_VALUE_PROPERTY_ID));
fn int range_value_get_is_read_only(void* this, int* out) @local
	=> @out(out, @from_slot(this, SLOT_RANGE_VALUE).pattern_bool(ffi::UIA_RANGE_VALUE_IS_READ_ONLY_PROPERTY_ID));
fn int range_value_get_maximum(void* this, double* out) @local => @out(out, range_value_double(this, ffi::UIA_RANGE_VALUE_MAXIMUM_PROPERTY_ID));
fn int range_value_get_minimum(void* this, double* out) @local => @out(out, range_value_double(this, ffi::UIA_RANGE_VALUE_MINIMUM_PROPERTY_ID));
fn int range_value_get_large_change(void* this, double* out) @local => @out(out, range_value_double(this, ffi::UIA_RANGE_VALUE_LARGE_CHANGE_PROPERTY_ID));
fn int range_value_get_small_change(void* this, double* out) @local => @out(out, range_value_double(this, ffi::UIA_RANGE_VALUE_SMALL_CHANGE_PROPERTY_ID));

// IScrollItemProvider
fn int scroll_item_scroll_into_view(void* this) @local => @com(@from_slot(this, SLOT_SCROLL_ITEM).scroll_into_view());

// ISelectionItemProvider
fn int selection_item_select(void* this) @local => @com(@from_slot(this, SLOT_SELECTION_ITEM).set_selected(true));
fn int selection_item_add_to_selection(void* this) @local => @com(@from_slot(this, SLOT_SELECTION_ITEM).set_selected(true));
fn int selection_item_remove_from_selection(void* this) @local => @com(@from_slot(this, SLOT_SELECTION_ITEM).set_selected(false));
fn int selection_item_get_is_selected(void* this, int* out) @local
	=> @out(out, @from_slot(this, SLOT_SELECTION_ITEM).is_selected());
fn int selection_item_get_selection_container(void* this, void** out) @local
	=> @out(out, @from_slot(this, SLOT_SELECTION_ITEM).selection_container());

// ISelectionProvider
fn int selection_get_selection(void* this, ffi::SafeArray** out) @local => @out(out, @from_slot(this, SLOT_SELECTION).get_selection());
fn int selection_get_can_select_multiple(void* this, int* out) @local
	=> @out(out, @from_slot(this, SLOT_SELECTION).pattern_bool(ffi::UIA_SELECTION_CAN_SELECT_MULTIPLE_PROPERTY_ID));
fn int selection_get_is_selection_required(void* this, int* out) @local
	=> @out(out, @from_slot(this, SLOT_SELECTION).pattern_bool(ffi::UIA_SELECTION_IS_SELECTION_REQUIRED_PROPERTY_ID));

// IExpandCollapseProvider
fn int expand_collapse_expand(void* this) @local => @com(@from_slot(this, SLOT_EXPAND_COLLAPSE).set_expanded(true));
fn int expand_collapse_collapse(void* this) @local => @com(@from_slot(this, SLOT_EXPAND_COLLAPSE).set_expanded(false));
fn int expand_collapse_get_state(void* this, int* out) @local
	=> @out(out, @from_slot(this, SLOT_EXPAND_COLLAPSE).pattern_int(ffi::UIA_EXPAND_COLLAPSE_EXPAND_COLLAPSE_STATE_PROPERTY_ID));

// IWindowProvider (Rust: dialogs only answer IsModal and WindowInteractionState)
fn int window_set_visual_state(void* this, int state) @local => ffi::UIA_E_INVALIDOPERATION;
fn int window_close(void* this) @local => ffi::UIA_E_NOTSUPPORTED;
fn int window_wait_for_input_idle(void* this, int ms, int* out) @local => ffi::UIA_E_NOTSUPPORTED;
fn int window_not_supported(void* this, int* out) @local => ffi::UIA_E_NOTSUPPORTED;
fn int window_get_is_modal(void* this, int* out) @local
	=> @out(out, @from_slot(this, SLOT_WINDOW).pattern_bool(ffi::UIA_WINDOW_IS_MODAL_PROPERTY_ID));
fn int window_get_window_interaction_state(void* this, int* out) @local
{
	if (!out) return ffi::E_POINTER;
	*out = ffi::WINDOW_INTERACTION_STATE_READY_FOR_USER_INTERACTION;
	return ffi::S_OK;
}

ffi::IRawElementProviderSimpleVtbl g_simple_vtbl @local = {
	{ &simple_qi, &simple_add_ref, &simple_release },
	&simple_get_provider_options, &simple_get_pattern_provider, &simple_get_property_value, &simple_get_host_raw_element_provider,
};
ffi::IRawElementProviderFragmentVtbl g_fragment_vtbl @local = {
	{ &fragment_qi, &fragment_add_ref, &fragment_release },
	&fragment_navigate, &fragment_get_runtime_id, &fragment_get_bounding_rectangle, &fragment_get_embedded_fragment_roots,
	&fragment_set_focus, &fragment_get_fragment_root,
};
ffi::IRawElementProviderFragmentRootVtbl g_fragment_root_vtbl @local = {
	{ &fragment_root_qi, &fragment_root_add_ref, &fragment_root_release },
	&fragment_root_element_provider_from_point, &fragment_root_get_focus,
};
ffi::IToggleProviderVtbl g_toggle_vtbl @local = {
	{ &toggle_qi, &toggle_add_ref, &toggle_release }, &toggle_toggle, &toggle_get_toggle_state,
};
ffi::IInvokeProviderVtbl g_invoke_vtbl @local = {
	{ &invoke_qi, &invoke_add_ref, &invoke_release }, &invoke_invoke,
};
ffi::IValueProviderVtbl g_value_vtbl @local = {
	{ &value_qi, &value_add_ref, &value_release }, &value_set_value, &value_get_value, &value_get_is_read_only,
};
ffi::IRangeValueProviderVtbl g_range_value_vtbl @local = {
	{ &range_value_qi, &range_value_add_ref, &range_value_release },
	&range_value_set_value, &range_value_get_value, &range_value_get_is_read_only, &range_value_get_maximum,
	&range_value_get_minimum, &range_value_get_large_change, &range_value_get_small_change,
};
ffi::IScrollItemProviderVtbl g_scroll_item_vtbl @local = {
	{ &scroll_item_qi, &scroll_item_add_ref, &scroll_item_release }, &scroll_item_scroll_into_view,
};
ffi::ISelectionItemProviderVtbl g_selection_item_vtbl @local = {
	{ &selection_item_qi, &selection_item_add_ref, &selection_item_release },
	&selection_item_select, &selection_item_add_to_selection, &selection_item_remove_from_selection,
	&selection_item_get_is_selected, &selection_item_get_selection_container,
};
ffi::ISelectionProviderVtbl g_selection_vtbl @local = {
	{ &selection_qi, &selection_add_ref, &selection_release },
	&selection_get_selection, &selection_get_can_select_multiple, &selection_get_is_selection_required,
};
ffi::IExpandCollapseProviderVtbl g_expand_collapse_vtbl @local = {
	{ &expand_collapse_qi, &expand_collapse_add_ref, &expand_collapse_release },
	&expand_collapse_expand, &expand_collapse_collapse, &expand_collapse_get_state,
};
ffi::IWindowProviderVtbl g_window_vtbl @local = {
	{ &window_qi, &window_add_ref, &window_release },
	&window_set_visual_state, &window_close, &window_wait_for_input_idle, &window_not_supported, &window_not_supported,
	&window_get_is_modal, &window_not_supported, &window_get_window_interaction_state, &window_not_supported,
};

<* A new provider with one reference (the caller's), holding a reference to `context`. *>
fn PlatformNode* new_platform_node(Context* context, bool has_node_id, FullNodeId node_id)
{
	context.retain();
	PlatformNode* node = alloc::new(context.allocator, PlatformNode, {
		.vtbls = { &g_simple_vtbl, &g_fragment_vtbl, &g_fragment_root_vtbl, &g_toggle_vtbl, &g_invoke_vtbl, &g_value_vtbl,
		           &g_range_value_vtbl, &g_scroll_item_vtbl, &g_selection_item_vtbl, &g_selection_vtbl,
		           &g_expand_collapse_vtbl, &g_window_vtbl, &g_text_vtbl },
		.context = context,
		.has_node_id = has_node_id,
		.node_id = node_id,
	});
	node.ref_count.store(1);
	return node;
}

<* Constructors of `PlatformNode`. *>
module accesskit_windows::platform_node @feat(WIN32);
import accesskit, accesskit_consumer, accesskit_windows;

<* The provider of node `node_id` (not cached: see `Context.get_or_create_platform_node`). Rust: `PlatformNode::new`. *>
fn PlatformNode* new(Context* context, accesskit_consumer::FullNodeId node_id) => accesskit_windows::new_platform_node(context, true, node_id);

<* The provider of whatever node is the root of the tree. Rust: `PlatformNode::unspecified_root`. *>
fn PlatformNode* unspecified_root(Context* context) => accesskit_windows::new_platform_node(context, false, (accesskit_consumer::FullNodeId)0);
