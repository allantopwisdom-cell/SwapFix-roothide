//
//  swapfixd.m
//  SwapFix roothide port — 守护进程入口
//
//  用法：
//    swapfixd --probe         只读探测，打印报告后退出（第一次先跑这个）
//    swapfixd --apply-once    跑一次应用流程后退出（仍遵守启用开关）
//    swapfixd --enable        写入启用标记并立刻应用一次
//    swapfixd --disable       关闭启用标记（已建立的 swapfile 需重启回收）
//    swapfixd                 常驻（LaunchDaemon）
//
//  安全模型：安装后默认只探测不写；只有显式启用后才会写内核。
//

#import <Foundation/Foundation.h>
#import "sf_kernel.h"
#import "sf_locate.h"
#import "sf_apply.h"

#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>
#include <stdarg.h>
#include <string.h>
#include <time.h>
#include <signal.h>
#include <glob.h>
#include <roothide.h>
#include <pwd.h>

extern int proc_pidpath(int pid, void *buffer, uint32_t buffersize);
extern int memorystatus_control(uint32_t command, int32_t pid, uint32_t flags, void *buffer, size_t buffersize);

#define SF_MEMSTATUS_CMD_GET_PRIORITY_LIST 1
#define SF_MEMSTATUS_CMD_SET_PRIORITY_PROPERTIES 2
#define SF_MEMSTATUS_STATE_FROZEN 0x02
#define SF_MEMSTATUS_STATE_ASSERTION 0x40

typedef struct {
    pid_t pid;
    int32_t priority;
    uint64_t user_data;
    int32_t limit;
    uint32_t state;
} sf_memstatus_entry_t;

typedef struct {
    int32_t priority;
    uint64_t user_data;
} sf_memstatus_props_t;

_Static_assert(sizeof(sf_memstatus_entry_t) == 24, "entry must be 24 bytes");
_Static_assert(sizeof(sf_memstatus_props_t) == 16, "props must be 16 bytes");

static NSString *gJbroot = nil;
static NSString *gPrefsPath = nil;
static NSString *gStatusPath = nil;
static NSString *gSummaryPath = nil;
static NSString *gLogPath = nil;
static NSString *gBackupPath = nil;

static void SFLogv(NSString *fmt, va_list ap, BOOL echo)
{
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"MM-dd HH:mm:ss";
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [df stringFromDate:[NSDate date]], msg];

    if (echo) fputs(line.UTF8String, stderr);
    if (gLogPath.length) {
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:[gLogPath stringByDeletingLastPathComponent]
            withIntermediateDirectories:YES attributes:nil error:nil];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gLogPath];
        if (!fh) {
            [fm createFileAtPath:gLogPath contents:nil attributes:nil];
            fh = [NSFileHandle fileHandleForWritingAtPath:gLogPath];
        }
        @try {
            [fh seekToEndOfFile];
            [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [fh closeFile];
        } @catch (NSException *e) { (void)e; }
    }
}

static void SFLog(NSString *fmt, ...) { va_list ap; va_start(ap, fmt); SFLogv(fmt, ap, NO); va_end(ap); }
static void SFPrint(NSString *fmt, ...) { va_list ap; va_start(ap, fmt); SFLogv(fmt, ap, YES); va_end(ap); }

static NSString *SysctlString(const char *name)
{
    char buf[128] = {0};
    size_t len = sizeof(buf) - 1;
    if (sysctlbyname(name, buf, &len, NULL, 0) != 0) return nil;
    return [NSString stringWithUTF8String:buf];
}

static NSString *SwapUsageString(void)
{
    struct { uint64_t total; uint64_t avail; uint64_t used; uint32_t pagesize; int32_t encrypted; } u;
    memset(&u, 0, sizeof(u));
    size_t len = sizeof(u);
    if (sysctlbyname("vm.swapusage", &u, &len, NULL, 0) != 0) return @"(读不到)";
    return [NSString stringWithFormat:@"total=%.1fMB used=%.1fMB free=%.1fMB page=%u",
            u.total / 1048576.0, u.used / 1048576.0, u.avail / 1048576.0, u.pagesize];
}

