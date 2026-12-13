#pragma once
#import "Legacy.h"
#include <limits.h>
#import "Runtime.h"

static inline BOOL SFCount(id v, int maximum) {
    return SFSmallInteger(v,(unsigned long long)maximum);
}
static inline BOOL SFCountsValid(NSDictionary *s) {
    for (NSString *key in @[@"selected",@"confirmed",@"pending",@"attempted",@"restoreAttempts",@"restored",@"released",@"uncertain"])
        if (!SFCount(s[key],SFMaxApps)) return NO;
    return SFCount(s[@"error"],INT_MAX) &&
        [s[@"confirmed"] intValue]<=[s[@"selected"] intValue] &&
        [s[@"confirmed"] intValue]+[s[@"pending"] intValue]<=SFMaxApps &&
        [s[@"restored"] intValue]<=[s[@"restoreAttempts"] intValue] &&
        [s[@"active"] isKindOfClass:NSNumber.class] &&
        CFGetTypeID((__bridge CFTypeRef)s[@"active"])==CFBooleanGetTypeID();
}
static inline NSString *SFReceiptProblem(NSDictionary *s, NSDictionary *config) {
    if (!SFFresh(s)) return @"服务回执缺失、版本不符或已过期";
    if ([s[@"phase"] isEqual:@"stopped"]) return @"服务已停止";
    if (![s[@"phase"] isEqual:@"ready"]) return @"服务不可用或已暂停";
    if (!SFCountsValid(s)) return @"服务回执计数或类型无效";
    if (config && !SFConfig(config)) return @"当前配置无效";
    if (![s[@"revision"] isEqual:SFRevision(config)] ||
        [s[@"selected"] unsignedIntegerValue]!=[config[@"protect_bids"] count]) return @"服务尚未读取新配置";
    if ([s[@"error"] intValue]) return @"服务报告错误，请检查 --status";
    if ([s[@"pending"] intValue]) return @"存在待复核记录，请检查 --status";
    if ([s[@"uncertain"] intValue]) return @"本轮存在无法确认的记录";
    BOOL enabled=[config[@"enabled"] boolValue];
    if (enabled!=[s[@"active"] boolValue] || (!enabled && [s[@"confirmed"] intValue]))
        return @"开关与服务回执不一致";
    return nil;
}
// Only the numeric counters listed in the checklist. Never infer zero on failure.
static inline NSNumber *SFReadMetric(NSString *key) {
    uint64_t raw=0; size_t n=sizeof(raw);
    if (sysctlbyname(key.UTF8String,&raw,&n,NULL,0)!=0) return nil;
    if (n==sizeof(uint32_t)) return @((uint32_t)raw);
    if (n==sizeof(uint64_t)) return @(raw);
    return nil;
}
static inline NSNumber *SFWhole(void) {
    NSNumber *v=SFReadMetric(@"kern.memorystatus_swap_all_apps");
    return v && v.unsignedLongLongValue<=1 ? v : nil;
}
static inline NSString *SFWholeReadout(void) {
    NSNumber *v=SFWhole();
    return !v ? @"系统未提供有效数值" : v.boolValue ? @"系统已开启":@"系统已关闭";
}
static inline NSArray *SFGuideFields(void) {
    return @[@"freeze_private_shared_pages_ratio",@"apps_idle_delay_time",@"sysprocs_idle_delay_time",
             @"freeze_pages_max",@"freeze_pages_min",@"freeze_processes_max",@"max_freeze_demotions_daily",
             @"freeze_max_candidate_band",@"freeze_min_processes"];
}
static inline NSDictionary *SFGuideSamples(void) {
    NSMutableDictionary *metrics=[NSMutableDictionary dictionary];
    for (NSString *field in SFGuideFields()) {
        NSNumber *v=SFReadMetric([@"kern.memorystatus_" stringByAppendingString:field]);
        metrics[field]=v ?: (id)NSNull.null;
    }
    return metrics;
}
// Construct by allowlist. No process identifiers, raw config, names, dates, journal or arbitrary text.
static inline NSDictionary *SFReport(BOOL target, NSDictionary *swap, NSNumber *whole,
                                     NSDictionary *guide, NSDictionary *config, BOOL absent, NSDictionary *s) {
    BOOL valid=SFConfig(config)!=nil;
    NSString *issue=(!valid && !absent) ? @"配置无效或不可读" : SFReceiptProblem(s,config);
    NSMutableDictionary *counts=[NSMutableDictionary dictionary];
    if (SFFresh(s) && SFCountsValid(s)) {
        for (NSString *key in @[@"selected",@"confirmed",@"pending",@"attempted",@"error",@"restored",
                               @"released",@"restoreAttempts",@"uncertain"]) counts[key]=s[key];
        counts[@"ageSeconds"]=@((long long)(NSDate.date.timeIntervalSince1970-[s[@"ts"] doubleValue]));
    }
    NSUInteger available=0;
    for (NSString *key in SFGuideFields()) if ([guide[key] isKindOfClass:NSNumber.class]) available++;
    BOOL ok=target && swap && !issue;
    return @{@"schema":@2,@"runtime":SFRuntime(s) ?: (id)NSNull.null,@"swapHistory":SFTrends(s) ?: (id)NSNull.null,
        @"capabilities":@{@"changeCapacity":@NO,@"disableReclaim":@NO,@"forceAppSwap":@NO,
            @"maxSelected":@(SFMaxApps),@"experimentalBand":@(SFBackground)},@"port":@"RH10",@"targetMatch":target?@YES:@NO,
        @"configuration":valid ? @"valid" : absent ? @"absent":@"invalid",
        @"enabled":valid ? config[@"enabled"] : NSNull.null,
        @"swap":swap ?: (id)NSNull.null,@"swapAllApps":whole ?: (id)NSNull.null,
        @"memorystatus":guide,@"optionalReadCount":@(available),
        @"receiptCounters":counts,@"receiptIssue":issue ?: (id)NSNull.null,
        @"basicChecksPassed":ok?@YES:@NO};
}
#ifndef SF_HOST_TEST
static inline NSDictionary *SFLocalReport(void) {
    NSDictionary *config=SFRead(SFConfigPath,501);
    struct stat st;
    BOOL absent=!config && lstat([SFConfigPath fileSystemRepresentation],&st)<0 && errno==ENOENT;
    return SFReport(SFTarget(),SFSwapSample(),SFWhole(),SFGuideSamples(),config,absent,SFRead(SFStatusPath,0));
}
static inline NSString *SFReportSummary(NSDictionary *r) {
    NSString *receipt=r[@"receiptIssue"]==NSNull.null ? @"回执有效" : r[@"receiptIssue"];
    NSString *config=[r[@"configuration"] isEqual:@"valid"] ? @"已校验" :
        [r[@"configuration"] isEqual:@"absent"] ? @"尚未选择":@"不可读或无效";
    return [NSString stringWithFormat:@"机型与构建号%@ · Swap %@\n配置%@ · %@\n附加指标可读 %@ / %lu\n%@",
        [r[@"targetMatch"] boolValue] ? @"匹配":@"不匹配",r[@"swap"]==NSNull.null ? @"未知":@"可读",
        config,receipt,r[@"optionalReadCount"],(unsigned long)SFGuideFields().count,
        [r[@"basicChecksPassed"] boolValue] ? @"基础检查通过，未验证保活效果":@"基础检查未通过"];
}
static inline int SFPrintReport(void) {
    NSDictionary *r=SFLocalReport();
    NSData *data=[NSJSONSerialization dataWithJSONObject:r options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
    if (!data || fwrite(data.bytes,1,data.length,stdout)!=data.length || putchar('\n')==EOF) return 2;
    return [r[@"basicChecksPassed"] boolValue]?0:1;
}
static inline int SFInspect(BOOL selftest) {
    NSDictionary *r=selftest ? SFLocalReport():nil;
    BOOL target=r ? [r[@"targetMatch"] boolValue] : SFTarget();
    NSDictionary *swap=r ? (r[@"swap"]==NSNull.null ? nil:r[@"swap"]):SFSwapSample();
    printf("SwapFix RH10 · %s · target=%s\n",selftest?"selftest":"check",target?"match":"mismatch");
    puts(SFSwapDescription(swap).UTF8String);
    if (r) printf("整 App 换出 · %s\n",r[@"swapAllApps"]==NSNull.null?"未知":([r[@"swapAllApps"] boolValue]?"开":"关"));
    else printf("整 App 换出 · %s\n",SFWholeReadout().UTF8String);
    if (geteuid()==501) {
        NSString *why=nil;
        NSDictionary *old=SFLegacyLocal(&why);
        NSString *preview=old ? SFOldText(old):why;
        printf("原版偏好（只读）· %s\n",preview.UTF8String);
    }
    if (!selftest) return target && swap ? 0:1;
    puts(SFReportSummary(r).UTF8String);
    return [r[@"basicChecksPassed"] boolValue]?0:1;
}
#endif
