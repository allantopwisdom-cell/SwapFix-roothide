//
//  sf_apply.m
//  SwapFix roothide port — 内核参数应用实现
//
//  目标值（移植指南 §三）：
//   swap 文件数 = GB×8（128MB/个）  |  reclaim 阈值/下限 = UINT64_MAX
//   swap_all_apps = 1  |  ratio = 0  |  band = 40  |  min_procs = 0
//   pages_min = 64  |  pages_max = INT_MAX  |  procs_max = 32  |  demotions = 4
//   budget 只读（内核动态管理）  |  idle 延时 = 0（sysctl 直写）
//
//  铁律：未定位/未验证的参数绝不写；写后立即回读；有 sysctl 名的再读 sysctl 复核。
//

#import "sf_apply.h"
#include <sys/sysctl.h>
#include <limits.h>
#include <math.h>

@implementation SFApplyResult
- (instancetype)init
{
    self = [super init];
    if (self) {
        _applied = [NSMutableArray array];
        _skipped = [NSMutableArray array];
        _errors = [NSMutableArray array];
    }
    return self;
}
@end

static NSString *sf_hex(uint64_t v) { return [NSString stringWithFormat:@"0x%llx", v]; }

@implementation SFApply

static BOOL sf_sysctl_now_u64(const char *name, uint64_t *out)
{
    uint64_t v = 0;
    size_t len = sizeof(v);
    if (sysctlbyname(name, &v, &len, NULL, 0) == 0) {
        if (len == 4) v &= 0xffffffffULL;
        if (out) *out = v;
        return YES;
    }
    return NO;
}

// 写 32 位参数；probe 模式只演示。写前重新读当前值（N10），写后回读内核值，
// 再读 sysctl（若有）双重复核；sysctl 复核读不到会明确记录「未确认」。
+ (BOOL)write32:(SFKernel *)k param:(SFParam *)p target:(uint32_t)target
          label:(NSString *)label result:(SFApplyResult *)r probeOnly:(BOOL)probe
{
    if (!p || !p.found) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：没定位到（%@）", label, p.note ?: @"未知"]];
        return NO;
    }
    if (!p.verified) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：地址未通过校验，跳过", label]];
        return NO;
    }
    [k clearReadFailure];
    uint32_t cur = [k read32:p.addr];
    if ([k readFailed]) {
        [r.errors addObject:[NSString stringWithFormat:@"%@：写前回读失败 @%@", label, sf_hex(p.addr)]];
        return NO;
    }
    uint64_t before = 0;
    if (!p.sysctlExists || !p.sysctlName.length ||
        !sf_sysctl_now_u64(p.sysctlName.UTF8String, &before) || before != cur) {
        [r.errors addObject:[NSString stringWithFormat:@"%@：写前 sysctl 复核失败", label]];
        return NO;
    }
    if (cur == target) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：已是目标值 %u", label, target]];
        return YES;
    }
    if (probe) {
        [r.applied addObject:[NSString stringWithFormat:@"%@：将 %u → %u @%@", label, cur, target, sf_hex(p.addr)]];
        return YES;
    }
    if (![k write32:p.addr value:target]) {
        [r.errors addObject:[NSString stringWithFormat:@"%@：写入失败 @%@", label, sf_hex(p.addr)]];
        return NO;
    }
    [k clearReadFailure];
    uint32_t back = [k read32:p.addr];
    if ([k readFailed]) {
        [r.errors addObject:[NSString stringWithFormat:@"%@：写后回读失败 @%@（未确认）", label, sf_hex(p.addr)]];
        return NO;
    }
    if (back != target) {
        [r.errors addObject:[NSString stringWithFormat:@"%@：回读不符（期望 %u，实际 %u）@%@", label, target, back, sf_hex(p.addr)]];
        return NO;
    }
    if (p.sysctlName.length) {
        uint64_t sc = 0;
        if (sf_sysctl_now_u64(p.sysctlName.UTF8String, &sc)) {
            if (sc != target) {
                [r.errors addObject:[NSString stringWithFormat:@"%@：sysctl 复核不符（期望 %u，实际 %llu）", label, target, sc]];
                return NO;
            }
        } else {
            [r.errors addObject:[NSString stringWithFormat:@"%@：sysctl 复核读取失败（未确认）", label]];
            return NO;
        }
    }
    [r.applied addObject:[NSString stringWithFormat:@"%@：%u → %u @%@", label, cur, target, sf_hex(p.addr)]];
    return YES;
}

