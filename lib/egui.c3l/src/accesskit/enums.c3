<*
 The enums of AccessKit (generated from accesskit/src/lib.rs by the scratch script gen_accesskit.py; do not edit by
 hand). Values are UPPER_SNAKE_CASE versions of the Rust names; `rust_name` gives the Rust spelling, `serde_name`
 the camelCase name serde uses.
*>
module accesskit;
import std::io;

<*
 The type of an accessibility node.

 The majority of these roles come from the ARIA specification. Reference
 the latest draft for proper usage.

 Like the AccessKit schema as a whole, this list is largely taken
 from Chromium. However, unlike Chromium's alphabetized list, this list
 is ordered roughly by expected usage frequency (with the notable exception
 of `Role::Unknown`). This is more efficient in serialization formats
 where integers use a variable-length encoding.

 (Rust: `accesskit::Role`; `rust_name` gives the Rust spelling of a value.)
*>
enum Role : char
{
	UNKNOWN,
	TEXT_RUN,
	CELL,
	LABEL,
	IMAGE,
	LINK,
	ROW,
	LIST_ITEM,
	<* Contains the bullet, number, or other marker for a list item. *>
	LIST_MARKER,
	TREE_ITEM,
	LIST_BOX_OPTION,
	MENU_ITEM,
	MENU_LIST_OPTION,
	PARAGRAPH,
	<*
	 A generic container that should be ignored by assistive technologies
	 and filtered out of platform accessibility trees. Equivalent to the ARIA
	 `none` or `presentation` role, or to an HTML `div` with no role.
	*>
	GENERIC_CONTAINER,
	CHECK_BOX,
	RADIO_BUTTON,
	TEXT_INPUT,
	BUTTON,
	DEFAULT_BUTTON,
	PANE,
	ROW_HEADER,
	COLUMN_HEADER,
	ROW_GROUP,
	LIST,
	TABLE,
	LAYOUT_TABLE_CELL,
	LAYOUT_TABLE_ROW,
	LAYOUT_TABLE,
	SWITCH,
	MENU,
	MULTILINE_TEXT_INPUT,
	SEARCH_INPUT,
	DATE_INPUT,
	DATE_TIME_INPUT,
	WEEK_INPUT,
	MONTH_INPUT,
	TIME_INPUT,
	EMAIL_INPUT,
	NUMBER_INPUT,
	PASSWORD_INPUT,
	PHONE_NUMBER_INPUT,
	URL_INPUT,
	ABBR,
	ALERT,
	ALERT_DIALOG,
	APPLICATION,
	ARTICLE,
	AUDIO,
	BANNER,
	BLOCKQUOTE,
	CANVAS,
	CAPTION,
	CARET,
	CODE,
	COLOR_WELL,
	COMBO_BOX,
	EDITABLE_COMBO_BOX,
	COMPLEMENTARY,
	COMMENT,
	CONTENT_DELETION,
	CONTENT_INSERTION,
	CONTENT_INFO,
	DEFINITION,
	DESCRIPTION_LIST,
	DETAILS,
	DIALOG,
	DISCLOSURE_TRIANGLE,
	DOCUMENT,
	EMBEDDED_OBJECT,
	EMPHASIS,
	FEED,
	FIGURE_CAPTION,
	FIGURE,
	FOOTER,
	FORM,
	GRID,
	GRID_CELL,
	GROUP,
	HEADER,
	HEADING,
	IFRAME,
	IFRAME_PRESENTATIONAL,
	IME_CANDIDATE,
	KEYBOARD,
	LEGEND,
	LINE_BREAK,
	LIST_BOX,
	LOG,
	MAIN,
	MARK,
	MARQUEE,
	MATH,
	MENU_BAR,
	MENU_ITEM_CHECK_BOX,
	MENU_ITEM_RADIO,
	MENU_LIST_POPUP,
	METER,
	NAVIGATION,
	NOTE,
	PLUGIN_OBJECT,
	PROGRESS_INDICATOR,
	RADIO_GROUP,
	REGION,
	ROOT_WEB_AREA,
	RUBY,
	RUBY_ANNOTATION,
	SCROLL_BAR,
	SCROLL_VIEW,
	SEARCH,
	SECTION,
	SECTION_FOOTER,
	SECTION_HEADER,
	SLIDER,
	SPIN_BUTTON,
	SPLITTER,
	STATUS,
	STRONG,
	SUGGESTION,
	SVG_ROOT,
	TAB,
	TAB_LIST,
	TAB_PANEL,
	TERM,
	TIME,
	TIMER,
	TITLE_BAR,
	TOOLBAR,
	TOOLTIP,
	TREE,
	TREE_GRID,
	VIDEO,
	WEB_VIEW,
	WINDOW,
	PDF_ACTIONABLE_HIGHLIGHT,
	PDF_ROOT,
	GRAPHICS_DOCUMENT,
	GRAPHICS_OBJECT,
	GRAPHICS_SYMBOL,
	DOC_ABSTRACT,
	DOC_ACKNOWLEDGEMENTS,
	DOC_AFTERWORD,
	DOC_APPENDIX,
	DOC_BACK_LINK,
	DOC_BIBLIO_ENTRY,
	DOC_BIBLIOGRAPHY,
	DOC_BIBLIO_REF,
	DOC_CHAPTER,
	DOC_COLOPHON,
	DOC_CONCLUSION,
	DOC_COVER,
	DOC_CREDIT,
	DOC_CREDITS,
	DOC_DEDICATION,
	DOC_ENDNOTE,
	DOC_ENDNOTES,
	DOC_EPIGRAPH,
	DOC_EPILOGUE,
	DOC_ERRATA,
	DOC_EXAMPLE,
	DOC_FOOTNOTE,
	DOC_FOREWORD,
	DOC_GLOSSARY,
	DOC_GLOSS_REF,
	DOC_INDEX,
	DOC_INTRODUCTION,
	DOC_NOTE_REF,
	DOC_NOTICE,
	DOC_PAGE_BREAK,
	DOC_PAGE_FOOTER,
	DOC_PAGE_HEADER,
	DOC_PAGE_LIST,
	DOC_PART,
	DOC_PREFACE,
	DOC_PROLOGUE,
	DOC_PULLQUOTE,
	DOC_QNA,
	DOC_SUBTITLE,
	DOC_TIP,
	DOC_TOC,
	<*
	 Behaves similar to an ARIA grid but is primarily used by Chromium's
	 `TableView` and its subclasses, so they can be exposed correctly
	 on certain platforms.
	*>
	LIST_GRID,
	<*
	 This is just like a multi-line document, but signals that assistive
	 technologies should implement behavior specific to a VT-100-style
	 terminal.
	*>
	TERMINAL,
}

