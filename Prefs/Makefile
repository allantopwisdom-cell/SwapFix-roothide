include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SwapFixRC3
SwapFixRC3_FILES = SwapFixPrefs.m
SwapFixRC3_CFLAGS = -fobjc-arc
SwapFixRC3_FRAMEWORKS = UIKit Foundation
SwapFixRC3_LIBRARIES = roothide
SwapFixRC3_LDFLAGS = -Wl,-undefined,dynamic_lookup
SwapFixRC3_INSTALL_PATH = /Library/PreferenceBundles
SwapFixRC3_CODESIGN_FLAGS = -S

include $(THEOS_MAKE_PATH)/bundle.mk
