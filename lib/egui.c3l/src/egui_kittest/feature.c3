<* Declares the EGUI_KITTEST feature (`-D EGUI_KITTEST` or `"features": ["EGUI_KITTEST"]` enables egui_kittest, the headless test harness; it is never built for wasm32). *>
module egui_kittest_feature;
$featdef EGUI_KITTEST;
<*
 Declares the EGUI_KITTEST_EFRAME feature (Rust: the `eframe` feature of egui_kittest): `HarnessBuilder.build_eframe`,
 `harness::new_eframe` and `Harness.spawn_eframe_app`. Needs the eframe sources (and their window backend).
*>
$featdef EGUI_KITTEST_EFRAME;
