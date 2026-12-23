<*
 accesskit_unix: the AT-SPI adapter for Unix desktops. Rust: `accesskit_unix` (adapter.rs, context.rs).

 Threading (as in Rust, where a zbus executor thread owns the connections): the first `Adapter` starts a worker
 thread that owns the D-Bus connections. It watches `org.a11y.Status.IsEnabled` on the session bus, connects to the
 accessibility bus when assistive technologies are enabled, embeds the application in the registry and then answers
 every AT-SPI request and sends the events. It blocks in poll(2) on the bus sockets and a wake-up pipe, so the UI
 thread never waits for D-Bus.

 One process-wide recursive lock (Rust: the `RwLock`s of `AppContext` / `Context` and the adapter state `Mutex`)
 protects the application context, the adapters, their trees and the outgoing message queue. The UI thread takes it
 in `update_if_active` & co. (only to update the tree and queue the events, Rust's `Message`s), the worker while it
 answers requests. The activation, action and deactivation handlers are called on the worker thread with the lock
 held, as in Rust: they must not wait for the UI thread (queue the request and wake the UI instead, as
 egui_x11's adapter does).

 The worker stops when the last adapter is freed (Rust keeps its thread forever).
*>
module accesskit_unix @feat(LINUX);
import accesskit, accesskit_consumer, accesskit_atspi_common, accesskit_unix::dbus;
import std::thread, std::collections::list, std::io, std::os::env, std::core::mem::allocators, libc;

alias AtspiAdapter @private = accesskit_atspi_common::Adapter;

// libc bits for the wake-up pipe and poll (same as egui_x11::xlib).
struct PollFd @private
{
	CInt fd;
	CShort events;
	CShort revents;
}
const CShort POLLIN @private = 0x0001;
const CInt O_NONBLOCK @private = 0x800;
const CInt O_CLOEXEC @private = 0x80000;
extern fn CInt sys_poll(PollFd* fds, CULong nfds, CInt timeout_ms) @cname("poll") @private;
extern fn CInt sys_pipe2(CInt[2]* fds, CInt flags) @cname("pipe2") @private;
extern fn CInt sys_close(CInt fd) @cname("close") @private;
extern fn sz sys_read(CInt fd, void* buf, usz count) @cname("read") @private;
extern fn sz sys_write(CInt fd, void* buf, usz count) @cname("write") @private;
extern fn sz sys_readlink(ZString path, char* buf, usz size) @cname("readlink") @private;

// ---------------------------------------------------------------------------------------------------------------------
// Adapter state (Rust: `AdapterState`)

enum AdapterStateKind : char
{
	INACTIVE,
	PENDING,
	ACTIVE,
}

<* One registered window. Rust: `AdapterEntry` + `Arc<Mutex<AdapterState>>`. *>
struct AdapterEntry @private
{
	usz id;
	ActivationHandler activation_handler;
	ActionHandler action_handler;
	DeactivationHandler deactivation_handler;
	AdapterStateKind state;
	bool is_window_focused;
	WindowBounds root_window_bounds;
	<* ACTIVE: the AT-SPI adapter. *>
	AtspiAdapter impl;
	Allocator allocator;
}

<* Rust: `activate_adapter` (the initial tree, if given, is freed here). *>
fn void AdapterEntry.activate(&self)
{
	if (self.state != INACTIVE) return;
	TreeUpdate? initial = self.activation_handler.request_initial_tree();
	if (try initial)
	{
		self.make_active(&initial);
		initial.free();
	}
	else
	{
		self.state = PENDING;
	}
}

fn void AdapterEntry.make_active(&self, TreeUpdate* initial)
{
	self.impl = accesskit_atspi_common::adapter::with_id(self.id, &g_ctx.app, &g_callback, initial, self.is_window_focused,
	                                                     self.root_window_bounds, self.action_handler, shared_allocator());
	self.state = ACTIVE;
}

<* Rust: `deactivate_adapter`. *>
fn void AdapterEntry.deactivate(&self)
{
	switch (self.state)
	{
		case INACTIVE:
			return;
		case PENDING:
			self.state = INACTIVE;
		case ACTIVE:
			self.is_window_focused = self.impl.is_window_focused();
			self.root_window_bounds = self.impl.root_window_bounds();
			self.impl.free();
			self.state = INACTIVE;
	}
	if (self.deactivation_handler) self.deactivation_handler.deactivate_accessibility();
}

// ---------------------------------------------------------------------------------------------------------------------
// Messages (Rust: `Message`)

enum MessageKind : char @private
{
	EVENT,
	CACHE_ADD,
	CACHE_REMOVE,
}

<*
 The allocator of what crosses threads (the queued strings): malloc, which every thread can use (`mem` is per
 thread and may be a tracking allocator in tests).
*>
macro Allocator shared_allocator() @private => &allocators::LIBC_ALLOCATOR;

<* A queued event; its strings are owned (allocated with `shared_allocator()`). *>
struct QueuedMessage @private
{
	MessageKind kind;
	usz adapter_id;
	Event event;
	FullNodeId node;
}

fn void QueuedMessage.free(&self)
{
	if (self.event.object.text.len) self.event.object.text.free(shared_allocator());
	if (self.event.object.property.text.len) self.event.object.property.text.free(shared_allocator());
	if (self.event.window_name.len) self.event.window_name.free(shared_allocator());
}

<* Rust: `adapter::Callback`: queues what the worker must send. *>
struct UnixCallback (AdapterCallback) @private
{
	int unused;
}

UnixCallback g_callback @private;

fn void UnixCallback.register_interfaces(&self, AtspiAdapter* adapter, FullNodeId id, InterfaceSet interfaces) @dynamic
{
	// Every path is served by the fallback handler, which checks the interfaces when it is called.
}

fn void UnixCallback.unregister_interfaces(&self, AtspiAdapter* adapter, FullNodeId id, InterfaceSet interfaces) @dynamic
{
}

fn void UnixCallback.emit_event(&self, AtspiAdapter* adapter, Event* event) @dynamic
{
	QueuedMessage m = { .kind = EVENT, .adapter_id = adapter.id(), .event = *event };
	if (event.kind == CACHE)
	{
		m.kind = event.cache.kind == ADDED ? MessageKind.CACHE_ADD : MessageKind.CACHE_REMOVE;
		m.node = event.cache.node;
	}
	m.event.object.text = event.object.text.len ? event.object.text.copy(shared_allocator()) : "";
	m.event.object.property.text = event.object.property.text.len ? event.object.property.text.copy(shared_allocator()) : "";
	m.event.window_name = event.window_name.len ? event.window_name.copy(shared_allocator()) : "";
	g_ctx.queue.push(m);
	g_ctx.wake();
}

// ---------------------------------------------------------------------------------------------------------------------
// The process-wide context (Rust: `APP_CONTEXT`, `MESSAGES` and the event loop's state)

enum BusPhase : char @private
{
	<* Not connected to the accessibility bus (assistive technologies disabled or unknown). *>
	IDLE,
	<* Asked the session bus for the accessibility bus address. *>
	GETTING_ADDRESS,
	<* Connected; waiting for the registry to answer Embed. *>
	EMBEDDING,
	<* Embedded: adapters are active. *>
	ACTIVE,
}

struct UnixContext @private
{
	RecursiveMutex lock;
	bool initialized;
	bool data_ready;
	AppContext app;
	List{AdapterEntry*} entries;
	List{QueuedMessage} queue;
	// Worker
	Thread worker;
	bool worker_running;
	bool stop_requested;
	CInt[2] wake_pipe;
	// Owned by the worker (read and written with the lock held).
	void* session;
	BusPhase phase;
	bool has_bus;
	Bus bus;
	void* pending_status;
	void* pending_address;
	void* pending_embed;
}

UnixContext g_ctx @private;
OnceFlag g_once @private;

fn void init_context() @private
{
	g_ctx.lock.init();
	g_ctx.wake_pipe = { -1, -1 };
	g_ctx.initialized = true;
}

<* Make the application context and the lists (lock held; again after the last adapter freed them). *>
fn void UnixContext.ensure_data(&self)
{
	if (self.data_ready) return;
	@pool()
	{
		self.app = app_context::new(app_name(), shared_allocator());
	};
	self.entries.init(shared_allocator());
	self.queue.init(shared_allocator());
	self.data_ready = true;
}

<* Release what `ensure_data` made and the wake-up pipe (lock held, worker stopped, no adapter left). *>
fn void UnixContext.free_data(&self)
{
	if (!self.data_ready) return;
	drop_queue();
	self.queue.free();
	self.entries.free();
	self.app.free();
	if (self.wake_pipe[0] >= 0) sys_close(self.wake_pipe[0]);
	if (self.wake_pipe[1] >= 0) sys_close(self.wake_pipe[1]);
	self.wake_pipe = { -1, -1 };
	self.data_ready = false;
}

<* The executable's file name (Rust: `app_name`). *>
fn String app_name() @private
{
	char[4096] buf;
	sz len = sys_readlink("/proc/self/exe", &buf, buf.len);
	if (len <= 0) return "";
	String path = (String)buf[:len];
	sz? slash = path.rindex_of_char('/');
	if (try slash) path = path[slash + 1..];
	return path.tcopy();
}

fn void UnixContext.wake(&self)
{
	if (self.wake_pipe[1] < 0) return;
	char b = 1;
	sys_write(self.wake_pipe[1], &b, 1);
}

<* Start the worker if it is not running (lock held). *>
fn void UnixContext.ensure_worker(&self)
{
	if (self.worker_running) return;
	if (@catch(dbus::load())) return;   // no libdbus: no accessibility, as without a session bus
	if (self.wake_pipe[0] < 0)
	{
		if (sys_pipe2(&self.wake_pipe, O_NONBLOCK | O_CLOEXEC) != 0)
		{
			self.wake_pipe = { -1, -1 };
			return;
		}
	}
	self.stop_requested = false;
	if (@catch(self.worker.create(&worker_main, null))) return;
	self.worker_running = true;
}

macro void @locked(; @body) @private
{
	g_ctx.lock.lock();
	defer g_ctx.lock.unlock();
	@body();
}

// ---------------------------------------------------------------------------------------------------------------------
// The worker (Rust: `run_event_loop`)

<* The session bus address (Rust: zbus `Builder::session`). @return? NOT_FOUND *>
fn String? session_bus_address() @private
{
	String? address = env::tget_var("DBUS_SESSION_BUS_ADDRESS");
	if (try address && address.len) return address;
	String runtime_dir = env::tget_var("XDG_RUNTIME_DIR") ?? NOT_FOUND~!;
	if (!runtime_dir.len) return NOT_FOUND~;
	return string::tformat("unix:path=%s/bus", runtime_dir);
}

const String STATUS_MATCH @private
	= "type='signal',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged',path='/org/a11y/bus',arg0='org.a11y.Status'";

<* Watches `org.a11y.Status` (Rust: `StatusProxy::receive_is_enabled_changed`). *>
fn CInt session_filter(void* conn, void* msg, void* user) @private
{
	if (dbus::message_get_type(msg) != dbus::MESSAGE_TYPE_SIGNAL) return dbus::HANDLER_RESULT_NOT_YET_HANDLED;
	if (dbus::view(dbus::message_get_member(msg)) != "PropertiesChanged") return dbus::HANDLER_RESULT_NOT_YET_HANDLED;
	if (dbus::view(dbus::message_get_path(msg)) != "/org/a11y/bus") return dbus::HANDLER_RESULT_NOT_YET_HANDLED;
	DBusMessageIter it;
	if (!dbus::message_iter_init(msg, &it)) return dbus::HANDLER_RESULT_NOT_YET_HANDLED;
	String? iface = dbus::read_string(&it);
	if (catch iface) return dbus::HANDLER_RESULT_NOT_YET_HANDLED;
	if (iface != "org.a11y.Status") return dbus::HANDLER_RESULT_NOT_YET_HANDLED;
	DBusMessageIter changed;
	if (@catch(dbus::recurse(&it, dbus::TYPE_ARRAY, &changed))) return dbus::HANDLER_RESULT_NOT_YET_HANDLED;
	while (dbus::arg_type(&changed) == dbus::TYPE_DICT_ENTRY)
	{
		DBusMessageIter entry;
		(void)dbus::recurse(&changed, dbus::TYPE_DICT_ENTRY, &entry);
		String? name = dbus::read_string(&entry);
		if (try name && name == "IsEnabled")
		{
			DBusMessageIter v;
			if (try dbus::recurse(&entry, dbus::TYPE_VARIANT, &v))
			{
				if (try enabled = dbus::read_bool(&v)) set_enabled(enabled);
			}
		}
	}
	return dbus::HANDLER_RESULT_HANDLED;
}

<* Ask for `org.a11y.Status.IsEnabled` (Rust: the first value of the property stream). *>
fn void request_status() @private
{
	void* msg = dbus::message_new_method_call("org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Get");
	if (!msg) return;
	DBusMessageIter it;
	dbus::message_iter_init_append(msg, &it);
	dbus::append_string(&it, "org.a11y.Status");
	dbus::append_string(&it, "IsEnabled");
	g_ctx.pending_status = dbus::call_async(g_ctx.session, msg);
}

<* Rust: `bus_after_status_change` + `sync_adapters`. *>
fn void set_enabled(bool enabled) @private
{
	if (enabled)
	{
		if (g_ctx.phase != IDLE) return;
		String? address = env::tget_var("AT_SPI_BUS_ADDRESS");
		if (try address && address.len)
		{
			connect_atspi_bus(address);
			return;
		}
		void* msg = dbus::message_new_method_call("org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus", "GetAddress");
		g_ctx.pending_address = dbus::call_async(g_ctx.session, msg);
		if (g_ctx.pending_address) g_ctx.phase = GETTING_ADDRESS;
	}
	else
	{
		disconnect_atspi_bus();
	}
}

<* Rust: `Bus::new`: connect, export the root and embed it. *>
fn void connect_atspi_bus(String address) @private
{
	void*? conn = dbus::open_bus(address);
	if (catch conn)
	{
		g_ctx.phase = IDLE;
		return;
	}
	g_ctx.bus.init(mem, conn, &g_ctx.app);
	g_ctx.has_bus = true;
	g_ctx.pending_embed = g_ctx.bus.embed();
	if (!g_ctx.pending_embed)
	{
		disconnect_atspi_bus();
		return;
	}
	g_ctx.phase = EMBEDDING;
}

fn void disconnect_atspi_bus() @private
{
	dbus::cancel(&g_ctx.pending_address);
	dbus::cancel(&g_ctx.pending_embed);
	bool was_active = g_ctx.phase == ACTIVE;
	g_ctx.phase = IDLE;
	if (was_active)
	{
		foreach (entry : g_ctx.entries) entry.deactivate();
	}
	drop_queue();
	if (g_ctx.has_bus)
	{
		g_ctx.bus.free();
		g_ctx.has_bus = false;
	}
}

fn void drop_queue() @private
{
	foreach (&m : g_ctx.queue) m.free();
	g_ctx.queue.clear();
}

<* Move the bus state machine on with the replies that arrived. *>
fn void progress() @private
{
	if (void* reply = dbus::take_reply(&g_ctx.pending_status))
	{
		bool enabled = false;
		if (dbus::message_get_type(reply) == dbus::MESSAGE_TYPE_METHOD_RETURN)
		{
			DBusMessageIter it;
			DBusMessageIter v;
			if (dbus::message_iter_init(reply, &it) && @ok(dbus::recurse(&it, dbus::TYPE_VARIANT, &v)))
			{
				enabled = dbus::read_bool(&v) ?? false;
			}
		}
		dbus::message_unref(reply);
		set_enabled(enabled);
	}
	if (void* reply = dbus::take_reply(&g_ctx.pending_address))
	{
		String? address = dbus::BAD_ARGUMENT~;
		if (dbus::message_get_type(reply) == dbus::MESSAGE_TYPE_METHOD_RETURN)
		{
			DBusMessageIter it;
			if (dbus::message_iter_init(reply, &it)) address = dbus::read_string(&it);
		}
		if (try address)
		{
			connect_atspi_bus(address.tcopy());
		}
		else
		{
			g_ctx.phase = IDLE;
		}
		dbus::message_unref(reply);
	}
	if (void* reply = dbus::take_reply(&g_ctx.pending_embed))
	{
		bool ok = @ok(g_ctx.bus.set_desktop(reply));
		dbus::message_unref(reply);
		if (!ok)
		{
			disconnect_atspi_bus();
			return;
		}
		g_ctx.phase = ACTIVE;
		foreach (entry : g_ctx.entries) entry.activate();
	}
}

<* Rust: `process_adapter_message` for the queued events. *>
fn void send_queue() @private
{
	if (g_ctx.phase != ACTIVE || !g_ctx.has_bus)
	{
		drop_queue();
		return;
	}
	// Sending can add nothing to the queue (no tree access), but iterate by index to be safe.
	for (sz i = 0; i < g_ctx.queue.len(); i++)
	{
		QueuedMessage* m = &g_ctx.queue[i];
		switch (m.kind)
		{
			case CACHE_ADD:
				g_ctx.bus.emit_cache_add({ &g_ctx.app, m.adapter_id, m.node });
			case CACHE_REMOVE:
				g_ctx.bus.emit_cache_remove(m.adapter_id, m.node);
			case EVENT:
				switch (m.event.kind)
				{
					case OBJECT: g_ctx.bus.emit_object_event(m.adapter_id, m.event.target, &m.event.object);
					case WINDOW: g_ctx.bus.emit_window_event(m.adapter_id, m.event.target, m.event.window_name, m.event.window);
					case DOCUMENT: g_ctx.bus.emit_document_event(m.adapter_id, m.event.target, m.event.document);
					case CACHE: break;
				}
		}
	}
	drop_queue();
	dbus::connection_flush(g_ctx.bus.conn);
}

<* The worker thread: a temp allocator for its pools, then the loop. *>
fn int worker_main(void* arg) @private
{
	int result;
	@pool_init(mem, 64 * 1024)
	{
		result = worker_loop();
	};
	return result;
}

fn int worker_loop() @private
{
	@locked()
	{
		@pool()
		{
			String? address = session_bus_address();
			if (try address)
			{
				if (try conn = dbus::open_bus(address))
				{
					g_ctx.session = conn;
					dbus::connection_add_filter(conn, &session_filter, null, null);
					dbus::bus_add_match(conn, STATUS_MATCH.zstr_tcopy(), null);
					request_status();
				}
			}
		};
	};
	while (true)
	{
		PollFd[3] fds;
		CULong n = 0;
		fds[n++] = { g_ctx.wake_pipe[0], POLLIN, 0 };
		@locked()
		{
			if (g_ctx.session) fds[n++] = { dbus::unix_fd(g_ctx.session), POLLIN, 0 };
			if (g_ctx.has_bus) fds[n++] = { dbus::unix_fd(g_ctx.bus.conn), POLLIN, 0 };
		};
		sys_poll(&fds, n, 250);
		char[64] buf;
		while (sys_read(g_ctx.wake_pipe[0], &buf, buf.len) > 0) {}
		bool stop;
		@locked()
		{
			@pool()
			{
				if (g_ctx.session && !dbus::pump(g_ctx.session))
				{
					disconnect_atspi_bus();
					dbus::cancel(&g_ctx.pending_status);
					dbus::close_connection(g_ctx.session);
					g_ctx.session = null;
				}
				if (g_ctx.has_bus && !dbus::pump(g_ctx.bus.conn)) disconnect_atspi_bus();
				progress();
				send_queue();
				if (g_ctx.session) dbus::connection_flush(g_ctx.session);
			};
			stop = g_ctx.stop_requested;
			if (stop)
			{
				disconnect_atspi_bus();
				dbus::cancel(&g_ctx.pending_status);
				if (g_ctx.session) dbus::close_connection(g_ctx.session);
				g_ctx.session = null;
			}
		};
		if (stop) break;
	}
	return 0;
}

// ---------------------------------------------------------------------------------------------------------------------
// Adapter (Rust: `accesskit_unix::Adapter`)

<*
 The accessibility of one window. Rust: `accesskit_unix::Adapter`. Make it with `adapter::new` and free it with
 `free`. The handlers are borrowed and must outlive the adapter; they are called on the worker thread (see the
 module documentation).
*>
struct Adapter
{
	usz id;
	AdapterEntry* entry;
}

<* Rust: `Adapter::set_root_window_bounds`. *>
fn void Adapter.set_root_window_bounds(&self, accesskit::Rect outer, accesskit::Rect inner)
{
	if (!self.entry) return;
	WindowBounds bounds = accesskit_atspi_common::window_bounds::new(outer, inner);
	@locked()
	{
		if (self.entry.state == ACTIVE)
		{
			self.entry.impl.set_root_window_bounds(bounds);
		}
		else
		{
			self.entry.root_window_bounds = bounds;
		}
	};
}

<*
 If AT-SPI clients are listening, apply `update` (borrowed; a full tree when the adapter was waiting for its first
 tree). Rust: `Adapter::update_if_active` (with the update already made).
*>
fn void Adapter.update_if_active(&self, TreeUpdate* update)
{
	if (!self.entry) return;
	@locked()
	{
		switch (self.entry.state)
		{
			case INACTIVE: break;
			case PENDING: self.entry.make_active(update);
			case ACTIVE: self.entry.impl.update(update);
		}
	};
}

<* `update_if_active` with a factory called only when the adapter is active (it returns an update the adapter frees). *>
fn void Adapter.update_if_active_with(&self, UpdateFactory factory, void* user = null)
{
	if (!self.entry) return;
	@locked()
	{
		if (self.entry.state == INACTIVE) return;
		TreeUpdate update = factory(user);
		self.update_if_active(&update);
		update.free();
	};
}

<* Rust: the `update_factory` closure of `update_if_active`. *>
alias UpdateFactory = fn TreeUpdate(void* user);

<* Rust: `Adapter::update_window_focus_state`. *>
fn void Adapter.update_window_focus_state(&self, bool is_focused)
{
	if (!self.entry) return;
	@locked()
	{
		if (self.entry.state == ACTIVE)
		{
			self.entry.impl.update_window_focus_state(is_focused);
		}
		else
		{
			self.entry.is_window_focused = is_focused;
		}
	};
}

<* Whether the adapter has a tree that AT-SPI clients can see. *>
fn bool Adapter.is_active(&self)
{
	if (!self.entry) return false;
	bool active;
	@locked()
	{
		active = self.entry.state == ACTIVE;
	};
	return active;
}

<* Rust: `Drop for Adapter`. Stops the worker when it was the last adapter. *>
fn void Adapter.free(&self)
{
	if (!self.entry) return;
	bool join = false;
	@locked()
	{
		foreach (i, entry : g_ctx.entries)
		{
			if (entry != self.entry) continue;
			g_ctx.entries.remove_at(i);
			break;
		}
		if (self.entry.state == ACTIVE) self.entry.impl.free();
		alloc::free(self.entry.allocator, self.entry);
		if (g_ctx.entries.len() == 0 && g_ctx.worker_running)
		{
			g_ctx.stop_requested = true;
			g_ctx.worker_running = false;
			join = true;
			g_ctx.wake();
		}
	};
	self.entry = null;
	if (join) (void)g_ctx.worker.join();
	@locked()
	{
		if (g_ctx.entries.len() == 0 && !g_ctx.worker_running) g_ctx.free_data();
	};
}

<* Whether the worker is connected to the accessibility bus and embedded (for tests and diagnostics). *>
fn bool is_bus_active()
{
	if (!g_ctx.initialized) return false;
	bool active;
	@locked()
	{
		active = g_ctx.phase == ACTIVE;
	};
	return active;
}

<* The application's unique name on the accessibility bus (a temporary copy; empty when not connected). *>
fn String bus_unique_name()
{
	if (!g_ctx.initialized) return "";
	String name;
	@locked()
	{
		name = g_ctx.has_bus ? g_ctx.bus.unique_name.tcopy() : "";
	};
	return name;
}

<* Rust: `Adapter::new` (see `accesskit_unix::adapter::new`). *>
fn Adapter create_adapter(Allocator allocator, ActivationHandler activation_handler,
	ActionHandler action_handler, DeactivationHandler deactivation_handler)
{
	g_once.call(&init_context);
	AdapterEntry* entry = alloc::new(allocator, AdapterEntry);
	*entry = {
		.id = accesskit_atspi_common::next_adapter_id(),
		.activation_handler = activation_handler,
		.action_handler = action_handler,
		.deactivation_handler = deactivation_handler,
		.allocator = allocator,
	};
	@locked()
	{
		g_ctx.ensure_data();
		g_ctx.entries.push(entry);
		g_ctx.ensure_worker();
		// Rust: `Message::AddAdapter` activates the adapter if the bus is already there.
		if (g_ctx.phase == ACTIVE) entry.activate();
	};
	return { entry.id, entry };
}

<* Constructors of `Adapter`. *>
module accesskit_unix::adapter @feat(LINUX);
import accesskit, accesskit_unix;

<*
 Make the adapter of a window and register it with the application. Rust: `Adapter::new`. The handlers are
 borrowed and must outlive the adapter. `allocator` holds the adapter record; the trees and queued events, which the
 UI and worker threads share, are allocated with malloc (`mem` is per thread). Free with `Adapter.free`.
*>
fn accesskit_unix::Adapter new(ActivationHandler activation_handler, ActionHandler action_handler,
	DeactivationHandler deactivation_handler, Allocator allocator = mem)
	=> accesskit_unix::create_adapter(allocator, activation_handler, action_handler, deactivation_handler);
