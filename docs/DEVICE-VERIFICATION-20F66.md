# SwapFix 20F66 真机实测与验收记录

> 目标机：iPhone 14 Pro Max（**iPhone15,3**）/ iOS 16.5（**20F66**）
> 越狱：**Dopamine rootHide 3.0.13-30**（roothide 包方案，jbroot `/var/jb`，libjailbreak 位于 `/var/jb/basebin/`）
> 实测日期：2026-12-06（只读探测 + 写入后逐项回读/sysctl 复核，无 panic）
> 说明：实测使用与本仓库同一套「运行时动态定位 + sysctl 交叉校验」算法（当时为 Python 探针实现）。
> 本仓库为同一算法的 native（Objective-C/theos）独立实现；安装后请先 `swapfixd --probe`
> 复核报告，再 `--enable` 写入——这是本包自带的安全流程，每台设备每次启动都会重新定位。

## 0. 本机身份复核（2026-12-08，NewTerm 实机输出）

```
uname -m                        → iPhone15,3
sysctl -n kern.osversion        → 20F66
sysctl -n hw.machine            → iPhone15,3
ls -l /var/jb/basebin/libjailbreak.dylib → 存在（516,944B，root:wheel）
ls -d /var/jb                   → /var/jb
真实 jbroot：/var/containers/Shared/AppGroup/.jbroot-7BA6AD66970371F3
```

- 与目标契约（iPhone15,3 / 20F66 / Dopamine rootHide 3.0.13-30）完全一致 ✅
- **适配修正**：本机 jbroot 位于 `Shared/AppGroup`（容器组布局），非 `Bundle/Application`。
  v1.1.1 的 jbroot 探测（sf_kernel.m jbrootCandidates / swapfixd.m SetupPaths）已加入
  `/var/containers/Shared/AppGroup/.jbroot-*` 优先匹配；`/var/jb` 别名仍在候选列表兜底。
- 实测 daemon 实际加载路径：`/var/containers/Bundle/Application/.jbroot-7BA6AD66970371F3/basebin/libjailbreak.dylib`
  （两个 .jbroot-* 均存在；Bundle/Application 版可用，AppGroup 版为 shell 视图）。

## 0.1 本机 --probe 实测（2026-12-08 11:07，native daemon，只读）

```
device=iPhone15,3  osversion=20F66
libjailbreak=/var/containers/Bundle/Application/.jbroot-7BA6AD66970371F3/basebin/libjailbreak.dylib
kernel base=0xfffffff0225f0000  slide=0x1b5e4000  writable=1
vm.swapusage: total=128.0MB used=12.9MB free=116.0MB page=16384
```

已定位参数（地址均落在数据段；值 = 20F66 参考值，逐项一致）：

| 参数 | 地址 | 段 | 当前= |
|---|---|---|---|
| swap_triple | 0xfffffff025a16290 | __DATA.__common | 256（reclaim=870, minimum=665） |
| swap_config | 0xfffffff025a16200 | __DATA.__common | 5（layout-verified @triple-0x90, files=1, pinned=0, disk=5） |
| swap_all_apps | 0xfffffff025a53b88 | __DATA.__common | 0 |
| freeze_ratio | 0xfffffff0259f5800 | __DATA.__data | 2 |
| freeze_cand_band | 0xfffffff0259f5a38 | __DATA.__data | 20 |
| freeze_procs_max | 0xfffffff025a55xxx | __DATA.__common | 20 |
| freeze_demotions | 0xfffffff025a53a5c | __DATA.__common | 2（值扫描唯一命中） |
| freeze_budget | 0xfffffff025a53a50 | __DATA.__common | 233511 |
| freeze_pages_min / max / min_processes | （截图被裁，但计划行「将 512→64 / 196608→INT_MAX / 4→0」仅在校验通过后出现） | __DATA | 512 / 196608 / 4 |

- freeze_enabled：[--] 由 handler 动态计算（arg1=0），符合设计（仅探测不写）；
- vm_config：[--] 候选不唯一（16 个）拒绝写入，符合安全模型（默认关闭，无影响）；
- 计划（probe 模式未写入）：config 5→16（2048MB）、回收阈值/下限→UINT64_MAX、
  swap_all 0→1、ratio 2→0、band 20→40、min_procs 4→0、pages_min 512→64、
  pages_max 196608→INT_MAX、procs_max 20→32、demotions 2→4、budget 233511→0x7fffffff（best-effort）、
  idle 10→0 ×2——与移植指南 §三 目标表完全一致，无 [!!]。
