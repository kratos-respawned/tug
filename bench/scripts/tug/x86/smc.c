// x86-64 checks that a translator notices code written at run time, the way JIT runtimes write it.
// Usage: smc <patch|fresh|flip|mirror|remap> [seconds]. Exit 0 pass, 1 wrong result, 2 hang.
//   patch   one thread swaps a function's first 8 bytes in one store while others call it (HotSpot's not-entrant patch)
//   fresh   new code written over old code in a writable and executable page, then called
//   flip    the same, with the page made writable for the write and executable for the call
//   mirror  the same, written through a second, writable mapping of the page
//   remap   the same, with the writable mapping made for each write and removed after it (.NET's W^X)
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static const uint8_t return_one[8] = {0xb8, 1, 0, 0, 0, 0xc3, 0xcc, 0xcc};
static const uint8_t jump_to_return_two[8] = {0xe9, 3, 0, 0, 0, 0xcc, 0xcc, 0xcc};
static const uint8_t return_two[6] = {0xb8, 2, 0, 0, 0, 0xc3};

static uint8_t *code;
static atomic_ulong writes_started_and_finished, stale, torn, calls;
static volatile char stop;

static double now(void) {
  struct timespec time;
  clock_gettime(CLOCK_MONOTONIC, &time);
  return time.tv_sec + time.tv_nsec / 1e9;
}

static void *call_patched(void *unused) {
  int (*function)(void) = (int (*)(void))code;
  while (!stop) {
    unsigned long before = writes_started_and_finished;
    int result = function();
    unsigned long after = writes_started_and_finished;
    calls++;
    if (result != 1 && result != 2) torn++;
    else if (before == after && before % 2 == 0 && result != 1 + before / 2 % 2) stale++;
  }
  return NULL;
}

static void fail(int signal) {
  static const char message[] = "FAIL patch: ran code that was never written\n";
  if (write(1, message, sizeof(message) - 1)) _exit(1);
  _exit(1);
}

static void hang(int signal) {
  static const char message[] = "FAIL hang\n";
  if (write(1, message, sizeof(message) - 1)) _exit(2);
  _exit(2);
}

static int patch(double seconds) {
  code = mmap(NULL, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  memcpy(code, return_one, 8);
  memcpy(code + 8, return_two, 6);
  signal(SIGILL, fail);
  signal(SIGTRAP, fail);
  signal(SIGSEGV, fail);
  pthread_t callers[3];
  for (int i = 0; i < 3; i++) pthread_create(&callers[i], NULL, call_patched, NULL);
  uint64_t one, two;
  memcpy(&one, return_one, 8);
  memcpy(&two, jump_to_return_two, 8);
  unsigned long writes = 0;
  for (double end = now() + seconds; now() < end; writes++) {
    writes_started_and_finished++;
    __atomic_store_n((uint64_t *)code, writes % 2 ? one : two, __ATOMIC_SEQ_CST);
    writes_started_and_finished++;
    for (volatile int i = 0; i < 3000; i++) {}
  }
  stop = 1;
  for (int i = 0; i < 3; i++) pthread_join(callers[i], NULL);
  int wrong = stale || torn;
  printf("%s patch: writes=%lu calls=%lu stale=%lu torn=%lu\n", wrong ? "FAIL" : "PASS", writes, (unsigned long)calls,
         (unsigned long)stale, (unsigned long)torn);
  return wrong;
}

static int rewrite(const char *mode, double seconds) {
  uint8_t *writable = NULL;
  int memory = -1, remap = !strcmp(mode, "remap");
  if (remap || !strcmp(mode, "mirror")) {
    memory = memfd_create("code", 0);
    if (ftruncate(memory, 4096)) return 1;
    code = mmap(NULL, 4096, PROT_READ | PROT_EXEC, MAP_SHARED, memory, 0);
    if (!remap) writable = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, memory, 0);
  } else {
    code = writable = mmap(NULL, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  }
  int flip = !strcmp(mode, "flip");
  unsigned long wrong = 0, rounds = 0;
  for (double end = now() + seconds; now() < end; rounds++) {
    uint32_t value = rounds * 2654435761u;
    unsigned slot = rounds % 16 * 16;
    if (flip) mprotect(code, 4096, PROT_READ | PROT_WRITE);
    if (remap) writable = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, memory, 0);
    writable[slot] = 0xb8;
    memcpy(writable + slot + 1, &value, 4);
    writable[slot + 5] = 0xc3;
    if (flip) mprotect(code, 4096, PROT_READ | PROT_EXEC);
    if (remap) munmap(writable, 4096);
    wrong += ((uint32_t (*)(void))(code + slot))() != value;
  }
  printf("%s %s: rounds=%lu wrong=%lu\n", wrong ? "FAIL" : "PASS", mode, rounds, wrong);
  return wrong != 0;
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "";
  double seconds = argc > 2 ? atof(argv[2]) : 5;
  signal(SIGALRM, hang);
  alarm(seconds * 4 + 30);
  if (!strcmp(mode, "patch")) return patch(seconds);
  if (!strcmp(mode, "fresh") || !strcmp(mode, "flip") || !strcmp(mode, "mirror") || !strcmp(mode, "remap")) return rewrite(mode, seconds);
  fprintf(stderr, "usage: smc <patch|fresh|flip|mirror|remap> [seconds]\n");
  return 64;
}
