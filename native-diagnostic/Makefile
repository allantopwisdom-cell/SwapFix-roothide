TARGET = iphone:clang:16.5:16.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = roothide
include $(THEOS)/makefiles/common.mk
TOOL_NAME = swapfix-native-probe
swapfix-native-probe_FILES = main.m
swapfix-native-probe_CFLAGS = -fobjc-arc -Wall -Wextra
swapfix-native-probe_FRAMEWORKS = Foundation CoreFoundation
swapfix-native-probe_CODESIGN_FLAGS = -S
swapfix-native-probe_INSTALL_PATH = /usr/local/bin
include $(THEOS_MAKE_PATH)/tool.mk