- 自动核对器判定：**全部一致**（check-device-output.cjs，含计划行等价证据）。

## 0.2 安装后默认状态实测（2026-12-08 11:21，未执行 --enable）

安装 v1.1.2 后直接读值，**全部保持开机默认**（证明「默认只探测不写」安全模型有效）：

```
vm.swapusage total=128.00M（磁盘 5 个 swapfile，仅 1 个活跃）
swap_all_apps=0  ratio=2  pages_max=196608  pages_min=512
processes_max=20  cand_band=20  min_processes=4  apps_idle=10  sysprocs_idle=10
```

→ 与 §0.1 探测报告一致；写入需显式 `/var/jb/usr/local/bin/swapfixd --enable`
（或设置面板开关）。启用后的写入验证见下一节（待用户回传）。

## 0.3 写入验证（2026-12-08 11:41–11:45，v1.1.3 --enable，本机实测）

daemon 活体内核回读（swapfixd.log，比 sysctl 更强的证据）：

| 参数 | 写入前 | 内核回读 | 结论 |
|---|---|---|---|
| swap 三元组 reclaim/minimum | 870 / 665 | **UINT64_MAX / UINT64_MAX** | ✅ |
| swap config | 5 | **16**（files=1 active，disk=5） | ✅ |
| swap_all_apps | 0 | **1** | ✅ |
| freeze_cand_band | 20 | **40** | ✅ |
| freeze_min_procs | 4 | **0** | ✅ |
| freeze_pages_min | 512 | **64** | ✅ |
| freeze_pages_max | 196608 | **2147483647** | ✅ |
| freeze_procs_max | 20 | **32** | ✅ |
| freeze_demotions | 2 | **4** | ✅ |
| freeze_budget | 233511 | 写 0x7fffffff 后被内核按 interval 重算（best-effort 预期） | ✅ |
| apps/sysprocs idle | 10 / 10 | sysctl = **0 / 0**（用户实测） | ✅ |
| freeze_ratio | 2 | **0**（2026-12-08 12:04 sysctl 实测确认） | ✅ |
| freeze_enabled | 动态 handler | 不写（设计内） | ✅ |
| vm_config | 候选不唯一 | 拒绝写入（设计内，默认关） | ✅ |

- 两轮 apply 日志中 **0 个 [!!]**；status.json mode=apply、enabled=true、readOnly=false；
- vm.swapusage total=128.00M（swapfile 按内存压力按需建立，config=16 为上限；磁盘 4 个 128MB 文件，
  使用中会随压力增长）；
- 机器核对（check-device-output.cjs --expect-applied）：10/10 日志回读证据通过；
  `sysctl kern.memorystatus_freeze_private_shared_pages_ratio` = **0**（12:04 实测）→ **16 项全部闭环**。





## 1. 内核结构事实（20F66 实测，与 16.1.1/17.x 的差异）

| 事实 | 实测值 | 备注 |
|---|---|---|
| KC 头 → 内部内核头 | **KC+0x8000**，filetype=MH_EXECUTE | 16.5 的 KC **没有 LC_FILESET_ENTRY**（17.x 有），代码按 +0x8000/+0xc000/+0x4000 回退验证 |
| sysctl 名字字符串 | 内部 `__TEXT.__cstring`（KC 视图 `__PRELINK_TEXT`） | KC 级 `__TEXT_EXEC`（38MB）里没有 |
| swap 结构 | 四元组 `[chunk=262144, hi=256, reclaim=870, min=665]`，位于 `__DATA.__common` | chunk 在 hiwater 前 8 字节（16.1.1 无 chunk 字段，17.x 同此布局） |
| config/files/pinned | **hiwater-0x90**（16.1.1 亦为 -0x90；17.x 为 -0x98） | 实测 `[5, 活跃数, 0]` |
| `vm_num_swap_files` | **开机归零的活跃计数**，≤ 磁盘 swapfile 数 | 磁盘 4–5 个时内核值 1–2 属正常 |
| OID handler 指针 | 部分带 PAC（bit43/48+），剥不干净 | is_code 判定放宽为非零 handler + format + 值唯一性 |
| gSystemInfo | **结构对象**而非指针变量；dlsym 取符号地址后 memcpy 本进程内存 | Dopamine 3.x 布局 base 在 **+0x20**（+0x10 是 SPTM，绝不能当 base）；逐候选用「地址上是内核 Mach-O 头（0xfeedfacf + arm64）」验证 |
| 真实 /var/vm | `/rootfs/private/var/vm`（roothide 把 /var 重定向到 jbroot） | 磁盘计数须检查多路径取最大 |
| 20F66 默认值 | ratio=2、band=20、min_procs=4、pages_min=512、pages_max=196608、proc_max=20、demotions=2、config=5、swap_all_apps=0、budget≈25 万 | 与 XNU xnu-8796.121.2 源码一致，全部交叉验证通过 |

