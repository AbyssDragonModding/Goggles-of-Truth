<*
 accesskit_macos: context.rs, the state shared by an adapter and its platform nodes.

 C3: Rust shares the `Context` through `Rc` (held by the adapter and by `QueuedEvents`) and `Weak` (held by every
 `PlatformNode`, which AppKit may keep after the adapter is gone). Here the context counts both itself: `retain` /
 `release` are the strong references; when the last one goes, the context is dropped (its platform nodes are told
 they are destroyed and released, the tree is freed) and nodes that still point at it resolve to nothing, as a
 `Weak` that no longer upgrades. `weak_retain` / `weak_release` keep the memory itself until the last node is
 deallocated. Rust's `RefCell`s are not needed: everything runs on the main thread.
*>
module accesskit_macos @feat(MACOS);
import accesskit, accesskit_consumer, egui_cocoa::objc, std::collections::map;

alias Tree @local = accesskit_consumer::Tree;
alias FullNodeId @local = accesskit_consumer::FullNodeId;
alias ActionHandler @local = accesskit::ActionHandler;
alias ActionRequest @local = accesskit::ActionRequest;

<* Rust: `context::Context`. Made by `context::new` with one strong reference. *>
struct Context
{
	<* The view (Rust: `WeakId<NSView>`). *>
	WeakId view;
	<* The accessibility tree. *>
	Tree tree;
	<* Where action requests go (Rust: `Rc<dyn ActionHandlerNoMut>`); borrowed, owned by the adapter's creator. *>
	ActionHandler action_handler;
	<* The platform node of each node asked for so far, each retained once (Rust: `platform_nodes`). *>
	HashMap{uint128, ObjcId} platform_nodes;
	Allocator allocator;
	<* Strong references (Rust: `Rc::strong_count`); 0: dropped. *>
	usz strong;
	<* Weak references, held by platform nodes (Rust: `Rc::weak_count`). *>
	usz weak;
}

<* Add a strong reference. *>
fn void Context.retain(&self) => self.strong++;

<* Drop a strong reference; the last one drops the context (Rust: `Drop for Context`). *>
fn void Context.release(&self)
{
	assert(self.strong > 0);
	if (--self.strong > 0) return;
	// Releasing the platform nodes may deallocate them, which drops their weak references: keep the memory until
	// the drop is over.
	self.weak++;
	self.drop();
	if (--self.weak == 0) alloc::free(self.allocator, self);
}

<* Add a weak reference (a platform node). *>
fn void Context.weak_retain(&self) => self.weak++;

<* Drop a weak reference; frees the memory once nothing refers to the context. *>
fn void Context.weak_release(&self)
{
	assert(self.weak > 0);
	if (--self.weak > 0 || self.strong > 0) return;
	alloc::free(self.allocator, self);
}

<* Is the context still alive (Rust: `Weak::upgrade` succeeds)? *>
fn bool Context.is_alive(&self) => self.strong > 0;

fn void Context.drop(&self)
{
	void* pool = objc::pool_push();
	self.platform_nodes.@each(; uint128 id, ObjcId platform_node)
	{
		post_notification(platform_node, Notification.UI_ELEMENT_DESTROYED.ns_string());
		objc::release(platform_node);
	};
	objc::pool_pop(pool);
	self.platform_nodes.free();
	self.tree.free();
	self.view.free();
}

<* The platform node of `id`, created on first use; owned by the context (Rust: `get_or_create_platform_node`). *>
fn ObjcId Context.get_or_create_platform_node(&self, FullNodeId id)
{
	if (try result = self.platform_nodes.get((uint128)id)) return result;
	ObjcId result = platform_node::new(self, id);
	if (result) self.platform_nodes.set((uint128)id, result);
	return result;
}

<* Forget the platform node of `id`; the caller gets the context's reference (null if there was none). *>
fn ObjcId Context.remove_platform_node(&self, FullNodeId id)
{
	ObjcId? result = self.platform_nodes.get((uint128)id);
	if (catch result) return null;
	self.platform_nodes.remove((uint128)id);
	return result;
}

<* Send a request to the action handler (Rust: `Context::do_action`). *>
fn void Context.do_action(&self, ActionRequest* request)
{
	if (self.action_handler) self.action_handler.do_action(request);
}

module accesskit_macos::context @feat(MACOS);
import accesskit_macos, accesskit, accesskit_consumer;

<*
 A context with one strong reference, taking ownership of `view` and `tree` (Rust: `Context::new`).
 The context and its node map are allocated with `allocator`.
*>
fn Context* new(WeakId view, accesskit_consumer::Tree tree, accesskit::ActionHandler action_handler, Allocator allocator = mem)
{
	Context* context = alloc::new(allocator, Context);
	*context = { .view = view, .tree = tree, .action_handler = action_handler, .allocator = allocator, .strong = 1 };
	context.platform_nodes.init(allocator);
	return context;
}