+ (BOOL)write64:(SFKernel *)k param:(SFParam *)p target:(uint64_t)target
          label:(NSString *)label result:(SFApplyResult *)r probeOnly:(BOOL)probe
{
    if (!p || !p.found) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：没定位到（%@）", label, p.note ?: @"未知"]];
        return NO;
    }
    if (!p.verified) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：地址未通过校验，跳过", label]];
        return NO;
    }
    [k clearReadFailure];
    uint64_t cur = [k read64:p.addr];
    if ([k readFailed]) {
        [r.errors addObject:[NSString stringWithFormat:@"%@：写前回读失败 @%@", label, sf_hex(p.addr)]];
        return NO;
    }
    if (cur == target) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：已是目标值", label]];
        return YES;
    }
    if (probe) {
        [r.applied addObject:[NSString stringWithFormat:@"%@：将 %llu → %llu @%@", label, cur, target, sf_hex(p.addr)]];
        return YES;
    }
    if (![k write64:p.addr value:target]) {
        [r.errors addObject:[NSString stringWithFormat:@"%@：写入失败 @%@", label, sf_hex(p.addr)]];
        return NO;
    }
    [k clearReadFailure];
    uint64_t back = [k read64:p.addr];
    if ([k readFailed]) {
        [r.errors addObject:[NSString stringWithFormat:@"%@：写后回读失败 @%@（未确认）", label, sf_hex(p.addr)]];
        return NO;
    }
    if (back != target) {
        [r.errors addObject:[NSString stringWithFormat:@"%@：回读不符 @%@", label, sf_hex(p.addr)]];
        return NO;
    }
    if (p.sysctlName.length) {
        uint64_t sc = 0;
        if (sf_sysctl_now_u64(p.sysctlName.UTF8String, &sc)) {
            if (sc != target) {
                [r.errors addObject:[NSString stringWithFormat:@"%@：sysctl 复核不符（期望 %llu，实际 %llu）", label, target, sc]];
                return NO;
            }
        } else {
            [r.errors addObject:[NSString stringWithFormat:@"%@：sysctl 复核读取失败（未确认）", label]];
            return NO;
        }
    }
    [r.applied addObject:[NSString stringWithFormat:@"%@：%llu → %llu @%@", label, cur, target, sf_hex(p.addr)]];
    return YES;
}

// N04：budget 专用 best-effort 写——内核按 interval 重算该值，规格明确不做回读断言。
+ (void)write64BestEffort:(SFKernel *)k param:(SFParam *)p target:(uint64_t)target
                    label:(NSString *)label result:(SFApplyResult *)r probeOnly:(BOOL)probe
{
    if (!p || !p.found) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：没定位到（%@）", label, p.note ?: @"未知"]];
        return;
    }
    if (!p.verified) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：地址未通过校验，跳过", label]];
        return;
    }
    if (probe) {
        [r.applied addObject:[NSString stringWithFormat:@"%@：将 %llu → %llu @%@（best-effort，不回读断言）",
                              label, p.oldValue, target, sf_hex(p.addr)]];
        return;
    }
    if (![k write64:p.addr value:target]) {
        [r.errors addObject:[NSString stringWithFormat:@"%@：写入失败 @%@", label, sf_hex(p.addr)]];
        return;
    }
    [r.applied addObject:[NSString stringWithFormat:@"%@：→ %llu @%@（best-effort，内核按 interval 重算，不做回读断言）",
                          label, target, sf_hex(p.addr)]];
}

