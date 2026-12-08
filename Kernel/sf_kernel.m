//
//  sf_kernel.m
//  SwapFix roothide port — 内核访问层实现
//

#import "sf_kernel.h"
#include <dlfcn.h>
#include <glob.h>
#include <string.h>
#include <mach-o/loader.h>

typedef int (*sf_jb_init_fn)(void);
typedef int (*sf_kreadbuf_fn)(uint64_t, void *, size_t);
typedef int (*sf_kwrite32_fn)(uint64_t, uint32_t);
typedef int (*sf_kwrite64_fn)(uint64_t, uint64_t);

static const uint64_t kKernelVABase = 0xfffffff000000000ULL;
static const uint32_t kMachMagic64 = 0xfeedfacf;
static const uint32_t kCpuArm64 = 0x0100000c;
// mach-o/loader.h: MH_FILESET = 0xc；LC_FILESET_ENTRY = 0x35 | LC_REQ_DYLD。
static const uint32_t kMachFiletypeFileset = 0xc;
static const uint32_t kLCFilesetEntry = 0x35 | 0x80000000;

@implementation SFKernel {
    void *_h;
    sf_kreadbuf_fn _kreadbuf;
    sf_kwrite32_fn _kwrite32;
    sf_kwrite64_fn _kwrite64;
    BOOL _readFailed;

    NSMutableArray<NSString *> *_segNames;
    NSMutableDictionary<NSString *, NSValue *> *_segMap;   // name -> {va,size} 打包
    NSMutableDictionary<NSString *, NSValue *> *_secMap;   // "seg.sect" -> {va,size}
}

#pragma mark - 加载

- (instancetype)init
{
    self = [super init];
    if (self) {
        _segNames = [NSMutableArray array];
        _segMap = [NSMutableDictionary dictionary];
        _secMap = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)dealloc
{
    // 原语库保留到进程退出（初始化会交接进程映射，dlclose 有风险）。
    (void)_h;
}

// 候选 jbroot：与 CFFIXED_USER_HOME 一致的根排最前（当前越狱会话），
// 其余 .jbroot-* 按修改时间新→旧（重越狱后旧根仍在，但新根更新时间更新），最后 /var/jb。
- (NSArray<NSString *> *)jbrootCandidates
{
    NSMutableArray<NSString *> *roots = [NSMutableArray array];
    NSString *home = [[[NSProcessInfo processInfo] environment] objectForKey:@"CFFIXED_USER_HOME"];
    if (home.length) {
        NSRange r = [home rangeOfString:@"/var/mobile"];
        if (r.location != NSNotFound && r.location > 0) [roots addObject:[home substringToIndex:r.location]];
    }
    NSMutableArray<NSString *> *globs = [NSMutableArray array];
    const char *pats[] = {
        // 本机实测（2026-12-08）：roothide 3.0.13-30 的 jbroot 位于 Shared/AppGroup（容器组布局）
        "/var/containers/Shared/AppGroup/.jbroot-*",
        "/var/containers/Shared/AppGroup/jbroot-*",
        "/var/containers/Bundle/Application/.jbroot-*",
        "/var/containers/Bundle/Application/jbroot-*",
    };
    for (size_t i = 0; i < sizeof(pats) / sizeof(pats[0]); i++) {
        glob_t g;
        memset(&g, 0, sizeof(g));
        if (glob(pats[i], 0, NULL, &g) == 0) {
            for (size_t j = 0; j < g.gl_pathc; j++) [globs addObject:[NSString stringWithUTF8String:g.gl_pathv[j]]];
        }
        globfree(&g);
    }
    [globs sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSDate *ma = [[[NSFileManager defaultManager] attributesOfItemAtPath:a error:nil] fileModificationDate] ?: [NSDate distantPast];
        NSDate *mb = [[[NSFileManager defaultManager] attributesOfItemAtPath:b error:nil] fileModificationDate] ?: [NSDate distantPast];
        return [mb compare:ma];
    }];
    for (NSString *g in globs) if (![roots containsObject:g]) [roots addObject:g];
    if (![roots containsObject:@"/var/jb"]) [roots addObject:@"/var/jb"];

    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *root in roots) {
        [out addObject:[root stringByAppendingPathComponent:@"basebin/libjailbreak.dylib"]];
        [out addObject:[root stringByAppendingPathComponent:@"usr/lib/libjailbreak.dylib"]];
    }
    NSMutableArray<NSString *> *uniq = [NSMutableArray array];
    for (NSString *p in out) if (![uniq containsObject:p]) [uniq addObject:p];
    return uniq;
}