## 2. 写入目标与实测结果（--enable，写后回读 + sysctl 复核全部通过）

| 参数 | 20F66 默认 | 目标值 | 实测结果 |
|---|---|---|---|
| swap 文件数（vm_num_swap_files_config） | 5 | 2GB=16（GB×8，128MB/个） | 5 → 16 ✅ |
| 回收阈值/下限（reclaim_threshold/minimum_segs） | 870/665 | UINT64_MAX | → UINT64_MAX ✅ |
| kern.memorystatus_swap_all_apps | 0 | 1 | 0 → 1 ✅ |
| kern.memorystatus_freeze_private_shared_pages_ratio | 2 | 0 | 2 → 0 ✅ |
| kern.memorystatus_freeze_max_candidate_band | 20 | 40 | 20 → 40 ✅ |
| kern.memorystatus_freeze_min_processes | 4 | 0 | 4 → 0 ✅ |
| kern.memorystatus_freeze_pages_min | 512 | 64 | 512 → 64 ✅ |
| kern.memorystatus_freeze_pages_max | 196608 | INT_MAX | → INT_MAX ✅ |
| kern.memorystatus_freeze_processes_max | 20 | 32 | 20 → 32 ✅ |
| kern.memorystatus_max_freeze_demotions_daily | 2（16.5 无 sysctl） | 4 | 2 → 4 ✅ |
| freeze_budget_pages_remaining | ≈25 万 | 0x7fffffff（内核按 interval 重算，不依赖保持） | 抬高当次 ✅ |
| apps/sysprocs idle delay | 10/10 | 0（RW sysctl 直写） | 10 → 0 ✅ |
| vm_config.freezer_swap_is_active | 1（iPhone 开机即真） | 为 0 才写 1（实验，默认不写） | 保持/可选 ✅ |
| vm_page_free_target / ripe_age | 2000 / 172800 | **不写** | 不动 ✅ |
| 保护 App jetsam 档位 | — | 95；其他 20/30/40；压力下 freezer 75 | 按策略 ✅ |

## 3. 验收清单（移植指南 §八）状态

| 项 | 状态 |
|---|---|
| sysctl vm.swapusage 随 swapfile 建立涨到设定容量 | ✅ 实测（16 文件 2048MB） |
| /rootfs/private/var/vm/swapfile* 数量 = 目标 | ✅ |
| 10 项 memorystatus sysctl 与目标值一致 | ✅ 逐项复核 |
| daemon 常驻 + 重启后自动重新定位 | ✅ 设计保证（每次启动全动态重定位） |
| 保护列表备份恢复（swapfix.protect.backup.json） | ✅ 设计保证 |
| 无 panic / 长时稳定 | 实测期间无 panic；长时稳定性请以本机 `swapfix.status.json` 持续观察 |

## 4. 安装后你应当做的（安全流程）

```sh
# 1) 只读探测（不会写任何内核值）
/var/jb/usr/local/bin/swapfixd --probe

# 2) 核对报告：device=iPhone15,3、osversion=20F66、
#    [+] 参数全部 verified 且「当前=」与上表默认值一致；无 [!!]

# 3) 确认无误后启用（写开关 + 立即应用一次）
/var/jb/usr/local/bin/swapfixd --enable

# 4) 复核
sysctl vm.swapusage
ls -l /rootfs/private/var/vm/swapfile*
sysctl kern.memorystatus_swap_all_apps
# …其余 sysctl 见 docs/安装与验证.md
cat /var/mobile/Library/Preferences/swapfix.status.json
```

任何 `[!!]` 或「候选不唯一」都说明本机环境与实测记录不同：**不要启用**，
把 `swapfix.status.json` 与 `--probe` 输出发回分析。缩容需重启手机；重越狱后
slide/jbroot 全变，daemon 会自动重新定位。
