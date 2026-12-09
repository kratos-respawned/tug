// Headless libkrun VM with a Venus virtio-gpu and no display, for the GPU spike.
// Usage: launcher <folder> [--no-gpu]
// <folder> holds kernel, rootfs.img, data.img and share/; the console goes to <folder>/console.log.
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libkrun.h>

static void check(const char *what, int32_t result)
{
    if (result < 0) {
        fprintf(stderr, "launcher: %s: %s\n", what, strerror(-result));
        exit(1);
    }
}

static char *path(const char *folder, const char *name)
{
    static char buffers[8][1024];
    static int next;
    char *buffer = buffers[next++ % 8];
    snprintf(buffer, sizeof(buffers[0]), "%s/%s", folder, name);
    return buffer;
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "usage: launcher <folder> [--no-gpu]\n");
        return 2;
    }
    const char *folder = argv[1];
    int gpu = !(argc > 2 && strcmp(argv[2], "--no-gpu") == 0);
    const char *cpus = getenv("SPIKE_CPUS");
    const char *memory = getenv("SPIKE_MEMORY_MIB");

    check("log level", krun_set_log_level(2));
    int32_t ctx = krun_create_ctx();
    check("create ctx", ctx);
    check("vm config", krun_set_vm_config(ctx, cpus ? atoi(cpus) : 4, memory ? atoi(memory) : 4096));
    check("kernel", krun_set_kernel(ctx, path(folder, "kernel"), KRUN_KERNEL_FORMAT_RAW, NULL,
                                    "console=hvc0 root=/dev/vda rw rootfstype=ext4 loglevel=4 swiotlb=noforce"));
    check("root disk", krun_add_disk3(ctx, "root", path(folder, "rootfs.img"), KRUN_DISK_FORMAT_RAW, false, false,
                                      KRUN_SYNC_RELAXED));
    check("data disk", krun_add_disk3(ctx, "data", path(folder, "data.img"), KRUN_DISK_FORMAT_RAW, false, false,
                                      KRUN_SYNC_RELAXED));
    check("share", krun_add_virtiofs(ctx, "users", path(folder, "share")));
    check("vsock", krun_disable_implicit_vsock(ctx));
    if (gpu)
        check("gpu", krun_set_gpu_options2(ctx, VIRGLRENDERER_VENUS | VIRGLRENDERER_NO_VIRGL, 8ull << 30));
    check("console", krun_set_console_output(ctx, path(folder, "console.log")));

    check("start", krun_start_enter(ctx));
    return 0;
}
