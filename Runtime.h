#pragma once
#import "Trend.h"
// Whitelist exported metrics, never export raw report fields or events.
static inline NSDictionary *SFRuntime(NSDictionary *receipt) {
    if (!SFFresh(receipt)) return nil;
    NSDictionary *src=receipt[@"runtime"];
    if (![src isKindOfClass:NSDictionary.class]) return nil;
    NSMutableDictionary *d=[NSMutableDictionary dictionary];
    for (NSString *key in @[@"uptimeSec",@"policyScans",@"diagnosticScans",@"receipts",@"mergedReceipts",
                           @"idleDelays",@"externalChanges",@"verifiedRestores",@"otherReleases",@"unverified",
                           @"blockedReviews",@"pauses",@"resumed",@"pauseSec",@"channelReconnects",@"cpuMs"]) {
        if (!src[key] && [key isEqual:@"cpuMs"]) continue;
        if (!SFSmallInteger(src[key],INT64_MAX)) return nil;
        d[key]=src[key];
    }
    return d;
}
static inline NSString *SFRuntimeText(NSDictionary *d) {
    if (!d || d==(id)NSNull.null) return @"暂无本次运行统计";
    NSMutableString *s=[NSMutableString stringWithFormat:
        @"本次服务 %@ 秒 · CPU 累计 %@\n策略扫描 %@ · 诊断扫描 %@\n状态写入 %@ · 合并 %@ · 空闲延时 %@\n"
         "主动恢复 %@ · 外部变化 %@ · 其他释放 %@\n恢复受阻 %@ 次 · 未核实 %@\n"
         "错误暂停 %@ · 重试通过 %@ · 通知重连 %@",
         d[@"uptimeSec"],d[@"cpuMs"]?[NSString stringWithFormat:@"%@ 毫秒",d[@"cpuMs"]]:@"未知",
         d[@"policyScans"],d[@"diagnosticScans"],d[@"receipts"],d[@"mergedReceipts"],d[@"idleDelays"],
         d[@"verifiedRestores"],d[@"externalChanges"],d[@"otherReleases"],d[@"blockedReviews"],
         d[@"unverified"],d[@"pauses"],d[@"resumed"],d[@"channelReconnects"]];
    if ([d[@"pauseSec"] intValue]) [s appendFormat:@"\n采样时新调整暂停，剩余 %@ 秒",d[@"pauseSec"]];
    return s;
}
