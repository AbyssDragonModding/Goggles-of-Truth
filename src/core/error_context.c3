// goggles::core::error_context: where an error happened, for the window's error box (ui/error_box) and the error log
// (core/error_log). Translated from the Zig src/core/error_context.zig.
//
// An ErrorContext names the fault, the source file and line that reported it, the part of the randomizer it came
// from ("Settings", "Seed generation", ...) and, optionally, what the failing code said about it.
module goggles::core::error_context;

<*
 A lightweight description of one error, copied by the error box and the error log.
 None of its strings are owned: they must outlive the context's use.
*>
struct ErrorContext
{
	<* The fault that was raised (Zig's `anyerror`). Printing it with %s gives its name. *>
	fault failure;
	<* The source file that made the context: the file name only (e.g. "app.c3"), see `make`. *>
	String file;
	<* The line in `file` that made the context. *>
	uint line;
	<* The part of the randomizer the error came from, shown to the player (e.g. "Settings"). *>
	String component;
	<*
	 What the code that failed said about it, if anything (a generator's failure message, the path it couldn't write).
	 "" for none. Not owned: it must outlive the context's use (the error box and the error log copy it).
	*>
	String detail;
}

<*
 Makes a context for `failure` in `component`, naming the file and line of the code that calls it (Zig's `@src()`:
 a macro's `$$FILE` and `$$LINE` are the caller's).

 Unlike Zig, which records the path from the source root ("ui/App.zig"), the file is the bare file name
 ("app.c3"): `$$FILEPATH` would put the build machine's folders into every binary.

 @param failure : "the fault being reported"
 @param component : "the part of the randomizer it came from, shown to the player"
*>
macro ErrorContext make(fault failure, String component)
{
	return {
		.failure = failure,
		.file = $$FILE,
		.line = $$LINE,
		.component = component,
		.detail = "",
	};
}

<*
 The same context with `detail` added (see the field).

 @param detail : "what the failing code said about the error; not owned"
*>
fn ErrorContext ErrorContext.with_detail(self, String detail)
{
	ErrorContext context_with_detail = self;
	context_with_detail.detail = detail;
	return context_with_detail;
}
