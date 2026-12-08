/* macOS host test adapter. Synthetic input only; no iOS device APIs. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <TargetConditionals.h>
#if !TARGET_OS_OSX || TARGET_OS_MACCATALYST
#error Host laboratory adapter must not be built for iOS
#endif
#include <math.h>
#include <string.h>
#include "service_model.h"
#include "rc1_parser.inc"

static ModelEvent classify_plist(const char *line, size_t length) {
    if (!strcmp(line, "stop\n")) return MODEL_STOP;
    if (!strcmp(line, "missing\n")) return MODEL_MISSING;
    if (length < 7 || memcmp(line, "plist ", 6) != 0) return MODEL_BAD_EVENT;
    @autoreleasepool {
        NSString *encoded=[[NSString alloc] initWithBytes:line+6 length:length-7 encoding:NSASCIIStringEncoding];
        if (!encoded) return MODEL_BAD_EVENT;
        NSData *data=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
        if (!data) return MODEL_BAD_EVENT;
        NSDictionary *p=Parse(data);
        return [p[@"valid"] boolValue] && [p[@"capacityPresent"] boolValue] ? MODEL_VALID : MODEL_INVALID;
    }
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc!=2 || strcmp(argv[1],"--simulate-plist")!=0) return 2;
        return service_model_run(4*((Limit+2)/3)+7, classify_plist);
    }
}
