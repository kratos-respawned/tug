// Prints the device name and API version a Vulkan driver dylib reports, without a loader,
// and for each further argument whether the device has that extension: host_device <dylib> [VK_EXT_...]...
#include <string.h>
#include <dlfcn.h>
#include <stdio.h>
#include <vulkan/vulkan.h>

int main(int argc, char **argv)
{
    if (argc < 2) return 2;
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 1; }
    PFN_vkGetInstanceProcAddr gipa = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vk_icdGetInstanceProcAddr");
    if (!gipa) gipa = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vkGetInstanceProcAddr");
    if (!gipa) return 1;
    PFN_vkCreateInstance create = (PFN_vkCreateInstance)gipa(NULL, "vkCreateInstance");
    VkApplicationInfo app = {.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .apiVersion = VK_API_VERSION_1_4};
    const char *ext[] = {"VK_KHR_portability_enumeration"};
    VkInstanceCreateInfo ci = {.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &app};
    VkInstance inst;
    VkResult r = create(&ci, NULL, &inst);
    if (r) { ci.flags = VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR; ci.enabledExtensionCount = 1; ci.ppEnabledExtensionNames = ext; r = create(&ci, NULL, &inst); }
    if (r) { fprintf(stderr, "vkCreateInstance %d\n", r); return 1; }
    PFN_vkEnumeratePhysicalDevices en = (PFN_vkEnumeratePhysicalDevices)gipa(inst, "vkEnumeratePhysicalDevices");
    PFN_vkGetPhysicalDeviceProperties props = (PFN_vkGetPhysicalDeviceProperties)gipa(inst, "vkGetPhysicalDeviceProperties");
    uint32_t n = 4;
    VkPhysicalDevice devs[4];
    en(inst, &n, devs);
    for (uint32_t i = 0; i < n; i++) {
        VkPhysicalDeviceProperties p;
        props(devs[i], &p);
        printf("%s  Vulkan %u.%u.%u\n", p.deviceName, VK_API_VERSION_MAJOR(p.apiVersion),
               VK_API_VERSION_MINOR(p.apiVersion), VK_API_VERSION_PATCH(p.apiVersion));
        PFN_vkEnumerateDeviceExtensionProperties exts =
            (PFN_vkEnumerateDeviceExtensionProperties)gipa(inst, "vkEnumerateDeviceExtensionProperties");
        uint32_t count = 0;
        exts(devs[i], NULL, &count, NULL);
        VkExtensionProperties have[count ? count : 1];
        exts(devs[i], NULL, &count, have);
        for (int a = 2; a < argc; a++) {
            int found = 0;
            for (uint32_t e = 0; e < count; e++) found |= !strcmp(have[e].extensionName, argv[a]);
            printf("  %s %s\n", found ? "have" : "MISSING", argv[a]);
        }
    }
    return n ? 0 : 1;
}
