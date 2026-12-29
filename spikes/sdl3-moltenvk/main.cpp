// SDL3 + MoltenVK static-link smoke test for arm64-apple-ios (Phase 2 spike).
// Original code, MPL-2.0. No game code.
//
// What this proves in CI (compile + link only; CI has no iOS device and
// the simulator cannot run an ios-arm64 binary):
//   - SDL3 3.4.22 builds static for arm64-apple-ios and links.
//   - MoltenVK 1.4.2 iOS static slice (ios-arm64/libMoltenVK.a) links with
//     the Metal/Foundation/QuartzCore/CoreGraphics/IOSurface/UIKit
//     frameworks it needs.
//   - volk (vulkan-sdk-1.4.370.0) + Vulkan-Headers compile against
//     VK_USE_PLATFORM_METAL_EXT and resolve vkCreateMetalSurfaceEXT.
//
// What it does at runtime on a real device (not exercised in CI):
//   SDL video init, window + SDL Metal view, Vulkan instance creation via
//   MoltenVK with VK_EXT_metal_surface + VK_KHR_portability_enumeration,
//   physical-device enumeration, and a geometryShader feature report
//   (expected: absent on Metal — the rect-expansion fix exists for this).
//   Returns 0 on success, distinct non-zero codes per failed step so a
//   future on-device run is diagnosable from the exit code alone.

#define VK_NO_PROTOTYPES
#include <volk.h>

#include <SDL3/SDL.h>
#include <SDL3/SDL_metal.h>
#include <SDL3/SDL_vulkan.h>

#include <cstdio>
#include <cstring>
#include <vector>

namespace {

int fail(int code, const char* what) {
    std::fprintf(stderr, "spike: FAIL(%d): %s (SDL: %s)\n", code, what,
                 SDL_GetError());
    return code;
}

}  // namespace

int main(int argc, char** argv) {
    (void)argc;
    (void)argv;

    if (!SDL_Init(SDL_INIT_VIDEO)) return fail(1, "SDL_Init(VIDEO)");

    SDL_Window* window = SDL_CreateWindow("ColorThatIOS spike", 640, 360,
                                          SDL_WINDOW_METAL | SDL_WINDOW_HIDDEN);
    if (!window) return fail(2, "SDL_CreateWindow(METAL)");

    SDL_MetalView metal_view = SDL_Metal_CreateView(window);
    if (!metal_view) return fail(3, "SDL_Metal_CreateView");
    void* metal_layer = SDL_Metal_GetLayer(metal_view);
    if (!metal_layer) return fail(4, "SDL_Metal_GetLayer");

    // volk loads entry points from the statically linked MoltenVK.
    if (volkInitialize() != VK_SUCCESS) return fail(5, "volkInitialize");

    uint32_t ext_count = 0;
    const char* const* sdl_exts = SDL_Vulkan_GetInstanceExtensions(&ext_count);
    if (!sdl_exts) return fail(6, "SDL_Vulkan_GetInstanceExtensions");

    std::vector<const char*> extensions(sdl_exts, sdl_exts + ext_count);
    bool have_metal_surface = false;
    for (const char* e : extensions)
        if (std::strcmp(e, VK_EXT_METAL_SURFACE_EXTENSION_NAME) == 0)
            have_metal_surface = true;
    if (!have_metal_surface) {
        // SDL may not list it on every platform; request it explicitly —
        // MoltenVK provides it on iOS/macOS.
        extensions.push_back(VK_EXT_METAL_SURFACE_EXTENSION_NAME);
    }
    extensions.push_back(VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME);

    VkApplicationInfo app{};
    app.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
    app.pApplicationName = "ColorThatIOS spike";
    app.apiVersion = VK_API_VERSION_1_1;  // matches Paint Splash baseline

    VkInstanceCreateInfo ici{};
    ici.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
    ici.flags = VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR;
    ici.pApplicationInfo = &app;
    ici.enabledExtensionCount = static_cast<uint32_t>(extensions.size());
    ici.ppEnabledExtensionNames = extensions.data();

    VkInstance instance = VK_NULL_HANDLE;
    if (vkCreateInstance(&ici, nullptr, &instance) != VK_SUCCESS)
        return fail(7, "vkCreateInstance (MoltenVK)");
    volkLoadInstance(instance);

    VkMetalSurfaceCreateInfoEXT sci{};
    sci.sType = VK_STRUCTURE_TYPE_METAL_SURFACE_CREATE_INFO_EXT;
    sci.pLayer = metal_layer;
    VkSurfaceKHR surface = VK_NULL_HANDLE;
    if (vkCreateMetalSurfaceEXT(instance, &sci, nullptr, &surface) != VK_SUCCESS)
        return fail(8, "vkCreateMetalSurfaceEXT");

    uint32_t device_count = 0;
    vkEnumeratePhysicalDevices(instance, &device_count, nullptr);
    if (device_count == 0) return fail(9, "no Vulkan physical devices");
    std::vector<VkPhysicalDevice> devices(device_count);
    vkEnumeratePhysicalDevices(instance, &device_count, devices.data());

    VkPhysicalDeviceProperties props{};
    vkGetPhysicalDeviceProperties(devices[0], &props);
    VkPhysicalDeviceFeatures features{};
    vkGetPhysicalDeviceFeatures(devices[0], &features);
    std::printf("spike: OK device=%s api=%u.%u geometryShader=%s\n",
                props.deviceName, VK_API_VERSION_MAJOR(props.apiVersion),
                VK_API_VERSION_MINOR(props.apiVersion),
                features.geometryShader ? "yes" : "no (expected on Metal)");

    vkDestroySurfaceKHR(instance, surface, nullptr);
    vkDestroyInstance(instance, nullptr);
    SDL_Metal_DestroyView(metal_view);
    SDL_DestroyWindow(window);
    SDL_Quit();
    return 0;
}
