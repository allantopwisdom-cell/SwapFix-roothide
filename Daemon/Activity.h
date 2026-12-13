// Service-local metrics. Never write app identifiers or raw process data into
// a public report. Sampling must not force a status write or a policy cycle.
static unsigned long long policyCycles,policyScans,probeScans,receiptWrites,skippedScans;
static NSTimeInterval startedAt;
static NSMutableDictionary<NSString *,NSMutableDictionary *> *appStats;
#ifdef SF_HOST_TEST
static NSTimeInterval testClock=100;
static NSTimeInterval tick(void) { return testClock; }
#else
static NSTimeInterval tick(void) { return NSProcessInfo.processInfo.systemUptime; }
#endif
#include "Health.h"
#include "Timeline.h"
static void trackSelection(NSArray *ids) {
    if (!appStats) appStats=[NSMutableDictionary dictionary];
    for (NSString *key in appStats.allKeys)
        if (![ids containsObject:key]) [appStats removeObjectForKey:key];
    for (NSString *bid in ids)
        if (!appStats[bid]) appStats[bid]=[NSMutableDictionary dictionary];
}
static BOOL externalChange(NSString *code) {
    return [code isEqual:@"band"] || [code isEqual:@"data"] || [code isEqual:@"both"];
}
static void countAction(NSString *bid, NSString *code) {
    if (externalChange(code)) externalTotal++;
    else if ([code isEqual:@"restored"]) restoredTotal++;
    else if ([code isEqual:@"unknown"] || [code isEqual:@"unverified"]) uncertainTotal++;
    else if ([code isEqual:@"identity"] || [code isEqual:@"exited"] || [code isEqual:@"boot"]) endedTotal++;
    if (!bid) return;
    NSMutableDictionary *m=appStats[bid];
    if (!m) return;
    BOOL external=externalChange(code);
    NSString *field=external || [code isEqual:@"identity"] || [code isEqual:@"exited"] || [code isEqual:@"boot"] ?
        @"released":code;
    m[field]=@([m[field] unsignedLongLongValue]+1);
    m[[field stringByAppendingString:@"At"]]=@((long long)time(NULL));
    if (external) {
        NSTimeInterval now=tick(), delta=now-[m[@"lastChange"] doubleValue];
        unsigned level=(m[@"lastChange"] && delta>=0 && delta<900) ?
            MIN(3u,[m[@"level"] unsignedIntValue]+1) : 1;
        const int pauses[]={0,60,180,600};
        m[@"level"]=@(level);
        m[@"lastChange"]=@(now);
        m[@"until"]=@(now+pauses[level]);
        m[@"external"]=@([m[@"external"] unsignedLongLongValue]+1);
    }
}
static int cooldown(NSString *bid) {
    double left=[appStats[bid][@"until"] doubleValue]-tick();
    return left>0 ? (int)ceil(left) : 0;
}
// Only delay the next scan when no recovery or other app needs review.
static int coolingInterval(NSArray *chosen, int normal) {
    if (!chosen.count || leases.count || lastError || journalBlocked) return normal;
    int earliest=60;
    for (NSString *bid in chosen) {
        int left=cooldown(bid);
        if (!left) return normal;
        earliest=MIN(earliest,left);
    }
    return earliest;
}
static NSString *activityLine(NSString *bid) {
    NSDictionary *m=appStats[bid];
    NSMutableString *s=[NSMutableString stringWithFormat:
        @"调整 %@ · 释放 %@（外部 %@）· 恢复 %@ · 冷却 %d 秒",
        m[@"adjusted"] ?: @0,m[@"released"] ?: @0,m[@"external"] ?: @0,m[@"restored"] ?: @0,cooldown(bid)];
    NSArray *keys=@[@"adjustedAt",@"releasedAt",@"restoredAt"];
    NSArray *labels=@[@"调整",@"释放",@"恢复"];
    for (NSUInteger i=0;i<keys.count;i++) {
        NSNumber *ts=m[keys[i]];
        if (ts) [s appendFormat:@"\n上次%@ %@",labels[i],SFTimeLabel(ts)];
    }
    [s appendFormat:@"\n冷却排除 %@ 次",m[@"blocked"] ?: @0];
    if (m[@"lastOutcome"]) [s appendFormat:@"\n上次处理 · %@",m[@"lastOutcome"]];
    if (m[@"trace"]) [s appendFormat:@"\n%@",traceText(m[@"trace"])];
    return s;
}
static NSString *activityTotals(void) {
    return [NSString stringWithFormat:
        @"本次服务运行 · 策略周期 %llu · 冷却跳过 %llu\n%@\n%@\n%@",
        policyCycles,skippedScans,SFRuntimeText(healthReadout(receiptWrites)),modeText(1),modeText(0)];
}
