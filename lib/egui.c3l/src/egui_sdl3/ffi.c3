<*
 SDL3 functions that the vendor sdl3.c3l binding does not declare (SDL_vulkan.h, SDL_metal.h).
 Vulkan handles are opaque here (VkInstance = void*, VkSurfaceKHR = ulong) so this module does
 not depend on any Vulkan binding.
*>
module egui_sdl3::ffi @feat(EGUI_SDL3);
import sdl3;

<* SDL_Vulkan_GetInstanceExtensions: the instance extensions SDL needs to create surfaces (owned by SDL). *>
extern fn ZString* vulkan_get_instance_extensions(uint* count) @cname("SDL_Vulkan_GetInstanceExtensions");
<* SDL_Vulkan_CreateSurface: create a VkSurfaceKHR for `window` (needs SDL_WINDOW_VULKAN). *>
extern fn bool vulkan_create_surface(SdlWindow* window, void* instance, void* allocator, ulong* surface) @cname("SDL_Vulkan_CreateSurface");
<* SDL_Vulkan_DestroySurface. *>
extern fn void vulkan_destroy_surface(void* instance, ulong surface, void* allocator) @cname("SDL_Vulkan_DestroySurface");
<* SDL_Vulkan_GetVkGetInstanceProcAddr: the loader's vkGetInstanceProcAddr (after SDL loaded Vulkan). *>
extern fn void* vulkan_get_vk_get_instance_proc_addr() @cname("SDL_Vulkan_GetVkGetInstanceProcAddr");
<* SDL_Metal_CreateView: a Metal-backed NSView/UIView inside the window (macOS / iOS). *>
extern fn void* metal_create_view(SdlWindow* window) @cname("SDL_Metal_CreateView");
<* SDL_Metal_DestroyView. *>
extern fn void metal_destroy_view(void* view) @cname("SDL_Metal_DestroyView");
<* SDL_Metal_GetLayer: the CAMetalLayer of a view made by metal_create_view. *>
extern fn void* metal_get_layer(void* view) @cname("SDL_Metal_GetLayer");
