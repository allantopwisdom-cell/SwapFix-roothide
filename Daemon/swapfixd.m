// Adapted from gavin's SwapFix 0.7.1. No kernel memory access.
#import "../Inspect.h"
#include <signal.h>
#include <dlfcn.h>
#include <errno.h>
#include <time.h>
#include <math.h>
#ifndef SF_HOST_TEST
#include <notify.h>
#include <poll.h>
#endif

typedef int (*MemFn)(uint32_t,int32_t,uint32_t,void *,size_t);
typedef int (*PathFn)(int,void *,uint32_t);
typedef int (*InfoFn)(int,int,uint64_t,void *,int);
static MemFn memctl;
static PathFn pidpath;
static InfoFn pidinfo;
static volatile sig_atomic_t stopping;
static NSMutableDictionary *leases;
static int lastError;
static int confirmed;
static BOOL journalBlocked;
static unsigned pathMiss,infoMiss,attempted;

static void stopService(int sig) { (void)sig; stopping=1; }
static uint64_t uniqueID(int pid) {
    struct { unsigned char uuid[16]; uint64_t unique,parent; int32_t version;
        uint32_t reserved; uint64_t reserved2[2]; } i={0};
    return pidinfo(pid,17,0,&i,sizeof(i))==(int)sizeof(i) ? i.unique : 0;
}
#ifdef SF_HOST_TEST
static NSString *appID(int pid);
#else
static NSString *appID(int pid) {
    char buf[4096]={0};
    if (pidpath(pid,buf,sizeof(buf)-1)<=0) { pathMiss++; return nil; }
    NSString *path=[NSString stringWithUTF8String:buf];
    if ([path hasPrefix:@"/private/"]) path=[path substringFromIndex:8];
    NSString *prefix=@"/var/containers/Bundle/Application/";
    if (![path hasPrefix:prefix]) return nil;
    NSArray *parts=[[path substringFromIndex:prefix.length] componentsSeparatedByString:@"/"];
    if (parts.count!=3 || ![[NSUUID alloc] initWithUUIDString:parts[0]] ||
        ![parts[1] hasSuffix:@".app"]) return nil;
    NSString *plist=[path.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Info.plist"];
    NSDictionary *d=[NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:plist] error:NULL];
    if (!d) { infoMiss++; return nil; }
    if (![path.lastPathComponent isEqual:d[@"CFBundleExecutable"]]) return nil;
    return SFValidID(d[@"CFBundleIdentifier"]) ? d[@"CFBundleIdentifier"] : nil;
}
#endif
static BOOL current(int pid, SFEntry *e) {
    return memctl(1,pid,0,e,sizeof(*e))==(int)sizeof(*e) && e->pid==pid;
}
#include "Activity.h"
#include "Recovery.h"
#include "Diagnostics.h"
static BOOL didWrite;
static BOOL change(SFEntry before, uint64_t identity, BOOL restore) {
    didWrite=NO;
    SFEntry check={0};
    if (!SFEligible(before,restore) || !current(before.pid,&check) ||
        !SFUnchanged(before,check,identity,uniqueID(before.pid))) { lastError=EAGAIN; return NO; }
    SFProperties props={restore ? SFIdle : SFBackground,before.data};
    if (restore) restoreAttempts++; else attempted++;
    errno=0;
    if (memctl(2,before.pid,0,&props,sizeof(props))!=0) { lastError=errno ?: EIO; return NO; }
    didWrite=YES;
    if (!current(before.pid,&check) || check.band!=props.band || check.data!=before.data ||
        uniqueID(before.pid)!=identity) { lastError=EAGAIN; return NO; }
    return YES;
}

