// What the program needs to know about where it runs: the environment variables, the user's folders and the
// program's own folder (Zig src/platform/Env.zig). Passed explicitly to the code that looks for Longshot, emulator
// saves and the settings file.
//
// Names: Zig's `Env` struct is `ProgramEnvironment` here, because `env` is the name of C3's builtin compile-time
// module (`env::WIN32`, `env::DARWIN`, ...). Zig's `std.process.Environ.Map` (the variables the program was started
// with, or a test's own set) is `EnvironmentVariables`. Zig's `Env.fs` field is gone: goggles::core::fs has no `Fs`
// value, its functions are called directly (docs/api/fs.md).
//
// Inside this module `env::` names this module, so OS checks use goggles::platform::host and `@feat(WIN32)`.
module goggles::platform::env;
import std::collections::map, std::core::string, std::os::posix;
import goggles::core::fs, goggles::platform::host;

alias VariableValueByLookupName @private = HashMap{String, String};

<*
 A set of environment variables, name -> value (Zig: std.process.Environ.Map). Names are looked up the way the
 system does: ignoring letter case on Windows (only A-Z/a-z: see docs/api/env.md), exactly elsewhere. Every value is
 copied into the set's allocator and freed with it.
*>
struct EnvironmentVariables
{
	Allocator allocator;
	// Keyed by `lookup_name(name)`; the map copies its keys, the values are allocated here.
	VariableValueByLookupName value_by_lookup_name;
}

<* An empty set of variables (Zig: `Environ.Map.init(allocator)`). Release with `free()`. *>
fn EnvironmentVariables* EnvironmentVariables.init(&self, Allocator allocator)
{
	*self = { .allocator = allocator };
	self.value_by_lookup_name.init(allocator);
	return self;
}

<*
 Sets one variable, copying the name and value (Zig: `Map.put`). A second value for the same name (on Windows: the
 same name in other letter case) replaces the first.
*>
fn void EnvironmentVariables.set(&self, String name, String value)
{
	String value_copy = value.copy(self.allocator);
	@pool()
	{
		String key = lookup_name(tmem, name);
		if (try String* old_value = self.value_by_lookup_name.get_ref(key))
		{
			old_value.free(self.allocator);
			*old_value = value_copy;
			return;
		}
		self.value_by_lookup_name.set(key, value_copy);
	};
}

<* The variable's value, as set (an empty value too); NOT_SET when there is none (Zig: `Map.get`, null). *>
fn String? EnvironmentVariables.get(&self, String name) => @pool()
{
	return self.value_by_lookup_name.get(lookup_name(tmem, name)) ?? NOT_SET~;
}

<* How many variables the set holds. *>
fn sz EnvironmentVariables.count(&self) => self.value_by_lookup_name.len();

<* Releases every name and value (Zig: `Map.deinit`). *>
fn void EnvironmentVariables.free(&self)
{
	self.value_by_lookup_name.@each(; String key, String value)
	{
		value.free(self.allocator);
	};
	self.value_by_lookup_name.free();
}

<*
 The variables this process was started with (Zig: `std.process.Environ.createMap`, which main and the overlay call).
 Windows reads the process environment block (names and values converted from UTF-16 the way Zig does, unpaired
 surrogates kept as WTF-8); elsewhere the C `environ` list. Release with `free()`.
*>
fn EnvironmentVariables process_environment_variables(Allocator allocator)
{
	EnvironmentVariables variables;
	variables.init(allocator);
	read_process_environment_into(&variables);
	return variables;
}

excuse NOT_SET;

<*
 What the program knows about where it runs (Zig: `Env`). Borrows both fields: the variables and the folder text
 must outlive it.
*>
struct ProgramEnvironment
{
	// Zig: `environ`.
	EnvironmentVariables* variables;
	// The folder holding the executable (user_settings.toml and save_backups go here).
	String app_dir;
}

<* An environment variable's value; NOT_SET when it is missing or empty (Zig: `get`, null). *>
fn String? ProgramEnvironment.get(&self, String name)
{
	String value = self.variables.get(name)!;
	if (value.len == 0) return NOT_SET~;
	return value;
}

<* The user's home folder: %USERPROFILE% on Windows, then $HOME, then ".". Borrowed from the variables. *>
fn String ProgramEnvironment.home(&self)
{
	$if host::HOST_SYSTEM == WINDOWS:
		if (try user_profile = self.get("USERPROFILE")) return user_profile;
	$endif
	return self.get("HOME") ?? ".";
}

<* %LOCALAPPDATA% (Windows), or the home's AppData\Local. Zig: `localAppData`. The text is the caller's. *>
fn String ProgramEnvironment.local_app_data(&self, Allocator allocator)
	=> variable_or_home_folder(self, allocator, "LOCALAPPDATA", "AppData", "Local");

<* %APPDATA% (Windows), or the home's AppData\Roaming. Zig: `roamingAppData`. The text is the caller's. *>
fn String ProgramEnvironment.roaming_app_data(&self, Allocator allocator)
	=> variable_or_home_folder(self, allocator, "APPDATA", "AppData", "Roaming");

