include build.mk
include $(THEOS)/makefiles/common.mk

# —— 守护进程 swapfixd ——
TOOL_NAME = swapfixd
swapfixd_FILES = Daemon/swapfixd.m
swapfixd_CFLAGS = -fobjc-arc -I.
swapfixd_FRAMEWORKS = Foundation CoreFoundation
swapfixd_LIBRARIES = roothide
swapfixd_INSTALL_PATH = /usr/local/bin
swapfixd_CODESIGN_FLAGS = -Sentitlements.plist
include $(THEOS_MAKE_PATH)/tool.mk

# —— 设置面板 SwapFix.bundle ——
SUBPROJECTS += Prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