- (BOOL)load
{
    NSArray<NSString *> *cands = [self jbrootCandidates];
    if (cands.count == 0) {
        _loadError = @"libjailbreak.dylib 未找到（需要 Dopamine/rootHide，且 basebin 存在）";
        return NO;
    }
    NSMutableArray<NSString *> *tried = [NSMutableArray array];

    for (NSString *path in cands) {
        [tried addObject:path];
        dlerror();
        _h = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        if (!_h) {
            const char *e = dlerror();
            _loadError = [NSString stringWithFormat:@"dlopen %@ 失败: %s", path, e ?: "unknown"];
            continue;
        }

        sf_jb_init_fn jbInit = (sf_jb_init_fn)dlsym(_h, "jbclient_initialize_primitives");
        _kreadbuf = (sf_kreadbuf_fn)dlsym(_h, "kreadbuf");
        _kwrite32 = (sf_kwrite32_fn)dlsym(_h, "kwrite32");
        _kwrite64 = (sf_kwrite64_fn)dlsym(_h, "kwrite64");

        if (!jbInit || !_kreadbuf) {
            _loadError = [NSString stringWithFormat:@"%@ 符号缺失（需要 jbclient_initialize_primitives / kreadbuf）", path];
            continue;
        }

        int rc = jbInit();
        if (rc != 0) {
            _loadError = [NSString stringWithFormat:@"%@ jbclient_initialize_primitives 返回 %d", path, rc];
            continue;
        }

        _loadPath = path;
        if (!_kwrite32 || !_kwrite64) _readOnly = YES;

        // init 已成功交接原语映射：此后不再换库重试，避免二次初始化。
        if (![self resolveKernelBase]) {
            if (!_loadError.length) _loadError = @"无法确定 kernel base（gSystemInfo 校验失败）";
            return NO;
        }
        [self locateInnerKernel];
        [self parseSegments];
        if (_segNames.count == 0) {
            _loadError = @"内核段表解析失败（找不到任何段）";
            return NO;
        }
        _ready = YES;
        return YES;
    }

    _loadError = [NSString stringWithFormat:@"所有候选库都不可用：%@", [tried componentsJoinedByString:@", "]];
    return NO;
}

// 若 base 是内核集合头（MH_FILESET = 0xc），切到内部内核头：
// 先找 LC_FILESET_ENTRY(0x35|LC_REQ_DYLD) 的 com.apple.kernel（16.5 的 KC 没有该命令），
// 再按实测固定偏移 KC+0x8000 / +0xc000 / +0x4000 回退。
- (void)locateInnerKernel
{
    [self clearReadFailure];
    if ([self read32:_base + 12] == kMachFiletypeFileset && !_readFailed) {
        uint32_t ncmds = [self read32:_base + 16];
        if (!_readFailed && ncmds > 0 && ncmds <= 0x1000) {
            uint64_t p = _base + 32;
            for (uint32_t i = 0; i < ncmds; i++) {
                uint32_t cmd = [self read32:p];
                uint32_t sz = [self read32:p + 4];
                if (_readFailed) break;
                if (sz < 8 || sz > 0x10000) break;
                if (cmd == kLCFilesetEntry && sz >= 0x38) {
                    uint64_t vmaddr = [self read64:p + 8];
                    uint32_t nameOff = [self read32:p + 24];
                    if (_readFailed) break;
                    char nm[32] = {0};
                    if ([self read:p + nameOff buf:nm len:31]) {
                        if (strcmp(nm, "com.apple.kernel") != 0) {
                            if (nameOff < sz - 8) [self read:p + 8 + nameOff buf:nm len:31];
                        }
                        [self clearReadFailure];
                        if (strcmp(nm, "com.apple.kernel") == 0 && [self read32:vmaddr] == kMachMagic64 && !_readFailed) {
                            _base = vmaddr;
                            return;
                        }
                    }
                }
                p += sz;
            }
        }
    }
    [self clearReadFailure];
    uint64_t deltas[3] = {0x8000, 0xc000, 0x4000};
    for (int i = 0; i < 3; i++) {
        uint64_t a = _base + deltas[i];
        if ([self read32:a] == kMachMagic64 && !_readFailed &&
            [self read32:a + 4] == kCpuArm64 && !_readFailed &&
            [self read32:a + 12] == MH_EXECUTE && !_readFailed) {
            _base = a;
            return;
        }
        [self clearReadFailure];
    }
}

#pragma mark - kernel base

- (BOOL)looksLikeKernelMachO:(uint64_t)addr
{
    if (![self isKernelPointer:addr]) return NO;
    [self clearReadFailure];
    if ([self read32:addr] != kMachMagic64 || _readFailed) return NO;
    if ([self read32:addr + 4] != kCpuArm64 || _readFailed) return NO;
    uint32_t ncmds = [self read32:addr + 16];
    if (_readFailed) return NO;
    if (ncmds == 0 || ncmds > 4096) return NO;
    return YES;
}

