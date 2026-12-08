#include "MemoryBackend.h"
#include <inttypes.h>
#include <stdio.h>
/* One-shot observer. It accepts no input, starts no service, and changes no settings. */
int main(int argc, char **argv) {
    (void)argv;
    if (argc!=1) return 2;
    MBObservation v=mb_observe();
    printf("{\"scope\":\"read_only\",\"swap\":{\"state\":\"%s\",\"errno\":%d",
           mb_state_name(v.swap_state),v.swap_errno);
    if(v.swap_state==MB_AVAILABLE)
        printf(",\"allocatedBytes\":%" PRIu64 ",\"usedBytes\":%" PRIu64
               ",\"freeBytes\":%" PRIu64 ",\"pageSize\":%" PRIu32,
               v.allocated_swap_bytes,v.used_swap_bytes,v.free_swap_bytes,v.page_size);
    printf("},\"processHeadroom\":{\"available\":%s",v.process_headroom_available?"true":"false");
    if(v.process_headroom_available)
        printf(",\"bytes\":%" PRIu64,v.process_headroom_bytes);
    puts("},\"capabilities\":{\"swapCapacityAdjustment\":false,\"swapReclaimControl\":false,"
         "\"wholeAppSwap\":false,\"otherAppProtection\":false,\"policyRestore\":false},"
         "\"policyApplied\":false}");
    return ferror(stdout)?1:0;
}
