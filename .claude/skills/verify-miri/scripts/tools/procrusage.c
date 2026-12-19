/* Sample Darwin proc_pid_rusage (RUSAGE_INFO_V4) metrics for one or more PIDs without sudo.
 * Usage: procrusage <pid> [<pid> ...]
 */
#include <inttypes.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <time.h>

static uint64_t abstime_to_ns(uint64_t ticks, mach_timebase_info_data_t tb) {
    return (uint64_t)(((__uint128_t)ticks * tb.numer) / tb.denom);
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: procrusage <pid> [<pid> ...]\n");
        return 2;
    }
    mach_timebase_info_data_t tb;
    if (mach_timebase_info(&tb) != KERN_SUCCESS || tb.denom == 0) {
        fprintf(stderr, "procrusage: mach_timebase_info failed\n");
        return 1;
    }
    uint64_t wall_ns = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    printf("{\"wall_ns\": %" PRIu64 ", \"pids\": {", wall_ns);
    for (int i = 1; i < argc; i++) {
        char *end = NULL;
        long parsed = strtol(argv[i], &end, 10);
        if (!end || *end != '\0' || parsed <= 0) {
            fprintf(stderr, "procrusage: invalid pid %s\n", argv[i]);
            return 2;
        }
        pid_t pid = (pid_t)parsed;
        if (i > 1) {
            printf(", ");
        }
        struct rusage_info_v4 info;
        if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&info) != 0) {
            printf("\"%d\": {\"pid\": %d, \"alive\": false}", pid, pid);
            continue;
        }
        uint64_t user_ns = abstime_to_ns(info.ri_user_time, tb);
        uint64_t system_ns = abstime_to_ns(info.ri_system_time, tb);
        uint64_t cpu_ns = user_ns + system_ns;
        uint64_t wakeups = info.ri_pkg_idle_wkups + info.ri_interrupt_wkups;
        printf("\"%d\": {\"pid\": %d, \"alive\": true, \"user_ns\": %" PRIu64
               ", \"system_ns\": %" PRIu64 ", \"cpu_ns\": %" PRIu64
               ", \"instructions\": %" PRIu64 ", \"cycles\": %" PRIu64
               ", \"wakeups\": %" PRIu64 ", \"pkg_idle_wkups\": %" PRIu64
               ", \"interrupt_wkups\": %" PRIu64 ", \"phys_footprint_bytes\": %" PRIu64
               ", \"resident_bytes\": %" PRIu64 "}",
               pid, pid, user_ns, system_ns, cpu_ns,
               info.ri_instructions, info.ri_cycles, wakeups,
               info.ri_pkg_idle_wkups, info.ri_interrupt_wkups,
               info.ri_phys_footprint, info.ri_resident_size);
    }
    printf("}}\n");
    return 0;
}
