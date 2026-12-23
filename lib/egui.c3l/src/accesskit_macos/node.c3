<*
 accesskit_macos: node.rs, the Objective-C class `AccessKitNode` (Rust: `PlatformNode`), a subclass of
 NSAccessibilityElement created at run time with one instance per AccessKit node that AppKit asked for.

 Each method resolves the node through its context (the AccessKit tree) and answers with what node_logic.c3 /
 text_logic.c3 compute, converted to Cocoa values; a node whose context was dropped, or whose AccessKit node no
 longer exists, answers nil / NO / zero (Rust: `resolve(..).unwrap_or(..)`).

 C3: the instance variable points to a `PlatformNodeIvars` allocated with the context's allocator; it holds a weak
 reference on the context and is freed by `dealloc`.
*>
module accesskit_macos @feat(MACOS);
import accesskit, accesskit_consumer, egui_cocoa::objc, std::collections::list;

alias NodeRef @local = accesskit_consumer::NodeRef;
alias FullNodeId @local = accesskit_consumer::FullNodeId;
alias Rect @local = accesskit::Rect;
alias Point @local = accesskit::Point;
alias Color @local = accesskit::Color;

// Method type encodings (BOOL is `signed char` on x86_64 and `bool` on arm64).
const ZString T_BOOL @local = env::AARCH64 ??? "B@:" : "c@:";
const ZString T_VOID_BOOL @local = env::AARCH64 ??? "v@:B" : "v@:c";
const ZString T_BOOL_SEL @local = env::AARCH64 ??? "B@::" : "c@::";
const ZString T_ID @local = "@@:";
const ZString T_ID_ID @local = "@@:@";
const ZString T_VOID @local = "v@:";
const ZString T_VOID_ID @local = "v@:@";
const ZString T_RECT @local = "{CGRect={CGPoint=dd}{CGSize=dd}}@:";
const ZString T_RECT_RANGE @local = "{CGRect={CGPoint=dd}{CGSize=dd}}@:{_NSRange=QQ}";
const ZString T_LONG @local = "q@:";
const ZString T_LONG_LONG @local = "q@:q";
const ZString T_RANGE @local = "{_NSRange=QQ}@:";
const ZString T_RANGE_LONG @local = "{_NSRange=QQ}@:q";
const ZString T_RANGE_POINT @local = "{_NSRange=QQ}@:{CGPoint=dd}";
const ZString T_ID_RANGE @local = "@@:{_NSRange=QQ}";
const ZString T_VOID_RANGE @local = "v@:{_NSRange=QQ}";

const NSRect NS_RECT_ZERO @local = { { 0, 0 }, { 0, 0 } };

<* The instance variables of a PlatformNode (Rust: `PlatformNodeIvars`). *>
struct PlatformNodeIvars
{
	<* Weak reference (Rust: `Weak<Context>`). *>
	Context* context;
	FullNodeId node_id;
	Allocator allocator;
}

ObjcClass g_node_class @local;
sz g_node_ivar_offset @local;

<* The byte offset of the PlatformNode instance variable. *>
fn sz platform_node_ivar_offset() => g_node_ivar_offset;

<*
 The `AccessKitNode` class, registered on first use (Rust: `declare_class!(PlatformNode)`).
 @return? objc::CLASS_DEFINITION_FAILED
*>
fn ObjcClass? platform_node_class()
{
	if (g_node_class) return g_node_class;
	g_node_class = objc::define_class("NSAccessibilityElement", "AccessKitNode", "accessKitIvars", &g_node_ivar_offset, &add_node_methods)!;
	return g_node_class;
}

