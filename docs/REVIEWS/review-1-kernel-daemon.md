# 评审记录 1：内核/守护进程（v1.1.1 发布前）

- 评审范围：Kernel/sf_kernel.{h,m}、sf_locate.{h,m}、sf_apply.m、Daemon/swapfixd.m、entitlements.plist
- 评审基准：移植指南（16 参数 + 安全规则）、docs/PORT_NOTES.md §5/§6 真机事实、XNU xnu-8796.121.2 参考、对 Python 版审计（swapfix-audit/reviews/）的同类缺陷复核
- 结论：无 P0；16 项参数全覆盖且宽度/目标值正确；5 项 P1 与 14 项 P2 全部按以下方式处置后发布。

## P1（已在 v1.1.1 修复）

| ID | 问题 | 修复 |
|---|---|---|
| N01 | 读原语失败伪装为 0，可能把失败值当作验证命中 | 改用带状态的 `kreadbuf`（0=成功）；`read:` 返回 BOOL；`readFailed` 标记贯穿 verifyParam/锚点/回退扫描/回读路径，任一失败即拒绝候选 |
| N02 | swap_config 兜底扫描多候选仍可 verified | 兜底候选必须唯一；`hits.count > 1` 直接拒绝 |
| N03 | 部分失败仍开 swap_all_apps，可留下中间态 | 启用换出前检查前置步骤（config/reclaim）是否已产生错误；有错误则跳过启用 |
| N04 | freeze_budget 做了回读+sysctl 断言，与规格「内核按 interval 重算、不回读断言」矛盾 | 新增 `write64BestEffort`：只记录旧值→目标值与写入结果，不回读、不 sysctl 复核 |
| N05 | 保护循环不受 enable_apply 门控，默认安装就会写 jetsam band | ProtectPass 仅在 `ApplyEnabled()` 时运行 |

## P2（处置）

| ID | 问题 | 处置 |
|---|---|---|
| N06 | setter 无写后核验；降级 rc 丢弃；名单清空后 95 不恢复 | 修复：维护本进程提升过的 pid 集合，写后重取列表核验 band，未被保护时恢复 95→20；setter 结构 16 字节经 `_Static_assert` 确认（K01 已修） |
| N07 | MH_FILESET/LC_FILESET_ENTRY 常量错误 | 修复：`0xc` 与 `0x35|LC_REQ_DYLD`；16.5 无 entry 仍走 +0x8000/+0xc000/+0x4000 回退 |
| N08 | 应用后三元组 [hi,MAX,MAX] 不再匹配，同次开机内无法重定位 | 修复：匹配器接受 `[hi, UINT64_MAX, UINT64_MAX]`（hi 为 2 的幂） |
| N09 | 块重叠导致重复命中计为多候选 | 修复：triple/vm_config 候选按规范化地址去重（NSMutableSet/containsObject） |
| N10 | 写前依赖旧值快照；sysctl 复核读失败静默通过 | 修复：写前重新读当前值判等；sysctl 复核读不到明确记录「未确认」 |
| N11 | demotions 值扫描无数据段约束、锚点只按起始地址排除 | 修复：候选必须 `isDataPointer`；排除所有已定位参数的完整 `[addr, addr+width)` 区间 |
| N12 | vm_config 手动 override 无结构校验即 verified | 修复：override 必须整体落数据段、4 字节对齐且满足 5 布尔+pad 模式才 verified |
| N13 | 所有失败路径退出码为 0 | 修复：RunApply 输出结果码；`--probe/--enable/--apply-once` 在错误时返回非 0 |
| N14 | 段表解析无边界校验；写保护只有起点在代码段 | 修复：sizeofcmds/ncmds/节表边界校验；写前要求整个区间落数据段（正向白名单） |
| N15 | idle sysctl 写后不回读 | 修复：写后回读，非 0 记录「未确认」 |
| N16 | 多个 .jbroot-* 时取第一个，可能加载重越狱前的旧库 | 修复：候选根排序（CFFIXED_USER_HOME 优先、其余按 mtime 新→旧），逐个尝试直至加载+初始化成功 |
| N17 | 每个名字只取首个字符串地址；arg1 直读命中时不再枚举 spec 字段 | 部分修复：同名字符串收集最多 8 处出现并全部参与反查；arg1 直指命中时保留「优先 arg1」语义（与 20F66 实测 swap_all_apps=arg1、ratio/band/min_procs=q0 一致，低 32 位指针恰等于小整数的概率可忽略） |
| N18 | 未使用的 task_for_pid 等 entitlements | 移除 task_for_pid-allow/com.apple.system-task-ports/get-task-allow（本 daemon 不逐 App 统计 swap） |
| N19 | 头注释与实现矛盾（vm_config「仅 iOS 17+」） | 修复注释；16.5 与 17.x 均存在 struct vm_config |

## 与 PORT_NOTES §6 真机事实的一致性

§6 九项事实（KC+0x8000、inner __TEXT.__cstring、swap 四元组、config@triple-0x90、
handler PAC 放宽、gSystemInfo dlsym+memcpy、/rootfs/private/var/vm 多路径、
EXPERIMENT_FACTOR spec 枚举、20F66 默认值）与代码全部一致。
§5 的 budget 不回读断言矛盾已按 N04 修复。

## 保留的已知边界（设计取舍，非缺陷）

- 常驻循环 20 秒补一次保护档位；写后核验依赖重新取 priority list（失败只记日志，下次循环重试）。
- 读失败整体拒写（宁可不生效不 panic）；`swapfile 回收` 两处写是两段式，任一失败会记录「需重启还原」。
- budget 是 best-effort：内核按 interval 重算，不做回读断言。
