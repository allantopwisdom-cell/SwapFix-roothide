//
//  sf_locate.m
//  SwapFix roothide port — 内核参数动态定位实现
//

#import "sf_locate.h"
#include <sys/sysctl.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

typedef BOOL (^sf_scan_block)(uint64_t baseAddr, const uint8_t *buf, size_t len);

@implementation SFParam
- (NSString *)description
{
    return [NSString stringWithFormat:@"%@ addr=0x%llx w=%d found=%d verified=%d old=%llu note=%@",
            _key, _addr, (int)_width, _found, _verified, _oldValue, _note ?: @""];
}
@end

#pragma mark - sysctl 工具

static uint64_t sf_sysctl_u64(const char *name)
{
    uint64_t v = 0;
    size_t len = sizeof(v);
    if (sysctlbyname(name, &v, &len, NULL, 0) == 0) {
        if (len == 4) v &= 0xffffffffULL;
        return v;
    }
    uint32_t v32 = 0;
    len = sizeof(v32);
    if (sysctlbyname(name, &v32, &len, NULL, 0) == 0) return v32;
    return 0;
}

static BOOL sf_sysctl_exists(const char *name)
{
    size_t len = 0;
    return sysctlbyname(name, NULL, &len, NULL, 0) == 0;
}

#pragma mark - 模式匹配

// swap 三元组：hi 为 2 的幂；存在 m=k*hi（k∈[2,8]）使 b=17m/10、c=13m/10（整数除）。
// iOS 16 的 [256,870,665]（m=512,k=2）与 iOS 17 的 [256,3481,2662]（m=2048,k=8）都满足。
// 应用后形态 [hi, UINT64_MAX, UINT64_MAX] 也接受（同次开机内重定位/改容量所需）。
static BOOL sf_match_triple(uint64_t hi, uint64_t b, uint64_t c)
{
    if (hi < 8 || hi > (1ULL << 20)) return NO;
    if (hi & (hi - 1)) return NO;
    if (b == UINT64_MAX && c == UINT64_MAX) return YES;
    if (b < 64 || c < 64 || b <= c) return NO;

    uint64_t m1 = (b * 10 + 8) / 17;
    uint64_t m2 = (c * 10 + 6) / 13;
    if (m1 != m2 || m1 == 0 || (m1 % hi) != 0) return NO;
    uint64_t mult = m1 / hi;
    if (mult < 2 || mult > 8) return NO;
    if (b != (m1 * 17) / 10) return NO;
    if (c != (m1 * 13) / 10) return NO;
    return YES;
}

@implementation SFLocator {
    uint64_t _swapTriple;
    uint64_t _vmConfig;
    NSMutableArray<NSNumber *> *_vmConfigCands;
    uint8_t *_buf;
    size_t _bufSize;
    BOOL _ios17;
}

- (instancetype)initWithKernel:(SFKernel *)kernel
{
    self = [super init];
    if (self) {
        _kernel = kernel;
        _params = [NSMutableDictionary dictionary];
        _log = [NSMutableArray array];
        _vmConfigCands = [NSMutableArray array];
        _bufSize = 0x40000;
        _buf = malloc(_bufSize);
        _ios17 = [self detectIos17];
    }
    return self;
}

- (void)dealloc { if (_buf) free(_buf); }

- (BOOL)detectIos17
{
    // kern.osrelease: Darwin 22.x = iOS 16，23.x = iOS 17
    char rel[64] = {0};
    size_t len = sizeof(rel) - 1;
    if (sysctlbyname("kern.osrelease", rel, &len, NULL, 0) != 0) return NO;
    unsigned long major = strtoul(rel, NULL, 10);
    return major >= 23;
}

- (BOOL)ios17OrNewer { return _ios17; }

- (SFParam *)paramForKey:(NSString *)key { return _params[key]; }
- (uint64_t)swapTriple { return _swapTriple; }
- (uint64_t)vmConfigAddr { return _vmConfig; }

- (void)logf:(NSString *)fmt, ...
{
    va_list ap;
    va_start(ap, fmt);
    [_log addObject:[[NSString alloc] initWithFormat:fmt arguments:ap]];
    va_end(ap);
}

- (SFParam *)makeParam:(NSString *)key sysctl:(NSString *)sysctl width:(SFWidth)width
{
    SFParam *p = [SFParam new];
    p.key = key;
    p.sysctlName = sysctl;
    p.width = width;
    p.sysctlExists = YES;
    if (sysctl.length) {
        p.sysctlExists = sf_sysctl_exists(sysctl.UTF8String);
        if (p.sysctlExists) p.oldValue = sf_sysctl_u64(sysctl.UTF8String);
    }
    _params[key] = p;
    return p;
}

#pragma mark 区域枚举

