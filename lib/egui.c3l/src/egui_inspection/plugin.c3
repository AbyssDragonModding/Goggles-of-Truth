<*
 `InspectionPlugin` — an `egui::Plugin` that lets an external inspector read the
 AccessKit tree, inject input, and capture screenshots of a running app over a simple
 request/response protocol (`protocol.c3`). Rust: `egui_inspection/src/plugin.rs`.

 Model

 The plugin owns a list of in-flight requests. A connection thread (or a host with its own
 transport) submits a `Request` with `InspectionPlugin.submit`, passing a function that is called once with the
 single `Response`, then asks for a frame so an idle app wakes up and runs its ui to service the request — even an
 app whose window is minimized or occluded, which an integration would otherwise let sleep. The reply is produced on
 the UI thread inside the plugin's hooks (so the reply function runs there too — keep it cheap, e.g. forward onto a
 channel), which receive the `egui::Context` to issue repaints and viewport commands — so the plugin never has to
 store a `Context` itself.

 `serve` binds a TCP listener; each accepted connection gets a thread that first writes
 the protocol handshake, then loops reading framed `Request`s, submitting them, and
 writing the framed `Response` back. Multiple clients are just multiple connections.

 Differences from Rust: Rust's egui locks each plugin for the duration of a hook, so a connection thread can take
 that lock (via `Context::with_plugin`) between hooks; the C3 Context is single-threaded. So the plugin keeps the
 submitted requests in a mutex-guarded queue that its hooks drain, and `submit` is safe to call from any thread.
 A connection thread can't touch the Context to wake the app up (Rust sends `ViewportCommand::RequestPaintWhileHidden`
 from there): the integration may register a thread-safe `WakeFn` with `InspectionPlugin.set_waker` (e.g. one that
 posts an empty event to its event loop); without one, requests are serviced at the app's next frame.

 Servicing

 Requests advance through a small per-request state machine across one or two frames:
 `GET_INFO` replies immediately; `GET_TREE` replies with the current frame's tree;
 `RESIZE` / `APPLY_EVENTS` apply their effect and reply `DONE` *after* the frame
 has processed them (so a following `GET_TREE` reflects them); `GET_SCREENSHOT` dispatches a
 viewport screenshot and replies once the screenshot callback has delivered the pixels,
 matched back to the request by an id.

 Note that `serve`'s threads hold on to the plugin's shared state, so it stays alive
 for as long as the listener runs (the lifetime of the process, for a debug attach).
*>
module egui_inspection;
import egui, epaint, emath, std::thread, std::collections::list, std::io, std::time, std::atomic;

<*
 How long `serve`'s connection threads wait for the UI thread before giving up. Generous:
 an app that is busy, or slow to paint, may take a while to service a request.
*>
const long REQUEST_TIMEOUT_MS = 20_000;

<* The egui version reported in `ResponseKind.INFO` (Rust: `env!("CARGO_PKG_VERSION")`, the workspace version). *>
const String EGUI_VERSION = "0.38.1";

<*
 Called once, on the UI thread, with a request's reply, which it takes over (free it with `Response.free`).
 Rust: `FnOnce(Response) + Send + Sync`.
*>
alias ReplyFn = fn void(Response* response, void* user);

<* Wakes the UI loop of an idle app from any thread (see `InspectionPlugin.set_waker`). *>
alias WakeFn = fn void(void* user);

<* Which `Phase` a request is in. *>
enum PhaseKind : char @private
{
	NEW, // just submitted by a connection thread; not yet picked up by `input_hook`
	AWAIT_OUTPUT, // effect applied (or nothing to apply); reply at the end of this frame
	AWAIT_SCREENSHOT, // a screenshot was dispatched with `id`; reply when the matching callback has delivered the pixels
	SETTLE, // watching for the app to go idle
}

<* Per-`Request` progress through the frame lifecycle (Rust: `enum Phase`). *>
struct Phase @private
{
	PhaseKind kind;
	ulong id; // AWAIT_SCREENSHOT
	ulong steps_taken; // SETTLE
	ulong max_steps; // SETTLE
}

<* A request and its reply function (Rust: `InFlight`). *>
struct InFlight @private
{
	Request req;
	ReplyFn reply; // called once, then cleared
	void* user;
	Phase phase;
}

