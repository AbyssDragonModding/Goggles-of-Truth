// Tests for goggles::launcher_splash_model (src/launcher_splash_model.c3): the two tests of Zig's
// launcher_splash_model.zig, same cases and expectations, then the models the Zig reference made
// (launcher_splash_model_zig_values.c3): 2028 downloads (every 1/16 MB of 25 MB, sizes without a total, chosen ties
// and edges, 1500 pseudo-random pairs up to 2^64 - 1), every phase with seven lines (a 400-byte one cut at 320 bytes
// without splitting a character), the end with four exit codes, and Zig's {d:.1} of 25 chosen doubles.
module goggles::tests::launcher_splash_model;
import goggles::launcher_splash_model, goggles::launcher_flow;
import goggles::tests::splash_model_zig_values;
import std::io, std::math, std::core::string;

// ------------------------------------------------------------------------------------------------- the Zig tests

fn void the_splash_screen_follows_the_flow() @test
{
	SplashModel model = launcher_splash_model::initial_splash_model();
	model = launcher_splash_model::update_splash(model, launcher_splash_model::phase_changed(DOWNLOADING, "downloading the release..."));
	assert(model.status_line.str_view() == "Downloading the new version...");
	model = launcher_splash_model::update_splash(model, launcher_splash_model::download_advanced(1024 * 1024, 4 * 1024 * 1024));
	assert(math::abs(model.progress - 0.25f) <= 0.001f);
	assert(model.detail_line.str_view() == "1.0 MB of 4.0 MB (25%)");
	model = launcher_splash_model::update_splash(model, launcher_splash_model::phase_changed(INSTALLING, "installing..."));
	assert(model.status_line.str_view() == "Installing...");
	assert(model.progress == 1.0f);
	assert(!model.finished);
	model = launcher_splash_model::update_splash(model, launcher_splash_model::flow_finished(0, false));
	assert(model.finished);
	assert(model.close_after_seconds == launcher_splash_model::CLOSE_DELAY_NORMAL_SECONDS);
}

fn void a_problem_stays_readable() @test
{
	SplashModel model = launcher_splash_model::update_splash(launcher_splash_model::initial_splash_model(),
		launcher_splash_model::flow_finished(1, true));
	assert(model.close_after_seconds == launcher_splash_model::CLOSE_DELAY_PROBLEM_SECONDS);
	assert(model.exit_code == 1);
}

// ---------------------------------------------------------------------------------------------- parity with Zig

<* Zig's @tagName of a phase. *>
fn String phase_tag(Phase phase) @local
{
	switch (phase)
	{
		case CHECKING: return "checking";
		case UP_TO_DATE: return "up_to_date";
		case OFFLINE: return "offline";
		case DOWNLOADING: return "downloading";
		case UNPACKING: return "unpacking";
		case INSTALLING: return "installing";
		case INSTALLED: return "installed";
		case WAITING_FOR_ADMINISTRATOR: return "waiting_for_administrator";
		case PROBLEM: return "problem";
		case STARTING: return "starting";
		case FINISHED: return "finished";
	}
}

<* A model as the harness printed it: phase|status|detail|progress bits|finished|close bits|exit code. *>
fn String model_text(SplashModel model) @local
{
	return string::tformat("%s|%s|%s|%08x|%s|%016x|%d", phase_tag(model.phase), model.status_line.str_view(),
		model.detail_line.str_view(), bitcast(model.progress, uint), model.finished,
		bitcast(model.close_after_seconds, ulong), model.exit_code);
}

fn void assert_same_model(String name, String expected, SplashModel model) @local
{
	String got = model_text(model);
	if (expected == got) return;
	io::eprintfn("%s differs from Zig.\n  Zig: %s\n  C3:  %s", name, expected, got);
	unreachable("a splash model differs from Zig");
}

fn void the_first_model_matches_zig() @test => @pool()
{
	assert_same_model("the first model", splash_model_zig_values::START_MODEL, launcher_splash_model::initial_splash_model());
}

fn void every_download_matches_zig() @test => @pool()
{
	SplashModel before = launcher_splash_model::update_splash(launcher_splash_model::initial_splash_model(),
		launcher_splash_model::phase_changed(DOWNLOADING, "downloading x"));
	foreach (zig_case : splash_model_zig_values::DOWNLOAD_CASES)
	{
		SplashModel model = launcher_splash_model::update_splash(before,
			launcher_splash_model::download_advanced(zig_case.received, zig_case.total));
		assert_same_model(string::tformat("download %d of %d", zig_case.received, zig_case.total), zig_case.model, model);
	}
}

fn void every_phase_matches_zig() @test => @pool()
{
	SplashModel before = launcher_splash_model::update_splash(launcher_splash_model::initial_splash_model(),
		launcher_splash_model::phase_changed(DOWNLOADING, "downloading x"));
	SplashModel middle = launcher_splash_model::update_splash(before, launcher_splash_model::download_advanced(3, 6));
	usz line_count = splash_model_zig_values::PHASE_LINES.len;
	foreach (phase : Phase::values)
	{
		foreach (line_index, line : splash_model_zig_values::PHASE_LINES)
		{
			SplashModel model = launcher_splash_model::update_splash(middle, launcher_splash_model::phase_changed(phase, line));
			assert_same_model(string::tformat("phase %s line %d", phase_tag(phase), line_index),
				splash_model_zig_values::PHASE_MODELS[(usz)phase.ordinal * line_count + (usz)line_index], model);
		}
	}
}

fn void every_end_matches_zig() @test => @pool()
{
	SplashModel before = launcher_splash_model::update_splash(launcher_splash_model::initial_splash_model(),
		launcher_splash_model::phase_changed(DOWNLOADING, "downloading x"));
	SplashModel middle = launcher_splash_model::update_splash(before, launcher_splash_model::download_advanced(3, 6));
	char[4] exit_codes = { 0, 1, 3, 255 };
	usz index = 0;
	foreach (code : exit_codes)
	{
		foreach (attention : (bool[2]){ false, true })
		{
			SplashModel model = launcher_splash_model::update_splash(middle, launcher_splash_model::flow_finished(code, attention));
			assert_same_model(string::tformat("end %d %s", code, attention), splash_model_zig_values::FINISH_MODELS[index++], model);
		}
	}
}

fn void floats_print_as_zig_prints_them() @test => @pool()
{
	// ties C's printf rounds to even, zeros, the smallest and largest doubles
	foreach (zig_case : splash_model_zig_values::FLOAT_CASES)
	{
		DString text = dstring::temp();
		launcher_splash_model::append_zig_f64_decimal(&text, zig_case.value, 1);
		assert(text.str_view() == zig_case.text, "%s printed as %s (Zig: %s)", zig_case.value, text.str_view(), zig_case.text);
	}
}
