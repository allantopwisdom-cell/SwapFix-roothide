#import <UIKit/UIKit.h>
#include <notify.h>
#import "../Common.h"
static inline NSDictionary *SFSettings(void) {
    return SFConfig(SFRead(SFConfigPath,501)) ?: @{@"enabled":@NO,@"protect_bids":@[]};
}
static inline void SFAlert(UIViewController *vc, NSString *message) {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"SwapFix RH" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}
static inline BOOL SFSave(UIViewController *vc, NSArray *bids, BOOL enabled) {
    NSDictionary *d=SFConfig(@{@"protect_bids":bids,@"enabled":@(enabled && bids.count>0)});
    if (!SFTarget() || !d || !SFWrite(SFConfigPath,d,0600)) {
        SFAlert(vc,@"保存失败。请核对机型、系统版本及偏好目录权限。");
        return NO;
    }
    notify_post("com.swapfix.rh071.changed");
    return YES;
}
@interface SwapFixAppPicker : UITableViewController <UISearchBarDelegate>
@end