<* Reply (once) and forget the reply function. *>
fn void InFlight.send(&self, Response response) @private
{
	ReplyFn f = self.reply;
	self.reply = null;
	if (f)
	{
		f(&response, self.user);
	}
	else
	{
		response.free();
	}
}

<* A screenshot delivered by a `Context.request_screenshot` callback, tagged with its request's id. *>
struct ReceivedScreenshot @private
{
	ulong id;
	ColorImage image; // owned (`InspectionShared.allocator`)
}

<* The state shared with other threads: submitted requests, delivered screenshots, the waker. *>
struct InspectionShared
{
	Mutex mutex;
	List{InFlight} submitted; // submitted from any thread, drained by the hooks
	List{ReceivedScreenshot} received_screenshots; // written by the screenshot callbacks, drained by `input_hook`
	WakeFn waker;
	void* waker_user;
	bool serving; // `serve` threads use this: never freed
	// Tickets of screenshots asked for and not delivered yet (the integration may never call back), freed with this.
	List{ScreenshotTicket*} tickets;
	// What the plugin was created with: this struct, its lists, the label, tickets and screenshot copies. With `serve`
	// it must live as long as the process (the connection threads never stop).
	Allocator allocator;
}

<* An `egui::Plugin` that serves the inspection protocol. See the module docs. Rust: `InspectionPlugin`. *>
struct InspectionPlugin (Plugin)
{
	<* Requests we haven't responded to yet. *>
	List{InFlight} in_flight;
	<* Frames seen (Rust: `step`), reported in `ResponseKind.TREE`. *>
	ulong step;
	<* Counter for screenshot ids, so each delivered screenshot maps back to the request that asked for it. *>
	ulong next_screenshot_id;
	<* App label reported in `ResponseKind.INFO` (owned), if `has_label`. *>
	String label;
	<* Is `label` set (Rust: `Option<String>`). *>
	bool has_label;
	<* Shared with connection threads and screenshot callbacks (Rust: `Arc<Mutex<..>>`). *>
	InspectionShared* shared;
}

module egui_inspection::inspection_plugin;
import egui_inspection, std::thread, std::collections::list;

<*
 Create the plugin and register it with `Context.add_plugin`, then call `serve` to
 listen on TCP (or feed it directly via `ctx.plugin(InspectionPlugin).submit(req, on_reply, user)`).
 Rust: `InspectionPlugin::new(Some(label))`.
*>
fn InspectionPlugin new(String label, Allocator allocator = mem) => new_unlabeled(allocator).with_label(label);

<* Without a label; everything it keeps is allocated with `allocator` (freed by `free`). Rust: `InspectionPlugin::new(None)`. *>
fn InspectionPlugin new_unlabeled(Allocator allocator = mem)
{
	InspectionShared* shared = alloc::new(allocator, InspectionShared);
	shared.allocator = allocator;
	shared.mutex.init()!!;
	shared.submitted.init(allocator);
	shared.received_screenshots.init(allocator);
	shared.tickets.init(allocator);
	InspectionPlugin p = { .shared = shared };
	p.in_flight.init(allocator);
	return p;
}

module egui_inspection;
import egui, epaint, emath, std::thread, std::collections::list, std::io;

<* Set the label reported in `ResponseKind.INFO` (copied). *>
fn InspectionPlugin InspectionPlugin.with_label(self, String label)
{
	Allocator allocator = self.shared.allocator;
	if (self.has_label) self.label.free(allocator);
	self.label = label.copy(allocator);
	self.has_label = true;
	return self;
}

<*
 A thread-safe function that wakes the app's UI loop (e.g. by posting an empty event to the integration's event
 loop). `submit` calls it, so a connection thread can wake an idle app (Rust does this with
 `ViewportCommand::RequestPaintWhileHidden` from the connection thread). Port-specific.
*>
fn void InspectionPlugin.set_waker(&self, WakeFn waker, void* user = null)
{
	self.shared.mutex.lock();
	self.shared.waker = waker;
	self.shared.waker_user = user;
	self.shared.mutex.unlock();
}

<*
 Submit an inspection `Request` (taken over by the plugin, which frees it with `Request.free`).

 `on_reply` will be called later (with `user`) once the result comes in (for screenshot that could mean
 a couple frames delay), on the UI thread.

 Safe to call from any thread. You should then ask for a frame with
 `viewport_command::request_paint_while_hidden()`, so that an app that is idle, or whose
 window is hidden, wakes up and serves the request (a registered waker is called for you).
 Rust: `InspectionPlugin::submit`.