#pragma mark - 路径

static void SetupPaths(void)
{
    gJbroot = jbroot(@"/");
    NSString *prefsDir = jbroot(@"/var/mobile/Library/Preferences");
    NSString *logsDir = jbroot(@"/var/mobile/Library/Logs");
    [[NSFileManager defaultManager] createDirectoryAtPath:prefsDir withIntermediateDirectories:YES attributes:nil error:nil];
    [[NSFileManager defaultManager] createDirectoryAtPath:logsDir withIntermediateDirectories:YES attributes:nil error:nil];

    gPrefsPath = [prefsDir stringByAppendingPathComponent:@"com.gavin.swapfix.plist"];
    gStatusPath = [prefsDir stringByAppendingPathComponent:@"swapfix.status.json"];
    gSummaryPath = [prefsDir stringByAppendingPathComponent:@"swapfix.rc3.summary.json"];
    gLogPath = [logsDir stringByAppendingPathComponent:@"swapfixd.log"];
    gBackupPath = jbroot(@"/var/mobile/swapfix.protect.backup.json");
}

#pragma mark - 配置与启用开关

static NSDictionary *LoadPrefs(void)
{
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:gPrefsPath];
    if (!d) return @{};
    if (!d[@"protect_bids"]) {
        // N20 修复：备份文件不存在时 dataWithContentsOfFile 返回 nil，
        // 直接交给 NSJSONSerialization 会抛 "data parameter is nil" 异常
        // （真机 --enable 崩溃：2026-12-08 11:28 实测）。必须先判空。
        NSData *backupData = [NSData dataWithContentsOfFile:gBackupPath];
        if (backupData.length > 0) {
            NSArray *backup = [NSJSONSerialization JSONObjectWithData:backupData options:0 error:nil];
            if ([backup isKindOfClass:[NSArray class]]) {
                NSMutableDictionary *m = [d mutableCopy];
                m[@"protect_bids"] = backup;
                d = m;
            }
        }
    }
    return d;
}

static BOOL TargetDeviceOK(void)
{
    return [SysctlString("hw.machine") isEqualToString:@"iPhone15,3"] &&
           [SysctlString("kern.osversion") isEqualToString:@"20F66"];
}

static BOOL ApplyEnabled(void)
{
    if (!TargetDeviceOK()) return NO;
    // 默认不写内核：只有设置面板里的「启用内核写入」开关（enable_apply_20f66_rc3）或 CLI --enable 打开后才会写。
    NSDictionary *prefs = LoadPrefs();
    return [prefs[@"enable_apply_20f66_rc3"] boolValue];
}

static BOOL SetApplyEnabled(BOOL on)
{
    NSMutableDictionary *d = [LoadPrefs() mutableCopy];
    d[@"enable_apply_20f66_rc3"] = @(on);
    if (![d writeToFile:gPrefsPath atomically:YES]) return NO;
    struct passwd *mobile = getpwnam("mobile");
    if (mobile && chown(gPrefsPath.fileSystemRepresentation, mobile->pw_uid, mobile->pw_gid) == 0 && chmod(gPrefsPath.fileSystemRepresentation, 0600) == 0) return YES;
    SFLog(@"配置权限更新失败");
    return NO;
}

static void BackupProtectList(NSArray *bids)
{
    if (![bids isKindOfClass:[NSArray class]]) return;
    NSData *d = [NSJSONSerialization dataWithJSONObject:bids options:0 error:nil];
    [d writeToFile:gBackupPath atomically:YES];
}

static void TrimLog(void)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary *attr = [fm attributesOfItemAtPath:gLogPath error:nil];
    unsigned long long size = [[attr objectForKey:NSFileSize] unsignedLongLongValue];
    if (size < 256 * 1024) return;
    NSData *d = [NSData dataWithContentsOfFile:gLogPath];
    if (d.length < 128 * 1024) return;
    NSData *tail = [d subdataWithRange:NSMakeRange(d.length - 128 * 1024, 128 * 1024)];
    [tail writeToFile:gLogPath atomically:YES];
}

