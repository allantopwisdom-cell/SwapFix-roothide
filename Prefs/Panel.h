#import <UIKit/UIKit.h>
#include <notify.h>
#import "../Legacy.h"
static inline NSDictionary *SFSettings(void) {
    return SFConfig(SFRead(SFConfigPath,501)) ?: @{@"enabled":@NO,@"protect_bids":@[]};
}
static inline void SFAlert(UIViewController *vc, NSString *message) {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"SwapFix RH10" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}
static inline BOOL SFSave(UIViewController *vc, NSArray *bids, BOOL enabled) {
    if (!SFTarget()) {
        SFAlert(vc,@"机型或系统版本不匹配。仅支持 iPhone15,3 · 20F66。");
        return NO;
    }
    NSDictionary *desired=SFPanelConfig(bids,enabled);
    if (desired && [desired isEqual:SFConfig(SFRead(SFConfigPath,501))]) return YES;
    NSString *reason=nil;
    if (!SFUpdateList(SFConfigPath,SFUndoPath,501,bids,enabled,&reason)) {
        SFAlert(vc,[@"保存失败。 " stringByAppendingString:reason ?: @"未知原因"]);
        return NO;
    }
    notify_post("com.swapfix.rh071.changed");
    return YES;
}
@interface SwapFixAppPicker : UITableViewController <UISearchBarDelegate>
@property(nonatomic,copy) NSDictionary *legacyPreview;
@end
