# SwapFix → iPhone15,3 / 20F66 移植笔记

> 说明：本笔记为移植期间的分析与真机实测记录（§6 为 2026-12-06 记录，当时探针为
> Python 实现）。**本仓库 v1.1.1 起只发布 native（Objective-C/theos）实现**，
> 定位算法、目标值与安全模型与笔记完全一致；native 版安装后同样先
> `swapfixd --probe` 复核、确认后 `--enable`。
> 安装/验证步骤见 [安装与验证.md](安装与验证.md)，验收记录见
> [DEVICE-VERIFICATION-20F66.md](DEVICE-VERIFICATION-20F66.md)。

## 1. 为什么必须重写而不是改偏移

移植指南与源码级核对（xnu-8796.121.2，iOS 16.5 对应 tag）得出以下结论：

| 原包假设（20B101） | 20F66 实际 | 处理 |
|---|---|---|
| 偏移表硬编码（config 0x33d7180 等） | 对 20F66 无效，且无公开 kernelcache 可离线算偏移（A16 密钥未公开） | 改为**运行时动态定位** |
| gSystemInfo 按 Dopamine 2.x `{slide,staticBase,base,virtBase}` 读 base@+0x10 | 用户环境为 Dopamine 3.0.13-30：`{slide,staticBase,staticSptmBase,staticTxmBase,base@+0x20,virtBase}` | 不猜字段：memcpy 本进程内存，逐候选用「地址上是内核 Mach-O 头（0xfeedfacf + cputype arm64）」验证 |
| swap 三元组 [hi,870,665] 且 b=34a/10 | 16.5 与 17.x 同公式：`hi=MIN/chunk`、`reclaim=17·MAX/chunk/10`、`min=13·…/10`，且 chunk 字段在三元组**前面** 8 字节（四元组相邻） | 通用匹配 `m=k·hi, k∈[2,8]`（16/17 全覆盖），写入偏移相对 hiwater：reclaim@+8、min@+16 |
| freezer 参数是普通 SYSCTL_INT（arg1 直指变量） | 16.5 与 17.x 一样是 `EXPERIMENT_FACTOR_*`：oid.arg1 指向 spec 结构，变量是 spec 里的指针字段 | 候选枚举：arg1 直指 + arg1 起 0x40 内所有指向数据段的指针，用 sysctl 当前值反证，**唯一命中才通过** |
| max_freeze_demotions_daily 有 sysctl | **16.5 没有该 sysctl**（17.x 才有） | 值扫描回退：值∈{2,4}、非已定位参数自身、唯一命中且贴近 pages_max/budget/pages_min/proc_max 紧簇 |
| 无 vm_config 概念 | 16.5 已有 `struct vm_config`（5 布尔，freezer_swap_is_active@+16）；iPhone 的 device tree 开机即置真 | 运行时读值，**为 0 才写 1**；默认不写（实验开关） |
| gSystemInfo 用 kread 读 | 该符号在本进程地址空间，kread 读回垃圾 → 全程无效 | memcpy 直接读（参考移植版 1.0.4 修复） |

## 2. 内核行为事实（16.5）

- `memorystatus_swap_all_apps`：TUNABLE_DT_WRITEABLE("kern.swap_all_apps") + SYSCTL_UINT RD；
  运行时改写内核变量即可（RD sysctl 不可写）。
- `memorystatus_freeze_configure_for_swap()` 只在开机调用一次，且要求 FREEZER_SWAP_IS_ACTIVE；
  运行时开 swap_all_apps **不会**自动把 proc_max→32 / demotions→4 / pages_max→大值，
  所以这些值必须手动补写（与 20B101 原包行为一致）。
- `c_seg_bufsize` 启动时二选一：swap 开=64KB / 关=256KB，启动后不变 → 匹配器兼容两种 chunk。
- idle 延时两个 sysctl 是 RW handler 型：直接 `sysctl -w 0`，无需内核写。
- `vm.freeze_enabled`（SYSCTL RW）在 FREEZER_SWAP_IS_ACTIVE=FALSE 时写入会 EINVAL；本包不写它，仅探测展示。
- 目标值表（与原包一致，20F66 同样适用）：swap_all=1；config=GB×8（2GB=16 文件）；
  reclaim 阈值/下限=UINT64_MAX；ratio=0；cand_band=40；min_procs=0；pages_min=64；
  pages_max=INT_MAX；procs_max=32；demotions=4；budget=0x7fffffff（内核按 interval 重算）；
  idle×2=0；保护 App → jetsam 95。

## 3. 安全模型（对应移植指南 §附录 6 条）