fn void add_node_methods(ObjcClass cls) @local
{
	objc::add_method(cls, "dealloc", (ObjcImp)&node_dealloc, T_VOID);
	objc::add_method(cls, "accessibilityParent", (ObjcImp)&node_parent, T_ID);
	objc::add_method(cls, "accessibilityWindow", (ObjcImp)&node_window, T_ID);
	objc::add_method(cls, "accessibilityTopLevelUIElement", (ObjcImp)&node_window, T_ID);
	objc::add_method(cls, "accessibilityChildren", (ObjcImp)&node_children, T_ID);
	objc::add_method(cls, "accessibilityChildrenInNavigationOrder", (ObjcImp)&node_children, T_ID);
	objc::add_method(cls, "accessibilitySelectedChildren", (ObjcImp)&node_selected_children, T_ID);
	objc::add_method(cls, "accessibilityFrame", (ObjcImp)&node_frame, T_RECT);
	objc::add_method(cls, "accessibilityRole", (ObjcImp)&node_role, T_ID);
	objc::add_method(cls, "accessibilitySubrole", (ObjcImp)&node_sub_role, T_ID);
	objc::add_method(cls, "accessibilityRoleDescription", (ObjcImp)&node_role_description, T_ID);
	objc::add_method(cls, "accessibilityIdentifier", (ObjcImp)&node_identifier, T_ID);
	objc::add_method(cls, "accessibilityTitle", (ObjcImp)&node_title, T_ID);
	objc::add_method(cls, "accessibilityHelp", (ObjcImp)&node_description, T_ID);
	objc::add_method(cls, "accessibilityPlaceholderValue", (ObjcImp)&node_placeholder, T_ID);
	objc::add_method(cls, "accessibilityValue", (ObjcImp)&node_value, T_ID);
	objc::add_method(cls, "setAccessibilityValue:", (ObjcImp)&node_set_value, T_VOID_ID);
	objc::add_method(cls, "accessibilityMinValue", (ObjcImp)&node_min_value, T_ID);
	objc::add_method(cls, "accessibilityMaxValue", (ObjcImp)&node_max_value, T_ID);
	objc::add_method(cls, "accessibilityURL", (ObjcImp)&node_url, T_ID);
	objc::add_method(cls, "accessibilityOrientation", (ObjcImp)&node_orientation, T_LONG);
	objc::add_method(cls, "isAccessibilityElement", (ObjcImp)&node_is_accessibility_element, T_BOOL);
	objc::add_method(cls, "isAccessibilityFocused", (ObjcImp)&node_is_focused, T_BOOL);
	objc::add_method(cls, "isAccessibilityEnabled", (ObjcImp)&node_is_enabled, T_BOOL);
	objc::add_method(cls, "setAccessibilityFocused:", (ObjcImp)&node_set_focused, T_VOID_BOOL);
	objc::add_method(cls, "accessibilityPerformPress", (ObjcImp)&node_press, T_BOOL);
	objc::add_method(cls, "accessibilityPerformIncrement", (ObjcImp)&node_increment, T_BOOL);
	objc::add_method(cls, "accessibilityPerformDecrement", (ObjcImp)&node_decrement, T_BOOL);
	objc::add_method(cls, "accessibilityNotifiesWhenDestroyed", (ObjcImp)&node_notifies_when_destroyed, T_BOOL);
	objc::add_method(cls, "accessibilityNumberOfCharacters", (ObjcImp)&node_number_of_characters, T_LONG);
	objc::add_method(cls, "accessibilitySelectedText", (ObjcImp)&node_selected_text, T_ID);
	objc::add_method(cls, "accessibilitySelectedTextRange", (ObjcImp)&node_selected_text_range, T_RANGE);
	objc::add_method(cls, "accessibilityInsertionPointLineNumber", (ObjcImp)&node_insertion_point_line_number, T_LONG);
	objc::add_method(cls, "accessibilityRangeForLine:", (ObjcImp)&node_range_for_line, T_RANGE_LONG);
	objc::add_method(cls, "accessibilityRangeForPosition:", (ObjcImp)&node_range_for_position, T_RANGE_POINT);
	objc::add_method(cls, "accessibilityStringForRange:", (ObjcImp)&node_string_for_range, T_ID_RANGE);
	objc::add_method(cls, "accessibilityAttributedStringForRange:", (ObjcImp)&node_attributed_string_for_range, T_ID_RANGE);
	objc::add_method(cls, "accessibilityFrameForRange:", (ObjcImp)&node_frame_for_range, T_RECT_RANGE);
	objc::add_method(cls, "accessibilityLineForIndex:", (ObjcImp)&node_line_for_index, T_LONG_LONG);
	objc::add_method(cls, "accessibilityRangeForIndex:", (ObjcImp)&node_range_for_index, T_RANGE_LONG);
	objc::add_method(cls, "accessibilityStyleRangeForIndex:", (ObjcImp)&node_style_range_for_index, T_RANGE_LONG);
	objc::add_method(cls, "setAccessibilitySelectedTextRange:", (ObjcImp)&node_set_selected_text_range, T_VOID_RANGE);
	objc::add_method(cls, "isAccessibilityRequired", (ObjcImp)&node_is_required, T_BOOL);
	objc::add_method(cls, "isAccessibilitySelected", (ObjcImp)&node_is_selected, T_BOOL);
	objc::add_method(cls, "setAccessibilitySelected:", (ObjcImp)&node_set_selected, T_VOID_BOOL);
	objc::add_method(cls, "accessibilityAttributeValue:", (ObjcImp)&node_attribute_value, T_ID_ID);
	objc::add_method(cls, "accessibilityRows", (ObjcImp)&node_rows, T_ID);
	objc::add_method(cls, "accessibilitySelectedRows", (ObjcImp)&node_selected_children, T_ID);
	objc::add_method(cls, "accessibilityPerformPick", (ObjcImp)&node_pick, T_BOOL);
	objc::add_method(cls, "accessibilityLinkedUIElements", (ObjcImp)&node_linked_ui_elements, T_ID);
	objc::add_method(cls, "accessibilityTabs", (ObjcImp)&node_tabs, T_ID);
	objc::add_method(cls, "isAccessibilityModal", (ObjcImp)&node_is_modal, T_BOOL);
	// We discovered through experimentation that when mixing the newer
	// NSAccessibility protocols with the older informal protocol,
	// the platform uses both protocols to discover which actions are
	// available and then perform actions. That means our implementation
	// of the legacy methods below only needs to cover actions not already
	// handled by the newer methods.
	objc::add_method(cls, "accessibilityActionNames", (ObjcImp)&node_action_names, T_ID);
	objc::add_method(cls, "accessibilityPerformAction:", (ObjcImp)&node_perform_action, T_VOID_ID);
	objc::add_method(cls, "isAccessibilitySelectorAllowed:", (ObjcImp)&node_is_selector_allowed, T_BOOL_SEL);
}

