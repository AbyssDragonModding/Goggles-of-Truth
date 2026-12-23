#!/bin/sh
# Recompile the egui shaders to SPIR-V (run from this folder). The .spv files are committed
# and embedded by renderer.c3 with $embed (paths are relative to that source file).
GLSLC="${GLSLC:-C:/VulkanSDK/1.4.370.0/Bin/glslc.exe}"
"$GLSLC" -O --target-env=vulkan1.0 egui.vert -o egui.vert.spv &&
"$GLSLC" -O --target-env=vulkan1.0 egui.frag -o egui.frag.spv