#pragma mark - 状态

static void WriteSummary(NSString *mode, NSUInteger errors, NSString *message)
{
    if (!gSummaryPath.length) return;
    NSDictionary *summary = @{@"version": @"1.1.4~rc3", @"mode": mode ?: @"unknown",
        @"errorCount": @(errors), @"message": message ?: @"",
        @"time": @([[NSDate date] timeIntervalSince1970])};
    NSData *json = [NSJSONSerialization dataWithJSONObject:summary options:0 error:nil];
    if (![json writeToFile:gSummaryPath atomically:YES]) { SFLog(@"RC3 状态摘要写入失败"); return; }
    chmod(gSummaryPath.fileSystemRepresentation, 0644);
}

static void WriteStatus(SFKernel *k, SFLocator *loc, SFApplyResult *r, NSString *mode)
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"time"] = @([[NSDate date] timeIntervalSince1970]);
    d[@"mode"] = mode ?: @"apply";
    d[@"device"] = SysctlString("hw.machine") ?: @"?";
    d[@"osversion"] = SysctlString("kern.osversion") ?: @"?";
    d[@"kernelReady"] = @(k.ready);
    d[@"readOnly"] = @(k.readOnly);
    d[@"enabled"] = @(ApplyEnabled());
    d[@"loadPath"] = k.loadPath ?: @"";
    d[@"loadError"] = k.loadError ?: @"";
    d[@"base"] = [NSString stringWithFormat:@"0x%llx", k.base];
    d[@"slide"] = [NSString stringWithFormat:@"0x%llx", k.slide];
    d[@"swapTriple"] = [NSString stringWithFormat:@"0x%llx", loc.swapTriple];
    d[@"vmConfig"] = [NSString stringWithFormat:@"0x%llx", loc.vmConfigAddr];

    NSMutableDictionary *ps = [NSMutableDictionary dictionary];
    for (NSString *key in loc.params) {
        SFParam *p = loc.params[key];
        ps[key] = @{@"addr": [NSString stringWithFormat:@"0x%llx", p.addr],
                    @"found": @(p.found), @"verified": @(p.verified),
                    @"old": @(p.oldValue), @"note": p.note ?: @""};
    }
    d[@"params"] = ps;
    if (r) {
        d[@"applied"] = r.applied ?: @[];
        d[@"skipped"] = r.skipped ?: @[];
        d[@"errors"] = r.errors ?: @[];
    }
    d[@"log"] = loc.log ?: @[];

    NSData *json = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:nil];
    if (![json writeToFile:gStatusPath atomically:YES]) SFLog(@"完整状态写入失败");
    WriteSummary(mode, r.errors.count, !k.ready ? @"内核访问不可用，未完成探测" :
        (r.errors.count ? @"校验存在错误，不能视为生效" : @"流程已返回；仍需实机功能验证"));
}

#pragma mark - 主流程

