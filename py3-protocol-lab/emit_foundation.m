/* Ordinary macOS host fixture generator; no iOS integration. */
#import <Foundation/Foundation.h>
#include <TargetConditionals.h>
#include <stdio.h>
#import "PanelPayload.h"
#if !TARGET_OS_OSX || TARGET_OS_MACCATALYST
#error Host-only fixture generator
#endif
int main(void) {
    @autoreleasepool {
        for(size_t cap=0;cap<SF_CAPACITY_COUNT;cap++)
            for(unsigned sw=0;sw<2;sw++)
                for(unsigned mask=0;mask<(1u<<SF_APP_COUNT);mask++)
                    for(unsigned binary=0;binary<2;binary++) {
                        SFPanelModel m=sf_defaults();
                        if(!sf_set_capacity(&m,cap)) return 1;
                        m.swap_all=sw!=0;
                        for(size_t i=0;i<SF_APP_COUNT;i++)
                            if(!sf_set_app(&m,i,(mask&(1u<<i))!=0)) return 1;
                        NSData *data=SFEncodePreview(&m,binary?NSPropertyListBinaryFormat_v1_0:NSPropertyListXMLFormat_v1_0,NULL);
                        if(!data) return 1;
                        NSString *b64=[data base64EncodedStringWithOptions:0];
                        printf("%zu\t%u\t%u\t%u\t%s\n",cap,sw,mask,binary,b64.UTF8String);
                    }
    }
    return ferror(stdout)?1:0;
}