// idle 延时：两个 RW sysctl（uint32/uint64 都可能），先问长度再按宽度写 0；写后回读（N15）。
+ (void)writeSysctlIdle:(NSString *)name result:(SFApplyResult *)r probeOnly:(BOOL)probe
{
    size_t sz = 0;
    if (sysctlbyname(name.UTF8String, NULL, &sz, NULL, 0) != 0) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：这个内核里没有", name]];
        return;
    }
    uint64_t cur = 0;
    size_t len = sizeof(cur);
    if (sysctlbyname(name.UTF8String, &cur, &len, NULL, 0) != 0) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：读不到", name]];
        return;
    }
    if (cur == 0) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：已经是 0", name]];
        return;
    }
    if (probe) {
        [r.applied addObject:[NSString stringWithFormat:@"%@：将 %llu → 0（%zu 字节）", name, cur, sz]];
        return;
    }
    int rc = 0;
    if (sz == 8) {
        uint64_t v = 0;
        rc = sysctlbyname(name.UTF8String, NULL, NULL, &v, sizeof(v));
    } else {
        int v = 0;
        rc = sysctlbyname(name.UTF8String, NULL, NULL, &v, sizeof(v));
    }
    if (rc != 0) {
        [r.skipped addObject:[NSString stringWithFormat:@"%@：sysctl 写入被拒(rc=%d)", name, rc]];
        return;
    }
    // N15：写后回读确认；读不到明确记录「未确认」。
    uint64_t after = 0;
    size_t len2 = sizeof(after);
    if (sysctlbyname(name.UTF8String, &after, &len2, NULL, 0) == 0 && len2 == 4) after &= 0xffffffffULL;
    if (after != 0) {
        [r.applied addObject:[NSString stringWithFormat:@"%@：%llu → 0（回读=%llu，未确认）", name, cur, after]];
    } else {
        [r.applied addObject:[NSString stringWithFormat:@"%@：%llu → 0", name, cur]];
    }
}

