# 评审记录 2：打包 / 生命周期 / CI（v1.1.1 发布前）

- 评审范围：control、layout/（LaunchDaemon/PreferenceLoader/DEBIAN）、postinst/prerm、
  Prefs/（Makefile、SwapFixPrefs.m、Resources）、Makefile/build.mk/build.sh/
  build-ondevice.sh、scripts/（makedeb.sh、verify_deb.py、genicon.js）、
  .github/workflows/build.yml、README 与 docs 一致性。
- 外部事实核实：roothide/theos@958fea4f 与 theos/sdks@0222fd54（含 iPhoneOS16.5.sdk）存在；
  两个 Conflicts ID 真实且互惠；rootHide 包规范为 iphoneos-arm64e（无 -roothide 后缀）；
  Depends 只需 preferenceloader（libroothide/libjailbreak 属 Dopamine 基座）；
  macos-15 / macos-15-intel 均为有效 runner 标签；theos 变量名
  `_THEOS_PLATFORM_DPKG_DEB` / `_THEOS_PLATFORM_DPKG_DEB_COMPRESSION` 与钉版一致。

## P0（已修复）

| ID | 问题 | 修复 |
|---|---|---|
| P01 | 维护脚本在仓库根（0644），theos 只打包 layout/DEBIAN/ → deb 无维护脚本且校验必挂 | 移入 `layout/DEBIAN/postinst`、`layout/DEBIAN/prerm`，0755 |
| P02 | scripts/makedeb.sh 无执行位 → 打包 EACCES | chmod 0755（build.sh/build-ondevice.sh 一并） |
| P03 | data.tar.xz 与 verify_deb.py 的 gzip 断言不匹配 → 校验必挂 | verify_deb.py 改用 `dpkg-deb --ctrl-tarfile/--fsys-tarfile`（压缩格式无关）+ arm64/arm64e 双切片断言 |

## P1（处置）

| ID | 问题 | 处置 |
|---|---|---|
| P04 | roothide 方案不设 THEOS_PACKAGE_INSTALL_PREFIX（载荷为裸路径） | **保持裸路径**：这是 theos roothide 方案的规范产物（AbyssSwapFix 同方案同钉版已实证）；加 /var/jb 前缀会产出 rootless 布局。已在 build.mk/README 注释说明，verify_deb.py 预期路径与之一致 |
| P05 | 保护循环不受 enable_apply 门控 | 与内核评审 N05 同源，已修复（`ApplyEnabled()` 门控） |
| P06 | postinst/prerm 全部 launchctl 错误 `|| true` 吞掉 | bootout 保留容错（服务可能不存在）；bootstrap 失败告警并退出非 0；prerm 用 `print` 判定服务是否仍在再决定告警 |
| P07 | 安装文档仍是 python 路线；python 遗留 | docs/安装与验证.md 已重写为 native 路线；python-deb/、daemon/*.py 已从仓库移除 |
| P08 | 设置面板无探测状态展示 | SwapFixController 增加 `statusFooter:`（读 swapfix.status.json 摘要），Root.plist 增「运行状态」PSGroupCell，viewWillAppear 刷新 |
| P09 | 面板/daemon 偏好路径一致性依赖 rootHide 重定向语义 | 面板写 `/var/mobile/Library/Preferences/...`，daemon 写 `<jbroot>/var/mobile/Library/Preferences/...`，在 rootHide 下二者重合；已在状态读取处注释说明，安装后以真机状态文件为准复核 |

## P2（处置）

| 项 | 处置 |
|---|---|
| README 产物名带 -roothide 后缀 | 已改为 `com.gavin.swapfix_1.1.1_iphoneos-arm64e.deb`（README + 安装文档） |
| 无 LICENSE | 已加 MIT（原作者 gavin 与参考仓库致谢齐备） |
| prerm 不清理生成物、重装沿用 enable_apply | 按设计保留状态/开关（重装即恢复行为；卸载后重启内核还原）——已写入文档 |
| 图标为重新生成的占位图 | 恢复原作者包内 icon（4737B，hash 5e4eb694…，README 致谢注明来源） |
| patch_vm_config 无 UI 入口 | Root.plist 增 PSSwitchCell（默认 false） |
| CI runner 风险（macos-15-intel 免费额度不确定性、Xcode 3.4GB 下载） | runs-on 改 macos-15（arm64 标准标签），删除 setup-xcode（用镜像预装），timeout 60min |
| 主面板 `_specifiers` 未声明会编译失败 | SwapFixPrefs.m 的 PSListController 声明补 `@protected NSArray *_specifiers` |

## CI 首跑确定性失败清单

P01/P02/P03 均已消除；P04 按决策保持；预计首次推送即可构建成功。