<* $XDG_DATA_HOME, or ~/.local/share. Zig: `xdgData`. The text is the caller's. *>
fn String ProgramEnvironment.xdg_data(&self, Allocator allocator)
	=> variable_or_home_folder(self, allocator, "XDG_DATA_HOME", ".local", "share");

<* $XDG_CONFIG_HOME, or ~/.config. Zig: `xdgConfig`. The text is the caller's. *>
fn String ProgramEnvironment.xdg_config(&self, Allocator allocator)
	=> variable_or_home_folder(self, allocator, "XDG_CONFIG_HOME", ".config");

<* The variable's value copied, or the home folder joined with `parts_below_home` (all four folder lookups). *>
fn String variable_or_home_folder(ProgramEnvironment* self, Allocator allocator, String variable_name,
	String... parts_below_home) @local
{
	if (try value = self.get(variable_name)) return value.copy(allocator);
	@pool()
	{
		String[] parts = mem::talloc_array(String, parts_below_home.len + 1);
		parts[0] = self.home();
		parts[1..] = parts_below_home[..];
		return fs::join(allocator, ...parts);
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// Name lookup and the process environment, per system
// ---------------------------------------------------------------------------------------------------------------------

<*
 The key a variable name is stored under: on Windows the name with a-z made upper case (Windows ignores case in
 variable names), elsewhere the name itself.
*>
fn String lookup_name(Allocator allocator, String name) @local
{
	$if host::HOST_SYSTEM == WINDOWS:
		String key = name.copy(allocator);
		foreach (&c : key) if (*c >= 'a' && *c <= 'z') *c -= 'a' - 'A';
		return key;
	$else
		return name.copy(allocator);
	$endif
}

extern fn Char16* win32_get_environment_strings() @cname("GetEnvironmentStringsW") @feat(WIN32);
extern fn CInt win32_free_environment_strings(Char16* block) @cname("FreeEnvironmentStringsW") @feat(WIN32);

<*
 Copies the process environment block into `variables` (Zig: `Map.putWindowsBlock`): entries "NAME=value", each ended
 by a 0, the block by an empty entry. A name may start with '=' (Windows keeps per-drive folders as "=C:=C:\...").
*>
fn void read_process_environment_into(EnvironmentVariables* variables) @local @feat(WIN32)
{
	Char16* block = win32_get_environment_strings();
	if (block == null) return;
	defer win32_free_environment_strings(block);
	usz i = 0;
	while (block[i] != 0)
	{
		usz name_start = i;
		if (block[name_start] == '=') i++;
		while (block[i] != 0 && block[i] != '=') i++;
		usz name_end = i;
		if (block[i] == '=') i++;
		usz value_start = i;
		while (block[i] != 0) i++;
		@pool()
		{
			String name = wtf16_to_wtf8(tmem, block[name_start:name_end - name_start]);
			String value = wtf16_to_wtf8(tmem, block[value_start:i - value_start]);
			variables.set(name, value);
		};
		i++;
	}
}

<* Copies the C `environ` list into `variables` (Zig: `Map.putPosixBlock`): each entry "NAME=value". *>
fn void read_process_environment_into(EnvironmentVariables* variables) @local @feat(!WIN32)
{
	if (posix::environ == null) return;
	for (ZString* entry = posix::environ; *entry != null; entry++)
	{
		String text = (*entry).str_view();
		usz name_end = 0;
		while (name_end < text.len && text[name_end] != '=') name_end++;
		String value = name_end < text.len ? text[name_end + 1..] : "";
		variables.set(text[:name_end], value);
	}
}

<*
 UTF-16 text to UTF-8, keeping an unpaired surrogate as its own 3-byte sequence (WTF-8), as Zig's
 `wtf16LeToWtf8Alloc` does, so no variable is lost to a malformed name or value.
*>
fn String wtf16_to_wtf8(Allocator allocator, Char16[] units)
{
	DString text;
	text.init(allocator, units.len + 1);
	for (usz i = 0; i < units.len; i++)
	{
		uint code_point = units[i];
		bool starts_pair = code_point >= 0xD800 && code_point <= 0xDBFF;
		if (starts_pair && i + 1 < units.len && units[i + 1] >= 0xDC00 && units[i + 1] <= 0xDFFF)
		{
			code_point = 0x10000 + ((code_point - 0xD800) << 10) + (units[i + 1] - 0xDC00);
			i++;
		}
		if (code_point < 0x80)
		{
			text.append_char((char)code_point);
		}
		else if (code_point < 0x800)
		{
			text.append_char((char)(0xC0 | (code_point >> 6)));
			text.append_char((char)(0x80 | (code_point & 0x3F)));
		}
		else if (code_point < 0x10000)
		{
			text.append_char((char)(0xE0 | (code_point >> 12)));
			text.append_char((char)(0x80 | ((code_point >> 6) & 0x3F)));
			text.append_char((char)(0x80 | (code_point & 0x3F)));
		}
		else
		{
			text.append_char((char)(0xF0 | (code_point >> 18)));
			text.append_char((char)(0x80 | ((code_point >> 12) & 0x3F)));
			text.append_char((char)(0x80 | ((code_point >> 6) & 0x3F)));
			text.append_char((char)(0x80 | (code_point & 0x3F)));
		}
	}
	return text.str_view();
}