- (NSArray<NSString *> *)readableDataSegments
{
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *n in @[@"__DATA", @"__DATA_CONST", @"__DATA_DIRTY", @"__BOOTDATA"]) {
        uint64_t va = 0, sz = 0;
        if ([_kernel segmentNamed:n va:&va size:&sz] && sz > 0) [out addObject:n];
    }
    return out;
}

- (BOOL)scanVA:(uint64_t)va size:(uint64_t)size block:(sf_scan_block)block
{
    if (!_buf || size == 0) return NO;
    BOOL stop = NO;
    const uint64_t overlap = 0x40;   // 块间重叠，防跨块结构漏扫
    uint64_t step = (_bufSize > overlap) ? (uint64_t)_bufSize - overlap : (uint64_t)_bufSize;
    for (uint64_t off = 0; off < size && !stop; off += step) {
        size_t n = (size_t)MIN((uint64_t)_bufSize, size - off);
        if (![_kernel read:va + off buf:_buf len:n]) continue;   // 读失败不参与匹配
        stop = block(va + off, _buf, n);
        if (n < _bufSize) break;
    }
    return stop;
}

#pragma mark 字符串与 OID

- (void)scanNames:(NSArray<NSString *> *)names
            found:(NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *)found
               va:(uint64_t)va size:(uint64_t)size
{
    [self scanVA:va size:size block:^BOOL(uint64_t baseAddr, const uint8_t *buf, size_t len) {
        for (NSString *name in names) {
            NSMutableArray<NSNumber *> *arr = found[name];
            if (arr.count >= 8) continue;   // 每个名字最多收集 8 处出现
            const char *s = name.UTF8String;
            size_t slen = strlen(s);
            if (slen == 0 || len < slen + 1) continue;
            for (size_t i = 0; i + slen < len; i++) {
                if (buf[i] != s[0]) continue;
                if (i > 0 && buf[i - 1] != 0) continue;   // 只认完整名字
                if (memcmp(buf + i, s, slen) == 0 && buf[i + slen] == 0) {
                    NSNumber *addr = @(baseAddr + i);
                    if (![arr containsObject:addr]) [arr addObject:addr];
                    if (arr.count >= 8) break;
                }
            }
        }
        BOOL all = YES;
        for (NSString *name in names) if (found[name].count == 0) { all = NO; break; }
        return all;
    }];
}

- (NSDictionary<NSString *, NSMutableArray<NSNumber *> *> *)findStrings:(NSArray<NSString *> *)names
{
    NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *found = [NSMutableDictionary dictionary];
    for (NSString *n in names) found[n] = [NSMutableArray array];
    uint64_t cva = 0, csz = 0;
    if ([_kernel sectionNamed:@"__cstring" inSegment:@"__TEXT" va:&cva size:&csz] && csz) {
        [self scanNames:names found:found va:cva size:csz];
    }
    BOOL all = YES;
    for (NSString *n in names) if (found[n].count == 0) { all = NO; break; }
    if (!all) {
        for (NSString *seg in @[@"__TEXT", @"__TEXT_EXEC", @"__DATA_CONST", @"__DATA", @"__DATA_DIRTY", @"__LINKEDIT"]) {
            uint64_t va = 0, size = 0;
            if (![_kernel segmentNamed:seg va:&va size:&size] || size == 0) continue;
            [self scanNames:names found:found va:va size:size];
            BOOL allNow = YES;
            for (NSString *n in names) if (found[n].count == 0) { allNow = NO; break; }
            if (allNow) break;
        }
    }
    return found;
}

// 数据段里扫「指向字符串地址的 qword」= sysctl_oid.name 字段地址。
// targets 可能包含同名字符串的多个出现地址（N17），全部参与反查。
- (NSDictionary<NSNumber *, NSArray<NSNumber *> *> *)findOidNameFields:(NSArray<NSNumber *> *)targets
{
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    if (targets.count == 0) return out;

    NSMutableArray<NSNumber *> *stripped = [NSMutableArray arrayWithCapacity:targets.count];
    for (NSNumber *t in targets) [stripped addObject:@([_kernel stripPAC:t.unsignedLongLongValue])];

    for (NSString *seg in [self readableDataSegments]) {
        uint64_t va = 0, size = 0;
        if (![_kernel segmentNamed:seg va:&va size:&size] || size == 0) continue;
        [self scanVA:va size:size block:^BOOL(uint64_t baseAddr, const uint8_t *buf, size_t len) {
            for (size_t i = 0; i + 8 <= len; i += 8) {
                uint64_t q = 0;
                memcpy(&q, buf + i, 8);
                uint64_t s = [_kernel stripPAC:q];
                for (NSUInteger k = 0; k < stripped.count; k++) {
                    if (s == stripped[k].unsignedLongLongValue) {
                        NSNumber *key = targets[k];
                        NSMutableArray *arr = out[key];
                        if (!arr) { arr = [NSMutableArray array]; out[key] = arr; }
                        if (arr.count < 8) [arr addObject:@(baseAddr + i)];
                        break;
                    }
                }
            }
            return NO;
        }];
    }
    return out;
}

