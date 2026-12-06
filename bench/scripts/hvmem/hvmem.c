// How macOS counts guest memory under Hypervisor.framework, and what gives it back.
// usage: hvmem <backing> <step> [<step> ...]
// Each step prints the process footprint and the system's free memory after it ran.
#include <Hypervisor/Hypervisor.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

extern kern_return_t mach_memory_entry_ownership(mach_port_t entry, task_t owner, int ledger_tag, int ledger_flags);

#define RAM_BASE 0x80000000ull
#define RAM_SIZE (1ull << 30)
#define WORK_OFFSET (64ull << 20)
#define WORK_SIZE (512ull << 20)
#define HOST_PAGE 16384ull
#define MB(x) ((double)(x) / 1048576.0)

static uint8_t *ram;
static hv_vcpu_t vcpu;
static hv_vcpu_exit_t *vcpu_exit;
static uint64_t block_size = 0;

static const uint32_t write_loop[] = {0x39000003, 0x8b020000, 0xeb01001f, 0x54ffffa3, 0xd4000002};
static const uint32_t read_loop[] = {0x39400003, 0x8b020000, 0xeb01001f, 0x54ffffa3, 0xd4000002};

static void check(hv_return_t result, const char *what) {
    if (result != HV_SUCCESS) {
        fprintf(stderr, "%s: %x\n", what, result);
        exit(1);
    }
}

static uint64_t system_free_pages(void) {
    vm_statistics64_data_t stats;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&stats, &count);
    return stats.free_count + stats.speculative_count + stats.external_page_count + stats.purgeable_count;
}

static void report(const char *step) {
    static uint64_t last_footprint, last_free;
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    vm_statistics64_data_t stats;
    mach_msg_type_number_t stats_count = HOST_VM_INFO64_COUNT;
    host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&stats, &stats_count);
    uint64_t free_bytes = system_free_pages() * HOST_PAGE;
    printf("%-34s footprint %7.0f (%+6.0f)  internal %6.0f  reusable %5.0f  compressed %5.0f  resident %6.0f | system: available %6.0f (%+6.0f) compressor %5.0f\n",
           step, MB(info.phys_footprint), MB((int64_t)(info.phys_footprint - last_footprint)), MB(info.internal),
           MB(info.reusable), MB(info.compressed), MB(info.resident_size), MB(free_bytes),
           MB((int64_t)(free_bytes - last_free)), MB(stats.compressor_page_count * HOST_PAGE));
    fflush(stdout);
    last_footprint = info.phys_footprint;
    last_free = free_bytes;
}

static void run_guest(const uint32_t *code, uint64_t code_offset, uint64_t start, uint64_t end, uint64_t step, uint8_t value) {
    memcpy(ram + code_offset, code, 5 * sizeof(uint32_t));
    check(hv_vcpu_set_reg(vcpu, HV_REG_PC, RAM_BASE + code_offset), "pc");
    check(hv_vcpu_set_reg(vcpu, HV_REG_CPSR, 0x3c5), "cpsr");
    check(hv_vcpu_set_reg(vcpu, HV_REG_X0, RAM_BASE + start), "x0");
    check(hv_vcpu_set_reg(vcpu, HV_REG_X1, RAM_BASE + end), "x1");
    check(hv_vcpu_set_reg(vcpu, HV_REG_X2, step), "x2");
    check(hv_vcpu_set_reg(vcpu, HV_REG_X3, value), "x3");
    for (;;) {
        check(hv_vcpu_run(vcpu), "run");
        if (vcpu_exit->reason == HV_EXIT_REASON_EXCEPTION && (vcpu_exit->exception.syndrome >> 26) == 0x16) return;
        if (vcpu_exit->reason == HV_EXIT_REASON_VTIMER_ACTIVATED) continue;
        fprintf(stderr, "guest stopped: reason %d syndrome %llx address %llx\n", vcpu_exit->reason,
                vcpu_exit->exception.syndrome, vcpu_exit->exception.physical_address);
        exit(1);
    }
}

