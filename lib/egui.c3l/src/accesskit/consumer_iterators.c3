// Copyright 2021 The AccessKit Authors. All rights reserved.
// Licensed under the Apache License, Version 2.0 (found in
// the LICENSE-APACHE file) or the MIT license (found in
// the LICENSE-MIT file), at your option.

// Derived from Chromium's accessibility abstraction.
// Copyright 2018 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE.chromium file.

<*
 Port of `accesskit_consumer::iterators`: allocation-free, double-ended iterators over the children and siblings of a
 `NodeRef`. Each `next()` / `next_back()` returns `T?` and fails with `NO_NODE` once the iterator is exhausted (Rust:
 `None`); they are fused, so they keep failing afterwards. The iterators borrow the `TreeState` of the node they were
 created from and are invalidated by the next tree update.
*>
module accesskit_consumer;
import accesskit;

// ---------------------------------------------------------------------------------------------------------------------
// ChildIds

<*
 Iterator over child NodeIds, handling both normal nodes and graft nodes.

 Rust: `accesskit_consumer::ChildIds`, an enum; here `is_graft` selects the variant (`Graft(Option<FullNodeId>)` is
 `has_graft_child` + `graft_child`, `Normal { parent_id, children }` is `parent_id` + the remaining `children`).
*>
struct ChildIds
{
	bool is_graft;
	<* Normal: the parent, whose tree the children belong to. *>
	FullNodeId parent_id;
	<* Normal: the children not yet yielded (borrowed from the parent's node data). *>
	NodeId[] children;
	<* Graft: whether the subtree root is still to be yielded. *>
	bool has_graft_child;
	<* Graft: the subtree root. *>
	FullNodeId graft_child;
}

<*
 Rust: `<ChildIds as Iterator>::next`.
 @return? NO_NODE
*>
fn FullNodeId? ChildIds.next(&self)
{
	if (self.is_graft)
	{
		if (!self.has_graft_child) return NO_NODE~;
		self.has_graft_child = false;
		return self.graft_child;
	}
	if (!self.children.len) return NO_NODE~;
	NodeId child = self.children[0];
	self.children = self.children[1..];
	return self.parent_id.with_same_tree(child);
}

<*
 Rust: `<ChildIds as DoubleEndedIterator>::next_back`.
 @return? NO_NODE
*>
fn FullNodeId? ChildIds.next_back(&self)
{
	if (self.is_graft) return self.next();
	if (!self.children.len) return NO_NODE~;
	NodeId child = self.children[^1];
	self.children = self.children[:self.children.len - 1];
	return self.parent_id.with_same_tree(child);
}

<* The number of ids left. Rust: `<ChildIds as ExactSizeIterator>::len`. *>
fn usz ChildIds.len(&self)
{
	if (self.is_graft) return self.has_graft_child ? 1 : 0;
	return self.children.len;
}

// ---------------------------------------------------------------------------------------------------------------------
// FollowingSiblings / PrecedingSiblings

<*
 An iterator that yields following siblings of a node.

 This struct is created by the `following_sibling_ids_iter` method on `NodeRef` (Rust: `NodeRef::following_siblings`,
 `NodeRef::following_sibling_ids`). `next_node()` / `next_back_node()` yield the nodes instead of their ids.
 Rust: `accesskit_consumer::FollowingSiblings`.
*>
struct FollowingSiblings
{
	usz back_position;
	bool done;
	usz front_position;
	<* Rust: `parent: Option<NodeRef>`. *>
	bool has_parent;
	NodeRef parent;
	FullNodeId node_id;
}

<*
 Rust: `<FollowingSiblings as Iterator>::next`.
 @return? NO_NODE
*>
fn FullNodeId? FollowingSiblings.next(&self)
{
	if (self.done) return NO_NODE~;
	self.done = self.front_position == self.back_position;
	if (!self.has_parent) return NO_NODE~;
	NodeId[] children = self.parent.data().children();
	if (self.front_position >= children.len) return NO_NODE~;
	NodeId child = children[self.front_position];
	self.front_position++;
	return self.node_id.with_same_tree(child);
}

<*
 Rust: `<FollowingSiblings as DoubleEndedIterator>::next_back`.
 @return? NO_NODE
*>
fn FullNodeId? FollowingSiblings.next_back(&self)
{
	if (self.done) return NO_NODE~;
	self.done = self.back_position == self.front_position;
	if (!self.has_parent) return NO_NODE~;
	NodeId[] children = self.parent.data().children();
	if (self.back_position >= children.len) return NO_NODE~;
	NodeId child = children[self.back_position];
	self.back_position--;
	return self.node_id.with_same_tree(child);
}

<* The number of siblings left. Rust: `<FollowingSiblings as ExactSizeIterator>::len`. *>
fn usz FollowingSiblings.len(&self) => self.done ? 0 : self.back_position + 1 - self.front_position;

<*
 The next sibling node (Rust: `NodeRef::following_siblings().next()`).
 @return? NO_NODE
*>
fn NodeRef? FollowingSiblings.next_node(&self) => self.parent.tree_state.node_by_id(self.next()!);

<*
 The last remaining sibling node (Rust: `NodeRef::following_siblings().next_back()`).
 @return? NO_NODE
*>
fn NodeRef? FollowingSiblings.next_back_node(&self) => self.parent.tree_state.node_by_id(self.next_back()!);

<*
 An iterator that yields preceding siblings of a node.

