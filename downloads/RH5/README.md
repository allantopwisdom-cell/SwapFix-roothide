# SwapFix RH5 独立扩展测试版

版本 2.2.0+rh5 · iphoneos-arm64e · 2026-12-17

[SwapFix-RH5.deb](https://github.com/allantopwisdom-cell/SwapFix-roothide/raw/refs/heads/downloads-rh5/downloads/RH5/SwapFix-RH5.deb) · [SwapFix-RH5.zip](https://github.com/allantopwisdom-cell/SwapFix-roothide/raw/refs/heads/downloads-rh5/downloads/RH5/SwapFix-RH5.zip) · [SHA256SUMS](./SHA256SUMS)

两个下载包含同一个安装包。ZIP 解压后取出 DEB 即可。仅完成离线测试，未做真机安装、稳定性和耗电验证。

## 适用范围

面向 iPhone 14 Pro Max（iPhone15,3）与 iOS 16.5（20F66），目标环境为 RootHide Dopamine 3.0.13-30。依赖 Python 3.8 以上版本（含 3.8）及 PreferenceLoader。可与 RH4 共存，包内不含 RH4。与原版 SwapFix 和 rh071 冲突。

后台任务约每 5 分钟检查一次，管理五项可选的冻结和进程老化参数。系统可能拒绝调整。整 App 换出仅查询标志，未包含禁止 Swap 回收功能。

## 查看与停用

在 NewTerm 运行 `swapfix-rh5` 查看最近检查时间和各项状态。设置中的总开关默认关闭。修改可能影响续航、磁盘写入和后台应用，避免与其他同类插件叠加。停用时先关总开关，等待下一轮并核对原值恢复情况。卸载无法保证还原，可能需要完整重启设备。
