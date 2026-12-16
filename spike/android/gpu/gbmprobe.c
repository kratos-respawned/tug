// Allocates one buffer through Android's vendor Mesa GBM, as the minigbm allocator does, to see which driver GBM uses.
#include <dlfcn.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>

int main(void) {
    void *gbm = dlopen("/vendor/lib64/libgbm_mesa.so", RTLD_NOW);
    if (!gbm) return printf("dlopen: %s\n", dlerror()), 1;
    void *(*create_device)(int) = dlsym(gbm, "gbm_create_device");
    const char *(*backend_name)(void *) = dlsym(gbm, "gbm_device_get_backend_name");
    void *(*bo_create)(void *, uint32_t, uint32_t, uint32_t, uint32_t) = dlsym(gbm, "gbm_bo_create");
    void *device = create_device(open("/dev/dri/renderD128", O_RDWR | O_CLOEXEC));
    printf("device %p backend %s\n", device, device ? backend_name(device) : "-");
    uint32_t abgr8888 = 0x34324241, rendering = 1 << 2, linear = 1 << 4;
    void *bo = device ? bo_create(device, 1080, 2400, abgr8888, rendering | linear) : NULL;
    printf("bo %p\n", bo);
    if (!bo) return 1;
    // The compositor reads Android's buffers by mapping their dma-buf, so the buffer must be mappable.
    int (*bo_get_fd)(void *) = dlsym(gbm, "gbm_bo_get_fd");
    int fd = bo_get_fd(bo);
    void *pixels = mmap(NULL, 1080 * 2400 * 4, PROT_READ, MAP_SHARED, fd, 0);
    printf("dma-buf fd %d mmap %s\n", fd, pixels == MAP_FAILED ? "failed" : "ok");
    return 0;
}