 This struct is created by the `preceding_sibling_ids_iter` method on `NodeRef` (Rust: `NodeRef::preceding_siblings`,
 `NodeRef::preceding_sibling_ids`). `next_node()` / `next_back_node()` yield the nodes instead of their ids.
 Rust: `accesskit_consumer::PrecedingSiblings`.
*>
struct PrecedingSiblings
{
	usz back_position;
	bool done;
	usz front_position;
	<* Rust: `parent: Option<NodeRef>`. *>
	bool has_parent;
	NodeRef parent;
	FullNodeId node_id;
}

<*
 Rust: `<PrecedingSiblings as Iterator>::next`.
 @return? NO_NODE
*>
fn FullNodeId? PrecedingSiblings.next(&self)
{
	if (self.done) return NO_NODE~;
	self.done = self.front_position == self.back_position;
	if (!self.has_parent) return NO_NODE~;
	NodeId[] children = self.parent.data().children();
	if (self.front_position >= children.len) return NO_NODE~;
	NodeId child = children[self.front_position];
	if (!self.done) self.front_position--;
	return self.node_id.with_same_tree(child);
}

<*
 Rust: `<PrecedingSiblings as DoubleEndedIterator>::next_back`.
 @return? NO_NODE
*>
fn FullNodeId? PrecedingSiblings.next_back(&self)
{
	if (self.done) return NO_NODE~;
	self.done = self.back_position == self.front_position;
	if (!self.has_parent) return NO_NODE~;
	NodeId[] children = self.parent.data().children();
	if (self.back_position >= children.len) return NO_NODE~;
	NodeId child = children[self.back_position];
	self.back_position++;
	return self.node_id.with_same_tree(child);
}

<* The number of siblings left. Rust: `<PrecedingSiblings as ExactSizeIterator>::len`. *>
fn usz PrecedingSiblings.len(&self) => self.done ? 0 : self.front_position + 1 - self.back_position;

<*
 The next (nearer) sibling node (Rust: `NodeRef::preceding_siblings().next()`).
 @return? NO_NODE
*>
fn NodeRef? PrecedingSiblings.next_node(&self) => self.parent.tree_state.node_by_id(self.next()!);

<*
 The last remaining (farthest) sibling node (Rust: `NodeRef::preceding_siblings().next_back()`).
 @return? NO_NODE
*>
fn NodeRef? PrecedingSiblings.next_back_node(&self) => self.parent.tree_state.node_by_id(self.next_back()!);

// ---------------------------------------------------------------------------------------------------------------------
// Filtered iterators

<*
 An iterator that yields following siblings of a node according to the specified filter.

 This struct is created by the `following_filtered_siblings_iter` method on `NodeRef` (Rust:
 `NodeRef::following_filtered_siblings`). Rust: `accesskit_consumer::FollowingFilteredSiblings`; the filter closure is
 `filter` + `user`.
*>
struct FollowingFilteredSiblings
{
	Filter filter;
	void* user;
	bool has_back;
	NodeRef back;
	bool done;
	bool has_front;
	NodeRef front;
}

<*
 An iterator that yields preceding siblings of a node according to the specified filter.

 This struct is created by the `preceding_filtered_siblings_iter` method on `NodeRef` (Rust:
 `NodeRef::preceding_filtered_siblings`). Rust: `accesskit_consumer::PrecedingFilteredSiblings`; the filter closure is
 `filter` + `user`.
*>
struct PrecedingFilteredSiblings
{
	Filter filter;
	void* user;
	bool has_back;
	NodeRef back;
	bool done;
	bool has_front;
	NodeRef front;
}

<*
 An iterator that yields children of a node according to the specified filter.