<* The Rust names of the `Role` values, by ordinal. *>
const String[*] ROLE_NAMES @private = {
	"Unknown",
	"TextRun",
	"Cell",
	"Label",
	"Image",
	"Link",
	"Row",
	"ListItem",
	"ListMarker",
	"TreeItem",
	"ListBoxOption",
	"MenuItem",
	"MenuListOption",
	"Paragraph",
	"GenericContainer",
	"CheckBox",
	"RadioButton",
	"TextInput",
	"Button",
	"DefaultButton",
	"Pane",
	"RowHeader",
	"ColumnHeader",
	"RowGroup",
	"List",
	"Table",
	"LayoutTableCell",
	"LayoutTableRow",
	"LayoutTable",
	"Switch",
	"Menu",
	"MultilineTextInput",
	"SearchInput",
	"DateInput",
	"DateTimeInput",
	"WeekInput",
	"MonthInput",
	"TimeInput",
	"EmailInput",
	"NumberInput",
	"PasswordInput",
	"PhoneNumberInput",
	"UrlInput",
	"Abbr",
	"Alert",
	"AlertDialog",
	"Application",
	"Article",
	"Audio",
	"Banner",
	"Blockquote",
	"Canvas",
	"Caption",
	"Caret",
	"Code",
	"ColorWell",
	"ComboBox",
	"EditableComboBox",
	"Complementary",
	"Comment",
	"ContentDeletion",
	"ContentInsertion",
	"ContentInfo",
	"Definition",
	"DescriptionList",
	"Details",
	"Dialog",
	"DisclosureTriangle",
	"Document",
	"EmbeddedObject",
	"Emphasis",
	"Feed",
	"FigureCaption",
	"Figure",
	"Footer",
	"Form",
	"Grid",
	"GridCell",
	"Group",
	"Header",
	"Heading",
	"Iframe",
	"IframePresentational",
	"ImeCandidate",
	"Keyboard",
	"Legend",
	"LineBreak",
	"ListBox",
	"Log",
	"Main",
	"Mark",
	"Marquee",
	"Math",
	"MenuBar",
	"MenuItemCheckBox",
	"MenuItemRadio",
	"MenuListPopup",
	"Meter",
	"Navigation",
	"Note",
	"PluginObject",
	"ProgressIndicator",
	"RadioGroup",
	"Region",
	"RootWebArea",
	"Ruby",
	"RubyAnnotation",
	"ScrollBar",
	"ScrollView",
	"Search",
	"Section",
	"SectionFooter",
	"SectionHeader",
	"Slider",
	"SpinButton",
	"Splitter",
	"Status",
	"Strong",
	"Suggestion",
	"SvgRoot",
	"Tab",
	"TabList",
	"TabPanel",
	"Term",
	"Time",
	"Timer",
	"TitleBar",
	"Toolbar",
	"Tooltip",
	"Tree",
	"TreeGrid",
	"Video",
	"WebView",
	"Window",
	"PdfActionableHighlight",
	"PdfRoot",
	"GraphicsDocument",
	"GraphicsObject",
	"GraphicsSymbol",
	"DocAbstract",
	"DocAcknowledgements",
	"DocAfterword",
	"DocAppendix",
	"DocBackLink",
	"DocBiblioEntry",
	"DocBibliography",
	"DocBiblioRef",
	"DocChapter",
	"DocColophon",
	"DocConclusion",
	"DocCover",
	"DocCredit",
	"DocCredits",
	"DocDedication",
	"DocEndnote",
	"DocEndnotes",
	"DocEpigraph",
	"DocEpilogue",
	"DocErrata",
	"DocExample",
	"DocFootnote",
	"DocForeword",
	"DocGlossary",
	"DocGlossRef",
	"DocIndex",
	"DocIntroduction",
	"DocNoteRef",
	"DocNotice",
	"DocPageBreak",
	"DocPageFooter",
	"DocPageHeader",
	"DocPageList",
	"DocPart",
	"DocPreface",
	"DocPrologue",
	"DocPullquote",
	"DocQna",
	"DocSubtitle",
	"DocTip",
	"DocToc",
	"ListGrid",
	"Terminal",
};