<* The resolved node of a PlatformNode, and its context (Rust: `PlatformNode::resolve_with_context`). *>
fn bool resolve(ObjcId this, NodeRef* node, Context** context) @local
{
	PlatformNodeIvars* ivars = objc::get_ptr_ivar(this, g_node_ivar_offset);
	if (!ivars || !ivars.context || !ivars.context.is_alive()) return false;
	NodeRef? resolved = ivars.context.tree.get_state().node_by_id(ivars.node_id);
	if (catch resolved) return false;
	*node = resolved;
	*context = ivars.context;
	return true;
}

<* An autoreleased NSArray of the platform nodes of `nodes`. *>
fn ObjcId platform_node_array(Context* context, NodeRef[] nodes) @local
{
	@pool()
	{
		ObjcId[] objects = alloc::new_array(tmem, ObjcId, nodes.len);
		foreach (i, &node : nodes) objects[i] = context.get_or_create_platform_node(node.full_id());
		return ns_array(objects);
	};
}

<* The view's own `accessibilityParent` (the window), autoreleased. *>
fn ObjcId view_parent(Context* context) @local
{
	ObjcId view = context.view.load();
	return view ? objc::msg(MsgId, view, "accessibilityParent") : null;
}

fn void node_dealloc(ObjcId this, ObjcSel cmd) @local
{
	PlatformNodeIvars* ivars = objc::get_ptr_ivar(this, g_node_ivar_offset);
	if (ivars)
	{
		objc::set_ptr_ivar(this, g_node_ivar_offset, null);
		Context* context = ivars.context;
		alloc::free(ivars.allocator, ivars);
		if (context) context.weak_release();
	}
	msg_super(MsgSuperVoid, this, objc::class_named("NSAccessibilityElement"), "dealloc");
}

fn ObjcId node_parent(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	if (try parent = node.filtered_parent(&filter)) return retain_autorelease(context.get_or_create_platform_node(parent.full_id()));
	return view_parent(context);
}

<* `accessibilityWindow` and `accessibilityTopLevelUIElement`: the view's parent. *>
fn ObjcId node_window(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	return view_parent(context);
}

<* `accessibilityChildren` and `accessibilityChildrenInNavigationOrder` (for now, we assume the children are in navigation order). *>
fn ObjcId node_children(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		return platform_node_array(context, node.filtered_children(&filter, null, tmem));
	};
}

<* `accessibilitySelectedChildren` and `accessibilitySelectedRows`. *>
fn ObjcId node_selected_children(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		if (try items = selected_items(&node, tmem)) return platform_node_array(context, items);
		return null;
	};
}

fn NSRect node_frame(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return NS_RECT_ZERO;
	ObjcId view = context.view.load();
	if (!view) return NS_RECT_ZERO;
	if (try rect = node.bounding_box()) return to_ns_rect(view, rect);
	if (node.is_root()) return objc::msg_rect(view, "accessibilityFrame");
	return NS_RECT_ZERO;
}

