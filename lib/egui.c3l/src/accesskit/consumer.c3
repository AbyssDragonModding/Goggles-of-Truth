<*
 Port of the `accesskit_consumer` crate (0.39): a live tree built from successive `TreeUpdate`s (`Tree`, `TreeState`),
 including subtrees grafted onto graft nodes (`TreeUpdate.tree_id`, `Node.tree_id`), read access to its nodes
 (`NodeRef`, addressed by `FullNodeId`), change notification (`ChangeHandler`), the common node filter used by platform
 adapters, and text ranges (`Position`, `TextRange`, `WeakTextRange`, in consumer_text.c3).

 C3: a tree owns copies of the nodes it is given (allocated with the tree's allocator); `TreeUpdate`s passed to it are
 only borrowed, so their owner keeps freeing them. `NodeRef`s are views into a `TreeState` and are invalidated by the
 next update. Strings and slices computed by `NodeRef` (labels, values, child lists) are allocated with the allocator
 the caller passes.

 Ids: `NodeRef.id()` is, as in Rust, a `FullNodeId` (the node's id in its own tree plus the index of that tree;
 `full_id()` is the same). The `NodeRef.id_` field keeps the tree-local `NodeId` (what `ActionRequest.target_node`
 holds; use `NodeRef.locate()` for the tree id as well).

 Iterators: `ChildIds`, `FollowingSiblings`, `PrecedingSiblings`, `FilteredChildren`, `FollowingFilteredSiblings` and
 `PrecedingFilteredSiblings` are allocation-free, double-ended iterators (`next()` / `next_back()` return `T?`, failing
 with `NO_NODE` when exhausted). The `NodeRef` methods with the Rust names (`child_ids`, `following_siblings`, ...)
 collect them into slices allocated with the caller's allocator; the `*_iter` methods return the iterators.
*>
module accesskit_consumer;
import accesskit, std::io, std::collections::list, std::collections::map;

alias NodeId @private = accesskit::NodeId;
alias TreeId @private = accesskit::TreeId;
alias Node @private = accesskit::Node;
alias Role @private = accesskit::Role;
alias Rect @private = accesskit::Rect;
alias Affine @private = accesskit::Affine;
alias TreeInfo @private = accesskit::TreeInfo;
alias TreeUpdate @private = accesskit::TreeUpdate;
alias Point @private = accesskit::Point;
alias Toggled @private = accesskit::Toggled;
alias Live @private = accesskit::Live;
alias Orientation @private = accesskit::Orientation;
alias Action @private = accesskit::Action;

<* A `NodeRef` lookup found no node (Rust: `None`). *>
excuse NO_NODE;

<* The password masking character (Rust: `PASSWORD_MASKING_CHARACTER`, U+2022). *>
const String PASSWORD_MASKING_CHARACTER = "\u2022";

// ---------------------------------------------------------------------------------------------------------------------
// Ids

<* The index of a (sub)tree within a `TreeState`, assigned in the order trees are first seen. Rust: `TreeIndex`. *>
typedef TreeIndex = uint;

<*
 A node id that is unique across the root tree and all grafted subtrees: the node's `NodeId` in its own tree plus
 the `TreeIndex` of that tree. Rust: `accesskit_consumer::FullNodeId`. The 128-bit value is Rust's
 `From<FullNodeId> for u128`: `(local_id << 64) | tree_index`, which platform adapters can use as a stable key.
*>
typedef FullNodeId = uint128;

<* Rust: `FullNodeId::to_components().0`. *>
fn NodeId FullNodeId.local_id(self) => (NodeId)(ulong)((uint128)self >> 64);

<* Rust: `FullNodeId::to_components().1`. *>
fn TreeIndex FullNodeId.tree_index(self) => (TreeIndex)(uint)((uint128)self & 0xFFFF_FFFF);

<* The id of another node of the same tree. Rust: `FullNodeId::with_same_tree`. *>
fn FullNodeId FullNodeId.with_same_tree(self, NodeId local_id) => full_node_id::new(local_id, self.tree_index());

<* Rust: `From<FullNodeId> for u128`. *>
fn uint128 FullNodeId.to_u128(self) => (uint128)self;

<* Rust: `Debug for FullNodeId` (`FullNodeId(TreeIndex(t), #n)`). *>
fn sz? FullNodeId.to_format(&self, Formatter* f) @dynamic
	=> f.printf("FullNodeId(TreeIndex(%d), %s)", (uint)self.tree_index(), self.local_id());

<* Where a node lives: its id in its own tree and that tree's id. Rust: the `(NodeId, TreeId)` of `NodeRef::locate`. *>
struct NodeLocation
{
	NodeId node_id;
	TreeId tree_id;
}

<* Rust: `PartialEq for (NodeId, TreeId)`. *>
fn bool NodeLocation.eq(self, NodeLocation other) @operator(==) => self.node_id == other.node_id && self.tree_id == other.tree_id;

<*
 Maps tree ids to dense tree indices and back. Rust: `TreeIndexMap` (crate-private; public here so its unit tests can
 be ported). Free with `free`.
*>
struct TreeIndexMap
{
	HashMap{uint128, uint} id_to_index;
	HashMap{uint, uint128} index_to_id;
	uint next;
}

<* Prepare an empty map using `allocator`. *>
fn void TreeIndexMap.init(&self, Allocator allocator)
{
	self.id_to_index.init(allocator);
	self.index_to_id.init(allocator);
	self.next = 0;
}

<* Rust: `TreeIndexMap::get_or_create_index`. *>
fn TreeIndex TreeIndexMap.get_or_create_index(&self, TreeId id)
{
	if (try index = self.id_to_index.get((uint128)id)) return (TreeIndex)index;
	uint index = self.next++;
	self.id_to_index.set((uint128)id, index);
	self.index_to_id.set(index, (uint128)id);
	return (TreeIndex)index;
}

<*
 Rust: `TreeIndexMap::get_index` (does not create a mapping).
 @return? NO_NODE
*>
fn TreeIndex? TreeIndexMap.get_index(&self, TreeId id)
{
	uint? index = self.id_to_index.get((uint128)id);
	if (catch index) return NO_NODE~;
	return (TreeIndex)index;
}

<*
 Rust: `TreeIndexMap::get_id`.
 @return? NO_NODE
*>
fn TreeId? TreeIndexMap.get_id(&self, TreeIndex index)
{
	uint128? id = self.index_to_id.get((uint)index);
	if (catch id) return NO_NODE~;
	return (TreeId)id;
}

<* Replace the contents with a copy of `source`, keeping this map's allocator. Rust: `Clone::clone_from`. *>
fn void TreeIndexMap.clone_from(&self, TreeIndexMap* source)
{
	Allocator a = self.id_to_index.allocator;
	self.free();
	*self = {};
	self.id_to_index.init_from_map(a, &source.id_to_index);
	self.index_to_id.init_from_map(a, &source.index_to_id);
	self.next = source.next;
}

<* Release both maps. *>
fn void TreeIndexMap.free(&self)
{
	self.id_to_index.free();
	self.index_to_id.free();
}

// ---------------------------------------------------------------------------------------------------------------------
// Filters

<* Rust: `accesskit_consumer::FilterResult`. *>
enum FilterResult : char
{
	INCLUDE,
	EXCLUDE_NODE,
	EXCLUDE_SUBTREE,
}

<* A node filter (Rust: `impl Fn(&NodeRef) -> FilterResult`); `user` carries the captured state. *>
alias Filter = fn FilterResult(NodeRef* node, void* user);

fn FilterResult? common_filter_base(NodeRef* node) @private
{
	if (node.is_focused()) return INCLUDE;
	if (node.is_hidden()) return EXCLUDE_SUBTREE;
	// Graft nodes are transparent containers pointing to a subtree
	if (node.is_graft()) return EXCLUDE_NODE;
	Role role = node.role();
	if (role == GENERIC_CONTAINER || role == TEXT_RUN) return EXCLUDE_NODE;
	return NO_NODE~;
}

fn FilterResult common_filter_without_parent_checks(NodeRef* node, void* user = null) @private
	=> common_filter_base(node) ?? INCLUDE;

fn bool is_first_sibling_in_parent_bbox(NodeRef* sibling, Rect parent_bbox) @private
{
	if (!sibling) return false;
	Rect? bbox = sibling.bounding_box();
	if (catch bbox) return false;
	return !bbox.intersect(parent_bbox).is_empty();
}

<* The filter platform adapters use to decide which nodes are exposed. Rust: `accesskit_consumer::common_filter`. *>
fn FilterResult common_filter(NodeRef* node, void* user = null)
{
	if (try result = common_filter_base(node)) return result;
	if (try parent = node.parent())
	{
		if (common_filter(&parent) == EXCLUDE_SUBTREE) return EXCLUDE_SUBTREE;
	}
	if (try parent = node.filtered_parent(&common_filter_without_parent_checks))
	{
		if (parent.clips_children())
		{
			// If the parent clips its children, then exclude this subtree if this child's bounding box isn't inside the
			// parent's bounding box, and if the previous or next filtered sibling isn't inside the parent's bounding
			// box either. The latter condition is meant to allow off-screen items to be seen by consumers so they can
			// be scrolled into view.
			Rect? bbox = node.bounding_box();
			Rect? parent_bbox = parent.bounding_box();
			if (try bbox && try parent_bbox)
			{
				NodeRef? next = node.next_filtered_sibling(&common_filter_without_parent_checks);
				NodeRef? previous = node.previous_filtered_sibling(&common_filter_without_parent_checks);
				NodeRef next_value = next ?? {};
				NodeRef previous_value = previous ?? {};
				if (bbox.intersect(parent_bbox).is_empty()
				    && !(is_first_sibling_in_parent_bbox(@ok(next) ? &next_value : null, parent_bbox)
				    || is_first_sibling_in_parent_bbox(@ok(previous) ? &previous_value : null, parent_bbox)))
				{
					return EXCLUDE_SUBTREE;
				}
			}
		}
	}
	return INCLUDE;
}

<* Rust: `accesskit_consumer::common_filter_with_root_exception`. *>
fn FilterResult common_filter_with_root_exception(NodeRef* node, void* user = null)
{
	if (node.is_root()) return INCLUDE;
	return common_filter(node);
}

fn FilterResult descendant_label_filter(NodeRef* node, void* user) @private
{
	switch (node.role())
	{
		case LABEL:
		case IMAGE: return INCLUDE;
		case GENERIC_CONTAINER: return EXCLUDE_NODE;
		default: return EXCLUDE_SUBTREE;
	}
}

<* Rust: `text::text_node_filter`; `user` points at the `FullNodeId` of the text root. *>
fn FilterResult text_node_filter(NodeRef* node, void* user) @private
{
	FullNodeId root_id = *(FullNodeId*)user;
	return node.full_id() == root_id || node.role() == TEXT_RUN ? INCLUDE : EXCLUDE_NODE;
}

// ---------------------------------------------------------------------------------------------------------------------
// Tree state

<* A node and where it sits in its parent (Rust: `NodeState` with `ParentAndIndex`). *>
struct NodeState
{
	bool has_parent;
	FullNodeId parent;
	usz index;
	Node data;
}

alias NodeMap = HashMap{uint128, NodeState};

<* The root and focus of one (sub)tree. Rust: `SubtreeState`. *>
struct SubtreeState
{
	FullNodeId root;
	FullNodeId focus;
}

<* A snapshot of the tree, including grafted subtrees. Rust: `accesskit_consumer::TreeState`. *>
struct TreeState
{
	NodeMap nodes;
	TreeInfo info;
	<* The root (Rust: the `root` field; read it with `root_id()`, `root()` returns the node). *>
	FullNodeId root_;
	<* The effective focus, following graft nodes into their subtrees (read it with `focus_id_in_tree()`). *>
	FullNodeId focus_;
	<* Whether the host (window) is focused (read it with `is_host_focused()`). *>
	bool is_host_focused_;
	HashMap{uint128, SubtreeState} subtrees; // by TreeId
	HashMap{uint128, FullNodeId} graft_parents; // by TreeId: the graft node of each subtree
	TreeIndexMap tree_index_map;
	Allocator allocator;
}

<* An insertion-ordered set of 128-bit ids (`FullNodeId`s or `TreeId`s; Rust: `HashSet`). *>
struct IdSet @private
{
	List{uint128} order;
	HashMap{uint128, bool} present;
}

fn void IdSet.init(&self, Allocator a) @private
{
	self.order.init(a);
	self.present.init(a);
}

fn bool IdSet.insert(&self, uint128 id) @private
{
	if (self.present.get(id) ?? false) return false;
	if (!self.present.has_key(id)) self.order.push(id);
	self.present.set(id, true);
	return true;
}

fn bool IdSet.contains(&self, uint128 id) @private => self.present.get(id) ?? false;

fn void IdSet.remove(&self, uint128 id) @private
{
	if (self.present.has_key(id)) self.present.set(id, false);
}

<* The ids touched by one update (Rust: `InternalChanges`). *>
struct InternalChanges @private
{
	IdSet added_node_ids;
	IdSet updated_node_ids;
	IdSet removed_node_ids;
}

fn void InternalChanges.init(&self, Allocator a) @private
{
	self.added_node_ids.init(a);
	self.updated_node_ids.init(a);
	self.removed_node_ids.init(a);
}

<* Release every node and map. *>
fn void TreeState.free(&self)
{
	self.nodes.@each_entry(; entry) { entry.value.data.free(); };
	self.nodes.free();
	if (self.allocator) self.info.free(self.allocator);
	self.subtrees.free();
	self.graft_parents.free();
	self.tree_index_map.free();
	*self = {};
}

<* A deep copy allocated with the state's allocator (Rust: `Clone for TreeState`). *>
fn TreeState TreeState.clone(&self) @private
{
	TreeState out = *self;
	out.nodes = {};
	out.nodes.init(self.allocator);
	self.nodes.@each(; uint128 id, NodeState state)
	{
		NodeState copy = state;
		copy.data = state.data.clone(self.allocator);
		out.nodes.set(id, copy);
	};
	out.info = self.info.clone(self.allocator);
	out.subtrees = {};
	out.subtrees.init_from_map(self.allocator, &self.subtrees);
	out.graft_parents = {};
	out.graft_parents.init_from_map(self.allocator, &self.graft_parents);
	out.tree_index_map = {};
	out.tree_index_map.init(self.allocator);
	out.tree_index_map.clone_from(&self.tree_index_map);
	return out;
}

fn void TreeState.validate_global(&self) @private
{
	if (!self.nodes.has_key((uint128)self.root_)) abort("Root ID %s is not in the node list", self.info.root);
	if (!self.nodes.has_key((uint128)self.focus_)) abort("Focused ID %s is not in the node list", self.focus_.local_id());
}

<*
 The effective focus, following the graft chain from the root tree: if the root tree's focus is on a graft node, follow
 through to that subtree's focus, recursively, until reaching a non-graft node. Rust: `compute_effective_focus`.
*>
fn FullNodeId TreeState.compute_effective_focus(&self) @private
{
	SubtreeState? root_subtree = self.subtrees.get((uint128)tree_id::ROOT);
	if (catch root_subtree) return self.focus_;
	FullNodeId current_focus = root_subtree.focus;
	while (try node_state = self.nodes.get_ref((uint128)current_focus))
	{
		TreeId? subtree_id = node_state.data.tree_id();
		if (catch subtree_id) break;
		SubtreeState? subtree = self.subtrees.get((uint128)subtree_id);
		if (catch subtree)
		{
			abort("Focus is on graft node %s but subtree %s does not exist. Graft nodes cannot be focused without their subtree.",
				current_focus.local_id(), subtree_id);
		}
		current_focus = subtree.focus;
	}
	return current_focus;
}

<* A subtree and its graft node (Rust: an entry of the `pending_grafts` map). *>
struct PendingGraft @private
{
	TreeId subtree_id;
	FullNodeId graft_node_id;
}

fn void record_graft(List{PendingGraft}* pending_grafts, TreeId subtree_id, FullNodeId graft_node_id) @private
{
	if (subtree_id == tree_id::ROOT) abort("Cannot graft the root tree");
	foreach (graft : *pending_grafts)
	{
		if (graft.subtree_id == subtree_id)
		{
			abort("Subtree %s already has a graft parent %s, cannot assign to %s", subtree_id,
				graft.graft_node_id.local_id(), graft_node_id.local_id());
		}
	}
	pending_grafts.push({ subtree_id, graft_node_id });
}

fn bool has_pending_graft(List{PendingGraft}* pending_grafts, TreeId subtree_id) @private
{
	foreach (graft : *pending_grafts) if (graft.subtree_id == subtree_id) return true;
	return false;
}

fn void TreeState.add_node(&self, List{PendingGraft}* pending_grafts, InternalChanges* changes, bool has_parent,
	FullNodeId parent, usz index, FullNodeId id, Node* data) @private
{
	if (try subtree_id = data.tree_id())
	{
		if (data.children().len)
		{
			abort("Node %s has both tree_id and children. A graft node's only child comes from its subtree.", id.local_id());
		}
		record_graft(pending_grafts, subtree_id, id);
	}
	self.nodes.set((uint128)id, { has_parent, parent, index, data.clone(self.allocator) });
	if (changes) changes.added_node_ids.insert((uint128)id);
}

fn void TreeState.remove_node(&self, FullNodeId id) @private
{
	NodeState? removed = self.nodes.get((uint128)id);
	if (catch removed) return;
	removed.data.free();
	self.nodes.remove((uint128)id);
}

<* Apply `update` (borrowed: its nodes are copied). Rust: `TreeState::update`. *>
fn void TreeState.update(&self, TreeUpdate* update, InternalChanges* changes) @private
{
	TreeIndex tree_index = self.tree_index_map.get_or_create_index(update.tree_id);
	@pool()
	{
		IdSet unreachable;
		unreachable.init(tmem);
		IdSet seen_child_ids;
		seen_child_ids.init(tmem);

		TreeId tree_id = update.tree_id;
		if (tree_id != tree_id::ROOT)
		{
			bool subtree_exists = self.subtrees.has_key((uint128)tree_id);
			if (update.has_tree && !self.graft_parents.has_key((uint128)tree_id))
			{
				abort("Cannot push subtree %s: no graft node exists for this tree. Push the graft node (with tree_id property set) before pushing the subtree.",
					tree_id);
			}
			if (!subtree_exists && !update.has_tree)
			{
				abort("Cannot update subtree %s: subtree does not exist. The first update for a subtree must include tree data.",
					tree_id);
			}
		}

		bool has_new_tree_root;
		FullNodeId new_tree_root;
		if (update.has_tree)
		{
			FullNodeId new_root = full_node_id::new(update.tree.root, tree_index);
			if (tree_id == tree_id::ROOT)
			{
				if (update.tree.root != self.info.root) unreachable.insert((uint128)self.root_);
				self.root_ = new_root;
				if (!self.info.eq(&update.tree))
				{
					self.info.free(self.allocator);
					self.info = update.tree.clone(self.allocator);
				}
			}
			else if (try subtree = self.subtrees.get((uint128)tree_id))
			{
				if (subtree.root != new_root) unreachable.insert((uint128)subtree.root);
			}
			has_new_tree_root = true;
			new_tree_root = new_root;
		}

		NodeId root;
		if (has_new_tree_root)
		{
			root = new_tree_root.local_id();
		}
		else if (try subtree = self.subtrees.get((uint128)tree_id))
		{
			root = subtree.root.local_id();
		}
		else
		{
			root = self.info.root;
		}

		HashMap{uint128, Node*} pending_nodes;
		pending_nodes.init(tmem);
		HashMap{uint128, NodeState} pending_children; // only `has_parent`, `parent` and `index` are used
		pending_children.init(tmem);
		List{PendingGraft} pending_grafts;
		pending_grafts.init(tmem);
		IdSet grafts_to_remove; // TreeIds
		grafts_to_remove.init(tmem);

		foreach (&entry : update.nodes)
		{
			NodeId local_node_id = entry.id;
			FullNodeId node_id = full_node_id::new(local_node_id, tree_index);
			Node* node_data = &entry.node;
			unreachable.remove((uint128)node_id);

			foreach (child_index, child_id : node_data.children())
			{
				FullNodeId mapped_child_id = full_node_id::new(child_id, tree_index);
				if (!seen_child_ids.insert((uint128)mapped_child_id)) abort("TreeUpdate includes duplicate child %s", child_id);
				unreachable.remove((uint128)mapped_child_id);
				if (try child_state = self.nodes.get_ref((uint128)mapped_child_id))
				{
					if (!child_state.has_parent || child_state.parent != node_id || child_state.index != (usz)child_index)
					{
						child_state.has_parent = true;
						child_state.parent = node_id;
						child_state.index = (usz)child_index;
						if (changes) changes.updated_node_ids.insert((uint128)mapped_child_id);
					}
				}
				else if (try child_data = pending_nodes.get((uint128)mapped_child_id))
				{
					pending_nodes.remove((uint128)mapped_child_id);
					self.add_node(&pending_grafts, changes, true, node_id, (usz)child_index, mapped_child_id, child_data);
				}
				else
				{
					pending_children.set((uint128)mapped_child_id, { .has_parent = true, .parent = node_id, .index = (usz)child_index });
				}
			}

			if (try node_state = self.nodes.get_ref((uint128)node_id))
			{
				if (local_node_id == root) node_state.has_parent = false;
				foreach (child_id : node_state.data.children())
				{
					FullNodeId mapped_existing_child_id = full_node_id::new(child_id, tree_index);
					if (!seen_child_ids.contains((uint128)mapped_existing_child_id)) unreachable.insert((uint128)mapped_existing_child_id);
				}
				if (!node_state.data.eq(node_data))
				{
					if (@ok(node_data.tree_id()) && node_data.children().len)
					{
						abort("Node %s has both tree_id and children. A graft node's only child comes from its subtree.", local_node_id);
					}
					TreeId? old_tree_id = node_state.data.tree_id();
					TreeId? new_tree_id = node_data.tree_id();
					bool same = @ok(old_tree_id) == @ok(new_tree_id) && (!@ok(old_tree_id) || old_tree_id!! == new_tree_id!!);
					if (!same)
					{
						if (try old_subtree_id = old_tree_id) grafts_to_remove.insert((uint128)old_subtree_id);
						if (try new_subtree_id = new_tree_id) record_graft(&pending_grafts, new_subtree_id, node_id);
					}
					node_state.data.clone_from(node_data);
					if (changes) changes.updated_node_ids.insert((uint128)node_id);
				}
			}
			else if (try pc = pending_children.get((uint128)node_id))
			{
				pending_children.remove((uint128)node_id);
				self.add_node(&pending_grafts, changes, true, pc.parent, pc.index, node_id, node_data);
			}
			else if (local_node_id == root)
			{
				self.add_node(&pending_grafts, changes, false, {}, 0, node_id, node_data);
			}
			else
			{
				pending_nodes.set((uint128)node_id, node_data);
			}
		}

		if (pending_nodes.len())
		{
			abort("TreeUpdate includes %d nodes which are neither in the current tree nor a child of another node from the update",
				(long)pending_nodes.len());
		}
		if (pending_children.len())
		{
			abort("TreeUpdate's nodes include %d children ids which are neither in the current tree nor the ID of another node from the update",
				(long)pending_children.len());
		}

		FullNodeId tree_focus = full_node_id::new(update.focus, tree_index);
		if (has_new_tree_root)
		{
			self.subtrees.set((uint128)tree_id, { new_tree_root, tree_focus });
		}
		else if (try subtree = self.subtrees.get_ref((uint128)tree_id))
		{
			subtree.focus = tree_focus;
		}
		else if (tree_id == tree_id::ROOT)
		{
			self.subtrees.set((uint128)tree_id, { self.root_, tree_focus });
		}

		foreach (start : unreachable.order)
		{
			if (!unreachable.contains(start)) continue;
			List{FullNodeId} stack;
			stack.init(tmem);
			stack.push((FullNodeId)start);
			while (stack.len())
			{
				FullNodeId id = stack.pop()!!;
				if (changes) changes.removed_node_ids.insert((uint128)id);
				NodeState? removed = self.nodes.get((uint128)id);
				if (catch removed) continue;
				if (try subtree_id = removed.data.tree_id()) grafts_to_remove.insert((uint128)subtree_id);
				foreach (child_id : removed.data.children())
				{
					FullNodeId child_node_id = id.with_same_tree(child_id);
					if (!seen_child_ids.contains((uint128)child_node_id) && !(has_new_tree_root && new_tree_root == child_node_id))
					{
						stack.push(child_node_id);
					}
				}
				self.remove_node(id);
			}
		}

		// Remove the subtrees whose graft nodes went away (and the subtrees nested in them).
		IdSet subtrees_queued;
		subtrees_queued.init(tmem);
		List{TreeId} subtrees_to_remove;
		subtrees_to_remove.init(tmem);
		foreach (id : grafts_to_remove.order)
		{
			if (!grafts_to_remove.contains(id)) continue;
			subtrees_queued.insert(id);
			subtrees_to_remove.push((TreeId)id);
		}
		for (sz i = 0; i < subtrees_to_remove.len(); i++)
		{
			TreeId subtree_id = subtrees_to_remove[i];
			if (!self.graft_parents.has_key((uint128)subtree_id)) continue;
			self.graft_parents.remove((uint128)subtree_id);
			if (has_pending_graft(&pending_grafts, subtree_id)) continue;
			SubtreeState? subtree = self.subtrees.get((uint128)subtree_id);
			if (catch subtree) continue;
			self.subtrees.remove((uint128)subtree_id);
			List{FullNodeId} stack;
			stack.init(tmem);
			stack.push(subtree.root);
			while (stack.len())
			{
				FullNodeId id = stack.pop()!!;
				NodeState? node = self.nodes.get((uint128)id);
				if (catch node) continue;
				if (changes) changes.removed_node_ids.insert((uint128)id);
				if (try nested_subtree_id = node.data.tree_id())
				{
					if (subtrees_queued.insert((uint128)nested_subtree_id)) subtrees_to_remove.push(nested_subtree_id);
				}
				foreach (child_id : node.data.children()) stack.push(id.with_same_tree(child_id));
				self.remove_node(id);
			}
		}

		foreach (graft : pending_grafts)
		{
			if (try existing_graft = self.graft_parents.get((uint128)graft.subtree_id))
			{
				abort("Subtree %s already has a graft parent %s, cannot assign to %s", graft.subtree_id,
					existing_graft.local_id(), graft.graft_node_id.local_id());
			}
			self.graft_parents.set((uint128)graft.subtree_id, graft.graft_node_id);
			if (try subtree = self.subtrees.get((uint128)graft.subtree_id))
			{
				self.attach_subtree_root(subtree.root, graft.graft_node_id, changes);
			}
		}

		if (has_new_tree_root)
		{
			if (try graft_node_id = self.graft_parents.get((uint128)tree_id))
			{
				self.attach_subtree_root(new_tree_root, graft_node_id, changes);
			}
		}

		self.focus_ = self.compute_effective_focus();
		self.validate_global();
	};
}

<* Make the graft node the parent of a subtree's root. *>
fn void TreeState.attach_subtree_root(&self, FullNodeId subtree_root_id, FullNodeId graft_node_id, InternalChanges* changes) @private
{
	NodeState*? root_state = self.nodes.get_ref((uint128)subtree_root_id);
	if (catch root_state) return;
	root_state.has_parent = true;
	root_state.parent = graft_node_id;
	root_state.index = 0;
	if (changes && !changes.added_node_ids.contains((uint128)subtree_root_id))
	{
		changes.updated_node_ids.insert((uint128)subtree_root_id);
	}
}

<* Rust: `TreeState::has_node`. *>
fn bool TreeState.has_node(&self, FullNodeId id) => self.nodes.has_key((uint128)id);

<* Rust: `TreeState::node_by_id`. *>
fn NodeRef? TreeState.node_by_id(&self, FullNodeId id)
{
	NodeState* state = self.nodes.get_ref((uint128)id) ?? NO_NODE~!;
	return { self, id.local_id(), state, id.tree_index() };
}

<* The node with id `local_node_id` in the (sub)tree `tree_id`. Rust: `TreeState::node_by_tree_local_id`. *>
fn NodeRef? TreeState.node_by_tree_local_id(&self, NodeId local_node_id, TreeId tree_id)
{
	TreeIndex tree_index = self.tree_index_map.get_index(tree_id)!;
	return self.node_by_id(full_node_id::new(local_node_id, tree_index));
}

<* Rust: `TreeState::root_id`. *>
fn FullNodeId TreeState.root_id(&self) => self.root_;

<* Rust: `TreeState::root`. *>
fn NodeRef TreeState.root(&self) => self.node_by_id(self.root_id())!!;

<* The root node (same as `root()`). *>
fn NodeRef TreeState.root_node(&self) => self.root();

<*
 The root of the subtree with the given id, if it exists. Rust: `TreeState::subtree_root`.
 @return? NO_NODE
*>
fn FullNodeId? TreeState.subtree_root(&self, TreeId tree_id)
{
	SubtreeState? subtree = self.subtrees.get((uint128)tree_id);
	if (catch subtree) return NO_NODE~;
	return subtree.root;
}

<* Rust: `TreeState::is_host_focused`. *>
fn bool TreeState.is_host_focused(&self) => self.is_host_focused_;

<* Same as `is_host_focused()`. *>
fn bool TreeState.host_focused(&self) => self.is_host_focused_;

<* Rust: `TreeState::focus_id_in_tree`. *>
fn FullNodeId TreeState.focus_id_in_tree(&self) => self.focus_;

<* Rust: `TreeState::focus_in_tree`. *>
fn NodeRef TreeState.focus_in_tree(&self) => self.node_by_id(self.focus_id_in_tree())!!;

<*
 The focused node id, if the host (window) is focused. Rust: `TreeState::focus_id`.
 @return? NO_NODE
*>
fn FullNodeId? TreeState.focus_id(&self)
{
	if (!self.is_host_focused_) return NO_NODE~;
	return self.focus_;
}

<*
 The focused node (or its active descendant), if the host is focused. Rust: `TreeState::focus`.
 @return? NO_NODE
*>
fn NodeRef? TreeState.focus(&self)
{
	NodeRef focused = self.node_by_id(self.focus_id()!)!;
	return focused.active_descendant() ?? focused;
}

<* Same as `focus()`. *>
fn NodeRef? TreeState.focus_node(&self) => self.focus();

<* Rust: `TreeState::active_dialog`. *>
fn NodeRef? TreeState.active_dialog(&self)
{
	NodeRef? node = self.focus();
	while (try candidate = node)
	{
		if (candidate.is_dialog()) return candidate;
		node = candidate.parent();
	}
	return NO_NODE~;
}

<* The toolkit name, "AccessKit" when it is not set. Rust: `TreeState::toolkit_name`. *>
fn String TreeState.toolkit_name(&self) => self.info.has_toolkit_name ? self.info.toolkit_name : "AccessKit";

<*
 The toolkit version, only when the toolkit name is set too (a version without a name would be misreported as the
 version of AccessKit). Rust: `TreeState::toolkit_version`.
 @return? NO_NODE
*>
fn String? TreeState.toolkit_version(&self)
{
	if (!self.info.has_toolkit_version || !self.info.has_toolkit_name) return NO_NODE~;
	return self.info.toolkit_version;
}

<*
 The node's id in its own tree and that tree's id, if the node exists. Rust: `TreeState::locate_node`.
 @return? NO_NODE
*>
fn NodeLocation? TreeState.locate_node(&self, FullNodeId node_id)
{
	if (!self.has_node(node_id)) return NO_NODE~;
	TreeId tree_id = self.tree_index_map.get_id(node_id.tree_index())!;
	return { node_id.local_id(), tree_id };
}

// ---------------------------------------------------------------------------------------------------------------------
// Tree

<* Receives the changes of `Tree.update_and_process_changes`. Rust: `accesskit_consumer::TreeChangeHandler`. *>
interface ChangeHandler
{
	fn void node_added(NodeRef* node);
	fn void node_updated(NodeRef* old_node, NodeRef* new_node);
	<* `old_node` / `new_node` are null for no focus (Rust: `None`). *>
	fn void focus_moved(NodeRef* old_node, NodeRef* new_node);
	fn void node_removed(NodeRef* node);
}

alias TreeChangeHandler = ChangeHandler;

<* A live accessibility tree. Rust: `accesskit_consumer::Tree`. Free with `free`. *>
struct Tree
{
	<* The current state (read it with `state()`). *>
	TreeState state_;
	TreeState next_state;
}

<* Rust: `Tree::state`. *>
fn TreeState* Tree.state(&self) => &self.state_;

<* Same as `state()`. *>
fn TreeState* Tree.get_state(&self) => &self.state_;

<* Release every node. *>
fn void Tree.free(&self)
{
	self.state_.free();
	self.next_state.free();
}

<* Rust: `Tree::update_and_process_changes`. *>
fn void Tree.update_and_process_changes(&self, TreeUpdate* update, ChangeHandler handler)
{
	@pool()
	{
		InternalChanges changes;
		changes.init(tmem);
		self.next_state.update(update, &changes);
		self.process_changes(&changes, handler);
	};
}

<* Rust: `Tree::update_host_focus_state_and_process_changes`. *>
fn void Tree.update_host_focus_state_and_process_changes(&self, bool is_host_focused, ChangeHandler handler)
{
	@pool()
	{
		self.next_state.is_host_focused_ = is_host_focused;
		InternalChanges changes;
		changes.init(tmem);
		self.process_changes(&changes, handler);
	};
}

fn void Tree.process_changes(&self, InternalChanges* changes, ChangeHandler handler) @private
{
	foreach (id : changes.added_node_ids.order)
	{
		if (!changes.added_node_ids.contains(id)) continue;
		NodeRef node = self.next_state.node_by_id((FullNodeId)id)!!;
		if (handler) handler.node_added(&node);
	}
	foreach (id : changes.updated_node_ids.order)
	{
		if (!changes.updated_node_ids.contains(id)) continue;
		NodeRef old_node = self.state_.node_by_id((FullNodeId)id)!!;
		NodeRef new_node = self.next_state.node_by_id((FullNodeId)id)!!;
		if (handler) handler.node_updated(&old_node, &new_node);
	}
	NodeRef? old_focus = self.state_.focus_node();
	NodeRef? new_focus = self.next_state.focus_node();
	bool old_some = @ok(old_focus);
	bool new_some = @ok(new_focus);
	if (old_some != new_some || (old_some && new_some && old_focus!!.full_id() != new_focus!!.full_id()))
	{
		if (try old_node = old_focus)
		{
			uint128 id = (uint128)old_node.full_id();
			if (!changes.updated_node_ids.contains(id) && !changes.removed_node_ids.contains(id))
			{
				if (try old_node_new_version = self.next_state.node_by_id((FullNodeId)id))
				{
					if (handler) handler.node_updated(&old_node, &old_node_new_version);
				}
			}
		}
		if (try new_node = new_focus)
		{
			uint128 id = (uint128)new_node.full_id();
			if (!changes.added_node_ids.contains(id) && !changes.updated_node_ids.contains(id))
			{
				if (try new_node_old_version = self.state_.node_by_id((FullNodeId)id))
				{
					if (handler) handler.node_updated(&new_node_old_version, &new_node);
				}
			}
		}
		NodeRef old_value = old_focus ?? {};
		NodeRef new_value = new_focus ?? {};
		if (handler) handler.focus_moved(old_some ? &old_value : null, new_some ? &new_value : null);
	}
	foreach (id : changes.removed_node_ids.order)
	{
		if (!changes.removed_node_ids.contains(id)) continue;
		if (try node = self.state_.node_by_id((FullNodeId)id))
		{
			if (handler) handler.node_removed(&node);
		}
	}
	Allocator a = self.state_.allocator;
	foreach (id : changes.added_node_ids.order)
	{
		if (!changes.added_node_ids.contains(id)) continue;
		NodeState next = self.next_state.nodes.get(id)!!;
		if (try existing = self.state_.nodes.get_ref(id)) existing.data.free();
		next.data = next.data.clone(a);
		self.state_.nodes.set(id, next);
	}
	foreach (id : changes.updated_node_ids.order)
	{
		if (!changes.updated_node_ids.contains(id)) continue;
		NodeState* next = self.next_state.nodes.get_ref(id)!!;
		NodeState* cur = self.state_.nodes.get_ref(id)!!;
		cur.has_parent = next.has_parent;
		cur.parent = next.parent;
		cur.index = next.index;
		cur.data.clone_from(&next.data);
	}
	foreach (id : changes.removed_node_ids.order)
	{
		if (!changes.removed_node_ids.contains(id)) continue;
		// A node removed and re-added in the same update (Rust: removed after the insert) is gone from both states.
		if (try cur = self.state_.nodes.get_ref(id))
		{
			cur.data.free();
			self.state_.nodes.remove(id);
		}
	}
	if (!self.state_.info.eq(&self.next_state.info))
	{
		self.state_.info.free(a);
		self.state_.info = self.next_state.info.clone(a);
	}
	self.state_.root_ = self.next_state.root_;
	self.state_.focus_ = self.next_state.focus_;
	self.state_.is_host_focused_ = self.next_state.is_host_focused_;
	self.state_.subtrees.free();
	self.state_.subtrees = {};
	self.state_.subtrees.init_from_map(a, &self.next_state.subtrees);
	self.state_.graft_parents.free();
	self.state_.graft_parents = {};
	self.state_.graft_parents.init_from_map(a, &self.next_state.graft_parents);
	self.state_.tree_index_map.clone_from(&self.next_state.tree_index_map);
}

module accesskit_consumer::full_node_id;
import accesskit_consumer, accesskit;

<* Rust: `FullNodeId::new`. *>
fn FullNodeId new(NodeId local_id, TreeIndex tree_index)
	=> (FullNodeId)(((uint128)(ulong)local_id << 64) | (uint128)(uint)tree_index);

module accesskit_consumer::tree;
import accesskit_consumer, accesskit;
alias Tree @private = accesskit_consumer::Tree;
alias TreeState @private = accesskit_consumer::TreeState;

<*
 Build a tree from its initial update (borrowed; `has_tree` must be set and `tree_id` must be ROOT).
 Rust: `Tree::new`.
*>
fn Tree new(TreeUpdate* initial_state, bool is_host_focused, Allocator allocator = mem)
{
	if (!initial_state.has_tree) abort("Tried to initialize the accessibility tree without a root tree. TreeUpdate::tree must be Some.");
	if (initial_state.tree_id != tree_id::ROOT) abort("Cannot initialize with a subtree. TreeUpdate::tree_id must be TreeId::ROOT.");
	TreeState state = {
		.info = initial_state.tree.clone(allocator),
		.is_host_focused_ = is_host_focused,
		.allocator = allocator,
	};
	state.tree_index_map.init(allocator);
	accesskit_consumer::TreeIndex tree_index = state.tree_index_map.get_or_create_index(initial_state.tree_id);
	state.root_ = full_node_id::new(initial_state.tree.root, tree_index);
	state.focus_ = full_node_id::new(initial_state.focus, tree_index);
	state.nodes.init(allocator);
	state.subtrees.init(allocator);
	state.graft_parents.init(allocator);
	state.update(initial_state, null);
	return { .next_state = state.clone(), .state_ = state };
}

module accesskit_consumer;
import accesskit, std::io, std::collections::list, std::collections::map;

// ---------------------------------------------------------------------------------------------------------------------
// NodeRef

<*
 A view of one node of a `TreeState`. Rust: `accesskit_consumer::NodeRef`.
 `id_` is the node's id in its own (sub)tree; `id()` (= `full_id()`) is Rust's `NodeRef::id()`.
*>
struct NodeRef
{
	TreeState* tree_state;
	<* The node's id in its own (sub)tree (Rust: the first component of `NodeRef::id()`). *>
	NodeId id_;
	NodeState* state;
	TreeIndex tree_index;
}

<* The id that is unique across all trees. Rust: `NodeRef::id`. *>
fn FullNodeId NodeRef.id(&self) => full_node_id::new(self.id_, self.tree_index);

<* Same as `id()`. *>
fn FullNodeId NodeRef.full_id(&self) => full_node_id::new(self.id_, self.tree_index);

<* The node's id in its own tree and that tree's id. Rust: `NodeRef::locate`. *>
fn NodeLocation NodeRef.locate(&self) => self.tree_state.locate_node(self.full_id())!!;

<* A node of the same tree as this one, by its tree-local id. *>
fn NodeRef? NodeRef.same_tree_node(&self, NodeId local_id) @private
	=> self.tree_state.node_by_id(full_node_id::new(local_id, self.tree_index));

<* The node's data. Rust: `NodeRef::data`. *>
fn Node* NodeRef.data(&self) => &self.state.data;

<* Rust: `NodeRef::is_focused`. *>
fn bool NodeRef.is_focused(&self)
{
	FullNodeId? focus_id = self.tree_state.focus_id();
	if (catch focus_id) return false;
	NodeRef? focused = self.tree_state.node_by_id(focus_id);
	if (catch focused) return false;
	NodeRef? active = focused.active_descendant();
	if (focus_id == self.full_id()) return !@ok(active);
	if (catch active) return false;
	return active.full_id() == self.full_id();
}

<* Rust: `NodeRef::is_focused_in_tree`. *>
fn bool NodeRef.is_focused_in_tree(&self) => self.tree_state.focus_ == self.full_id();

<* Rust: `NodeRef::is_focusable`. *>
fn bool NodeRef.is_focusable(&self, Filter parent_filter, void* user = null)
	=> self.supports_action(FOCUS, parent_filter, user) || self.is_focused_in_tree();

<* Rust: `NodeRef::is_root`. *>
fn bool NodeRef.is_root(&self) => self.full_id() == self.tree_state.root_;

<* Rust: `NodeRef::parent_id`. *>
fn FullNodeId? NodeRef.parent_id(&self)
{
	if (!self.state.has_parent) return NO_NODE~;
	return self.state.parent;
}

<* Rust: `NodeRef::parent`. *>
fn NodeRef? NodeRef.parent(&self) => self.tree_state.node_by_id(self.parent_id()!);

<* The index of this node in its parent's children. Rust: `NodeRef::parent_and_index`. *>
fn usz? NodeRef.index_in_parent(&self)
{
	if (!self.state.has_parent) return NO_NODE~;
	return self.state.index;
}

<* Rust: `NodeRef::filtered_parent`. *>
fn NodeRef? NodeRef.filtered_parent(&self, Filter filter, void* user = null)
{
	NodeRef current = self.parent()!;
	while (true)
	{
		if (filter(&current, user) == INCLUDE) return current;
		current = current.parent()!;
	}
}

<* Rust: `NodeRef::is_graft` (the node has a `tree_id`: its only child is the root of that subtree). *>
fn bool NodeRef.is_graft(&self) => @ok(self.state.data.tree_id());

<* The single child of a graft node (the subtree root), if that subtree was pushed. Rust: `NodeRef::graft_child_id`. *>
fn FullNodeId? NodeRef.graft_child_id(&self) @private => self.tree_state.subtree_root(self.state.data.tree_id()!);

<* The number of children (a graft node has one once its subtree is pushed). Rust: `NodeRef::child_ids().len()`. *>
fn usz NodeRef.child_count(&self)
{
	if (self.is_graft()) return @ok(self.graft_child_id()) ? 1 : 0;
	return self.state.data.children().len;
}

<* The id of the child at `index`. *>
fn FullNodeId NodeRef.child_id(&self, usz index)
{
	if (self.is_graft()) return self.graft_child_id()!!;
	return full_node_id::new(self.state.data.children()[index], self.tree_index);
}

<* The child at `index`. *>
fn NodeRef NodeRef.child(&self, usz index) => self.tree_state.node_by_id(self.child_id(index))!!;

<* Rust: `NodeRef::child_ids` (collected with `allocator`; `child_ids_iter()` is the iterator). *>
fn FullNodeId[] NodeRef.child_ids(&self, Allocator allocator = tmem)
{
	ChildIds it = self.child_ids_iter();
	FullNodeId[] out = alloc::new_array(allocator, FullNodeId, (sz)it.len());
	foreach (&id : out) *id = it.next()!!;
	return out;
}

<* Rust: `NodeRef::children` (collected with `allocator`). *>
fn NodeRef[] NodeRef.children(&self, Allocator allocator = tmem)
{
	ChildIds it = self.child_ids_iter();
	NodeRef[] out = alloc::new_array(allocator, NodeRef, (sz)it.len());
	foreach (&n : out) *n = self.tree_state.node_by_id(it.next()!!)!!;
	return out;
}

<* Rust: `NodeRef::filtered_children` (collected with `allocator`; `filtered_children_iter()` is the iterator). *>
fn NodeRef[] NodeRef.filtered_children(&self, Filter filter, void* user = null, Allocator allocator = tmem)
{
	List{NodeRef} out;
	out.init(allocator);
	FilteredChildren it = self.filtered_children_iter(filter, user);
	while (try node = it.next()) out.push(node);
	return out.array_view();
}

<* Rust: `NodeRef::first_filtered_child`. *>
fn NodeRef? NodeRef.first_filtered_child(&self, Filter filter, void* user = null)
{
	for (usz i = 0; i < self.child_count(); i++)
	{
		NodeRef child = self.child(i);
		switch (filter(&child, user))
		{
			case INCLUDE: return child;
			case EXCLUDE_NODE: if (try found = child.first_filtered_child(filter, user)) return found;
			case EXCLUDE_SUBTREE: break;
		}
	}
	return NO_NODE~;
}

<* Rust: `NodeRef::last_filtered_child`. *>
fn NodeRef? NodeRef.last_filtered_child(&self, Filter filter, void* user = null)
{
	for (usz i = self.child_count(); i > 0; i--)
	{
		NodeRef child = self.child(i - 1);
		switch (filter(&child, user))
		{
			case INCLUDE: return child;
			case EXCLUDE_NODE: if (try found = child.last_filtered_child(filter, user)) return found;
			case EXCLUDE_SUBTREE: break;
		}
	}
	return NO_NODE~;
}

<* The next sibling (Rust: `NodeRef::following_siblings().next()`). *>
fn NodeRef? NodeRef.next_sibling(&self)
{
	NodeRef parent = self.parent()!;
	usz i = self.state.index + 1;
	if (i >= parent.child_count()) return NO_NODE~;
	return parent.child(i);
}

<* The previous sibling (Rust: `NodeRef::preceding_siblings().next()`). *>
fn NodeRef? NodeRef.previous_sibling(&self)
{
	NodeRef parent = self.parent()!;
	if (self.state.index == 0) return NO_NODE~;
	return parent.child(self.state.index - 1);
}

<* Rust: `NodeRef::following_filtered_siblings().next()` (`next_filtered_sibling`). *>
fn NodeRef? NodeRef.next_filtered_sibling(&self, Filter filter, void* user = null)
{
	NodeRef current = *self;
	bool consider_children = false;
	while (true)
	{
		if (consider_children && current.child_count())
		{
			NodeRef child = current.child(0);
			FilterResult result = filter(&child, user);
			current = child;
			if (result == INCLUDE) return current;
			consider_children = result == EXCLUDE_NODE;
		}
		else if (try sibling = current.next_sibling())
		{
			FilterResult result = filter(&sibling, user);
			current = sibling;
			if (result == INCLUDE) return current;
			if (result == EXCLUDE_NODE) consider_children = true;
		}
		else
		{
			NodeRef parent = current.parent()!;
			current = parent;
			if (filter(&parent, user) != EXCLUDE_NODE) return NO_NODE~;
			consider_children = false;
		}
	}
}

<* Rust: `NodeRef::preceding_filtered_siblings().next()` (`previous_filtered_sibling`). *>
fn NodeRef? NodeRef.previous_filtered_sibling(&self, Filter filter, void* user = null)
{
	NodeRef current = *self;
	bool consider_children = false;
	while (true)
	{
		if (consider_children && current.child_count())
		{
			NodeRef child = current.child(current.child_count() - 1);
			FilterResult result = filter(&child, user);
			current = child;
			if (result == INCLUDE) return current;
			consider_children = result == EXCLUDE_NODE;
		}
		else if (try sibling = current.previous_sibling())
		{
			FilterResult result = filter(&sibling, user);
			current = sibling;
			if (result == INCLUDE) return current;
			if (result == EXCLUDE_NODE) consider_children = true;
		}
		else
		{
			NodeRef parent = current.parent()!;
			current = parent;
			if (filter(&parent, user) != EXCLUDE_NODE) return NO_NODE~;
			consider_children = false;
		}
	}
}

<* Rust: `NodeRef::deepest_first_child`. *>
fn NodeRef? NodeRef.deepest_first_child(&self)
{
	if (!self.child_count()) return NO_NODE~;
	NodeRef deepest = self.child(0);
	while (deepest.child_count()) deepest = deepest.child(0);
	return deepest;
}

<* Rust: `NodeRef::deepest_last_child`. *>
fn NodeRef? NodeRef.deepest_last_child(&self)
{
	if (!self.child_count()) return NO_NODE~;
	NodeRef deepest = self.child(self.child_count() - 1);
	while (deepest.child_count()) deepest = deepest.child(deepest.child_count() - 1);
	return deepest;
}

<* Rust: `NodeRef::deepest_first_filtered_child`. *>
fn NodeRef? NodeRef.deepest_first_filtered_child(&self, Filter filter, void* user = null)
{
	NodeRef deepest = self.first_filtered_child(filter, user)!;
	while (try next = deepest.first_filtered_child(filter, user)) deepest = next;
	return deepest;
}

<* Rust: `NodeRef::deepest_last_filtered_child`. *>
fn NodeRef? NodeRef.deepest_last_filtered_child(&self, Filter filter, void* user = null)
{
	NodeRef deepest = self.last_filtered_child(filter, user)!;
	while (try next = deepest.last_filtered_child(filter, user)) deepest = next;
	return deepest;
}

<* Rust: `NodeRef::is_descendant_of`. *>
fn bool NodeRef.is_descendant_of(&self, NodeRef* ancestor)
{
	if (self.full_id() == ancestor.full_id()) return true;
	NodeRef current = *self;
	while (try parent = current.parent())
	{
		if (parent.full_id() == ancestor.full_id()) return true;
		current = parent;
	}
	return false;
}

<* The transform set on this node only. Rust: `NodeRef::direct_transform`. *>
fn Affine NodeRef.direct_transform(&self) => self.data().transform() ?? affine::IDENTITY;

<* This node's transform combined with its ancestors'. Rust: `NodeRef::transform`. *>
fn Affine NodeRef.transform(&self)
{
	Affine acc = self.direct_transform();
	NodeRef current = *self;
	while (try parent = current.parent())
	{
		acc = parent.direct_transform() * acc;
		current = parent;
	}
	return acc;
}

<* Rust: `NodeRef::relative_transform`. *>
fn Affine NodeRef.relative_transform(&self, NodeRef* stop_at)
{
	Affine acc = self.direct_transform();
	NodeRef current = *self;
	while (try parent = current.parent())
	{
		if (parent.full_id() == stop_at.full_id()) break;
		acc = parent.direct_transform() * acc;
		current = parent;
	}
	return acc;
}

<* Rust: `NodeRef::raw_bounds`. *>
fn Rect? NodeRef.raw_bounds(&self) => self.data().bounds();

<* Rust: `NodeRef::has_bounds`. *>
fn bool NodeRef.has_bounds(&self) => @ok(self.data().bounds());

<* The transformed bounding box relative to the tree's container. Rust: `NodeRef::bounding_box`. *>
fn Rect? NodeRef.bounding_box(&self) => self.transform().transform_rect_bbox(self.raw_bounds()!);

<* Rust: `NodeRef::bounding_box_in_coordinate_space`. *>
fn Rect? NodeRef.bounding_box_in_coordinate_space(&self, NodeRef* other)
	=> self.relative_transform(other).transform_rect_bbox(self.raw_bounds()!);

<*
 The deepest filtered node, this one or a descendant, at `point` (in this node's coordinate space), and `point` in
 that node's coordinate space (stored to `out_point` when it is not null). Children are searched last-to-first and a
 node's own bounds are tested after all its descendants miss. Rust: `NodeRef::hit_test`.
*>
fn NodeRef? NodeRef.hit_test(&self, Point point, Filter filter, void* user = null, Point* out_point = null)
{
	FilterResult result = filter(self, user);
	if (result == EXCLUDE_SUBTREE) return NO_NODE~;
	for (usz i = self.child_count(); i > 0; i--)
	{
		NodeRef child = self.child(i - 1);
		Point child_point = child.direct_transform().inverse().mul_point(point);
		if (try found = child.hit_test(child_point, filter, user, out_point)) return found;
	}
	if (result == INCLUDE)
	{
		if (try rect = self.raw_bounds())
		{
			if (rect.contains(point))
			{
				if (out_point) *out_point = point;
				return *self;
			}
		}
	}
	return NO_NODE~;
}

<* The deepest filtered node, this one or a descendant, at `point` in this node's coordinate space. Rust: `NodeRef::node_at_point`. *>
fn NodeRef? NodeRef.node_at_point(&self, Point point, Filter filter, void* user = null) => self.hit_test(point, filter, user);

<* Rust: `NodeRef::role`. *>
fn Role NodeRef.role(&self) => self.data().role();

<* Rust: `NodeRef::is_busy`. *>
fn bool NodeRef.is_busy(&self) => self.data().is_busy();

<* Inherited from ancestors. Rust: `NodeRef::is_hidden`. *>
fn bool NodeRef.is_hidden(&self)
{
	NodeRef node = *self;
	while (true)
	{
		if (node.data().is_hidden()) return true;
		NodeRef? parent = node.parent();
		if (catch parent) return false;
		node = parent;
	}
}

<* Rust: `NodeRef::is_disabled`. *>
fn bool NodeRef.is_disabled(&self) => self.data().is_disabled();

<* Rust: `NodeRef::is_read_only`. *>
fn bool NodeRef.is_read_only(&self)
	=> self.data().is_read_only() || self.should_have_read_only_state_by_default() || !self.is_read_only_supported();

<* Rust: `NodeRef::is_read_only_or_disabled`. *>
fn bool NodeRef.is_read_only_or_disabled(&self) => self.is_read_only() || self.is_disabled();

<* Rust: `NodeRef::toggled`. *>
fn Toggled? NodeRef.toggled(&self) => self.data().toggled();

<* Rust: `NodeRef::numeric_value`. *>
fn double? NodeRef.numeric_value(&self) => self.data().numeric_value();

<* Rust: `NodeRef::min_numeric_value`. *>
fn double? NodeRef.min_numeric_value(&self) => self.data().min_numeric_value();

<* Rust: `NodeRef::max_numeric_value`. *>
fn double? NodeRef.max_numeric_value(&self) => self.data().max_numeric_value();

<* Rust: `NodeRef::numeric_value_step`. *>
fn double? NodeRef.numeric_value_step(&self) => self.data().numeric_value_step();

<* Rust: `NodeRef::clips_children`. *>
fn bool NodeRef.clips_children(&self) => self.data().clips_children();

<* Rust: `NodeRef::is_selected`. *>
fn bool? NodeRef.is_selected(&self) => self.data().is_selected();

<* Rust: `NodeRef::is_required`. *>
fn bool NodeRef.is_required(&self) => self.data().is_required();

<* Inherited from ancestors, default `OFF`. Rust: `NodeRef::live`. *>
fn Live NodeRef.live(&self)
{
	if (try live = self.data().live()) return live;
	if (try parent = self.parent()) return parent.live();
	return OFF;
}

<* Rust: `NodeRef::is_text_input`. *>
fn bool NodeRef.is_text_input(&self)
{
	switch (self.role())
	{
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
		case URL_INPUT:
		case EDITABLE_COMBO_BOX:
		case SPIN_BUTTON:
			return true;
		default:
			return false;
	}
}

<* Rust: `NodeRef::is_multiline`. *>
fn bool NodeRef.is_multiline(&self) => self.role() == MULTILINE_TEXT_INPUT;

<* Rust: `NodeRef::is_password_input`. *>
fn bool NodeRef.is_password_input(&self) => self.role() == PASSWORD_INPUT;

<* Rust: `NodeRef::is_dialog`. *>
fn bool NodeRef.is_dialog(&self) => self.role() == ALERT_DIALOG || self.role() == DIALOG;

<* Rust: `NodeRef::is_modal`. *>
fn bool NodeRef.is_modal(&self) => self.data().is_modal();

<* Rust: `NodeRef::orientation`. *>
fn Orientation? NodeRef.orientation(&self)
{
	if (try o = self.data().orientation()) return o;
	if (self.role() == LIST_BOX) return VERTICAL;
	if (self.role() == TAB_LIST) return HORIZONTAL;
	return NO_NODE~;
}

<* Rust: `NodeRef::supports_action`. *>
fn bool NodeRef.supports_action(&self, Action action, Filter parent_filter, void* user = null)
{
	if (self.data().supports_action(action)) return true;
	if (try parent = self.filtered_parent(parent_filter, user)) return parent.data().child_supports_action(action);
	return false;
}

<* Rust: `NodeRef::is_clickable`. *>
fn bool NodeRef.is_clickable(&self, Filter parent_filter, void* user = null) => self.supports_action(CLICK, parent_filter, user);

<* Rust: `NodeRef::is_selectable`. *>
fn bool NodeRef.is_selectable(&self) => @ok(self.is_selected()) && !self.is_disabled();

<* Rust: `NodeRef::supports_toggle`. *>
fn bool NodeRef.supports_toggle(&self) => @ok(self.toggled());

<* Rust: `NodeRef::supports_expand_collapse`. *>
fn bool NodeRef.supports_expand_collapse(&self)
{
	if (@ok(self.data().has_popup()) || @ok(self.data().is_expanded())) return true;
	switch (self.role())
	{
		case COMBO_BOX:
		case EDITABLE_COMBO_BOX:
		case DISCLOSURE_TRIANGLE:
		case TREE_ITEM: return true;
		default: return false;
	}
}

<* Rust: `NodeRef::is_invocable`. *>
fn bool NodeRef.is_invocable(&self, Filter parent_filter, void* user = null)
	=> self.is_clickable(parent_filter, user) && !self.is_text_input() && self.role() != DOCUMENT && self.role() != TERMINAL
	&& !self.supports_toggle() && !self.supports_expand_collapse() && !@ok(self.is_selected());

<* Rust: `NodeRef::supports_increment`. *>
fn bool NodeRef.supports_increment(&self, Filter parent_filter, void* user = null) => self.supports_action(INCREMENT, parent_filter, user);

<* Rust: `NodeRef::supports_decrement`. *>
fn bool NodeRef.supports_decrement(&self, Filter parent_filter, void* user = null) => self.supports_action(DECREMENT, parent_filter, user);

<* Rust: `NodeRef::active_descendant`. *>
fn NodeRef? NodeRef.active_descendant(&self) => self.same_tree_node(self.data().active_descendant()!);

<* Rust: `NodeRef::is_read_only_supported`. *>
fn bool NodeRef.is_read_only_supported(&self)
{
	if (self.is_text_input()) return true;
	switch (self.role())
	{
		case CHECK_BOX:
		case COLOR_WELL:
		case COMBO_BOX:
		case GRID:
		case LIST_BOX:
		case MENU_ITEM_CHECK_BOX:
		case MENU_ITEM_RADIO:
		case MENU_LIST_POPUP:
		case RADIO_BUTTON:
		case RADIO_GROUP:
		case SLIDER:
		case SWITCH:
		case TREE_GRID: return true;
		default: return false;
	}
}

<* Rust: `NodeRef::should_have_read_only_state_by_default`. *>
fn bool NodeRef.should_have_read_only_state_by_default(&self)
{
	switch (self.role())
	{
		case ARTICLE:
		case DEFINITION:
		case DESCRIPTION_LIST:
		case DOCUMENT:
		case GRAPHICS_DOCUMENT:
		case IMAGE:
		case LIST:
		case LIST_ITEM:
		case PDF_ROOT:
		case PROGRESS_INDICATOR:
		case ROOT_WEB_AREA:
		case TERM:
		case TIMER:
		case TOOLBAR:
		case TOOLTIP: return true;
		default: return false;
	}
}

// --- labels and values ---

<*
 The nodes that label this one: the explicit `labelled_by` list, or for buttons, check boxes, links, menu items and
 radio buttons without one, the label/image descendants. Rust: `NodeRef::labelled_by`.
*>
fn NodeRef[] NodeRef.labelled_by(&self, Allocator allocator = tmem)
{
	NodeId[] explicit = self.data().labelled_by();
	if (!explicit.len)
	{
		switch (self.role())
		{
			case BUTTON:
			case CHECK_BOX:
			case DEFAULT_BUTTON:
			case LINK:
			case MENU_ITEM:
			case MENU_ITEM_CHECK_BOX:
			case MENU_ITEM_RADIO:
			case RADIO_BUTTON:
				return self.filtered_children(&descendant_label_filter, null, allocator);
			default:
				break;
		}
	}
	List{NodeRef} out;
	out.init(allocator);
	foreach (id : explicit)
	{
		if (try node = self.same_tree_node(id)) out.push(node);
	}
	return out.array_view();
}

<* Rust: `NodeRef::label_comes_from_value`. *>
fn bool NodeRef.label_comes_from_value(&self) => self.role() == LABEL;

<* Rust: `NodeRef::has_label`. *>
fn bool NodeRef.has_label(&self)
{
	if (@ok(self.data().label())) return true;
	@pool()
	{
		foreach (node : self.labelled_by(tmem))
		{
			if (node.label_comes_from_value() ? node.has_value() : @ok(node.data().label())) return true;
		}
	};
	return false;
}

<*
 The label, own or from `labelled_by` nodes joined by spaces: a single allocation from `allocator` that the
 caller frees with `label.free(allocator)`. Rust: `NodeRef::label`.
*>
fn String? NodeRef.label(&self, Allocator allocator = tmem)
{
	if (try label = self.data().label()) return label.copy(allocator);
	// Built in tmem and copied out: a DString's view is not a block `allocator` can free.
	DString out;
	out.init(tmem);
	bool wrote_one = false;
	@pool()
	{
		foreach (node : self.labelled_by(tmem))
		{
			String? text = node.label_comes_from_value() ? node.value(tmem) : node.data().label();
			if (try text)
			{
				if (wrote_one) out.append(" ");
				out.append(text);
				wrote_one = true;
			}
		}
	};
	if (!wrote_one) return NO_NODE~;
	return out.str_view().copy(allocator);
}

<* Rust: `NodeRef::description`. *>
fn String? NodeRef.description(&self) => self.data().description();

<* Rust: `NodeRef::url`. *>
fn String? NodeRef.url(&self) => self.data().url();

<* The text runs of this text node. Rust: `NodeRef::text_runs`. *>
fn NodeRef[] NodeRef.text_runs(&self, Allocator allocator = tmem)
{
	FullNodeId id = self.full_id();
	return self.filtered_children(&text_node_filter, &id, allocator);
}

<* Rust: `NodeRef::supports_text_ranges`. *>
fn bool NodeRef.supports_text_ranges(&self)
{
	if (!(self.is_text_input() || self.role() == LABEL || self.role() == DOCUMENT || self.role() == TERMINAL)) return false;
	FullNodeId id = self.full_id();
	return @ok(self.first_filtered_child(&text_node_filter, &id));
}

fn bool NodeRef.is_empty_text_input(&self) @private
{
	@pool()
	{
		NodeRef[] runs = self.text_runs(tmem);
		if (!runs.len) return true;
		String? value = runs[0].data().value();
		return (!@ok(value) || !value!!.len) && runs.len == 1;
	};
}

<* The placeholder, exposed only on empty text inputs. Rust: `NodeRef::placeholder`. *>
fn String? NodeRef.placeholder(&self)
{
	String placeholder = self.data().placeholder()!;
	if (!self.is_text_input() || !self.is_empty_text_input()) return NO_NODE~;
	return placeholder;
}

fn String NodeRef.run_characters(&self, usz index) @private
{
	String value = self.data().value() ?? "";
	usz start = 0;
	char[] lengths = self.data().character_lengths();
	for (usz i = 0; i < index; i++) start += lengths[i];
	usz end = start + lengths[index];
	if (end > value.len) return "";
	return value[start:end - start];
}

<* Rust: `NodeRef::text_runs_need_masking`. *>
fn bool NodeRef.text_runs_need_masking(&self)
{
	if (!self.is_password_input()) return false;
	@pool()
	{
		String first;
		bool have_first;
		foreach (run : self.text_runs(tmem))
		{
			for (usz i = 0; i < run.data().character_lengths().len; i++)
			{
				String c = run.run_characters(i);
				if (!have_first)
				{
					first = c;
					have_first = true;
				}
				else if (c != first)
				{
					return true;
				}
			}
		}
	};
	return false;
}

<*
 The text of the whole document: a single allocation from `allocator` (even when empty) that the caller frees
 with `text.free(allocator)`. Rust: `NodeRef::document_range().text()`.
*>
fn String NodeRef.document_text(&self, Allocator allocator = tmem)
{
	DString out;
	out.init(tmem);
	bool masked = self.text_runs_need_masking();
	@pool()
	{
		foreach (run : self.text_runs(tmem))
		{
			if (masked)
			{
				for (usz i = 0; i < run.data().character_lengths().len; i++) out.append(PASSWORD_MASKING_CHARACTER);
			}
			else
			{
				out.append(run.data().value() ?? "");
			}
		}
	};
	return out.str_view().copy(allocator);
}

<*
 The value, own (masked for passwords) or the document text of single-line text nodes: a single allocation
 from `allocator` that the caller frees with `value.free(allocator)`. Rust: `NodeRef::value`.
*>
fn String? NodeRef.value(&self, Allocator allocator = tmem)
{
	if (try value = self.data().value())
	{
		if (self.is_password_input()) return self.password_value(allocator, value);
		return value.copy(allocator);
	}
	if (self.supports_text_ranges() && !self.is_multiline()) return self.document_text(allocator);
	return NO_NODE~;
}

fn String NodeRef.password_value(&self, Allocator allocator, String value) @private
{
	usz character_count;
	if (self.supports_text_ranges())
	{
		if (!self.text_runs_need_masking()) return value.copy(allocator);
		@pool()
		{
			foreach (run : self.text_runs(tmem)) character_count += run.data().character_lengths().len;
		};
	}
	else
	{
		Char32[] chars = value.to_utf32(tmem)!!;
		bool distinct = false;
		foreach (c : chars) if (c != chars[0]) distinct = true;
		if (!distinct) return value.copy(allocator);
		character_count = chars.len;
	}
	DString out;
	out.init(tmem);
	for (usz i = 0; i < character_count; i++) out.append(PASSWORD_MASKING_CHARACTER);
	return out.str_view().copy(allocator);
}

<* Rust: `NodeRef::has_value`. *>
fn bool NodeRef.has_value(&self) => @ok(self.data().value()) || (self.supports_text_ranges() && !self.is_multiline());

<* Rust: `NodeRef::is_item_like`. *>
fn bool NodeRef.is_item_like(&self)
{
	switch (self.role())
	{
		case ARTICLE:
		case COMMENT:
		case LIST_ITEM:
		case MENU_ITEM:
		case MENU_ITEM_RADIO:
		case TAB:
		case MENU_ITEM_CHECK_BOX:
		case TREE_ITEM:
		case LIST_BOX_OPTION:
		case MENU_LIST_OPTION:
		case RADIO_BUTTON:
		case TERM: return true;
		default: return false;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// NodeRef: more properties, siblings and selection helpers (Rust: node.rs)

module accesskit_consumer;
import accesskit, std::collections::list;

<* Rust: `NodeRef::parent_and_index` (the parent, and this node's index in its children). *>
fn NodeRef? NodeRef.parent_and_index(&self, usz* index)
{
	NodeRef parent = self.parent()!;
	*index = self.state.index;
	return parent;
}

<*
 The siblings after this node, nearest first (collected with `allocator`; none under a graft node).
 Rust: `NodeRef::following_siblings`.
*>
fn NodeRef[] NodeRef.following_siblings(&self, Allocator allocator = tmem)
{
	FollowingSiblings it = self.following_sibling_ids_iter();
	NodeRef[] out = alloc::new_array(allocator, NodeRef, (sz)it.len());
	foreach (&n : out) *n = it.next_node()!!;
	return out;
}

<*
 The ids of the siblings after this node, nearest first (collected with `allocator`; none under a graft node).
 Rust: `NodeRef::following_sibling_ids` (`following_sibling_ids_iter()` is the iterator).
*>
fn FullNodeId[] NodeRef.following_sibling_ids(&self, Allocator allocator = tmem)
{
	FollowingSiblings it = self.following_sibling_ids_iter();
	FullNodeId[] out = alloc::new_array(allocator, FullNodeId, (sz)it.len());
	foreach (&id : out) *id = it.next()!!;
	return out;
}

<*
 The siblings before this node, nearest first (collected with `allocator`; none under a graft node).
 Rust: `NodeRef::preceding_siblings`.
*>
fn NodeRef[] NodeRef.preceding_siblings(&self, Allocator allocator = tmem)
{
	PrecedingSiblings it = self.preceding_sibling_ids_iter();
	NodeRef[] out = alloc::new_array(allocator, NodeRef, (sz)it.len());
	foreach (&n : out) *n = it.next_node()!!;
	return out;
}

<*
 The ids of the siblings before this node, nearest first (collected with `allocator`).
 Rust: `NodeRef::preceding_sibling_ids` (`preceding_sibling_ids_iter()` is the iterator).
*>
fn FullNodeId[] NodeRef.preceding_sibling_ids(&self, Allocator allocator = tmem)
{
	PrecedingSiblings it = self.preceding_sibling_ids_iter();
	FullNodeId[] out = alloc::new_array(allocator, FullNodeId, (sz)it.len());
	foreach (&id : out) *id = it.next()!!;
	return out;
}

<*
 Rust: `NodeRef::following_filtered_siblings` (collected with `allocator`; `following_filtered_siblings_iter()` is the
 iterator).
*>
fn NodeRef[] NodeRef.following_filtered_siblings(&self, Filter filter, void* user = null, Allocator allocator = tmem)
{
	List{NodeRef} out;
	out.init(allocator);
	FollowingFilteredSiblings it = self.following_filtered_siblings_iter(filter, user);
	while (try node = it.next()) out.push(node);
	return out.array_view();
}

<*
 Rust: `NodeRef::preceding_filtered_siblings` (nearest first, collected with `allocator`;
 `preceding_filtered_siblings_iter()` is the iterator).
*>
fn NodeRef[] NodeRef.preceding_filtered_siblings(&self, Filter filter, void* user = null, Allocator allocator = tmem)
{
	List{NodeRef} out;
	out.init(allocator);
	PrecedingFilteredSiblings it = self.preceding_filtered_siblings_iter(filter, user);
	while (try node = it.next()) out.push(node);
	return out.array_view();
}

<* Rust: `NodeRef::role_description`. *>
fn String? NodeRef.role_description(&self) => self.data().role_description();
<* Rust: `NodeRef::has_role_description`. *>
fn bool NodeRef.has_role_description(&self) => @ok(self.data().role_description());
<* Rust: `NodeRef::is_live_atomic`. *>
fn bool NodeRef.is_live_atomic(&self) => self.data().is_live_atomic();
<* Rust: `NodeRef::column_index_text`. *>
fn String? NodeRef.column_index_text(&self) => self.data().column_index_text();
<* Rust: `NodeRef::row_index_text`. *>
fn String? NodeRef.row_index_text(&self) => self.data().row_index_text();
<* Rust: `NodeRef::braille_label`. *>
fn String? NodeRef.braille_label(&self) => self.data().braille_label();
<* Rust: `NodeRef::has_braille_label`. *>
fn bool NodeRef.has_braille_label(&self) => @ok(self.data().braille_label());
<* Rust: `NodeRef::braille_role_description`. *>
fn String? NodeRef.braille_role_description(&self) => self.data().braille_role_description();
<* Rust: `NodeRef::has_braille_role_description`. *>
fn bool NodeRef.has_braille_role_description(&self) => @ok(self.data().braille_role_description());
<* Rust: `NodeRef::aria_current`. *>
fn accesskit::AriaCurrent? NodeRef.aria_current(&self) => self.data().aria_current();
<* Rust: `NodeRef::has_popup`. *>
fn accesskit::HasPopup? NodeRef.has_popup(&self) => self.data().has_popup();
<* Rust: `NodeRef::level`. *>
fn usz? NodeRef.level(&self) => self.data().level();
<* Rust: `NodeRef::numeric_value_jump`. *>
fn double? NodeRef.numeric_value_jump(&self) => self.data().numeric_value_jump();
<* Rust: `NodeRef::scroll_x`. *>
fn double? NodeRef.scroll_x(&self) => self.data().scroll_x();
<* Rust: `NodeRef::scroll_x_min`. *>
fn double? NodeRef.scroll_x_min(&self) => self.data().scroll_x_min();
<* Rust: `NodeRef::scroll_x_max`. *>
fn double? NodeRef.scroll_x_max(&self) => self.data().scroll_x_max();
<* Rust: `NodeRef::scroll_y`. *>
fn double? NodeRef.scroll_y(&self) => self.data().scroll_y();
<* Rust: `NodeRef::scroll_y_min`. *>
fn double? NodeRef.scroll_y_min(&self) => self.data().scroll_y_min();
<* Rust: `NodeRef::scroll_y_max`. *>
fn double? NodeRef.scroll_y_max(&self) => self.data().scroll_y_max();
<* Rust: `NodeRef::is_multiselectable`. *>
fn bool NodeRef.is_multiselectable(&self) => self.data().is_multiselectable();

<* Rust: `NodeRef::size_of_set_from_container`. *>
fn usz? NodeRef.size_of_set_from_container(&self, Filter filter, void* user = null)
{
	NodeRef? parent = self.filtered_parent(filter, user);
	while (try node = parent)
	{
		if (try size_of_set = node.size_of_set()) return size_of_set;
		parent = node.filtered_parent(filter, user);
	}
	return NO_NODE~;
}

<* Rust: `NodeRef::size_of_set` (not computed when it is not provided, as in Rust). *>
fn usz? NodeRef.size_of_set(&self) => self.data().size_of_set();
<* Rust: `NodeRef::position_in_set` (not computed when it is not provided, as in Rust). *>
fn usz? NodeRef.position_in_set(&self) => self.data().position_in_set();
<* Rust: `NodeRef::sort_direction`. *>
fn accesskit::SortDirection? NodeRef.sort_direction(&self) => self.data().sort_direction();
<* Rust: `NodeRef::has_description`. *>
fn bool NodeRef.has_description(&self) => @ok(self.data().description());

<* Rust: `NodeRef::supports_url`. *>
fn bool NodeRef.supports_url(&self)
{
	switch (self.role())
	{
		case LINK:
		case DOC_BACK_LINK:
		case DOC_BIBLIO_REF:
		case DOC_GLOSS_REF:
		case DOC_NOTE_REF:
			return @ok(self.url());
		default:
			return false;
	}
}

<* Rust: `NodeRef::is_touch_transparent`. *>
fn bool NodeRef.is_touch_transparent(&self) => self.data().is_touch_transparent();

<* Rust: `NodeRef::is_container_with_selectable_children`. *>
fn bool NodeRef.is_container_with_selectable_children(&self)
{
	switch (self.role())
	{
		case COMBO_BOX:
		case EDITABLE_COMBO_BOX:
		case GRID:
		case LIST_BOX:
		case LIST_GRID:
		case MENU:
		case MENU_BAR:
		case MENU_LIST_POPUP:
		case RADIO_GROUP:
		case TAB_LIST:
		case TOOLBAR:
		case TREE:
		case TREE_GRID:
			return true;
		default:
			return false;
	}
}

<* The nodes this node controls (collected with `allocator`). Rust: `NodeRef::controls`. *>
fn NodeRef[] NodeRef.controls(&self, Allocator allocator = tmem)
{
	NodeId[] ids = self.data().controls();
	NodeRef[] out = alloc::new_array(allocator, NodeRef, (sz)ids.len);
	foreach (i, id : ids) out[i] = self.same_tree_node(id)!!;
	return out;
}

<* The value without masking or text-run fallback. Rust: `NodeRef::raw_value`. *>
fn String? NodeRef.raw_value(&self) => self.data().value();
<* Rust: `NodeRef::author_id`. *>
fn String? NodeRef.author_id(&self) => self.data().author_id();
<* Rust: `NodeRef::html_id`. *>
fn String? NodeRef.html_id(&self) => self.data().html_id();
<* Rust: `NodeRef::has_html_id`. *>
fn bool NodeRef.has_html_id(&self) => @ok(self.data().html_id());
<* Rust: `NodeRef::class_name`. *>
fn String? NodeRef.class_name(&self) => self.data().class_name();

<* A filter and its captures, wrapped by another filter. *>
struct WrappedFilter @private
{
	Filter filter;
	void* user;
}

<* Rust: `NodeRef::selection_container`. *>
fn NodeRef? NodeRef.selection_container(&self, Filter filter, void* user = null)
{
	WrappedFilter wrapped = { filter, user };
	return self.filtered_parent(fn FilterResult(NodeRef* parent, void* w) {
		WrappedFilter* wrapped = w;
		FilterResult result = wrapped.filter(parent, wrapped.user);
		if (result != INCLUDE) return result;
		return parent.is_container_with_selectable_children() ? INCLUDE : EXCLUDE_NODE;
	}, &wrapped);
}

<* The item-like children (collected with `allocator`). Rust: `NodeRef::items`. *>
fn NodeRef[] NodeRef.items(&self, Filter filter, void* user = null, Allocator allocator = tmem)
{
	WrappedFilter wrapped = { filter, user };
	return self.filtered_children(fn FilterResult(NodeRef* child, void* w) {
		WrappedFilter* wrapped = w;
		FilterResult result = wrapped.filter(child, wrapped.user);
		if (result != INCLUDE) return result;
		return child.is_item_like() ? INCLUDE : EXCLUDE_NODE;
	}, &wrapped, allocator);
}

<* Append the label to `out`; false if there is none. Rust: `NodeRef::write_label`. *>
fn bool NodeRef.write_label(&self, DString* out)
{
	String? label = self.label(tmem);
	if (catch label) return false;
	out.append(label);
	return true;
}

<* Append the value to `out` (masked for passwords); false if there is none. Rust: `NodeRef::write_value`. *>
fn bool NodeRef.write_value(&self, DString* out)
{
	String? value = self.value(tmem);
	if (catch value) return false;
	out.append(value);
	return true;
}

<* Rust: `NodeRef::raw_text_selection`. *>
fn accesskit::TextSelection? NodeRef.raw_text_selection(&self) => self.data().text_selection();

<* The child indices from the root down to this node (allocated with `allocator`). Rust: `NodeRef::index_path`. *>
fn usz[] NodeRef.index_path(&self, Allocator allocator = tmem) => self.relative_index_path(self.tree_state.root_id(), allocator);

<*
 The child indices from `ancestor_id` down to this node (allocated with `allocator`). Rust: `NodeRef::relative_index_path`.
 @require ancestor_id == self.full_id() || @ok(self.parent_id()) : "the ancestor must be an ancestor of this node"
*>
fn usz[] NodeRef.relative_index_path(&self, FullNodeId ancestor_id, Allocator allocator = tmem)
{
	List{usz} path;
	path.init(tmem);
	NodeRef current = *self;
	while (current.full_id() != ancestor_id)
	{
		usz index;
		current = current.parent_and_index(&index)!!;
		path.push(index);
	}
	usz[] out = alloc::new_array(allocator, usz, (sz)path.len());
	foreach (usz i, &v : out) *v = path[(sz)(out.len - 1 - i)];
	return out;
}
