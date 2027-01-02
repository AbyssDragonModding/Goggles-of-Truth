<*
 accesskit_unix: the AT-SPI side of the accessibility bus. Rust: `atspi/bus.rs`, `atspi/object_id.rs` and `util.rs`
 (`map_error`); the interface objects (`atspi/interfaces/*.rs`, `atspi/object_address.rs`) are in atspi_interfaces.c3.

 Rust registers one zbus interface object per AT-SPI interface and node on the object server. Here one libdbus
 fallback handler on `/org/a11y/atspi/accessible` (and one on `/org/a11y/atspi/cache`) plays zbus's object server:
 for each call it resolves the path to the application root, the cache or a node of an adapter, builds that path's
 interface objects (`ObjectNode`: what `register_root_node` / `register_interfaces` register, with the same `new`
 constructors) and routes the call to the one it names (UnknownInterface when there is none, as zbus answers for an
 interface that is not registered). `org.freedesktop.DBus.Properties` and a small `Introspectable` are answered from
 the same objects; `Peer` is answered by libdbus.

 Every handler runs on the worker thread with the adapter lock held (see adapter.c3).
*>
module accesskit_unix @feat(LINUX);
import accesskit, accesskit_consumer, accesskit_atspi_common, accesskit_unix::dbus, std::io, std::collections::list;

alias DBusMessageIter @private = dbus::DBusMessageIter;

const String ACCESSIBLE_PATH_PREFIX = "/org/a11y/atspi/accessible/";
const String ACCESSIBLE_PATH = "/org/a11y/atspi/accessible";
const String ROOT_PATH = "/org/a11y/atspi/accessible/root";
const String CACHE_PATH = "/org/a11y/atspi/cache";
const String NULL_PATH = "/org/a11y/atspi/null";
<* The AT-SPI version the Application interface reports. *>
const String ATSPI_VERSION = "2.1";

// ---------------------------------------------------------------------------------------------------------------------
// object_id.rs

<* An exported object: the application root or a node of an adapter. Rust: `ObjectId`. *>
struct ObjectId
{
	bool is_root;
	usz adapter;
	FullNodeId node;
}

<* Rust: `ObjectId::Root`. *>
const ObjectId OBJECT_ROOT = { .is_root = true };

<* Rust: `ObjectId::Node { adapter, node }`. *>
fn ObjectId object_node(usz adapter, FullNodeId node) => { .adapter = adapter, .node = node };

<* Rust: `ObjectId::from(&PlatformNode)`. *>
fn ObjectId object_of(PlatformNode* node) => object_node(node.adapter_id(), node.id());

<* Rust: `NodeIdOrRoot` of an adapter as an `ObjectId`. *>
fn ObjectId object_of_target(usz adapter, NodeIdOrRoot target) => target.is_root ? OBJECT_ROOT : object_node(adapter, target.node);

<* The D-Bus object path. Rust: `ObjectId::path`. *>
fn String ObjectId.path(self, Allocator allocator)
{
	if (self.is_root) return ROOT_PATH.copy(allocator);
	return string::format(allocator, "%s%d/%d", ACCESSIBLE_PATH_PREFIX, self.adapter, (uint128)self.node);
}

<* Rust: `PartialEq for ObjectId`. *>
fn bool ObjectId.eq(self, ObjectId other) @operator(==)
	=> self.is_root == other.is_root && (self.is_root || (self.adapter == other.adapter && self.node == other.node));

<* The path is not an object of the adapter. *>
excuse NOT_AN_OBJECT;

fn uint128? parse_decimal(String s) @private
{
	if (!s.len || s.len > 39) return NOT_AN_OBJECT~;
	uint128 value = 0;
	foreach (c : s)
	{
		if (c < '0' || c > '9') return NOT_AN_OBJECT~;
		uint128 next = value * 10 + (uint128)(c - '0');
		if (next < value) return NOT_AN_OBJECT~;
		value = next;
	}
	return value;
}