- (BOOL)resolveKernelBase
{
    // gSystemInfo 是 libjailbreak 装载到本进程的全局结构：必须 memcpy 本进程内存，
    // 不能用内核读原语去读（内核页表里没有这个用户态映射，读回来是垃圾）。
    void *si = dlsym(_h, "gSystemInfo");
    if (!si) {
        _loadError = @"gSystemInfo 符号缺失";
        return NO;
    }
    uint64_t q[5] = {0};
    memcpy(q, (const void *)(uintptr_t)si, sizeof(q));
    _slide = q[0];

    // Dopamine 3.x: {slide, staticBase, staticSptmBase, staticTxmBase, base, virtBase}
    // Dopamine 2.x: {slide, staticBase, base, virtBase, ...}
    // 不猜字段位置，直接验证「哪个地址上是内核 Mach-O 头」。
    uint64_t cands[6];
    int n = 0;
    cands[n++] = q[4];
    cands[n++] = q[2];
    cands[n++] = q[1] + q[0];
    cands[n++] = q[1];
    cands[n++] = q[3] + q[0];
    cands[n++] = q[3];
    for (int i = 0; i < n; i++) {
        if (!cands[i]) continue;
        if ([self looksLikeKernelMachO:cands[i]]) {
            _base = cands[i];
            return YES;
        }
    }

    _loadError = [NSString stringWithFormat:
        @"kernel base 校验失败 gSystemInfo=0x%llx [slide=0x%llx q1=0x%llx q2=0x%llx q3=0x%llx q4=0x%llx]",
        (uint64_t)(uintptr_t)si, q[0], q[1], q[2], q[3], q[4]];
    return NO;
}

#pragma mark - 段表

- (void)parseSegments
{
    uint32_t ncmds = [self read32:_base + 16];
    if (_readFailed || ncmds == 0 || ncmds > 0x2000) return;
    uint32_t sizeofcmds = [self read32:_base + 20];
    if (_readFailed || sizeofcmds == 0 || sizeofcmds > 0x100000) return;
    uint64_t p = _base + 32;
    uint64_t end = _base + 32 + sizeofcmds;
    uint64_t textVM = 0;
    BOOL haveText = NO;

    for (uint32_t i = 0; i < ncmds && p + 8 <= end; i++) {
        uint32_t cmd = [self read32:p];
        uint32_t sz = [self read32:p + 4];
        if (_readFailed) break;
        if (sz < 8 || sz > 0x10000 || p + sz > end) break;

        if (cmd == LC_SEGMENT_64) {
            if (sz < 72) { p += sz; continue; }
            char nm[17] = {0};
            if (![self read:p + 8 buf:nm len:16]) break;
            uint64_t vmaddr = [self read64:p + 24];
            uint64_t vmsize = [self read64:p + 32];
            uint32_t nsects = [self read32:p + 64];
            if (_readFailed) break;
            if (72 + (uint64_t)nsects * 80 > sz) break;   // 节表越界则段表不可信

            if (strcmp(nm, "__PAGEZERO") != 0 && vmsize > 0) {
                if (!haveText) { textVM = vmaddr; haveText = YES; }
                uint64_t va = _base + (vmaddr - textVM);
                NSString *name = [NSString stringWithUTF8String:nm];
                if (name.length) {
                    [_segNames addObject:name];
                    [self setMap:_segMap key:name va:va size:vmsize];

                    uint64_t sp = p + 72;
                    for (uint32_t s = 0; s < nsects; s++) {
                        char sn[17] = {0};
                        if (![self read:sp buf:sn len:16]) break;
                        uint64_t saddr = [self read64:sp + 32];
                        uint64_t ssize = [self read64:sp + 40];
                        if (_readFailed) break;
                        if (ssize > 0) {
                            uint64_t sva = _base + (saddr - textVM);
                            [self setMap:_secMap key:[NSString stringWithFormat:@"%@.%s", name, sn] va:sva size:ssize];
                        }
                        sp += 80;
                    }
                }
            }
        }
        p += sz;
    }
    [self clearReadFailure];
}

- (void)setMap:(NSMutableDictionary<NSString *, NSValue *> *)map
            key:(NSString *)key va:(uint64_t)va size:(uint64_t)size
{
    uint64_t pair[2] = { va, size };
    map[key] = [NSValue valueWithBytes:pair objCType:@encode(uint64_t[2])];
}