static void RunApply(BOOL probeOnly, int *outRC)
{
    if (outRC) *outRC = 0;
    WriteSummary(@"starting", 0, @"守护进程正在处理请求");
    if (!probeOnly && !ApplyEnabled()) {
        SFLog(@"未启用（enable_apply_20f66_rc3 未开），本次只探测不写内核");
        probeOnly = YES;
    }

    SFKernel *k = [SFKernel new];
    if (![k load]) {
        SFLog(@"内核访问不可用：%@", k.loadError);
        SFApplyResult *r = [SFApplyResult new];
        [r.errors addObject:k.loadError ?: @"内核访问不可用"];
        WriteStatus(k, [[SFLocator alloc] initWithKernel:k], r, probeOnly ? @"probe" : @"apply");
        if (outRC) *outRC = 1;
        return;
    }

    SFLog(@"kernel base=0x%llx slide=0x%llx via %@ readonly=%d",
          k.base, k.slide, k.loadPath.lastPathComponent, k.readOnly);

    SFLocator *loc = [[SFLocator alloc] initWithKernel:k];
    [loc locateAll];
    for (NSString *line in loc.log) SFLog(@"%@", line);

    NSDictionary *prefs = LoadPrefs();
    BackupProtectList(prefs[@"protect_bids"]);

    NSMutableDictionary *targets = [NSMutableDictionary dictionary];
    targets[@"swap_gb"] = @([prefs[@"swap_gb"] doubleValue] > 0 ? [prefs[@"swap_gb"] doubleValue] : 2.0);
    targets[@"swap_all_apps"] = prefs[@"swap_all_apps"] ? @([prefs[@"swap_all_apps"] boolValue]) : @YES;
    targets[@"patch_vm_config"] = @NO;
    targets[@"probe_only"] = @(probeOnly);

    SFApplyResult *r = [SFApply applyKernel:k locator:loc targets:targets];
    for (NSString *s in r.applied) SFLog(@"[OK] %@", s);
    for (NSString *s in r.skipped) SFLog(@"[--] %@", s);
    for (NSString *s in r.errors) SFLog(@"[!!] %@", s);

    WriteStatus(k, loc, r, probeOnly ? @"probe" : @"apply");
    if (outRC) *outRC = (r.errors.count > 0) ? 1 : 0;

    if (probeOnly) {
        SFPrint(@"\n===== SwapFix 只读探测报告 =====");
        SFPrint(@"device=%@  osversion=%@", SysctlString("hw.machine") ?: @"?", SysctlString("kern.osversion") ?: @"?");
        SFPrint(@"libjailbreak=%@", k.loadPath ?: @"-");
        SFPrint(@"kernel base=0x%llx  slide=0x%llx  writable=%d", k.base, k.slide, !k.readOnly);
        SFPrint(@"vm.swapusage: %@", SwapUsageString());
        SFPrint(@"--- 内核段表 ---");
        for (NSString *name in k.segmentNames) {
            uint64_t va = 0, sz = 0;
            if ([k segmentNamed:name va:&va size:&sz]) SFPrint(@"  %-14@ 0x%llx  size=0x%llx", name, va, sz);
        }
        SFPrint(@"--- 已定位参数 ---");
        NSArray *keys = [loc.params.allKeys sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *key in keys) {
            SFParam *p = loc.params[key];
            if (p.found && p.verified) {
                SFPrint(@"[+] %-18@ 0x%llx  %-18@ 当前=%llu", key, p.addr, [k describeAddress:p.addr], p.oldValue);
            } else {
                SFPrint(@"[-] %-18@ %@", key, p.note ?: @"未定位");
            }
        }
        SFPrint(@"--- 定位日志 ---");
        for (NSString *line in loc.log) SFPrint(@"%@", line);
        SFPrint(@"--- 将执行 ---");
        for (NSString *s in r.applied) SFPrint(@"[OK] %@", s);
        for (NSString *s in r.skipped) SFPrint(@"[--] %@", s);
        for (NSString *s in r.errors) SFPrint(@"[!!] %@", s);
        SFPrint(@"==============================");
        if (!ApplyEnabled()) {
            SFPrint(@"当前为只读模式。确认以上结果无误后执行：");
            SFPrint(@"  /var/jb/usr/local/bin/swapfixd --enable");
        }
    }
}

#pragma mark - 后台保护

