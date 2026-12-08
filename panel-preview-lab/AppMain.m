/* Simulator-only application harness. Not a tweak or a device executable. */
#import <UIKit/UIKit.h>
#import "PanelPreview.h"
#if !TARGET_OS_SIMULATOR
#error Simulator-only test harness
#endif
@interface SFAppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation SFAppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)app; (void)options;
    self.window=[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UINavigationController *nav=(UINavigationController *)SFMakePanelPreview();
    self.window.rootViewController=nav;
    [self.window makeKeyAndVisible];
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--self-test"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
            NSDictionary *checks=nil;
            @try { checks=SFRunPanelPreviewTests(nav); }
            @catch(NSException *exception) { checks=@{@"exception":@NO,@"exceptionName":exception.name}; }
            BOOL pass=checks.count==12;
            for(id result in checks.allValues) if (![result isKindOfClass:NSNumber.class] || ![result boolValue]) pass=NO;
            NSDictionary *report=@{@"passed":@(pass),@"checks":checks,@"synthetic":@YES,@"policyApplied":@NO,@"settingsIntegration":@NO,@"physicalTapTest":@NO};
            NSData *json=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:NULL];
            NSString *documents=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
            [json writeToFile:[documents stringByAppendingPathComponent:@"panel-lab-result.json"] atomically:YES];
        });
    }
    return YES;
}
@end
int main(int argc,char **argv) {
    @autoreleasepool { return UIApplicationMain(argc,argv,nil,NSStringFromClass(SFAppDelegate.class)); }
}
