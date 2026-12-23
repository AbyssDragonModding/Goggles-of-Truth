<*
 Declares the ACCESSKIT_MACOS_LOGIC feature: `-D ACCESSKIT_MACOS_LOGIC` builds the platform-independent part of
 accesskit_macos (role mapping, event generation, text index conversion: node_logic.c3, event_logic.c3,
 text_logic.c3) on any OS, for its unit tests (tests/accesskit_macos_test.c3). macOS builds always include it.
*>
module accesskit_macos_feature;
$featdef ACCESSKIT_MACOS_LOGIC;
