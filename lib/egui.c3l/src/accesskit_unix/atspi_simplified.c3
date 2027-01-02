<*
 accesskit_atspi_common: simplified.rs (the `simplified-api` feature), an API that corresponds more closely to the
 libatspi client API, intended to be used by bindings to languages with less rich type systems: one `Accessible`
 for both the application root and the nodes of the windows, a flat `Cache` of every object and a flat `Event`.

 C3:
 - Rust's `simplified::Event` is `SimplifiedEvent` here: a type named `Event` would collide with
   `accesskit_atspi_common::Event` in every module that imports the crate (C3 imports sub-modules with their
   parent). Rust's own tests import it as `Event as SimplifiedEvent`.
 - Rust's `Result<Option<Accessible>>` is `Accessible?`, with NOT_FOUND for `Ok(None)`; the errors are the crate's
   faults (DEFUNCT, UNSUPPORTED_INTERFACE, ...).
 - `HashMap<&'static str, String>` is `Attribute[]`, `HashMap<RelationType, Vec<Accessible>>` is
   `AccessibleRelation[]`, the tuples are the crate's `TextAtOffset`, `TextAttributeRun` and `int[<2>]`.
 - Strings and slices are allocated with the allocator the caller passes and belong to the caller.
 - `map_children` calls a function (with a `void* user` context) for each child instead of collecting.
*>
module accesskit_atspi_common::simplified @feat(LINUX);
import accesskit_atspi_common, accesskit_consumer, std::collections::list;

alias PlatformNode @private = accesskit_atspi_common::PlatformNode;
alias PlatformRoot @private = accesskit_atspi_common::PlatformRoot;
alias Rect @private = accesskit_atspi_common::Rect;

<* Rust: the variants of `simplified::Accessible`. *>
enum AccessibleKind : char
{
	NODE,
	ROOT,
}

<*
 An accessible object: a node of a window's tree or the application root. Rust: `simplified::Accessible`
 (`Node(PlatformNode)` / `Root(PlatformRoot)`). A plain value: copy it freely.
*>
struct Accessible
{
	AccessibleKind kind;
	<* NODE *>
	PlatformNode node;
	<* ROOT *>
	PlatformRoot root;
}

<* Rust: `PartialEq for Accessible`. *>
fn bool Accessible.eq(self, Accessible other) @operator(==)
{
	if (self.kind != other.kind) return false;
	return self.kind == NODE ? self.node == other.node : self.root == other.root;
}

<* Rust: `Hash for Accessible`. *>
fn usz Accessible.hash(self)
{
	if (self.kind == ROOT) return (usz)(uptr)self.root.app_context * 31 + 1;
	uint128 id = (uint128)self.node.id();
	usz h = (usz)(ulong)id ^ ((usz)(ulong)(id >> 64) * 0x9E37_79B9);
	return h * 31 + self.node.adapter_id();
}

<* A relation of an object and its targets. Rust: an entry of `HashMap<RelationType, Vec<Accessible>>`. *>
struct AccessibleRelation
{
	RelationType relation_type;
	<* Allocated with the allocator `relation_set` was given. *>
	Accessible[] targets;
}

<* Free relations made by `Accessible.relation_set` with `allocator`. *>
fn void free_relations(Allocator allocator, AccessibleRelation[] relations)
{
	foreach (r : relations) if (r.targets.ptr) alloc::free(allocator, r.targets.ptr);
	if (relations.ptr) alloc::free(allocator, relations.ptr);
}

<* What `Accessible.map_children` calls for each child (borrowed for the call). *>
alias AccessibleFn = fn void(Accessible* child, void* user);

<* `Accessible::Node(node.relative(id))`. *>
fn Accessible relative_node(PlatformNode* node, FullNodeId id) @private => { .kind = NODE, .node = node.relative(id) };

<* Rust: `Accessible::role`. @return? accesskit_atspi_common::DEFUNCT *>
fn AtspiRole? Accessible.role(&self)
{
	if (self.kind == ROOT) return self.root.role();
	return self.node.role();
}

<* Rust: `Accessible::localized_role_name` (the root: ""). @return? accesskit_atspi_common::DEFUNCT *>
fn String? Accessible.localized_role_name(&self, Allocator allocator)
{
	if (self.kind == ROOT) return "".copy(allocator);
	return self.node.localized_role_name(allocator);
}