- (BOOL)verifyParam:(SFParam *)param oidNameFields:(NSArray<NSNumber *> *)ptrs
{
    uint64_t want = param.oldValue;
    NSMutableOrderedSet<NSNumber *> *hits = [NSMutableOrderedSet orderedSet];
    NSMutableSet<NSNumber *> *seen = [NSMutableSet set];
    NSMutableString *dbg = [NSMutableString string];
    BOOL sawDynamic = NO;
    BOOL sawReadError = NO;

    for (NSNumber *n in ptrs) {
        uint64_t nameField = n.unsignedLongLongValue;
        [_kernel clearReadFailure];
        uint64_t arg1 = [_kernel read64:nameField - 0x10];   // 布局 name@+0x28 → arg1@+0x18
        uint64_t handler = [_kernel read64:nameField + 0x08];
        uint64_t fmtPtr = [_kernel read64:nameField + 0x10];
        if ([_kernel readFailed]) { sawReadError = YES; continue; }

        [dbg appendFormat:@" oid@0x%llx arg1=0x%llx", nameField, arg1];

        // 16.5 的 handler 指针带 PAC、剥不干净；只要求非零。
        // 真正的安全网：fmt 可打印 + 候选在数据段 + sysctl 值唯一匹配。
        if (!handler) continue;

        char fmt[4] = {0};
        uint64_t fp = [_kernel stripPAC:fmtPtr];
        if (fp) {
            [_kernel clearReadFailure];
            if (![_kernel read:fp buf:fmt len:3]) { sawReadError = YES; }
        }
        if ([_kernel readFailed]) { sawReadError = YES; continue; }
        BOOL ok = NO;
        for (int i = 0; i < 3 && fmt[i]; i++) {
            if (fmt[i] >= 0x20 && fmt[i] <= 0x7e) ok = YES; else { ok = NO; break; }
        }
        if (!ok) continue;

        if (!arg1) { sawDynamic = YES; continue; }           // SYSCTL_PROC 动态 handler

        NSMutableArray<NSNumber *> *cands = [NSMutableArray array];
        if ([_kernel isDataPointer:arg1]) {
            [_kernel clearReadFailure];
            uint64_t gotArg1 = (param.width == SFWidth64) ? [_kernel read64:arg1] : [_kernel read32:arg1];
            if ([_kernel readFailed]) { sawReadError = YES; continue; }
            if (gotArg1 == want) {
                // arg1 直指变量且值匹配（SYSCTL_INT/QUAD 型）→ 优先采用
                cands = [NSMutableArray arrayWithObject:@(arg1)];
            } else {
                // EXPERIMENT_FACTOR_*：arg1 指向 spec 结构，变量是其中某个指针字段。
                // 同时把 arg1 本体也保留为候选（SYSCTL_INT 型变量的值可能随后变化）。
                [cands addObject:@(arg1)];
                for (uint64_t off = 0; off <= 0x40; off += 8) {
                    [_kernel clearReadFailure];
                    uint64_t v = [_kernel read64:arg1 + off];
                    if ([_kernel readFailed]) { sawReadError = YES; break; }
                    uint64_t s = [_kernel stripPAC:v];
                    if (s && [_kernel isDataPointer:s]) [cands addObject:@(s)];
                }
            }
        }

        for (NSNumber *c in cands) {
            uint64_t addr = c.unsignedLongLongValue;
            if ([seen containsObject:@(addr)]) continue;
            [seen addObject:@(addr)];
            [_kernel clearReadFailure];
            uint64_t got = (param.width == SFWidth64) ? [_kernel read64:addr] : [_kernel read32:addr];
            if ([_kernel readFailed]) { sawReadError = YES; continue; }
            if (got == want) [hits addObject:@(addr)];
        }
    }

    if (hits.count == 1 && !sawReadError) {
        param.addr = hits.firstObject.unsignedLongLongValue;
        param.found = YES;
        param.verified = YES;
        param.note = [NSString stringWithFormat:@"OID 校验通过 @%@", [_kernel describeAddress:param.addr]];
        return YES;
    }
    if (sawReadError) {
        param.note = @"读取过程中出现内核读失败，拒绝写入";
        return NO;
    }
    if (hits.count > 1) {
        param.note = [NSString stringWithFormat:@"多个候选都能匹配，拒绝写入 (%lu 个)", (unsigned long)hits.count];
        return NO;
    }
    if (sawDynamic) {
        param.note = @"该 sysctl 由 handler 动态计算（arg1=0），没有静态变量可写";
        return NO;
    }
    param.note = [NSString stringWithFormat:@"候选与 sysctl 当前值(%llu)不符 (%@)", want, dbg];
    return NO;
}