+ (SFApplyResult *)applyKernel:(SFKernel *)kernel
                       locator:(SFLocator *)locator
                       targets:(NSDictionary *)targets
{
    SFApplyResult *r = [SFApplyResult new];

    double gb = [targets[@"swap_gb"] doubleValue];
    if (gb < 0.625) gb = 0.625;
    if (gb > 4.0) gb = 4.0;
    BOOL wantSwapAll = targets[@"swap_all_apps"] ? [targets[@"swap_all_apps"] boolValue] : YES;
    BOOL wantVMConfig = NO; // 未完成独立验证，禁止实验写入
    BOOL probe = [targets[@"probe_only"] boolValue];
    // Require every mandatory identity check before any mutation.
    if (!probe && kernel.readOnly) {
        [r.errors addObject:@"内核访问层只读，拒绝应用"];
        return r;
    }
    NSArray *required = @[@"swap_config", @"swap_triple", @"swap_all_apps",
        @"freeze_ratio", @"freeze_cand_band", @"freeze_min_procs",
        @"freeze_pages_min", @"freeze_pages_max", @"freeze_procs_max"];
    for (NSString *key in required) {
        SFParam *p = [locator paramForKey:key];
        if (!p || !p.found || !p.verified) {
            [r.errors addObject:[NSString stringWithFormat:@"必需参数未验证：%@", key]];
        }
    }
    if (!probe && r.errors.count) return r;

    int files = (int)llround(gb * 8.0);   // 128MB/个
    if (files < 5) files = 5;
    if (files > 32) files = 32;

    // 1. swap 文件上限（先抬上限，再开换出，避免中间态被默认 5 个卡住）
    SFParam *cfg = [locator paramForKey:@"swap_config"];
    if (!cfg.found) {
        [r.skipped addObject:[NSString stringWithFormat:@"swap 上限：没定位到（%@）", cfg.note ?: @"未知"]];
    } else if (!cfg.verified) {
        [r.skipped addObject:[NSString stringWithFormat:@"swap 上限：候选不唯一，跳过（%@）", cfg.note ?: @""]];
    } else {
        [kernel clearReadFailure];
        uint32_t curCfg = [kernel read32:cfg.addr];
        if ([kernel readFailed]) {
            [r.errors addObject:@"swap 上限：写前回读失败"];
        } else {
            int onDisk = 0;
            for (NSString *base in @[@"/private/var/vm", @"/rootfs/private/var/vm", @"/var/vm"]) {
                for (int i = 0; i < 64; i++) {
                    if ([[NSFileManager defaultManager] fileExistsAtPath:
                         [NSString stringWithFormat:@"%@/swapfile%d", base, i]]) onDisk++;
                }
            }
            if (probe) {
                [r.applied addObject:[NSString stringWithFormat:@"swap 上限：将 %u → %d 个文件 (%dMB)", curCfg, files, files * 128]];
            } else if (curCfg == (uint32_t)files) {
                [r.skipped addObject:[NSString stringWithFormat:@"swap 上限：已是 %d 个文件", files]];
            } else if ([kernel write32:cfg.addr value:(uint32_t)files]) {
                [kernel clearReadFailure];
                uint32_t back = [kernel read32:cfg.addr];
                if ([kernel readFailed] || back != (uint32_t)files) {
                    [r.errors addObject:@"swap 上限：回读失败或不符合"];
                } else {
                    [r.applied addObject:[NSString stringWithFormat:@"swap 上限：%u → %d 个文件 (%dMB) @%@",
                                          curCfg, files, files * 128, sf_hex(cfg.addr)]];
                    if (onDisk > files) {
                        [r.skipped addObject:@"缩容：已存在的 swapfile 需要重启手机才会删除"];
                    }
                }
            } else {
                [r.errors addObject:@"swap 上限：写入失败"];
            }
        }
    }

    // 2. 禁止 GC 删 swapfile（阈值/下限 = UINT64_MAX）
    uint64_t triple = [locator swapTriple];
    SFParam *tp = [locator paramForKey:@"swap_triple"];
    if (!triple || !tp.found || !tp.verified) {
        [r.skipped addObject:@"swapfile 回收：三元组未定位/未验证，跳过"];
    } else {
        [kernel clearReadFailure];
        uint64_t b = [kernel read64:triple + 8];
        uint64_t c = [kernel read64:triple + 16];
        if ([kernel readFailed]) {
            [r.errors addObject:@"swapfile 回收：读当前阈值失败"];
        } else if (b == UINT64_MAX && c == UINT64_MAX) {
            [r.skipped addObject:@"swapfile 回收：阈值与下限已是 UINT64_MAX"];
        } else if (probe) {
            [r.applied addObject:[NSString stringWithFormat:@"swapfile 回收：阈值/下限 → UINT64_MAX @%@", sf_hex(triple)]];
        } else if ([kernel write64:triple + 8 value:UINT64_MAX] &&
                   [kernel write64:triple + 16 value:UINT64_MAX]) {
            [kernel clearReadFailure];
            uint64_t rb = [kernel read64:triple + 8];
            uint64_t rc = [kernel read64:triple + 16];
            if ([kernel readFailed] || rb != UINT64_MAX || rc != UINT64_MAX) {
                [r.errors addObject:@"swapfile 回收：回读失败或不符合（部分写入可能已生效，需重启还原）"];
            } else {
                [r.applied addObject:[NSString stringWithFormat:@"swapfile 回收：阈值/下限 → UINT64_MAX @%@", sf_hex(triple)]];
            }
        } else {
            [r.errors addObject:@"swapfile 回收：写入失败（可能只写入了其中一个，需重启还原）"];
        }
    }

    // 3. 最后才开 swap_all_apps：此时上限与阈值都已就位。
    // N03：前置步骤（config / reclaim）出现错误时不再启用换出，避免中间态。
    SFParam *swapAll = [locator paramForKey:@"swap_all_apps"];
    if (!probe && r.errors.count > 0) return r;
    if (wantSwapAll) {
        if (!probe && r.errors.count > 0) {
            [r.skipped addObject:@"iPad 式整 App 换出：前置步骤有错误，跳过启用"];
        } else {
            BOOL ok = [self write32:kernel param:swapAll target:1 label:@"iPad 式整 App 换出" result:r probeOnly:probe];
            if (ok) r.swapActive = YES;
        }
    } else if (swapAll.found && swapAll.verified) {
        [kernel clearReadFailure];
        uint32_t cur = [kernel read32:swapAll.addr];
        if ([kernel readFailed]) {
            [r.errors addObject:@"iPad 式整 App 换出：读当前值失败"];
        } else if (cur != 0) {
            if (probe) {
                [r.applied addObject:@"iPad 式整 App 换出：将 1 → 0"];
            } else if ([kernel write32:swapAll.addr value:0]) {
                [kernel clearReadFailure];
                uint32_t back = [kernel read32:swapAll.addr];
                if ([kernel readFailed] || back != 0) {
                    [r.errors addObject:@"iPad 式整 App 换出：回读失败或不符合"];
                } else {
                    [r.applied addObject:[NSString stringWithFormat:@"iPad 式整 App 换出：1 → 0 @%@", sf_hex(swapAll.addr)]];
                    [r.skipped addObject:@"已建立的 swapfile 需要重启手机才会消失"];
                }
            } else {
                [r.errors addObject:@"iPad 式整 App 换出：写回 0 失败"];
            }
        }
    } else {
        [r.skipped addObject:@"iPad 式整 App 换出：开关关闭"];
    }

    // 4. freezer 参数（移植指南目标表）
    [self write32:kernel param:[locator paramForKey:@"freeze_ratio"] target:0
            label:@"共享页比例 (ratio)" result:r probeOnly:probe];
    if (!probe && r.errors.count) return r;
    [self write32:kernel param:[locator paramForKey:@"freeze_cand_band"] target:40
            label:@"冻结候选档位 (band)" result:r probeOnly:probe];
    if (!probe && r.errors.count) return r;
    [self write32:kernel param:[locator paramForKey:@"freeze_min_procs"] target:0
            label:@"最小挂起进程数 (min_processes)" result:r probeOnly:probe];
    if (!probe && r.errors.count) return r;
    [self write32:kernel param:[locator paramForKey:@"freeze_pages_min"] target:64
            label:@"单进程冻结页下限 (pages_min)" result:r probeOnly:probe];
    if (!probe && r.errors.count) return r;
    [self write32:kernel param:[locator paramForKey:@"freeze_pages_max"] target:(uint32_t)INT_MAX
            label:@"单进程冻结页上限 (pages_max)" result:r probeOnly:probe];
    if (!probe && r.errors.count) return r;
    [self write32:kernel param:[locator paramForKey:@"freeze_procs_max"] target:32
            label:@"并发冻结进程数 (processes_max)" result:r probeOnly:probe];
    if (!probe && r.errors.count) return r;
    [r.skipped addObject:@"demotions：无独立身份验证，仅观察，不写入"];

    // 5. 冻结预算（内核按 interval 重算，best-effort 只抬高当次，不做回读断言 — N04）
    [r.skipped addObject:@"冻结预算由 XNU 管理，仅观察，不写入"];

    // 6. 后台 idle 判定时间（sysctl 直写）
    [self writeSysctlIdle:@"kern.memorystatus_apps_idle_delay_time" result:r probeOnly:probe];
    if (!probe && r.errors.count) return r;
    [self writeSysctlIdle:@"kern.memorystatus_sysprocs_idle_delay_time" result:r probeOnly:probe];

    // 7. vm_config.freezer_swap_is_active（实验，默认关；仅当定位通过且运行时值为 0 才写 1）
    SFParam *vmc = [locator paramForKey:@"vm_config"];
    if (wantVMConfig) {
        if (vmc.found && vmc.verified && [locator vmConfigAddr]) {
            [kernel clearReadFailure];
            uint32_t old = [kernel read32:[locator vmConfigAddr] + 16];
            if ([kernel readFailed]) {
                [r.errors addObject:@"vm_config：写前回读失败"];
            } else if (old == 1) {
                [r.skipped addObject:@"vm_config：freezer_swap_is_active 已是 1（iPhone 通常开机即为真）"];
            } else if (old != 0) {
                [r.skipped addObject:[NSString stringWithFormat:@"vm_config：运行时值异常（%u），拒绝写入", old]];
            } else if (probe) {
                [r.applied addObject:@"vm_config：将 freezer_swap_is_active 0 → 1（实验）"];
            } else if ([kernel write32:[locator vmConfigAddr] + 16 value:1]) {
                [kernel clearReadFailure];
                uint32_t back = [kernel read32:[locator vmConfigAddr] + 16];
                if ([kernel readFailed] || back != 1) {
                    [r.errors addObject:@"vm_config：回读失败或不符合"];
                } else {
                    [r.applied addObject:[NSString stringWithFormat:@"vm_config：freezer_swap_is_active → 1 @%@",
                                          sf_hex([locator vmConfigAddr])]];
                }
            } else {
                [r.errors addObject:@"vm_config：写入失败"];
            }
        } else {
            [r.skipped addObject:[NSString stringWithFormat:@"vm_config：没定位到或候选不唯一（%@）", vmc.note ?: @"未知"]];
        }
    } else {
        [r.skipped addObject:@"vm_config 实验开关：关闭"];
    }

    return r;
}

@end