fn ObjcId node_role(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return objc::ns_string(ROLE_UNKNOWN);
	return objc::ns_string(ns_role(&node));
}

fn ObjcId node_sub_role(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	return @ns_string_or_nil(ns_sub_role(&node));
}

fn ObjcId node_role_description(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	if (try role_description = node.role_description()) return objc::ns_string(role_description);
	return msg_super(MsgSuperId, this, objc::class_named("NSAccessibilityElement"), "accessibilityRoleDescription");
}

fn ObjcId node_identifier(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	return @ns_string_or_nil(node.author_id());
}

fn ObjcId node_title(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		NodeWrapper wrapper = { &node };
		return @ns_string_or_nil(wrapper.title(tmem));
	};
}

<* `accessibilityHelp`: the description. *>
fn ObjcId node_description(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	NodeWrapper wrapper = { &node };
	return @ns_string_or_nil(wrapper.description());
}

fn ObjcId node_placeholder(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	NodeWrapper wrapper = { &node };
	return @ns_string_or_nil(wrapper.placeholder());
}

fn ObjcId node_value(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		NodeWrapper wrapper = { &node };
		Value? value = wrapper.value(tmem);
		if (catch value) return null;
		switch (value.kind)
		{
			case BOOL: return ns_number_bool(value.bool_value);
			case NUMBER: return ns_number_double(value.number);
			case STRING: return objc::ns_string(value.string);
		}
	};
}

fn void node_set_value(ObjcId this, ObjcSel cmd, ObjcId value) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return;
	context.retain();
	defer context.release();
	if (is_kind_of(value, objc::class_named("NSString")))
	{
		@pool()
		{
			String? string = objc::string_from_ns(tmem, value);
			set_string_value(&node, string ?? "", context.action_handler);
		};
	}
	else if (is_kind_of(value, objc::class_named("NSNumber")))
	{
		set_numeric_value(&node, objc::msg(MsgDouble, value, "doubleValue"), context.action_handler);
	}
}

fn ObjcId node_min_value(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	if (try value = node.min_numeric_value()) return ns_number_double(value);
	return null;
}

fn ObjcId node_max_value(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	if (try value = node.max_numeric_value()) return ns_number_double(value);
	return null;
}

fn ObjcId node_url(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	if (try value = url(&node)) return objc::msg(MsgIdId, objc::class_named("NSURL"), "URLWithString:", objc::ns_string(value));
	return null;
}

fn NSInteger node_orientation(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return NS_ORIENTATION_UNKNOWN;
	return ns_orientation(&node);
}

fn bool node_is_accessibility_element(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	return resolve(this, &node, &context) && is_accessibility_element(&node);
}

fn bool node_is_focused(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	return resolve(this, &node, &context) && is_accessibility_focused(&node);
}

fn bool node_is_enabled(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	return resolve(this, &node, &context) && is_accessibility_enabled(&node);
}

fn void node_set_focused(ObjcId this, ObjcSel cmd, bool focused) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return;
	context.retain();
	defer context.release();
	set_focused(&node, focused, context.action_handler);
}

fn bool node_press(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return false;
	context.retain();
	defer context.release();
	return perform_press(&node, context.action_handler);
}

fn bool node_increment(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return false;
	context.retain();
	defer context.release();
	return perform_increment(&node, context.action_handler);
}

fn bool node_decrement(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return false;
	context.retain();
	defer context.release();
	return perform_decrement(&node, context.action_handler);
}

fn bool node_notifies_when_destroyed(ObjcId this, ObjcSel cmd) @local => true;

fn NSInteger node_number_of_characters(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return 0;
	return number_of_characters(&node);
}

fn ObjcId node_selected_text(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		return @ns_string_or_nil(selected_text(&node, tmem));
	};
}

fn NSRange node_selected_text_range(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return { 0, 0 };
	return selected_text_range(&node);
}

fn NSInteger node_insertion_point_line_number(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return 0;
	return insertion_point_line_number(&node);
}

fn NSRange node_range_for_line(ObjcId this, ObjcSel cmd, NSInteger line_index) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return { 0, 0 };
	return range_for_line(&node, line_index);
}

fn NSRange node_range_for_position(ObjcId this, ObjcSel cmd, NSPoint point) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return { 0, 0 };
	ObjcId view = context.view.load();
	if (!view || !node.supports_text_ranges()) return { 0, 0 };
	Point local = from_ns_point(view, &node, point) ?? (Point){ 0, 0 };
	return range_for_point(&node, local);
}

