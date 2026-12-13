include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SwapFix
SwapFix_FILES = SwapFixController.m SwapFixAppPicker.m
SwapFix_CFLAGS = -fobjc-arc -I..
SwapFix_LIBRARIES = roothide
SwapFix_FRAMEWORKS = UIKit Foundation
SwapFix_PRIVATE_FRAMEWORKS = Preferences
SwapFix_INSTALL_PATH = /Library/PreferenceBundles
SwapFix_CODESIGN_FLAGS = -S

include $(THEOS_MAKE_PATH)/bundle.mk
