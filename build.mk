# SwapFix roothide port — 只支持 RootHide；拒绝 rootless/rootful 误用。
# 说明：theos roothide 方案产出「裸路径」载荷（./usr/local/bin、./Library/...）且
# 包名为 iphoneos-arm64e（无 -roothide 后缀）；安装时由 rootHide 的 dpkg/launchd
# 路径重定向落到 jbroot。不要在此加 THEOS_PACKAGE_INSTALL_PREFIX=/var/jb
# （那是 rootless 布局，会产出双重路径）。
DEBUG ?= 0
FINALPACKAGE ?= 1
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= roothide
ifneq ($(THEOS_PACKAGE_SCHEME),roothide)
$(error SwapFix roothide port only supports roothide scheme)
endif
TARGET = iphone:clang:16.5:15.0
