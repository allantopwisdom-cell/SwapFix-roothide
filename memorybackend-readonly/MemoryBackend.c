#include "MemoryBackend.h"
#include <errno.h>
#include <stddef.h>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#include <sys/sysctl.h>
#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST
#include <os/proc.h>
#endif
/* RC1 read-only ABI layout, validated against the returned byte count. */
typedef struct {
    uint64_t total, avail, used;
    uint32_t pagesize;
    int32_t encrypted;
} MBSwapRecord;
_Static_assert(sizeof(MBSwapRecord)==32, "unexpected swap record layout");
#endif
MBObservation mb_observe(void) {
    MBObservation v={0};
#if defined(__APPLE__)
    MBSwapRecord u={0};
    size_t length=sizeof(u);
    if (sysctlbyname("vm.swapusage",&u,&length,NULL,0)!=0) {
        v.swap_errno=errno;
        v.swap_state=(errno==EPERM || errno==EACCES)?MB_ACCESS_DENIED:MB_READ_FAILED;
    } else if (length!=sizeof(u)) {
        v.swap_state=MB_SIZE_MISMATCH;
    } else {
        v.swap_state=MB_AVAILABLE;
        v.allocated_swap_bytes=u.total;
        v.used_swap_bytes=u.used;
        v.free_swap_bytes=u.avail;
        v.page_size=u.pagesize;
    }
#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST
    v.process_headroom_bytes=(uint64_t)os_proc_available_memory();
    v.process_headroom_available=true;
#endif
#endif
    return v;
}
const char *mb_state_name(MBReadState state) {
    switch(state) {
        case MB_AVAILABLE: return "available";
        case MB_ACCESS_DENIED: return "access_denied";
        case MB_READ_FAILED: return "read_failed";
        case MB_SIZE_MISMATCH: return "unexpected_structure_size";
        case MB_UNSUPPORTED: default: return "unsupported";
    }
}
