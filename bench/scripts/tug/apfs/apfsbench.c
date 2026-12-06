// Usage: apfsbench <manifest> <dest> [-t threads] [-d] [-p 0|1|2] [-x] [-e mask] [-w chunk] [-c 0|1|2]
//                  [-n] [-s src -m 1|2|3]
// Creates the files of a manifest ("D path" / "F dirindex size name") under dest and prints
// wall time and time per call class. Options:
//   -d  each thread takes whole directories (default: threads share directories)
//   -p  0 full paths, 1 openat on a held directory fd, 2 /.vol/dev/ino/name
//   -x  O_EXCL instead of O_TRUNC
//   -e  add calls Tug's file server makes, a sum of: 1 lstat of the parent, 2 getxattr of the
//       parent, 4 fstat twice after the open, 8 fchmod, 16 fstat before and after each write
//   -w  write in pieces of this many bytes (default: one write)
//   -c  0 close inline, 1 hand the fd to a closer thread, 2 leave open
//   -n  F_NOCACHE
//   -s  a tree with the same files to take data from, -m 1 clonefile, 2 copyfile, 3 link
#include <copyfile.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

enum { OPEN, EXTRA, WRITE, CLOSE, CLASSES };
static const char *class_names[] = {"open", "extra", "write", "close"};

struct dir { char *path; int fd; dev_t dev; ino_t ino; int first, count; };
struct file { int dir; long size; char *name; };

static struct dir *dirs; static int ndirs;
static struct file *files; static int nfiles;
static const char *dest, *src;
static int threads = 1, by_dir, path_mode, excl, extras, close_mode, nocache, src_mode;
static long chunk;
static char *data;
static atomic_int next_item;
static mach_timebase_info_data_t tb;

static int close_queue[1 << 17]; static atomic_int close_head, close_tail; static atomic_int closing_done;

static double us(uint64_t t) { return (double)t * tb.numer / tb.denom / 1000.0; }

static void *closer(void *arg) {
    for (;;) {
        int tail = atomic_load(&close_tail);
        if (tail == atomic_load(&close_head)) {
            if (atomic_load(&closing_done)) return NULL;
            usleep(50);
            continue;
        }
        close(close_queue[tail & ((1 << 17) - 1)]);
        atomic_store(&close_tail, tail + 1);
    }
}

static void one_file(struct file *f, uint64_t *spent) {
    struct dir *d = &dirs[f->dir];
    char path[2048], from[2048];
    uint64_t t0 = mach_absolute_time(), t1;
    struct stat st;
    if (path_mode == 2) snprintf(path, sizeof path, "/.vol/%d/%llu/%s", d->dev, d->ino, f->name);
    else snprintf(path, sizeof path, "%s/%s/%s", dest, d->path, f->name);

    if (src_mode) {
        snprintf(from, sizeof from, "%s/%s/%s", src, d->path, f->name);
        int r = src_mode == 1 ? clonefile(from, path, 0)
              : src_mode == 2 ? copyfile(from, path, NULL, COPYFILE_DATA)
              : link(from, path);
        if (r) { perror(path); exit(1); }
        spent[OPEN] += mach_absolute_time() - t0;
        return;
    }
    if (extras & 3) {
        char parent[64], value[64];
        snprintf(parent, sizeof parent, "/.vol/%d/%llu", d->dev, d->ino);
        if (extras & 1) lstat(parent, &st);
        if (extras & 2) getxattr(parent, "user.containers.override_stat", value, sizeof value, 0, 0);
        t1 = mach_absolute_time(); spent[EXTRA] += t1 - t0; t0 = t1;
    }
    int flags = O_WRONLY | O_CREAT | O_CLOEXEC | (excl ? O_EXCL : O_TRUNC);
    int fd = path_mode == 1 ? openat(d->fd, f->name, flags, 0644) : open(path, flags, 0644);
    if (fd < 0) { perror(path); exit(1); }
    t1 = mach_absolute_time(); spent[OPEN] += t1 - t0; t0 = t1;
    if (extras & 12) {
        if (extras & 4) fstat(fd, &st);
        if (extras & 8) fchmod(fd, 0644);
        if (extras & 4) fstat(fd, &st);
        t1 = mach_absolute_time(); spent[EXTRA] += t1 - t0; t0 = t1;
    }
    if (nocache) fcntl(fd, F_NOCACHE, 1);
    long step = chunk ? chunk : (f->size ? f->size : 1);
    for (long off = 0; off < f->size; off += step) {
        long n = f->size - off < step ? f->size - off : step;
        if (extras & 16) { fstat(fd, &st); t1 = mach_absolute_time(); spent[EXTRA] += t1 - t0; t0 = t1; }
        if (pwrite(fd, data, n, off) != n) { perror("pwrite"); exit(1); }
        t1 = mach_absolute_time(); spent[WRITE] += t1 - t0; t0 = t1;
        if (extras & 16) { fstat(fd, &st); t1 = mach_absolute_time(); spent[EXTRA] += t1 - t0; t0 = t1; }
    }
    if (close_mode == 0) close(fd);
    else if (close_mode == 1) {
        int head = atomic_fetch_add(&close_head, 1);
        close_queue[head & ((1 << 17) - 1)] = fd;
    }
    spent[CLOSE] += mach_absolute_time() - t0;
}

