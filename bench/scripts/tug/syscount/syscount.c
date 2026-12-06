// Counts file system calls of the process it is inserted into, with the time each took.
//   cc -O2 -dynamiclib -o syscount.dylib syscount.c
//   DYLD_INSERT_LIBRARIES=syscount.dylib SYSCOUNT_OUT=file [SYSCOUNT_EVERY=1] program
// The table goes to SYSCOUNT_OUT at exit, and every second with SYSCOUNT_EVERY. A program can
// put its calls in a scope (Tug's file server: the FUSE opcode) through syscount_scope().
#include <dirent.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/attr.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/xattr.h>
#include <unistd.h>

#define CALLS(X) X(open) X(openat) X(close) X(stat) X(lstat) X(fstat) X(fstatat) X(getxattr) X(fgetxattr) \
    X(setxattr) X(fsetxattr) X(removexattr) X(fremovexattr) X(listxattr) X(flistxattr) X(chmod) X(fchmod) \
    X(fchmodat) X(chown) X(fchown) X(lchown) X(mkdir) X(mkdirat) X(rmdir) X(unlink) X(unlinkat) X(rename) \
    X(renameat) X(renamex_np) X(renameatx_np) X(symlink) X(symlinkat) X(readlink) X(readlinkat) X(link) \
    X(linkat) X(read) X(pread) X(readv) X(preadv) X(write) X(pwrite) X(writev) X(pwritev) X(futimens) \
    X(utimensat) X(futimes) X(utimes) X(lutimes) X(ftruncate) X(truncate) X(fsync) X(fcntl) X(access) \
    X(faccessat) X(lseek) X(dup) X(clonefile) X(fclonefileat) X(opendir) X(fdopendir) X(readdir) X(closedir) \
    X(getattrlist) X(fgetattrlist) X(getattrlistbulk) X(close_nocancel)

enum {
#define X(name) call_##name,
    CALLS(X)
#undef X
    CALL_COUNT
};
static const char *call_names[] = {
#define X(name) #name,
    CALLS(X)
#undef X
};

enum { SCOPES = 65 };
static atomic_ullong counts[SCOPES][CALL_COUNT], ticks[SCOPES][CALL_COUNT];
static pthread_key_t scope_key;
static int scope_key_made;
static int current_scope(void) {
    long set = scope_key_made ? (long)pthread_getspecific(scope_key) : 0;
    return set ? set - 1 : SCOPES - 1;
}
static mach_timebase_info_data_t timebase;

void syscount_scope(int opcode) {
    pthread_setspecific(scope_key, (void *)(long)(opcode < 0 || opcode >= SCOPES - 1 ? 0 : opcode + 1));
}

static void dump(void) {
    const char *path = getenv("SYSCOUNT_OUT");
    if (!path) return;
    char tmp[1024];
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    FILE *out = fopen(tmp, "w");
    if (!out) return;
    for (int s = 0; s < SCOPES; s++)
        for (int c = 0; c < CALL_COUNT; c++) {
            unsigned long long n = atomic_load(&counts[s][c]);
            if (n) fprintf(out, "scope %d call %s count %llu ns %llu\n", s == SCOPES - 1 ? -1 : s, call_names[c], n,
                           atomic_load(&ticks[s][c]) * timebase.numer / timebase.denom);
        }
    fclose(out);
    rename(tmp, path);
}

static void *dump_every_second(void *arg) {
    for (;;) { sleep(1); dump(); }
}

__attribute__((constructor)) static void start(void) {
    mach_timebase_info(&timebase);
    scope_key_made = pthread_key_create(&scope_key, NULL) == 0;
    atexit(dump);
    if (getenv("SYSCOUNT_EVERY")) {
        pthread_t id;
        pthread_create(&id, NULL, dump_every_second, NULL);
    }
}

#define INTERPOSE(replacement, original) \
    __attribute__((used)) static struct { const void *a, *b; } interpose_##original \
        __attribute__((section("__DATA,__interpose"))) = {(const void *)replacement, (const void *)original};

