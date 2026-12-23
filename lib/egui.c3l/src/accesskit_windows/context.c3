<*
 The state shared by an adapter and the UIA providers it hands out. Rust: context.rs.

 C3: Rust shares the `Context` through an `Arc` (held by the adapter) and `Weak`s (held by every `PlatformNode`, so a
 node outlives its adapter but then answers UIA_E_ELEMENTNOTAVAILABLE). Here the context has an explicit atomic retain
 count (the adapter holds one, every `PlatformNode` one, so the memory stays valid while UIA still holds nodes) and an
 `alive` flag that the adapter clears when it is freed (Rust: the `Weak` no longer upgrades). Rust's `RwLock<Tree>` and
 `Mutex<HashMap>` are one recursive mutex: UIA calls the providers from its own threads, and a provider call may come
 back on the window's thread while it is inside the lock.
*>
module accesskit_windows @feat(WIN32);
import accesskit, accesskit_consumer, accesskit_windows::ffi, std::thread, std::atomic, std::collections::map;

alias Tree @local = accesskit_consumer::Tree;
alias NodeRef @local = accesskit_consumer::NodeRef;
alias FullNodeId @local = accesskit_consumer::FullNodeId;
alias ActionRequest @local = accesskit::ActionRequest;

<* Rust: `context::Context`. Made by `context::new`, shared by retain count (`retain` / `release`). *>
struct Context
{
	<* The window (Rust: `WindowHandle`). *>
	Hwnd hwnd;
	<* The accessibility tree (guarded by `lock`). *>
	Tree tree;
	<* Receives the actions requested by assistive technologies (called with `action_lock`, never with `lock`). *>
	accesskit::ActionHandler action_handler;
	<* Serializes `action_handler` calls (Rust: `ActionHandlerWrapper`'s mutex). *>
	Mutex action_lock;
	<* Guards `tree`, `platform_nodes`, `is_placeholder` and `alive`. *>
	RecursiveMutex lock;
	<* The tree is the placeholder made while the app builds its first real tree. *>
	bool is_placeholder;
	<* The adapter still exists (Rust: the providers' `Weak<Context>` can be upgraded). *>
	bool alive;
	<* One provider per node, so UIA sees the same element every time (each holds one reference). *>
	HashMap{uint128, PlatformNode*} platform_nodes;
	<* References: the adapter's, plus one per `PlatformNode` alive. *>
	Atomic{uint} ref_count;
	<* Allocates the context, its tree and its providers. *>
	Allocator allocator;
}

<* Take a reference. *>
fn void Context.retain(&self) => self.ref_count.add(1);

<* Drop a reference; the last one frees the context. *>
fn void Context.release(&self)
{
	if (self.ref_count.sub(1) != 1) return;
	Allocator a = self.allocator;
	self.lock.destroy();
	self.action_lock.destroy();
	alloc::free(a, self);
}

<* Lock the tree (recursive). *>
fn void Context.lock_tree(&self) => self.lock.lock();
<* Unlock the tree. *>
fn void Context.unlock_tree(&self) => self.lock.unlock();

<* The tree state (call with the lock held). *>
fn accesskit_consumer::TreeState* Context.state(&self) => self.tree.get_state();

<* The screen position of the client area. Rust: `Context::client_top_left`. *>
fn accesskit::Point Context.client_top_left(&self) => client_top_left(self.hwnd);

<* Hand `request` to the action handler (call without the tree lock). Rust: `Context::do_action`. *>
fn void Context.do_action(&self, ActionRequest* request)
{
	self.action_lock.lock();
	defer self.action_lock.unlock();
	if (self.action_handler) self.action_handler.do_action(request);
}

<*
 The provider of node `id`, made on first use and then cached (the caller gets a new reference). Call with the lock
 held. Rust: `Context::get_or_create_platform_node`.
*>
fn PlatformNode* Context.get_or_create_platform_node(&self, FullNodeId id)
{
	if (try result = self.platform_nodes.get((uint128)id))
	{
		result.add_ref();
		return result;
	}
	PlatformNode* result = platform_node::new(self, id);
	result.add_ref(); // one for the cache, one for the caller
	self.platform_nodes.set((uint128)id, result);
	return result;
}

<* Forget the provider of node `id` (it lives on while UIA holds it). Rust: `Context::remove_platform_node`. *>
fn void Context.remove_platform_node(&self, FullNodeId id)
{
	if (try node = self.platform_nodes.get((uint128)id))
	{
		self.platform_nodes.remove((uint128)id);
		node.release();
	}
}

<*
 The adapter is going away: providers still held by UIA answer UIA_E_ELEMENTNOTAVAILABLE from now on, the cache and
 the tree are released. The adapter's reference is dropped by the caller with `release`.
*>
fn void Context.shutdown(&self)
{
	self.lock.lock();
	self.alive = false;
	@pool()
	{
		PlatformNode*[] nodes = self.platform_nodes.tvalues();
		self.platform_nodes.clear();
		foreach (node : nodes)
		{
			// Make UIA drop the references its proxies still hold (C3 addition: Rust leaves them to UIA).
			ffi::uia_disconnect_provider(node.as_simple());
			node.release();
		}
	};
	self.platform_nodes.free();
	self.tree.free();
	self.lock.unlock();
}

<* Constructors of `Context`. *>
module accesskit_windows::context @feat(WIN32);
import accesskit, accesskit_consumer, accesskit_windows;

<*
 A context for `hwnd` owning `tree` (taken over), with one reference (the caller's). Rust: `Context::new`.
*>
fn Context* new(Hwnd hwnd, accesskit_consumer::Tree tree, accesskit::ActionHandler action_handler, bool is_placeholder, Allocator allocator = mem)
{
	Context* c = alloc::new(allocator, Context, {
		.hwnd = hwnd,
		.tree = tree,
		.action_handler = action_handler,
		.is_placeholder = is_placeholder,
		.alive = true,
		.allocator = allocator,
	});
	c.ref_count.store(1);
	c.lock.init();
	c.action_lock.init()!!;
	c.platform_nodes.init(allocator);
	return c;
}