<* The Rust spelling of the value (e.g. "TextRun"); its `Debug` output. *>
fn String Role.rust_name(self) => ROLE_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "textRun"), allocated with `allocator`. *>
fn String Role.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn Role? role_from_serde_name(String name)
{
	foreach (i, n : ROLE_NAMES) if (serde_name_matches(n, name)) return Role::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for Role`. *>
fn sz? Role.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<*
 An action to be taken on an accessibility node.

 (Rust: `accesskit::Action`; `rust_name` gives the Rust spelling of a value.)
*>
enum Action : char
{
	<* Do the equivalent of a single click or tap. *>
	CLICK,
	FOCUS,
	BLUR,
	COLLAPSE,
	EXPAND,
	<* Requires `ActionRequest::data` to be set to `ActionData::CustomAction`. *>
	CUSTOM_ACTION,
	<* Decrement a numeric value by one step. *>
	DECREMENT,
	<* Increment a numeric value by one step. *>
	INCREMENT,
	HIDE_TOOLTIP,
	SHOW_TOOLTIP,
	<*
	 Delete any selected text in the control's text value and
	 insert the specified value in its place, like when typing or pasting.
	 Requires `ActionRequest::data` to be set to `ActionData::Value`.
	*>
	REPLACE_SELECTED_TEXT,
	<* Scroll down by the specified unit. *>
	SCROLL_DOWN,
	<* Scroll left by the specified unit. *>
	SCROLL_LEFT,
	<* Scroll right by the specified unit. *>
	SCROLL_RIGHT,
	<* Scroll up by the specified unit. *>
	SCROLL_UP,
	<*
	 Scroll any scrollable containers to make the target node visible.
	 Optionally set `ActionRequest::data` to `ActionData::ScrollHint`.
	*>
	SCROLL_INTO_VIEW,
	<*
	 Scroll the given object to a specified point in the tree's container
	 (e.g. window). Requires `ActionRequest::data` to be set to
	 `ActionData::ScrollToPoint`.
	*>
	SCROLL_TO_POINT,
	<* Requires `ActionRequest::data` to be set to `ActionData::SetScrollOffset`. *>
	SET_SCROLL_OFFSET,
	<* Requires `ActionRequest::data` to be set to `ActionData::SetTextSelection`. *>
	SET_TEXT_SELECTION,
	<*
	 Don't focus this node, but set it as the sequential focus navigation
	 starting point, so that pressing Tab moves to the next element
	 following this one, for example.
	*>
	SET_SEQUENTIAL_FOCUS_NAVIGATION_STARTING_POINT,
	<*
	 Replace the value of the control with the specified value and
	 reset the selection, if applicable. Requires `ActionRequest::data`
	 to be set to `ActionData::Value` or `ActionData::NumericValue`.
	*>
	SET_VALUE,
	SHOW_CONTEXT_MENU,
}

<* The Rust names of the `Action` values, by ordinal. *>
const String[*] ACTION_NAMES @private = {
	"Click",
	"Focus",
	"Blur",
	"Collapse",
	"Expand",
	"CustomAction",
	"Decrement",
	"Increment",
	"HideTooltip",
	"ShowTooltip",
	"ReplaceSelectedText",
	"ScrollDown",
	"ScrollLeft",
	"ScrollRight",
	"ScrollUp",
	"ScrollIntoView",
	"ScrollToPoint",
	"SetScrollOffset",
	"SetTextSelection",
	"SetSequentialFocusNavigationStartingPoint",
	"SetValue",
	"ShowContextMenu",
};

<* The Rust spelling of the value (e.g. "Focus"); its `Debug` output. *>
fn String Action.rust_name(self) => ACTION_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "focus"), allocated with `allocator`. *>
fn String Action.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn Action? action_from_serde_name(String name)
{
	foreach (i, n : ACTION_NAMES) if (serde_name_matches(n, name)) return Action::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for Action`. *>
fn sz? Action.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::Orientation`; `rust_name` gives the Rust spelling of a value.) *>
enum Orientation : char
{
	<* E.g. most toolbars and separators. *>
	HORIZONTAL,
	<* E.g. menu or combo box. *>
	VERTICAL,
}

<* The Rust names of the `Orientation` values, by ordinal. *>
const String[*] ORIENTATION_NAMES @private = {
	"Horizontal",
	"Vertical",
};

<* The Rust spelling of the value (e.g. "Vertical"); its `Debug` output. *>
fn String Orientation.rust_name(self) => ORIENTATION_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "vertical"), allocated with `allocator`. *>
fn String Orientation.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn Orientation? orientation_from_serde_name(String name)
{
	foreach (i, n : ORIENTATION_NAMES) if (serde_name_matches(n, name)) return Orientation::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for Orientation`. *>
fn sz? Orientation.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::TextDirection`; `rust_name` gives the Rust spelling of a value.) *>
enum TextDirection : char
{
	LEFT_TO_RIGHT,
	RIGHT_TO_LEFT,
	TOP_TO_BOTTOM,
	BOTTOM_TO_TOP,
}

<* The Rust names of the `TextDirection` values, by ordinal. *>
const String[*] TEXT_DIRECTION_NAMES @private = {
	"LeftToRight",
	"RightToLeft",
	"TopToBottom",
	"BottomToTop",
};

<* The Rust spelling of the value (e.g. "RightToLeft"); its `Debug` output. *>
fn String TextDirection.rust_name(self) => TEXT_DIRECTION_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "rightToLeft"), allocated with `allocator`. *>
fn String TextDirection.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn TextDirection? text_direction_from_serde_name(String name)
{
	foreach (i, n : TEXT_DIRECTION_NAMES) if (serde_name_matches(n, name)) return TextDirection::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for TextDirection`. *>
fn sz? TextDirection.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<*
 Indicates if a form control has invalid input or if a web DOM element has an
 `aria-invalid` attribute.

 `aria-invalid`: https://www.w3.org/TR/wai-aria-1.1/#aria-invalid

 (Rust: `accesskit::Invalid`; `rust_name` gives the Rust spelling of a value.)
*>
enum Invalid : char
{
	TRUE,
	GRAMMAR,
	SPELLING,
}

<* The Rust names of the `Invalid` values, by ordinal. *>
const String[*] INVALID_NAMES @private = {
	"True",
	"Grammar",
	"Spelling",
};

<* The Rust spelling of the value (e.g. "Grammar"); its `Debug` output. *>
fn String Invalid.rust_name(self) => INVALID_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "grammar"), allocated with `allocator`. *>
fn String Invalid.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn Invalid? invalid_from_serde_name(String name)
{
	foreach (i, n : INVALID_NAMES) if (serde_name_matches(n, name)) return Invalid::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for Invalid`. *>
fn sz? Invalid.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::Toggled`; `rust_name` gives the Rust spelling of a value.) *>
enum Toggled : char
{
	FALSE,
	TRUE,
	MIXED,
}

