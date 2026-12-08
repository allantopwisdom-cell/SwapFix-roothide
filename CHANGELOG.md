# SwapFix roothide 移植版 — 变更记录

## v1.1.3（2026-12-08）— 真机 --enable 崩溃热修复

- **N20 修复（P0，真机实测发现）**：偏好文件存在但尚无 `protect_bids` 且备份文件不存在时，
  `LoadPrefs` 把 nil 交给 NSJSONSerialization 抛 `data parameter is nil`，导致
  `swapfixd --enable` 崩溃（2026-12-08 11:28 本机复现），KeepAlive 下会崩溃循环；
- 修复：备份恢复分支先判空（`backupData.length > 0` 才解析）；
- 用户设备上已存在的 enable_apply 开关在升级后会被 daemon 自动应用一次（写前校验不变）。

## v1.1.2（2026-12-08）

- 基于本机实测（2026-12-08，NewTerm）：确认 iPhone15,3 / 20F66 / libjailbreak 516,944B；
- **jbroot 适配**：本机真实 jbroot 位于 `/var/containers/Shared/AppGroup/.jbroot-*`
  （roothide 3.0.13-30 容器组布局），jbroot 候选探测增加 AppGroup 优先匹配
  （sf_kernel.m jbrootCandidates / swapfixd.m SetupPaths），`/var/jb` 别名仍兜底；
- 新增 docs/PARAM-CONTRACT-20F66.md（16 参数契约核对表）与 docs/REVERSE/ 逆向基线报告
  （1.1.0-py1 全量逆向 + Mach-O UUID 指纹登记）。

## v1.1.1（2026-12-08）

适配目标：**iPhone 14 Pro Max（iPhone15,3）/ iOS 16.5（20F66）/ Dopamine rootHide 3.0.13-30**。

- 修复/加固（详见 docs/REVIEWS/ 与源码注释）：
  - 首次发布前源码级评审完成：内核/守护进程评审（N01–N19）与打包/生命周期/CI
    评审（P 系列）发现的问题全部修复后才打标签；
  - 读原语改为带状态的 `kreadbuf`（读失败不再伪装为 0，任何失败拒绝候选）；
  - 写入改为正向白名单（整个区间必须在数据段内）；
  - config 兜底扫描/值扫描候选必须唯一；写前重新读当前值；sysctl 复核读不到记「未确认」；
  - budget 改为 best-effort（不回读断言）；前置步骤出错时不再开 swap_all_apps；
  - 保护写内核受 enable_apply 门控；提升过的 pid 记录与恢复、写后核验；
  - MH_FILESET/LC_FILESET_ENTRY 常量修正；应用后三元组可重新定位；块重叠去重；
  - 多 .jbroot-* 按当前会话/修改时间排序逐个尝试；段表解析边界校验；
  - vm_config 手动覆盖需通过数据段/对齐/模式校验；扫描兼容 freezer_swap 已为 1 的机型；
  - 失败路径退出码非 0；移除未使用的 task_for_pid 系列 entitlements；
  - `verify_deb.py` 改为 dpkg-deb 提取（兼容 xz data 成员）并校验双切片；
  - CI 额外产出 gzip 载荷镜像 + SHA256SUMS 供离线核验；
  - 移除 python 路线遗留产物，仓库只保留可编译的 native（theos）实现；
  - 补充 LICENSE、CHANGELOG、docs/DEVICE-VERIFICATION-20F66.md、docs/REVIEWS/；
  - README 增加验证状态、安装验收清单与参考仓库致谢。
- 验证状态：
  - 定位算法与 16 项目标参数：与 2026-12-06 真机实测记录一致
    （docs/DEVICE-VERIFICATION-20F66.md）；
  - GitHub Actions（macOS + roothide/theos + iPhoneOS16.5.sdk）编译 arm64+arm64e
    并验包后产出 deb。
- 安全模型不变：默认只探测；`swapfixd --enable` 或设置面板开关显式启用后才写内核；
  写前 sysctl/磁盘交叉校验（唯一命中）、写后回读 + sysctl 复核。

## v1.1.0（基线）

- 从原作者 gavin 的 SwapFix（iPhone14,6 / 20B101 硬编码偏移包）重写：
  不硬编码任何偏移，运行时动态定位全部内核变量；
- swap 四元组（chunk/hiwater/reclaim/min）、config 三元组（-0x90 族）、
  EXPERIMENT_FACTOR spec 指针枚举、demotions 值扫描回退、vm_config 探测；
- 双切片 arm64+arm64e，roothide 包方案，GitHub Actions 编译。
