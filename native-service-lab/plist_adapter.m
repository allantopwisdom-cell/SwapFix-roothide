/* macOS host test adapter. Synthetic input only; no iOS device APIs. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <TargetConditionals.h>
#if !TARGET_OS_OSX || TARGET_OS_MACCATALYST
#error Host laboratory adapter must not be built for iOS
#endif
#include <math.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include "service_model.h"
#include "rc1_parser.inc"

// Compare semantic values only; app identities are never written into status.
static NSDictionary *LastSnapshot;
static NSString *StatePath;
static NSUInteger StateWrites, FailAt;
static int PersistStatus(const char *bytes, size_t length) {
    @autoreleasepool {
        if (FailAt && StateWrites+1==FailAt) return 0;
        NSData *data=[NSData dataWithBytes:bytes length:length];
        NSError *error=nil;
        if (![data writeToFile:StatePath options:NSDataWritingAtomic error:&error]) return 0;
        NSData *verified=[NSData dataWithContentsOfFile:StatePath options:0 error:&error];
        if (![verified isEqualToData:data]) return 0;
        StateWrites++;
        return 1;
    }
}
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
        if (![p[@"valid"] boolValue] || ![p[@"capacityPresent"] boolValue]) return MODEL_INVALID;
        // The frozen parser validates all types; parse raw data again only to retain the
        // set of identities for equality comparisons (counts alone miss replacements).
        NSDictionary *raw=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
        if (![raw isKindOfClass:NSDictionary.class]) return MODEL_INVALID;
        NSDictionary *snapshot=@{@"capacity":p[@"capacityGiB"],
            @"swapAll":p[@"swapAllAppsRequested"],@"legacyEnable":p[@"legacyEnableRequested"],
            @"patchRequested":raw[@"patch_vm_config"] ?: @NO,
            @"protectedApps":[NSSet setWithArray:raw[@"protect_bids"] ?: @[]]};
        BOOL changed=LastSnapshot && ![LastSnapshot isEqualToDictionary:snapshot];
        LastSnapshot=snapshot;
        return changed ? MODEL_CHANGED : MODEL_VALID;
    }
}
// Persistence is tested only in a directory created by this process, never
// at a caller-provided destination. Cleanup is attempted on all normal returns.
static int RunPersistent(BOOL injectFailure) {
    NSString *pattern=[NSTemporaryDirectory() stringByAppendingPathComponent:@"swapfix-state-lab-XXXXXX"];
    char *buffer=strdup(pattern.fileSystemRepresentation);
    if (!buffer) return 1;
    char *created=mkdtemp(buffer);
    NSString *dir=created?[NSString stringWithUTF8String:created]:nil;
    if (!dir) { if (created) rmdir(created); free(buffer); return 1; }
    free(buffer);
    StatePath=[dir stringByAppendingPathComponent:@"state.json"];
    StateWrites=0; FailAt=injectFailure?3:0;
    int rc=1;
    BOOL cleaned=NO, lastMatches=NO;
    @try {
        rc=service_model_run(4*((Limit+2)/3)+7,classify_plist,PersistStatus);
        NSData *data=[NSData dataWithContentsOfFile:StatePath];
        if (data) {
            id object=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            if ([object isKindOfClass:NSDictionary.class]) {
                NSDictionary *last=object;
                NSNumber *sequence=last[@"sequence"];
                lastMatches=[sequence isKindOfClass:NSNumber.class] && StateWrites>0 &&
                    sequence.unsignedIntegerValue==StateWrites-1 &&
                    ![last[@"policyApplied"] boolValue] &&
                    ([last[@"state"] isEqual:@"stopped"] || (rc==1 && [last[@"state"] isEqual:@"ready"]));
            }
        }
    } @finally {
        cleaned=[NSFileManager.defaultManager removeItemAtPath:dir error:NULL];
        StatePath=nil;
    }
    NSDictionary *report=@{@"event":@"state_lab_summary",@"stateWrites":@(StateWrites),
        @"lastStateVerified":@(lastMatches),@"temporaryDirectoryRemoved":@(cleaned),
        @"injectedFailure":@(injectFailure),@"modelExit":@(rc),@"synthetic":@YES,
        @"policyApplied":@NO,@"automaticService":@NO};
    NSData *out=[NSJSONSerialization dataWithJSONObject:report options:0 error:NULL];
    if (!out || fwrite(out.bytes,1,out.length,stdout)!=out.length || fputc('\n',stdout)==EOF || fflush(stdout)!=0) return 1;
    return cleaned && lastMatches ? rc : 1;
}
/* Inspect a prior synthetic checkpoint in a separate host process.
   No paths accepted and no active policy restored. */
