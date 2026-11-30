/*
 * vkprobe.c -- minimal read-only Vulkan probe: instance version, instance extensions/layers,
 * physical devices (name/api/driver/vendor/type), queue families, device extensions, memory heaps.
 * Uses <vulkan/vulkan.h> for types only (VK_NO_PROTOTYPES) and dlopen() for the loader so that the
 * loader library can be chosen on the command line:
 *
 *     gcc -O1 -o vkprobe vkprobe.c -ldl
 *     ./vkprobe                              # libvulkan.so.1 (whatever the symlink points to)
 *     ./vkprobe /usr/lib/aarch64-linux-gnu/libvulkan.so.1.4.357   # explicit loader
 *     ./vkprobe <lib> --no-device-exts       # skip the (long) device extension list
 *
 * Nothing is rendered, no surface/swapchain is created. Wrap with `timeout` -- a misbehaving ICD
 * may hang in vkCreateInstance.
 */
#define _GNU_SOURCE
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *dev_type(VkPhysicalDeviceType t)
{
    switch (t) {
    case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU: return "INTEGRATED_GPU";
    case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU: return "DISCRETE_GPU";
    case VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU: return "VIRTUAL_GPU";
    case VK_PHYSICAL_DEVICE_TYPE_CPU: return "CPU";
    default: return "OTHER";
    }
}

static const char *vkres(VkResult r)
{
    switch (r) {
    case VK_SUCCESS: return "VK_SUCCESS";
    case VK_INCOMPLETE: return "VK_INCOMPLETE";
    case VK_ERROR_OUT_OF_HOST_MEMORY: return "VK_ERROR_OUT_OF_HOST_MEMORY";
    case VK_ERROR_INITIALIZATION_FAILED: return "VK_ERROR_INITIALIZATION_FAILED";
    case VK_ERROR_LAYER_NOT_PRESENT: return "VK_ERROR_LAYER_NOT_PRESENT";
    case VK_ERROR_EXTENSION_NOT_PRESENT: return "VK_ERROR_EXTENSION_NOT_PRESENT";
    case VK_ERROR_INCOMPATIBLE_DRIVER: return "VK_ERROR_INCOMPATIBLE_DRIVER";
    default: return "?";
    }
}