<* The Rust names of the `Toggled` values, by ordinal. *>
const String[*] TOGGLED_NAMES @private = {
	"False",
	"True",
	"Mixed",
};

<* The Rust spelling of the value (e.g. "True"); its `Debug` output. *>
fn String Toggled.rust_name(self) => TOGGLED_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "true"), allocated with `allocator`. *>
fn String Toggled.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn Toggled? toggled_from_serde_name(String name)
{
	foreach (i, n : TOGGLED_NAMES) if (serde_name_matches(n, name)) return Toggled::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for Toggled`. *>
fn sz? Toggled.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::SortDirection`; `rust_name` gives the Rust spelling of a value.) *>
enum SortDirection : char
{
	ASCENDING,
	DESCENDING,
	OTHER,
}

<* The Rust names of the `SortDirection` values, by ordinal. *>
const String[*] SORT_DIRECTION_NAMES @private = {
	"Ascending",
	"Descending",
	"Other",
};

<* The Rust spelling of the value (e.g. "Descending"); its `Debug` output. *>
fn String SortDirection.rust_name(self) => SORT_DIRECTION_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "descending"), allocated with `allocator`. *>
fn String SortDirection.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn SortDirection? sort_direction_from_serde_name(String name)
{
	foreach (i, n : SORT_DIRECTION_NAMES) if (serde_name_matches(n, name)) return SortDirection::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for SortDirection`. *>
fn sz? SortDirection.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::AriaCurrent`; `rust_name` gives the Rust spelling of a value.) *>
enum AriaCurrent : char
{
	FALSE,
	TRUE,
	PAGE,
	STEP,
	LOCATION,
	DATE,
	TIME,
}

