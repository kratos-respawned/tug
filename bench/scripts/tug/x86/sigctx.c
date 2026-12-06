// x86-64 signal context checks for a translator, modelled on what Go, .NET and HotSpot do.
// Usage: sigctx <redirect|inject|edit|frame|prompt|poll|null> [seconds]. Exit 0 pass, 1 wrong result, 2 hang.
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

uint64_t mix(uint64_t rounds);
uint64_t count_edits(volatile char *stop);
uint64_t poll_loop(void *page, uint64_t rounds);
uint64_t load_field(void *object);
void injected_call(void);
void resume_at_saved_rip(void);
extern char mix_start[], mix_end[], count_start[], count_end[], poll_load[], poll_resume[], null_load[], null_recover[];
uint64_t saved_rip;
uint64_t injected_calls;

__asm__(
  ".text\n"
  ".globl mix, mix_start, mix_end\n"
  "mix:\n"
  "  push %rbx\n  push %r12\n  push %r13\n  sub $32, %rsp\n"
  "  xor %eax, %eax\n  xor %ebx, %ebx\n  pxor %xmm0, %xmm0\n"
  "  movabs $0x9E3779B97F4A7C15, %r12\n  mov %rsp, %r13\n  movq $0, (%r13)\n"
  "mix_start:\n"
  "1:\n"
  "  add $1, %rax\n"
  "  adc %rax, %rbx\n"
  "  mov %rbx, %rdx\n"
  "  imul %r12, %rdx\n"
  "  xor %rdx, %rax\n"
  "  rol $7, %rax\n"
  "  push %rax\n"
  "  add %rbx, (%rsp)\n"
  "  pop %rdx\n"
  "  add %rdx, %rax\n"
  "  incq (%r13)\n"
  "  xadd %rbx, (%r13)\n"
  "  movq %rax, %xmm1\n"
  "  paddq %xmm1, %xmm0\n"
  "  cmp %rbx, %rax\n"
  "  sbb %rdx, %rdx\n"
  "  add %rdx, %rbx\n"
  "  sub $1, %rdi\n"
  "  jnz 1b\n"
  "mix_end:\n"
  "  movq %xmm0, %rdx\n  xor %rdx, %rax\n  xor %rbx, %rax\n  xor (%r13), %rax\n"
  "  add $32, %rsp\n  pop %r13\n  pop %r12\n  pop %rbx\n  ret\n"

  ".globl count_edits, count_start, count_end\n"
  "count_edits:\n"
  "  push %r15\n  xor %r15d, %r15d\n  xor %eax, %eax\n"
  "count_start:\n"
  "1:\n"
  "  add $1, %rax\n"
  "  imul $3, %rax, %rax\n"
  "  cmpb $0, (%rdi)\n"
  "  je 1b\n"
  "count_end:\n"
  "  mov %r15, %rax\n  pop %r15\n  ret\n"

  ".globl resume_at_saved_rip\n"
  "resume_at_saved_rip:\n"
  "  jmp *saved_rip(%rip)\n"

  ".globl injected_call\n"
  "injected_call:\n"
  "  pushfq\n"
  "  push %rax\n  push %rcx\n  push %rdx\n  push %rbx\n  push %rbp\n  push %rsi\n  push %rdi\n"
  "  push %r8\n  push %r9\n  push %r10\n  push %r11\n  push %r12\n  push %r13\n  push %r14\n  push %r15\n"
  "  xor %eax, %eax\n  xor %ecx, %ecx\n  xor %edx, %edx\n  xor %ebx, %ebx\n  xor %esi, %esi\n  xor %edi, %edi\n"
  "  xor %r8d, %r8d\n  xor %r9d, %r9d\n  xor %r10d, %r10d\n  xor %r11d, %r11d\n  xor %r12d, %r12d\n  xor %r13d, %r13d\n"
  "  lock incq injected_calls(%rip)\n"
  "  pop %r15\n  pop %r14\n  pop %r13\n  pop %r12\n  pop %r11\n  pop %r10\n  pop %r9\n  pop %r8\n"
  "  pop %rdi\n  pop %rsi\n  pop %rbp\n  pop %rbx\n  pop %rdx\n  pop %rcx\n  pop %rax\n"
  "  popfq\n"
  "  ret\n"

  ".globl poll_loop, poll_load, poll_resume\n"
  "poll_loop:\n"
  "  push %rbx\n  push %r12\n  push %r13\n  push %r14\n  push %r15\n"
  "  movabs $0x1111111111111111, %rbx\n  movabs $0x2222222222222222, %r12\n  movabs $0x3333333333333333, %r13\n"
  "  movabs $0x4444444444444444, %r14\n  xor %r15d, %r15d\n"
  "1:\n"
  "  add $1, %r15\n"
  "  lea (%r15,%r15,2), %rcx\n"
  "poll_load:\n"
  "  test %eax, (%rdi)\n"
  "poll_resume:\n"
  "  sub $1, %rsi\n"
  "  jnz 1b\n"
  "  mov %r15, %rax\n"
  "  pop %r15\n  pop %r14\n  pop %r13\n  pop %r12\n  pop %rbx\n  ret\n"

  ".globl load_field, null_load, null_recover\n"
  "load_field:\n"
  "  push %rbx\n  movabs $0x5555555555555555, %rbx\n  mov $7, %ecx\n  add $1, %rcx\n"
  "null_load:\n"
  "  mov 8(%rdi), %rax\n"
  "  add %rcx, %rax\n  pop %rbx\n  ret\n"
  "null_recover:\n"
  "  mov $-1, %rax\n  pop %rbx\n  ret\n"
);

