//
//  sf_apply.h
//  SwapFix roothide port — 内核参数应用
//

#import <Foundation/Foundation.h>
#import "sf_kernel.h"
#import "sf_locate.h"

NS_ASSUME_NONNULL_BEGIN

@interface SFApplyResult : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *applied;
@property (nonatomic, strong) NSMutableArray<NSString *> *skipped;
@property (nonatomic, strong) NSMutableArray<NSString *> *errors;
@property (nonatomic) BOOL swapActive;
@end

@interface SFApply : NSObject

/// targets 键：swap_gb(NSNumber)、swap_all_apps(NSNumber)、patch_vm_config(NSNumber)、probe_only(NSNumber)
+ (SFApplyResult *)applyKernel:(SFKernel *)kernel
                       locator:(SFLocator *)locator
                       targets:(NSDictionary *)targets;

@end

NS_ASSUME_NONNULL_END
