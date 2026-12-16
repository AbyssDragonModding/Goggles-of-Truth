// goggles::platform: the operating system and the emulators (mods folders, saves, Longshot, updates, elevation).
// OS-specific code (@if(env::WIN32) and so on) stays inside this area.
// From the Zig src/platform/: src/platform/saves.zig becomes src/platform/saves.c3, module goggles::platform::saves.
module goggles::platform;
