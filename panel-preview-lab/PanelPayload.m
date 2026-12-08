#import "PanelPayload.h"
NSData *SFEncodePreview(const SFPanelModel *model, NSPropertyListFormat format, NSError **error) {
    if (!model || model->capacity>=SF_CAPACITY_COUNT ||
        (format!=NSPropertyListXMLFormat_v1_0 && format!=NSPropertyListBinaryFormat_v1_0)) {
        if(error) *error=[NSError errorWithDomain:@"example.swapfix.panelpreview" code:1 userInfo:nil];
        return nil;
    }
    NSMutableArray<NSString *> *ids=[NSMutableArray array];
    for(NSUInteger i=0;i<SF_APP_COUNT;i++)
        if(model->selected[i]) [ids addObject:[NSString stringWithUTF8String:SF_APP_IDS[i]]];
    NSDictionary *payload=@{@"swap_gb":[NSString stringWithUTF8String:SF_CAPACITY_VALUES[model->capacity]],
        @"swap_all_apps":(model->swap_all?@YES:@NO),@"protect_bids":ids};
    return [NSPropertyListSerialization dataWithPropertyList:payload format:format options:0 error:error];
}
