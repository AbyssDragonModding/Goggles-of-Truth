<*
 The operating system egui runs on (egui/src/os.rs). Used e.g. to show Cmd instead of Ctrl on Mac.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* An `enum` of common operating systems. Rust: `egui::os::OperatingSystem`. *>
enum OperatingSystem : char
{
	<* Unknown OS - could be wasm. *>
	UNKNOWN,
	<* Android OS. *>
	ANDROID,
	<* Apple iPhone OS. *>
	IOS,
	<* Linux or Unix other than Android. *>
	NIX,
	<* macOS. *>
	MAC,
	<* Windows. *>
	WINDOWS,
}

<* Are we either macOS or iOS? Rust: `OperatingSystem::is_mac`. *>
fn bool OperatingSystem.is_mac(self) => self == MAC || self == IOS;

<* Constructors of `OperatingSystem` (Rust: `OperatingSystem::...`). *>
module egui::operating_system;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* The OS this program is compiled for. Rust: `OperatingSystem::from_target_os`. *>
fn OperatingSystem from_target_os()
{
	$switch:
		$case env::WASM: return UNKNOWN;
		$case env::ANDROID: return ANDROID;
		$case env::DARWIN: return env::OS_TYPE == IOS ? OperatingSystem.IOS : OperatingSystem.MAC;
		$case env::WIN32: return WINDOWS;
		$case env::LINUX || env::BSD_FAMILY: return NIX;
		$default: return UNKNOWN;
	$endswitch
}

<* The default: `from_target_os`. Rust: `OperatingSystem::default`. *>
fn OperatingSystem default_() => from_target_os();

<* Guess the OS from the user-agent of a browser. Rust: `OperatingSystem::from_user_agent`. *>
fn OperatingSystem from_user_agent(String user_agent)
{
	if (user_agent.contains("Android")) return ANDROID;
	if (user_agent.contains("like Mac")) return IOS;
	if (user_agent.contains("Win")) return WINDOWS;
	if (user_agent.contains("Mac")) return MAC;
	if (user_agent.contains("Linux") || user_agent.contains("X11") || user_agent.contains("Unix")) return NIX;
	return UNKNOWN;
}

module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<*
 What operating system are we running on? (default: the compile target). Rust: `Context::os`.

 When compiling natively, this is figured out from the target OS.

 For web, this can be figured out from the user-agent,
 and is done so by `eframe`.
*>
fn OperatingSystem Context.os(&self) => self.os_;
<*
 Set the operating system we are running on. Rust: `Context::set_os`.

 If you are writing wasm-based integration for egui you
 may want to set this based on e.g. the user-agent.
*>
fn void Context.set_os(&self, OperatingSystem os) => self.os_ = os;
