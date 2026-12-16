// Tests for the JSON reader and writer of goggles::platform::longshot (src/platform/longshot_json.c3), the part of
// Zig's std.json that longshot.zig used. Zig's longshot.zig tested it only through switchModOnInProfile; these cases
// check it against the Zig reference: every input and expected text below was printed by a Zig 0.17.1 harness running
// std.json.parseFromSliceLeaky(std.json.Value, ...) and Stringify.valueAlloc(..., .{ .whitespace = .indent_2 }).
module goggles::tests::platform::longshot_json;
import goggles::platform::longshot;

struct JsonParityCase @local
{
	String input;
	// whether Zig read it
	bool accepted;
	// Zig's indent_2 text of what it read
	String written;
}

const JsonParityCase[] ZIG_JSON_CASES @local = {
	{ "{}", true, "{}" },
	{ "[]", true, "[]" },
	{ " \t\r\n[ ] ", true, "[]" },
	{ "null", true, "null" },
	{ "true", true, "true" },
	{ "false", true, "false" },
	{ "0", true, "0" },
	{ "-0", true, "-0" },
	{ "-0.0", true, "-0" },
	{ "1", true, "1" },
	{ "-1", true, "-1" },
	{ "01", false, "" },
	{ "1.", false, "" },
	{ ".5", false, "" },
	{ "+1", false, "" },
	{ "-", false, "" },
	{ "1e", false, "" },
	{ "1e+", false, "" },
	{ "1E5", true, "100000" },
	{ "1.5e-3", true, "0.0015" },
	{ "9223372036854775807", true, "9223372036854775807" },
	{ "9223372036854775808", true, "9223372036854775808" },
	{ "-9223372036854775808", true, "-9223372036854775808" },
	{ "-9223372036854775809", true, "-9223372036854775809" },
	{ "1e400", true, "1e400" },
	{ "-1e400", true, "-1e400" },
	{ "1e-400", true, "0" },
	{ "0.1", true, "0.1" },
	{ "3.14159", true, "3.14159" },
	{ "123456789012345678.0", true, "123456789012345680" },
	{ "2.5e-10", true, "0.00000000025" },
	{ "1e21", true, "1000000000000000000000" },
	{ "5e-324", true, "0.000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000005" },
	{ "1.7976931348623157e308", true, "179769313486231570000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000" },
	{ "\"a\\u00e9\\ud83d\\ude00\\u0001\\/\\b\\f\\n\\r\\t\\\"\\\\\"", true, "\"a\xc3\xa9\xf0\x9f\x98\x80\\u0001/\\b\\f\\n\\r\\t\\\"\\\\\"" },
	{ "\"\\ud800\"", false, "" },
	{ "\"\\udc00\"", false, "" },
	{ "\"\\ud800\\u0041\"", false, "" },
	{ "\"\\ud800x\"", false, "" },
	{ "\"\\x\"", false, "" },
	{ "\"\\u12G4\"", false, "" },
	{ "\"\xc3\xa9\"", true, "\"\xc3\xa9\"" },
	{ "\"\xc0\x80\"", false, "" },
	{ "\"\xe0\x9f\xbf\"", false, "" },
	{ "\"\xed\xa0\x80\"", false, "" },
	{ "\"\xf4\x90\x80\x80\"", false, "" },
	{ "\"\xf0\x9f\x98\x80\"", true, "\"\xf0\x9f\x98\x80\"" },
	{ "\"\xff\"", false, "" },
	{ "\"\x7f\"", true, "\"\x7f\"" },
	{ "\"a\x01\"", false, "" },
	{ "\"\xc3\"", false, "" },
	{ "{\"a\":1,\"a\":2}", false, "" },
	{ "{\"a\":1,}", false, "" },
	{ "[1,]", false, "" },
	{ "[1 2]", false, "" },
	{ "{\"a\" 1}", false, "" },
	{ "{1:2}", false, "" },
	{ "// c\n{}", false, "" },
	{ "\xef\xbb\xbf{}", false, "" },
	{ "{} x", false, "" },
	{ "", false, "" },
	{ " ", false, "" },
	{ "nul", false, "" },
	{ "truex", false, "" },
	{ "[true1]", false, "" },
	{ "{\"b\":[1,{\"c\":null,\"d\":[]}],\"a\":{\"x\":{}},\"e\":\"\\u0000\"}", true, "{\n  \"b\": [\n    1,\n    {\n      \"c\": null,\n      \"d\": []\n    }\n  ],\n  \"a\": {\n    \"x\": {}\n  },\n  \"e\": \"\\u0000\"\n}" },
	{ "[[[[[]]]]]", true, "[\n  [\n    [\n      [\n        []\n      ]\n    ]\n  ]\n]" },
	{ "[1, 2.0, -3.5e2, 1E2]", true, "[\n  1,\n  2,\n  -350,\n  100\n]" },
	{ "{\"k\":\"v\"}", true, "{\n  \"k\": \"v\"\n}" },
	{ "{\"z\":1,\"y\":2,\"x\":[\"\\u007f\\u0080\"]}", true, "{\n  \"z\": 1,\n  \"y\": 2,\n  \"x\": [\n    \"\x7f\xc2\x80\"\n  ]\n}" },
};