// 兜底：直接按 struct sysctl_oid 布局扫（number/kind/arg1/name/handler/fmt 六项一起校验）。
- (NSDictionary<NSString *, NSNumber *> *)findOIDStructsForNames:(NSArray<NSString *> *)names
{
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    NSSet *wanted = [NSSet setWithArray:names];

    for (NSString *seg in @[@"__DATA", @"__DATA_CONST", @"__DATA_DIRTY"]) {
        uint64_t va = 0, size = 0;
        if (![_kernel segmentNamed:seg va:&va size:&size] || size < 0x48) continue;
        [self scanVA:va size:size block:^BOOL(uint64_t baseAddr, const uint8_t *buf, size_t len) {
            if (len < 0x48) return NO;
            for (size_t i = 0; i + 0x48 <= len; i += 8) {
                int32_t num = 0, kind = 0;
                memcpy(&num, buf + i + 0x10, 4);
                memcpy(&kind, buf + i + 0x14, 4);
                if (num < 0 || num > 0x7fff) continue;
                int t = kind & 0xf;
                if (t < 1 || t > 6) continue;

                uint64_t nameP = 0, handler = 0, fmt = 0;
                memcpy(&nameP, buf + i + 0x28, 8);
                memcpy(&handler, buf + i + 0x30, 8);
                memcpy(&fmt, buf + i + 0x38, 8);
                if (![_kernel isCodePointer:nameP] || ![_kernel isCodePointer:handler] || ![_kernel isCodePointer:fmt]) continue;

                char nm[64] = {0};
                if (![_kernel read:[_kernel stripPAC:nameP] buf:nm len:63]) continue;
                NSString *s = [NSString stringWithUTF8String:nm];
                if (!s || ![wanted containsObject:s] || out[s]) continue;
                out[s] = @(baseAddr + i);
                if (out.count >= names.count) return YES;
            }
            return NO;
        }];
        if (out.count >= names.count) break;
    }
    return out;
}

- (void)resolveAllSysctls
{
    struct { const char *key; const char *sysctl; SFWidth w; } table[] = {
        {"swap_all_apps",   "kern.memorystatus_swap_all_apps",                      SFWidth32},
        {"freeze_enabled",  "vm.freeze_enabled",                                    SFWidth32},
        {"freeze_ratio",    "kern.memorystatus_freeze_private_shared_pages_ratio",  SFWidth32},
        {"freeze_cand_band","kern.memorystatus_freeze_max_candidate_band",          SFWidth32},
        {"freeze_min_procs","kern.memorystatus_freeze_min_processes",               SFWidth32},
        {"freeze_pages_min","kern.memorystatus_freeze_pages_min",                   SFWidth32},
        {"freeze_pages_max","kern.memorystatus_freeze_pages_max",                   SFWidth32},
        {"freeze_procs_max","kern.memorystatus_freeze_processes_max",               SFWidth32},
        {"freeze_demotions","kern.memorystatus_max_freeze_demotions_daily",         SFWidth32},
        {"freeze_budget",   "kern.memorystatus_freeze_budget_pages_remaining",      SFWidth64},
    };
    const size_t count = sizeof(table) / sizeof(table[0]);

    NSMutableArray<NSString *> *shortNames = [NSMutableArray array];
    NSMutableArray<SFParam *> *paramList = [NSMutableArray array];

    for (size_t i = 0; i < count; i++) {
        NSString *key = [NSString stringWithUTF8String:table[i].key];
        NSString *full = [NSString stringWithUTF8String:table[i].sysctl];
        [paramList addObject:[self makeParam:key sysctl:full width:table[i].w]];
        NSRange dot = [full rangeOfString:@"." options:NSBackwardsSearch];
        [shortNames addObject:dot.location != NSNotFound ? [full substringFromIndex:dot.location + 1] : full];
    }

    NSDictionary<NSString *, NSMutableArray<NSNumber *> *> *strAddrs = [self findStrings:shortNames];
    NSMutableArray<NSNumber *> *targets = [NSMutableArray array];
    for (NSString *sn in shortNames) {
        for (NSNumber *a in strAddrs[sn]) [targets addObject:a];
    }
    NSDictionary<NSNumber *, NSArray<NSNumber *> *> *oidFields = [self findOidNameFields:targets];

    for (NSUInteger i = 0; i < paramList.count; i++) {
        SFParam *p = paramList[i];
        NSString *sn = shortNames[i];
        if (!p.sysctlExists) {
            p.note = [NSString stringWithFormat:@"这个内核里没有 %@", p.sysctlName];
            [self logf:@"[-] %@ : %@", p.key, p.note];
            continue;
        }
        NSMutableArray<NSNumber *> *addrs = strAddrs[sn];
        if (!addrs.count) {
            p.note = @"内核里没找到 sysctl 名字字符串";
            [self logf:@"[-] %@ : %@", p.key, p.note];
            continue;
        }
        NSMutableArray<NSNumber *> *fields = [NSMutableArray array];
        for (NSNumber *a in addrs) {
            for (NSNumber *f in (oidFields[a] ?: @[])) if (![fields containsObject:f]) [fields addObject:f];
        }
        if (fields.count == 0) {
            p.note = @"没找到引用该名字的 sysctl_oid";
            [self logf:@"[-] %@ : %@", p.key, p.note];
            continue;
        }
        if ([self verifyParam:p oidNameFields:fields]) {
            [self logf:@"[+] %@ @0x%llx old=%llu %@", p.key, p.addr, p.oldValue, [_kernel describeAddress:p.addr]];
        } else {
            [self logf:@"[-] %@ : %@", p.key, p.note];
        }
    }

    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    for (NSUInteger i = 0; i < paramList.count; i++) {
        if (!paramList[i].found && paramList[i].sysctlExists) [missing addObject:shortNames[i]];
    }
    if (missing.count == 0) return;

    NSDictionary<NSString *, NSNumber *> *structs = [self findOIDStructsForNames:missing];
    [self logf:@"[*] 结构扫描：%lu/%lu 个名字命中", (unsigned long)structs.count, (unsigned long)missing.count];
    for (NSUInteger i = 0; i < paramList.count; i++) {
        SFParam *p = paramList[i];
        if (p.found || !p.sysctlExists) continue;
        NSNumber *oid = structs[shortNames[i]];
        if (!oid) continue;
        if ([self verifyParam:p oidNameFields:@[@(oid.unsignedLongLongValue + 0x28)]]) {
            [self logf:@"[+] %@ @0x%llx old=%llu（结构法）", p.key, p.addr, p.oldValue];
        } else {
            [self logf:@"[-] %@ : %@（结构法）", p.key, p.note];
        }
    }

    // demotions 在 iOS 16.5 没有 sysctl（17.x 才有），只能用值扫描回退：
    // 声明顺序 cand_band -> demotions -> thaw 阈值（freeze.c），且 16.1.1 实测
    // demotions 与 pages_max/budget/pages_min/proc_max 在 ±0x100 的紧簇内。
    // 约束：值 ∈ {2,4}、不是已定位参数自身、唯一命中且贴近已知 freezer 地址，才通过。
    [self locateDemotionsFallback];
}

