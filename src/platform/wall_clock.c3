// The wall clock, as precise as the operating system keeps it (Zig: `Io.Timestamp.now(.real)`).
//
// AGENTS.md: OS-specific code stays in the platform modules. C3's time::now() is not precise enough for the save
// watchers (goggles::platform::gamesave, goggles::platform::hardcoresaves): on Windows it reads
// GetSystemTimeAsFileTime, which only moves with the system tick (up to ~16 ms behind), so a file written a moment ago
// looks newer than the clock. Here Windows reads GetSystemTimePreciseAsFileTime, Linux and macOS
// clock_gettime(CLOCK_REALTIME).
module goggles::platform::wall_clock;
import goggles::platform::native_files;
import std::os, libc;

extern fn void win32_get_system_time_precise_as_file_time(Win32_FILETIME* time)
	@cname("GetSystemTimePreciseAsFileTime") @feat(WIN32);

<*
 Nanoseconds since 1970-01-01 UTC, as precise as the system keeps them: what the save watchers' `look` takes as
 `now_nanoseconds`, comparable with the file times goggles::core::fs reports.
*>
fn int128 now_nanoseconds()
{
	$if env::WIN32:
		Win32_FILETIME now;
		win32_get_system_time_precise_as_file_time(&now);
		return native_files::nanoseconds_from_file_time(now);
	$else
		TimeSpec now;
		// why: CLOCK_REALTIME with a valid pointer cannot fail (EINVAL/EFAULT are the only errors)
		(void)posix::clock_gettime(posix::CLOCK_REALTIME, &now);
		return (int128)now.s * 1_000_000_000 + (int128)now.ns;
	$endif
}
