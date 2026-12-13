#define SF_HOST_TEST 1
#import <Foundation/Foundation.h>
static NSString *journal;
#define SFJournalPath journal
#import "../Daemon/swapfixd.m"
#include <assert.h>

#include <poll.h>
#include <notify.h>
static NSString *sampleFile,*selectionFile;
#define SFProbeEvent "com.swapfix.rh071.snapshot.v10"
#define SFProbeFile sampleFile
#define SFConfigPath selectionFile
static NSDictionary *readFixture(NSString *path,uid_t ignored) { return SFRead(path,getuid()); }
#define SFRead readFixture
#include "../Daemon/DiagnosticRequest.h"
#undef SFRead
static SFEntry rows[3]={{42,0,13,0,1},{43,30,14,0,0x40},{44,30,15,0,0x41}};
static NSArray *ids;
static int edits;
static NSString *appID(int pid) { return ids[pid-42]; }
static int info(int pid,int flavor,uint64_t arg,void *buf,int size) {
    uint64_t unique=pid+200;
    memcpy((char *)buf+16,&unique,8);
    return size;
}
static int mock(uint32_t cmd,int pid,uint32_t flags,void *buf,size_t size) {
    if (!pid) { assert(cmd==1 && size>=sizeof(rows)); memcpy(buf,rows,sizeof(rows)); return sizeof(rows); }
    assert(pid>=42 && pid<=44);
    if (cmd==1) { memcpy(buf,&rows[pid-42],sizeof(SFEntry)); return sizeof(SFEntry); }
    assert(cmd==2 && pid>=42 && pid<=44);
    rows[pid-42].band=((SFProperties *)buf)->band;
    edits++;
    return 0;
}
int main(void) {
    @autoreleasepool {
        journal=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        ids=@[@"org.example.one",@"org.example.two",@"org.example.three"];
        bootID=NSUUID.UUID.UUIDString;
        leases=[NSMutableDictionary dictionary]; history=@[];
        memctl=mock; pidinfo=info;
        beginCycle(); reconcile(ids); protect(ids);
        assert(edits==1 && confirmed==1 && attempted==1 && rows[0].band==40);
        NSArray *items=snapshotPayload(SFPanelConfig(ids,YES))[@"items"];
        assert(items.count==3 && [items[0] containsString:@"已有本服务记录"]);
        assert([items[1] containsString:@"未挂起"] && [items[1] containsString:@"断言"]);
        assert([items[2] containsString:@"断言"] && ![items[2] containsString:@"未挂起"]);
        assert(edits==1 && ![items.description containsString:@"org.example"]);
        NSDictionary *checkpoint=SFRead(journal,getuid());
        assert(loadCheckpoint(checkpoint));
        beginCycle(); reconcile(@[]);
        assert(!leases.count && restored==1 && released==0 && edits==2 && !attempted);
        assert(loadCheckpoint(checkpoint));
        rows[0].state=0; rows[1].band=rows[2].band=40;
        beginCycle(); reconcile(@[]);
        assert(!leases.count && !restored && released==1 && edits==2 && !restoreAttempts);
        assert([history[0][@"code"] isEqual:@"band"]);
        sampleFile=[journal stringByAppendingString:@".sample"];
        selectionFile=[journal stringByAppendingString:@".selection"];
        assert(SFSaveSelection(selectionFile,geteuid(),ids,NO,NULL));
        int fds[2],none=-1;
        uint32_t token=1;
        assert(pipe(fds)==0);
        assert(write(fds[1],&token,4)==4);
        waitCycle(&none,&fds[0],1);
        NSDictionary *first=SFRead(sampleFile,getuid());
        assert([first[@"items"] count]==3 && edits==2);
        assert([first[@"overview"] containsString:@"已核验 3 / 3"]);
        assert(write(fds[1],&token,4)==4 && write(fds[1],&token,4)==4);
        waitCycle(&none,&fds[0],2);
        NSDictionary *second=SFRead(sampleFile,getuid());
        assert(second && ![second[@"generation"] isEqual:first[@"generation"]] && edits==2);
        close(fds[0]); close(fds[1]);
        unlink(sampleFile.fileSystemRepresentation);
        unlink(selectionFile.fileSystemRepresentation);
        puts("RH10 rapid diagnostic requests delivered via pipe without policy changes");
        // A 19-second gap used to allow a second adjustment on the same slot.
        // Leave the service clock independent of the host wall clock.
        trackSelection(ids);
        NSArray *one=@[ids[0]];
        rows[0].state=1; rows[0].band=0;
        beginCycle(); reconcile(one); protect(one);
        assert(edits==3 && confirmed==1);
        rows[0].band=0;
        beginCycle(); reconcile(one); protect(one);
        assert(!leases.count && released==1 && edits==3 && cooldown(ids[0])==60);
        assert([history[0][@"code"] isEqual:@"band"]);
        assert(coolingInterval(one,12)==60 && coolingInterval(ids,12)==12);
        unsigned long long oldScans=policyScans;
        testClock+=19;
        trackSelection(@[ids[2],ids[0],ids[1]]);
        beginCycle(); reconcile(one); protect(one);
        assert(!attempted && !confirmed && policyScans==oldScans && skippedScans==1);
        assert(cooldown(ids[0])==41 && coolingInterval(one,20)==41);
        assert([appStats[ids[0]][@"blocked"] intValue]==1);
        assert(!appStats[ids[1]][@"blocked"]);
        assert([SFSnapshot(SFPanelConfig(ids,YES)) containsString:@"冷却 41 秒"]);
        assert([activityLine(ids[0]) containsString:@"上次释放"]);
        // Independent second item can still be adjusted and restored immediately.
        rows[1].state=1; rows[1].band=0;
        beginCycle(); reconcile(ids); protect(ids);
        assert(edits==4 && rows[1].band==40 && rows[0].band==0 && confirmed==1);
        beginCycle(); reconcile(@[]);
        assert(edits==5 && restored==1 && rows[1].band==0 && cooldown(ids[0])==41);
        assert([activityLine(ids[1]) containsString:@"上次恢复"]);
        testClock+=40.9;
        beginCycle(); reconcile(one); protect(one);
        assert(!attempted && cooldown(ids[0])==1);
        testClock=160;
        beginCycle(); reconcile(one); protect(one);
        assert(attempted==1 && edits==6 && !cooldown(ids[0]));
        rows[0].data++;
        beginCycle(); reconcile(one); protect(one);
        assert(released==1 && [history[0][@"code"] isEqual:@"data"]);
        assert(!restoreAttempts && cooldown(ids[0])==180 && !leases.count && rows[0].band==40);
        testClock+=180; rows[0].band=0;
        beginCycle(); reconcile(one); protect(one);
        assert(confirmed==1);
        rows[0].data++; rows[0].band=0;
        beginCycle(); reconcile(one);
        assert([history[0][@"code"] isEqual:@"both"] && cooldown(ids[0])==600);
        assert([activityLine(ids[0]) containsString:@"调整 3 · 释放 3（外部 3）"]);
        testClock+=600;
        beginCycle(); reconcile(one); protect(one);
        rows[0].band=0;
        beginCycle(); reconcile(one);
        assert(cooldown(ids[0])==600);
        testClock+=900;
        beginCycle(); reconcile(one); protect(one);
        rows[0].band=0;
        beginCycle(); reconcile(one);
        assert(cooldown(ids[0])==60);
        assert(loadCheckpoint(SFRead(journal,getuid())));
        assert(![snapshotPayload(SFPanelConfig(ids,YES)).description containsString:@"org.example"]);
        trackSelection(@[]);
        assert(!appStats.count && !cooldown(ids[0]));
        puts("RH10 19-second replay blocked, independent restoration and 60/180/600 cooldown checks passed");
        puts("RH10 separate band, data, combined events and session counter checks passed");
        // A 24-second separation only bounds detection. Exercise the service
        // path, using simulated time, unchanged assertions and three slots.
        memset(modes,0,sizeof(modes));
        testClock=2000;
        startedAt=testClock;
        rows[0]=(SFEntry){42,75,13,0,3};
        rows[1]=(SFEntry){43,30,14,0,0x41};
        rows[2]=(SFEntry){44,0,15,0,1};
        NSString *third=ids[2];
        NSDictionary *on=SFPanelConfig(ids,YES),*off=SFPanelConfig(ids,NO);
        trackSelection(ids);
        beginCycle(); enterMode(on,on); reconcile(ids); protect(ids);
        assert(confirmed==1 && rows[2].band==40);
        testClock+=12;
        beginCycle(); enterMode(on,on); reconcile(ids); protect(ids);
        assert(confirmed==1 && !attempted);
        testClock+=12;
        rows[2].band=0;
        NSDictionary *saved=@{@"savedAt":@(wallSecond().longLongValue-1)};
        beginCycle(); enterMode(off,saved); reconcile(@[]); protect(@[]);
        assert(!restoreAttempts && released==1 && !leases.count);
        NSString *text=activityLine(third);
        assert([text containsString:@"原档 0 · 目标 40"]);
        assert([text containsString:@"读到关闭开关时首次发现变化"]);
        assert([text containsString:@"12.0 秒仍匹配，24.0 秒发现变化"]);
        assert([text containsString:@"关闭配置保存时间"] && [text containsString:@"服务读到关闭"]);
        assert([text containsString:@"档位已变，未写回"]);
        assert(modes[1].elapsed==24 && modes[1].cycles==2 && !modes[0].scans);
        int before=edits;
        testClock+=5;
        NSDictionary *snap=snapshotPayload(off);
        assert([snap[@"activity"] containsString:@"关闭 5 秒"] && modes[0].probes==1);
        assert(edits==before && ![snap.description containsString:@"org.example"]);
        assert([activityLine(third) containsString:@"冷却 55 秒"]);
        assert([activityLine(third) containsString:@"复核 40"]);
        puts("RH10 24s replay passed: 12s matched, first observed change on disable, no policy write");
        testClock+=60;
        beginCycle(); enterMode(on,on); reconcile(ids); protect(ids);
        assert(confirmed==1 && rows[2].band==40);
        for (int j=0;j<7;j++) {
            testClock+=12;
            beginCycle(); enterMode(on,on); reconcile(ids); protect(ids);
        }
        assert([appStats[third][@"trace"][@"samples"] count]==5);
        rows[2].band=0;
        beginCycle(); enterMode(on,on); reconcile(ids);
        assert(released==1 && !restored && !offRead);
        assert([activityLine(third) containsString:@"保护开启时首次发现变化"]);
        testClock+=8;
        beginCycle(); enterMode(off,off); reconcile(@[]);
        assert([activityLine(third) containsString:@"服务读到关闭"]);
        assert(![activityLine(third) containsString:@"关闭配置保存时间"]);
        testClock+=181;
        beginCycle(); enterMode(on,on); reconcile(ids); protect(ids);
        assert(confirmed==1 && !offRead);
        testClock+=12;
        beginCycle(); enterMode(off,off); reconcile(@[]);
        assert(restored==1 && restoreAttempts==1 && !released && rows[2].band==0);
        assert([activityLine(third) containsString:@"恢复回读 0"]);
        assert(![activityLine(third) containsString:@"首次发现变化"]);
        assert(!liveTraces.count && [SFRead(journal,getuid())[@"format"] isEqual:@5]);
        assert(![[SFRead(journal,getuid())[@"events"] description] containsString:@"org.example"]);
        assert(![SFRead(journal,getuid()).description containsString:@"samples"]);
        puts("RH10 before-close detection, per-mode counts, bounded traces and verified restore passed");
        unlink(journal.fileSystemRepresentation);
        puts("RH10 three-app comparison: two routes to band 0 correctly distinguished");
    }
}