<* Rust: `Accessible::name`. @return? accesskit_atspi_common::DEFUNCT *>
fn String? Accessible.name(&self, Allocator allocator)
{
	if (self.kind == ROOT) return self.root.name(allocator);
	return self.node.name(allocator);
}

<* Rust: `Accessible::description`. @return? accesskit_atspi_common::DEFUNCT *>
fn String? Accessible.description(&self, Allocator allocator)
{
	if (self.kind == ROOT) return self.root.description(allocator);
	return self.node.description(allocator);
}

<* Rust: `Accessible::state`. *>
fn StateSet Accessible.state(&self)
{
	if (self.kind == ROOT) return self.root.state();
	return self.node.state();
}

<* Rust: `Accessible::attributes` (the root: none). @return? accesskit_atspi_common::DEFUNCT *>
fn Attribute[]? Accessible.attributes(&self, Allocator allocator)
{
	if (self.kind == ROOT) return (Attribute[]){};
	return self.node.attributes(allocator);
}

<* The parent: a node or the application root. Rust: `Accessible::parent` (the root: `None`). @return? accesskit_atspi_common::DEFUNCT, NOT_FOUND *>
fn Accessible? Accessible.parent(&self)
{
	if (self.kind == ROOT) return NOT_FOUND~;
	NodeIdOrRoot parent = self.node.parent()!;
	if (!parent.is_root) return relative_node(&self.node, parent.node);
	return { .kind = ROOT, .root = self.node.root()! };
}

<* Rust: `Accessible::index_in_parent`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::INDEX_OUT_OF_RANGE *>
fn int? Accessible.index_in_parent(&self)
{
	if (self.kind == ROOT) return self.root.index_in_parent();
	return self.node.index_in_parent();
}

<* Rust: `Accessible::child_count`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::TOO_MANY_CHILDREN *>
fn int? Accessible.child_count(&self)
{
	if (self.kind == ROOT) return self.root.child_count();
	return self.node.child_count();
}

<* Rust: `Accessible::accessible_id` (the root: ""). @return? accesskit_atspi_common::DEFUNCT *>
fn String? Accessible.accessible_id(&self, Allocator allocator)
{
	if (self.kind == ROOT) return "".copy(allocator);
	return self.node.accessible_id(allocator);
}

<* Rust: `Accessible::child_at_index`. @return? accesskit_atspi_common::DEFUNCT, NOT_FOUND *>
fn Accessible? Accessible.child_at_index(&self, usz index)
{
	if (self.kind == ROOT) return { .kind = NODE, .node = self.root.child_at_index(index)! };
	return relative_node(&self.node, self.node.child_at_index(index)!);
}

<* Call `f` for each child, in order. Rust: `Accessible::map_children`. @return? accesskit_atspi_common::DEFUNCT *>
fn void? Accessible.map_children(&self, AccessibleFn f, void* user = null)
{
	@pool()
	{
		if (self.kind == ROOT)
		{
			foreach (id : self.root.child_ids(tmem)!)
			{
				Accessible child = { .kind = NODE, .node = { self.root.app_context, id.adapter_id, id.node } };
				f(&child, user);
			}
			return;
		}
		foreach (id : self.node.children(tmem)!)
		{
			Accessible child = relative_node(&self.node, id);
			f(&child, user);
		}
	};
}

<* Rust: `Accessible::relation_set` (the root: none). Free with `free_relations`. @return? accesskit_atspi_common::DEFUNCT *>
fn AccessibleRelation[]? Accessible.relation_set(&self, Allocator allocator)
{
	if (self.kind == ROOT) return (AccessibleRelation[]){};
	@pool()
	{
		Relation[] relations = self.node.relation_set(tmem)!;
		AccessibleRelation[] out = alloc::new_array(allocator, AccessibleRelation, relations.len);
		foreach (i, r : relations)
		{
			Accessible[] targets = alloc::new_array(allocator, Accessible, r.targets.len);
			foreach (j, id : r.targets) targets[j] = relative_node(&self.node, id);
			out[i] = { r.relation_type, targets };
		}
		return out;
	};
}

<* The application root. Rust: `Accessible::application`. @return? accesskit_atspi_common::DEFUNCT *>
fn Accessible? Accessible.application(&self)
{
	if (self.kind == ROOT) return *self;
	return { .kind = ROOT, .root = self.node.root()! };
}

