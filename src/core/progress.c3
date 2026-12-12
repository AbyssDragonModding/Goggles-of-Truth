// Where the engine reports what it is doing ("Scanning stages: Market (12/40)", warnings...) and why it failed
// (Zig src/core/Progress.zig).
//
// The window passes one that queues the lines for its log; the command-line tool prints them. Failures carry a
// readable message: a function that fails with a reason calls `fail`, which keeps the message and returns the fault,
// and the caller shows `failure_message()`.
//
// Format strings use C3's printf style ("%s", "%d"), where the Zig code used "{s}", "{d}".
module goggles::core::progress;
import std::io;

<* Receives one finished line (no trailing newline). `context` is the Progress's own context pointer. *>
alias ProgressLineWriter = fn void(void* context, String line);

<* The longest line `log` reports; longer lines are cut and end in "...". *>
const usz LOG_LINE_CAPACITY = 4096;
<* The longest failure message kept; longer messages are cut (without "..."). *>
const usz FAILURE_MESSAGE_CAPACITY = 2048;
<* What replaces the end of a line that was too long for `log`. *>
const String CUT_LINE_MARKER = "...";

struct Progress
{
	void* context;
	ProgressLineWriter write_fn;
	<* The message of the last `fail` (only the first `failure_len` bytes count). *>
	char[FAILURE_MESSAGE_CAPACITY] failure;
	usz failure_len;
}

<* A Progress that prints every line to stderr. Zig: `stderrPrinter`. *>
fn Progress stderr_printer()
{
	return { .context = null, .write_fn = &print_line_to_stderr };
}

<* A Progress that drops every line (probing the game data without logging). *>
fn Progress silent()
{
	return { .context = null, .write_fn = &drop_line };
}

fn void print_line_to_stderr(void* context, String line) @private
{
	// why: the line and its newline go out in one write, so lines from different threads don't interleave
	// (Zig's std.debug.print holds a lock for the whole line)
	@pool()
	{
		DString line_with_newline;
		line_with_newline.tinit(line.len + 1);
		line_with_newline.append(line);
		line_with_newline.append('\n');
		// why: like Zig's std.debug.print, a progress line that can't reach stderr is dropped silently; there is
		// nowhere else to report it
		(void)io::stderr().write(line_with_newline.str_view());
		(void)io::stderr().flush();
	};
}

fn void drop_line(void* context, String line) @private
{
}

<* Reports one line. Lines longer than 4 KiB are cut and end in "...". *>
fn void Progress.log(&self, String format, args...) @format(1)
{
	char[LOG_LINE_CAPACITY] line_buffer;
	BoundedFormatResult result = format_bounded(&line_buffer, format, args);
	String line = result.text;
	if (result.ran_out_of_room)
	{
		// the buffer is full: its last bytes become "..."
		line_buffer[LOG_LINE_CAPACITY - CUT_LINE_MARKER.len..] = CUT_LINE_MARKER[..];
		line = (String)line_buffer[..];
	}
	self.write_fn(self.context, line);
}

<*
 Keeps a failure message and returns `failure_fault`, so a caller can write
 `return progress.fail(SOME_FAULT, "...", args)~;`.
*>
fn fault Progress.fail(&self, fault failure_fault, String format, args...) @format(2)
{
	keep_failure_message(self, format, args);
	return failure_fault;
}

<*
 Keeps a failure message without returning a fault.
 The new message may quote the previous one (`failure_message()`): it is formatted aside, then copied in.
*>
fn void Progress.set_failure(&self, String format, args...) @format(1)
{
	keep_failure_message(self, format, args);
}

<* The message of the last `fail`, or "" when no failure was recorded. Zig: `failureMessage`. *>
fn String Progress.failure_message(&self)
{
	return (String)self.failure[:self.failure_len];
}

fn void keep_failure_message(Progress* self, String format, any[] args) @private
{
	char[FAILURE_MESSAGE_CAPACITY] message_buffer;
	BoundedFormatResult result = format_bounded(&message_buffer, format, args);
	// a message too long for the buffer keeps as much as fits, with no "..." (as in Zig)
	self.failure[:result.text.len] = result.text[..];
	self.failure_len = result.text.len;
}

// --------------------------------------------------------------------------------------- bounded formatting

<* What formatting into a fixed buffer wrote, and whether it ran out of room. *>
struct BoundedFormatResult @private
{
	String text;
	bool ran_out_of_room;
}

<* Where `format_bounded`'s formatter writes: the buffer and how much of it is filled. *>
struct BoundedOutput @private
{
	char[] buffer;
	usz written;
}

fn void? write_bounded_character(void* output_data, char character) @private
{
	BoundedOutput* output = output_data;
	if (output.written >= output.buffer.len) return io::BUFFER_EXCEEDED~;
	output.buffer[output.written++] = character;
}

<*
 Formats `format` with `args` into `buffer`. When the text doesn't fit, the buffer holds as much as fits (Zig's
 std.fmt.bufPrint does the same before failing with NoSpaceLeft).
 A broken format string (which Zig rejects at compile time) keeps what was written before the broken part.
*>
fn BoundedFormatResult format_bounded(char[] buffer, String format, any[] args) @private
{
	BoundedOutput output = { .buffer = buffer };
	Formatter formatter;
	formatter.init(&write_bounded_character, &output);
	bool ran_out_of_room = false;
	if (catch formatting_fault = formatter.vprintf(format, args))
	{
		ran_out_of_room = formatting_fault == io::BUFFER_EXCEEDED;
	}
	return { .text = (String)buffer[:output.written], .ran_out_of_room = ran_out_of_room };
}
