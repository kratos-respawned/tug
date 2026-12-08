// reader <file> <seconds> <fps>: maps the same frames file on the Mac and copies the newest buffer out per frame,
// as the window host would; counts pages whose frame number went backwards or lagged (stale pages).
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
int main(int argc, char **argv) {
    double seconds = atof(argv[2]), fps = atof(argv[3]);
    int fd = open(argv[1], O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd, &st) < 0) { perror("open"); return 1; }
    size_t size = st.st_size, frame = size / 2;
    uint8_t *base = mmap(NULL, size, PROT_READ, MAP_SHARED, fd, 0);
    uint8_t *copy = malloc(frame);
    double start = now(), next = start;
    uint64_t frames = 0, stale = 0, newest = 0;
    while (now() - start < seconds) {
        uint64_t a = *(uint64_t *)base, b = *(uint64_t *)(base + frame);
        int pick = b < a;
        uint64_t number = pick ? b : a; // the older buffer: complete while the writer fills the other
        memcpy(copy, base + pick * frame, frame);
        // A page older than the buffer's first page was never seen by the Mac: stale.
        for (size_t page = 0; page < frame; page += 4096) {
            uint64_t seen = *(uint64_t *)(copy + page);
            if (seen < number) stale++;
        }
        if (number > newest) newest = number;
        frames++;
        next += 1 / fps;
        double wait = next - now();
        if (wait > 0) usleep(wait * 1e6);
    }
    struct rusage usage;
    getrusage(RUSAGE_SELF, &usage);
    double cpu = usage.ru_utime.tv_sec + usage.ru_utime.tv_usec / 1e6 + usage.ru_stime.tv_sec + usage.ru_stime.tv_usec / 1e6;
    printf("read %llu frames, newest frame number %llu, stale pages %llu, cpu %.1f%%\n", (unsigned long long)frames, (unsigned long long)newest, (unsigned long long)stale, cpu * 100 / (now() - start));
    return 0;
}
