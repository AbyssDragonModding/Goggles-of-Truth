// What the Zig reference's launcher_window.zig did (its mailbox, runFlowOnWorker and theme lookup, run on the
// reference's launcher_flow.zig with fake updater/elevation modules): written by launcher_window-parity-harness.zig
// (session notes). Do not edit by hand.
module goggles::tests::launcher_window_zig_values;

struct ThemeCase
{
	String text;
	usz index;
}

const ThemeCase[] THEME_CASES = {
	{ "", 0 },
	{ "[app]\ntheme = \"goggles_of_truth\"\n", 0 },
	{ "[app]\ntheme = \"macos_dark\"\n", 9 },
	{ "[app]\ntheme = \"raven_light\"\n", 2 },
	{ "[app]\ntheme = \"Raven_dark\"\n", 0 },
	{ "[app]\ntheme = \"raven_light \"\n", 0 },
	{ "[app]\ntheme = \"\"\n", 0 },
	{ "[app]\ntheme = 3\n", 0 },
	{ "[app]\ntheme = [\"raven_light\"]\n", 0 },
	{ "[app]\ntheme = true\n", 0 },
	{ "theme = \"raven_light\"\n", 0 },
	{ "[other]\ntheme = \"raven_light\"\n", 0 },
	{ "[app]\nlanguage = \"en\"\n", 0 },
	{ "[app]\ntheme = \"raven_light\"\ntheme = \"macos_dark\"\n", 2 },
	{ "[app]\ntheme = \"raven_light\"\n[app]\ntheme = \"macos_dark\"\n", 2 },
	{ "[app]\ntheme = 'native_light'\n", 16 },
	{ "[app]\x0d\ntheme = \"windows_dark\"\x0d\n", 7 },
	{ "[app]\ntheme = \"raven_light\n", 0 },
	{ "[app\ntheme = \"raven_light\"\n", 0 },
	{ "this is not toml\n[app]\ntheme = \"raven_light\"\n", 0 },
	{ "# comment\n[general]\nseed = 5\n\n[app]\n  theme   =   \"gnome_dark\"   # mine\n", 13 },
};

struct VersionLabelCase
{
	String installed;
	String label;
}

const VersionLabelCase[] VERSION_LABEL_CASES = {
	{ "", "version " },
	{ "0", "version 0" },
	{ "01234", "version 01234" },
	{ "012345678901", "version 012345678901" },
	{ "0123456789012345678901234567890123456789012345678901234", "version 0123456789012345678901234567890123456789012345678901234" },
	{ "01234567890123456789012345678901234567890123456789012345", "" },
	{ "012345678901234567890123456789012345678901234567890123456", "" },
	{ "012345678901234567890123456789012345678901234567890123456789012", "" },
	{ "0123456789012345678901234567890123456789012345678901234567890123", "" },
	{ "0123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789", "" },
};

struct LabelCase
{
	String line;
	String status;
	String detail;
}

const LabelCase[] LABEL_CASES = {
	{ "", "", "Your settings and seeds are safe." },
	{ "", "", "" },
	{ "a", "A", "Your settings and seeds are safe." },
	{ "a", "A", "" },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdef", "Abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdef", "Your settings and seeds are safe." },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdef", "Abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdef", "" },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefg", "Abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefg", "Your settings and seeds are safe." },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefg", "Abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefg", "" },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefgh", "", "Your settings and seeds are safe." },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefgh", "", "" },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghi", "", "Your settings and seeds are safe." },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghi", "", "" },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdef\xc3\xa9i", "", "Your settings and seeds are safe." },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdef\xc3\xa9i", "", "" },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghij", "", "Your settings and seeds are safe." },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghij", "", "" },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdef\xc3\xa9ijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghij", "", "Your settings and seeds are safe." },
	{ "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdef\xc3\xa9ijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghij", "", "" },
};

struct MailboxCase
{
	String script;
	String taken;
}