fn ObjcId node_string_for_range(ObjcId this, ObjcSel cmd, NSRange range) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		return @ns_string_or_nil(string_for_range(&node, range, tmem));
	};
}

<* A text attribute color: the CGColor of an sRGB NSColor (Rust: `util::to_color_attribute`). *>
fn ObjcId to_color_attribute(Color color) @local
{
	ObjcId ns_color = objc::msg(MsgIdDouble4, objc::class_named("NSColor"), "colorWithSRGBRed:green:blue:alpha:",
		color_channel_to_f64(color.r), color_channel_to_f64(color.g), color_channel_to_f64(color.b), color_channel_to_f64(color.a));
	return ns_color ? objc::msg(MsgPtr, ns_color, "CGColor") : null;
}

fn void dict_set(ObjcId dict, ObjcId key, ObjcId value) @local
{
	if (value && key) objc::msg(MsgVoidIdId, dict, "setObject:forKey:", value, key);
}

fn ObjcId node_attributed_string_for_range(ObjcId this, ObjcSel cmd, NSRange range) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		AttributedRun[]? runs = attributed_string_runs(&node, range, tmem);
		if (catch runs) return null;
		ObjcId result = objc::msg(MsgId, objc::msg(MsgId, objc::class_named("NSMutableAttributedString"), "alloc"), "init");
		if (!result) return null;
		objc::msg(MsgVoid, result, "beginEditing");
		ObjcClass dictionary = objc::class_named("NSMutableDictionary");
		foreach (&run : runs)
		{
			ObjcId attrs = objc::msg(MsgId, dictionary, "dictionary");
			if (run.has_background_color)
			{
				dict_set(attrs, @appkit_string("NSAccessibilityBackgroundColorTextAttribute", "AXBackgroundColor"), to_color_attribute(run.background_color));
			}
			if (run.has_foreground_color)
			{
				dict_set(attrs, @appkit_string("NSAccessibilityForegroundColorTextAttribute", "AXForegroundColor"), to_color_attribute(run.foreground_color));
			}
			if (run.has_font_attributes())
			{
				ObjcId font_attrs = objc::msg(MsgId, dictionary, "dictionary");
				if (run.has_font_family) dict_set(font_attrs, @appkit_string("NSAccessibilityFontFamilyKey", "AXFontFamily"), objc::ns_string(run.font_family));
				if (run.has_font_size) dict_set(font_attrs, @appkit_string("NSAccessibilityFontSizeKey", "AXFontSize"), ns_number_float(run.font_size));
				if (run.bold) dict_set(font_attrs, objc::ns_string("AXFontBold"), ns_number_bool(true));
				if (run.italic) dict_set(font_attrs, objc::ns_string("AXFontItalic"), ns_number_bool(true));
				dict_set(attrs, @appkit_string("NSAccessibilityFontTextAttribute", "AXFont"), font_attrs);
			}
			if (run.has_underline)
			{
				dict_set(attrs, @appkit_string("NSAccessibilityUnderlineTextAttribute", "AXUnderline"), ns_number_bool(true));
				dict_set(attrs, @appkit_string("NSAccessibilityUnderlineColorTextAttribute", "AXUnderlineColor"), to_color_attribute(run.underline_color));
			}
			if (run.has_strikethrough)
			{
				dict_set(attrs, @appkit_string("NSAccessibilityStrikethroughTextAttribute", "AXStrikethrough"), ns_number_bool(true));
				dict_set(attrs, @appkit_string("NSAccessibilityStrikethroughColorTextAttribute", "AXStrikethroughColor"), to_color_attribute(run.strikethrough_color));
			}
			if (run.has_language)
			{
				dict_set(attrs, @appkit_string("NSAccessibilityLanguageTextAttribute", "AXLanguageText"), objc::ns_string(run.language));
			}
			if (run.has_text_align)
			{
				dict_set(attrs, @appkit_string("NSAccessibilityTextAlignmentAttribute", "AXTextAlignment"), ns_number_long(run.ns_text_align));
			}
			ObjcId part = objc::msg(MsgId, objc::class_named("NSAttributedString"), "alloc");
			part = objc::msg(MsgIdIdId, part, "initWithString:attributes:", objc::ns_string(run.text), attrs);
			if (part)
			{
				objc::msg(MsgVoidId, result, "appendAttributedString:", part);
				objc::release(part);
			}
		}
		objc::msg(MsgVoid, result, "endEditing");
		return objc::msg(MsgId, result, "autorelease");
	};
}

