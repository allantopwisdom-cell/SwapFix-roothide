#!/bin/sh
# 真机就地编译（可选路径）：需要设备上已装 on-device 工具链
# （Sileo/Procursus 安装：clang, ldid, make, odcctools, dpkg-dev）。
# 用法（NewTerm，root）：
#   cd <src 目录> && sh build-ondevice.sh
set -eu
ARCH=arm64e
SDK_SYSROOT=$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)
if [ -z "$SDK_SYSROOT" ]; then
  # 无 SDK 时用设备自身 sysroot（配合 odcctools 的 iOS SDK 前缀包）
  SDK_SYSROOT="/usr"
fi

CFLAGS="-arch $ARCH -fobjc-arc -isysroot $SDK_SYSROOT -miphoneos-version-min=15.0 -I./Kernel"
mkdir -p build-ondevice

echo "== 编译 swapfixd =="
clang $CFLAGS -fobjc-arc -framework Foundation -framework CoreFoundation \
  -o build-ondevice/swapfixd \
  Daemon/swapfixd.m Kernel/sf_kernel.m Kernel/sf_locate.m Kernel/sf_apply.m \
  -Wl,-undefined,dynamic_lookup

echo "== 签名 =="
ldid -Sentitlements.plist build-ondevice/swapfixd

echo "== 编译设置面板 =="
clang $CFLAGS -fobjc-arc -framework UIKit -framework Foundation \
  -bundle -o build-ondevice/SwapFix Prefs/SwapFixPrefs.m \
  -Wl,-undefined,dynamic_lookup
ldid -S build-ondevice/SwapFix

echo "== 安装（先跑 --probe，再 --enable）=="
mkdir -p /var/jb/usr/local/bin /var/jb/Library/PreferenceBundles/SwapFix.bundle \
         /var/jb/Library/PreferenceLoader/Preferences /var/jb/Library/LaunchDaemons
cp build-ondevice/swapfixd /var/jb/usr/local/bin/swapfixd
chmod 0755 /var/jb/usr/local/bin/swapfixd
cp build-ondevice/SwapFix Prefs/Resources/Info.plist /var/jb/Library/PreferenceBundles/SwapFix.bundle/
cp layout/Library/PreferenceLoader/Preferences/SwapFix.plist /var/jb/Library/PreferenceLoader/Preferences/
cp layout/Library/LaunchDaemons/com.gavin.swapfixd.plist /var/jb/Library/LaunchDaemons/
launchctl bootout system/com.gavin.swapfixd 2>/dev/null || true
launchctl bootstrap system /var/jb/Library/LaunchDaemons/com.gavin.swapfixd.plist 2>/dev/null || true

echo "完成。下一步："
echo "  /var/jb/usr/local/bin/swapfixd --probe"
echo "  /var/jb/usr/local/bin/swapfixd --enable"