static void *worker(void *arg) {
    uint64_t *spent = arg;
    for (;;) {
        int i = atomic_fetch_add(&next_item, 1);
        if (by_dir) {
            if (i >= ndirs) return NULL;
            for (int k = 0; k < dirs[i].count; k++) one_file(&files[dirs[i].first + k], spent);
        } else {
            if (i >= nfiles) return NULL;
            one_file(&files[i], spent);
        }
    }
}

int main(int argc, char **argv) {
    if (argc < 3) return 2;
    FILE *m = fopen(argv[1], "r"); dest = argv[2];
    for (int i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-t")) threads = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-d")) by_dir = 1;
        else if (!strcmp(argv[i], "-p")) path_mode = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-x")) excl = 1;
        else if (!strcmp(argv[i], "-e")) extras = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-w")) chunk = atol(argv[++i]);
        else if (!strcmp(argv[i], "-c")) close_mode = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-n")) nocache = 1;
        else if (!strcmp(argv[i], "-s")) src = argv[++i];
        else if (!strcmp(argv[i], "-m")) src_mode = atoi(argv[++i]);
    }
    mach_timebase_info(&tb);
    dirs = calloc(8192, sizeof *dirs); files = calloc(65536, sizeof *files);
    char line[4096]; long biggest = 0;
    while (fgets(line, sizeof line, m)) {
        line[strcspn(line, "\n")] = 0;
        if (line[0] == 'D') { dirs[ndirs].path = strdup(line + 2); dirs[ndirs].first = nfiles; ndirs++; }
        else {
            struct file *f = &files[nfiles]; int used;
            sscanf(line + 2, "%d %ld %n", &f->dir, &f->size, &used);
            f->name = strdup(line + 2 + used);
            if (dirs[f->dir].count == 0) dirs[f->dir].first = nfiles;
            dirs[f->dir].count++;
            if (f->size > biggest) biggest = f->size;
            nfiles++;
        }
    }
    data = malloc(biggest + 1); memset(data, 'x', biggest + 1);

    uint64_t start = mach_absolute_time();
    mkdir(dest, 0755);
    for (int i = 0; i < ndirs; i++) {
        char path[2048]; struct stat st;
        snprintf(path, sizeof path, "%s/%s", dest, dirs[i].path);
        if (mkdir(path, 0755) && errno != EEXIST) { perror(path); return 1; }
        if (path_mode) {
            dirs[i].fd = open(path, O_RDONLY | O_DIRECTORY);
            fstat(dirs[i].fd, &st); dirs[i].dev = st.st_dev; dirs[i].ino = st.st_ino;
        } else if (extras) { stat(path, &st); dirs[i].dev = st.st_dev; dirs[i].ino = st.st_ino; }
    }
    double mkdirs = us(mach_absolute_time() - start);

    pthread_t ids[64], closer_id; uint64_t spent[64][CLASSES] = {0};
    if (close_mode == 1) pthread_create(&closer_id, NULL, closer, NULL);
    start = mach_absolute_time();
    for (int i = 0; i < threads; i++) pthread_create(&ids[i], NULL, worker, spent[i]);
    for (int i = 0; i < threads; i++) pthread_join(ids[i], NULL);
    double wall = us(mach_absolute_time() - start);
    if (close_mode == 1) { atomic_store(&closing_done, 1); pthread_join(closer_id, NULL); }
    double with_closes = us(mach_absolute_time() - start);

    printf("files %d dirs %d threads %d wall %.3f s (%.1f us/file wall, %.1f us/file thread time) mkdirs %.3f s",
           nfiles, ndirs, threads, wall / 1e6, wall / nfiles, wall * threads / nfiles, mkdirs / 1e6);
    if (close_mode == 1) printf(" closes done %.3f s", with_closes / 1e6);
    printf("\n ");
    for (int c = 0; c < CLASSES; c++) {
        uint64_t total = 0;
        for (int i = 0; i < threads; i++) total += spent[i][c];
        printf(" %s %.1f us/file", class_names[c], us(total) / nfiles);
    }
    printf("\n");
    return 0;
}
