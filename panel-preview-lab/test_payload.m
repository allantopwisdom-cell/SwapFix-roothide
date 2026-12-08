/* Tests use only synthetic in-memory plist data. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <TargetConditionals.h>
#include <math.h>
#include <stdio.h>
#if !TARGET_OS_OSX || TARGET_OS_MACCATALYST
#error Host-only test
#endif
#import "PanelPayload.h"
#include "rc1_parser.inc"
int main(void) {
    @autoreleasepool {
        unsigned cases=0;
        for (size_t cap=0;cap<SF_CAPACITY_COUNT;cap++)
            for (unsigned sw=0;sw<2;sw++)
                for (unsigned mask=0;mask<(1u<<SF_APP_COUNT);mask++)
                    for (unsigned binary=0;binary<2;binary++) {
                        SFPanelModel m=sf_defaults();
                        if(!sf_set_capacity(&m,cap)) return 1;
                        m.swap_all=sw!=0;
                        NSMutableArray *expected=[NSMutableArray array];
                        for(size_t i=0;i<SF_APP_COUNT;i++) {
                            BOOL on=(mask & (1u<<i))!=0;
                            if(!sf_set_app(&m,i,on)) return 1;
                            if(on) [expected addObject:[NSString stringWithUTF8String:SF_APP_IDS[i]]];
                        }
                        NSError *error=nil;
                        NSData *data=SFEncodePreview(&m,binary?NSPropertyListBinaryFormat_v1_0:NSPropertyListXMLFormat_v1_0,&error);
                        NSDictionary *p=Parse(data);
                        id raw=data?[NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL]:nil;
                        if(error || ![p[@"valid"] boolValue] || ![p[@"capacityPresent"] boolValue] ||
                           ![p[@"capacityStoredType"] isEqual:@"string"] ||
                           [p[@"capacityGiB"] doubleValue]!=[@[@0.625,@1,@2,@3,@4][cap] doubleValue] ||
                           !IsBool(raw[@"swap_all_apps"]) || [p[@"swapAllAppsRequested"] boolValue]!=(sw!=0) ||
                           [p[@"protectedAppCount"] unsignedIntegerValue]!=expected.count ||
                           [p[@"duplicateAppCount"] unsignedIntegerValue]!=0 ||
                           ![raw[@"protect_bids"] isEqual:expected] ||
                           [p[@"legacyEnableRequested"] boolValue] || [p[@"policyApplied"] boolValue]) {
                            fprintf(stderr,"FAIL cap=%zu switch=%u mask=%u binary=%u\n",cap,sw,mask,binary); return 1;
                        }
                        cases++;
                    }
        SFPanelModel bad=sf_defaults(); bad.capacity=SF_CAPACITY_COUNT;
        if(SFEncodePreview(&bad,NSPropertyListXMLFormat_v1_0,NULL) ||
           SFEncodePreview(NULL,NSPropertyListXMLFormat_v1_0,NULL)) return 1;
        SFPanelModel good=sf_defaults();
        if(SFEncodePreview(&good,NSPropertyListOpenStepFormat,NULL)) return 1;
        printf("PASS %u shared serializer to frozen parser combinations and 3 invalid inputs\n",cases);
        return cases==320?0:1;
    }
}
