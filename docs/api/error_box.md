# goggles::ui::error_box (row 112): src/ui/ErrorBox.zig -> src/ui/error_box.c3

The error box (src/ui/pages/error_box.xml, `$embed`ded): the plain-language explanation of an error, what to try, and
the details for a bug report. Imports `raven`, `goggles::core::{error_context, error_messages, error_log}`,
`goggles::version`.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `error_box_xml`, `ok_action`, `copy_action` | `ERROR_BOX_XML`, `OK_ACTION`, `COPY_ACTION` |
| `LogOutcome = union { written: path, not_written }` | `struct LogOutcome { bool was_written; String path; }`; make with `error_box::log_written(path)` or `error_box::LOG_NOT_WRITTEN` |
| `ErrorBoxView` (eight `[:0]const u8`) | `ErrorBoxView` (eight `ZString`, same names) |
| `ErrorBoxView.fromContext(a, title, context, outcome)` | `error_box::error_box_view(Allocator, String title, ErrorContext, LogOutcome) -> ErrorBoxView`; release with `view.free(allocator)` (or use `tmem`) |
| `view.plainText(a) !string.String` | `view.plain_text(Allocator) -> DString` (caller frees) |
| `show(a, window, view)` | `show(Allocator, Window, ErrorBoxView)`; falls back to `raven::message_box` with the plain text |
| `onOk(?Widget)` | `on_ok(Widget)` |
| `onCopyDetails(a, ?Widget) bool` | `on_copy_details(Allocator, Widget) -> bool` |
| `max_detail_length` (private) | `MAX_DETAIL_LENGTH` (2000) |
| (the "couldn't be written" text) | `LOG_NOT_WRITTEN_TEXT` |
| `error.BoxNotMade` | `BOX_NOT_MADE` |

## Differences from Zig

- `error_name` is the fault's short name in Zig's spelling (`error_log::append_zig_error_name`: `io::FILE_NOT_FOUND` ->
  "FileNotFound"), so a fault named after its Zig error shows the same text.
- `location` is `<file>:<line>` from the ErrorContext; ErrorContext's `make` records the bare file name ("app.c3"), not
  Zig's "ui/App.zig" (see docs/api/error_context.md). Given the same context, the texts are byte for byte Zig's.
- Checked against the frozen Zig `fromContext` + `plainText`: 6 errors x 5 details (empty, whitespace, a path with
  spaces and CRLF, 2503 bytes cut to 2000, two lines) x log written / not written, all 60 views and texts identical.
