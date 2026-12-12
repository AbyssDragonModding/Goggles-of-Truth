// Tests for the window program's entry (src/main.c3, module goggles). Zig's main.zig has no tests; the texts are its own.
module goggles::tests::main;
import goggles, goggles::core::fs, std::core::string;


fn void bundle_folder_is_next_to_the_app() @test
{
	String inside = "/Applications/Goggles of Truth Randomizer.app/Contents/MacOS";
	assert(goggles::bundle_folder_for(POSIX, inside, true) == "/Applications");
	assert(goggles::bundle_folder_for(POSIX, inside, false) == inside);
	assert(goggles::bundle_folder_for(POSIX, "/opt/goggles", true) == "/opt/goggles");
	assert(goggles::bundle_folder_for(POSIX, "/x/Goggles.app/Other/MacOS", true) == "/x/Goggles.app/Other/MacOS");
	assert(goggles::bundle_folder_for(POSIX, "/x/NotABundle/Contents/MacOS", true) == "/x/NotABundle/Contents/MacOS");
}

fn void start_failure_text_says_where_the_details_went() @test => @pool()
{
	assert(goggles::failure_text(tmem, "Raven could not start.", true, "C:\\g\\logs\\goggles_error_log.txt")
		== "The randomizer couldn't open:\nRaven could not start.\n\nThe details were saved to:\nC:\\g\\logs\\goggles_error_log.txt");
	assert(goggles::failure_text(tmem, "x", false, "L")
		== "The randomizer couldn't open:\nx\n\nThe details couldn't be saved to the error log:\nL");
	assert(string::tformat(goggles::CRASH_TEXT_FORMAT, "R")
		== "The randomizer crashed and has to close.\n\nA crash report was saved to:\nR\n\nPlease attach it to your bug report.");
}
