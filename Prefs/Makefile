include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SwapFix
SwapFix_FILES = SwapFixPrefs.m
SwapFix_CFLAGS = -fobjc-arc
SwapFix_FRAMEWORKS = UIKit Foundation
SwapFix_LIBRARIES = roothide
SwapFix_LDFLAGS = -Wl,-undefined,dynamic_lookup
SwapFix_INSTALL_PATH = /Library/PreferenceBundles
SwapFix_CODESIGN_FLAGS = -S

include $(THEOS_MAKE_PATH)/bundle.mk
