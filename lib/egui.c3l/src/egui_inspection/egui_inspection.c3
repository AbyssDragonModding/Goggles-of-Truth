<*
 egui_inspection: inspection for egui apps (Rust: crate `egui_inspection`, its README is the crate doc).

 `egui_inspection` defines a wire protocol and an `egui::Plugin` (`InspectionPlugin`) that
 serves it. An external inspector — such as the `egui_mcp` MCP server — connects and can:

 - read the app's **AccessKit tree** (`GET_TREE`),
 - inject **input events** (`APPLY_EVENTS` — clicks, typing, scrolling, …),
 - capture a **screenshot** on request (`GET_SCREENSHOT`),
 - resize the window (`RESIZE`).

 The protocol is strictly request → response, which maps cleanly onto both a TCP socket and a
 unary RPC (so the same machinery can be tunnelled over another transport).

 Screenshots need a visible window. Reading the tree and injecting input work even while
 the app is in the background, but capturing a screenshot requires a rendered frame — which
 the OS won't produce for a fully-occluded or minimized window. Bring the window to the foreground to capture it;
 the `GET_SCREENSHOT` request times out otherwise.

 Enabling it in an app: set the `EGUI_INSPECTION` env var at runtime and call `attach_from_env`. It's either
 truthy, falsy, or a bind address:

 ```sh
 EGUI_INSPECTION=1 ./my_app            # binds 127.0.0.1:5719
 EGUI_INSPECTION=0.0.0.0:5719 ./my_app # reachable across devices
 ```

 When the variable is unset or falsy (`0` / `false`), inspection is completely off (production-safe).

 Binding a non-loopback address exposes full control of the app — and its screenshots —
 to anyone who can reach the port, with **no authentication**. A warning is logged when you
 do so. Prefer loopback + an SSH tunnel for remote debugging.

 Using the plugin directly:

 ```c3
 ctx.add_plugin(inspection_plugin::new("my app"));
 egui_inspection::serve(&ctx, "127.0.0.1:5719")!!;
 ```
*>
module egui_inspection;
import std::os::env, std::io;

<*
 The single environment variable that controls inspection.

 Interpreted by `bind_addr_from_env`: falsy (unset / empty / `0` / `false`) disables it;
 truthy (`1` / `true`) enables it on `DEFAULT_INSPECTION_ADDR`; anything else is taken as
 a `host:port` bind address (e.g. `0.0.0.0:5719` to expose it across the network).
*>
const String INSPECTION_ENV_VAR = "EGUI_INSPECTION";

<*
 Default bind address used when `INSPECTION_ENV_VAR` is just truthy.

 Loopback only, on a fixed well-known port. The `egui_mcp` server defaults its `attach` to
 this same port.
*>
const String DEFAULT_INSPECTION_ADDR = "127.0.0.1:5719";

<* `bind_addr_from_env`: inspection is disabled (Rust returns `None`). *>
excuse INSPECTION_DISABLED;

<*
 Interpret a value of `INSPECTION_ENV_VAR` (the part of `bind_addr_from_env` after reading the variable).
 @return? INSPECTION_DISABLED
*>
fn String? bind_addr_from_value(String value)
{
	String v = value.trim();
	if (v == "" || v == "0" || v.compare_to_ignore_case("false") == 0) return INSPECTION_DISABLED~;
	if (v == "1" || v.compare_to_ignore_case("true") == 0) return DEFAULT_INSPECTION_ADDR;
	return v;
}

<*
 Resolve the bind address from `INSPECTION_ENV_VAR`, failing with `INSPECTION_DISABLED` when inspection is
 disabled (Rust returns `None`). Used by `attach_from_env`. The address is allocated with `allocator`.
 Rust: `bind_addr_from_env`.
 @return? INSPECTION_DISABLED
*>
fn String? bind_addr_from_env(Allocator allocator = mem)
{
	String? value = env::tget_var(INSPECTION_ENV_VAR);
	if (catch value) return INSPECTION_DISABLED~;
	return bind_addr_from_value(value)!.copy(allocator);
}