*>
fn void InspectionPlugin.submit(&self, Request req, ReplyFn on_reply, void* user = null)
{
	InspectionShared* shared = self.shared;
	shared.mutex.lock();
	shared.submitted.push({ .req = req, .reply = on_reply, .user = user, .phase = { .kind = NEW } });
	WakeFn waker = shared.waker;
	void* waker_user = shared.waker_user;
	shared.mutex.unlock();
	if (waker) waker(waker_user);
}

<* Move the submitted requests into `in_flight`. *>
fn void InspectionPlugin.take_submitted(&self) @private
{
	InspectionShared* shared = self.shared;
	shared.mutex.lock();
	foreach (item : shared.submitted) self.in_flight.push(item);
	shared.submitted.clear();
	shared.mutex.unlock();
}

<*
 While requests are still in flight, keep the UI loop spinning — reactive apps would
 otherwise go idle between hooks before a screenshot round-trips.

 Asks for the frame even if the window is hidden: a minimized or occluded app runs no
 pass at all otherwise, and an inspector is usually attached to an app in the background.
 Rust: `InspectionPlugin::maybe_repaint`.
*>
fn bool InspectionPlugin.maybe_repaint(&self, Context* ctx) @private
{
	// Don't repaint if there's only a `SETTLE`.
	foreach (&item : self.in_flight)
	{
		if (item.req.kind != SETTLE)
		{
			send_viewport_cmd(ctx, viewport_command::request_paint_while_hidden());
			return true;
		}
	}
	return false;
}

<* Rust: `ctx.send_viewport_cmd_to(ViewportId::ROOT, cmd)`, which also requests a repaint. *>
fn void send_viewport_cmd(Context* ctx, ViewportCommand cmd) @private
{
	ctx.send_viewport_cmd(cmd);
	ctx.request_repaint();
}

<* Release everything; the shared state too, unless `serve` threads use it. *>
fn void InspectionPlugin.free(&self)
{
	self.take_submitted();
	foreach (&item : self.in_flight)
	{
		item.send(response::error("egui_inspection plugin shut down"));
		item.req.free();
	}
	self.in_flight.free();
	InspectionShared* shared = self.shared;
	self.shared = null;
	if (!shared) return;
	Allocator allocator = shared.allocator;
	if (self.has_label) self.label.free(allocator);
	self.has_label = false;
	shared.mutex.lock();
	foreach (&s : shared.received_screenshots) s.image.free(allocator);
	shared.received_screenshots.clear();
	bool serving = shared.serving;
	shared.mutex.unlock();
	if (serving) return; // the connection threads live for the process
	shared.submitted.free();
	shared.received_screenshots.free();
	foreach (t : shared.tickets) alloc::free(allocator, t);
	shared.tickets.free();
	shared.mutex.destroy();
	alloc::free(allocator, shared);
}


<* What a screenshot callback needs: where to put the pixels, and the id of the request. *>
struct ScreenshotTicket
{
	InspectionShared* shared;
	ulong id;
}

<* The `Context.request_screenshot` callback: keep a copy of the pixels for `input_hook`. *>
fn void on_screenshot(ColorImage* image, void* user) @private
{
	ScreenshotTicket* ticket = user;
	InspectionShared* shared = ticket.shared;
	shared.mutex.lock();
	Allocator allocator = shared.allocator;
	shared.received_screenshots.push({ ticket.id, image.clone(allocator) });
	foreach (i, t : shared.tickets)
	{
		if (t != ticket) continue;
		shared.tickets.remove_at(i);
		break;
	}
	shared.mutex.unlock();
	alloc::free(allocator, ticket);
}

<* Rust: `Plugin::debug_name`. *>
fn String InspectionPlugin.debug_name(&self) @dynamic => "egui_inspection";

<* Enables AccessKit: the inspector describes the UI via the AccessKit tree. Rust: `Plugin::setup`. *>
fn void InspectionPlugin.setup(&self, Context* ctx) @dynamic
{
	ctx.enable_accesskit();
}

