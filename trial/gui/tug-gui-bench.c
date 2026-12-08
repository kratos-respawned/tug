// tug-gui-bench: animates a window and prints the frames per second it gets.
// tug-gui-bench [--square | --noise] [--size WxH] [seconds]: the whole 1200x800 point window changes every frame, or
// with --square only a 200x200 point square does. --noise fills the window with new random pixels every frame, which
// no compression shrinks, as video does. At scale 2, like a Retina Mac.
#define _GNU_SOURCE
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <wayland-client.h>
#include "xdg-shell-client-protocol.h"

enum { SCALE = 2, SQUARE = 200 };

static int width_points = 1200, height_points = 800;

static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct xdg_wm_base *wm_base;
static struct wl_surface *surface;
static struct wl_buffer *buffer;
static uint32_t *pixels;
static int square_only, noise, configured, frames, total_frames;
static double started, last_report, seconds = 30;

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

static void paint(int frame) {
    int width = width_points * SCALE, height = height_points * SCALE;
    if (square_only) {
        uint32_t color = 0xff000000 | (frame * 7 % 256) << 16 | 0x4080;
        for (int y = 0; y < SQUARE * SCALE; y++)
            for (int x = 0; x < SQUARE * SCALE; x++) pixels[(y + 100) * width + x + 100] = color;
        wl_surface_damage_buffer(surface, 100, 100, SQUARE * SCALE, SQUARE * SCALE);
        return;
    }
    if (noise) {
        static uint64_t state = 0x9e3779b97f4a7c15;
        uint64_t *words = (uint64_t *)pixels;
        for (size_t i = 0; i < (size_t)width * height / 2; i++) {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            words[i] = state | 0xff000000ff000000;
        }
        wl_surface_damage_buffer(surface, 0, 0, width, height);
        return;
    }
    for (int y = 0; y < height; y++) {
        uint32_t color = 0xff000000 | ((y / 40 + frame) % 16) * 0x0f0f0f;
        for (int x = 0; x < width; x++) pixels[y * width + x] = color;
    }
    wl_surface_damage_buffer(surface, 0, 0, width, height);
}

static const struct wl_callback_listener frame_listener;

static void next_frame(void) {
    paint(total_frames);
    wl_callback_add_listener(wl_surface_frame(surface), &frame_listener, NULL);
    wl_surface_attach(surface, buffer, 0, 0);
    wl_surface_commit(surface);
}

static void frame_done(void *data, struct wl_callback *callback, uint32_t time) {
    wl_callback_destroy(callback);
    frames++;
    total_frames++;
    double t = now();
    if (t - last_report >= 1) {
        printf("%.1f fps\n", frames / (t - last_report));
        fflush(stdout);
        frames = 0;
        last_report = t;
    }
    if (t - started >= seconds) {
        printf("average %.1f fps over %.0f s\n", total_frames / (t - started), t - started);
        exit(0);
    }
    next_frame();
}

static const struct wl_callback_listener frame_listener = {frame_done};

static void ping(void *data, struct xdg_wm_base *base, uint32_t serial) { xdg_wm_base_pong(base, serial); }
static const struct xdg_wm_base_listener wm_base_listener = {ping};

static void surface_configure(void *data, struct xdg_surface *xdg_surface, uint32_t serial) {
    xdg_surface_ack_configure(xdg_surface, serial);
    if (!configured) {
        configured = 1;
        started = last_report = now();
        next_frame();
    }
}
static const struct xdg_surface_listener surface_listener = {surface_configure};

static void toplevel_configure(void *data, struct xdg_toplevel *toplevel, int32_t w, int32_t h, struct wl_array *s) {}
static void toplevel_close(void *data, struct xdg_toplevel *toplevel) { exit(0); }
static const struct xdg_toplevel_listener toplevel_listener = {toplevel_configure, toplevel_close};

static void global(void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version) {
    if (!strcmp(interface, wl_compositor_interface.name))
        compositor = wl_registry_bind(registry, name, &wl_compositor_interface, 4);
    else if (!strcmp(interface, wl_shm_interface.name))
        shm = wl_registry_bind(registry, name, &wl_shm_interface, 1);
    else if (!strcmp(interface, xdg_wm_base_interface.name))
        wm_base = wl_registry_bind(registry, name, &xdg_wm_base_interface, 1);
}
static void global_remove(void *data, struct wl_registry *registry, uint32_t name) {}
static const struct wl_registry_listener registry_listener = {global, global_remove};

int main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--square")) square_only = 1;
        else if (!strcmp(argv[i], "--noise")) noise = 1;
        else if (!strcmp(argv[i], "--size") && i + 1 < argc) sscanf(argv[++i], "%dx%d", &width_points, &height_points);
        else seconds = atof(argv[i]);
    }
    struct wl_display *display = wl_display_connect(NULL);
    if (!display) {
        fprintf(stderr, "tug-gui-bench: no Wayland display\n");
        return 1;
    }
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    wl_display_roundtrip(display);
    if (!compositor || !shm || !wm_base) {
        fprintf(stderr, "tug-gui-bench: the compositor lacks wl_shm or xdg_wm_base\n");
        return 1;
    }
    xdg_wm_base_add_listener(wm_base, &wm_base_listener, NULL);

    int width = width_points * SCALE, height = height_points * SCALE, stride = width * 4, size = stride * height;
    int fd = memfd_create("tug-gui-bench", MFD_CLOEXEC);
    if (fd < 0 || ftruncate(fd, size) < 0) return 1;
    pixels = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (pixels == MAP_FAILED) return 1;
    memset(pixels, 0x30, size);
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, size);
    buffer = wl_shm_pool_create_buffer(pool, 0, width, height, stride, WL_SHM_FORMAT_XRGB8888);

    surface = wl_compositor_create_surface(compositor);
    wl_surface_set_buffer_scale(surface, SCALE);
    struct xdg_surface *xdg_surface = xdg_wm_base_get_xdg_surface(wm_base, surface);
    xdg_surface_add_listener(xdg_surface, &surface_listener, NULL);
    struct xdg_toplevel *toplevel = xdg_surface_get_toplevel(xdg_surface);
    xdg_toplevel_add_listener(toplevel, &toplevel_listener, NULL);
    xdg_toplevel_set_title(toplevel, "tug-gui-bench");
    xdg_toplevel_set_app_id(toplevel, "tug-gui-bench");
    wl_surface_commit(surface);
    while (wl_display_dispatch(display) != -1) {}
    return 0;
}