- (BOOL)lookup:(NSDictionary<NSString *, NSValue *> *)map
           key:(NSString *)key va:(uint64_t *)va size:(uint64_t *)size
{
    NSValue *v = map[key];
    if (!v) return NO;
    uint64_t pair[2] = {0, 0};
    [v getValue:pair];
    if (va) *va = pair[0];
    if (size) *size = pair[1];
    return YES;
}

- (NSArray<NSString *> *)segmentNames { return [_segNames copy]; }

- (BOOL)segmentNamed:(NSString *)name va:(uint64_t *)va size:(uint64_t *)size
{
    return [self lookup:_segMap key:name va:va size:size];
}

- (BOOL)sectionNamed:(NSString *)section inSegment:(NSString *)segment va:(uint64_t *)va size:(uint64_t *)size
{
    return [self lookup:_secMap key:[NSString stringWithFormat:@"%@.%@", segment, section] va:va size:size];
}

#pragma mark - 读写

// 底层经 kreadbuf（返回 0 = 成功）；失败时置 _readFailed 并返回 0。
// 调用方在依赖数值判定前必须检查 readFailed，禁止把失败当真实值。
- (uint32_t)read32:(uint64_t)addr
{
    if (!_kreadbuf) { _readFailed = YES; return 0; }
    uint32_t v = 0;
    if (_kreadbuf(addr, &v, sizeof(v)) != 0) { _readFailed = YES; return 0; }
    return v;
}

- (uint64_t)read64:(uint64_t)addr
{
    if (!_kreadbuf) { _readFailed = YES; return 0; }
    uint64_t v = 0;
    if (_kreadbuf(addr, &v, sizeof(v)) != 0) { _readFailed = YES; return 0; }
    return v;
}

- (BOOL)readFailed { return _readFailed; }
- (void)clearReadFailure { _readFailed = NO; }

- (BOOL)read:(uint64_t)addr buf:(void *)buf len:(size_t)len
{
    if (!buf || len == 0) return YES;
    if (!_kreadbuf) { _readFailed = YES; return NO; }
    if (_kreadbuf(addr, buf, len) != 0) { _readFailed = YES; return NO; }
    return YES;
}

- (BOOL)write32:(uint64_t)addr value:(uint32_t)value
{
    if (!_kwrite32) return NO;
    // 正向白名单：整个 4 字节区间必须落在数据段内（防写 __TEXT/未知地址）。
    if (![self isDataPointer:addr] || ![self isDataPointer:addr + 3]) return NO;
    return _kwrite32(addr, value) == 0;
}

- (BOOL)write64:(uint64_t)addr value:(uint64_t)value
{
    if (!_kwrite64) return NO;
    if (![self isDataPointer:addr] || ![self isDataPointer:addr + 7]) return NO;
    return _kwrite64(addr, value) == 0;
}

#pragma mark - 地址分类

- (BOOL)isKernelPointer:(uint64_t)p
{
    if (p < kKernelVABase) return NO;
    return ((p >> 48) & 0xffff) == 0xffff;
}

- (uint64_t)stripPAC:(uint64_t)p
{
    uint64_t m = p & 0x0000FFFFFFFFFFFFULL;
    if (m >> 47) return m | 0xFFFF000000000000ULL;
    return m;
}

- (BOOL)pointer:(uint64_t)p inSegments:(NSArray<NSString *> *)names
{
    uint64_t s = [self stripPAC:p];
    if (!s) return NO;
    for (NSString *n in names) {
        uint64_t va = 0, sz = 0;
        if ([self segmentNamed:n va:&va size:&sz] && sz && s >= va && s < va + sz) return YES;
    }
    return NO;
}

- (BOOL)isCodePointer:(uint64_t)p { return [self pointer:p inSegments:@[@"__TEXT", @"__TEXT_EXEC"]]; }
- (BOOL)isDataPointer:(uint64_t)p { return [self pointer:p inSegments:@[@"__DATA", @"__DATA_CONST", @"__DATA_DIRTY", @"__BOOTDATA"]]; }

- (NSString *)describeAddress:(uint64_t)addr
{
    if (!addr) return @"-";
    for (NSString *key in _secMap) {
        uint64_t va = 0, sz = 0;
        if (![self lookup:_secMap key:key va:&va size:&sz]) continue;
        if (sz && addr >= va && addr < va + sz) return key;
    }
    NSString *best = nil;
    uint64_t bestSize = 0;
    for (NSString *name in _segNames) {
        uint64_t va = 0, sz = 0;
        if (![self segmentNamed:name va:&va size:&sz] || !sz) continue;
        if (addr >= va && addr < va + sz && sz > bestSize) { best = name; bestSize = sz; }
    }
    return best ?: @"?";
}

@end
