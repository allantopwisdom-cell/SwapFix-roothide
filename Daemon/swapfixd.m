// Adapted from gavin's SwapFix 0.7.1. No kernel memory access.
#import "../Common.h"
#include <signal.h>
#include <dlfcn.h>
#include <errno.h>
#include <time.h>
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
#include "Diagnostics.h"
static BOOL persist(NSDictionary *d) {
    if (!SFWrite(SFJournalPath,d,0600)) { lastError=EIO; return NO; }
    leases=[d mutableCopy];
    return YES;
}
static void forget(NSString *key) {
    NSMutableDictionary *d=[leases mutableCopy];
    [d removeObjectForKey:key];
    persist(d);
}
static BOOL change(SFEntry before, uint64_t identity, BOOL restore) {
    SFEntry check={0};
    if (!SFEligible(before,restore) || !current(before.pid,&check) ||
        !SFUnchanged(before,check,identity,uniqueID(before.pid))) { lastError=EAGAIN; return NO; }
    SFProperties props={restore ? SFIdle : SFBackground,before.data};
    if (!restore) attempted++;
    if (memctl(2,before.pid,0,&props,sizeof(props))!=0) { lastError=errno ?: EIO; return NO; }
    if (!current(before.pid,&check) || check.band!=props.band || check.data!=before.data ||
        uniqueID(before.pid)!=identity) { lastError=EAGAIN; return NO; }
    return YES;
}