<* Rust: `Accessible::toolkit_name`. @return? accesskit_atspi_common::DEFUNCT *>
fn String? Accessible.toolkit_name(&self, Allocator allocator)
{
	if (self.kind == ROOT) return self.root.toolkit_name(allocator);
	return self.node.toolkit_name(allocator);
}

<* Rust: `Accessible::toolkit_version`. @return? accesskit_atspi_common::DEFUNCT *>
fn String? Accessible.toolkit_version(&self, Allocator allocator)
{
	if (self.kind == ROOT) return self.root.toolkit_version(allocator);
	return self.node.toolkit_version(allocator);
}

// ---------------------------------------------------------------------------------------------------------------------
// Action

<* Rust: `Accessible::supports_action` (the root: false). @return? accesskit_atspi_common::DEFUNCT *>
fn bool? Accessible.supports_action(&self)
{
	if (self.kind == ROOT) return false;
	return self.node.supports_action();
}

<* Rust: `Accessible::n_actions`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn int? Accessible.n_actions(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.n_actions();
}

<* Rust: `Accessible::action_name` (a static string). @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn String? Accessible.action_name(&self, int index)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.action_name(index);
}

<* Rust: `Accessible::do_action`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.do_action(&self, int index)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.do_action(index);
}

// ---------------------------------------------------------------------------------------------------------------------
// Component

<* Rust: `Accessible::supports_component` (the root: false). @return? accesskit_atspi_common::DEFUNCT *>
fn bool? Accessible.supports_component(&self)
{
	if (self.kind == ROOT) return false;
	return self.node.supports_component();
}

<* Rust: `Accessible::contains`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.contains(&self, int x, int y, CoordType coord_type)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.contains(x, y, coord_type);
}

<* Rust: `Accessible::accessible_at_point`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, NOT_FOUND *>
fn Accessible? Accessible.accessible_at_point(&self, int x, int y, CoordType coord_type)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return relative_node(&self.node, self.node.accessible_at_point(x, y, coord_type)!);
}

<* Rust: `Accessible::extents`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn Rect? Accessible.extents(&self, CoordType coord_type)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.extents(coord_type);
}

<* Rust: `Accessible::layer`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn Layer? Accessible.layer(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.layer();
}

<* Rust: `Accessible::grab_focus`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.grab_focus(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.grab_focus();
}

<* Rust: `Accessible::scroll_to`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.scroll_to(&self, ScrollType scroll_type)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.scroll_to(scroll_type);
}

<* Rust: `Accessible::scroll_to_point`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.scroll_to_point(&self, CoordType coord_type, int x, int y)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.scroll_to_point(coord_type, x, y);
}

// ---------------------------------------------------------------------------------------------------------------------
// Document

<* Rust: `Accessible::supports_document` (the root: false). @return? accesskit_atspi_common::DEFUNCT *>
fn bool? Accessible.supports_document(&self)
{
	if (self.kind == ROOT) return false;
	return self.node.supports_document();
}

<* Rust: `Accessible::document_attributes`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn Attribute[]? Accessible.document_attributes(&self, Allocator allocator)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.document_attributes(allocator);
}

<* Rust: `Accessible::document_attribute_value`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn String? Accessible.document_attribute_value(&self, Allocator allocator, String name)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.document_attribute_value(allocator, name);
}

// ---------------------------------------------------------------------------------------------------------------------
// EditableText

<* Rust: `Accessible::supports_editable_text` (the root: false). @return? accesskit_atspi_common::DEFUNCT *>
fn bool? Accessible.supports_editable_text(&self)
{
	if (self.kind == ROOT) return false;
	return self.node.supports_editable_text();
}

<* Rust: `Accessible::set_text_contents` (`value` is borrowed for the call). @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.set_text_contents(&self, String value)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.set_text_contents(value);
}

// ---------------------------------------------------------------------------------------------------------------------
// Hyperlink

<* Rust: `Accessible::supports_hyperlink` (the root: false). @return? accesskit_atspi_common::DEFUNCT *>
fn bool? Accessible.supports_hyperlink(&self)
{
	if (self.kind == ROOT) return false;
	return self.node.supports_hyperlink();
}

<* Rust: `Accessible::n_anchors`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn int? Accessible.n_anchors(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.n_anchors();
}

<* Rust: `Accessible::hyperlink_start_index`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn int? Accessible.hyperlink_start_index(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.hyperlink_start_index();
}

