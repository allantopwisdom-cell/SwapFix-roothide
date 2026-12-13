// Service-local accounting. Observe CPU only for status commits and explicit
// diagnostics. This is process CPU time, not battery or device energy.
#include <sys/resource.h>
static unsigned long long externalTotal,restoredTotal,endedTotal,uncertainTotal,blockedTotal;
static unsigned long long idleDelays,mergedReceipts,pauses,resumed,channelReconnects;
static unsigned errorStreak,emptyRuns;
static double pauseUntil;
static int pauseError;
static BOOL probingAfterPause;
static unsigned pauseSeconds(void) {
    return (unsigned)ceil(MAX(0.,pauseUntil-tick()));
}
static BOOL skipNewWork(BOOL enabled) {
    if (!enabled) {
        errorStreak=0; pauseUntil=0; pauseError=0; probingAfterPause=NO;
        return NO;
    }
    if (pauseSeconds()) return YES;
    if (pauseUntil>0) {
        pauseUntil=0;
        probingAfterPause=YES;
    }
    return NO;
}
// A paused cycle cannot count as a successful retry. Recovery and ownership
// checks run *before* this gate. Invalid checkpoints remain fail-closed.
static void finishHealthCycle(BOOL enabled,BOOL skipped,int error) {
    if (!enabled || skipped) return;
    if (!error) {
        if (probingAfterPause) resumed++;
        probingAfterPause=NO; errorStreak=0; pauseError=0;
        return;
    }
    if (errorStreak<3) errorStreak++;
    if (errorStreak>=3) {
        pauses++; pauseUntil=tick()+120; pauseError=error;
        probingAfterPause=NO;
    }
}
static int idleDelay(int normal,BOOL empty,BOOL canWake) {
    if (!empty || !canWake) { emptyRuns=0; return normal; }
    if (emptyRuns<4) emptyRuns++;
    if (emptyRuns<4 || normal>=60) return normal;
    idleDelays++;
    return 60;
}
static NSDictionary *healthReadout(unsigned long long published) {
    NSMutableDictionary *d=[@{@"uptimeSec":@((long long)MAX(0.,tick()-startedAt)),
        @"policyScans":@(policyScans),@"diagnosticScans":@(probeScans),@"receipts":@(published),
        @"mergedReceipts":@(mergedReceipts),@"idleDelays":@(idleDelays),
        @"externalChanges":@(externalTotal),@"verifiedRestores":@(restoredTotal),
        @"otherReleases":@(endedTotal),@"unverified":@(uncertainTotal),@"blockedReviews":@(blockedTotal),
        @"pauses":@(pauses),@"resumed":@(resumed),@"pauseSec":@(pauseSeconds()),
        @"channelReconnects":@(channelReconnects)} mutableCopy];
    struct rusage ru={0};
    if (getrusage(RUSAGE_SELF,&ru)==0) {
        long long usec=((long long)ru.ru_utime.tv_sec+ru.ru_stime.tv_sec)*1000000LL+
            ru.ru_utime.tv_usec+ru.ru_stime.tv_usec;
        if (usec>=0) d[@"cpuMs"]=@(usec/1000);
    }
    return [d copy];
}
