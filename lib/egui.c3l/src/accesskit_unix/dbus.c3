<*
 accesskit_unix::dbus - the slice of libdbus-1 the AT-SPI adapter uses, loaded at runtime from libdbus-1.so.3
 (dlopen, like egui_x11 loads libX11: building needs no libdbus-1-dev, and a machine without libdbus simply gets no
 accessibility), plus small helpers to read and write message arguments.

 Struct layouts follow <dbus/dbus.h> on LP64 Linux. The D-Bus protocol types are not ported from Rust (zbus /
 zvariant): the adapter writes the AT-SPI wire signatures by hand.
*>
module accesskit_unix::dbus @feat(LINUX);
import std::os, libc;

<* dbus_bool_t *>
alias DBool = uint;

<* struct DBusError (32 bytes on LP64). *>
struct DBusError
{
	ZString name;
	ZString message;
	uint bits;
	void* padding1;
}

<* struct DBusMessageIter (72 bytes on LP64; a little spare room is kept). *>
struct DBusMessageIter
{
	ulong[10] opaque;
}

alias DBusHandleMessageFn = fn CInt(void* connection, void* message, void* user_data);
alias DBusUnregisterFn = fn void(void* connection, void* user_data);
alias DBusFreeFn = fn void(void* data);

<* struct DBusObjectPathVTable *>
struct DBusObjectPathVTable
{
	DBusUnregisterFn unregister_function;
	DBusHandleMessageFn message_function;
	void*[4] pad;
}

// Type codes (dbus-protocol.h).
const CInt TYPE_INVALID = 0;
const CInt TYPE_BYTE = 'y';
const CInt TYPE_BOOLEAN = 'b';
const CInt TYPE_INT32 = 'i';
const CInt TYPE_UINT32 = 'u';
const CInt TYPE_INT64 = 'x';
const CInt TYPE_UINT64 = 't';
const CInt TYPE_DOUBLE = 'd';
const CInt TYPE_STRING = 's';
const CInt TYPE_OBJECT_PATH = 'o';
const CInt TYPE_SIGNATURE = 'g';
const CInt TYPE_ARRAY = 'a';
const CInt TYPE_VARIANT = 'v';
const CInt TYPE_STRUCT = 'r';
const CInt TYPE_DICT_ENTRY = 'e';

// Message types.
const CInt MESSAGE_TYPE_METHOD_CALL = 1;
const CInt MESSAGE_TYPE_METHOD_RETURN = 2;
const CInt MESSAGE_TYPE_ERROR = 3;
const CInt MESSAGE_TYPE_SIGNAL = 4;

// DBusHandlerResult
const CInt HANDLER_RESULT_HANDLED = 0;
const CInt HANDLER_RESULT_NOT_YET_HANDLED = 1;

// DBusDispatchStatus
const CInt DISPATCH_DATA_REMAINS = 0;
const CInt DISPATCH_COMPLETE = 1;

// dbus_bus_request_name flags / replies
const uint NAME_FLAG_DO_NOT_QUEUE = 4;
const CInt REQUEST_NAME_REPLY_PRIMARY_OWNER = 1;

const int TIMEOUT_USE_DEFAULT = -1;

const ZString ERROR_UNKNOWN_OBJECT = "org.freedesktop.DBus.Error.UnknownObject";
const ZString ERROR_UNKNOWN_INTERFACE = "org.freedesktop.DBus.Error.UnknownInterface";
const ZString ERROR_UNKNOWN_METHOD = "org.freedesktop.DBus.Error.UnknownMethod";
const ZString ERROR_UNKNOWN_PROPERTY = "org.freedesktop.DBus.Error.UnknownProperty";
const ZString ERROR_PROPERTY_READ_ONLY = "org.freedesktop.DBus.Error.PropertyReadOnly";
const ZString ERROR_INVALID_ARGS = "org.freedesktop.DBus.Error.InvalidArgs";
const ZString ERROR_FAILED = "org.freedesktop.DBus.Error.Failed";
const ZString ERROR_NOT_SUPPORTED = "org.freedesktop.DBus.Error.NotSupported";