<* The Rust names of the `AriaCurrent` values, by ordinal. *>
const String[*] ARIA_CURRENT_NAMES @private = {
	"False",
	"True",
	"Page",
	"Step",
	"Location",
	"Date",
	"Time",
};

<* The Rust spelling of the value (e.g. "True"); its `Debug` output. *>
fn String AriaCurrent.rust_name(self) => ARIA_CURRENT_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "true"), allocated with `allocator`. *>
fn String AriaCurrent.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn AriaCurrent? aria_current_from_serde_name(String name)
{
	foreach (i, n : ARIA_CURRENT_NAMES) if (serde_name_matches(n, name)) return AriaCurrent::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for AriaCurrent`. *>
fn sz? AriaCurrent.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::AutoComplete`; `rust_name` gives the Rust spelling of a value.) *>
enum AutoComplete : char
{
	INLINE,
	LIST,
	BOTH,
}

<* The Rust names of the `AutoComplete` values, by ordinal. *>
const String[*] AUTO_COMPLETE_NAMES @private = {
	"Inline",
	"List",
	"Both",
};

<* The Rust spelling of the value (e.g. "List"); its `Debug` output. *>
fn String AutoComplete.rust_name(self) => AUTO_COMPLETE_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "list"), allocated with `allocator`. *>
fn String AutoComplete.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn AutoComplete? auto_complete_from_serde_name(String name)
{
	foreach (i, n : AUTO_COMPLETE_NAMES) if (serde_name_matches(n, name)) return AutoComplete::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for AutoComplete`. *>
fn sz? AutoComplete.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::Live`; `rust_name` gives the Rust spelling of a value.) *>
enum Live : char
{
	OFF,
	POLITE,
	ASSERTIVE,
}