static NSString *BidForPid(pid_t pid, NSMutableDictionary<NSNumber *, NSString *> *cache)
{
    NSNumber *key = @(pid);
    NSString *cached = cache[key];
    if (cached) return cached.length > 0 ? cached : nil;

    char buf[4096];
    int len = proc_pidpath(pid, buf, sizeof(buf));
    if (len <= 0) { cache[key] = @""; return nil; }
    NSString *path = [NSString stringWithUTF8String:buf];
    if ([path hasPrefix:@"/System/Library/CoreServices/"]) { cache[key] = @""; return nil; }
    NSRange appRange = [path rangeOfString:@".app/"];
    if (appRange.location == NSNotFound) { cache[key] = @""; return nil; }
    NSString *appDir = [path substringToIndex:appRange.location + 4];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                          [appDir stringByAppendingPathComponent:@"Info.plist"]];
    NSString *bid = info[@"CFBundleIdentifier"];
    if ([bid isKindOfClass:[NSString class]] && bid.length > 0) { cache[key] = bid; return bid; }
    cache[key] = @"";
    return nil;
}

static NSMutableSet<NSNumber *> *SFGetPromotedPids(void)
{
    static NSMutableSet<NSNumber *> *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ set = [NSMutableSet set]; });
    return set;
}

static void ProtectPass(NSSet<NSString *> *protectedBids,
                        NSMutableDictionary<NSNumber *, NSString *> *pidCache)
{
    const size_t bufSize = 65536;
    void *buf = malloc(bufSize);
    if (!buf) return;

    int bytes = memorystatus_control(SF_MEMSTATUS_CMD_GET_PRIORITY_LIST, 0, 0, buf, bufSize);
    if (bytes <= 0) { free(buf); return; }

    int count = bytes / (int)sizeof(sf_memstatus_entry_t);
    sf_memstatus_entry_t *entries = (sf_memstatus_entry_t *)buf;
    NSMutableSet<NSNumber *> *livePids = [NSMutableSet setWithCapacity:count];
    NSMutableSet<NSNumber *> *promoted = SFGetPromotedPids();
    BOOL didChange = NO;

    for (int i = 0; i < count; i++) {
        pid_t pid = entries[i].pid;
        if (pid <= 0) continue;
        [livePids addObject:@(pid)];
        if (entries[i].state & SF_MEMSTATUS_STATE_ASSERTION) continue;   // 前台/关键进程

        NSString *bid = BidForPid(pid, pidCache);
        int32_t curPrio = entries[i].priority;

        if (bid && [protectedBids containsObject:bid]) {
            if (curPrio != 95) {
                sf_memstatus_props_t props = { .priority = 95, .user_data = 0 };
                int rc = memorystatus_control(SF_MEMSTATUS_CMD_SET_PRIORITY_PROPERTIES, pid, 0, &props, sizeof(props));
                SFLog(@"protect pid=%d %d->95 %@ rc=%d", pid, curPrio, bid, rc);
                if (rc == 0) { [promoted addObject:@(pid)]; didChange = YES; }
            } else {
                [promoted addObject:@(pid)];
            }
        } else {
            // 未被保护：只把本进程提升过的 pid 降回 20（名单清空/移除后也能恢复，N06）
            if (curPrio == 95 && [promoted containsObject:@(pid)]) {
                sf_memstatus_props_t props = { .priority = 20, .user_data = 0 };
                int rc = memorystatus_control(SF_MEMSTATUS_CMD_SET_PRIORITY_PROPERTIES, pid, 0, &props, sizeof(props));
                SFLog(@"restore pid=%d 95->20 rc=%d", pid, rc);
                if (rc == 0) { [promoted removeObject:@(pid)]; didChange = YES; }
            } else if (curPrio != 95) {
                [promoted removeObject:@(pid)];
            }
        }
    }

    for (NSNumber *pidKey in [pidCache allKeys]) {
        if (![livePids containsObject:pidKey]) [pidCache removeObjectForKey:pidKey];
    }
    NSMutableArray<NSNumber *> *gone = [NSMutableArray array];
    for (NSNumber *pidKey in promoted) if (![livePids containsObject:pidKey]) [gone addObject:pidKey];
    for (NSNumber *pidKey in gone) [promoted removeObject:pidKey];
    free(buf);

    // N06：写后核验——重新取列表确认提升过且仍在列表中的 pid 实际处于 95。
    if (didChange) {
        void *vb = malloc(bufSize);
        if (vb) {
            int vbytes = memorystatus_control(SF_MEMSTATUS_CMD_GET_PRIORITY_LIST, 0, 0, vb, bufSize);
            if (vbytes > 0) {
                int vcount = vbytes / (int)sizeof(sf_memstatus_entry_t);
                sf_memstatus_entry_t *ventries = (sf_memstatus_entry_t *)vb;
                for (NSNumber *pidKey in promoted) {
                    BOOL found95 = NO;
                    for (int i = 0; i < vcount; i++) {
                        if (ventries[i].pid == pidKey.intValue) {
                            found95 = (ventries[i].priority == 95);
                            break;
                        }
                    }
                    if (!found95) SFLog(@"protect verify FAIL pid=%@", pidKey);
                }
            }
            free(vb);
        }
    }
}

