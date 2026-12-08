# 逆向基线报告：com.gavin.swapfix_1.1.0-py1（python daemon 移植版）

> 逆向对象：工作区 `DSH-Go/com.gavin.swapfix_1.1.0-py1_iphoneos-arm64e.deb`
> （40,834B，sha256 9cf45bc1…，2026-12-06 由用户导入）
> 工具：swapfix-tools/deb-reverse.cjs（ar/tar.gz/Mach-O/字符串全解析，无外部依赖）

## 结论速览

- 该包是 **python-daemon 移植版**（control Name 为「SwapFix（roothide 移植版 · python daemon）」，
  Version 1.1.0~py1，Depends 含 python3），**不是作者的 20B101 硬编码偏移原始包**。
- 作者原始包（指南所指 iPhone14,6 / 20B101 / 偏移 0x33d7180 族）**本工作区从未持有**；
  用户新上传的附件 swapfix.deb（37,616B，sha256 3c621248…）很可能是它，待导入后差分确认。

## 包结构（ar → control.tar.gz + data.tar.gz，gzip 压缩）

### control（3 成员）

- `./control`（600）：Package com.gavin.swapfix；Name「SwapFix（roothide 移植版 · python daemon）」；
  Version 1.1.0~py1；Architecture iphoneos-arm64e；Depends firmware (>= 15.0), preferenceloader, python3；
  Conflicts com.abyss.swapfix, com.weishi.swapfix；Author gavin (original SwapFix)。
- `./postinst`（755）：找 python3.9/python3 → 复制为 swapfix-py3.9 → ldid -S swapfix.ent.plist 签名
  （IOSurface 授权）→ launchctl bootout/bootstrap/kickstart com.gavin.swapfixd；失败全部 || true。
- `./prerm`（755）：bootout 守护进程，提示重启还原。

### data（23 成员，/var/jb 前缀布局 = rootless 风格）

| 文件 | 大小 | 备注 |
|---|---|---|
| Library/LaunchDaemons/com.gavin.swapfixd.plist | 642 | ProgramArguments = /usr/local/bin/swapfix-py3.9 + /usr/local/bin/swapfixd.py；root/wheel；RunAtLoad+KeepAlive；ThrottleInterval 30 |
| Library/PreferenceBundles/SwapFix.bundle/SwapFix | 97,920 | **thin arm64e** MH_BUNDLE（作者预编译，被移植版复用） |
| …/SwapFix.bundle/Info.plist | 728 | NSPrincipalClass=SwapFixController；0.1.0 |
| …/SwapFix.bundle/Root.plist | 1,577 | 面板项（见下） |
| …/SwapFix.bundle/icon@2x.png | 4,737 | 作者图标（sha256 5e4eb694…，v1.1.1 已沿用） |
| Library/PreferenceLoader/Preferences/SwapFix.plist | 423 | entry=SwapFix.bundle |
| usr/local/bin/swapfixd.py | 47,973 | python 守护进程（动态定位实现） |
| usr/local/etc/swapfix.ent.plist | 722 | python 副本签名授权（IOSurfaceRootUserClient 等） |
| usr/share/swapfix/README.txt | 316 | 简短说明 |

## Mach-O 分析：SwapFix.bundle/SwapFix（97,920B）

- thin arm64e（cputype 0x100000C / subtype 0x80000002）、MH_BUNDLE(filetype 8)、20 load commands。
- 类：SwapFix（主面板）、SwapFixAppPicker、SwapFixCapacityPicker、**SwapFixAgePicker**。
- 关键符号/字符串：
  - 偏好键：swap_all_apps、swap_gb、**swap_ripe_age**（AgePicker 对应 vm_ripe_target_age_in_secs；
    移植指南 §三明确「建议不动」，python 移植版未继承该面板项）
  - `/var/mobile/swapfix.respring`（面板触发注销）
  - `/var/mobile/Library/Preferences/com.gavin.swapfix.apps.plist`（保护 App 名单旧路径）
  - `_sysctlbyname`（面板直接读 vm.swapusage 显示）
  - 方法：swapAllValue:/setSwapAllValue:、respringValue:/doRespring、updateSwapHeader、refreshTimer 等
- **无任何硬编码内核偏移字符串**（未发现 0x33d7180 族），与「原包重写」的移植策略一致。

## python daemon（swapfixd.py）要点

- 动态定位（OID/spec/值扫描）+ sysctl 交叉校验；默认只探测，--enable 才写；
  写后回读；候选不唯一拒绝；三元组 17m/10 / 13m/10 通用匹配。
- 路径：/var/mobile/Library/Preferences/{com.gavin.swapfix.plist, swapfix.status.json, …offsets.plist}、
  /var/mobile/swapfix.protect.backup.json。
- 已知缺陷由 2026-12-07 审计（K01–K03 等）与 v1.1.1 native 重写解决，见 docs/REVIEWS/。

## 与 v1.1.1 的关系

v1.1.1 native 版是同一移植目标的 theos 重写：算法/目标值一致，安全模型收紧
（kreadbuf 状态、写前正向白名单、保护门控、错误可见等）。差异记录见
docs/PORT_NOTES.md 与 docs/REVIEWS/review-1-kernel-daemon.md。

## 待办：附件差分

- [ ] 导入 swapfix.deb（37,616B，3c621248…）后运行同一工具，对比：
  版本/架构/Depends、设备门控字符串（iPhone14,6 / 20B101）、硬编码偏移（0x33d7180 族）、
  daemon 形态（python swapfix_lib.py 还是 native swapfixd.m 预编译）。

## 附：Mach-O UUID 指纹登记（用于附件同一性判断）

| 二进制 | 切片 | LC_UUID |
|---|---|---|
| 原包预编译面板 SwapFix（经 1.1.0-py1 复用） | thin arm64e | 48D8DD00-21BD-3CF1-9936-66947727C80B |
| v1.1.1 swapfixd | arm64 | 0D943DEC-E640-3D6B-B9AA-35D90957FE7F |
| v1.1.1 swapfixd | arm64e | AF6F8779-0D4B-39AB-AE49-F0B768231CB9 |
| v1.1.1 面板 SwapFix | arm64 | E6198C0F-64C7-3121-A76C-14734E8F9D10 |
| v1.1.1 面板 SwapFix | arm64e | 702595EB-1CFC-32A3-BEF9-748AA1E79C32 |

附件内二进制的 UUID 若命中上表，即可判定其来源；不命中则属于新构建，
按「版本/门控/偏移」三项继续分类。

另：1.1.0-py1 的 python daemon 无硬性设备门控（仅报告 hw.machine/osversion），
与「运行时动态定位、跨设备通用」的移植策略一致。
