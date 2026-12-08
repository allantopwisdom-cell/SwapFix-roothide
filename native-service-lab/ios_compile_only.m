/* iOS SDK compile-only unit: no executable entry point and no system access. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <TargetConditionals.h>
#include <math.h>
#if !TARGET_OS_IOS || TARGET_OS_SIMULATOR || TARGET_OS_MACCATALYST
#error This unit checks the iOS device SDK only
#endif
#include "rc1_parser.inc"
NSDictionary *SFCompileOnlyNormalize(NSData *syntheticData) {
    return Parse(syntheticData);
}