const MailboxCase[] MAILBOX_CASES = {
	{ "T", "--\n" },
	{ "PT", "phase checking line\n--\n" },
	{ "DDDT", "download 3/100\n--\n" },
	{ "PDDDPDDFT", "phase checking line\ndownload 4/100\nphase checking line\ndownload 7/100\nfinished 8 true\n--\n" },
	{ "DTDT", "download 1/100\n--\ndownload 3/100\n--\n" },
	{ "DDTDDPDT", "download 2/100\n--\ndownload 5/100\nphase checking line\ndownload 7/100\n--\n" },
	{ "FDDT", "finished 1 false\ndownload 3/100\n--\n" },
	{ "PPPDPDDDDDDDDDDFFDDT", "phase checking line\nphase checking line\nphase checking line\ndownload 4/100\nphase checking line\ndownload 15/100\nfinished 16 true\nfinished 17 false\ndownload 19/100\n--\n" },
	{ "DDDDPT", "download 4/100\nphase checking line\n--\n" },
};

enum WorkerFind { NONE, NETWORK, BAD, INSTALL, RELEASE }
enum WorkerInstall { OK, NETWORK, BAD, INSTALL }

struct WorkerCase
{
	String name;
	String[] arguments;
	WorkerFind find;
	WorkerInstall install;
	bool debug;
	bool missing_window;
	String messages;
}

