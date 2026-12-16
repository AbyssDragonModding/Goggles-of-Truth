// The launcher's splash screen as ELM's model, messages and update (the launcher window has the view and the program
// around them). Pure: no Raven and no files here, so `c3c test` checks it on every system.
// Translated from Zig src/launcher_splash_model.zig (release 0.8.9).
module goggles::launcher_splash_model;
import goggles::launcher_flow;
import std::math, std::core::string, libc;

// ---------------------------------------------------------------------------------------------------- the text

<* The longest line of the splash screen, in bytes (longer ones are cut: the window is small). *>
const usz SPLASH_TEXT_CAPACITY = 320;

<* A line of the splash screen, kept in the model itself (Zig: FixedString(320)). *>
struct SplashText
{
	char[SPLASH_TEXT_CAPACITY] bytes;
	usz length;
}

<* As much of `text` as fits, cut back so no UTF-8 character is split. Zig: SplashText.fromTruncate. *>
fn SplashText splash_text(String text)
{
	SplashText result;
	usz length = text.len;
	if (length > SPLASH_TEXT_CAPACITY)
	{
		// Zig's utf8Floor: step back over continuation bytes
		length = SPLASH_TEXT_CAPACITY;
		while (length > 0 && (text[length] & 0xC0) == 0x80) length--;
	}
	result.bytes[:length] = text[:length];
	result.length = length;
	return result;
}

<* `text` when it fits whole, else the empty line (Zig: `SplashText.fmt(...) catch SplashText.init()`). *>
fn SplashText splash_text_if_it_fits(String text) @local
{
	if (text.len > SPLASH_TEXT_CAPACITY) return {};
	return splash_text(text);
}

fn String SplashText.str_view(&self) => (String)self.bytes[:self.length];

// ---------------------------------------------------------------------------------------------------- the model

struct SplashModel
{
	Phase phase;
	SplashText status_line;
	SplashText detail_line;
	// the progress bar, 0..1
	float progress;
	// set once the flow is done: the splash screen closes after `close_after_seconds`
	bool finished;
	double close_after_seconds;
	char exit_code;
}

<* The model before the first message (Zig: `SplashModel{}`). *>
fn SplashModel initial_splash_model()
{
	return { .phase = CHECKING, .status_line = splash_text("Starting...") };
}

enum SplashMessageKind : char
{
	PHASE_CHANGED,
	DOWNLOAD_ADVANCED,
	FLOW_FINISHED,
}

<*
 What the flow reports (Zig: the union SplashMessage): PHASE_CHANGED uses `phase` and `line`, DOWNLOAD_ADVANCED
 `received` and `total`, FLOW_FINISHED `exit_code` and `needs_attention`. Make them with the functions below.
*>
struct SplashMessage
{
	SplashMessageKind kind;
	Phase phase;
	SplashText line;
	ulong received;
	ulong total;
	char exit_code;
	bool needs_attention;
}

<* Zig: `.{ .phase_changed = .{ .phase = phase, .line = SplashText.fromTruncate(line) } }`. *>
fn SplashMessage phase_changed(Phase phase, String line)
{
	return { .kind = PHASE_CHANGED, .phase = phase, .line = splash_text(line) };
}

fn SplashMessage download_advanced(ulong received, ulong total)
{
	return { .kind = DOWNLOAD_ADVANCED, .received = received, .total = total };
}

fn SplashMessage flow_finished(char exit_code, bool needs_attention)
{
	return { .kind = FLOW_FINISHED, .exit_code = exit_code, .needs_attention = needs_attention };
}

<* How long the last line stays readable before the splash screen closes. *>
const double CLOSE_DELAY_NORMAL_SECONDS = 0.8;
const double CLOSE_DELAY_PROBLEM_SECONDS = 6.0;

// --------------------------------------------------------------------------------------------------- the update