 This struct is created by the `filtered_children_iter` method on `NodeRef` (Rust: `NodeRef::filtered_children`).
 Rust: `accesskit_consumer::FilteredChildren`; the filter closure is `filter` + `user`.
*>
struct FilteredChildren
{
	Filter filter;
	void* user;
	bool has_back;
	NodeRef back;
	bool done;
	bool has_front;
	NodeRef front;
}

<* Rust: `front.zip(back).map(|(f, b)| f.id() == b.id()).unwrap_or(true)`. *>
macro bool @ends_met(#it) @private
	=> !#it.has_front || !#it.has_back || #it.front.id() == #it.back.id();

<* Step `has` / `node` forward with `next_filtered_sibling` (Rust: `next_filtered_sibling(Option<NodeRef>, filter)`). *>
fn void step_next(bool* has, NodeRef* node, Filter filter, void* user) @private
{
	if (!*has) return;
	NodeRef? next = node.next_filtered_sibling(filter, user);
	if (catch next)
	{
		*has = false;
		return;
	}
	*node = next;
}

<* Step `has` / `node` back with `previous_filtered_sibling`. *>
fn void step_previous(bool* has, NodeRef* node, Filter filter, void* user) @private
{
	if (!*has) return;
	NodeRef? previous = node.previous_filtered_sibling(filter, user);
	if (catch previous)
	{
		*has = false;
		return;
	}
	*node = previous;
}

<*
 Rust: `<FollowingFilteredSiblings as Iterator>::next`.
 @return? NO_NODE
*>
fn NodeRef? FollowingFilteredSiblings.next(&self)
{
	if (self.done) return NO_NODE~;
	self.done = @ends_met(self);
	if (!self.has_front) return NO_NODE~;
	NodeRef current = self.front;
	step_next(&self.has_front, &self.front, self.filter, self.user);
	return current;
}

<*
 Rust: `<FollowingFilteredSiblings as DoubleEndedIterator>::next_back`.
 @return? NO_NODE
*>
fn NodeRef? FollowingFilteredSiblings.next_back(&self)
{
	if (self.done) return NO_NODE~;
	self.done = @ends_met(self);
	if (!self.has_back) return NO_NODE~;
	NodeRef current = self.back;
	step_previous(&self.has_back, &self.back, self.filter, self.user);
	return current;
}

<*
 Rust: `<PrecedingFilteredSiblings as Iterator>::next`.
 @return? NO_NODE
*>
fn NodeRef? PrecedingFilteredSiblings.next(&self)
{
	if (self.done) return NO_NODE~;
	self.done = @ends_met(self);
	if (!self.has_front) return NO_NODE~;
	NodeRef current = self.front;
	step_previous(&self.has_front, &self.front, self.filter, self.user);
	return current;
}

<*
 Rust: `<PrecedingFilteredSiblings as DoubleEndedIterator>::next_back`.
 @return? NO_NODE
*>
fn NodeRef? PrecedingFilteredSiblings.next_back(&self)
{
	if (self.done) return NO_NODE~;
	self.done = @ends_met(self);
	if (!self.has_back) return NO_NODE~;
	NodeRef current = self.back;
	step_next(&self.has_back, &self.back, self.filter, self.user);
	return current;
}

<*
 Rust: `<FilteredChildren as Iterator>::next`.
 @return? NO_NODE
*>
fn NodeRef? FilteredChildren.next(&self)
{
	if (self.done) return NO_NODE~;
	self.done = @ends_met(self);
	if (!self.has_front) return NO_NODE~;
	NodeRef current = self.front;
	step_next(&self.has_front, &self.front, self.filter, self.user);
	return current;
}

<*
 Rust: `<FilteredChildren as DoubleEndedIterator>::next_back`.
 @return? NO_NODE
*>
fn NodeRef? FilteredChildren.next_back(&self)
{
	if (self.done) return NO_NODE~;
	self.done = @ends_met(self);
	if (!self.has_back) return NO_NODE~;
	NodeRef current = self.back;
	step_previous(&self.has_back, &self.back, self.filter, self.user);
	return current;
}

// ---------------------------------------------------------------------------------------------------------------------
// NodeRef: iterator constructors (Rust: node.rs)

<* The child ids (Rust: `NodeRef::child_ids`, an iterator; `child_ids()` collects it). *>
fn ChildIds NodeRef.child_ids_iter(&self) => child_ids::new(self);

<* The following sibling ids, nearest first (Rust: `NodeRef::following_sibling_ids`). *>
fn FollowingSiblings NodeRef.following_sibling_ids_iter(&self) => following_siblings::new(self);

<* The preceding sibling ids, nearest first (Rust: `NodeRef::preceding_sibling_ids`). *>
fn PrecedingSiblings NodeRef.preceding_sibling_ids_iter(&self) => preceding_siblings::new(self);

<* Rust: `NodeRef::filtered_children` (the iterator; `filtered_children()` collects it). *>
fn FilteredChildren NodeRef.filtered_children_iter(&self, Filter filter, void* user = null)
	=> filtered_children::new(self, filter, user);

<* Rust: `NodeRef::following_filtered_siblings` (the iterator; `following_filtered_siblings()` collects it). *>
fn FollowingFilteredSiblings NodeRef.following_filtered_siblings_iter(&self, Filter filter, void* user = null)
	=> following_filtered_siblings::new(self, filter, user);

<* Rust: `NodeRef::preceding_filtered_siblings` (the iterator; `preceding_filtered_siblings()` collects it). *>
fn PrecedingFilteredSiblings NodeRef.preceding_filtered_siblings_iter(&self, Filter filter, void* user = null)
	=> preceding_filtered_siblings::new(self, filter, user);

module accesskit_consumer::child_ids;
import accesskit_consumer;

<* The child ids of `node`: the subtree root for a graft node, otherwise its children (Rust: `NodeRef::child_ids`). *>
fn ChildIds new(NodeRef* node)
{
	if (node.is_graft())
	{
		FullNodeId? child = node.graft_child_id();
		return { .is_graft = true, .has_graft_child = @ok(child), .graft_child = child ?? (FullNodeId)0 };
	}
	return { .parent_id = node.id(), .children = node.data().children() };
}

module accesskit_consumer::following_siblings;
import accesskit_consumer;

<* Rust: `FollowingSiblings::new`. *>
fn FollowingSiblings new(NodeRef* node)
{
	FollowingSiblings it = { .done = true, .node_id = node.id() };
	usz index;
	NodeRef? parent = node.parent_and_index(&index);
	if (catch parent) return it;
	it.has_parent = true;
	it.parent = parent;
	// Graft nodes have only one child (the subtree root)
	if (parent.is_graft()) return it;
	it.back_position = parent.data().children().len - 1;
	it.front_position = index + 1;
	it.done = it.front_position > it.back_position;
	return it;
}

module accesskit_consumer::preceding_siblings;
import accesskit_consumer;

<* Rust: `PrecedingSiblings::new`. *>
fn PrecedingSiblings new(NodeRef* node)
{
	PrecedingSiblings it = { .done = true, .node_id = node.id() };
	usz index;
	NodeRef? parent = node.parent_and_index(&index);
	if (catch parent) return it;
	it.has_parent = true;
	it.parent = parent;
	// Graft nodes have only one child (the subtree root)
	if (parent.is_graft()) return it;
	it.front_position = index ? index - 1 : 0;
	it.done = index == 0;
	return it;
}

module accesskit_consumer::following_filtered_siblings;
import accesskit_consumer;

<* Rust: `FollowingFilteredSiblings::new`. *>
fn FollowingFilteredSiblings new(NodeRef* node, Filter filter, void* user = null)
{
	FollowingFilteredSiblings it = { .filter = filter, .user = user };
	NodeRef? front = node.next_filtered_sibling(filter, user);
	NodeRef? back = node.filtered_parent(filter, user).last_filtered_child(filter, user);
	it.has_front = @ok(front);
	it.front = front ?? {};
	it.has_back = @ok(back);
	it.back = back ?? {};
	it.done = !it.has_back || !it.has_front;
	return it;
}

module accesskit_consumer::preceding_filtered_siblings;
import accesskit_consumer;

<* Rust: `PrecedingFilteredSiblings::new`. *>
fn PrecedingFilteredSiblings new(NodeRef* node, Filter filter, void* user = null)
{
	PrecedingFilteredSiblings it = { .filter = filter, .user = user };
	NodeRef? front = node.previous_filtered_sibling(filter, user);
	NodeRef? back = node.filtered_parent(filter, user).first_filtered_child(filter, user);
	it.has_front = @ok(front);
	it.front = front ?? {};
	it.has_back = @ok(back);
	it.back = back ?? {};
	it.done = !it.has_back || !it.has_front;
	return it;
}

module accesskit_consumer::filtered_children;
import accesskit_consumer;

<* Rust: `FilteredChildren::new`. *>
fn FilteredChildren new(NodeRef* node, Filter filter, void* user = null)
{
	FilteredChildren it = { .filter = filter, .user = user };
	NodeRef? front = node.first_filtered_child(filter, user);
	NodeRef? back = node.last_filtered_child(filter, user);
	it.has_front = @ok(front);
	it.front = front ?? {};
	it.has_back = @ok(back);
	it.back = back ?? {};
	it.done = !it.has_back || !it.has_front;
	return it;
}