<* Rust: `Accessible::hyperlink_end_index`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn int? Accessible.hyperlink_end_index(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.hyperlink_end_index();
}

<* Rust: `Accessible::hyperlink_object`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, NOT_FOUND *>
fn Accessible? Accessible.hyperlink_object(&self, int index)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return relative_node(&self.node, self.node.hyperlink_object(index)!);
}

<* Rust: `Accessible::uri`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn String? Accessible.uri(&self, Allocator allocator, int index)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.uri(allocator, index);
}

<* Rust: `Accessible::hyperlink_is_valid`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.hyperlink_is_valid(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.hyperlink_is_valid();
}

// ---------------------------------------------------------------------------------------------------------------------
// Image

<* Rust: `Accessible::supports_image` (the root: false). @return? accesskit_atspi_common::DEFUNCT *>
fn bool? Accessible.supports_image(&self)
{
	if (self.kind == ROOT) return false;
	return self.node.supports_image();
}

<* Rust: `Accessible::image_description`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn String? Accessible.image_description(&self, Allocator allocator)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.image_description(allocator);
}

<* Rust: `Accessible::image_extents`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn Rect? Accessible.image_extents(&self, CoordType coord_type)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.image_extents(coord_type);
}

<* Rust: `Accessible::image_position` (x, y). @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn int[<2>]? Accessible.image_position(&self, CoordType coord_type)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.image_position(coord_type);
}

<* Rust: `Accessible::image_size` (width, height). @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn int[<2>]? Accessible.image_size(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.image_size();
}

// ---------------------------------------------------------------------------------------------------------------------
// Selection

<* Rust: `Accessible::supports_selection` (the root: false). @return? accesskit_atspi_common::DEFUNCT *>
fn bool? Accessible.supports_selection(&self)
{
	if (self.kind == ROOT) return false;
	return self.node.supports_selection();
}

<* Rust: `Accessible::n_selected_children`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::TOO_MANY_CHILDREN *>
fn int? Accessible.n_selected_children(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.n_selected_children();
}

<* Rust: `Accessible::selected_child`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, NOT_FOUND *>
fn Accessible? Accessible.selected_child(&self, usz selected_child_index)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return relative_node(&self.node, self.node.selected_child(selected_child_index)!);
}

<* Rust: `Accessible::select_child`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.select_child(&self, usz child_index)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.select_child(child_index);
}

<* Rust: `Accessible::deselect_selected_child`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.deselect_selected_child(&self, usz selected_child_index)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.deselect_selected_child(selected_child_index);
}

<* Rust: `Accessible::is_child_selected`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.is_child_selected(&self, usz child_index)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.is_child_selected(child_index);
}

<* Rust: `Accessible::select_all`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.select_all(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.select_all();
}

<* Rust: `Accessible::clear_selection`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.clear_selection(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.clear_selection();
}

<* Rust: `Accessible::deselect_child`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.deselect_child(&self, usz child_index)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.deselect_child(child_index);
}

// ---------------------------------------------------------------------------------------------------------------------
// Text

<* Rust: `Accessible::supports_text` (the root: false). @return? accesskit_atspi_common::DEFUNCT *>
fn bool? Accessible.supports_text(&self)
{
	if (self.kind == ROOT) return false;
	return self.node.supports_text();
}

<* Rust: `Accessible::character_count`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::TOO_MANY_CHARACTERS *>
fn int? Accessible.character_count(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.character_count();
}

<* Rust: `Accessible::caret_offset`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::TOO_MANY_CHARACTERS *>
fn int? Accessible.caret_offset(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.caret_offset();
}

<*
 Rust: `Accessible::string_at_offset` (the text is allocated with `allocator`).
 @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::INDEX_OUT_OF_RANGE, accesskit_atspi_common::UNSUPPORTED_TEXT_GRANULARITY, accesskit_atspi_common::TOO_MANY_CHARACTERS
*>
fn TextAtOffset? Accessible.string_at_offset(&self, Allocator allocator, int offset, Granularity granularity)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.string_at_offset(allocator, offset, granularity);
}

<* Rust: `Accessible::text`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::INDEX_OUT_OF_RANGE *>
fn String? Accessible.text(&self, Allocator allocator, int start_offset, int end_offset)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.text(allocator, start_offset, end_offset);
}

<* Rust: `Accessible::set_caret_offset`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::INDEX_OUT_OF_RANGE *>
fn bool? Accessible.set_caret_offset(&self, int offset)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.set_caret_offset(offset);
}

