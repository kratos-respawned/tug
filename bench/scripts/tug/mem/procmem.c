// Prints a process's memory as macOS accounts it, without stopping it: footprint MB, resident MB, CPU seconds.
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    struct rusage_info_v4 usage;
    if (proc_pid_rusage(atoi(argv[1]), RUSAGE_INFO_V4, (rusage_info_t *)&usage)) return 1;
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    double cpu = (double)(usage.ri_user_time + usage.ri_system_time) * timebase.numer / timebase.denom / 1e9;
    printf("%.0f %.0f %.2f\n", usage.ri_phys_footprint / 1048576.0, usage.ri_resident_size / 1048576.0, cpu);
    return 0;
}
