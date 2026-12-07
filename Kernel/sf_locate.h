//
//  sf_locate.h
//  SwapFix roothide port — 内核参数动态定位
//
//  原则（来自移植指南）：
//   1. 不信任任何设备的硬编码偏移；每次启动在运行内核里重新定位；
//   2. 有 sysctl 名的参数走 OID：名字字符串 -> 引用指针 -> oid.arg1 -> 实际变量，
//      用 sysctl 当前值反证，唯一命中才通过；
//   3. swap 三元组 [hiwater, reclaim_threshold, reclaim_minimum] 按
//      17m/10 / 13m/10 关系扫描（覆盖 iOS 16 的 [256,870,665] 与 iOS 17 变体）；
//   4. config 对 (vm_num_swap_files_config, vm_num_swap_files) 用磁盘 swapfile
//      数量做第二重校验，取离三元组最近的候选；
//   5. 候选不唯一一律拒绝写入（verified=NO）。
//

#import <Foundation/Foundation.h>
#import "sf_kernel.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(uint8_t, SFWidth) { SFWidth32 = 4, SFWidth64 = 8 };

@interface SFParam : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy, nullable) NSString *sysctlName;
@property (nonatomic) SFWidth width;
@property (nonatomic) BOOL found;
@property (nonatomic) BOOL verified;
@property (nonatomic) BOOL sysctlExists;
@property (nonatomic) uint64_t addr;
@property (nonatomic) uint64_t oldValue;      // sysctl 当前值（定位时读取）
@property (nonatomic, copy, nullable) NSString *note;
@end

@interface SFLocator : NSObject

@property (nonatomic, readonly, strong) SFKernel *kernel;
@property (nonatomic, readonly, strong) NSMutableDictionary<NSString *, SFParam *> *params;
@property (nonatomic, readonly, strong) NSMutableArray<NSString *> *log;
@property (nonatomic, readonly) uint64_t swapTriple;    // hiwater 地址
@property (nonatomic, readonly) uint64_t vmConfigAddr;  // 16.5 与 17.x 均存在 struct vm_config；写入默认关闭（实验开关）

- (instancetype)initWithKernel:(SFKernel *)kernel;
- (void)locateAll;

- (nullable SFParam *)paramForKey:(NSString *)key;
/// 本内核是否为 iOS 17+（Darwin >= 23）；当前仅用于诊断展示，不参与写入决策。
- (BOOL)ios17OrNewer;

@end

NS_ASSUME_NONNULL_END