- (void)locateDemotionsFallback
{
    SFParam *p = _params[@"freeze_demotions"];
    if (!p) {
        p = [self makeParam:@"freeze_demotions" sysctl:@"kern.memorystatus_max_freeze_demotions_daily" width:SFWidth32];
    }
    if (p.found) return;
    if (p.sysctlExists) { p.note = @"有 sysctl 但 OID 定位失败"; [self logf:@"[-] freeze_demotions : %@", p.note]; return; }

    NSArray<NSString *> *anchors = @[@"freeze_pages_max", @"freeze_budget", @"freeze_pages_min", @"freeze_procs_max", @"freeze_cand_band"];
    uint64_t lo = UINT64_MAX, hi = 0;
    for (NSString *k in anchors) {
        SFParam *a = _params[k];
        if (a && a.found && a.verified) {
            if (a.addr < lo) lo = a.addr;
            if (a.addr > hi) hi = a.addr;
        }
    }
    if (lo == UINT64_MAX || hi == 0) {
        p.note = @"无 sysctl，且相邻 freezer 参数未定位，跳过";
        [self logf:@"[-] freeze_demotions : %@", p.note];
        return;
    }

    uint64_t start = (lo > 0x1000) ? lo - 0x1000 : lo;
    uint64_t len = (hi - start) + 0x2000;
    uint8_t *win = malloc((size_t)len);
    if (!win) { p.note = @"内存不足"; return; }
    [_kernel clearReadFailure];
    if (![_kernel read:start buf:win len:(size_t)len]) {
        free(win);
        p.note = @"读取 freezer 区域失败";
        return;
    }
    size_t got = (size_t)len;

    NSMutableArray<NSNumber *> *hits = [NSMutableArray array];
    for (size_t i = 0; i + 4 <= got; i += 4) {
        uint32_t v = 0;
        memcpy(&v, win + i, 4);
        if (v != 2 && v != 4) continue;
        uint64_t addr = start + i;
        // 只接受数据段内的候选（N11）
        if (![_kernel isDataPointer:addr]) continue;
        // 排除已定位参数占用的完整区间（含 64 位参数的高/低半字）
        BOOL isLocated = NO;
        for (SFParam *a in _params.allValues) {
            if (a.found && a.verified && addr >= a.addr && addr < a.addr + (uint64_t)a.width) {
                isLocated = YES;
                break;
            }
        }
        if (isLocated) continue;
        [hits addObject:@(addr)];
    }
    free(win);

    if (hits.count == 1) {
        uint64_t addr = hits.firstObject.unsignedLongLongValue;
        [_kernel clearReadFailure];
        uint32_t val = [_kernel read32:addr];
        if ([_kernel readFailed]) {
            p.note = @"值扫描命中但回读失败，拒绝写入";
            [self logf:@"[-] freeze_demotions : %@", p.note];
            return;
        }
        p.addr = addr;
        p.found = YES;
        p.verified = NO;
        p.oldValue = val;
        p.note = [NSString stringWithFormat:@"仅值扫描，身份未独立验证（%u）@%@", (uint32_t)p.oldValue, [_kernel describeAddress:addr]];
        [self logf:@"[+] freeze_demotions @0x%llx %@", addr, p.note];
    } else {
        p.note = [NSString stringWithFormat:@"无 sysctl，值扫描候选 %lu 个不唯一，拒绝写入", (unsigned long)hits.count];
        [self logf:@"[-] freeze_demotions : %@", p.note];
    }
}