int main(int argc, char **argv)
{
    const char *lib = "libvulkan.so.1";
    int dev_exts = 1;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--no-device-exts")) dev_exts = 0;
        else lib = argv[i];
    }
    printf("vkprobe v1 (2026-11-28): loader=%s VK_ICD_FILENAMES=%s VK_DRIVER_FILES=%s\n", lib,
           getenv("VK_ICD_FILENAMES") ? getenv("VK_ICD_FILENAMES") : "(unset)", getenv("VK_DRIVER_FILES") ? getenv("VK_DRIVER_FILES") : "(unset)");
    void *h = dlopen(lib, RTLD_NOW | RTLD_LOCAL);
    if (!h) { printf("dlopen failed: %s\n", dlerror()); return 2; }
    Dl_info di;
    PFN_vkGetInstanceProcAddr gipa = (PFN_vkGetInstanceProcAddr)dlsym(h, "vkGetInstanceProcAddr");
    if (!gipa) { printf("vkGetInstanceProcAddr missing\n"); return 2; }
    if (dladdr((void *)gipa, &di)) printf("resolved to: %s\n", di.dli_fname);

    PFN_vkEnumerateInstanceVersion eiv = (PFN_vkEnumerateInstanceVersion)gipa(NULL, "vkEnumerateInstanceVersion");
    PFN_vkEnumerateInstanceExtensionProperties eiep = (PFN_vkEnumerateInstanceExtensionProperties)gipa(NULL, "vkEnumerateInstanceExtensionProperties");
    PFN_vkEnumerateInstanceLayerProperties eilp = (PFN_vkEnumerateInstanceLayerProperties)gipa(NULL, "vkEnumerateInstanceLayerProperties");
    PFN_vkCreateInstance ci = (PFN_vkCreateInstance)gipa(NULL, "vkCreateInstance");
    uint32_t iver = VK_API_VERSION_1_0;
    if (eiv) { VkResult r = eiv(&iver); printf("vkEnumerateInstanceVersion -> %s, %u.%u.%u\n", vkres(r), VK_VERSION_MAJOR(iver), VK_VERSION_MINOR(iver), VK_VERSION_PATCH(iver)); }
    else printf("vkEnumerateInstanceVersion: not available (Vulkan 1.0 loader)\n");

    if (eiep) {
        uint32_t n = 0;
        VkResult r = eiep(NULL, &n, NULL);
        printf("instance extensions (%s): %u\n", vkres(r), n);
        if (n && n < 512) {
            VkExtensionProperties *p = calloc(n, sizeof *p);
            if (eiep(NULL, &n, p) >= 0) for (uint32_t i = 0; i < n; i++) printf("    %s (rev %u)\n", p[i].extensionName, p[i].specVersion);
            free(p);
        }
    }
    if (eilp) {
        uint32_t n = 0;
        VkResult r = eilp(&n, NULL);
        printf("instance layers (%s): %u\n", vkres(r), n);
        if (n && n < 64) {
            VkLayerProperties *p = calloc(n, sizeof *p);
            if (eilp(&n, p) >= 0) for (uint32_t i = 0; i < n; i++) printf("    %s\n", p[i].layerName);
            free(p);
        }
    }
    if (!ci) { printf("vkCreateInstance missing\n"); return 2; }

    VkApplicationInfo ai = {.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .pApplicationName = "vkprobe", .apiVersion = iver};
    VkInstanceCreateInfo ici = {.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &ai};
    VkInstance inst = VK_NULL_HANDLE;
    VkResult r = ci(&ici, NULL, &inst);
    printf("vkCreateInstance(apiVersion %u.%u) -> %s\n", VK_VERSION_MAJOR(iver), VK_VERSION_MINOR(iver), vkres(r));
    if (r != VK_SUCCESS && iver != VK_API_VERSION_1_0) {
        ai.apiVersion = VK_API_VERSION_1_0;
        r = ci(&ici, NULL, &inst);
        printf("vkCreateInstance(apiVersion 1.0) -> %s\n", vkres(r));
    }
    if (r != VK_SUCCESS) return 3;

    PFN_vkEnumeratePhysicalDevices epd = (PFN_vkEnumeratePhysicalDevices)gipa(inst, "vkEnumeratePhysicalDevices");
    PFN_vkGetPhysicalDeviceProperties gpdp = (PFN_vkGetPhysicalDeviceProperties)gipa(inst, "vkGetPhysicalDeviceProperties");
    PFN_vkGetPhysicalDeviceQueueFamilyProperties gqfp = (PFN_vkGetPhysicalDeviceQueueFamilyProperties)gipa(inst, "vkGetPhysicalDeviceQueueFamilyProperties");
    PFN_vkEnumerateDeviceExtensionProperties edep = (PFN_vkEnumerateDeviceExtensionProperties)gipa(inst, "vkEnumerateDeviceExtensionProperties");
    PFN_vkGetPhysicalDeviceMemoryProperties gmp = (PFN_vkGetPhysicalDeviceMemoryProperties)gipa(inst, "vkGetPhysicalDeviceMemoryProperties");
    PFN_vkDestroyInstance dinst = (PFN_vkDestroyInstance)gipa(inst, "vkDestroyInstance");
    uint32_t nd = 0;
    r = epd ? epd(inst, &nd, NULL) : VK_ERROR_INITIALIZATION_FAILED;
    printf("vkEnumeratePhysicalDevices -> %s, %u device(s)\n", vkres(r), nd);
    if (nd > 16) nd = 16;
    VkPhysicalDevice devs[16];
    if (nd) epd(inst, &nd, devs);
    for (uint32_t i = 0; i < nd; i++) {
        VkPhysicalDeviceProperties p;
        memset(&p, 0, sizeof p);
        gpdp(devs[i], &p);
        printf("device %u: %s\n  apiVersion %u.%u.%u driverVersion 0x%08x (%u.%u.%u) vendorID 0x%04x deviceID 0x%04x type %s\n", i, p.deviceName,
               VK_VERSION_MAJOR(p.apiVersion), VK_VERSION_MINOR(p.apiVersion), VK_VERSION_PATCH(p.apiVersion), p.driverVersion,
               VK_VERSION_MAJOR(p.driverVersion), VK_VERSION_MINOR(p.driverVersion), VK_VERSION_PATCH(p.driverVersion), p.vendorID, p.deviceID, dev_type(p.deviceType));
        printf("  limits: maxImageDimension2D %u maxImageDimension3D %u maxImageArrayLayers %u maxPushConstantsSize %u maxMemoryAllocationCount %u\n"
               "          maxComputeWorkGroupInvocations %u maxComputeSharedMemorySize %u timestampComputeAndGraphics %u timestampPeriod %g\n"
               "          maxSamplerAnisotropy %g framebufferColorSampleCounts 0x%x maxBoundDescriptorSets %u\n",
               p.limits.maxImageDimension2D, p.limits.maxImageDimension3D, p.limits.maxImageArrayLayers, p.limits.maxPushConstantsSize,
               p.limits.maxMemoryAllocationCount, p.limits.maxComputeWorkGroupInvocations, p.limits.maxComputeSharedMemorySize,
               p.limits.timestampComputeAndGraphics, p.limits.timestampPeriod, p.limits.maxSamplerAnisotropy, p.limits.framebufferColorSampleCounts,
               p.limits.maxBoundDescriptorSets);
        if (gqfp) {
            uint32_t nq = 0;
            gqfp(devs[i], &nq, NULL);
            VkQueueFamilyProperties q[16];
            if (nq > 16) nq = 16;
            gqfp(devs[i], &nq, q);
            for (uint32_t k = 0; k < nq; k++)
                printf("  queue family %u: count %u flags 0x%x%s%s%s%s timestampValidBits %u\n", k, q[k].queueCount, q[k].queueFlags,
                       (q[k].queueFlags & VK_QUEUE_GRAPHICS_BIT) ? " GRAPHICS" : "", (q[k].queueFlags & VK_QUEUE_COMPUTE_BIT) ? " COMPUTE" : "",
                       (q[k].queueFlags & VK_QUEUE_TRANSFER_BIT) ? " TRANSFER" : "", (q[k].queueFlags & VK_QUEUE_SPARSE_BINDING_BIT) ? " SPARSE" : "", q[k].timestampValidBits);
        }
        if (gmp) {
            VkPhysicalDeviceMemoryProperties m;
            gmp(devs[i], &m);
            for (uint32_t k = 0; k < m.memoryHeapCount; k++)
                printf("  memory heap %u: %llu MiB flags 0x%x%s\n", k, (unsigned long long)(m.memoryHeaps[k].size >> 20), m.memoryHeaps[k].flags,
                       (m.memoryHeaps[k].flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT) ? " DEVICE_LOCAL" : "");
            printf("  memory types: %u\n", m.memoryTypeCount);
        }
        if (edep) {
            uint32_t ne = 0;
            VkResult rr = edep(devs[i], NULL, &ne, NULL);
            printf("  device extensions (%s): %u\n", vkres(rr), ne);
            if (dev_exts && ne && ne < 1024) {
                VkExtensionProperties *e = calloc(ne, sizeof *e);
                if (edep(devs[i], NULL, &ne, e) >= 0) for (uint32_t k = 0; k < ne; k++) printf("    %s (rev %u)\n", e[k].extensionName, e[k].specVersion);
                free(e);
            }
        }
    }
    if (dinst) dinst(inst, NULL);
    printf("done.\n");
    return 0;
}