1. 先读后写；写前必须 OID/磁盘/sysctl 交叉校验（唯一命中）；
2. 一次一个参数，写后立刻回读，有 sysctl 名的再读 sysctl 复核；
3. 不确定的地址只读不写（verified=NO → 跳过并写入状态 JSON）；
4. 安装后默认只探测（enable_apply=NO），`--probe` 报告确认后 `--enable`；
5. 写代码段一律拒绝（防 panic）；
6. 不写内核会重算的计数器预期（budget 只抬高当次，不依赖其保持）。

## 4. 与参考实现的关系

- 动态定位/双布局/写前校验的方法论来自对 weishifashao-cloud/swapfix-ios17、
  loksum619/SwapFix-iPhoneX-arm64、Aby7557/AbyssSwapFix 三份公开实现的研读
  （均为第三方重写，作者 gavin 的原包无公开源码）；本仓库代码为独立实现。
- 内核事实全部对照 apple-oss-distributions/xnu xnu-8796.121.2 源码（refs/xnu16.5/）。
- 20F66 无公开解密 kernelcache（A16 密钥未公开），静态偏移表目前不可得；
  动态定位是当前唯一可安全跨设备/版本工作的路线，与移植指南「换机型必须重新定位」一致。

## 5. 已知边界

- `vm_config` 五布尔模式扫描在极端情况下可能多候选 → 拒绝写入（宁可不生效不 panic）；
- `freeze_budget_pages_remaining` 会被内核按 interval 重算，回读值与写入值不同属正常
  （本包对该参数不做回读断言，只报告）；
- 缩容必须重启；重越狱后 jbroot 变化由 CFFIXED_USER_HOME/glob 自动重新发现，
  保护列表由 swapfix.protect.backup.json 恢复；
- 未在真机验证前，仅凭 --probe 报告不能宣称扩容成功（验证清单见 docs/安装与验证.md）。

---

## 6. iPhone15,3 / 20F66 真机实测记录（2026-12-06，Dopamine roothide 3.0.13-30）

以下全部来自设备端只读探测 + 写入后的逐项回读/sysctl 复核：

### 6.1 内核结构事实（与 16.1.1/17.x 的差异修正）

| 事实 | 值 | 备注 |
|---|---|---|
| KC 头 → inner 内核头 | **KC+0x8000**，filetype=MH_EXECUTE | 16.5 的 KC **没有 LC_FILESET_ENTRY**（17.x 有） |
| sysctl 名字字符串 | inner `__TEXT.__cstring`（KC 视图下叫 `__PRELINK_TEXT`） | KC 级 `__TEXT_EXEC` 38MB 里没有 |
| swap 结构 | 四元组 `[chunk=262144, hi=256, reclaim=870, min=665]`，位于 `__DATA.__common` | chunk 在 hi 前 8 字节（16.1.1 无 chunk，17.x 同此布局） |
| config/files/pinned | **triple-0x90**（16.1.1 也是 -0x90；17.x 是 -0x98） | 实测 [5, 活跃数, 0] |
| `vm_num_swap_files` | **开机归零的活跃计数**，≤ 磁盘 swapfile 数 | 磁盘 4-5 个时内核值 1-2，属正常 |
| handler 指针 | 部分 OID 的 handler 带 PAC（签名含 bit43+48+），剥不干净 | is_code 检查不可靠 → 放宽为非零 + fmt + 值唯一性 |
| gSystemInfo | `ctypes.in_dll` 返回的是结构体第一个字段（slide）而非符号地址 | 必须 dlsym 取符号地址再读结构 |
| 真实 /var/vm | `/rootfs/private/var/vm`（roothide 把 `/var` 重定向到 jbroot） | 磁盘计数需检查多路径取最大 |
| 20F66 默认值 | ratio=2、band=20、min_procs=4、pages_min=512、pages_max=196608、proc_max=20、demotions=2、config=5、swap_all_apps=0(可变)、budget≈25万 | 与 XNU 8796 源码一致，全部交叉验证通过 |

### 6.2 实测应用结果（--enable，全部写后回读+sysctl 复核通过，无 panic）

```
swap 上限 5→16 文件(2048MB)  回收阈值/下限 → UINT64_MAX  swap_all_apps 0→1
ratio 2→0  band 20→40  min_processes 4→0  pages_min 512→64
pages_max 196608→INT_MAX  processes_max 20→32  demotions 2→4
budget → 0x7fffffff  idle×2 10→0
```

### 6.3 部署要点（python daemon 路线）

- python3.9 必须用带 `IOSurfaceRootUserClient` iokit 授权的副本运行
  （`ldid -Sswapfix.ent.plist` 签名副本），否则 libjailbreak 原语初始化段错误；
- deb 的 postinst 会自动做该签名（需要设备有 ldid，Procursus 自带）；
- 每次重越狱后 slide/jbroot 全变——daemon 每次启动全动态重定位（本设计的核心价值）。