#pragma mark swap 三元组 + config 对

- (void)locateSwapTriple
{
    SFParam *p = [self makeParam:@"swap_triple" sysctl:nil width:SFWidth64];
    NSMutableSet<NSNumber *> *hits = [NSMutableSet set];   // 按规范化地址去重（防块重叠重复命中）

    for (NSString *seg in @[@"__DATA", @"__DATA_CONST", @"__DATA_DIRTY"]) {
        uint64_t va = 0, size = 0;
        if (![_kernel segmentNamed:seg va:&va size:&size] || size < 24) continue;
        [self scanVA:va size:size block:^BOOL(uint64_t baseAddr, const uint8_t *buf, size_t len) {
            if (len < 24) return NO;
            for (size_t i = 0; i + 24 <= len; i += 8) {
                uint64_t hi = 0, b = 0, c = 0;
                memcpy(&hi, buf + i, 8);
                memcpy(&b, buf + i + 8, 8);
                memcpy(&c, buf + i + 16, 8);
                if (sf_match_triple(hi, b, c)) [hits addObject:@(baseAddr + i)];
            }
            return NO;
        }];
    }

    if (hits.count == 1) {
        _swapTriple = hits.anyObject.unsignedLongLongValue;
        [_kernel clearReadFailure];
        uint64_t hi = [_kernel read64:_swapTriple];
        uint64_t b = [_kernel read64:_swapTriple + 8];
        uint64_t c = [_kernel read64:_swapTriple + 16];
        if ([_kernel readFailed]) {
            p.note = @"三元组命中但回读失败，拒绝写入";
            [self logf:@"[-] %@", p.note];
            _swapTriple = 0;
            return;
        }
        p.addr = _swapTriple;
        p.found = YES;
        p.verified = YES;
        p.oldValue = hi;
        p.note = [NSString stringWithFormat:@"hiwater=%llu reclaim=%llu minimum=%llu (%@)",
                  hi, b, c, [_kernel describeAddress:_swapTriple]];
        [self logf:@"[+] swap 三元组 @0x%llx %@", _swapTriple, p.note];
    } else if (hits.count == 0) {
        p.note = @"没扫描到 swap 三元组（内核结构可能变化，需更新匹配规则）";
        [self logf:@"[-] %@", p.note];
    } else {
        p.note = [NSString stringWithFormat:@"swap 三元组候选不唯一（%lu 个），拒绝写入", (unsigned long)hits.count];
        [self logf:@"[-] %@", p.note];
    }
}

- (int)swapFilesOnDisk
{
    // roothide 把 /var 重定向到 jbroot；真实 /var/vm 可能只在 /rootfs 前缀下可见
    NSArray<NSString *> *bases = @[@"/private/var/vm", @"/rootfs/private/var/vm", @"/var/vm"];
    int best = 0;
    for (NSString *base in bases) {
        int files = 0;
        for (int i = 0; i < 64; i++) {
            NSString *path = [NSString stringWithFormat:@"%@/swapfile%d", base, i];
            if ([[NSFileManager defaultManager] fileExistsAtPath:path]) files++;
        }
        if (files > best) best = files;
    }
    return best;
}