fn NSRect node_frame_for_range(ObjcId this, ObjcSel cmd, NSRange range) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return NS_RECT_ZERO;
	ObjcId view = context.view.load();
	if (!view) return NS_RECT_ZERO;
	if (try rect = frame_for_range(&node, range)) return to_ns_rect(view, rect);
	return NS_RECT_ZERO;
}

fn NSInteger node_line_for_index(ObjcId this, ObjcSel cmd, NSInteger index) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return 0;
	return line_for_index(&node, index);
}

fn NSRange node_range_for_index(ObjcId this, ObjcSel cmd, NSInteger index) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return { 0, 0 };
	return range_for_index(&node, index);
}

fn NSRange node_style_range_for_index(ObjcId this, ObjcSel cmd, NSInteger index) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return { 0, 0 };
	return style_range_for_index(&node, index);
}

fn void node_set_selected_text_range(ObjcId this, ObjcSel cmd, NSRange range) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return;
	context.retain();
	defer context.release();
	set_selected_text_range(&node, range, context.action_handler);
}

fn bool node_is_required(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	return resolve(this, &node, &context) && is_accessibility_required(&node);
}

fn bool node_is_selected(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	return resolve(this, &node, &context) && is_accessibility_selected(&node);
}

fn void node_set_selected(ObjcId this, ObjcSel cmd, bool selected) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return;
	context.retain();
	defer context.release();
	set_selected(&node, selected, context.action_handler);
}

fn ObjcId node_attribute_value(ObjcId this, ObjcSel cmd, ObjcId attribute) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		String name = objc::string_from_ns(tmem, attribute) ?? "";
		return @ns_string_or_nil(attribute_value(&node, name));
	};
}

fn ObjcId node_rows(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		if (try items = rows(&node, tmem)) return platform_node_array(context, items);
		return null;
	};
}

fn bool node_pick(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return false;
	context.retain();
	defer context.release();
	return perform_pick(&node, context.action_handler);
}

fn ObjcId node_linked_ui_elements(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		if (try linked = linked_ui_elements(&node, tmem)) return platform_node_array(context, linked);
		return null;
	};
}

fn ObjcId node_tabs(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return null;
	@pool()
	{
		if (try found = tabs(&node, tmem)) return platform_node_array(context, found);
		return null;
	};
}

fn bool node_is_modal(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	return resolve(this, &node, &context) && is_accessibility_modal(&node);
}

fn ObjcId node_action_names(ObjcId this, ObjcSel cmd) @local
{
	NodeRef node;
	Context* context;
	if (resolve(this, &node, &context) && has_scroll_to_visible_action(&node))
	{
		ObjcId[1] names = { objc::ns_string(SCROLL_TO_VISIBLE_ACTION) };
		return ns_array(&names);
	}
	return ns_array({});
}

fn void node_perform_action(ObjcId this, ObjcSel cmd, ObjcId action) @local
{
	NodeRef node;
	Context* context;
	if (!resolve(this, &node, &context)) return;
	context.retain();
	defer context.release();
	@pool()
	{
		perform_action(&node, objc::string_from_ns(tmem, action) ?? "", context.action_handler);
	};
}

fn bool node_is_selector_allowed(ObjcId this, ObjcSel cmd, ObjcSel selector) @local
{
	NodeRef node;
	Context* context;
	return resolve(this, &node, &context) && is_selector_allowed(&node, selector_name(selector));
}

module accesskit_macos::platform_node @feat(MACOS);
import accesskit_macos, accesskit_consumer, egui_cocoa::objc;

<*
 A new PlatformNode of `node_id` in `context` (retained once; Rust: `PlatformNode::new`), or null if the class could
 not be registered.
*>
fn ObjcId new(Context* context, accesskit_consumer::FullNodeId node_id)
{
	ObjcClass? cls = accesskit_macos::platform_node_class();
	if (catch cls) return null;
	ObjcId this = objc::msg(MsgId, objc::msg(MsgId, cls, "alloc"), "init");
	if (!this) return null;
	PlatformNodeIvars* ivars = alloc::new(context.allocator, PlatformNodeIvars);
	*ivars = { .context = context, .node_id = node_id, .allocator = context.allocator };
	context.weak_retain();
	objc::set_ptr_ivar(this, accesskit_macos::platform_node_ivar_offset(), ivars);
	return this;
}
