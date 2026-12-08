#import <Foundation/Foundation.h>
#include "PanelModel.h"
// Serialize synthetic preview settings only; no files, policy or preferences.
NSData *SFEncodePreview(const SFPanelModel *model, NSPropertyListFormat format, NSError **error);