fn void json_reads_and_writes_as_zig_does() @test
{
	foreach (index, parity_case : ZIG_JSON_CASES)
	{
		@pool()
		{
			JsonValue? value = longshot::parse_json(tmem, parity_case.input);
			if (catch value)
			{
				assert(!parity_case.accepted, "case %d: Zig read %s", index, parity_case.input);
				continue;
			}
			assert(parity_case.accepted, "case %d: Zig refused %s", index, parity_case.input);
			String written = longshot::json_indented_text(tmem, value);
			assert(written == parity_case.written, "case %d: wrote %s, Zig %s", index, written, parity_case.written);
		};
	}
}

fn void json_values_keep_their_kinds() @test => @pool()
{
	JsonValue root = longshot::parse_json(tmem, `{"i": 7, "f": 2.5, "big": 9223372036854775808, "s": "x", "n": null}`)!!;
	assert(root.kind == OBJECT && root.object.len() == 5);
	assert(root.object.get("i")!!.kind == INTEGER && root.object.get("i")!!.integer == 7);
	assert(root.object.get("f")!!.kind == FLOAT && root.object.get("f")!!.float_number == 2.5);
	assert(root.object.get("big")!!.kind == NUMBER_STRING && root.object.get("big")!!.string == "9223372036854775808");
	assert(longshot::json_string(root.object, "s")!! == "x");
	// a field that isn't a string, or isn't there
	assert(@catch(longshot::json_string(root.object, "i")) == longshot::JSON_FIELD_MISSING);
	assert(@catch(longshot::json_string(root.object, "missing")) == longshot::JSON_FIELD_MISSING);
	assert(root.object.get("n")!!.kind == NULL);
}

fn void a_field_set_again_keeps_its_place() @test => @pool()
{
	JsonValue root = longshot::parse_json(tmem, `{"a": 1, "b": 2}`)!!;
	root.object.put("a", longshot::json_bool(false));
	root.object.put("c", longshot::json_text("new"));
	assert(longshot::json_indented_text(tmem, root) == "{\n  \"a\": false,\n  \"b\": 2,\n  \"c\": \"new\"\n}");
}

fn void deep_nesting_reads_without_recursion() @test => @pool()
{
	// Zig's reader keeps open containers on a list, not the stack: so does this one
	DString text;
	text.tinit(200_002);
	for (int i = 0; i < 100_000; i++) text.append_char('[');
	for (int i = 0; i < 100_000; i++) text.append_char(']');
	JsonValue root = longshot::parse_json(tmem, text.str_view())!!;
	assert(root.kind == ARRAY && root.array.len() == 1);
}