static pid_t worker_tid;
static volatile char stop;
static atomic_ulong signals_in_range, context_errors;
static void *poll_page;

static int in_range(uint64_t rip, char *start, char *end) {
  return rip >= (uint64_t)start && rip < (uint64_t)end;
}

static void redirect(int signal, siginfo_t *info, void *context) {
  greg_t *regs = ((ucontext_t *)context)->uc_mcontext.gregs;
  if (!in_range(regs[REG_RIP], mix_start, mix_end)) return;
  signals_in_range++;
  saved_rip = regs[REG_RIP];
  regs[REG_RIP] = (greg_t)resume_at_saved_rip;
}

static void inject(int signal, siginfo_t *info, void *context) {
  greg_t *regs = ((ucontext_t *)context)->uc_mcontext.gregs;
  if (!in_range(regs[REG_RIP], mix_start, mix_end)) return;
  signals_in_range++;
  regs[REG_RSP] -= 8;
  *(uint64_t *)regs[REG_RSP] = regs[REG_RIP];
  regs[REG_RIP] = (greg_t)injected_call;
}

static void edit(int signal, siginfo_t *info, void *context) {
  greg_t *regs = ((ucontext_t *)context)->uc_mcontext.gregs;
  if (!in_range(regs[REG_RIP], count_start, count_end)) return;
  signals_in_range++;
  regs[REG_R15]++;
}

static void nothing(int signal, siginfo_t *info, void *context) {
  signals_in_range++;
}

static void check_poll(int signal, siginfo_t *info, void *context) {
  greg_t *regs = ((ucontext_t *)context)->uc_mcontext.gregs;
  signals_in_range++;
  if (info->si_addr != poll_page || regs[REG_RIP] != (greg_t)poll_load || regs[REG_RBX] != 0x1111111111111111 ||
      regs[REG_R12] != 0x2222222222222222 || regs[REG_R13] != 0x3333333333333333 || regs[REG_R14] != 0x4444444444444444 ||
      regs[REG_RCX] != 3 * regs[REG_R15] || regs[REG_RDI] != (greg_t)poll_page)
    context_errors++;
  mprotect(poll_page, 4096, PROT_READ);
  regs[REG_RIP] = (greg_t)poll_resume;
}

static void check_null(int signal, siginfo_t *info, void *context) {
  greg_t *regs = ((ucontext_t *)context)->uc_mcontext.gregs;
  signals_in_range++;
  if (info->si_addr != (void *)8 || regs[REG_RIP] != (greg_t)null_load || regs[REG_RBX] != 0x5555555555555555 || regs[REG_RCX] != 8 ||
      regs[REG_RDI] != 0)
    context_errors++;
  regs[REG_RIP] = (greg_t)null_recover;
}

static void handle(int signal, void (*handler)(int, siginfo_t *, void *)) {
  struct sigaction action = {.sa_sigaction = handler, .sa_flags = SA_SIGINFO | SA_RESTART};
  sigaction(signal, &action, NULL);
}

static double now(void) {
  struct timespec time;
  clock_gettime(CLOCK_MONOTONIC, &time);
  return time.tv_sec + time.tv_nsec / 1e9;
}

static void nap(long nanoseconds) {
  struct timespec time = {0, nanoseconds};
  nanosleep(&time, NULL);
}

static void *send_signals(void *unused) {
  while (!stop) {
    syscall(SYS_tgkill, getpid(), worker_tid, SIGURG);
    nap(20000);
  }
  return NULL;
}

static atomic_ulong late_signals;