<* The next model after `message` (pure: no Raven, no files). *>
fn SplashModel update_splash(SplashModel model, SplashMessage message)
{
	SplashModel next = model;
	switch (message.kind)
	{
		case PHASE_CHANGED:
			next.phase = message.phase;
			next.status_line = capitalized(message.line);
			switch (message.phase)
			{
				// the line names the ZIP and its size; the splash screen says it shorter, the size shows below
				case DOWNLOADING:
					next.status_line = splash_text("Downloading the new version...");
					next.progress = 0;
					next.detail_line = {};
				// the download is whole from here on
				case UNPACKING:
				case INSTALLING:
				case INSTALLED:
					next.progress = 1;
					next.detail_line = {};
				case PROBLEM:
				case OFFLINE:
					next.detail_line = splash_text("Your settings and seeds are safe.");
				case WAITING_FOR_ADMINISTRATOR:
					next.detail_line = splash_text("Answer the system's prompt to continue.");
				case CHECKING:
				case UP_TO_DATE:
				case STARTING:
				case FINISHED:
					next.detail_line = {};
			}
		case DOWNLOAD_ADVANCED:
			@pool()
			{
				if (message.total > 0)
				{
					double fraction = (double)message.received / (double)message.total;
					next.progress = (float)min(1.0, fraction);
					DString detail = dstring::temp_with_capacity(64);
					append_zig_f64_decimal(&detail, megabytes(message.received), 1);
					detail.append(" MB of ");
					append_zig_f64_decimal(&detail, megabytes(message.total), 1);
					detail.appendf(" MB (%d%%)", (uint)math::round(fraction * 100.0));
					next.detail_line = splash_text_if_it_fits(detail.str_view());
				}
				else
				{
					DString detail = dstring::temp_with_capacity(32);
					append_zig_f64_decimal(&detail, megabytes(message.received), 1);
					detail.append(" MB");
					next.detail_line = splash_text_if_it_fits(detail.str_view());
				}
			};
		case FLOW_FINISHED:
			next.finished = true;
			next.exit_code = message.exit_code;
			next.close_after_seconds = message.needs_attention ? CLOSE_DELAY_PROBLEM_SECONDS : CLOSE_DELAY_NORMAL_SECONDS;
	}
	return next;
}

fn double megabytes(ulong bytes) @local => (double)bytes / (1024.0 * 1024.0);