alias ThreadsInitDefaultFn = fn DBool();
alias ErrorInitFn = fn void(DBusError* error);
alias ErrorFreeFn = fn void(DBusError* error);
alias ErrorIsSetFn = fn DBool(DBusError* error);
alias ConnectionOpenPrivateFn = fn void*(ZString address, DBusError* error);
alias BusRegisterFn = fn DBool(void* connection, DBusError* error);
alias BusGetUniqueNameFn = fn ZString(void* connection);
alias BusRequestNameFn = fn CInt(void* connection, ZString name, uint flags, DBusError* error);
alias BusAddMatchFn = fn void(void* connection, ZString rule, DBusError* error);
alias ConnectionFn = fn void(void* connection);
alias ConnectionSetExitOnDisconnectFn = fn void(void* connection, DBool exit);
alias ConnectionGetUnixFdFn = fn DBool(void* connection, CInt* fd);
alias ConnectionReadWriteFn = fn DBool(void* connection, CInt timeout_ms);
alias ConnectionDispatchFn = fn CInt(void* connection);
alias ConnectionGetIsConnectedFn = fn DBool(void* connection);
alias ConnectionSendFn = fn DBool(void* connection, void* message, uint* serial);
alias ConnectionSendWithReplyFn = fn DBool(void* connection, void* message, void** pending, CInt timeout_ms);
alias ConnectionSendWithReplyAndBlockFn = fn void*(void* connection, void* message, CInt timeout_ms, DBusError* error);
alias ConnectionRegisterPathFn = fn DBool(void* connection, ZString path, DBusObjectPathVTable* vtable, void* user_data);
alias ConnectionUnregisterPathFn = fn DBool(void* connection, ZString path);
alias ConnectionAddFilterFn = fn DBool(void* connection, DBusHandleMessageFn function, void* user_data, DBusFreeFn free_data);
alias PendingCallGetCompletedFn = fn DBool(void* pending);
alias PendingCallStealReplyFn = fn void*(void* pending);
alias PendingCallFn = fn void(void* pending);
alias MessageNewMethodCallFn = fn void*(ZString destination, ZString path, ZString iface, ZString method);
alias MessageNewMethodReturnFn = fn void*(void* message);
alias MessageNewErrorFn = fn void*(void* reply_to, ZString name, ZString message);
alias MessageNewSignalFn = fn void*(ZString path, ZString iface, ZString name);
alias MessageUnrefFn = fn void(void* message);
alias MessageGetTypeFn = fn CInt(void* message);
alias MessageGetStringFn = fn ZString(void* message);
alias MessageGetNoReplyFn = fn DBool(void* message);
alias MessageGetSerialFn = fn uint(void* message);
alias MessageIterInitFn = fn DBool(void* message, DBusMessageIter* iter);
alias MessageIterInitAppendFn = fn void(void* message, DBusMessageIter* iter);
alias MessageIterGetArgTypeFn = fn CInt(DBusMessageIter* iter);
alias MessageIterGetBasicFn = fn void(DBusMessageIter* iter, void* value);
alias MessageIterNextFn = fn DBool(DBusMessageIter* iter);
alias MessageIterRecurseFn = fn void(DBusMessageIter* iter, DBusMessageIter* sub);
alias MessageIterAppendBasicFn = fn DBool(DBusMessageIter* iter, CInt type, void* value);
alias MessageIterOpenContainerFn = fn DBool(DBusMessageIter* iter, CInt type, ZString contained_signature, DBusMessageIter* sub);
alias MessageIterCloseContainerFn = fn DBool(DBusMessageIter* iter, DBusMessageIter* sub);