// Only undo changes that still match our saved process identity and observed state.
static void reconcile(NSArray *chosen) {
    for (NSString *key in leases.allKeys) {
        NSDictionary *r=leases[key];
        int pid=key.intValue;
        SFEntry e={0};
        errno=0;
        if (!current(pid,&e)) {
            if (errno==ESRCH) forget(key);
            else lastError=errno ?: EIO;
            continue;
        }
        uint64_t id0=uniqueID(pid);
        if (!id0) { lastError=EACCES; continue; }
        if (id0!=[r[@"id"] unsignedLongLongValue] || e.band!=SFBackground ||
            e.data!=[r[@"data"] unsignedLongLongValue]) { forget(key); continue; }
        if (!SFEligible(e,YES)) continue;
        if (![appID(pid) isEqual:r[@"bid"]]) { lastError=EAGAIN; continue; }
        if ([chosen containsObject:r[@"bid"]]) { confirmed++; continue; }
        if (change(e,id0,YES)) forget(key);
    }
}
static void protect(NSArray *chosen) {
    if (!chosen.count || leases.count>=SFMaxApps || stopping) return;
    SFEntry rows[65536/sizeof(SFEntry)];
    int bytes=memctl(1,0,0,rows,sizeof(rows));
    if (bytes<0 || bytes>(int)sizeof(rows) || bytes%sizeof(SFEntry)) { lastError=errno ?: EINVAL; return; }
    NSMutableSet *wanted=[NSMutableSet setWithArray:chosen];
    for (NSDictionary *r in leases.allValues) [wanted removeObject:r[@"bid"]];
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
        next[key]=@{@"bid":bid,@"id":@(id0),@"data":@(e.data)};
        if (!persist(next)) return;
        if (change(e,id0,NO)) confirmed++;
        [wanted removeObject:bid];
    }
}
static BOOL validJournal(NSDictionary *d) {
    if (!d || d.count>SFMaxApps) return NO;
    for (NSString *key in d) {
        NSDictionary *r=d[key];
        if (key.intValue<=1 || ![key isEqual:@(key.intValue).stringValue] ||
            ![r isKindOfClass:NSDictionary.class] || !SFValidID(r[@"bid"]) ||
            ![r[@"id"] isKindOfClass:NSNumber.class] || ![r[@"id"] unsignedLongLongValue] ||
            ![r[@"data"] isKindOfClass:NSNumber.class]) return NO;
    }
    return YES;
}
#ifndef SF_HOST_TEST
#include "DiagnosticRequest.h"
static NSUInteger selectedCount;
static void status(NSString *message) {
    NSDictionary *report=@{@"ts":@((long long)time(NULL)),@"result":message,
        @"build":@"RH3",@"attempted":@(attempted),@"selected":@(selectedCount),@"confirmed":@(confirmed),@"pending":@(leases.count-confirmed),@"error":@(lastError)};
    if (!SFWrite(SFStatusPath,report,0644)) fprintf(stderr,"status write failed\n");
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc==2 && !strcmp(argv[1],"--diagnose")) return requestSnapshot();
        if (argc==2 && !strcmp(argv[1],"--status")) {
            NSDictionary *r=SFRead(SFStatusPath,0);
            printf("RH3 target=%s %s\n",SFTarget()?"match":"mismatch",SFSwapText().UTF8String);
            if (!r) { puts("暂无服务回执"); return 1; }
            if (![r[@"build"] isEqual:@"RH3"]) {
                puts("非 RH3 回执，请检查服务是否已更新"); return 1;
            }
            printf("result=%s\nselected=%d confirmed=%d pending=%d error=%d age=%llds\n",
                [r[@"result"] UTF8String] ?: "unknown",[r[@"selected"] intValue],
                [r[@"confirmed"] intValue],[r[@"pending"] intValue],[r[@"error"] intValue],
                (long long)time(NULL)-[r[@"ts"] longLongValue]);
            printf("attempted=%u (本轮新调整调用次数)\n",[r[@"attempted"] unsignedIntValue]);
            return 0;
        }
        if (argc!=1 || !SFTarget() || geteuid()!=0) return 0;
        memctl=(MemFn)dlsym(RTLD_DEFAULT,"memorystatus_control");
        pidpath=(PathFn)dlsym(RTLD_DEFAULT,"proc_pidpath");
        pidinfo=(InfoFn)dlsym(RTLD_DEFAULT,"proc_pidinfo");
        if (!memctl || !pidpath || !pidinfo) { status(@"系统接口不可用"); return 0; }
        struct stat st;
        if (lstat([SFJournalPath fileSystemRepresentation],&st)==0) {
            leases=[SFRead(SFJournalPath,0) mutableCopy];
            if (!validJournal(leases)) { status(@"恢复记录异常，服务暂停"); return 0; }
        } else if (errno==ENOENT) leases=[NSMutableDictionary dictionary];
        else { status(@"无法读取恢复记录"); return 0; }
        signal(SIGTERM,stopService); signal(SIGINT,stopService);
        int fd=-1,token=0,probe=-1,probeToken=0;
        if (notify_register_file_descriptor(SFProbeEvent,&probe,0,&probeToken)!=NOTIFY_STATUS_OK) probe=-1;
        if (notify_register_file_descriptor("com.swapfix.rh071.changed",&fd,0,&token)!=NOTIFY_STATUS_OK) fd=-1;
        while (!stopping) {
            @autoreleasepool {
                lastError=confirmed=0; attempted=0;
                NSDictionary *p=SFConfig(SFRead(SFConfigPath,501));
                selectedCount=[p[@"protect_bids"] count];
                BOOL enabled=[p[@"enabled"] boolValue];
                NSArray *chosen=enabled ? p[@"protect_bids"] : @[];
                reconcile(chosen);
                protect(chosen);
                struct stat configStat;
                BOOL absent=!p && lstat([SFConfigPath fileSystemRepresentation],&configStat)<0 && errno==ENOENT;
                status(!p ? (absent ? @"尚未保存选择，保护关闭" : @"配置读取或校验失败，保护关闭") :
                    !enabled ? @"配置已读取，保护关闭" :
                    (lastError ? @"本轮遇到错误" : confirmed ? @"已回读后台优先级" : @"暂无确认，可用 --diagnose 采样"));
                if (stopping) break;
                int seconds=(chosen.count || leases.count || fd<0) ? 12 : 60;
                waitCycle(&fd,&probe,seconds);
            }
        }
        if (probe>=0) notify_cancel(probeToken);
        if (fd>=0) notify_cancel(token);
        lastError=confirmed=0; attempted=0;
        reconcile(@[]);
        status(@"服务已停止");
    }
    return 0;
}

#endif
