// Creates a Vulkan instance through Android's loader and names each device, to see Venus without an app.
// With an argument, lists the device extensions whose names contain it, to check what Zink requires.
#include <stdio.h>
#include <string.h>
#include <vulkan/vulkan.h>

int main(int argc, char **argv) {
    VkApplicationInfo app = {.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .apiVersion = VK_API_VERSION_1_1};
    VkInstanceCreateInfo info = {.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &app};
    VkInstance instance;
    VkResult result = vkCreateInstance(&info, NULL, &instance);
    printf("vkCreateInstance %d\n", result);
    if (result != VK_SUCCESS) return 1;
    VkPhysicalDevice devices[4];
    uint32_t count = 4;
    vkEnumeratePhysicalDevices(instance, &count, devices);
    for (uint32_t i = 0; i < count; i++) {
        VkPhysicalDeviceProperties properties;
        vkGetPhysicalDeviceProperties(devices[i], &properties);
        printf("device %s, api %u.%u\n", properties.deviceName, VK_API_VERSION_MAJOR(properties.apiVersion),
               VK_API_VERSION_MINOR(properties.apiVersion));
        VkExtensionProperties extensions[512];
        uint32_t extension_count = 512;
        vkEnumerateDeviceExtensionProperties(devices[i], NULL, &extension_count, extensions);
        for (uint32_t e = 0; argc > 1 && e < extension_count; e++)
            if (strstr(extensions[e].extensionName, argv[1])) printf("  %s\n", extensions[e].extensionName);
    }
    return 0;
}