<* The Rust names of the `Live` values, by ordinal. *>
const String[*] LIVE_NAMES @private = {
	"Off",
	"Polite",
	"Assertive",
};

<* The Rust spelling of the value (e.g. "Polite"); its `Debug` output. *>
fn String Live.rust_name(self) => LIVE_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "polite"), allocated with `allocator`. *>
fn String Live.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn Live? live_from_serde_name(String name)
{
	foreach (i, n : LIVE_NAMES) if (serde_name_matches(n, name)) return Live::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for Live`. *>
fn sz? Live.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::HasPopup`; `rust_name` gives the Rust spelling of a value.) *>
enum HasPopup : char
{
	MENU,
	LISTBOX,
	TREE,
	GRID,
	DIALOG,
}

<* The Rust names of the `HasPopup` values, by ordinal. *>
const String[*] HAS_POPUP_NAMES @private = {
	"Menu",
	"Listbox",
	"Tree",
	"Grid",
	"Dialog",
};

<* The Rust spelling of the value (e.g. "Listbox"); its `Debug` output. *>
fn String HasPopup.rust_name(self) => HAS_POPUP_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "listbox"), allocated with `allocator`. *>
fn String HasPopup.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn HasPopup? has_popup_from_serde_name(String name)
{
	foreach (i, n : HAS_POPUP_NAMES) if (serde_name_matches(n, name)) return HasPopup::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for HasPopup`. *>
fn sz? HasPopup.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::ListStyle`; `rust_name` gives the Rust spelling of a value.) *>
enum ListStyle : char
{
	CIRCLE,
	DISC,
	IMAGE,
	NUMERIC,
	SQUARE,
	<* Language specific ordering (alpha, roman, cjk-ideographic, etc...) *>
	OTHER,
}

<* The Rust names of the `ListStyle` values, by ordinal. *>
const String[*] LIST_STYLE_NAMES @private = {
	"Circle",
	"Disc",
	"Image",
	"Numeric",
	"Square",
	"Other",
};

<* The Rust spelling of the value (e.g. "Disc"); its `Debug` output. *>
fn String ListStyle.rust_name(self) => LIST_STYLE_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "disc"), allocated with `allocator`. *>
fn String ListStyle.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn ListStyle? list_style_from_serde_name(String name)
{
	foreach (i, n : LIST_STYLE_NAMES) if (serde_name_matches(n, name)) return ListStyle::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for ListStyle`. *>
fn sz? ListStyle.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::TextAlign`; `rust_name` gives the Rust spelling of a value.) *>
enum TextAlign : char
{
	LEFT,
	RIGHT,
	CENTER,
	JUSTIFY,
}

<* The Rust names of the `TextAlign` values, by ordinal. *>
const String[*] TEXT_ALIGN_NAMES @private = {
	"Left",
	"Right",
	"Center",
	"Justify",
};

<* The Rust spelling of the value (e.g. "Right"); its `Debug` output. *>
fn String TextAlign.rust_name(self) => TEXT_ALIGN_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "right"), allocated with `allocator`. *>
fn String TextAlign.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn TextAlign? text_align_from_serde_name(String name)
{
	foreach (i, n : TEXT_ALIGN_NAMES) if (serde_name_matches(n, name)) return TextAlign::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for TextAlign`. *>
fn sz? TextAlign.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::VerticalOffset`; `rust_name` gives the Rust spelling of a value.) *>
enum VerticalOffset : char
{
	SUBSCRIPT,
	SUPERSCRIPT,
}

<* The Rust names of the `VerticalOffset` values, by ordinal. *>
const String[*] VERTICAL_OFFSET_NAMES @private = {
	"Subscript",
	"Superscript",
};

