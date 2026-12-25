// Query-only MoltenVK inventory: no logical device, queue, surface, or submission.
// Minimal Vulkan 1.0 ABI declarations to avoid installing a Vulkan SDK.
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void *VkInstance;
typedef void *VkPhysicalDevice;
typedef int32_t VkResult;
typedef void (*VkVoidFunction)(void);
typedef VkVoidFunction (*GetProc)(VkInstance, const char *);
typedef struct {
    int32_t type; const void *next; const char *app; uint32_t appVersion;
    const char *engine; uint32_t engineVersion, apiVersion;
} AppInfo;
typedef struct {
    int32_t type; const void *next; uint32_t flags; const AppInfo *app;
    uint32_t layerCount; const char *const *layers;
    uint32_t extensionCount; const char *const *extensions;
} InstanceInfo;
typedef struct { char name[256]; uint32_t version; } Extension;

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc != 2) return 64;
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 1; }
    GetProc get = (GetProc)dlsym(lib, "vkGetInstanceProcAddr");
    if (!get) return 2;
    VkResult (*enumInst)(const char *, uint32_t *, Extension *) =
        (void *)get(NULL, "vkEnumerateInstanceExtensionProperties");
    VkResult (*create)(const InstanceInfo *, const void *, VkInstance *) =
        (void *)get(NULL, "vkCreateInstance");
    if (!enumInst || !create) return 3;
    uint32_t count = 0;
    if (enumInst(NULL, &count, NULL)) return 4;
    Extension *ext = calloc(count, sizeof(*ext));
    if (!ext) return 5;
    if (enumInst(NULL, &count, ext)) { free(ext); return 6; }
    int portability = 0;
    for (uint32_t i = 0; i < count; ++i) {
        printf("INSTANCE_EXTENSION %s\n", ext[i].name);
        if (!strcmp(ext[i].name, "VK_KHR_portability_enumeration")) portability = 1;
    }
    free(ext);
    const char *port = "VK_KHR_portability_enumeration";
    AppInfo app = {0, NULL, "gpupatch-query-only", 1, NULL, 0, 1u << 22};
    InstanceInfo info = {1, NULL, portability ? 1u : 0u, &app,
                         0, NULL, portability ? 1u : 0u, portability ? &port : NULL};
    VkInstance instance = NULL;
    VkResult r = create(&info, NULL, &instance);
    printf("CREATE_INSTANCE result=%d\n", r);
    if (r) return 7;
    VkResult (*enumerate)(VkInstance, uint32_t *, VkPhysicalDevice *) =
        (void *)get(instance, "vkEnumeratePhysicalDevices");
    void (*features)(VkPhysicalDevice, uint32_t *) =
        (void *)get(instance, "vkGetPhysicalDeviceFeatures");
    VkResult (*extensions)(VkPhysicalDevice, const char *, uint32_t *, Extension *) =
        (void *)get(instance, "vkEnumerateDeviceExtensionProperties");
    void (*destroy)(VkInstance, const void *) =
        (void *)get(instance, "vkDestroyInstance");
    if (!enumerate || !features || !extensions || !destroy) return 8;
    count = 0;
    if (enumerate(instance, &count, NULL) || !count) { destroy(instance, NULL); return 9; }
    VkPhysicalDevice *devices = calloc(count, sizeof(*devices));
    if (!devices) { destroy(instance, NULL); return 10; }
    if (enumerate(instance, &count, devices)) return 11;
    for (uint32_t d = 0; d < count; ++d) {
        uint32_t f[55] = {0}; // VkPhysicalDeviceFeatures: 55 consecutive VkBool32.
        features(devices[d], f);
        printf("DEVICE index=%u geometryShader=%u tessellationShader=%u dualSrcBlend=%u "
               "logicOp=%u depthClamp=%u fillModeNonSolid=%u alphaToOne=%u\n",
               d, f[4], f[5], f[7], f[8], f[11], f[13], f[17]);
        uint32_t n = 0;
        if (extensions(devices[d], NULL, &n, NULL)) return 12;
        Extension *e = calloc(n, sizeof(*e));
        if (!e) return 13;
        if (extensions(devices[d], NULL, &n, e)) return 14;
        for (uint32_t i = 0; i < n; ++i) printf("DEVICE_EXTENSION %s\n", e[i].name);
        free(e);
    }
    free(devices);
    destroy(instance, NULL);
    dlclose(lib);
    return 0;
}
