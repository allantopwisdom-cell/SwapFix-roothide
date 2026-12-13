#define SF_HOST_TEST 1
#import "../Inspect.h"
#include <assert.h>

int main(void) {
    @autoreleasepool {
        NSString *secret=@"org.private.sample";
        NSDictionary *config=SFPanelConfig(@[secret],YES);
        NSDictionary *s=@{@"build":@"RH10",@"ts":@(time(NULL)),@"phase":@"ready",@"active":@YES,
            @"selected":@1,@"confirmed":@1,@"pending":@0,@"attempted":@0,@"restoreAttempts":@0,
            @"error":@0,@"restored":@0,@"released":@0,@"uncertain":@0,@"revision":@"",
            @"result":secret,@"events":@[secret]};
        NSDictionary *swap=@{@"usedBytes":@0,@"totalBytes":@0,@"freeBytes":@0,@"encrypted":NSNull.null};
        assert([SFSwapDescription(swap) containsString:@"0 MiB"]);
        assert(!SFReceiptProblem(s,config));
        assert(SFGuideFields().count==9 && [NSSet setWithArray:SFGuideFields()].count==9);
        NSMutableDictionary *metrics=[NSMutableDictionary dictionary];
        for (NSString *key in SFGuideFields()) metrics[key]=NSNull.null;
        metrics[@"freeze_pages_min"]=@0;
        NSDictionary *r=SFReport(YES,swap,nil,metrics,config,NO,s);
        assert([r[@"basicChecksPassed"] boolValue] && r[@"swapAllApps"]==NSNull.null);
        assert([r[@"optionalReadCount"] intValue]==1);
        NSData *bytes=[NSJSONSerialization dataWithJSONObject:r options:0 error:NULL];
        assert(bytes && ![[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] containsString:secret]);
        assert(![SFReport(NO,swap,nil,metrics,config,NO,s)[@"basicChecksPassed"] boolValue]);
        assert(![SFReport(YES,nil,nil,metrics,config,NO,s)[@"basicChecksPassed"] boolValue]);
        for (NSDictionary *delta in @[@{@"ts":@(time(NULL)+500)},@{@"ts":@(time(NULL)-181)},@{@"build":@"RH7"},
                @{@"pending":@1},@{@"pending":@NO},@{@"active":@1},@{@"active":@NO},@{@"confirmed":@2},
                @{@"error":@1},@{@"error":@0.0},@{@"uncertain":@1},@{@"attempted":@(-1)},@{@"released":@"0"},
                @{@"selected":@2},@{@"phase":@"stopped"},@{@"phase":@"blocked"},@{@"phase":@"unavailable"},
                @{@"restored":@1},@{@"revision":@"changed"}]) {
            NSMutableDictionary *changed=[s mutableCopy];
            [changed addEntriesFromDictionary:delta];
            assert(SFReceiptProblem(changed,config));
            assert(![SFReport(YES,swap,@0,metrics,config,NO,changed)[@"basicChecksPassed"] boolValue]);
        }
        NSMutableDictionary *off=[s mutableCopy];
        off[@"active"]=@NO; off[@"selected"]=@0; off[@"confirmed"]=@0;
        assert([SFReport(YES,swap,@0,metrics,nil,YES,off)[@"basicChecksPassed"] boolValue]);
        assert(![SFReport(YES,swap,@0,metrics,nil,NO,off)[@"basicChecksPassed"] boolValue]);
        assert(!SFConfig((@{@"enabled":@YES,@"protect_bids":@[]})));
        NSString *file=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSString *undo=[file stringByAppendingString:@".undo"];
        NSDictionary *broken=@{@"broken":@YES};
        assert(SFWrite(file,broken,0600));
        NSString *why=nil;
        assert(!SFUpdateList(file,undo,geteuid(),@[secret],NO,&why) && why.length);
        assert([SFRead(file,geteuid()) isEqual:broken]);
        unlink(file.fileSystemRepresentation);
        assert(!symlink(undo.fileSystemRepresentation,file.fileSystemRepresentation));
        assert(!SFUpdateList(file,undo,geteuid(),@[secret],NO,&why));
        unlink(file.fileSystemRepresentation);
        puts("RH10 checklist, report privacy, stale and inconsistent receipts, damaged file preservation passed");
    }
}