<* The Rust spelling of the value (e.g. "Superscript"); its `Debug` output. *>
fn String VerticalOffset.rust_name(self) => VERTICAL_OFFSET_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "superscript"), allocated with `allocator`. *>
fn String VerticalOffset.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn VerticalOffset? vertical_offset_from_serde_name(String name)
{
	foreach (i, n : VERTICAL_OFFSET_NAMES) if (serde_name_matches(n, name)) return VerticalOffset::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for VerticalOffset`. *>
fn sz? VerticalOffset.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<* (Rust: `accesskit::TextDecorationStyle`; `rust_name` gives the Rust spelling of a value.) *>
enum TextDecorationStyle : char
{
	SOLID,
	DOTTED,
	DASHED,
	DOUBLE,
	WAVY,
}

<* The Rust names of the `TextDecorationStyle` values, by ordinal. *>
const String[*] TEXT_DECORATION_STYLE_NAMES @private = {
	"Solid",
	"Dotted",
	"Dashed",
	"Double",
	"Wavy",
};

<* The Rust spelling of the value (e.g. "Dotted"); its `Debug` output. *>
fn String TextDecorationStyle.rust_name(self) => TEXT_DECORATION_STYLE_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "dotted"), allocated with `allocator`. *>
fn String TextDecorationStyle.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn TextDecorationStyle? text_decoration_style_from_serde_name(String name)
{
	foreach (i, n : TEXT_DECORATION_STYLE_NAMES) if (serde_name_matches(n, name)) return TextDecorationStyle::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for TextDecorationStyle`. *>
fn sz? TextDecorationStyle.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<*
 The amount by which to scroll in the direction specified by one of the
 `Scroll` actions.

 (Rust: `accesskit::ScrollUnit`; `rust_name` gives the Rust spelling of a value.)
*>
enum ScrollUnit : char
{
	<*
	 A single item of a list, line of text (for vertical scrolling),
	 character (for horizontal scrolling), or an approximation of
	 one of these.
	*>
	ITEM,
	<* The amount of content that fits in the viewport. *>
	PAGE,
}

<* The Rust names of the `ScrollUnit` values, by ordinal. *>
const String[*] SCROLL_UNIT_NAMES @private = {
	"Item",
	"Page",
};

<* The Rust spelling of the value (e.g. "Page"); its `Debug` output. *>
fn String ScrollUnit.rust_name(self) => SCROLL_UNIT_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "page"), allocated with `allocator`. *>
fn String ScrollUnit.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn ScrollUnit? scroll_unit_from_serde_name(String name)
{
	foreach (i, n : SCROLL_UNIT_NAMES) if (serde_name_matches(n, name)) return ScrollUnit::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for ScrollUnit`. *>
fn sz? ScrollUnit.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

<*
 A suggestion about where the node being scrolled into view should be
 positioned relative to the edges of the scrollable container.

 (Rust: `accesskit::ScrollHint`; `rust_name` gives the Rust spelling of a value.)
*>
enum ScrollHint : char
{
	TOP_LEFT,
	BOTTOM_RIGHT,
	TOP_EDGE,
	BOTTOM_EDGE,
	LEFT_EDGE,
	RIGHT_EDGE,
}

<* The Rust names of the `ScrollHint` values, by ordinal. *>
const String[*] SCROLL_HINT_NAMES @private = {
	"TopLeft",
	"BottomRight",
	"TopEdge",
	"BottomEdge",
	"LeftEdge",
	"RightEdge",
};

<* The Rust spelling of the value (e.g. "BottomRight"); its `Debug` output. *>
fn String ScrollHint.rust_name(self) => SCROLL_HINT_NAMES[self.ordinal];
<* The serde name of the value (camelCase, e.g. "bottomRight"), allocated with `allocator`. *>
fn String ScrollHint.serde_name(self, Allocator allocator = tmem) => serde_name_of(self.rust_name(), allocator);
<*
 The value with the serde (camelCase) name `name`.
 @return? NOT_SET
*>
fn ScrollHint? scroll_hint_from_serde_name(String name)
{
	foreach (i, n : SCROLL_HINT_NAMES) if (serde_name_matches(n, name)) return ScrollHint::from_ordinal(i);
	return NOT_SET~;
}
<* Rust: `Debug for ScrollHint`. *>
fn sz? ScrollHint.to_format(&self, Formatter* f) @dynamic => f.print(self.rust_name());

