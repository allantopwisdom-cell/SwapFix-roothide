#ifndef SF_MEMORY_BACKEND_H
#define SF_MEMORY_BACKEND_H
#include <stdbool.h>
#include <stdint.h>
typedef enum {
    MB_UNSUPPORTED=0, MB_AVAILABLE, MB_ACCESS_DENIED, MB_READ_FAILED, MB_SIZE_MISMATCH
} MBReadState;
typedef struct {
    MBReadState swap_state;
    int swap_errno;
    uint64_t allocated_swap_bytes, used_swap_bytes, free_swap_bytes;
    uint32_t page_size;
    bool process_headroom_available;
    uint64_t process_headroom_bytes;
} MBObservation;
/* Reports only what this process can directly observe. No policy changes. */
MBObservation mb_observe(void);
const char *mb_state_name(MBReadState state);
#endif
