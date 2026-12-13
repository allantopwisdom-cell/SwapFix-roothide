#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

typedef struct { int32_t pid, band; uint64_t data; int32_t limit; uint32_t state; } SFEntry;
typedef struct { int32_t band; uint64_t data; } SFProperties;
_Static_assert(sizeof(SFEntry)==24 && sizeof(SFProperties)==16,"unexpected ABI");
enum { SFIdle = 0, SFBackground = 40, SFMaxApps = 3 };
static inline bool SFDevice(const char *machine, const char *build) {
    return machine && build && !strcmp(machine,"iPhone15,3") && !strcmp(build,"20F66");
}
// XNU 8796.121.2 priority list: suspended, optionally previously thawed.
// Decline frozen, dirty, tracked, assertion-managed and unknown states.
static inline bool SFEligible(SFEntry e, bool restoring) {
    return e.pid > 1 && e.band == (restoring ? SFBackground : SFIdle)
        && (e.state == 1 || e.state == 5);
}
static inline bool SFUnchanged(SFEntry a, SFEntry b, uint64_t identity, uint64_t now) {
    return identity && identity == now && a.pid == b.pid && a.band == b.band
        && a.data == b.data && a.state == b.state;
}