ThreadsInitDefaultFn threads_init_default;
ErrorInitFn error_init;
ErrorFreeFn error_free;
ErrorIsSetFn error_is_set;
ConnectionOpenPrivateFn connection_open_private;
BusRegisterFn bus_register;
BusGetUniqueNameFn bus_get_unique_name;
BusRequestNameFn bus_request_name;
BusAddMatchFn bus_add_match;
ConnectionFn connection_close;
ConnectionFn connection_unref;
ConnectionFn connection_flush;
ConnectionSetExitOnDisconnectFn connection_set_exit_on_disconnect;
ConnectionGetUnixFdFn connection_get_unix_fd;
ConnectionReadWriteFn connection_read_write;
ConnectionDispatchFn connection_dispatch;
ConnectionGetIsConnectedFn connection_get_is_connected;
ConnectionSendFn connection_send;
ConnectionSendWithReplyFn connection_send_with_reply;
ConnectionSendWithReplyAndBlockFn connection_send_with_reply_and_block;
ConnectionRegisterPathFn connection_register_fallback;
ConnectionRegisterPathFn connection_register_object_path;
ConnectionUnregisterPathFn connection_unregister_object_path;
ConnectionAddFilterFn connection_add_filter;
PendingCallGetCompletedFn pending_call_get_completed;
PendingCallStealReplyFn pending_call_steal_reply;
PendingCallFn pending_call_unref;
PendingCallFn pending_call_cancel;
MessageNewMethodCallFn message_new_method_call;
MessageNewMethodReturnFn message_new_method_return;
MessageNewErrorFn message_new_error;
MessageNewSignalFn message_new_signal;
MessageUnrefFn message_unref;
MessageGetTypeFn message_get_type;
MessageGetStringFn message_get_path;
MessageGetStringFn message_get_interface;
MessageGetStringFn message_get_member;
MessageGetStringFn message_get_sender;
MessageGetStringFn message_get_signature;
MessageGetStringFn message_get_error_name;
MessageGetNoReplyFn message_get_no_reply;
MessageGetSerialFn message_get_reply_serial;
MessageIterInitFn message_iter_init;
MessageIterInitAppendFn message_iter_init_append;
MessageIterGetArgTypeFn message_iter_get_arg_type;
MessageIterGetBasicFn message_iter_get_basic;
MessageIterNextFn message_iter_next;
MessageIterRecurseFn message_iter_recurse;
MessageIterAppendBasicFn message_iter_append_basic;
MessageIterOpenContainerFn message_iter_open_container;
MessageIterCloseContainerFn message_iter_close_container;

<* libdbus-1 was not found, or misses a required function. *>
excuse LIBDBUS_NOT_FOUND, LIBDBUS_INCOMPLETE;

DylibHandle g_lib @local;
bool g_loaded @local;