<* Rust: `Accessible::text_attribute_value`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::INDEX_OUT_OF_RANGE *>
fn String? Accessible.text_attribute_value(&self, Allocator allocator, int offset, String attribute_name)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.text_attribute_value(allocator, offset, attribute_name);
}

<* Rust: `Accessible::text_attributes`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::INDEX_OUT_OF_RANGE, accesskit_atspi_common::TOO_MANY_CHARACTERS *>
fn TextAttributeRun? Accessible.text_attributes(&self, Allocator allocator, int offset)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.text_attributes(allocator, offset);
}

<* Rust: `Accessible::default_text_attributes`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn Attribute[]? Accessible.default_text_attributes(&self, Allocator allocator)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.default_text_attributes(allocator);
}

<* Rust: `Accessible::character_extents`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::INDEX_OUT_OF_RANGE, accesskit_atspi_common::UNSUPPORTED_TEXT_GRANULARITY *>
fn Rect? Accessible.character_extents(&self, int offset, CoordType coord_type)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.character_extents(offset, coord_type);
}

<* Rust: `Accessible::offset_at_point`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::TOO_MANY_CHARACTERS *>
fn int? Accessible.offset_at_point(&self, int x, int y, CoordType coord_type)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.offset_at_point(x, y, coord_type);
}

<* Rust: `Accessible::n_selections`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn int? Accessible.n_selections(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.n_selections();
}

<* Rust: `Accessible::selection` (start, end). @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::TOO_MANY_CHARACTERS *>
fn int[<2>]? Accessible.selection(&self, int selection_num)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.selection(selection_num);
}

<* Rust: `Accessible::add_selection`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::INDEX_OUT_OF_RANGE *>
fn bool? Accessible.add_selection(&self, int start_offset, int end_offset)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.add_selection(start_offset, end_offset);
}

<* Rust: `Accessible::remove_selection`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.remove_selection(&self, int selection_num)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.remove_selection(selection_num);
}

<* Rust: `Accessible::set_selection`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::INDEX_OUT_OF_RANGE *>
fn bool? Accessible.set_selection(&self, int selection_num, int start_offset, int end_offset)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.set_selection(selection_num, start_offset, end_offset);
}

<* Rust: `Accessible::range_extents`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn Rect? Accessible.range_extents(&self, int start_offset, int end_offset, CoordType coord_type)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.range_extents(start_offset, end_offset, coord_type);
}

<* Rust: `Accessible::text_attribute_run`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE, accesskit_atspi_common::INDEX_OUT_OF_RANGE, accesskit_atspi_common::TOO_MANY_CHARACTERS *>
fn TextAttributeRun? Accessible.text_attribute_run(&self, Allocator allocator, int offset, bool include_defaults)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.text_attribute_run(allocator, offset, include_defaults);
}

<* Rust: `Accessible::scroll_substring_to`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.scroll_substring_to(&self, int start_offset, int end_offset, ScrollType scroll_type)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.scroll_substring_to(start_offset, end_offset, scroll_type);
}

<* Rust: `Accessible::scroll_substring_to_point`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn bool? Accessible.scroll_substring_to_point(&self, int start_offset, int end_offset, CoordType coord_type, int x, int y)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.scroll_substring_to_point(start_offset, end_offset, coord_type, x, y);
}

// ---------------------------------------------------------------------------------------------------------------------
// Value

<* Rust: `Accessible::supports_value` (the root: false). @return? accesskit_atspi_common::DEFUNCT *>
fn bool? Accessible.supports_value(&self)
{
	if (self.kind == ROOT) return false;
	return self.node.supports_value();
}

<* Rust: `Accessible::minimum_value`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn double? Accessible.minimum_value(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.minimum_value();
}

<* Rust: `Accessible::maximum_value`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn double? Accessible.maximum_value(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.maximum_value();
}

<* Rust: `Accessible::minimum_increment`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn double? Accessible.minimum_increment(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.minimum_increment();
}

<* Rust: `Accessible::current_value`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn double? Accessible.current_value(&self)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.current_value();
}

<* Rust: `Accessible::set_current_value`. @return? accesskit_atspi_common::DEFUNCT, accesskit_atspi_common::UNSUPPORTED_INTERFACE *>
fn void? Accessible.set_current_value(&self, double value)
{
	if (self.kind == ROOT) return accesskit_atspi_common::UNSUPPORTED_INTERFACE~;
	return self.node.set_current_value(value);
}