static NSArray<NSString *> *ProtectBIDs(NSDictionary *prefs)
{
    id arr = prefs[@"protect_bids"];
    if ([arr isKindOfClass:[NSArray class]]) return arr;
    return @[];
}

#pragma mark - main

int main(int argc, char *argv[])
{
    @autoreleasepool {
        BOOL probe = NO, once = NO;
        int enable = -1;
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--probe") == 0) probe = YES;
            else if (strcmp(argv[i], "--apply-once") == 0) once = YES;
            else if (strcmp(argv[i], "--enable") == 0) enable = 1;
            else if (strcmp(argv[i], "--disable") == 0) enable = 0;
            else { fputs("Unknown argument\n", stderr); return 2; }
        }
        if (argc > 2) { fputs("Use exactly one option\n", stderr); return 2; }
        if (!TargetDeviceOK()) {
            fputs("Unsupported device/build; no kernel access\n", stderr);
            return 2;
        }
        SetupPaths();

        NSString *machine = SysctlString("hw.machine") ?: @"?";
        NSString *osver = SysctlString("kern.osversion") ?: @"?";
        SFLog(@"swapfixd start (probe=%d once=%d enable=%d) device=%@ os=%@ jbroot=%@",
              probe, once, enable, machine, osver, gJbroot);

        if (enable >= 0) {
            if (!SetApplyEnabled(enable == 1)) {
                SFPrint(@"写入开关失败：%@", gPrefsPath);
                return 1;
            }
            SFPrint(enable ? @"已启用，开始应用内核参数" : @"已关闭，只探测不写。");
            if (enable == 0) return 0;
            int rc = 0;
            RunApply(NO, &rc);
            if (rc != 0) SetApplyEnabled(NO);
            return rc;
        }

        if (probe) {
            int rc = 0;
            RunApply(YES, &rc);
            return rc;
        }

        int rc = 0;
        RunApply(NO, &rc);
        if (once) return rc;

        // 常驻：配置变化重跑，定期补保护档位
        NSDate *prefsMTime = nil;
        NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:gPrefsPath error:nil];
        prefsMTime = attr.fileModificationDate;

        NSMutableDictionary<NSNumber *, NSString *> *pidCache = [NSMutableDictionary dictionary];
        time_t lastProtect = 0;
        while (1) {
            @autoreleasepool {
                NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:gPrefsPath error:nil];
                NSDate *m = a.fileModificationDate;
                if (m && ![m isEqualToDate:prefsMTime]) {
                    prefsMTime = m;
                    SFLog(@"配置变化，重新应用");
                    RunApply(NO, &rc);
                }

                time_t now = time(NULL);
                if (now - lastProtect >= 20) {
                    lastProtect = now;
                    NSDictionary *prefs = LoadPrefs();
                    NSArray *bids = ProtectBIDs(prefs);
                    // N05：保护写内核同样受 enable_apply_20f66_rc3 门控；名单清空时也要跑一次以恢复 95→20。
                    if (ApplyEnabled() && rc == 0) {
                        ProtectPass([NSSet setWithArray:bids], pidCache);
                    }
                    TrimLog();
                }
                sleep(5);
            }
        }
    }
    return 0;
}
