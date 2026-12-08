# 参数契约核对表（iPhone15,3 / 20F66）— v1.1.1 与移植指南 §三 逐项映射

> 用途：当设备端 `swapfixd --probe` 输出到来时，按本表逐项核对；也是逆向附件 deb 后
> 与目标值表的比对基准。代码位置基于 GitHub main 提交 ce2c62c8 之后的版本。

## 目标值表（写入）

| # | 参数 | 定位（sf_locate.m） | 宽度 | 目标值 | 写入（sf_apply.m） | 回读/复核 |
|---|---|---|---|---|---|---|
| 1 | vm_num_swap_files_config | swap 三元组相对偏移锚点(-0x90 族)+磁盘 swapfile 数交叉校验，兜底窗扫（唯一） | 32 | GB×8（0.625–4GB 钳制 → 5–32 个，128MB/个） | 先抬上限再开换出（:265） | 写前读当前值 + 写后回读 |
| 2 | swapfile_reclaim_threshold_segs | 三元组 hiwater+8 | 64 | UINT64_MAX | :300/:309 | 回读 == MAX |
| 3 | swapfile_reclam_minimum_segs | 三元组 hiwater+16 | 64 | UINT64_MAX | 同上 | 回读 == MAX |
| 4 | kern.memorystatus_swap_all_apps | OID 表 :380 | 32 | 1 | :323（前置错误则跳过 :321） | 回读 + sysctl 复核 |
| 5 | freeze_private_shared_pages_ratio | OID 表 :382 | 32 | 0 | :352 | 回读 + sysctl 复核 |
| 6 | freeze_pages_max | OID 表 :386 | 32 | INT_MAX=2147483647 | :360 | 回读 + sysctl 复核 |
| 7 | freeze_pages_min | OID 表 :385 | 32 | 64 | :358 | 回读 + sysctl 复核 |
| 8 | freeze_processes_max | OID 表 :387 | 32 | 32 | :362 | 回读 + sysctl 复核 |
| 9 | max_freeze_demotions_daily | OID 表 :388；16.5 无 sysctl → 值扫描回退（{2,4}，数据段内、排除已定位区间、唯一） | 32 | 4 | :364 | 回读（无 sysctl） |
| 10 | freeze_max_candidate_band | OID 表 :383 | 32 | 40 | :354 | 回读 + sysctl 复核 |
| 11 | freeze_min_processes | OID 表 :384 | 32 | 0 | :356 | 回读 + sysctl 复核 |
| 12 | apps_idle_delay_time | 不定位，RW sysctl 直写 | 4/8 自适应 | 0 | writeSysctlIdle :184 | 写后回读 |
| 13 | sysprocs_idle_delay_time | 同上 | 4/8 | 0 | writeSysctlIdle | 写后回读 |
| 14 | freeze_budget_pages_remaining | OID 表 :389 | 64 | 0x7fffffff | write64BestEffort（**不回读断言**） | 仅记录 |
| 15 | vm_page_free_target | — | — | **不写**（默认 2000） | 无调用 | — |
| 16 | vm_ripe_target_age_in_secs | — | — | **不写**（默认 172800） | 无调用 | — |
| + | vm_config.freezer_swap_is_active | 模式扫描唯一/手动覆盖（N12 校验） | 32 @+16 | 0→1 仅当运行时为 0（实验，默认关） | 应用层决策 | 回读 |
| + | vm.freeze_enabled | OID 表 :381 | 32 | **不写**（仅探测展示） | 无调用 | — |

## 20F66 实测默认值（--probe 报告「当前=」应与之一致）

swap_all_apps=0｜ratio=2｜band=20｜min_procs=4｜pages_min=512｜pages_max=196608｜
proc_max=20｜demotions=2（无 sysctl，值扫描）｜config=5｜budget≈25 万｜
idle×2=10｜swap 四元组 [chunk=262144, hi=256, reclaim=870, min=665]｜
config 三元组 @triple-0x90 = [5, 活跃数≤磁盘数, 0]。

## 保护策略（写入后行为）

保护 App → jetsam band 95（写后重取列表核验）；名单移除/清空 → 自动恢复 20；
非保护进程不主动改档；保护写同样受 enable_apply 门控。

## 安全规则核对（移植指南附录 §6）

1. 先读后写：写前重新读当前值（write32/write64/各步骤）✅
2. 唯一命中：OID 候选/三元组/config/值扫描全部唯一才 verified ✅
3. 写后回读 + sysctl 复核；读失败记录「未确认」而非当通过 ✅（budget 为规格内例外）
4. 未定位/未验证 → 跳过并写入 status.json ✅
5. 写代码段拒绝：正向白名单（区间整体在数据段内）✅
6. 默认只探测，--enable 显式开启 ✅

## 附录：与附件 deb 逆向结果比对（待附件导入后填写）

- [ ] 附件包身份（control 字段/版本/架构）
- [ ] 附件是否含硬编码偏移表（对比 0x33d7180 族）
- [ ] 附件设备门控（hw.machine/osversion 字符串）
- [ ] 附件与 v1.1.1 的差异结论
