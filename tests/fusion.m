#define SF_HOST_TEST 1
#import "../Inspect.h"
#include <assert.h>

static NSDictionary *sample(int total,int used) {
    return @{@"totalBytes":@((uint64_t)total*1048576),@"usedBytes":@((uint64_t)used*1048576)};
}
static NSMutableDictionary *ready(NSArray *list) {
    return [@{@"phase":@"ready",@"build":@"RH10",@"ts":@(time(NULL)),@"result":@"ready",
        @"observations":list} mutableCopy];
}
int main(void) {
    @autoreleasepool {
        NSArray *rows=nil;
        rows=SFAppendObservation(rows,sample(128,15),@0,0,3,0);
        rows=SFAppendObservation(rows,sample(384,312),@0,60,3,1);
        rows=SFAppendObservation(rows,sample(512,406),@0,121,3,1);
        rows=SFAppendObservation(rows,sample(256,150),@0,242,3,0);
        NSDictionary *t=SFTrends(ready(rows));
        assert([t[@"rises"] intValue]==2 && [t[@"falls"] intValue]==1);
        assert([t[@"minAllocatedBytes"] intValue]==128*1048576 && [t[@"maxAllocatedBytes"] intValue]==512*1048576);
        assert([t[@"peakUsedBytes"] intValue]==406*1048576 && [t[@"readable"] intValue]==4);
        assert([SFTrendText(t) containsString:@"增加 2 次"]);
        assert([SFObservationText(t[@"samples"][2]) containsString:@"已确认 1 / 3"]);
        rows=SFAppendObservation(rows,nil,nil,260,3,0);
        rows=SFAppendObservation(rows,sample(0,0),@1,280,3,0);
        t=SFTrends(ready(rows));
        assert([t[@"falls"] intValue]==1 && [t[@"readable"] intValue]==5 && [t[@"minAllocatedBytes"] intValue]==0);
        assert(t[@"samples"][4][@"totalBytes"]==NSNull.null && t[@"samples"][4][@"swapAllApps"]==NSNull.null);
        assert([SFObservationText(t[@"samples"][4]) containsString:@"未知"]);
        assert([NSJSONSerialization isValidJSONObject:t]);
        for (int i=0;i<30;i++) rows=SFAppendObservation(rows,sample(4096,3980),@0,300+i,1,1);
        assert(rows.count==12 && [rows.firstObject[@"at"] intValue]==318);
        assert([SFTrends(ready(rows))[@"peakUsedBytes"] unsignedLongLongValue]==3980ULL*1048576);
        NSData *bytes=[NSPropertyListSerialization dataWithPropertyList:ready(rows) format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
        assert(bytes.length>0 && bytes.length<4096);
        NSDictionary *roundTrip=[NSPropertyListSerialization propertyListWithData:bytes options:0 format:NULL error:NULL];
        assert([SFTrends(roundTrip) isEqual:SFTrends(ready(rows))]);
        NSMutableDictionary *bad=ready(rows);
        bad[@"build"]=@"RH8"; assert(!SFTrends(bad));
        bad=ready(rows); bad[@"ts"]=@(time(NULL)-181); assert(!SFTrends(bad));
        bad=ready(rows); bad[@"phase"]=@"stopped"; assert(!SFTrends(bad));
        assert(!SFTrends(ready([rows arrayByAddingObject:rows.lastObject])));
        assert(!SFTrends(ready(@[rows.lastObject,rows.firstObject])));
        assert(!SFTrends(ready(SFAppendObservation(nil,sample(64,65),@0,0,3,0))));
        assert(!SFTrends(ready(SFAppendObservation(nil,sample(64,5),@2,0,3,0))));
        assert(!SFTrends(ready(SFAppendObservation(nil,sample(64,5),@0,0,1,2))));
        rows=SFAppendObservation(rows,nil,nil,0,0,0);
        assert(rows.count==1 && [SFTrendText(SFTrends(ready(rows))) containsString:@"未能读取"]);
        NSMutableDictionary *extra=[rows.firstObject mutableCopy];
        extra[@"bid"]=@"org.secret.user";
        NSDictionary *r=SFReport(YES,sample(512,10),nil,@{},nil,YES,ready(@[extra]));
        assert([r[@"schema"] intValue]==2 && [r[@"swapHistory"] isKindOfClass:NSDictionary.class]);
        assert(![r.description containsString:@"org.secret.user"] && [NSJSONSerialization isValidJSONObject:r]);
        for (NSString *k in @[@"changeCapacity",@"disableReclaim",@"forceAppSwap"])
            assert([r[@"capabilities"][k] isEqual:@NO]);
        puts("RH10 fusion: window, missing samples, 64-bit totals, restart, privacy and capability checks passed");
    }
}