static void *send_and_wait_for_handler(void *unused) {
  while (!stop) {
    unsigned long before = signals_in_range;
    syscall(SYS_tgkill, getpid(), worker_tid, SIGURG);
    double deadline = now() + 0.03;
    while (signals_in_range == before && now() < deadline) nap(100000);
    late_signals += signals_in_range == before;
    nap(1700000);
  }
  return NULL;
}

static void *stop_later(void *unused) {
  nap(200000000);
  stop = 1;
  return NULL;
}

static void *arm_poll_page(void *unused) {
  while (!stop) {
    mprotect(poll_page, 4096, PROT_NONE);
    nap(50000);
  }
  return NULL;
}

#define FRAME_WORDS 96
#define DEPTH 12
static atomic_ulong overwritten_frames;

static __attribute__((noinline)) void spin(void) {
  for (volatile int i = 0; i < 20000; i++) {}
}

static __attribute__((noinline)) void descend(int depth) {
  volatile uint64_t frame[FRAME_WORDS];
  for (int i = 0; i < FRAME_WORDS; i++) frame[i] = 0x5a5a000000000000 ^ (uint64_t)depth << 32 ^ i;
  if (depth < DEPTH) descend(depth + 1);
  else spin();
  for (int i = 0; i < FRAME_WORDS; i++)
    if (frame[i] != (0x5a5a000000000000 ^ (uint64_t)depth << 32 ^ i)) {
      overwritten_frames++;
      break;
    }
}

static void hang(int signal) {
  static const char message[] = "FAIL hang\n";
  if (write(1, message, sizeof(message) - 1)) _exit(2);
  _exit(2);
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "";
  double seconds = argc > 2 ? atof(argv[2]) : 5;
  signal(SIGALRM, hang);
  alarm(seconds * 4 + 30);
  worker_tid = syscall(SYS_gettid);
  pthread_t helper;
  unsigned long wrong = 0, rounds = 0;
  double end = now() + seconds;

  if (!strcmp(mode, "redirect") || !strcmp(mode, "inject")) {
    uint64_t want = mix(100000);
    handle(SIGURG, !strcmp(mode, "inject") ? inject : redirect);
    pthread_create(&helper, NULL, send_signals, NULL);
    for (; now() < end; rounds++) wrong += mix(100000) != want;
    if (!strcmp(mode, "inject") && injected_calls != signals_in_range) wrong++;
  } else if (!strcmp(mode, "edit")) {
    handle(SIGURG, edit);
    for (; now() < end; rounds++) {
      stop = 0;
      unsigned long before = signals_in_range;
      pthread_create(&helper, NULL, send_signals, NULL);
      pthread_t stopper;
      pthread_create(&stopper, NULL, stop_later, NULL);
      uint64_t seen = count_edits(&stop);
      pthread_join(stopper, NULL);
      pthread_join(helper, NULL);
      wrong += seen != signals_in_range - before;
    }
    stop = 1;
    helper = 0;
  } else if (!strcmp(mode, "frame")) {
    handle(SIGURG, nothing);
    pthread_create(&helper, NULL, send_signals, NULL);
    for (; now() < end; rounds++) {
      spin();
      descend(0);
    }
    wrong = overwritten_frames;
  } else if (!strcmp(mode, "prompt")) {
    handle(SIGURG, nothing);
    pthread_create(&helper, NULL, send_and_wait_for_handler, NULL);
    for (; now() < end; rounds++) {
      spin();
      nap(100000000);
    }
    wrong = late_signals;
  } else if (!strcmp(mode, "poll")) {
    poll_page = mmap(NULL, 4096, PROT_READ, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    handle(SIGSEGV, check_poll);
    pthread_create(&helper, NULL, arm_poll_page, NULL);
    for (; now() < end; rounds++) wrong += poll_loop(poll_page, 1000000) != 1000000;
    wrong += context_errors;
  } else if (!strcmp(mode, "null")) {
    handle(SIGSEGV, check_null);
    uint64_t object[2] = {0, 34};
    for (; now() < end; rounds++) wrong += load_field(object) != 42 || load_field(NULL) != (uint64_t)-1;
    wrong += context_errors;
    helper = 0;
  } else {
    fprintf(stderr, "usage: sigctx <redirect|inject|edit|frame|prompt|poll|null> [seconds]\n");
    return 64;
  }

  stop = 1;
  if (helper) pthread_join(helper, NULL);
  printf("%s %s: rounds=%lu signals=%lu wrong=%lu\n", wrong || !signals_in_range ? "FAIL" : "PASS", mode, rounds,
         (unsigned long)signals_in_range, wrong);
  return wrong || !signals_in_range ? 1 : 0;
}