// Only undo changes that still match our saved process identity and observed state.
static void reconcile(NSArray *chosen) {
    if (journalBlocked) { lastError=EINVAL; return; }
    if (!bootID) { lastError=ENOTSUP; return; }
    for (NSString *key in leases.allKeys) {
        NSDictionary *r=leases[key];
        if (!owns(r)) {
            finishRecord(key, r[@"boot"] && ![r[@"boot"] isEqual:bootID] ? @"boot" : @"unknown");
            continue;
        }
        int pid=key.intValue;
        BOOL undo=![chosen containsObject:r[@"bid"]];
        SFEntry e={0};
        errno=0;
        if (!current(pid,&e)) {
            if (errno==ESRCH) finishRecord(key,@"exited");
            else {
                lastError=errno ?: EIO;
                if (undo) recoveryNote(key,r,@"暂缓恢复 · 无法读取进程",lastError);
            }
            continue;
        }
        uint64_t id0=uniqueID(pid);
        if (!id0) {
            lastError=EACCES;
            if (undo) recoveryNote(key,r,@"暂缓恢复 · 无法核验进程身份",lastError);
            continue;
        }
        if (id0!=[r[@"id"] unsignedLongLongValue]) { finishRecord(key,@"identity"); continue; }
        if (e.band!=SFBackground || e.data!=[r[@"data"] unsignedLongLongValue]) {
            BOOL bandChanged=e.band!=SFBackground;
            BOOL dataChanged=e.data!=[r[@"data"] unsignedLongLongValue];
            observeBand(key,r,e.band,NO);
            finishRecord(key,bandChanged ? (dataChanged ? @"both" : @"band") : @"data");
            continue;
        }
        observeBand(key,r,e.band,YES);
        if (!SFEligible(e,YES)) {
            if (undo) recoveryNote(key,r,stateReason(e.state),0);
            continue;
        }
        if (![appID(pid) isEqual:r[@"bid"]]) {
            lastError=EAGAIN;
            if (undo) recoveryNote(key,r,@"暂缓恢复 · 主程序标识无法确认",lastError);
            continue;
        }
        if (!undo) { confirmed++; continue; }
        unsigned previousAttempts=restoreAttempts;
        if (change(e,id0,YES)) {
            noteRestored(key);
            finishRecord(key,@"restored");
            if (leases[key]) recoveryNote(key,r,@"已回读原档，恢复记录保存失败",lastError);
        } else {
            NSString *why=restoreAttempts==previousAttempts ? @"暂缓恢复 · 写入前复核不符" :
                didWrite ? @"已调用恢复，回读无法确认" : @"恢复调用被拒绝或失败";
            recoveryNote(key,r,why,lastError);
        }
    }
}
static void protect(NSArray *chosen) {
    if (!chosen.count || leases.count>=SFMaxApps || stopping || journalBlocked || !bootID || lastError || released || uncertain) return;
    NSMutableSet *wanted=[NSMutableSet setWithArray:chosen];
    for (NSDictionary *r in leases.allValues) [wanted removeObject:r[@"bid"]];
    if (!wanted.count) return;
    for (NSString *bid in wanted.allObjects)
        if (cooldown(bid)) {
            NSMutableDictionary *m=appStats[bid];
            m[@"blocked"]=@([m[@"blocked"] unsignedLongLongValue]+1);
            [wanted removeObject:bid];
        }
    if (!wanted.count) { skippedScans++; return; }
    policyScans++;
    modes[currentMode].scans++;
    SFEntry rows[65536/sizeof(SFEntry)];
    errno=0;
    int bytes=memctl(1,0,0,rows,sizeof(rows));
    if (bytes<=0 || bytes>(int)sizeof(rows) || bytes%sizeof(SFEntry)) { lastError=errno ?: EINVAL; return; }
    for (size_t i=0;i<(size_t)bytes/sizeof(SFEntry) && wanted.count && !stopping;i++) {
        SFEntry e=rows[i];
        if (!SFEligible(e,NO) || leases.count>=SFMaxApps) continue;
        NSString *key=@(e.pid).stringValue;
        if (leases[key]) continue;
        uint64_t id0=uniqueID(e.pid);
        if (!id0) continue;
        NSString *bid=appID(e.pid);
        if (!bid || ![wanted containsObject:bid]) continue;
        NSMutableDictionary *next=[leases mutableCopy];
        NSMutableDictionary *record=[@{@"bid":bid,@"id":@(id0),@"data":@(e.data),
            @"phase":@"prepared",@"slot":@([chosen indexOfObject:bid]+1),@"boot":bootID} mutableCopy];
        next[key]=[record copy];
        if (!persist(next)) return;
        if (stopping) { finishRecord(key,@"rejected"); return; }
        if (change(e,id0,NO)) {
            record[@"phase"]=@"owned";
            next[key]=[record copy];
            if (!persist(next)) {
                // In-memory ownership is known. Try to undo only the same verified change.
                SFEntry now={0};
                if (current(e.pid,&now) && now.data==e.data && [appID(e.pid) isEqual:bid] &&
                    change(now,id0,YES)) finishRecord(key,@"restored");
                lastError=EIO;
                return;
            }
            startTrace(key,bid,e.band);
            countAction(bid,@"adjusted");
            confirmed++;
        } else {
            finishRecord(key,didWrite ? @"unverified" : @"rejected");
            if (lastError==EIO) return;
        }
        [wanted removeObject:bid];
    }
}
static void beginCycle(void) {
    lastError=confirmed=0;
    attempted=restoreAttempts=restored=released=uncertain=0;
}
static int intervalFor(BOOL enabled, BOOL outstanding, BOOL canWake, BOOL changed, unsigned *stable) {
    if (!canWake || outstanding || changed) *stable=0;
    if (!canWake || outstanding) return 12;
    if (!enabled) return 120;
    unsigned level=*stable;
    if (*stable<3) (*stable)++;
    return 12+level*8;
}
// Keep settings notifications and shutdown responsive when a system API
// repeatedly refuses an operation. Changes of configuration reset the delay.
static int retryInterval(int normal, int error, BOOL configChanged, unsigned *failures) {
    if (configChanged || !error) *failures=0;
    if (!error) return normal;
    if (*failures<4) ++*failures;
    const int delay[]={0,12,24,48,60};
    return MAX(normal,delay[*failures]);
}
static BOOL due(NSDictionary *prior, NSDictionary *now, double elapsed, BOOL enabled) {
    // With a 60s idle poll, writing every active heartbeat would inadvertently
    // write more often than the old 36s polling schedule. Leave headroom for
    // another full cycle before the 180s expiry even after an early wake.
    BOOL quiet=enabled && emptyRuns>=4 && ![now[@"confirmed"] intValue] &&
        ![now[@"pending"] intValue] && ![now[@"error"] intValue];
    if (!prior || elapsed<0 || elapsed>=(enabled?(quiet?100:60):120)) return YES;
    if ([prior isEqual:now]) return NO;
    // Do not write just to clear transient counters. The stored receipt
    // remains explicitly dated. Events, errors, configuration and calls
    // must still be visible without waiting for a heartbeat.
    NSMutableDictionary *previous=[prior mutableCopy];
    for (NSString *key in @[@"attempted",@"restoreAttempts",@"released",@"restored",@"uncertain"]) {
        if ([now[key] unsignedLongLongValue]) return YES;
        if (now[key]) previous[key]=now[key];
    }
    return ![previous isEqual:now];
}
#ifndef SF_HOST_TEST
#include "DiagnosticRequest.h"
static void ensureChannel(const char *event,int *fd,int *token,double *retry) {
    if (*fd>=0 || tick()<*retry) return;
    if (*token>=0) { notify_cancel(*token); *token=-1; }
    int next=-1,handle=-1;
    if (notify_register_file_descriptor(event,&next,0,&handle)==NOTIFY_STATUS_OK) {
        if (*retry>0) channelReconnects++;
        *fd=next; *token=handle;
    }
    *retry=tick()+30;
}
static NSUInteger selectedCount;
static NSString *revision;
static void status(NSString *message, BOOL active, BOOL force, NSString *phase) {
    static NSDictionary *previous;
    static NSArray *observations;
    static NSTimeInterval saved;
    static NSTimeInterval wall;
    NSTimeInterval uptime=NSProcessInfo.processInfo.systemUptime;
    NSTimeInterval now=NSDate.date.timeIntervalSince1970;
    NSDictionary *report=@{@"phase":phase,@"result":message,@"build":@"RH10",@"revision":revision ?: @"",
        @"attempted":@(attempted),@"selected":@(selectedCount),@"confirmed":@(confirmed),
        @"pending":@(leases.count-(NSUInteger)confirmed),@"error":@(lastError),
        @"restoreAttempts":@(restoreAttempts),@"restored":@(restored),@"released":@(released),
        @"uncertain":@(uncertain),@"events":eventLines(),@"active":active ? @YES : @NO};
    if (!force && !attempted && !restoreAttempts && !released && !restored && !uncertain && !due(previous,report,uptime-saved,active) && fabs((now-wall)-(uptime-saved))<5) { mergedReceipts++; return; }
    NSMutableDictionary *payload=[report mutableCopy];
    payload[@"runtime"]=healthReadout(receiptWrites+1);
    payload[@"ts"]=@((long long)now);
    NSArray *next=nil;
    if ([phase isEqual:@"ready"]) {
        next=SFAppendObservation(observations,SFSwapSample(),SFWhole(),
            (unsigned long long)MAX(0.,uptime-startedAt),selectedCount,(NSUInteger)confirmed);
        payload[@"observations"]=next;
    }
    if (!SFWrite(SFStatusPath,payload,0644)) { fprintf(stderr,"status write failed\n"); return; }
    observations=next;
    receiptWrites++;
    modes[currentMode].writes++;
    previous=report; saved=uptime; wall=now;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc==2 && !strcmp(argv[1],"--fusion")) {
            int check=SFInspect(YES);
            NSDictionary *trend=SFTrends(SFRead(SFStatusPath,0));
            puts(SFTrendText(trend).UTF8String);
            for (NSDictionary *row in [trend[@"samples"] reverseObjectEnumerator])
                printf("+%llus %s\n",[row[@"elapsedSec"] unsignedLongLongValue],SFObservationText(row).UTF8String);
            puts("融合版仅观察容量、分配变化及整 App 换出，不改写这三项");
            int live=requestSnapshot();
            return check || live;
        }
        if (argc==2 && !strcmp(argv[1],"--report")) return SFPrintReport();
        if (argc==2 && !strcmp(argv[1],"--check")) return SFInspect(NO);
        if (argc==2 && !strcmp(argv[1],"--selftest")) return SFInspect(YES);
        if (argc==2 && !strcmp(argv[1],"--diagnose")) return requestSnapshot();
        if (argc==2 && !strcmp(argv[1],"--status")) {
            NSDictionary *r=SFRead(SFStatusPath,0);
            printf("RH10 target=%s %s\n",SFTarget()?"match":"mismatch",SFSwapText().UTF8String);
            if (!r) { puts("暂无服务回执"); return 1; }
            if (![r[@"build"] isEqual:@"RH10"]) {
                puts("非 RH10 回执，请检查服务是否已更新"); return 1;
            }
            if (!SFFresh(r)) { puts("回执过期，服务状态未知"); return 1; }
            if (!SFCountsValid(r)) { puts("回执计数无效"); return 1; }
            printf("result=%s\nselected=%d confirmed=%d pending=%d error=%d age=%llds\n",
                [r[@"result"] UTF8String] ?: "unknown",[r[@"selected"] intValue],
                [r[@"confirmed"] intValue],[r[@"pending"] intValue],[r[@"error"] intValue],
                (long long)time(NULL)-[r[@"ts"] longLongValue]);
            printf("以下为该回执周期的计数\nattempted=%u\n",[r[@"attempted"] unsignedIntValue]);
            printf("restoreAttempts=%u restored=%u\nreleased=%u uncertain=%u\n",
                [r[@"restoreAttempts"] unsignedIntValue],[r[@"restored"] unsignedIntValue],
                [r[@"released"] unsignedIntValue],[r[@"uncertain"] unsignedIntValue]);
            puts(SFRuntimeText(SFRuntime(r)).UTF8String);
            puts(SFEventText(r,6).UTF8String);
            NSString *why=SFReceiptProblem(r,SFRead(SFConfigPath,501));
            if (why) { puts(why.UTF8String); return 1; }
            return 0;
        }
        if (argc!=1) {
            fprintf(stderr,"usage: swapfixd --fusion | --report | --selftest | --check | --status | --diagnose\n");
            return 2;
        }
        if (!SFTarget() || geteuid()!=0) return 0;
        memctl=(MemFn)dlsym(RTLD_DEFAULT,"memorystatus_control");
        pidpath=(PathFn)dlsym(RTLD_DEFAULT,"proc_pidpath");
        pidinfo=(InfoFn)dlsym(RTLD_DEFAULT,"proc_pidinfo");
        if (!memctl || !pidpath || !pidinfo) { lastError=ENOTSUP; status(@"系统接口不可用",NO,YES,@"unavailable"); return 0; }
        char boot[64]={0}; size_t n=sizeof(boot)-1;
        if (!sysctlbyname("kern.bootsessionuuid",boot,&n,NULL,0) && boot[0])
            bootID=[[NSUUID alloc] initWithUUIDString:[NSString stringWithUTF8String:boot]].UUIDString;
        leases=[NSMutableDictionary dictionary]; history=@[];
        struct stat st;
        if (lstat([SFJournalPath fileSystemRepresentation],&st)==0)
            journalBlocked=!loadCheckpoint(SFRead(SFJournalPath,0));
        else if (errno!=ENOENT) journalBlocked=YES;
        startedAt=tick();
        unsigned stable=0,failures=0;
        NSDictionary *prior=nil;
        signal(SIGTERM,stopService); signal(SIGINT,stopService);
        int fd=-1,token=-1,probe=-1,probeToken=-1;
        double retryProbe=0,retryConfig=0;
        while (!stopping) {
            @autoreleasepool {
                ensureChannel(SFProbeEvent,&probe,&probeToken,&retryProbe);
                ensureChannel("com.swapfix.rh071.changed",&fd,&token,&retryConfig);
                beginCycle();
                policyCycles++;
                NSDictionary *raw=SFRead(SFConfigPath,501);
                NSDictionary *p=SFConfig(raw);
                revision=SFRevision(raw);
                selectedCount=[p[@"protect_bids"] count];
                BOOL enabled=[p[@"enabled"] boolValue];
                NSArray *chosen=enabled ? p[@"protect_bids"] : @[];
                enterMode(p,raw);
                trackSelection(p[@"protect_bids"] ?: @[]);
                reconcile(chosen);
                unsigned long long scansBefore=policyScans;
                BOOL paused=skipNewWork(enabled);
                if (!paused) protect(chosen);
                finishHealthCycle(enabled,paused,lastError);
                if (pauseSeconds() && !lastError) lastError=pauseError;
                struct stat configStat;
                BOOL absent=!p && lstat([SFConfigPath fileSystemRepresentation],&configStat)<0 && errno==ENOENT;
                NSString *message=journalBlocked ? @"恢复记录损坏，调整已暂停" : !bootID ? @"无法核验开机标识，调整已暂停" :
                    !p ? (absent ? @"尚未保存选择，保护关闭" : @"配置读取或校验失败，保护关闭") :
                    !enabled ? (leases.count ? @"保护关闭，仍有记录待复核" : @"配置已读取，保护关闭") :
                    pauseSeconds() ? @"连续错误，暂停新调整，继续复核" :
                    (lastError ? @"本轮遇到错误" : confirmed ? @"已回读后台优先级" : @"暂无确认，可逐项检查");
                BOOL configChanged=![prior isEqual:(p ?: @{})];
                BOOL changed=configChanged || attempted || restoreAttempts || released || uncertain;
                prior=p ?: @{};
                status(message,enabled || leases.count,NO, (journalBlocked || !bootID || (!p && !absent)) ? @"blocked" : @"ready");
                if (stopping) break;
                int seconds=intervalFor(enabled,leases.count>(NSUInteger)confirmed,fd>=0,changed,&stable);
                if (fd>=0) seconds=coolingInterval(chosen,seconds);
                if (fd>=0) seconds=retryInterval(seconds,lastError,configChanged,&failures);
                BOOL empty=enabled && !leases.count && !changed && !lastError && policyScans>scansBefore;
                seconds=idleDelay(seconds,empty,fd>=0);
                int left=(int)pauseSeconds();
                if (left>0) seconds=MIN(seconds,left);
                if (probe<0) seconds=MIN(seconds,30);
                waitCycle(&fd,&probe,seconds);
            }
        }
        if (probeToken>=0) notify_cancel(probeToken);
        if (token>=0) notify_cancel(token);
        beginCycle();
        reviewContext=@"服务停止复核";
        reconcile(@[]);
        status(@"服务已停止",NO,YES,@"stopped");
    }
    return 0;
}

#endif
