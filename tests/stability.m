#define SF_HOST_TEST 1
#import <Foundation/Foundation.h>
static NSString *journal;
#define SFJournalPath journal
#import "../Daemon/swapfixd.m"
#include <assert.h>

static SFEntry entry={42,0,124,0,1};
static int changes;
static BOOL denied;
static NSString *appID(int pid) { return pid==42?@"org.test.private":nil; }
static int identify(int pid,int flavor,uint64_t arg,void *buf,int size) {
    uint64_t unique=103;
    memcpy((char *)buf+16,&unique,sizeof(unique));
    return size;
}
static int readOrChange(uint32_t cmd,int pid,uint32_t flags,void *buf,size_t size) {
    if (cmd==1) {
        assert(size>=sizeof(entry));
        memcpy(buf,&entry,sizeof(entry));
        return sizeof(entry);
    }
    assert(cmd==2 && pid==entry.pid && size==sizeof(SFProperties));
    if (denied) { errno=EPERM; return -1; }
    changes++;
    entry.band=((SFProperties *)buf)->band;
    return 0;
}
static void cycle(NSDictionary *cfg,double when) {
    testClock=when;
    beginCycle(); enterMode(cfg,cfg);
    NSArray *chosen=[cfg[@"enabled"] boolValue]?cfg[@"protect_bids"]:@[];
    trackSelection(cfg[@"protect_bids"]);
    reconcile(chosen); protect(chosen);
}
int main(void) {
    @autoreleasepool {
        journal=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        bootID=NSUUID.UUID.UUIDString; history=@[]; leases=[NSMutableDictionary dictionary];
        memctl=readOrChange; pidinfo=identify;
        NSString *bid=appID(42);
        NSArray *ids=@[bid];
        NSDictionary *on=SFPanelConfig(ids,YES),*off=SFPanelConfig(ids,NO);
        startedAt=100;
        cycle(on,100); assert(confirmed==1 && changes==1);
        cycle(on,532);
        // Replay the observed time bounds, injecting a synthetic assertion.
        // RH9 did not report the cause of the delay on the real device.
        entry.state=0x41; cycle(off,535.9);
        assert(!restored && !restoreAttempts && leases.count==1 && !confirmed);
        assert([activityLine(bid) containsString:@"state=0x41"]);
        entry.state=1; entry.band=0; cycle(off,547.9);
        NSString *line=activityLine(bid);
        assert(!leases.count && !restored && released==1 && changes==1 && blockedTotal==1);
        assert([line containsString:@"调整到最后匹配 435.9 秒"] && [line containsString:@"447.9 秒发现变化"]);
        assert([line containsString:@"恢复受阻"] && [line containsString:@"档位已变，未写回"]);
        assert(externalTotal==1 && restoredTotal==0);
        puts("RH10 435.9s and 447.9s synthetic replay passed, no redundant restore");
        cycle(on,620);
        assert(confirmed==1 && changes==2);
        denied=YES;
        cycle(off,632);
        assert(!restored && restoreAttempts==1 && lastError==EPERM && leases.count==1);
        assert([activityLine(bid) containsString:@"恢复调用被拒绝"]);
        denied=NO;
        cycle(off,644);
        assert(restored==1 && restoredTotal==1 && externalTotal==1 && !leases.count && changes==3);
        assert([activityLine(bid) containsString:@"恢复回读 0"]);
        assert([stateReason(3) containsString:@"冻结"] && [stateReason(0) containsString:@"未挂起"]);
        puts("RH10 refused restore, verified retry and separate outcomes passed");
        assert(idleDelay(36,YES,YES)==36); assert(idleDelay(36,YES,YES)==36);
        assert(idleDelay(36,YES,YES)==36); assert(idleDelay(36,YES,YES)==60);
        NSDictionary *idle=@{@"confirmed":@0,@"pending":@0,@"error":@0};
        assert(!due(idle,idle,60,YES) && due(idle,idle,100,YES));
        assert(due(idle,(@{@"confirmed":@1,@"pending":@0,@"error":@0}),2,YES));
        assert(due(idle,(@{@"confirmed":@0,@"pending":@0,@"error":@1}),2,YES));
        assert(due(idle,(@{@"confirmed":@0,@"pending":@1,@"error":@0}),2,YES));
        assert(idleDelay(12,NO,YES)==12 && emptyRuns==0);
        assert(idleDelay(12,YES,NO)==12 && emptyRuns==0);
        cycle(on,700); assert(confirmed==1);
        for (int i=0;i<3;i++) {
            assert(!skipNewWork(YES));
            finishHealthCycle(YES,NO,EPERM);
        }
        assert(skipNewWork(YES) && pauseSeconds()==120 && pauses==1);
        beginCycle(); reconcile(@[]);
        assert(restored==1 && changes==5 && !leases.count);
        testClock+=119; assert(skipNewWork(YES));
        finishHealthCycle(YES,YES,0);
        assert(!resumed);
        testClock+=1; assert(!skipNewWork(YES));
        finishHealthCycle(YES,NO,0); assert(resumed==1 && !errorStreak && !pauseSeconds());
        for (int i=0;i<3;i++) finishHealthCycle(YES,NO,EPERM);
        assert(skipNewWork(YES)); assert(!skipNewWork(NO) && !pauseSeconds());
        for (unsigned i=0;i<86400;i++) {
            testClock+=60;
            assert(!skipNewWork(YES)); finishHealthCycle(YES,NO,0);
            idleDelay(36,YES,YES);
        }
        assert(emptyRuns==4 && idleDelays>=86000);
        NSMutableDictionary *metrics=[healthReadout(123) mutableCopy];
        assert(metrics[@"cpuMs"] && [metrics[@"verifiedRestores"] intValue]==2);
        metrics[@"extra"]=bid;
        NSDictionary *receipt=@{@"build":@"RH10",@"result":@"test",@"ts":@(time(NULL)),@"runtime":metrics};
        NSDictionary *clean=SFRuntime(receipt);
        assert(clean && ![clean.description containsString:bid]);
        assert([SFRuntimeText(clean) containsString:@"主动恢复 2"]);
        metrics[@"cpuMs"]=@YES; assert(!SFRuntime(receipt));
        [metrics removeObjectForKey:@"cpuMs"]; assert([SFRuntimeText(SFRuntime(receipt)) containsString:@"未知"]);
        assert(![snapshotPayload(off).description containsString:bid]);
        unlink(journal.fileSystemRepresentation);
        puts("RH10 86400 simulated scheduler steps, pause, recovery, CPU and privacy checks passed");
    }
}