<* Rust: `Plugin::input_hook`. *>
fn void InspectionPlugin.input_hook(&self, Context* ctx, RawInput* input) @dynamic
{
	self.take_submitted();
	// Nothing in flight → idle frame, do no work.
	if (self.in_flight.len() == 0) return;

	// Match delivered screenshots to the requests that asked for them, by id.
	float pixels_per_point = ctx.pixels_per_point();
	InspectionShared* shared = self.shared;
	List{ReceivedScreenshot} received;
	received.init(tmem);
	shared.mutex.lock();
	foreach (s : shared.received_screenshots) received.push(s);
	shared.received_screenshots.clear();
	shared.mutex.unlock();
	foreach (&shot : received)
	{
		for (sz i = 0; i < self.in_flight.len();)
		{
			InFlight* item = &self.in_flight[i];
			if (item.phase.kind != AWAIT_SCREENSHOT || item.phase.id != shot.id)
			{
				i++;
				continue;
			}
			// Downscale to the request's requested pixels-per-point (px per logical point);
			// the framebuffer is at the app's `pixels_per_point` px per point, so the scale
			// factor is their ratio. None means native resolution (scale 1.0).
			float scale = item.req.has_pixels_per_point ? item.req.pixels_per_point / pixels_per_point : 1.0f;
			EncodedPng? png = encoded_png::from_color_image_scaled(&shot.image, scale);
			if (catch err = png)
			{
				// Shouldn't happen for a valid framebuffer; surface it loudly and drop
				// the request rather than hang on it.
				io::eprintfn("egui_inspection: PNG encode failed: %s", err);
			}
			else
			{
				item.send(response::screenshot(png));
			}
			item.req.free();
			self.in_flight.remove_at(i);
		}
		shot.image.free(shared.allocator);
	}

	// Apply the input-side effect of new requests, dropping any that reply immediately.
	for (sz i = 0; i < self.in_flight.len();)
	{
		InFlight* item = &self.in_flight[i];
		if (item.phase.kind != NEW)
		{
			i++;
			continue;
		}
		switch (item.req.kind)
		{
			case GET_INFO:
				item.send(self.has_label ? response::info(self.label, EGUI_VERSION) : response::info_unlabeled(EGUI_VERSION));
				item.req.free();
				self.in_flight.remove_at(i);
				continue;
			case GET_TREE:
				item.phase.kind = AWAIT_OUTPUT;
			case APPLY_EVENTS:
				Allocator a = input.events.allocator ?: mem;
				foreach (&e : item.req.events) input.events.push(clone_event(a, e));
				// Reply with `DONE` at the end of the frame so the agent can be sure the
				// events were *executed* (e.g. a button click that created a file), not
				// merely received.
				item.phase.kind = AWAIT_OUTPUT;
			case RESIZE:
				send_viewport_cmd(ctx, viewport_command::inner_size({ (float)item.req.width, (float)item.req.height }));
				item.phase.kind = AWAIT_OUTPUT;
			case GET_SCREENSHOT:
				// Dispatch now so the command lands in this frame's output and the capture
				// is one frame sooner; the pixels arrive in a later `input_hook`. The id
				// ties the delivered screenshot back to this request.
				ulong id = self.next_screenshot_id++;
				ScreenshotTicket* ticket = alloc::new(shared.allocator, ScreenshotTicket, { shared, id });
				shared.mutex.lock();
				shared.tickets.push(ticket);
				shared.mutex.unlock();
				// Rust: `ctx.request_screenshot`, which sends this command.
				send_viewport_cmd(ctx, viewport_command::screenshot(screenshot_callback::new(&on_screenshot, ticket)));
				item.phase = { .kind = AWAIT_SCREENSHOT, .id = id };
			case SETTLE:
				item.phase = { .kind = SETTLE, .max_steps = item.req.max_steps };
		}
		i++;
	}

	self.maybe_repaint(ctx);
}

