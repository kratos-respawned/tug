// dirty <file>: how many of the file's pages macOS holds in memory, and how many it counts as modified (unwritten).
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
int main(int argc, char **argv) {
    int fd = open(argv[1], O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd, &st) < 0) { perror("open"); return 1; }
    size_t page = getpagesize(), pages = (st.st_size + page - 1) / page;
    void *base = mmap(NULL, st.st_size, PROT_READ, MAP_SHARED, fd, 0);
    char *vec = malloc(pages);
    if (mincore(base, st.st_size, vec) != 0) { perror("mincore"); return 1; }
    size_t resident = 0, modified = 0;
    for (size_t i = 0; i < pages; i++) { if (vec[i] & MINCORE_INCORE) resident++; if (vec[i] & (MINCORE_MODIFIED | MINCORE_MODIFIED_OTHER)) modified++; }
    printf("pages %zu resident %zu modified %zu\n", pages, resident, modified);
    return 0;
}