static BOOL Counter(id v) {
    if (![v isKindOfClass:NSNumber.class] || IsBool(v)) return NO;
    double n=[v doubleValue];
    return isfinite(n) && n>=0 && n<=103 && floor(n)==n;
}
static int InspectCheckpoint(void) {
    unsigned char buffer[2049];
    size_t n=fread(buffer,1,sizeof buffer,stdin);
    if (ferror(stdin) || n==0 || n>=sizeof buffer) return 2;
    NSData *data=[NSData dataWithBytes:buffer length:n];
    id value=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![value isKindOfClass:NSDictionary.class]) return 2;
    NSDictionary *p=value;
    NSSet *keys=[NSSet setWithArray:@[@"state",@"sequence",@"consecutiveFailures",@"reason",
      @"configurationRevision",@"configurationChanges",@"synthetic",@"policyApplied",@"automaticService"]];
    if (![[NSSet setWithArray:p.allKeys] isEqual:keys] ||
        !IsBool(p[@"synthetic"]) || ![p[@"synthetic"] boolValue] ||
        !IsBool(p[@"policyApplied"]) || [p[@"policyApplied"] boolValue] ||
        !IsBool(p[@"automaticService"]) || [p[@"automaticService"] boolValue] ||
        ![p[@"state"] isEqual:@"stopped"] ||
        ![@[@"requested",@"eof",@"signal",@"unresolved_failure",@"no_valid_sample",@"sample_limit",@"fixture_deadline",@"invalid_event",@"input_error",@"clock_error"] containsObject:p[@"reason"]]) return 2;
    for (NSString *key in @[@"sequence",@"consecutiveFailures",@"configurationRevision",@"configurationChanges"])
        if (!Counter(p[key])) return 2;
    NSUInteger rev=[p[@"configurationRevision"] unsignedIntegerValue];
    NSUInteger changes=[p[@"configurationChanges"] unsignedIntegerValue];
    if ((rev ? rev-1 : 0)!=changes || rev>100 || [p[@"sequence"] unsignedIntegerValue]<rev+1) return 2;
    NSDictionary *r=@{@"priorCheckpointVerified":@YES,@"priorRevision":@(rev),@"priorChanges":@(changes),
        @"priorState":@"stopped",@"activeStateRestored":@NO,@"policyApplied":@NO,@"synthetic":@YES};
    NSData *out=[NSJSONSerialization dataWithJSONObject:r options:0 error:NULL];
    if (!out || fwrite(out.bytes,1,out.length,stdout)!=out.length || fputc('\n',stdout)==EOF || fflush(stdout)!=0) return 1;
    return 0;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc!=2) return 2;
        if (!strcmp(argv[1],"--inspect-checkpoint")) return InspectCheckpoint();
        if (!strcmp(argv[1],"--simulate-plist-state")) return RunPersistent(NO);
        if (!strcmp(argv[1],"--simulate-plist-state-failure")) return RunPersistent(YES);
        if (strcmp(argv[1],"--simulate-plist")!=0) return 2;
        return service_model_run(4*((Limit+2)/3)+7,classify_plist,NULL);
    }
}
