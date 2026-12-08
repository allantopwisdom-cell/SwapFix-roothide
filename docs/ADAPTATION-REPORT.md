# SwapFix 综合适配报告（iPhone15,3 / 20F66 / Dopamine rootHide 3.0.13-30）

> 生成：2026-12-08　目标版本：v1.1.3（GitHub: allantopwisdom-cell/SwapFix-roothide）
> 本报告汇总：移植指南清单 → 源码映射 → 本机真机证据 → 逆向基线 → 待办。
> 明细见：docs/PARAM-CONTRACT-20F66.md、docs/DEVICE-VERIFICATION-20F66.md、
> docs/REVIEWS/、docs/REVERSE/。

## 1. 适配策略（与指南一致）

不硬编码偏移；每次启动动态定位（OID/spec 枚举、值扫描、磁盘交叉校验，唯一命中才通过）；
写前读当前值、写后回读 + sysctl 复核；读失败拒绝候选；写区间必须在数据段；默认只探测。

## 2. 16 参数逐项状态

| # | 参数 | 源码映射 | 目标值 | 本机状态 |
|---|---|---|---|---|
| 1 | vm_num_swap_files_config | sf_locate locateSwapConfig / sf_apply :265 | GB×8（2GB→16） | ✅ 已定位 @triple-0x90=5，计划 5→16 |
| 2 | swapfile_reclaim_threshold_segs | 三元组+8 | UINT64_MAX | ✅ 870→UINT64_MAX（计划） |
| 3 | swapfile_reclam_minimum_segs | 三元组+16 | UINT64_MAX | ✅ 665→UINT64_MAX（计划） |
| 4 | memorystatus_swap_all_apps | OID 表 / :323 | 1 | ✅ 已定位=0，计划 0→1 |
| 5 | freeze_private_shared_pages_ratio | OID 表 / :352 | 0 | ✅ 已定位=2，计划 2→0 |
| 6 | freeze_pages_max | OID 表 / :360 | INT_MAX | ✅ 已定位=196608，计划 →INT_MAX |
| 7 | freeze_pages_min | OID 表 / :358 | 64 | ✅ 已定位=512，计划 512→64 |
| 8 | freeze_processes_max | OID 表 / :362 | 32 | ✅ 已定位=20，计划 20→32 |
| 9 | max_freeze_demotions_daily | 值扫描回退 / :364 | 4 | ✅ 值扫描唯一命中=2，计划 2→4 |
| 10 | freeze_max_candidate_band | OID 表 / :354 | 40 | ✅ 已定位=20，计划 20→40 |
| 11 | freeze_min_processes | OID 表 / :356 | 0 | ✅ 已定位=4，计划 4→0 |
| 12 | apps_idle_delay_time | writeSysctlIdle | 0 | ✅ =10，计划 10→0 |
| 13 | sysprocs_idle_delay_time | writeSysctlIdle | 0 | ✅ =10，计划 10→0 |
| 14 | freeze_budget_pages_remaining | OID 表 / best-effort | 0x7fffffff | ✅ 已定位=233511，best-effort 计划 |
| 15 | vm_page_free_target | 不写 | 默认 2000 | ✅ 未触碰（符合指南） |
| 16 | vm_ripe_target_age_in_secs | 不写 | 默认 172800 | ✅ 未触碰（符合指南） |
| + | vm_config.freezer_swap_is_active | 扫描/覆盖，默认关 | 0→1 仅当为 0 | ⏸ 本机 16 候选不唯一 → 拒写（安全行为） |
| + | vm.freeze_enabled | 仅探测 | 不写 | ✅ 动态 handler，按设计跳过 |

## 3. 本机真机证据（2026-12-08）

- 身份：iPhone15,3 / 20F66 / libjailbreak 516,944B ✓（NewTerm 实测）
- --probe：writable=1；12/12 写入类参数定位验证；无 [!!]；
  「当前=」全部等于 20F66 参考值；写入计划与指南目标表逐字一致；
  机器核对（check-device-output.cjs）判定「全部一致」。
- jbroot：Shared/AppGroup 布局（已加入 v1.1.2 探测）；daemon 实际经
  Bundle/Application/.jbroot-7BA6AD66970371F3 加载成功。
- 写入验证（--enable + §八）：**✅ 完成**（2026-12-08 11:41–12:04，v1.1.3）——14 项写入类参数全部
  内核回读/ sysctl 命中目标（config=16、阈值=UINT64_MAX、swap_all=1、ratio=0、band=40、
  min_procs=0、pages_min=64、pages_max=INT_MAX、procs_max=32、demotions=4、idle×2=0、
  budget best-effort）；两轮 apply 日志 0 个 [!!]；vm_config/freeze_enabled 为设计内跳过；
  详见 docs/DEVICE-VERIFICATION-20F66.md §0.3。

## 4. 逆向基线（docs/REVERSE/）

- 1.1.0-py1（工作区可读包）已全量逆向：python-daemon 移植版、thin arm64e 面板
  （UUID 48D8DD00…）、无硬编码偏移、SwapFixAgePicker/swap_ripe_age 面板项（未继承，符合指南）。
- **附件 swapfix.deb（37,616B，sha256 3c621248…）待导入后逆向**：
  判定流程 = 包身份（control）→ 设备门控字符串（iPhone14,6/20B101）→
  硬编码偏移（0x33d7180 族）→ Mach-O UUID 指纹比对 → 与 v1.1.2 差异结论。
  假设：可能是作者 20B101 原始包（工作区从未持有）。

## 5. 待办

1. [ ] 用户回传 --enable 后的 §八 清单 + status.json → 以 --expect-applied 模式核对，归档证据；
2. [ ] 用户导入附件 swapfix.deb → 逆向 + 差分报告；
3. [ ] 依据 1/2 结果决定是否需要再发版（当前 v1.1.2 已发布 Release）。