<* The object at `path` (the inverse of `ObjectId.path`). @return? NOT_AN_OBJECT *>
fn ObjectId? object_id_from_path(String path)
{
	if (path == ROOT_PATH) return OBJECT_ROOT;
	if (!path.starts_with(ACCESSIBLE_PATH_PREFIX)) return NOT_AN_OBJECT~;
	String rest = path[ACCESSIBLE_PATH_PREFIX.len..];
	sz? slash = rest.index_of_char('/');
	if (catch slash) return NOT_AN_OBJECT~;
	uint128 adapter = parse_decimal(rest[:slash])!;
	uint128 node = parse_decimal(rest[slash + 1..])!;
	if (adapter > (uint128)usz::max) return NOT_AN_OBJECT~;
	return object_node((usz)adapter, (FullNodeId)node);
}

// ---------------------------------------------------------------------------------------------------------------------
// Bus

// ---------------------------------------------------------------------------------------------------------------------
// Bus

<* The connection to the accessibility bus and what the registry told us. Rust: `atspi::Bus`. *>
struct Bus
{
	void* conn;
	<* Our unique name on the bus (owned). *>
	String unique_name;
	<*
	 The desktop object the registry embedded us in (owned; empty before Embed returned). Rust: the
	 `Arc<OnceLock<ObjectRefOwned>>` shared with `RootAccessibleInterface` and `CacheInterface`.
	*>
	OwnedObjectAddress desktop;
	AppContext* app;
	Allocator allocator;
}

fn void Bus.free(&self)
{
	dbus::close_connection(self.conn);
	if (self.unique_name.len) self.unique_name.free(self.allocator);
	if (self.desktop.path.len) self.desktop.free(self.allocator);
	*self = {};
}

