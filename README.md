# SwapFix（roothide 移植版）

> **1.1.4 RC1 候选分支**：仅 iPhone15,3 / 20F66，使用新的启用配置键；动态预算、未独立确认的 demotions、实验 vm_config 均不写入。下文其余实机记录为 1.1.3 历史记录，不是本候选的验证结论。候选仍需 CI 和实机验证。

把原作者 gavin 的 SwapFix（com.gavin.swapfix，iPhone14,6 / iOS 16.1.1 20B101 专属偏移）
移植到 **iPhone 14 Pro Max（iPhone15,3）/ iOS 16.5（20F66）/ Dopamine rootHide 3.0.13-30**，
并兼容 iOS 15–17 的 rootHide 环境。

![build](https://github.com/allantopwisdom-cell/SwapFix-roothide/actions/workflows/build.yml/badge.svg)

## 与「只改偏移」式移植的本质区别

原作者 20B101 的偏移对 20F66 无效（移植指南第一条铁律）。本移植**不硬编码任何偏移**：

1. 每次启动在**运行内核里动态定位**全部参数（OID 字符串 → 引用指针 → arg1/spec → 变量），
   用 `sysctl` 当前值反证，**唯一命中才通过**；
2. swap 三元组按 `17m/10 / 13m/10` 关系值扫描（16.5 与 17.x 同公式），
   config 对用磁盘 `/var/vm/swapfile*` 数量做第二重校验；
3. 候选不唯一、回读不符、sysctl 复核不符 → **拒绝写入并报告**，绝不盲写；
4. 安装后默认**只探测不写**，先跑 `--probe` 看报告，确认后再 `--enable`。

## 目标参数（移植指南 §三，16 项全覆盖）

swap 文件数 = GB×8（128MB/个，0.5–4GB 可选）｜回收阈值/下限 = UINT64_MAX｜
swap_all_apps = 1｜ratio = 0｜band = 40｜min_processes = 0｜pages_min = 64｜
pages_max = INT_MAX｜processes_max = 32｜demotions = 4｜budget = 0x7fffffff（内核按 interval 重算）｜
idle 延时 ×2 = 0（sysctl 直写）｜vm_config 实验开关默认不写｜
vm_page_free_target / ripe_age **不写**。保护 App → jetsam 95；其他 20/30/40；压力下 freezer 75。

真机实测与验收记录见 [docs/DEVICE-VERIFICATION-20F66.md](docs/DEVICE-VERIFICATION-20F66.md)。

## 安全模型

- 先读后写；写前必须 OID/磁盘/sysctl 交叉校验（唯一命中）；
- 一次一个参数，写后立刻回读，有 sysctl 名的再读 sysctl 复核；
- 不确定的地址只读不写（`verified=NO` → 跳过并写入状态 JSON）；
- 写 `__TEXT`/`__TEXT_EXEC` 一律拒绝（防 panic）；
- 安装后默认只探测（`enable_apply=NO`），`--probe` 报告确认后 `--enable`；
- 不写内核会重算的计数器预期（budget 只抬高当次，不依赖其保持）。

## 构建

推送/打 tag 到本仓库，[GitHub Actions](.github/workflows/build.yml) 自动编译
（macOS + [roothide/theos](https://github.com/roothide/theos) + [theos/sdks](https://github.com/theos/sdks) 的 iPhoneOS16.5.sdk，
双切片 arm64+arm64e，`dpkg-deb --root-owner-group` 打包）并上传构件。
Actions 页面下载 `packages-roothide` 即可拿到 deb。

本地构建（macOS）：

```sh
git clone --recurse-submodules https://github.com/roothide/theos.git
export THEOS="$(pwd)/theos"
mkdir -p "$THEOS/sdks" && cp -R <path>/iPhoneOS16.5.sdk "$THEOS/sdks/"
sh build.sh roothide
# 产物：packages/roothide/com.gavin.swapfix_1.1.3_iphoneos-arm64e.deb
# （roothide 方案：裸路径载荷，无 -roothide 后缀；安装时由 rootHide 路径重定向落到 jbroot）
```

真机就地编译（可选）：见 [build-ondevice.sh](build-ondevice.sh)。

## 安装与验证

```sh
dpkg -i com.gavin.swapfix_*.deb
/var/jb/usr/local/bin/swapfixd --probe     # 只读探测，核对报告
/var/jb/usr/local/bin/swapfixd --enable    # 确认后启用写入
sysctl vm.swapusage
ls -l /rootfs/private/var/vm/swapfile*     # 2GB = 16 个 128MB 文件
cat /var/mobile/Library/Preferences/swapfix.status.json
```

完整清单见 [docs/安装与验证.md](docs/安装与验证.md)。任何 `[!!]` 或「候选不唯一」都**不要启用**。

## 目录

```
Kernel/           内核访问层 / 动态定位器 / 目标值应用
Daemon/           守护进程（探测/应用/常驻/App 保护）
Prefs/            设置面板（启用开关/容量 0.5–4GB/保护 App）
layout/           LaunchDaemon + PreferenceLoader 入口
scripts/          makedeb.sh / verify_deb.py / genicon.js
docs/             安装与验证、移植笔记、真机实测记录
.github/workflows/build.yml   CI 编译打包
```

## 参考与致谢

- 移植指南与原作者包结构：gavin / SwapFix（com.gavin.swapfix，未公开源码）
- 运行时定位方法参考：[weishifashao-cloud/swapfix-ios17](https://github.com/weishifashao-cloud/swapfix-ios17)
- 双校验方法论参考：[loksum619/SwapFix-iPhoneX-arm64](https://github.com/loksum619/SwapFix-iPhoneX-arm64)
- 只读探测与 basebin 校验范式参考：[Aby7557/AbyssSwapFix](https://github.com/Aby7557/AbyssSwapFix)（同为 Dopamine RootHide 3.0.13-30）
- 内核行为依据：apple-oss-distributions/xnu，tag xnu-8796.121.2（iOS 16.5）
- 越狱：[roothide/Dopamine-roothide](https://github.com/roothide/Dopamine-roothide)

本仓库代码为独立实现；以上仓库仅作方法/结构事实参考。

## License

[MIT](LICENSE)。内核写入属于高风险操作，请遵守 README 中的验证流程；作者对误用不承担责任。