#define TIMED(name, expression) ({ \
    uint64_t t0 = mach_absolute_time(); \
    __typeof__(expression) result = (expression); \
    int s = current_scope(); \
    atomic_fetch_add_explicit(&ticks[s][call_##name], mach_absolute_time() - t0, memory_order_relaxed); \
    atomic_fetch_add_explicit(&counts[s][call_##name], 1, memory_order_relaxed); \
    result; })

#define WRAP(ret, name, params, args) \
    static ret my_##name params { return TIMED(name, name args); } \
    INTERPOSE(my_##name, name)

static int my_open(const char *path, int flags, ...) {
    va_list ap; va_start(ap, flags); int mode = va_arg(ap, int); va_end(ap);
    return TIMED(open, open(path, flags, mode));
}
INTERPOSE(my_open, open)
static int my_openat(int fd, const char *path, int flags, ...) {
    va_list ap; va_start(ap, flags); int mode = va_arg(ap, int); va_end(ap);
    return TIMED(openat, openat(fd, path, flags, mode));
}
INTERPOSE(my_openat, openat)
static int my_fcntl(int fd, int cmd, ...) {
    va_list ap; va_start(ap, cmd); void *arg = va_arg(ap, void *); va_end(ap);
    return TIMED(fcntl, fcntl(fd, cmd, arg));
}
INTERPOSE(my_fcntl, fcntl)

WRAP(int, close, (int fd), (fd))
extern int close_nocancel(int) __asm("_close$NOCANCEL");
WRAP(int, close_nocancel, (int fd), (fd))
WRAP(int, stat, (const char *p, struct stat *s), (p, s))
WRAP(int, lstat, (const char *p, struct stat *s), (p, s))
WRAP(int, fstat, (int fd, struct stat *s), (fd, s))
WRAP(int, fstatat, (int fd, const char *p, struct stat *s, int f), (fd, p, s, f))
WRAP(ssize_t, getxattr, (const char *p, const char *n, void *v, size_t z, u_int32_t o, int f), (p, n, v, z, o, f))
WRAP(ssize_t, fgetxattr, (int fd, const char *n, void *v, size_t z, u_int32_t o, int f), (fd, n, v, z, o, f))
WRAP(int, setxattr, (const char *p, const char *n, const void *v, size_t z, u_int32_t o, int f), (p, n, v, z, o, f))
WRAP(int, fsetxattr, (int fd, const char *n, const void *v, size_t z, u_int32_t o, int f), (fd, n, v, z, o, f))
WRAP(int, removexattr, (const char *p, const char *n, int f), (p, n, f))
WRAP(int, fremovexattr, (int fd, const char *n, int f), (fd, n, f))
WRAP(ssize_t, listxattr, (const char *p, char *b, size_t z, int f), (p, b, z, f))
WRAP(ssize_t, flistxattr, (int fd, char *b, size_t z, int f), (fd, b, z, f))
WRAP(int, chmod, (const char *p, mode_t m), (p, m))
WRAP(int, fchmod, (int fd, mode_t m), (fd, m))
WRAP(int, fchmodat, (int fd, const char *p, mode_t m, int f), (fd, p, m, f))
WRAP(int, chown, (const char *p, uid_t u, gid_t g), (p, u, g))
WRAP(int, fchown, (int fd, uid_t u, gid_t g), (fd, u, g))
WRAP(int, lchown, (const char *p, uid_t u, gid_t g), (p, u, g))
WRAP(int, mkdir, (const char *p, mode_t m), (p, m))
WRAP(int, mkdirat, (int fd, const char *p, mode_t m), (fd, p, m))
WRAP(int, rmdir, (const char *p), (p))
WRAP(int, unlink, (const char *p), (p))
WRAP(int, unlinkat, (int fd, const char *p, int f), (fd, p, f))
WRAP(int, rename, (const char *a, const char *b), (a, b))
WRAP(int, renameat, (int fa, const char *a, int fb, const char *b), (fa, a, fb, b))
WRAP(int, renamex_np, (const char *a, const char *b, unsigned f), (a, b, f))
WRAP(int, renameatx_np, (int fa, const char *a, int fb, const char *b, unsigned f), (fa, a, fb, b, f))
WRAP(int, symlink, (const char *a, const char *b), (a, b))
WRAP(int, symlinkat, (const char *a, int fd, const char *b), (a, fd, b))
WRAP(ssize_t, readlink, (const char *p, char *b, size_t z), (p, b, z))
WRAP(ssize_t, readlinkat, (int fd, const char *p, char *b, size_t z), (fd, p, b, z))
WRAP(int, link, (const char *a, const char *b), (a, b))
WRAP(int, linkat, (int fa, const char *a, int fb, const char *b, int f), (fa, a, fb, b, f))
WRAP(ssize_t, read, (int fd, void *b, size_t z), (fd, b, z))
WRAP(ssize_t, pread, (int fd, void *b, size_t z, off_t o), (fd, b, z, o))
WRAP(ssize_t, readv, (int fd, const struct iovec *v, int n), (fd, v, n))
WRAP(ssize_t, preadv, (int fd, const struct iovec *v, int n, off_t o), (fd, v, n, o))
WRAP(ssize_t, write, (int fd, const void *b, size_t z), (fd, b, z))
WRAP(ssize_t, pwrite, (int fd, const void *b, size_t z, off_t o), (fd, b, z, o))
WRAP(ssize_t, writev, (int fd, const struct iovec *v, int n), (fd, v, n))
WRAP(ssize_t, pwritev, (int fd, const struct iovec *v, int n, off_t o), (fd, v, n, o))
WRAP(int, futimens, (int fd, const struct timespec t[2]), (fd, t))
WRAP(int, utimensat, (int fd, const char *p, const struct timespec t[2], int f), (fd, p, t, f))
WRAP(int, futimes, (int fd, const struct timeval t[2]), (fd, t))
WRAP(int, utimes, (const char *p, const struct timeval t[2]), (p, t))
WRAP(int, lutimes, (const char *p, const struct timeval t[2]), (p, t))
WRAP(int, ftruncate, (int fd, off_t o), (fd, o))
WRAP(int, truncate, (const char *p, off_t o), (p, o))
WRAP(int, fsync, (int fd), (fd))
WRAP(int, access, (const char *p, int m), (p, m))
WRAP(int, faccessat, (int fd, const char *p, int m, int f), (fd, p, m, f))
WRAP(off_t, lseek, (int fd, off_t o, int w), (fd, o, w))
WRAP(int, dup, (int fd), (fd))
WRAP(int, clonefile, (const char *a, const char *b, uint32_t f), (a, b, f))
WRAP(int, fclonefileat, (int fa, int fb, const char *b, uint32_t f), (fa, fb, b, f))
WRAP(DIR *, opendir, (const char *p), (p))
WRAP(DIR *, fdopendir, (int fd), (fd))
WRAP(struct dirent *, readdir, (DIR *d), (d))
WRAP(int, closedir, (DIR *d), (d))
WRAP(int, getattrlist, (const char *p, void *a, void *b, size_t z, unsigned int o), (p, a, b, z, o))
WRAP(int, fgetattrlist, (int fd, void *a, void *b, size_t z, unsigned int o), (fd, a, b, z, o))
WRAP(int, getattrlistbulk, (int fd, void *a, void *b, size_t z, uint64_t o), (fd, a, b, z, o))