<* Rust: `Plugin::output_hook`. *>
fn void InspectionPlugin.output_hook(&self, Context* ctx, FullOutput* output) @dynamic
{
	if (self.step != 0xFFFF_FFFF_FFFF_FFFFUL) self.step++;
	self.take_submitted();
	if (self.in_flight.len() == 0) return;

	bool immediate_repaint = output.viewport_output.repaint_delay == 0;

	ulong step = self.step;
	for (sz i = 0; i < self.in_flight.len();)
	{
		InFlight* item = &self.in_flight[i];
		bool done;
		switch
		{
			case item.phase.kind == AWAIT_OUTPUT && item.req.kind == GET_TREE:
				PlatformOutput* platform = &output.platform_output;
				item.send(response::tree_with_update(step, output.pixels_per_point,
					platform.has_accesskit_update ? &platform.accesskit_update : null));
				done = true;
			case item.phase.kind == AWAIT_OUTPUT && (item.req.kind == APPLY_EVENTS || item.req.kind == RESIZE):
				item.send(response::done());
				done = true;
			case item.phase.kind == SETTLE && item.req.kind == SETTLE:
				item.phase.steps_taken++;
				bool steps_exceeded = item.phase.steps_taken >= item.phase.max_steps;
				if (!immediate_repaint || steps_exceeded)
				{
					item.send(response::settled(!immediate_repaint, item.phase.steps_taken));
					done = true;
				}
			default:
				break;
		}
		if (done)
		{
			item.req.free();
			self.in_flight.remove_at(i);
		}
		else
		{
			i++;
		}
	}

	// The command reaches the next pass (as in Rust); this pass's output is final, so ask for that pass here.
	if (self.maybe_repaint(ctx)) output.viewport_output.repaint_delay = 0;
}

// ---------------------------------------------------------------------------------------------------------------------
// Serving over TCP (not on the web)

module egui_inspection @feat(!WASM);
import egui, std::thread, std::collections::list, std::io, std::net, std::net::tcp, std::time;

<* `serve`: the address is not `host:port` (Rust: `ToSocketAddrs` failing). *>
excuse INVALID_ADDRESS;

<*
 Attach inspection if enabled via the environment (see `bind_addr_from_env`).

 Registers an `InspectionPlugin` on `ctx` and starts serving on the configured address.
 Returns `true` when attached, `false` when inspection is disabled. `label` "" means none (Rust: `Option<String>`).
 Rust: `attach_from_env`.
 @return? INVALID_ADDRESS, net::ADDRINFO_FAILED : "When the env-configured address can't be bound"
*>
fn bool? attach_from_env(Context* ctx, String label = "")
{
	String? addr = bind_addr_from_env(tmem);
	if (catch addr) return false;
	ctx.add_plugin(label.len ? inspection_plugin::new(label) : inspection_plugin::new_unlabeled());
	serve(ctx, addr)!;
	return true;
}

<* Split `host:port` (`[v6]:port` too). *>
fn String? split_host_port(String addr, int* port) @private
{
	sz? colon = addr.rindex_of_char(':');
	if (catch colon) return INVALID_ADDRESS~;
	String host = addr[:colon];
	int? p = addr[colon + 1..].to_int();
	if (catch p) return INVALID_ADDRESS~;
	if (p < 0 || p > 65535) return INVALID_ADDRESS~;
	*port = p;
	if (host.len >= 2 && host[0] == '[' && host[^1] == ']') host = host[1:host.len - 2];
	return host;
}

<* Is this a loopback host (`127.x.x.x`, `::1`, `localhost`)? *>
fn bool is_loopback_host(String host) @private
	=> host.starts_with("127.") || host == "::1" || host == "localhost";

<* What `serve`'s threads need. *>
struct ServeArgs @private
{
	TcpServerSocket listener; // accept thread
	TcpSocket stream; // connection thread
	InspectionShared* shared;
	bool registered; // is the plugin registered on the context
}

<*
 Bind a TCP listener at `addr` (e.g. `127.0.0.1:5719`) and accept inspector connections.

 Drives the `InspectionPlugin` registered on `ctx` (connections get an error reply if none is). Spawns one accept
 thread plus a thread per connection (detached — they live for the process).

 Binding a non-loopback address exposes the inspection port (and thus full control of the
 app, plus its screenshots) to the network with no authentication — a warning is logged.
 Rust: `serve`.
 @return? INVALID_ADDRESS : "When `addr` can't be parsed or bound (or a socket fault)"
*>
fn void? serve(Context* ctx, String addr)
{
	int port;
	String host = split_host_port(addr, &port)!;
	TcpServerSocket listener = tcp::listen(host, port, 16, REUSEADDR)!;
	if (is_loopback_host(host))
	{
		io::eprintfn("egui_inspection: listening on %s", addr);
	}
	else
	{
		io::eprintfn("egui_inspection: listening on %s — the inspection port is reachable from "
			"the network with NO authentication; anyone who can reach it can drive the app "
			"and read its screen", addr);
	}

	ServeArgs* args = mem::new(ServeArgs, { .listener = listener });
	if (try plugin = ctx.plugin_opt(InspectionPlugin))
	{
		args.shared = plugin.shared;
		args.registered = true;
		plugin.shared.mutex.lock();
		plugin.shared.serving = true;
		plugin.shared.mutex.unlock();
	}
	Thread accept;
	if (catch err = accept.create(&accept_loop, args))
	{
		(void)listener.close();
		mem::free(args);
		return err~;
	}
	(void)accept.detach();
}

