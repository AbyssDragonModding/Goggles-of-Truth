const std = @import("std");

// Lightweight error context struct
pub const ErrorContext = struct {
    err: anyerror,
    file: []const u8,
    line: u32,
    component: []const u8,
    /// What the code that failed said about it, if anything (a generator's failure message, the path it couldn't
    /// write). "" for none. Not owned: it must outlive the context's use (the error box and the error log copy it).
    detail: []const u8 = "",

    pub inline fn make(err: anyerror, component: []const u8, src: std.builtin.SourceLocation) ErrorContext {
        return .{
            .err = err,
            .file = src.file,
            .line = src.line,
            .component = component,
        };
    }

    /// The same context with `detail` added (see the field).
    pub fn withDetail(context: ErrorContext, detail: []const u8) ErrorContext {
        var with_detail = context;
        with_detail.detail = detail;
        return with_detail;
    }
};

test "a context names where it was made" {
    const context = ErrorContext.make(error.FileNotFound, "Settings", @src()).withDetail("user_settings.toml");
    try std.testing.expectEqual(error.FileNotFound, context.err);
    try std.testing.expect(std.mem.endsWith(u8, context.file, "error_context.zig"));
    try std.testing.expect(context.line > 0);
    try std.testing.expectEqualStrings("Settings", context.component);
    try std.testing.expectEqualStrings("user_settings.toml", context.detail);
}
