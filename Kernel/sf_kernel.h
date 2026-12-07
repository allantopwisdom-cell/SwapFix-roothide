//
//  sf_kernel.h
//  SwapFix roothide port — 内核访问层
//
//  职责：
//   1. 从 jbroot(basebin) 加载 libjailbreak.dylib 并初始化内核原语；
//   2. 解析 gSystemInfo（兼容 Dopamine 2.x 与 3.x 两种布局），
//      用「地址上存在内核 Mach-O 头」这一事实校验 kernel base；
//   3. 解析内核段/节表；读写前强制范围与只读段检查（绝不写代码段）。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFKernel : NSObject

@property (nonatomic, readonly) BOOL ready;         // 加载+base+段表全部就绪
@property (nonatomic, readonly) BOOL readOnly;      // 缺少 kwrite 原语，只能读
@property (nonatomic, readonly) uint64_t base;      // 内核 Mach-O 头地址（未滑动的运行地址）
@property (nonatomic, readonly) uint64_t slide;     // KASLR slide
@property (nonatomic, readonly, nullable) NSString *loadPath;
@property (nonatomic, readonly, nullable) NSString *loadError;

/// 找库 -> dlopen -> 初始化原语 -> 解析 base -> 解析段表；失败时 loadError 说明原因。
- (BOOL)load;

- (NSArray<NSString *> *)segmentNames;
- (BOOL)segmentNamed:(NSString *)name va:(uint64_t *)va size:(uint64_t *)size;
- (BOOL)sectionNamed:(NSString *)section inSegment:(NSString *)segment va:(uint64_t *)va size:(uint64_t *)size;

- (uint32_t)read32:(uint64_t)addr;
- (uint64_t)read64:(uint64_t)addr;
/// 经 kreadbuf（返回 0=成功）读任意长度；失败返回 NO 并置 readFailed。
- (BOOL)read:(uint64_t)addr buf:(void *)buf len:(size_t)len;
/// 最近一次 read32/read64/read: 是否失败。调用方必须在依赖数值的判定前检查，
/// 绝不允许把「读失败返回的 0」当成真实内核值。
- (BOOL)readFailed;
/// 清除失败标记（下一次读取前调用）。
- (void)clearReadFailure;

/// 写入前拒绝代码段地址，且要求地址区间整体落在数据段内（正向白名单）；返回 NO 表示未写入。
- (BOOL)write32:(uint64_t)addr value:(uint32_t)value;
- (BOOL)write64:(uint64_t)addr value:(uint64_t)value;

- (BOOL)isKernelPointer:(uint64_t)p;
/// 剥掉 PAC：保留低 48 位并按 bit47 符号扩展回内核高地址（不是简单 48 位掩码）。
- (uint64_t)stripPAC:(uint64_t)p;
- (BOOL)isCodePointer:(uint64_t)p;   // __TEXT / __TEXT_EXEC
- (BOOL)isDataPointer:(uint64_t)p;   // __DATA / __DATA_CONST / __DATA_DIRTY / __BOOTDATA
/// 返回该地址所属的 "段.节" 名称（诊断用）。
- (NSString *)describeAddress:(uint64_t)addr;

@end

NS_ASSUME_NONNULL_END
