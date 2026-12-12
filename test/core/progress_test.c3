// Tests for goggles::core::progress (src/core/progress.c3). The Zig Progress.zig has no tests of its own; these
// check the behavior the rest of the engine relies on.
module goggles::tests::core::progress;
import goggles::core::progress;

<* Keeps the last line a Progress reported, for the tests. *>
struct RecordedLine
{
	char[8192] text;
	usz length;
	int line_count;
}

fn void record_line(void* context, String line)
{
	RecordedLine* recorded = context;
	recorded.text[:line.len] = line[..];
	recorded.length = line.len;
	recorded.line_count++;
}

fn String RecordedLine.view(&self) => (String)self.text[:self.length];

fn Progress recording_progress(RecordedLine* recorded)
{
	return { .context = recorded, .write_fn = &record_line };
}

fn void log_formats_one_line_and_passes_the_context() @test
{
	RecordedLine recorded;
	Progress reporter = recording_progress(&recorded);
	reporter.log("Scanning stages: %s (%d/%d)", "Market", 12, 40);
	assert(recorded.view() == "Scanning stages: Market (12/40)");
	assert(recorded.line_count == 1);
}

fn void log_cuts_lines_longer_than_4_kib_and_ends_them_in_dots() @test
{
	RecordedLine recorded;
	Progress reporter = recording_progress(&recorded);
	char[5000] long_text;
	long_text[..] = 'a';
	reporter.log("%s", (String)long_text[..]);
	assert(recorded.length == progress::LOG_LINE_CAPACITY);
	String line = recorded.view();
	assert(line[^3..] == "...");
	assert(line[^4] == 'a');
}

fn void log_keeps_a_line_of_exactly_4_kib_whole() @test
{
	RecordedLine recorded;
	Progress reporter = recording_progress(&recorded);
	char[progress::LOG_LINE_CAPACITY] exact_text;
	exact_text[..] = 'b';
	reporter.log("%s", (String)exact_text[..]);
	assert(recorded.length == progress::LOG_LINE_CAPACITY);
	assert(recorded.view()[^1] == 'b');
}

excuse TEST_FAILURE;

fn void? failing_step(Progress* reporter, String file_name)
{
	return reporter.fail(TEST_FAILURE, "%s couldn't be read.", file_name)~;
}

fn void fail_keeps_the_message_and_returns_the_fault() @test
{
	Progress reporter = progress::silent();
	assert(reporter.failure_message() == "");
	if (catch failure = failing_step(&reporter, "Market.bfevfl"))
	{
		assert(failure == TEST_FAILURE);
	}
	else
	{
		assert(false, "failing_step should fail");
	}
	assert(reporter.failure_message() == "Market.bfevfl couldn't be read.");
}

fn void set_failure_may_quote_the_previous_message() @test
{
	Progress reporter = progress::silent();
	reporter.set_failure("first problem");
	reporter.set_failure("Couldn't finish (%s).", reporter.failure_message());
	assert(reporter.failure_message() == "Couldn't finish (first problem).");
}

fn void set_failure_cuts_messages_longer_than_2_kib_without_dots() @test
{
	Progress reporter = progress::silent();
	char[3000] long_text;
	long_text[..] = 'c';
	reporter.set_failure("%s", (String)long_text[..]);
	assert(reporter.failure_message().len == progress::FAILURE_MESSAGE_CAPACITY);
	assert(reporter.failure_message()[^1] == 'c');
}

fn void silent_and_stderr_printer_accept_lines() @test
{
	Progress quiet = progress::silent();
	quiet.log("dropped %d", 1);
	Progress printer = progress::stderr_printer();
	printer.log("progress_test: stderr_printer prints this line");
}