static int purgeable_blocks = 0;

static void fresh_block(uint8_t *at) {
    mach_vm_address_t address = (mach_vm_address_t)at;
    if (purgeable_blocks) {
        kern_return_t result = mach_vm_allocate(mach_task_self(), &address, block_size, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE | VM_FLAGS_PURGABLE);
        if (result) { fprintf(stderr, "allocate: %x\n", result); exit(1); }
    } else {
        mmap(at, block_size, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANON, -1, 0);
    }
}

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

static uint8_t *map_backing(const char *backing) {
    mach_vm_address_t address = 0;
    if (!strcmp(backing, "anon")) {
        return mmap(NULL, RAM_SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    }
    if (!strcmp(backing, "shared")) {
        return mmap(NULL, RAM_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANON, -1, 0);
    }
    if (!strncmp(backing, "pblocks", 7)) {
        block_size = strtoull(backing + 7, NULL, 0) << 10;
        purgeable_blocks = 1;
        if (mach_vm_allocate(mach_task_self(), &address, RAM_SIZE, VM_FLAGS_ANYWHERE)) return MAP_FAILED;
        for (uint64_t offset = 0; offset < RAM_SIZE; offset += block_size) fresh_block((uint8_t *)address + offset);
        return (uint8_t *)address;
    }
    if (!strncmp(backing, "blocks", 6)) {
        block_size = strtoull(backing + 6, NULL, 0) << 10;
        uint8_t *base = mmap(NULL, RAM_SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        for (uint64_t offset = 0; offset < RAM_SIZE; offset += block_size)
            mmap(base + offset, block_size, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE | MAP_ANON, -1, 0);
        return base;
    }
    if (!strcmp(backing, "purgeable")) {
        if (mach_vm_allocate(mach_task_self(), &address, RAM_SIZE, VM_FLAGS_ANYWHERE | VM_FLAGS_PURGABLE)) return MAP_FAILED;
        return (uint8_t *)address;
    }
    if (!strcmp(backing, "entry") || !strcmp(backing, "owned")) {
        memory_object_size_t size = RAM_SIZE;
        mach_port_t entry = MACH_PORT_NULL;
        int flags = MAP_MEM_NAMED_CREATE | VM_PROT_READ | VM_PROT_WRITE;
        if (!strcmp(backing, "owned")) flags |= MAP_MEM_LEDGER_TAGGED;
        if (mach_make_memory_entry_64(mach_task_self(), &size, 0, flags, &entry, MACH_PORT_NULL)) return MAP_FAILED;
        if (!strcmp(backing, "owned")) {
            kern_return_t owned = mach_memory_entry_ownership(entry, mach_task_self(), VM_LEDGER_TAG_DEFAULT, 0);
            if (owned) fprintf(stderr, "ownership: %x\n", owned);
        }
        if (mach_vm_map(mach_task_self(), &address, RAM_SIZE, 0, VM_FLAGS_ANYWHERE, entry, 0, FALSE,
                        VM_PROT_READ | VM_PROT_WRITE, VM_PROT_READ | VM_PROT_WRITE, VM_INHERIT_NONE)) return MAP_FAILED;
        return (uint8_t *)address;
    }
    return MAP_FAILED;
}

static void host_touch(int write) {
    volatile uint8_t sum = 0;
    for (uint64_t offset = 0; offset < WORK_SIZE; offset += 4096) {
        if (write) ram[WORK_OFFSET + offset] = 2;
        else sum += ram[WORK_OFFSET + offset];
    }
}

static void host_pread(void) {
    int file = open("/dev/zero", O_RDONLY);
    for (uint64_t offset = 0; offset < WORK_SIZE; offset += 1 << 20)
        pread(file, ram + WORK_OFFSET + offset, 1 << 20, 0);
    close(file);
}

static void advise(int advice, uint64_t piece) {
    for (uint64_t offset = 0; offset < WORK_SIZE; offset += piece)
        if (madvise(ram + WORK_OFFSET + offset, piece, advice)) {
            perror("madvise");
            return;
        }
}

static void guest_unmap(uint64_t piece) {
    for (uint64_t offset = 0; offset < WORK_SIZE; offset += piece)
        check(hv_vm_unmap(RAM_BASE + WORK_OFFSET + offset, piece), "unmap");
}

static void guest_map(uint64_t piece) {
    for (uint64_t offset = 0; offset < WORK_SIZE; offset += piece)
        check(hv_vm_map(ram + WORK_OFFSET + offset, RAM_BASE + WORK_OFFSET + offset, piece,
                        HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC), "map");
}

static void replace_blocks(void) {
    for (uint64_t offset = 0; offset < WORK_SIZE; offset += block_size) {
        check(hv_vm_unmap(RAM_BASE + WORK_OFFSET + offset, block_size), "unmap");
        fresh_block(ram + WORK_OFFSET + offset);
        check(hv_vm_map(ram + WORK_OFFSET + offset, RAM_BASE + WORK_OFFSET + offset, block_size,
                        HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC), "map");
    }
}

static void purge_blocks(void) {
    for (uint64_t offset = 0; offset < WORK_SIZE; offset += block_size) {
        int state = VM_PURGABLE_EMPTY;
        kern_return_t result = mach_vm_purgable_control(mach_task_self(), (mach_vm_address_t)(ram + WORK_OFFSET + offset), VM_PURGABLE_SET_STATE, &state);
        if (result) { fprintf(stderr, "purge: %x\n", result); return; }
        state = VM_PURGABLE_NONVOLATILE;
        mach_vm_purgable_control(mach_task_self(), (mach_vm_address_t)(ram + WORK_OFFSET + offset), VM_PURGABLE_SET_STATE, &state);
    }
}

static void remap_over_itself(void) {
    mach_vm_address_t target = (mach_vm_address_t)(ram + WORK_OFFSET);
    vm_prot_t current, maximum;
    kern_return_t result = mach_vm_remap(mach_task_self(), &target, WORK_SIZE, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE,
                                         mach_task_self(), target, FALSE, &current, &maximum, VM_INHERIT_NONE);
    if (result) fprintf(stderr, "remap: %x\n", result);
}

static void object_pages(void) {
    uint64_t resident = 0, reusable = 0, dirtied = 0, swapped = 0;
    mach_vm_address_t address = (mach_vm_address_t)(ram + WORK_OFFSET);
    mach_vm_address_t end = address + WORK_SIZE;
    while (address < end) {
        mach_vm_size_t size = 0;
        vm_region_extended_info_data_t info;
        mach_msg_type_number_t count = VM_REGION_EXTENDED_INFO_COUNT;
        mach_port_t object = MACH_PORT_NULL;
        if (mach_vm_region(mach_task_self(), &address, &size, VM_REGION_EXTENDED_INFO, (vm_region_info_t)&info, &count, &object)) break;
        resident += info.pages_resident;
        reusable += info.pages_reusable;
        dirtied += info.pages_dirtied;
        swapped += info.pages_swapped_out;
        address += size;
    }
    printf("pages in the objects of the range, MB: resident %.0f reusable %.0f dirtied %.0f compressed %.0f\n",
           MB(resident * HOST_PAGE), MB(reusable * HOST_PAGE), MB(dirtied * HOST_PAGE), MB(swapped * HOST_PAGE));
}

static int guest_sees(uint8_t value) {
    run_guest(read_loop, 0x100, WORK_OFFSET, WORK_OFFSET + 4096, 4096, 0);
    uint64_t seen;
    hv_vcpu_get_reg(vcpu, HV_REG_X3, &seen);
    return (uint8_t)seen == value;
}

int main(int argc, char **argv) {
    if (argc < 3) return 2;
    usleep(1100000);
    vm_statistics64_data_t before;
    mach_msg_type_number_t before_count = HOST_VM_INFO64_COUNT;
    host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&before, &before_count);
    ram = map_backing(argv[1]);
    if (ram == MAP_FAILED) {
        fprintf(stderr, "no such backing or it failed: %s\n", argv[1]);
        return 1;
    }
    check(hv_vm_create(NULL), "vm");
    double map_start = now();
    if (block_size) {
        for (uint64_t offset = 0; offset < RAM_SIZE; offset += block_size)
            check(hv_vm_map(ram + offset, RAM_BASE + offset, block_size, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC), "map");
    } else {
        check(hv_vm_map(ram, RAM_BASE, RAM_SIZE, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC), "map");
    }
    printf("mapped into the guest in %.3f s\n", now() - map_start);
    usleep(1100000);
    vm_statistics64_data_t after;
    host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&after, &before_count);
    printf("kernel wired memory grew %.1f MB while mapping\n", MB(((int64_t)after.wire_count - (int64_t)before.wire_count) * HOST_PAGE));
    check(hv_vcpu_create(&vcpu, &vcpu_exit, NULL), "vcpu");
    report("start");
    for (int index = 2; index < argc; index++) {
        const char *step = argv[index];
        double step_start = now();
        if (!strcmp(step, "guest-write")) run_guest(write_loop, 0, WORK_OFFSET, WORK_OFFSET + WORK_SIZE, 4096, 1);
        else if (!strcmp(step, "guest-write-again")) run_guest(write_loop, 0, WORK_OFFSET, WORK_OFFSET + WORK_SIZE, 4096, 3);
        else if (!strcmp(step, "guest-read")) run_guest(read_loop, 0x100, WORK_OFFSET, WORK_OFFSET + WORK_SIZE, 4096, 0);
        else if (!strcmp(step, "host-read")) host_touch(0);
        else if (!strcmp(step, "host-write")) host_touch(1);
        else if (!strcmp(step, "host-pread")) host_pread();
        else if (!strcmp(step, "free")) advise(MADV_FREE, WORK_SIZE);
        else if (!strcmp(step, "free-reusable")) advise(MADV_FREE_REUSABLE, WORK_SIZE);
        else if (!strcmp(step, "free-reusable-16k")) advise(MADV_FREE_REUSABLE, HOST_PAGE);
        else if (!strcmp(step, "reuse")) advise(MADV_FREE_REUSE, WORK_SIZE);
        else if (!strcmp(step, "dontneed")) advise(MADV_DONTNEED, WORK_SIZE);
        else if (!strcmp(step, "pageout")) advise(MADV_PAGEOUT, WORK_SIZE);
        else if (!strcmp(step, "zero")) advise(MADV_ZERO, WORK_SIZE);
        else if (!strcmp(step, "protect-none-rw")) {
            mprotect(ram + WORK_OFFSET, WORK_SIZE, PROT_NONE);
            mprotect(ram + WORK_OFFSET, WORK_SIZE, PROT_READ | PROT_WRITE);
        } else if (!strcmp(step, "remap")) remap_over_itself();
        else if (!strcmp(step, "guest-unmap")) guest_unmap(WORK_SIZE);
        else if (!strcmp(step, "guest-map")) guest_map(WORK_SIZE);
        else if (!strcmp(step, "guest-unmap-16k")) guest_unmap(HOST_PAGE);
        else if (!strcmp(step, "guest-map-16k")) guest_map(HOST_PAGE);
        else if (!strcmp(step, "replace")) replace_blocks();
        else if (!strcmp(step, "purge")) purge_blocks();
        else if (!strcmp(step, "sleep")) sleep(5);
        else if (!strcmp(step, "pause")) { printf("pid %d, press return\n", getpid()); getchar(); }
        else if (!strcmp(step, "pages?")) { object_pages(); continue; }
        else if (!strcmp(step, "kept?")) { printf("guest still sees its data: %s\n", guest_sees(1) ? "yes" : "no"); continue; }
        else { fprintf(stderr, "unknown step %s\n", step); return 2; }
        char label[64];
        snprintf(label, sizeof label, "%s %.3fs", step, now() - step_start);
        usleep(1100000);
        report(label);
    }
    return 0;
}
