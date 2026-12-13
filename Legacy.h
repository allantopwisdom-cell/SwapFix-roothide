#pragma once
#import "Common.h"
// Shared 0.7.1/2.1.6 preference schema. Never import actions, service
// state, swap policy, or enable flags. Only accept explicitly chosen IDs.
static inline NSString *SFOldCapacity(id v) {
    if ([v isKindOfClass:NSNumber.class] &&
        CFGetTypeID((__bridge CFTypeRef)v)!=CFBooleanGetTypeID()) v=[v stringValue];
    if (![v isKindOfClass:NSString.class] || ![@[@"1",@"2",@"3",@"4"] containsObject:v]) return @"未提供有效目标";
    return [v stringByAppendingString:@" GB"];
}
static inline NSString *SFOldSwitch(id v) {
    if (![v isKindOfClass:NSNumber.class] ||
        CFGetTypeID((__bridge CFTypeRef)v)!=CFBooleanGetTypeID()) return @"未提供";
    return [v boolValue] ? @"开":@"关";
}
static inline NSString *SFOldAge(id v) {
    if ([v isKindOfClass:NSNumber.class] &&
        CFGetTypeID((__bridge CFTypeRef)v)!=CFBooleanGetTypeID()) v=[v stringValue];
    if (![v isKindOfClass:NSString.class]) return @"未提供";
    return @{@"60":@"60 秒",@"300":@"5 分钟",@"172800":@"48 小时"}[v] ?: @"未知选项";
}
static inline NSDictionary *SFOldPreview(NSDictionary *d) {
    if (![d isKindOfClass:NSDictionary.class]) return nil;
    id raw=d[@"protect_bids"];
    NSMutableOrderedSet *ids=[NSMutableOrderedSet orderedSet];
    BOOL valid=[raw isKindOfClass:NSArray.class] && [raw count]<=512;
    if (valid) for (id bid in raw) {
        if (!SFValidID(bid) || [bid hasPrefix:@"."] || [bid hasSuffix:@"."] ||
            [bid containsString:@".."]) continue;
        [ids addObject:bid];
    }
    return @{@"ids":ids.array,@"capacity":SFOldCapacity(d[@"swap_gb"]),
        @"age":SFOldAge(d[@"swap_ripe_age"]),@"dryRun":SFOldSwitch(d[@"dry_run"]),@"whole":SFOldSwitch(d[@"swap_all_apps"]),@"valid":valid ? @YES:@NO,
        @"skipped":@(valid ? [raw count]-ids.count:0)};
}
static inline NSDictionary *SFOldRead(NSString *native,NSString *redirect,uid_t owner,NSString **reason) {
    if (reason) *reason=nil;
    NSDictionary *a=SFRead(native,owner);
    NSDictionary *b=[native isEqual:redirect] ? nil:SFRead(redirect,owner);
    if (a && b && ![SFOldPreview(a) isEqual:SFOldPreview(b)]) {
        if (reason) *reason=@"检测到两份不同的旧版偏好，已暂停导入。";
        return nil;
    }
    if (!a && !b && reason) *reason=@"没有可读的原版偏好。已有 RH 名单可直接使用。";
    return SFOldPreview(a ?: b);
}
static inline NSString *SFOldText(NSDictionary *p) {
    if (!p) return @"未找到可用的旧版设置";
    NSString *list=[p[@"valid"] boolValue] ?
        [NSString stringWithFormat:@"名单 %lu 项 · 已过滤 %@ 项",(unsigned long)[p[@"ids"] count],p[@"skipped"]] : @"无可用名单";
    return [NSString stringWithFormat:@"旧目标 %@ · 整 App 换出 %@\n旧交换间隔 %@ · 只读偏好 %@\n%@",p[@"capacity"],p[@"whole"],p[@"age"],p[@"dryRun"],list];
}
#ifndef SF_HOST_TEST
static inline NSDictionary *SFLegacyLocal(NSString **reason) {
    NSString *path=@"/var/mobile/Library/Preferences/com.gavin.swapfix.plist";
    return SFOldRead(path,jbroot(@"/var/mobile/Library/Preferences/com.gavin.swapfix.plist"),501,reason);
}
#endif
static inline NSArray *SFImportCandidates(NSDictionary *preview,NSDictionary *installed) {
    NSMutableArray *out=[NSMutableArray array];
    for (NSString *bid in preview[@"ids"]) if (installed[bid]) [out addObject:bid];
    return out;
}
static inline BOOL SFMigrateList(NSString *path,NSString *undo,uid_t owner,NSDictionary *prior,
                                 NSArray *candidates,NSArray *picked,NSString **reason) {
    if (!picked.count || !SFPanelConfig(picked,NO)) return SFWriteError(reason,@"请选择 1 至 3 个 App",0);
    for (NSString *bid in picked)
        if (![candidates containsObject:bid]) return SFWriteError(reason,@"选择已变化，请重新预览",0);
    NSDictionary *raw=SFRead(path,owner);
    if (!raw) {
        struct stat st;
        if (!path.length || !lstat(path.fileSystemRepresentation,&st) || errno!=ENOENT)
            return SFWriteError(reason,@"现有偏好不可读，已取消导入",0);
    }
    if ((raw && !SFConfig(raw)) || ![(raw ?: @{}) isEqual:(prior ?: @{})])
        return SFWriteError(reason,@"现有配置已变化或无效，请重新预览",0);
    if ([raw[@"enabled"] boolValue]) return SFWriteError(reason,@"请先关闭后台保护",0);
    return SFUpdateList(path,undo,owner,picked,NO,reason);
}
