#pragma once
#import "Legacy.h"

static inline NSString *SFWholeReadout(void) {
    uint32_t v=0; size_t n=sizeof(v);
    if (sysctlbyname("kern.memorystatus_swap_all_apps",&v,&n,NULL,0) || n!=sizeof(v) || v>1)
        return @"系统未提供有效数值";
    return v ? @"系统已开启":@"系统已关闭";
}
static inline NSString *SFReceiptProblem(NSDictionary *status,NSDictionary *config) {
    if (!SFFresh(status)) return @"服务回执缺失、版本不符或已过期";
    if (![status[@"revision"] isEqual:SFRevision(config)]) return @"服务尚未读取新配置";
    if ([status[@"result"] isEqual:@"服务已停止"]) return @"服务已停止";
    if (![status[@"error"] isKindOfClass:NSNumber.class] || [status[@"error"] intValue])
        return @"服务报告错误，请检查 --status";
    if (![status[@"pending"] isKindOfClass:NSNumber.class] || [status[@"pending"] intValue])
        return @"存在待复核记录，请检查 --status";
    return nil;
}
#ifndef SF_HOST_TEST
// Single-shot checks of public swap counters and this port's receipt only.
static inline int SFInspect(BOOL selftest) {
    BOOL target=SFTarget();
    NSString *swap=SFSwapText();
    printf("SwapFix RH7 · %s · target=%s\n",selftest?"selftest":"check",target?"match":"mismatch");
    puts(swap.UTF8String);
    printf("整 App 换出 · %s\n",SFWholeReadout().UTF8String);
    if (geteuid()==501) {
        NSString *why=nil;
        NSDictionary *old=SFLegacyLocal(&why);
        NSString *preview=old ? SFOldText(old):why;
        printf("原版偏好（只读）· %s\n",preview.UTF8String);
    }
    BOOL ok=target && ![swap hasPrefix:@"系统未提供"];
    if (!selftest) return ok?0:1;
    NSDictionary *config=SFRead(SFConfigPath,501);
    struct stat st;
    BOOL absent=!config && lstat([SFConfigPath fileSystemRepresentation],&st)<0 && errno==ENOENT;
    BOOL configOK=absent || SFConfig(config)!=nil;
    puts(absent ? "配置 · 尚未建立" : configOK ? "配置 · 有效" : "配置 · 无法校验");
    NSString *error=SFReceiptProblem(SFRead(SFStatusPath,0),config);
    puts(error ? error.UTF8String : "服务回执 · 已更新且无待复核项");
    ok=ok && configOK && !error;
    puts(ok ? "RH7 基础检查通过" : "RH7 基础检查未通过");
    return ok?0:1;
}
#endif