- (void)locateSwapConfig
{
    SFParam *p = [self makeParam:@"swap_config" sysctl:nil width:SFWidth32];
    if (!_swapTriple) {
        p.note = @"依赖 swap 三元组，未定位";
        [self logf:@"[-] %@", p.note];
        return;
    }

    int filesOnDisk = [self swapFilesOnDisk];

    // 已知布局：config/files/pinned 在 triple 之前
    // （16.1.1/16.5 = -0x90；17.x = -0x98；留 -0xa0/-0x88 兼容）。
    // vm_num_swap_files 是「本次开机活跃计数」，可能小于磁盘文件数。
    uint64_t offs[4] = {0x90, 0x98, 0xa0, 0x88};
    NSMutableArray<NSNumber *> *anchors = [NSMutableArray array];
    uint64_t anchorAddr = 0;
    uint32_t anchorCfg = 0, anchorFiles = 0, anchorPin = 0;
    uint64_t anchorOff = 0;
    for (int i = 0; i < 4; i++) {
        uint64_t a = _swapTriple - offs[i];
        [_kernel clearReadFailure];
        uint32_t cfg = [_kernel read32:a];
        uint32_t fls = [_kernel read32:a + 4];
        uint32_t pin = [_kernel read32:a + 8];
        if ([_kernel readFailed]) continue;   // 读失败不算锚点
        if (cfg >= 4 && cfg <= 64 && fls <= 64 && fls <= cfg &&
            (int)fls <= filesOnDisk && pin == 0) {
            [anchors addObject:@(offs[i])];
            anchorAddr = a;
            anchorCfg = cfg;
            anchorFiles = fls;
            anchorPin = pin;
            anchorOff = offs[i];
        }
    }
    if (anchors.count == 1) {
        p.addr = anchorAddr;
        p.found = YES;
        p.verified = YES;
        p.oldValue = anchorCfg;
        p.note = [NSString stringWithFormat:@"layout-verified @triple-0x%llx config=%u files=%u pinned=%u (disk=%d)",
                  anchorOff, anchorCfg, anchorFiles, anchorPin, filesOnDisk];
        [self logf:@"[+] swap config @0x%llx %@", anchorAddr, p.note];
        return;
    }
    if (anchors.count > 1) {
        p.note = [NSString stringWithFormat:@"布局候选不唯一（%lu 个），拒绝写入", (unsigned long)anchors.count];
        [self logf:@"[-] %@", p.note];
        return;
    }

    // 回退：宽窗扫描（b == 磁盘数；c==0），候选必须唯一（N02：不再按距离放行）
    uint64_t window = 0x40000;
    uint64_t start = (_swapTriple > window) ? _swapTriple - window : _swapTriple;
    size_t size = (size_t)(window + 0x10000);
    uint8_t *win = malloc(size);
    if (!win) { p.note = @"内存不足"; return; }
    [_kernel clearReadFailure];
    BOOL okRead = [_kernel read:start buf:win len:size];
    if (!okRead) {
        size = 0x10000;
        start = (_swapTriple > 0x8000) ? _swapTriple - 0x8000 : _swapTriple;
        [_kernel clearReadFailure];
        okRead = [_kernel read:start buf:win len:size];
    }
    if (!okRead || [_kernel readFailed]) {
        free(win);
        p.note = @"读取 swap 三元组附近内存失败";
        [self logf:@"[-] %@", p.note];
        return;
    }
    NSMutableArray<NSNumber *> *hits = [NSMutableArray array];
    for (size_t i = 0; i + 12 <= size; i += 4) {
        int32_t a = 0, b = 0, c = 0;
        memcpy(&a, win + i, 4);
        memcpy(&b, win + i + 4, 4);
        memcpy(&c, win + i + 8, 4);
        if (a < 4 || a > 64) continue;
        if (b != filesOnDisk || b > a) continue;
        if (c != 0) continue;
        [hits addObject:@(start + i)];
    }
    free(win);

    if (hits.count == 0) {
        p.note = [NSString stringWithFormat:@"无布局锚点且无 (config, files=%d, pinned=0) 结构", filesOnDisk];
        [self logf:@"[-] %@", p.note];
        return;
    }
    if (hits.count > 1) {
        p.note = [NSString stringWithFormat:@"scan fallback 候选不唯一（%lu 个），拒绝写入", (unsigned long)hits.count];
        [self logf:@"[-] %@", p.note];
        return;
    }
    uint64_t best = hits.firstObject.unsignedLongLongValue;
    [_kernel clearReadFailure];
    uint32_t bestCfg = [_kernel read32:best];
    uint32_t bestFl = [_kernel read32:best + 4];
    uint32_t bestPin = [_kernel read32:best + 8];
    if ([_kernel readFailed]) {
        p.note = @"scan fallback 命中但回读失败，拒绝写入";
        [self logf:@"[-] %@", p.note];
        return;
    }
    p.addr = best;
    p.found = YES;
    p.verified = YES;
    p.oldValue = bestCfg;
    p.note = [NSString stringWithFormat:@"scan fallback config=%u files=%u pinned=%u（唯一候选，磁盘 files=%d）",
              bestCfg, bestFl, bestPin, filesOnDisk];
    [self logf:@"[+] swap config @0x%llx %@", best, p.note];
}

#pragma mark vm_config（实验开关，默认不写）

- (NSDictionary *)overrides
{
    static NSDictionary *d;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        d = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.gavin.swapfix.offsets.plist"];
    });
    return d;
}

- (uint64_t)overrideValueForKey:(NSString *)key
{
    id v = [self overrides][key];
    if ([v isKindOfClass:[NSNumber class]]) return [v unsignedLongLongValue];
    if ([v isKindOfClass:[NSString class]]) {
        unsigned long long x = 0;
        if ([[NSScanner scannerWithString:v] scanHexLongLong:&x]) return x;
    }
    return 0;
}