// ---------------------------------------------------------------------------------------------------------------------
// Cache

<* Every object of the application. Rust: `simplified::Cache`. A plain value (the root is not owned). *>
struct Cache
{
	PlatformRoot root;
}

<*
 The application root followed by every exposed object of every window, depth first with the window roots first.
 Rust: `Cache::items`. The slice is allocated with `allocator`. @return? accesskit_atspi_common::DEFUNCT
*>
fn Accessible[]? Cache.items(&self, Allocator allocator)
{
	List{Accessible} items;
	items.init(allocator);
	items.push({ .kind = ROOT, .root = self.root });
	if (catch err = self.root.map_descendants(&push_descendant, &items))
	{
		items.free();
		return err~;
	}
	return items.array_view();
}

<* The closure of `Cache::items`: `Accessible::Node(node)`. *>
fn void push_descendant(PlatformNode node, usz index_in_parent, usz child_count, void* user) @private
	=> ((List{Accessible}*)user).push({ .kind = NODE, .node = node });

// ---------------------------------------------------------------------------------------------------------------------
// Event

<* Rust: the variants of `simplified::EventData`. *>
enum EventDataKind : char
{
	U32,
	F64,
	STRING,
	RECT,
	ACCESSIBLE,
}

<* The payload of an event. Rust: `simplified::EventData`; which field is set depends on `kind`. *>
struct EventData
{
	EventDataKind kind;
	uint u32;
	double f64;
	<* Owned by the `SimplifiedEvent` it is part of. *>
	String string;
	Rect rect;
	Accessible accessible;
}

<* Rust: `PartialEq for EventData`. *>
fn bool EventData.eq(self, EventData other) @operator(==)
{
	if (self.kind != other.kind) return false;
	switch (self.kind)
	{
		case U32: return self.u32 == other.u32;
		case F64: return self.f64 == other.f64;
		case STRING: return self.string == other.string;
		case RECT: return self.rect == other.rect;
		case ACCESSIBLE: return self.accessible == other.accessible;
	}
}

<*
 An event in libatspi's terms: its type name ("object:state-changed:focused"), its source, the two details and
 the payload. Rust: `simplified::Event` (renamed, see the module comment). Free with `free`.
*>
struct SimplifiedEvent
{
	<* Allocated with `allocator`. *>
	String kind;
	Accessible source;
	int detail1;
	int detail2;
	<* Rust: `data.is_some()`. *>
	bool has_data;
	EventData data;
	Allocator allocator;
}

<* Rust: `PartialEq for Event`. *>
fn bool SimplifiedEvent.eq(self, SimplifiedEvent other) @operator(==)
	=> self.kind == other.kind && self.source == other.source && self.detail1 == other.detail1
	&& self.detail2 == other.detail2 && self.has_data == other.has_data && (!self.has_data || self.data == other.data);

<* Release the strings. *>
fn void SimplifiedEvent.free(&self)
{
	if (self.kind.ptr) self.kind.free(self.allocator);
	if (self.has_data && self.data.kind == STRING && self.data.string.ptr) self.data.string.free(self.allocator);
	*self = {};
}

<* Constructors of `Cache`. *>
module accesskit_atspi_common::simplified::cache @feat(LINUX);
import accesskit_atspi_common, accesskit_consumer, accesskit_atspi_common::simplified;

<* Rust: `Cache::new`. *>
fn Cache new(PlatformRoot root) => { root };

<* Constructors of `Accessible` (Rust: the enum variants). *>
module accesskit_atspi_common::simplified::accessible @feat(LINUX);
import accesskit_atspi_common, accesskit_consumer, accesskit_atspi_common::simplified;

<* Rust: `Accessible::Node(node)`. *>
fn Accessible node(PlatformNode node) => { .kind = NODE, .node = node };

<* Rust: `Accessible::Root(root)`. *>
fn Accessible root(PlatformRoot root) => { .kind = ROOT, .root = root };

<* Constructors of `SimplifiedEvent`. *>
module accesskit_atspi_common::simplified::event @feat(LINUX);
import accesskit_atspi_common, accesskit_consumer, accesskit_atspi_common::simplified;

alias AtspiEvent @private = accesskit_atspi_common::Event;