<* Append the address of `id` (`(so)`). Rust: `ObjectId::to_address`. *>
fn void Bus.append_address(&self, DBusMessageIter* iter, ObjectId id)
{
	@pool()
	{
		dbus::append_object_ref(iter, self.unique_name, id.path(tmem));
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// Signals (Rust: `Bus::emit_*`)

<* Rust: `Bus::emit_event` with an `EventBody` (`siiva{sv}`); `write_any_data` writes the variant (null: byte 0). *>
fn void Bus.emit_signal(&self, ObjectId target, String iface, String member, String kind, int detail1, int detail2,
	AnyData any_data)
{
	@pool()
	{
		void* msg = dbus::message_new_signal(target.path(tmem).zstr_copy(tmem), iface.zstr_copy(tmem), member.zstr_copy(tmem));
		if (!msg) return;
		DBusMessageIter it;
		dbus::message_iter_init_append(msg, &it);
		dbus::append_string(&it, kind);
		dbus::append_int(&it, detail1);
		dbus::append_int(&it, detail2);
		self.append_any_data(&it, any_data);
		DBusMessageIter props;
		dbus::open(&it, dbus::TYPE_ARRAY, "{sv}", &props);
		dbus::close(&it, &props);
		dbus::send_and_unref(self.conn, msg);
	};
}

enum AnyDataKind : char
{
	NONE,
	STRING,
	ADDRESS,
	RECT,
	UINT,
	DOUBLE,
}

<* The `any_data` variant of an event body. *>
struct AnyData
{
	AnyDataKind kind;
	String text;
	ObjectId address;
	accesskit_atspi_common::Rect rect;
	uint u;
	double d;
}

fn void Bus.append_any_data(&self, DBusMessageIter* it, AnyData data)
{
	DBusMessageIter v;
	switch (data.kind)
	{
		case NONE:
			dbus::open(it, dbus::TYPE_VARIANT, "y", &v);
			dbus::append_byte(&v, 0);
		case STRING:
			dbus::open(it, dbus::TYPE_VARIANT, "s", &v);
			dbus::append_string(&v, data.text);
		case ADDRESS:
			dbus::open(it, dbus::TYPE_VARIANT, "(so)", &v);
			self.append_address(&v, data.address);
		case RECT:
			dbus::open(it, dbus::TYPE_VARIANT, "(iiii)", &v);
			append_rect(&v, data.rect);
		case UINT:
			dbus::open(it, dbus::TYPE_VARIANT, "u", &v);
			dbus::append_uint(&v, data.u);
		case DOUBLE:
			dbus::open(it, dbus::TYPE_VARIANT, "d", &v);
			dbus::append_double(&v, data.d);
	}
	dbus::close(it, &v);
}

const String EVENT_OBJECT = "org.a11y.atspi.Event.Object";

<* Rust: `Bus::emit_object_event`. *>
fn void Bus.emit_object_event(&self, usz adapter_id, NodeIdOrRoot target_id, ObjectEvent* event)
{
	ObjectId target = object_of_target(adapter_id, target_id);
	switch (event.kind)
	{
		case ACTIVE_DESCENDANT_CHANGED:
			self.emit_signal(target, EVENT_OBJECT, "ActiveDescendantChanged", "", 0, 0,
			                 { .kind = ADDRESS, .address = object_node(adapter_id, event.child) });
		case ANNOUNCEMENT:
			self.emit_signal(target, EVENT_OBJECT, "Announcement", "", (int)event.politeness.ordinal, 0,
			                 { .kind = STRING, .text = event.text });
		case BOUNDS_CHANGED:
			self.emit_signal(target, EVENT_OBJECT, "BoundsChanged", "", 0, 0, { .kind = RECT, .rect = event.bounds });
		case CARET_MOVED:
			self.emit_signal(target, EVENT_OBJECT, "TextCaretMoved", "", event.offset, 0, {});
		case CHILD_ADDED:
			self.emit_signal(target, EVENT_OBJECT, "ChildrenChanged", "add", (int)event.index, 0,
			                 { .kind = ADDRESS, .address = object_node(adapter_id, event.child) });
		case CHILD_REMOVED:
			self.emit_signal(target, EVENT_OBJECT, "ChildrenChanged", "remove", -1, 0,
			                 { .kind = ADDRESS, .address = object_node(adapter_id, event.child) });
		case PROPERTY_CHANGED:
			String kind;
			AnyData data;
			switch (event.property.kind)
			{
				case NAME:
					kind = "accessible-name";
					data = { .kind = STRING, .text = event.property.text };
				case DESCRIPTION:
					kind = "accessible-description";
					data = { .kind = STRING, .text = event.property.text };
				case PARENT:
					kind = "accessible-parent";
					data = { .kind = ADDRESS, .address = object_of_target(adapter_id, event.property.parent) };
				case ROLE:
					kind = "accessible-role";
					data = { .kind = UINT, .u = event.property.role.to_u32() };
				case VALUE:
					kind = "accessible-value";
					data = { .kind = DOUBLE, .d = event.property.value };
			}
			self.emit_signal(target, EVENT_OBJECT, "PropertyChange", kind, 0, 0, data);
		case SELECTION_CHANGED:
			self.emit_signal(target, EVENT_OBJECT, "SelectionChanged", "", 0, 0, {});
		case STATE_CHANGED:
			self.emit_signal(target, EVENT_OBJECT, "StateChanged", event.state.to_static_str(), event.enabled ? 1 : 0, 0, {});
		case TEXT_INSERTED:
			self.emit_signal(target, EVENT_OBJECT, "TextChanged", "insert", event.offset, event.length,
			                 { .kind = STRING, .text = event.text });
		case TEXT_REMOVED:
			self.emit_signal(target, EVENT_OBJECT, "TextChanged", "delete", event.offset, event.length,
			                 { .kind = STRING, .text = event.text });
		case TEXT_SELECTION_CHANGED:
			self.emit_signal(target, EVENT_OBJECT, "TextSelectionChanged", "", 0, 0, {});
	}
}

<* Rust: `Bus::emit_window_event`. *>
fn void Bus.emit_window_event(&self, usz adapter_id, NodeIdOrRoot target, String window_name, WindowEvent event)
{
	String signal = event == ACTIVATED ? "Activate" : "Deactivate";
	self.emit_signal(object_of_target(adapter_id, target), "org.a11y.atspi.Event.Window", signal, "", 0, 0,
	                 { .kind = STRING, .text = window_name });
}

<* Rust: `Bus::emit_document_event`. *>
fn void Bus.emit_document_event(&self, usz adapter_id, NodeIdOrRoot target, DocumentEvent event)
	=> self.emit_signal(object_of_target(adapter_id, target), "org.a11y.atspi.Event.Document", "LoadComplete", "", 0, 0, {});

<* Rust: `Bus::emit_cache_add` (nothing when the node is gone). *>
fn void Bus.emit_cache_add(&self, PlatformNode node)
{
	@pool()
	{
		CacheItem? item = cache_item_for_node(self.unique_name, &node);
		if (catch item) return;
		void* msg = dbus::message_new_signal(CACHE_PATH.zstr_tcopy(), "org.a11y.atspi.Cache", "AddAccessible");
		if (!msg) return;
		DBusMessageIter it;
		dbus::message_iter_init_append(msg, &it);
		append_cache_item(&it, &item);
		dbus::send_and_unref(self.conn, msg);
	};
}

<* Rust: `Bus::emit_cache_remove`. *>
fn void Bus.emit_cache_remove(&self, usz adapter_id, FullNodeId node_id)
{
	void* msg = dbus::message_new_signal(CACHE_PATH.zstr_tcopy(), "org.a11y.atspi.Cache", "RemoveAccessible");
	if (!msg) return;
	DBusMessageIter it;
	dbus::message_iter_init_append(msg, &it);
	self.append_address(&it, object_node(adapter_id, node_id));
	dbus::send_and_unref(self.conn, msg);
}


// ---------------------------------------------------------------------------------------------------------------------
// Method calls: the object server (Rust: zbus's `ObjectServer`, which routes each call to the interface objects
// `Bus::register_root_node` / `register_interfaces` put at the path)

<* Errors of the D-Bus layer (besides the faults of accesskit_atspi_common). *>
excuse NEGATIVE_INDEX, NOT_SUPPORTED, UNKNOWN_METHOD, UNKNOWN_PROPERTY, UNKNOWN_INTERFACE, PROPERTY_READ_ONLY;

<* One incoming method call and its reply. *>
struct Call
{
	Bus* bus;
	void* msg;
	DBusMessageIter args;
	void* reply;
	DBusMessageIter out;
	String path;
	String iface;
	String member;
	<* NotSupported message (Rust: "document operation is not supported", ...), set by the interface object. *>
	String not_supported;
	<* The object named by UnknownObject errors when not `path` (Rust: `map_root_error` of the cache). *>
	String error_path;
}

<* Start the reply and return the iterator to write its arguments. *>
fn DBusMessageIter* Call.begin(&self)
{
	if (!self.reply)
	{
		self.reply = dbus::message_new_method_return(self.msg);
		dbus::message_iter_init_append(self.reply, &self.out);
	}
	return &self.out;
}

fn void Call.send_error(&self, ZString name, String message)
{
	if (self.reply) dbus::message_unref(self.reply);
	self.reply = null;
	if (dbus::message_get_no_reply(self.msg)) return;
	@pool()
	{
		dbus::send_and_unref(self.bus.conn, dbus::message_new_error(self.msg, name, message.zstr_copy(tmem)));
	};
}

<* Answer with the D-Bus error for `error`. Rust: `util::map_error` (+ zbus's own errors). *>
fn void Call.fail(&self, fault error)
{
	switch (error)
	{
		case accesskit_atspi_common::DEFUNCT:
		case accesskit_atspi_common::UNSUPPORTED_INTERFACE:
		case NOT_AN_OBJECT:
			self.send_error(dbus::ERROR_UNKNOWN_OBJECT, self.error_path.len ? self.error_path : self.path);
		case accesskit_atspi_common::TOO_MANY_CHILDREN:
		case accesskit_atspi_common::INDEX_OUT_OF_RANGE:
		case accesskit_atspi_common::TOO_MANY_CHARACTERS:
		case accesskit_atspi_common::UNSUPPORTED_TEXT_GRANULARITY:
			self.send_error(dbus::ERROR_FAILED, accesskit_atspi_common::error_message(error));
		case NEGATIVE_INDEX:
			self.send_error(dbus::ERROR_INVALID_ARGS, "Index can't be negative.");
		case dbus::BAD_ARGUMENT:
			self.send_error(dbus::ERROR_INVALID_ARGS, "Invalid arguments.");
		case NOT_SUPPORTED:
			self.send_error(dbus::ERROR_NOT_SUPPORTED, self.not_supported);
		case UNKNOWN_INTERFACE:
			self.send_error(dbus::ERROR_UNKNOWN_INTERFACE, string::tformat("Unknown interface '%s'", self.iface));
		case UNKNOWN_PROPERTY:
			self.send_error(dbus::ERROR_UNKNOWN_PROPERTY, "Unknown property");
		case PROPERTY_READ_ONLY:
			self.send_error(dbus::ERROR_PROPERTY_READ_ONLY, "Property is read-only");
		default:
			self.send_error(dbus::ERROR_UNKNOWN_METHOD, string::tformat("Unknown method '%s'", self.member));
	}
}

fn void Call.finish(&self)
{
	if (!self.reply) self.begin();
	if (dbus::message_get_no_reply(self.msg))
	{
		dbus::message_unref(self.reply);
	}
	else
	{
		dbus::send_and_unref(self.bus.conn, self.reply);
	}
	self.reply = null;
}

<* An `i` argument. @return? dbus::BAD_ARGUMENT *>
fn int? Call.read_int(&self) => dbus::read_int(&self.args);
<* An `s` argument (borrowed from the message). @return? dbus::BAD_ARGUMENT *>
fn String? Call.read_string(&self) => dbus::read_string(&self.args);
<* A `b` argument. @return? dbus::BAD_ARGUMENT *>
fn bool? Call.read_bool(&self) => dbus::read_bool(&self.args);

<* An enum argument sent as u32. @return? dbus::BAD_ARGUMENT *>
macro Call.read_enum(&self, $Enum)
{
	uint value = dbus::read_uint(&self.args)!;
	if (value >= $Enum::values.len) return dbus::BAD_ARGUMENT~;
	return $Enum::values[value];
}

<*
 The interface objects at one path (Rust: a node of zbus's object server): the root has Application and
 Accessible (`register_root_node`), `/org/a11y/atspi/cache` has Cache, and a node has one object per interface it
 implements (`register_interfaces`), in `Interface` order. Built for each call: the objects only hold the bus name,
 the node or root and the desktop.
*>
struct ObjectNode
{
	ObjectInterface[12] interfaces;
	usz len;
	NodeAccessibleInterface node_accessible;
	RootAccessibleInterface root_accessible;
	ApplicationInterface application;
	CacheInterface cache;
	ActionInterface action;
	ComponentInterface component;
	DocumentInterface document;
	EditableTextInterface editable_text;
	HyperlinkInterface hyperlink;
	ImageInterface image;
	SelectionInterface selection;
	TextInterface text;
	ValueInterface value;
}

fn void ObjectNode.add(&self, ObjectInterface iface) => self.interfaces[self.len++] = iface;

<* The interface object named `name`. @return? UNKNOWN_INTERFACE *>
fn ObjectInterface? ObjectNode.find(&self, String name)
{
	foreach (iface : self.interfaces[:self.len])
	{
		if (iface.interface_name() == name) return iface;
	}
	return UNKNOWN_INTERFACE~;
}

<* Rust: `Bus::register_interfaces` (one object per interface of `new_interfaces`). *>
fn void Bus.register_interfaces(&self, ObjectNode* object, PlatformNode node, InterfaceSet new_interfaces)
{
	String bus_name = self.unique_name;
	foreach (iface : Interface::values)
	{
		if (!new_interfaces.contains(iface)) continue;
		switch (iface)
		{
			case ACCESSIBLE:
				object.node_accessible = node_accessible_interface::new(bus_name, node);
				object.add(&object.node_accessible);
			case ACTION:
				object.action = action_interface::new(node);
				object.add(&object.action);
			case COMPONENT:
				object.component = component_interface::new(bus_name, node);
				object.add(&object.component);
			case DOCUMENT:
				object.document = document_interface::new(node);
				object.add(&object.document);
			case EDITABLE_TEXT:
				object.editable_text = editable_text_interface::new(node);
				object.add(&object.editable_text);
			case HYPERLINK:
				object.hyperlink = hyperlink_interface::new(bus_name, node);
				object.add(&object.hyperlink);
			case IMAGE:
				object.image = image_interface::new(node);
				object.add(&object.image);
			case SELECTION:
				object.selection = selection_interface::new(bus_name, node);
				object.add(&object.selection);
			case TEXT:
				object.text = text_interface::new(node);
				object.add(&object.text);
			case VALUE:
				object.value = value_interface::new(node);
				object.add(&object.value);
			default:
				break;
		}
	}
}

<* The interface objects at `path`. Rust: zbus's object lookup. @return? NOT_AN_OBJECT, accesskit_atspi_common::DEFUNCT *>
fn void? Bus.object_at(&self, String path, ObjectNode* object)
{
	PlatformRoot root = platform_root::new(self.app);
	if (path == CACHE_PATH)
	{
		object.cache = cache_interface::new(self.unique_name, root, &self.desktop);
		object.add(&object.cache);
		return;
	}
	ObjectId id = object_id_from_path(path)!;
	if (id.is_root)
	{
		// Rust: `register_root_node`: Application, then the root's Accessible.
		object.application = application_interface::new(root);
		object.add(&object.application);
		object.root_accessible = root_accessible_interface::new(self.unique_name, root, &self.desktop);
		object.add(&object.root_accessible);
		return;
	}
	PlatformNode node = { self.app, id.adapter, id.node };
	self.register_interfaces(object, node, node.interfaces()!);
}

<* The fallback handler of `/org/a11y/atspi/accessible` and the handler of `/org/a11y/atspi/cache`. *>
fn CInt handle_object_message(void* conn, void* msg, void* user)
{
	if (dbus::message_get_type(msg) != dbus::MESSAGE_TYPE_METHOD_CALL) return dbus::HANDLER_RESULT_NOT_YET_HANDLED;
	Bus* bus = user;
	@pool()
	{
		Call call = {
			.bus = bus,
			.msg = msg,
			.path = dbus::view(dbus::message_get_path(msg)),
			.iface = dbus::view(dbus::message_get_interface(msg)),
			.member = dbus::view(dbus::message_get_member(msg)),
		};
		dbus::message_iter_init(msg, &call.args);
		if (catch error = bus.dispatch(&call))
		{
			call.fail(error);
		}
		else
		{
			call.finish();
		}
	};
	return dbus::HANDLER_RESULT_HANDLED;
}

<* Route a call to the interface object it names. Rust: the object server's dispatch. *>
fn void? Bus.dispatch(&self, Call* call)
{
	ObjectNode object;
	self.object_at(call.path, &object)!;
	switch (call.iface)
	{
		case "org.freedesktop.DBus.Properties":
			return dispatch_properties(call, &object);
		case "org.freedesktop.DBus.Introspectable":
			if (call.member != "Introspect") return UNKNOWN_METHOD~;
			DString xml = dstring::temp("<node>");
			foreach (iface : object.interfaces[:object.len]) xml.appendf("<interface name=\"%s\"/>", iface.interface_name());
			xml.append("</node>");
			dbus::append_string(call.begin(), xml.str_view());
			return;
		case "":
			// No interface: the first object that has the member.
			foreach (iface : object.interfaces[:object.len])
			{
				if (iface.handle_call(call)!) return;
			}
			return UNKNOWN_METHOD~;
		default:
			ObjectInterface iface = object.find(call.iface)!;
			if (!iface.handle_call(call)!) return UNKNOWN_METHOD~;
	}
}

<* The interface argument of a Properties call. @return? dbus::BAD_ARGUMENT, UNKNOWN_INTERFACE *>
fn ObjectInterface? property_interface(Call* call, ObjectNode* object) @private
{
	String name = dbus::read_string(&call.args)!;
	call.iface = name;
	return object.find(name);
}

<* `org.freedesktop.DBus.Properties` (zbus answers it from the interface objects' properties). *>
fn void? dispatch_properties(Call* call, ObjectNode* object) @private
{
	switch (call.member)
	{
		case "Get":
			ObjectInterface iface = property_interface(call, object)!;
			String name = dbus::read_string(&call.args)!;
			iface.get_property(call, call.begin(), name)!;
		case "GetAll":
			ObjectInterface iface = property_interface(call, object)!;
			DBusMessageIter* out = call.begin();
			DBusMessageIter a;
			dbus::open(out, dbus::TYPE_ARRAY, "{sv}", &a);
			foreach (name : iface.property_names())
			{
				// Properties that fail (e.g. ImageLocale: NotSupported) are left out.
				void* scratch = dbus::message_new_method_return(call.msg);
				DBusMessageIter it;
				dbus::message_iter_init_append(scratch, &it);
				bool ok = @ok(iface.get_property(call, &it, name));
				dbus::message_unref(scratch);
				if (!ok) continue;
				DBusMessageIter e;
				dbus::open(&a, dbus::TYPE_DICT_ENTRY, "", &e);
				dbus::append_string(&e, name);
				(void)iface.get_property(call, &e, name);
				dbus::close(&a, &e);
			}
			dbus::close(out, &a);
		case "Set":
			ObjectInterface iface = property_interface(call, object)!;
			String name = dbus::read_string(&call.args)!;
			DBusMessageIter v;
			dbus::recurse(&call.args, dbus::TYPE_VARIANT, &v)!;
			iface.set_property(call, name, &v)!;
			call.begin();
		default:
			return UNKNOWN_METHOD~;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Registration (Rust: `Bus::register_root_node`)

DBusObjectPathVTable g_object_vtable @local = { .message_function = &handle_object_message };

<* Export the application on the accessibility bus (`conn`, which the bus takes over). *>
fn void Bus.init(&self, Allocator allocator, void* conn, AppContext* app)
{
	*self = { .conn = conn, .app = app, .allocator = allocator };
	self.unique_name = dbus::to_string(allocator, dbus::bus_get_unique_name(conn));
	dbus::connection_register_fallback(conn, ACCESSIBLE_PATH.zstr_tcopy(), &g_object_vtable, self);
	dbus::connection_register_object_path(conn, CACHE_PATH.zstr_tcopy(), &g_object_vtable, self);
}

<* Send `Socket.Embed` to the registry; returns the pending reply (null on failure). *>
fn void* Bus.embed(&self)
{
	void* msg = dbus::message_new_method_call("org.a11y.atspi.Registry", ROOT_PATH.zstr_tcopy(), "org.a11y.atspi.Socket", "Embed");
	if (!msg) return null;
	DBusMessageIter it;
	dbus::message_iter_init_append(msg, &it);
	dbus::append_object_ref(&it, self.unique_name, ROOT_PATH);
	return dbus::call_async(self.conn, msg);
}

<* Store the desktop from the reply of Embed (`(so)`). @return? dbus::BAD_ARGUMENT *>
fn void? Bus.set_desktop(&self, void* reply)
{
	if (dbus::message_get_type(reply) != dbus::MESSAGE_TYPE_METHOD_RETURN) return dbus::BAD_ARGUMENT~;
	DBusMessageIter it;
	if (!dbus::message_iter_init(reply, &it)) return dbus::BAD_ARGUMENT~;
	DBusMessageIter s;
	dbus::recurse(&it, dbus::TYPE_STRUCT, &s)!;
	String name = dbus::read_string(&s)!;
	String path = dbus::read_path(&s)!;
	if (self.desktop.path.len) self.desktop.free(self.allocator);
	self.desktop = owned_object_address::new(name, path, self.allocator);
}