<* The accept thread of `serve`. *>
fn int accept_loop(void* arg) @private
{
	ServeArgs* args = arg;
	@pool_init(mem, 64 * 1024)
	{
		while (true)
		{
			TcpSocket? stream = tcp::accept(&args.listener);
			if (catch stream) continue;
			ServeArgs* conn = mem::new(ServeArgs, { .stream = stream, .shared = args.shared, .registered = args.registered });
			Thread t;
			if (catch t.create(&connection_thread, conn))
			{
				(void)stream.close();
				mem::free(conn);
				continue;
			}
			(void)t.detach();
		}
	};
	return 0;
}

<* A connection thread of `serve`. *>
fn int connection_thread(void* arg) @private
{
	ServeArgs* args = arg;
	@pool_init(mem, 64 * 1024)
	{
		if (catch err = serve_connection(&args.stream, args.shared, args.registered))
		{
			io::eprintfn("egui_inspection: connection ended: %s", err);
		}
	};
	(void)args.stream.close();
	mem::free(args);
	return 0;
}

<* Where a connection thread waits for its reply; freed by whichever of the two sides is last. *>
struct PendingReply @private
{
	Mutex mutex;
	ConditionVariable cond;
	bool done; // the reply is in `response`
	bool abandoned; // the connection thread gave up waiting
	Response response;
	Allocator allocator; // of this struct
}

<* The `ReplyFn` of a connection thread: hand the reply over, or drop it if the thread timed out. *>
fn void deliver_reply(Response* response, void* user) @private
{
	PendingReply* p = user;
	p.mutex.lock();
	if (p.abandoned)
	{
		p.mutex.unlock();
		response.free();
		p.cond.destroy();
		p.mutex.destroy();
		alloc::free(p.allocator, p);
		return;
	}
	p.response = *response;
	p.done = true;
	p.cond.signal();
	p.mutex.unlock();
}

<*
 Connection handler: write the handshake, then read framed requests, submit each to the
 plugin, and write the framed response back. Returns once the client disconnects.
 Rust: `serve_connection`.
 @return? io::UNEXPECTED_EOF : "On any socket I/O failure (or another fault)"
*>
fn void? serve_connection(TcpSocket* stream, InspectionShared* shared, bool registered) @private
{
	// Identify ourselves and our protocol version before any framed messages.
	write_handshake(stream)!;

	while (true)
	{
		Request? req = read_message(Request, stream, registered ? shared.allocator : mem);
		if (catch err = req)
		{
			if (err == io::UNEXPECTED_EOF || err == io::EOF) return; // client gone
			return err~;
		}

		if (!registered)
		{
			req.free();
			Response resp = response::error("egui_inspection plugin not registered");
			defer resp.free();
			write_message(stream, &resp)!;
			return;
		}
		PendingReply* p = alloc::new(shared.allocator, PendingReply);
		p.allocator = shared.allocator;
		p.mutex.init()!!;
		p.cond.init()!!;
		InspectionPlugin handle = { .shared = shared };
		// Wakes the (possibly idle) UI loop with the registered waker, if any.
		handle.submit(req, &deliver_reply, p);

		p.mutex.lock();
		Clock start = clock::now();
		while (!p.done)
		{
			long left = REQUEST_TIMEOUT_MS - start.mark().to_ms();
			if (left <= 0) break;
			(void)p.cond.wait_timeout(&p.mutex, (ulong)left);
		}
		Response resp;
		bool done = p.done;
		if (done)
		{
			resp = p.response;
		}
		else
		{
			// The app is running no passes at all — it may be blocked, or its integration may
			// not paint hidden windows. Surface it loudly.
			p.abandoned = true;
			io::eprintfn("egui_inspection: request timed out after %d s; the app is not painting", REQUEST_TIMEOUT_MS / 1000);
			resp = response::error("request timed out — the app is not painting");
		}
		p.mutex.unlock();
		if (done)
		{
			p.cond.destroy();
			p.mutex.destroy();
			alloc::free(p.allocator, p);
		}
		defer resp.free();
		write_message(stream, &resp)!;
	}
}
