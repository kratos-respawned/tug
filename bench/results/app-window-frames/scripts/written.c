// written <pid>: bytes the process wrote to disk and logical writes, from proc_pid_rusage.
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    struct rusage_info_v4 info;
    if (proc_pid_rusage(atoi(argv[1]), RUSAGE_INFO_V4, (rusage_info_t *)&info) != 0) { perror("rusage"); return 1; }
    printf("%llu %llu\n", info.ri_diskio_byteswritten, info.ri_logical_writes);
    return 0;
}