- (void)locateVMConfig
{
    SFParam *p = [self makeParam:@"vm_config" sysctl:nil width:SFWidth32];
    // 16.5 与 17.x 的 struct vm_config 布局一致（5 布尔，freezer_swap_is_active@+16）；
    // iPhone 的 device tree 开机即置真，但移植原则是「运行时读值为 0 才写 1」，
    // 所以无论哪个版本都先尝试定位，写入决策留在应用层。
    [self logf:@"[i] 扫描 vm_config（freezer_swap_is_active 门控，运行时读值为 0 才写）"];

    uint64_t ov = [self overrideValueForKey:@"vm_config"];
    if (ov) {
        // N12：override 只是待验证候选——必须整体落在数据段、对齐并满足 5 布尔模式。
        if ((ov & 3) != 0 || ![_kernel isDataPointer:ov] || ![_kernel isDataPointer:ov + 20]) {
            [self logf:@"[-] 覆盖的 vm_config 0x%llx 不在数据段或未对齐，忽略", ov];
        } else {
            [_kernel clearReadFailure];
            uint32_t a = [_kernel read32:ov], b = [_kernel read32:ov + 4];
            uint32_t c = [_kernel read32:ov + 8], d = [_kernel read32:ov + 12];
            uint32_t e = [_kernel read32:ov + 16], pad = [_kernel read32:ov + 20];
            if ([_kernel readFailed]) {
                [self logf:@"[-] 覆盖的 vm_config 0x%llx 回读失败，忽略", ov];
            } else if (a == 1 && b <= 1 && c == 1 && d <= 1 && e <= 1 && pad == 0) {
                _vmConfig = ov;
                p.addr = ov;
                p.found = YES;
                p.verified = YES;
                p.oldValue = e;
                [self logf:@"[+] vm_config @0x%llx（手动覆盖，模式校验通过）freezer_swap=%u", ov, e];
                return;
            } else {
                [self logf:@"[-] 覆盖的 vm_config 0x%llx 校验不通过，忽略", ov];
            }
        }
    }

    for (NSString *seg in @[@"__DATA", @"__DATA_DIRTY"]) {
        uint64_t va = 0, size = 0;
        if (![_kernel segmentNamed:seg va:&va size:&size] || size < 32) continue;
        [self scanVA:va size:size block:^BOOL(uint64_t baseAddr, const uint8_t *buf, size_t len) {
            for (size_t i = 0; i + 24 <= len; i += 4) {
                uint32_t a = 0, b = 0, c = 0, d = 0, e = 0, pad = 0;
                memcpy(&a, buf + i, 4);
                if (a != 1) continue;
                memcpy(&b, buf + i + 4, 4);
                memcpy(&c, buf + i + 8, 4);
                memcpy(&d, buf + i + 12, 4);
                memcpy(&e, buf + i + 16, 4);
                if (c == 1 && b <= 1 && d <= 1 && e <= 1) {
                    memcpy(&pad, buf + i + 20, 4);
                    if (pad != 0) continue;
                    NSNumber *addr = @(baseAddr + i);
                    if (![_vmConfigCands containsObject:addr]) [_vmConfigCands addObject:addr];   // N09 去重
                    if (_vmConfigCands.count > 16) return YES;
                }
            }
            return NO;
        }];
    }

    if (_vmConfigCands.count == 1) {
        _vmConfig = _vmConfigCands.firstObject.unsignedLongLongValue;
        [_kernel clearReadFailure];
        uint32_t fs = [_kernel read32:_vmConfig + 16];
        if ([_kernel readFailed]) {
            p.note = @"vm_config 命中但回读失败，拒绝写入";
            _vmConfig = 0;
            [self logf:@"[-] %@", p.note];
            return;
        }
        p.addr = _vmConfig;
        p.found = YES;
        p.verified = YES;
        p.oldValue = fs;
        [self logf:@"[+] vm_config @0x%llx freezer_swap=%u（唯一候选）", _vmConfig, fs];
    } else if (_vmConfigCands.count == 0) {
        p.note = @"没找到 struct vm_config";
        [self logf:@"[-] %@", p.note];
    } else {
        NSMutableString *s = [NSMutableString string];
        for (NSNumber *n in _vmConfigCands) [s appendFormat:@"0x%llx ", n.unsignedLongLongValue];
        p.note = [NSString stringWithFormat:@"vm_config 候选不唯一，拒绝写入：%@", s];
        _vmConfig = 0;
        [self logf:@"[-] %@", p.note];
    }
}

#pragma mark 入口

- (void)dumpSegments
{
    [self logf:@"--- 内核段表 ---"];
    for (NSString *name in [_kernel segmentNames]) {
        uint64_t va = 0, size = 0;
        if ([_kernel segmentNamed:name va:&va size:&size]) {
            [self logf:@"  %-14@ 0x%llx  size=0x%llx", name, va, size];
        }
    }
}

- (void)locateAll
{
    [self dumpSegments];
    [self locateSwapTriple];
    [self locateSwapConfig];
    [self resolveAllSysctls];
    [self locateVMConfig];
}

@end
