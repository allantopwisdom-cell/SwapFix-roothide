#pragma once
#import "Common.h"
// Keep only the most recent 12 committed observations. No additional poll,
// priority request, timer or storage file. Invalid samples break comparisons.
enum { SFWindow=12 };
static inline BOOL SFSmallInteger(id n, unsigned long long limit) {
    return [n isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)n)==CFNumberGetTypeID()
        && !CFNumberIsFloatType((__bridge CFNumberRef)n) && [n unsignedLongLongValue]<=limit;
}
static inline NSArray *SFAppendObservation(NSArray *prior, NSDictionary *sample, NSNumber *whole,
                                          unsigned long long elapsed, NSUInteger selected, NSUInteger confirmed) {
    NSMutableArray *out=[prior mutableCopy] ?: [NSMutableArray array];
    if (out.count && [out.lastObject[@"at"] unsignedLongLongValue]>elapsed) [out removeAllObjects];
    NSMutableDictionary *v=[@{@"at":@(elapsed),@"selected":@(selected),@"confirmed":@(confirmed)} mutableCopy];
    if (sample[@"totalBytes"] && sample[@"usedBytes"]) {
        v[@"totalBytes"]=sample[@"totalBytes"]; v[@"usedBytes"]=sample[@"usedBytes"];
    }
    if (whole) v[@"whole"]=whole;
    [out addObject:[v copy]];
    while (out.count>SFWindow) [out removeObjectAtIndex:0];
    return [out copy];
}
// Validate and rebuild every exported field. Do not copy receipt dictionaries to reports.
static inline NSDictionary *SFTrends(NSDictionary *receipt) {
    if (!SFFresh(receipt) || ![receipt[@"phase"] isEqual:@"ready"]) return nil;
    NSArray *rows=receipt[@"observations"];
    if (![rows isKindOfClass:NSArray.class] || !rows.count || rows.count>SFWindow) return nil;
    NSMutableArray *out=[NSMutableArray array];
    unsigned long long last=0,lo=0,hi=0,peak=0,previousTime=0;
    unsigned rises=0,falls=0,valid=0;
    BOOL contiguous=NO;
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:NSDictionary.class] || !SFSmallInteger(row[@"at"],INT64_MAX) ||
            !SFSmallInteger(row[@"selected"],SFMaxApps) || !SFSmallInteger(row[@"confirmed"],SFMaxApps) ||
            [row[@"confirmed"] intValue]>[row[@"selected"] intValue] ||
            (row[@"whole"] && !SFSmallInteger(row[@"whole"],1))) return nil;
        unsigned long long at=[row[@"at"] unsignedLongLongValue];
        if (at<previousTime) return nil;
        previousTime=at;
        NSNumber *total=row[@"totalBytes"],*used=row[@"usedBytes"];
        if (total || used) {
            if (!SFSmallInteger(total,INT64_MAX) || !SFSmallInteger(used,total.unsignedLongLongValue)) return nil;
            unsigned long long bytes=total.unsignedLongLongValue;
            if (contiguous) { rises+=bytes>last; falls+=bytes<last; }
            if (!valid || bytes<lo) lo=bytes;
            if (bytes>hi) hi=bytes;
            if (used.unsignedLongLongValue>peak) peak=used.unsignedLongLongValue;
            valid++; last=bytes; contiguous=YES;
        } else contiguous=NO;
        [out addObject:@{@"elapsedSec":@(at),@"totalBytes":total ?: (id)NSNull.null,
            @"usedBytes":used ?: (id)NSNull.null,@"swapAllApps":row[@"whole"] ?: NSNull.null,
            @"selected":row[@"selected"],@"confirmed":row[@"confirmed"]}];
    }
    return @{@"readable":@(valid),@"rises":@(rises),@"falls":@(falls),@"samples":out,
        @"minAllocatedBytes":valid ? (id)@(lo):NSNull.null,@"maxAllocatedBytes":valid ? (id)@(hi):NSNull.null,
        @"peakUsedBytes":valid ? (id)@(peak):NSNull.null};
}
static inline NSString *SFTrendText(NSDictionary *trend) {
    if (!trend || trend==(id)NSNull.null) return @"暂无可用趋势，请等待新的服务回执";
    if (![trend[@"readable"] intValue]) return @"最近的回执未能读取 Swap";
    return [NSString stringWithFormat:@"已分配 %.1f–%.1f MiB · 已用峰值 %.1f MiB\n可读 %@ / %lu 次 · 分配增加 %@ 次 · 减少 %@ 次",
        [trend[@"minAllocatedBytes"] doubleValue]/1048576.,[trend[@"maxAllocatedBytes"] doubleValue]/1048576.,
        [trend[@"peakUsedBytes"] doubleValue]/1048576.,trend[@"readable"],(unsigned long)[trend[@"samples"] count],
        trend[@"rises"],trend[@"falls"]];
}
static inline NSString *SFObservationText(NSDictionary *row) {
    NSString *swap=row[@"totalBytes"]==NSNull.null ? @"Swap 未知" :
        [NSString stringWithFormat:@"已用 %.1f / %.1f MiB",[row[@"usedBytes"] doubleValue]/1048576.,
            [row[@"totalBytes"] doubleValue]/1048576.];
    NSString *whole=row[@"swapAllApps"]==NSNull.null ? @"未知" : [row[@"swapAllApps"] boolValue] ? @"开":@"关";
    return [NSString stringWithFormat:@"%@\n整 App 换出%@ · 已确认 %@ / %@",swap,whole,row[@"confirmed"],row[@"selected"]];
}
