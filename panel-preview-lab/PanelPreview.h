#import <UIKit/UIKit.h>
UIViewController *SFMakePanelPreview(void);
/* Simulator-only test driver. Exercises controller callbacks, not physical taps. */
#if TARGET_OS_SIMULATOR
NSDictionary *SFRunPanelPreviewTests(UINavigationController *nav);
#endif