macro void @load_sym(#fn_ptr, ZString name, bool* missing) @local
{
	#fn_ptr = ($Typeof(#fn_ptr))os::dlsym(g_lib, name);
	if (!#fn_ptr) *missing = true;
}

<*
 Open libdbus-1 and resolve every entry point (idempotent); also turns on libdbus's thread support.
 @return? LIBDBUS_NOT_FOUND, LIBDBUS_INCOMPLETE
*>
fn void? load()
{
	if (g_loaded) return;
	if (!g_lib)
	{
		DylibHandle? lib = os::dlopen_any("libdbus-1.so.3", "libdbus-1.so");
		if (catch lib) return LIBDBUS_NOT_FOUND~;
		g_lib = lib;
	}
	bool missing;
	@load_sym(threads_init_default, "dbus_threads_init_default", &missing);
	@load_sym(error_init, "dbus_error_init", &missing);
	@load_sym(error_free, "dbus_error_free", &missing);
	@load_sym(error_is_set, "dbus_error_is_set", &missing);
	@load_sym(connection_open_private, "dbus_connection_open_private", &missing);
	@load_sym(bus_register, "dbus_bus_register", &missing);
	@load_sym(bus_get_unique_name, "dbus_bus_get_unique_name", &missing);
	@load_sym(bus_request_name, "dbus_bus_request_name", &missing);
	@load_sym(bus_add_match, "dbus_bus_add_match", &missing);
	@load_sym(connection_close, "dbus_connection_close", &missing);
	@load_sym(connection_unref, "dbus_connection_unref", &missing);
	@load_sym(connection_flush, "dbus_connection_flush", &missing);
	@load_sym(connection_set_exit_on_disconnect, "dbus_connection_set_exit_on_disconnect", &missing);
	@load_sym(connection_get_unix_fd, "dbus_connection_get_unix_fd", &missing);
	@load_sym(connection_read_write, "dbus_connection_read_write", &missing);
	@load_sym(connection_dispatch, "dbus_connection_dispatch", &missing);
	@load_sym(connection_get_is_connected, "dbus_connection_get_is_connected", &missing);
	@load_sym(connection_send, "dbus_connection_send", &missing);
	@load_sym(connection_send_with_reply, "dbus_connection_send_with_reply", &missing);
	@load_sym(connection_send_with_reply_and_block, "dbus_connection_send_with_reply_and_block", &missing);
	@load_sym(connection_register_fallback, "dbus_connection_register_fallback", &missing);
	@load_sym(connection_register_object_path, "dbus_connection_register_object_path", &missing);
	@load_sym(connection_unregister_object_path, "dbus_connection_unregister_object_path", &missing);
	@load_sym(connection_add_filter, "dbus_connection_add_filter", &missing);
	@load_sym(pending_call_get_completed, "dbus_pending_call_get_completed", &missing);
	@load_sym(pending_call_steal_reply, "dbus_pending_call_steal_reply", &missing);
	@load_sym(pending_call_unref, "dbus_pending_call_unref", &missing);
	@load_sym(pending_call_cancel, "dbus_pending_call_cancel", &missing);
	@load_sym(message_new_method_call, "dbus_message_new_method_call", &missing);
	@load_sym(message_new_method_return, "dbus_message_new_method_return", &missing);
	@load_sym(message_new_error, "dbus_message_new_error", &missing);
	@load_sym(message_new_signal, "dbus_message_new_signal", &missing);
	@load_sym(message_unref, "dbus_message_unref", &missing);
	@load_sym(message_get_type, "dbus_message_get_type", &missing);
	@load_sym(message_get_path, "dbus_message_get_path", &missing);
	@load_sym(message_get_interface, "dbus_message_get_interface", &missing);
	@load_sym(message_get_member, "dbus_message_get_member", &missing);
	@load_sym(message_get_sender, "dbus_message_get_sender", &missing);
	@load_sym(message_get_signature, "dbus_message_get_signature", &missing);
	@load_sym(message_get_error_name, "dbus_message_get_error_name", &missing);
	@load_sym(message_get_no_reply, "dbus_message_get_no_reply", &missing);
	@load_sym(message_get_reply_serial, "dbus_message_get_reply_serial", &missing);
	@load_sym(message_iter_init, "dbus_message_iter_init", &missing);
	@load_sym(message_iter_init_append, "dbus_message_iter_init_append", &missing);
	@load_sym(message_iter_get_arg_type, "dbus_message_iter_get_arg_type", &missing);
	@load_sym(message_iter_get_basic, "dbus_message_iter_get_basic", &missing);
	@load_sym(message_iter_next, "dbus_message_iter_next", &missing);
	@load_sym(message_iter_recurse, "dbus_message_iter_recurse", &missing);
	@load_sym(message_iter_append_basic, "dbus_message_iter_append_basic", &missing);
	@load_sym(message_iter_open_container, "dbus_message_iter_open_container", &missing);
	@load_sym(message_iter_close_container, "dbus_message_iter_close_container", &missing);
	if (missing) return LIBDBUS_INCOMPLETE~;
	threads_init_default();
	g_loaded = true;
}

<* Whether `load` succeeded. *>
fn bool is_loaded() => g_loaded;

// ---------------------------------------------------------------------------------------------------------------------
// Connections

<* Connecting failed. *>
excuse CONNECT_FAILED;

<*
 Open a private connection to the bus at `address` and register it (Hello). The caller closes it with
 `close_connection`. @return? CONNECT_FAILED
*>
fn void*? open_bus(String address)
{
	DBusError err;
	error_init(&err);
	defer error_free(&err);
	void* conn;
	@pool()
	{
		conn = connection_open_private(address.zstr_copy(tmem), &err);
	};
	if (!conn) return CONNECT_FAILED~;
	connection_set_exit_on_disconnect(conn, 0);
	if (!bus_register(conn, &err))
	{
		connection_close(conn);
		connection_unref(conn);
		return CONNECT_FAILED~;
	}
	return conn;
}

<* Close and release a connection made with `open_bus`. *>
fn void close_connection(void* conn)
{
	if (!conn) return;
	connection_close(conn);
	connection_unref(conn);
}

<* The file descriptor of a connection (-1: none). *>
fn CInt unix_fd(void* conn)
{
	CInt fd = -1;
	if (!connection_get_unix_fd(conn, &fd)) return -1;
	return fd;
}

<* Read and write what is available without blocking and dispatch every complete message. False: disconnected. *>
fn bool pump(void* conn)
{
	if (!connection_read_write(conn, 0)) return false;
	while (connection_dispatch(conn) == DISPATCH_DATA_REMAINS) {}
	return connection_get_is_connected(conn) != 0;
}

<* Send `message` and release it. *>
fn void send_and_unref(void* conn, void* message)
{
	if (!message) return;
	connection_send(conn, message, null);
	message_unref(message);
}

<* Send a method call and return its pending reply (null when it could not be sent); releases `message`. *>
fn void* call_async(void* conn, void* message, CInt timeout_ms = TIMEOUT_USE_DEFAULT)
{
	if (!message) return null;
	void* pending;
	if (!connection_send_with_reply(conn, message, &pending, timeout_ms)) pending = null;
	message_unref(message);
	return pending;
}

<* The reply of a completed pending call (null while it is not complete); releases `pending` when complete. *>
fn void* take_reply(void** pending)
{
	if (!*pending || !pending_call_get_completed(*pending)) return null;
	void* reply = pending_call_steal_reply(*pending);
	pending_call_unref(*pending);
	*pending = null;
	return reply;
}

<* Cancel and release a pending call. *>
fn void cancel(void** pending)
{
	if (!*pending) return;
	pending_call_cancel(*pending);
	pending_call_unref(*pending);
	*pending = null;
}

<* A copy of a C string (an empty string for null). *>
fn String to_string(Allocator allocator, ZString s) => s ? s.str_view().copy(allocator) : "".copy(allocator);

<* A view of a C string (an empty string for null). *>
fn String view(ZString s) => s ? s.str_view() : "";

// ---------------------------------------------------------------------------------------------------------------------
// Writing arguments

<* Append a basic value of type `type` (`value` points at it). *>
macro void append(DBusMessageIter* iter, CInt type, value) @local
{
	$Typeof(value) v = value;
	message_iter_append_basic(iter, type, &v);
}

fn void append_byte(DBusMessageIter* iter, char v) => append(iter, TYPE_BYTE, v);
fn void append_bool(DBusMessageIter* iter, bool v) => append(iter, TYPE_BOOLEAN, (DBool)(v ? 1 : 0));
fn void append_int(DBusMessageIter* iter, int v) => append(iter, TYPE_INT32, v);
fn void append_uint(DBusMessageIter* iter, uint v) => append(iter, TYPE_UINT32, v);
fn void append_double(DBusMessageIter* iter, double v) => append(iter, TYPE_DOUBLE, v);

<* Append a string (copied into a NUL-terminated temporary; invalid UTF-8 is replaced by '?'). *>
fn void append_string(DBusMessageIter* iter, String s) => append_text(iter, TYPE_STRING, s);
<* Append an object path. *>
fn void append_path(DBusMessageIter* iter, String s) => append_text(iter, TYPE_OBJECT_PATH, s);

fn void append_text(DBusMessageIter* iter, CInt type, String s) @local
{
	@pool()
	{
		ZString z = sanitize_utf8(s).zstr_copy(tmem);
		message_iter_append_basic(iter, type, &z);
	};
}

<* `s` if it is valid UTF-8 without NUL, else a temporary copy where offending bytes are '?'. libdbus refuses invalid strings. *>
fn String sanitize_utf8(String s) @local
{
	if (is_valid_utf8(s)) return s;
	char[] copy = (char[])s.copy(tmem);
	usz i = 0;
	while (i < copy.len)
	{
		usz len = utf8_len_at(copy, i);
		if (len == 0)
		{
			copy[i] = '?';
			i++;
		}
		else
		{
			i += len;
		}
	}
	return (String)copy;
}

fn bool is_valid_utf8(String s) @local
{
	usz i = 0;
	while (i < s.len)
	{
		usz len = utf8_len_at((char[])s, i);
		if (len == 0) return false;
		i += len;
	}
	return true;
}

<* The length of the valid UTF-8 sequence at `i` (0: invalid or NUL). *>
fn usz utf8_len_at(char[] s, usz i) @local
{
	char c = s[i];
	if (c == 0) return 0;
	if (c < 0x80) return 1;
	usz len;
	uint min;
	uint cp;
	if (c >> 5 == 0b110) { len = 2; min = 0x80; cp = c & 0x1F; }
	else if (c >> 4 == 0b1110) { len = 3; min = 0x800; cp = c & 0x0F; }
	else if (c >> 3 == 0b11110) { len = 4; min = 0x10000; cp = c & 0x07; }
	else { return 0; }
	if (i + len > s.len) return 0;
	for (usz k = 1; k < len; k++)
	{
		char cc = s[i + k];
		if ((cc & 0xC0) != 0x80) return 0;
		cp = (cp << 6) | (cc & 0x3F);
	}
	if (cp < min || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) return 0;
	return len;
}

<* Open a container (`signature`: the contained signature for arrays and variants, empty for structs). *>
fn void open(DBusMessageIter* iter, CInt type, String signature, DBusMessageIter* sub)
{
	@pool()
	{
		message_iter_open_container(iter, type, signature.len ? signature.zstr_copy(tmem) : null, sub);
	};
}

<* Close a container opened with `open`. *>
fn void close(DBusMessageIter* iter, DBusMessageIter* sub) => message_iter_close_container(iter, sub);

<* Append an object reference `(so)`. *>
fn void append_object_ref(DBusMessageIter* iter, String bus_name, String path)
{
	DBusMessageIter s;
	open(iter, TYPE_STRUCT, "", &s);
	append_string(&s, bus_name);
	append_path(&s, path);
	close(iter, &s);
}

// ---------------------------------------------------------------------------------------------------------------------
// Reading arguments

<* An argument is missing or has the wrong type. *>
excuse BAD_ARGUMENT;

<* Read a basic value of the D-Bus type `type` and advance. @return? BAD_ARGUMENT *>
macro read(DBusMessageIter* iter, CInt type, $Type) @local
{
	if (message_iter_get_arg_type(iter) != type) return BAD_ARGUMENT~;
	$Type v;
	message_iter_get_basic(iter, &v);
	message_iter_next(iter);
	return v;
}

<* @return? BAD_ARGUMENT *>
fn int? read_int(DBusMessageIter* iter) => read(iter, TYPE_INT32, int);
<* @return? BAD_ARGUMENT *>
fn uint? read_uint(DBusMessageIter* iter) => read(iter, TYPE_UINT32, uint);
<* @return? BAD_ARGUMENT *>
fn double? read_double(DBusMessageIter* iter) => read(iter, TYPE_DOUBLE, double);
<* @return? BAD_ARGUMENT *>
fn bool? read_bool(DBusMessageIter* iter) => read(iter, TYPE_BOOLEAN, DBool) != 0;
<* A view valid as long as the message. @return? BAD_ARGUMENT *>
fn String? read_string(DBusMessageIter* iter) => view(read(iter, TYPE_STRING, ZString));
<* A view valid as long as the message. @return? BAD_ARGUMENT *>
fn String? read_path(DBusMessageIter* iter) => view(read(iter, TYPE_OBJECT_PATH, ZString));

<* Enter the container at `iter` (of type `type`) into `sub` and advance `iter`. @return? BAD_ARGUMENT *>
fn void? recurse(DBusMessageIter* iter, CInt type, DBusMessageIter* sub)
{
	if (message_iter_get_arg_type(iter) != type) return BAD_ARGUMENT~;
	message_iter_recurse(iter, sub);
	message_iter_next(iter);
}

<* The type of the current argument (TYPE_INVALID at the end). *>
fn CInt arg_type(DBusMessageIter* iter) => message_iter_get_arg_type(iter);