const WorkerCase[] WORKER_CASES = {
	{ "WINDOW_COMMAND_LINE_ONLY", {  }, NONE, OK, false, false, "phase checking Checking for a newer version...\nphase up_to_date You have the newest version (0.8.9).\nphase finished This download of the randomizer is the command-line tool only (goggles_cli): run it from a terminal.\nfinished 1 true\nexit 1\n" },
	{ "WINDOW_MISSING", {  }, NONE, OK, false, true, "phase checking Checking for a newer version...\nphase up_to_date You have the newest version (0.8.9).\nphase problem The randomizer isn't next to the launcher (C:\\nowhere\\Goggles\\goggles_of_truth_rando.exe is missing). Download it again from https://github.com/AbyssDragonModding/Goggles-of-Truth/releases\nfinished 1 true\nexit 1\n" },
	{ "NO_LAUNCH", { "--no-launch" }, NONE, OK, false, false, "phase checking Checking for a newer version...\nphase up_to_date You have the newest version (0.8.9).\nfinished 0 false\nexit 0\n" },
	{ "CHECK_ONLY_NEWER", { "--check-only" }, RELEASE, OK, false, false, "phase checking Checking for a newer version...\nphase checking Version 9.9.9 is out (you have 0.8.9).\nfinished 0 false\nexit 0\n" },
	{ "INSTALL_ONLY_NOTHING_NEWER", { "--install-only" }, NONE, OK, false, false, "phase checking Checking for a newer version...\nphase up_to_date You have the newest version (0.8.9).\nfinished 3 false\nexit 3\n" },
	{ "INSTALL_ONLY_INSTALLED", { "--install-only" }, RELEASE, OK, false, false, "phase checking Checking for a newer version...\nphase checking Version 9.9.9 is out (you have 0.8.9).\nphase downloading downloading Goggles-of-Truth-9.9.9-windows-x64.zip (4 KB)...\ndownload 4096/4096\nphase unpacking unpacking...\nphase installing installing...\nphase installing kept 3 files of yours\nphase installing no prefix: downloading again\nphase installed version 9.9.9 installed.\nphase installed Version 9.9.9 installed.\nfinished 0 false\nexit 0\n" },
	{ "INSTALL_ONLY_NETWORK", { "--install-only" }, RELEASE, NETWORK, false, false, "phase checking Checking for a newer version...\nphase checking Version 9.9.9 is out (you have 0.8.9).\nphase downloading downloading Goggles-of-Truth-9.9.9-windows-x64.zip (4 KB)...\ndownload 4096/4096\nphase problem The update couldn't be installed: the download failed or stopped early (no internet connection?). Nothing was changed.\nfinished 1 true\nexit 1\n" },
	{ "NO_LAUNCH_INSTALLED", { "--no-launch" }, RELEASE, OK, false, false, "phase checking Checking for a newer version...\nphase checking Version 9.9.9 is out (you have 0.8.9).\nphase downloading downloading Goggles-of-Truth-9.9.9-windows-x64.zip (4 KB)...\ndownload 4096/4096\nphase unpacking unpacking...\nphase installing installing...\nphase installing kept 3 files of yours\nphase installing no prefix: downloading again\nphase installed version 9.9.9 installed.\nphase installed Version 9.9.9 installed.\nfinished 0 false\nexit 0\n" },
	{ "OFFLINE_WINDOW", {  }, NETWORK, OK, false, true, "phase checking Checking for a newer version...\nphase offline GitHub couldn't be reached (no internet connection?). Starting the version you have.\nphase problem The randomizer isn't next to the launcher (C:\\nowhere\\Goggles\\goggles_of_truth_rando.exe is missing). Download it again from https://github.com/AbyssDragonModding/Goggles-of-Truth/releases\nfinished 1 true\nexit 1\n" },
	{ "BAD_RELEASE", { "--no-launch" }, BAD, OK, false, false, "phase checking Checking for a newer version...\nphase offline GitHub's answer wasn't what a release looks like.\nfinished 0 false\nexit 0\n" },
	{ "DEBUG_GUARD", { "--no-launch" }, RELEASE, OK, true, false, "phase checking Checking for a newer version...\nphase checking Version 9.9.9 is out (you have 0.8.9).\nphase up_to_date Version 9.9.9 is out. This is a debug build made from source, so it doesn't update itself.\nfinished 0 false\nexit 0\n" },
	{ "PRETEND_INSTALL_FAILS", { "--pretend-version", "0.8.0" }, RELEASE, INSTALL, false, true, "phase checking Checking for a newer version...\nphase checking Version 9.9.9 is out (you have 0.8.0).\nphase downloading downloading Goggles-of-Truth-9.9.9-windows-x64.zip (4 KB)...\ndownload 4096/4096\nphase unpacking unpacking...\nphase installing installing...\nphase installing kept 3 files of yours\nphase installing no prefix: downloading again\nphase problem The update couldn't be installed: the files couldn't be replaced (is another copy of the randomizer open?). Nothing was changed. Starting the version you have.\nphase problem The randomizer isn't next to the launcher (C:\\nowhere\\Goggles\\goggles_of_truth_rando.exe is missing). Download it again from https://github.com/AbyssDragonModding/Goggles-of-Truth/releases\nfinished 1 true\nexit 1\n" },
	{ "SIMULATE", { "--simulate" }, NONE, OK, false, false, "phase checking Simulation (nothing is downloaded or changed). Checking for a newer version...\nphase checking Version 0.8.10 is out (you have 0.8.9).\nphase downloading downloading Goggles-of-Truth-0.8.10-windows-x64.zip (4810 KB)...\ndownload 4925481/4925481\nphase unpacking unpacking...\nphase installing installing...\nphase installed Version 0.8.10 installed (simulated: your files weren't changed).\nphase finished Simulation done: the randomizer would open now.\nfinished 0 false\nexit 0\n" },
	{ "SIMULATE_NO_LAUNCH", { "--simulate", "--no-launch", "--pretend-version", "1.2.3-rc.1+b" }, NONE, OK, false, false, "phase checking Simulation (nothing is downloaded or changed). Checking for a newer version...\nphase checking Version 1.2.4 is out (you have 1.2.3-rc.1+b).\nphase downloading downloading Goggles-of-Truth-1.2.4-windows-x64.zip (4810 KB)...\ndownload 4925481/4925481\nphase unpacking unpacking...\nphase installing installing...\nphase installed Version 1.2.4 installed (simulated: your files weren't changed).\nphase finished Simulation done: the randomizer would open now.\nfinished 0 false\nexit 0\n" },
	{ "SIMULATE_INSTALL_ONLY", { "--simulate", "--install-only" }, NONE, OK, false, false, "phase checking Simulation (nothing is downloaded or changed). Checking for a newer version...\nphase checking Version 0.8.10 is out (you have 0.8.9).\nphase downloading downloading Goggles-of-Truth-0.8.10-windows-x64.zip (4810 KB)...\ndownload 4925481/4925481\nphase unpacking unpacking...\nphase installing installing...\nphase installed Version 0.8.10 installed (simulated: your files weren't changed).\nfinished 0 false\nexit 0\n" },
};