fn Accessible node_or_root_accessible(Adapter* adapter, NodeIdOrRoot target) @private
{
	if (target.is_root) return { .kind = ROOT, .root = adapter.platform_root() };
	return { .kind = NODE, .node = adapter.platform_node(target.node) };
}

fn Accessible node_accessible(Adapter* adapter, FullNodeId id) @private
	=> { .kind = NODE, .node = adapter.platform_node(id) };

<*
 The libatspi form of an event an adapter emitted (`event` is borrowed; its strings are copied). Rust: `Event::new`.
 Free the result with `free`.
*>
fn SimplifiedEvent new(Adapter* adapter, AtspiEvent* event, Allocator allocator = mem)
{
	SimplifiedEvent e = { .allocator = allocator };
	String kind;
	switch (event.kind)
	{
		case OBJECT:
			e.source = node_or_root_accessible(adapter, event.target);
			ObjectEvent* o = &event.object;
			switch (o.kind)
			{
				case ACTIVE_DESCENDANT_CHANGED:
					kind = "object:active-descendant-changed";
					e.has_data = true;
					e.data = { .kind = ACCESSIBLE, .accessible = node_accessible(adapter, o.child) };
				case ANNOUNCEMENT:
					kind = "object:announcement";
					e.detail1 = (int)o.politeness.ordinal;
					e.has_data = true;
					e.data = { .kind = STRING, .string = o.text.copy(allocator) };
				case BOUNDS_CHANGED:
					kind = "object:bounds-changed";
					e.has_data = true;
					e.data = { .kind = RECT, .rect = o.bounds };
				case CARET_MOVED:
					kind = "object:text-caret-moved";
					e.detail1 = o.offset;
				case CHILD_ADDED:
					kind = "object:children-changed:add";
					e.detail1 = (int)o.index;
					e.has_data = true;
					e.data = { .kind = ACCESSIBLE, .accessible = node_accessible(adapter, o.child) };
				case CHILD_REMOVED:
					kind = "object:children-changed:remove";
					e.detail1 = -1;
					e.has_data = true;
					e.data = { .kind = ACCESSIBLE, .accessible = node_accessible(adapter, o.child) };
				case PROPERTY_CHANGED:
					e.has_data = true;
					Property* p = &o.property;
					switch (p.kind)
					{
						case NAME:
							kind = "object:property-change:accessible-name";
							e.data = { .kind = STRING, .string = p.text.copy(allocator) };
						case DESCRIPTION:
							kind = "object:property-change:accessible-description";
							e.data = { .kind = STRING, .string = p.text.copy(allocator) };
						case PARENT:
							kind = "object:property-change:accessible-parent";
							e.data = { .kind = ACCESSIBLE, .accessible = node_or_root_accessible(adapter, p.parent) };
						case ROLE:
							kind = "object:property-change:accessible-role";
							e.data = { .kind = U32, .u32 = p.role.to_u32() };
						case VALUE:
							kind = "object:property-change:accessible-value";
							e.data = { .kind = F64, .f64 = p.value };
					}
				case SELECTION_CHANGED:
					kind = "object:selection-changed";
				case STATE_CHANGED:
					e.kind = string::format(allocator, "object:state-changed:%s", o.state.to_static_str());
					e.detail1 = o.enabled ? 1 : 0;
					return e;
				case TEXT_INSERTED:
					kind = "object:text-changed:insert";
					e.detail1 = o.offset;
					e.detail2 = o.length;
					e.has_data = true;
					e.data = { .kind = STRING, .string = o.text.copy(allocator) };
				case TEXT_REMOVED:
					kind = "object:text-changed:delete";
					e.detail1 = o.offset;
					e.detail2 = o.length;
					e.has_data = true;
					e.data = { .kind = STRING, .string = o.text.copy(allocator) };
				case TEXT_SELECTION_CHANGED:
					kind = "object:text-selection-changed";
			}
		case WINDOW:
			kind = event.window == ACTIVATED ? "window:activate" : "window:deactivate";
			e.source = node_accessible(adapter, event.target.node);
			e.has_data = true;
			e.data = { .kind = STRING, .string = event.window_name.copy(allocator) };
		case DOCUMENT:
			kind = "document:load-complete";
			e.source = node_accessible(adapter, event.target.node);
		case CACHE:
			kind = event.cache.kind == ADDED ? "cache:add" : "cache:remove";
			e.source = node_accessible(adapter, event.cache.node);
	}
	e.kind = kind.copy(allocator);
	return e;
}
