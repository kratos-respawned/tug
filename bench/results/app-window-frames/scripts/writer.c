// writer <file> <seconds> <fps> [width height]: maps a frames file (two buffers of WxH pixels) and fills one
// buffer with new noise per frame, as video would. Every 4 KiB page starts with the frame number.
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
int main(int argc, char **argv) {
    double seconds = atof(argv[2]), fps = atof(argv[3]);
    size_t width = argc > 5 ? atoi(argv[4]) : 2400, height = argc > 5 ? atoi(argv[5]) : 1600;
    size_t frame = width * height * 4, size = frame * 2;
    int fd = open(argv[1], O_RDWR | O_CREAT, 0600);
    if (fd < 0 || ftruncate(fd, size) < 0) { perror("open"); return 1; }
    uint8_t *base = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (base == MAP_FAILED) { perror("mmap"); return 1; }
    uint64_t state = 88172645463325252ull;
    double start = now(), next = start;
    uint64_t n = 0;
    while (now() - start < seconds) {
        uint64_t *words = (uint64_t *)(base + (n % 2) * frame);
        for (size_t i = 0; i < frame / 8; i++) {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17;
            words[i] = (i % 512 == 0) ? n : state;
        }
        n++;
        next += 1 / fps;
        double wait = next - now();
        if (wait > 0) usleep(wait * 1e6);
    }
    struct rusage usage;
    getrusage(RUSAGE_SELF, &usage);
    double cpu = usage.ru_utime.tv_sec + usage.ru_utime.tv_usec / 1e6 + usage.ru_stime.tv_sec + usage.ru_stime.tv_usec / 1e6;
    printf("frames %llu in %.1f s, %.1f fps, cpu %.1f%%\n", (unsigned long long)n, now() - start, n / (now() - start), cpu * 100 / (now() - start));
    return 0;
}
