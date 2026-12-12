// Tests for goggles::core::error_context (src/core/error_context.c3), ported from the Zig error_context.zig test.
module goggles::tests::core::error_context;
import goggles::core::error_context;
import std::io;

fn void a_context_names_where_it_was_made() @test
{
	uint line_of_make = $$LINE + 1;
	ErrorContext context = error_context::make(io::FILE_NOT_FOUND, "Settings").with_detail("user_settings.toml");
	assert(context.failure == io::FILE_NOT_FOUND);
	// The macro records the caller's file and line, not error_context.c3's.
	assert(context.file.ends_with("error_context_test.c3"));
	assert(context.line == line_of_make);
	assert(context.component == "Settings");
	assert(context.detail == "user_settings.toml");
}

fn void a_new_context_has_no_detail() @test
{
	ErrorContext context = error_context::make(io::FILE_NOT_FOUND, "Settings");
	assert(context.detail == "");
}

fn void with_detail_leaves_the_original_unchanged() @test
{
	ErrorContext original = error_context::make(io::FILE_NOT_FOUND, "Checklist");
	ErrorContext detailed = original.with_detail("checklist.toml");
	assert(original.detail == "");
	assert(detailed.detail == "checklist.toml");
	assert(detailed.line == original.line);
	assert(detailed.component == "Checklist");
}