<* `line` with its first letter in capitals (the updater's lines start in lower case: "downloading ..."). *>
fn SplashText capitalized(SplashText line) @local
{
	SplashText result = line;
	if (result.length > 0 && result.bytes[0] >= 'a' && result.bytes[0] <= 'z') result.bytes[0] -= 'a' - 'A';
	return result;
}

// ------------------------------------------------------------------------------------------ Zig's float printing

<*
 A finite f64 as Zig's `{d:.N}` (`precision` = N) or `{d}` (`precision` < 0) prints it (std.fmt.float, Zig 0.17.1):
 the shortest digits that read back as the same f64 (Ryu), then, with a precision, those digits rounded at that
 decimal place by looking at the one digit after it only (5 and up rounds up), in plain decimal notation padded with
 zeros to the precision. Not C's printf: 1.25 prints "1.3" (C rounds the tie to even, "1.2"), and 0.15 (0.1499999...)
 prints "0.2", since its shortest digits are 15. "-0" keeps its sign. The f64 twin of overlay_settings'
 append_zig_f32_decimal (public for the tests).

 The shortest digits: the first count from 1 to 17 whose correctly rounded "%.*e" reads back as the same f64, which is
 the shortest form Ryu finds and the closest of that length.
*>
fn void append_zig_f64_decimal(DString* out, double value, int precision)
{
	bool negative = bitcast(value, ulong) >> 63 != 0;
	// the shortest digits as mantissa * 10^exponent (Zig's FloatDecimal)
	ulong mantissa = 0;
	long exponent = 0;
	if (value != 0)
	{
		char[48] scientific_buffer;
		ZString scientific;
		for (CInt significant_digits = 1; significant_digits <= 17; significant_digits++)
		{
			libc::snprintf(&scientific_buffer, scientific_buffer.len, "%.*e", significant_digits - 1, value);
			scientific = (ZString)&scientific_buffer;
			if (libc::strtod(scientific, null) == value) break;
		}
		String scientific_text = scientific.str_view();
		usz index = scientific_text[0] == '-' ? 1 : 0;
		long digit_count = 0;
		while (scientific_text[index] != 'e')
		{
			if (scientific_text[index] != '.')
			{
				mantissa = mantissa * 10 + (ulong)(scientific_text[index] - '0');
				digit_count++;
			}
			index++;
		}
		index++;
		bool negative_exponent = scientific_text[index] == '-';
		index++;
		long written_exponent = 0;
		while (index < scientific_text.len) written_exponent = written_exponent * 10 + (long)(scientific_text[index++] - '0');
		if (negative_exponent) written_exponent = -written_exponent;
		// d.ddd e X is dddd * 10^(X - (count - 1)); Ryu strips the trailing zeros
		exponent = written_exponent - (digit_count - 1);
		while (mantissa != 0 && mantissa % 10 == 0)
		{
			mantissa /= 10;
			exponent++;
		}
	}

	// Zig's `round` (mode .decimal)
	if (precision >= 0)
	{
		long digit_length = decimal_length(mantissa);
		long round_digit = 0;
		if (exponent > 0)
		{
			round_digit = (digit_length - 1) + precision + exponent;
		}
		else
		{
			long min_exp_required = -exponent;
			if (precision + digit_length > min_exp_required) round_digit = precision + digit_length - min_exp_required;
		}
		if (round_digit < digit_length)
		{
			for (long i = round_digit + 1; i < digit_length; i++)
			{
				mantissa /= 10;
				exponent++;
			}
			if (mantissa % 10 >= 5)
			{
				mantissa /= 10;
				mantissa++;
				exponent++;
				// e.g. 9999 -> 10000 (Zig's isPowerOf10 is true only for 0, so this never fires; kept as written)
				if (is_zig_power_of_ten(mantissa))
				{
					mantissa /= 10;
					exponent++;
				}
			}
		}
	}

	// Zig's `formatDecimal`
	char[24] digits;
	long digit_length = decimal_length(mantissa);
	ulong remaining = mantissa;
	for (long i = digit_length - 1; i >= 0; i--)
	{
		digits[i] = (char)('0' + remaining % 10);
		remaining /= 10;
	}
	if (negative) out.append_char('-');
	long point_offset = exponent + digit_length;
	if (point_offset <= 0)
	{
		// 0.000001234
		out.append("0.");
		long written_after_point = -point_offset + digit_length;
		for (long i = 0; i < -point_offset; i++) out.append_char('0');
		out.append((String)digits[:digit_length]);
		if (precision >= 0)
		{
			if (precision > written_after_point)
			{
				for (long i = written_after_point; i < precision; i++) out.append_char('0');
			}
			else
			{
				// Zig moves its end back to the precision (dropping digits past it, and the point for precision 0)
				out.chop((usz)((long)out.len() - (written_after_point - precision) - (precision == 0 ? 1 : 0)));
			}
		}
	}
	else if (point_offset >= digit_length)
	{
		// 123456000
		out.append((String)digits[:digit_length]);
		for (long i = digit_length; i < point_offset; i++) out.append_char('0');
		if (precision > 0)
		{
			out.append_char('.');
			for (long i = 0; i < precision; i++) out.append_char('0');
		}
	}
	else
	{
		// 12345.6789
		out.append((String)digits[:point_offset]);
		out.append_char('.');
		out.append((String)digits[point_offset:digit_length - point_offset]);
		if (precision >= 0)
		{
			long written_after_point = digit_length - point_offset;
			if (precision > written_after_point)
			{
				for (long i = written_after_point; i < precision; i++) out.append_char('0');
			}
			else
			{
				out.chop((usz)((long)out.len() - (written_after_point - precision) - (precision == 0 ? 1 : 0)));
			}
		}
	}
}

fn long decimal_length(ulong value) @local
{
	long length = 1;
	while (value >= 10)
	{
		value /= 10;
		length++;
	}
	return length;
}

<* Zig's float.isPowerOf10 as written: true only for 0 (see append_zig_f64_decimal). *>
fn bool is_zig_power_of_ten(ulong value) @local
{
	while (value != 0)
	{
		if (value % 10 != 0) return false;
		value /= 10;
	}
	return true;
}
