# SwapFix 原生后台迁移审计与 RC1 冻结

## 1. 已验证基线（2026-12-08）

固定源码提交：1e216c256d693ab3b3a6b4b274ca178eb12237c6，另建 native-rc1-frozen 分支；不声称该分支受保护。
Actions #8 / run 48046040376；58 个离线检查、8 个主机进程测试通过。
本地复核 SHA-256：
- 原版 0.6.4: 3c62124853ee3631e701f674acca3a961cc8e04ee4d5251c30d14de1eef5636d
- py1: 9cf45bc17857053cc4e7893861fae52b1a2e61cfa5d4d53ac556faf119dcec62
- py2: a0460d24a3f4a3a4b2724898882cbcb4c9193db3ab982c0c6bd9f3937e1be51c
- native-rc1 DEB: a5c148eefa71fefe90969604e7a73e2c1a675295049264de5c25a0a31bd4f1cb
- native-rc1 ZIP: cbc74654a26a65716fd194db7b2b3206683b666f4eea0f32e1ab1a8671724e6c
- 原版/py1/py2 面板二进制: 5f7dc3509e813e32be86a337343ad5b29bfdf4d4f9d321586c20c72c77b099c2

真机 RC1 截图：版本 1.2.0~native-rc1；readOnlyIntegrationPassed=1、acceptance_exit=0；真实配置 7/7、失败 0；临时文件 7 次、成功 5、预设失败 2、恢复 1、清理 true；最终手动界面数值对照 2 GiB、1 个 App 通过。directSwap access_denied/EPERM；独立终端统计 total 640 MiB、used 182.75 MiB、free 457.25 MiB。只证明当前分配与使用量，不证明配置上限或策略。automaticService=false、fullNativeReplacement=false、policyVerified=false。真机信号终止仍未提交证据。

## 2. 静态审计（本轮只拆包，不执行任何包内程序）

原版 0.6.4 与 py1/py2 使用同一包 ID com.gavin.swapfix 和服务标识 com.gavin.swapfixd；两套服务不能当成可并行替换的独立版本。原版 LaunchDaemon 为 RunAtLoad/KeepAlive；py1/py2 另设后台进程类型，依赖 Python；RC1 是独立 com.swapfix.nativeprobe，只含一个可执行文件，没有服务和维护脚本。

P0:
- 原版安装脚本屏蔽 bootstrap 失败并返回 0；py1/py2 同样忽略服务装载和启动错误。包安装状态不能证明服务健康。
- py1/py2 在安装时生成解释器副本，它不在 DEB 数据归档中；prerm 只尝试停止服务，没有明确删除生成副本。是否已有残留必须在设备核对。
- 原版 prerm 只停止服务；py1/py2 也没有完整回退过程。停止或卸载不等于撤销已产生的系统状态。
- RC1 在普通用户进程中发现的配置路径，不代表后台服务能读取同一配置。不能按一次随机 jbroot 值硬编码。
- 已读到 legacyEnableRequested=true 的历史许可不能作为新原生服务已经获得授权的证明。现有实际服务身份及状态仍未知。

P1:
- py1/py2 的常驻循环依据 mtime 轮询；缺失文件时不刷新 last_mtime，不能可靠覆盖丢失/恢复等所有情况。py2 的静态解析/状态写入较严格，但不是完成的生命周期管理。
- py1/py2 状态文件包含底层地址和详细内部信息；不应直接公开完整状态报告。新报告应采用最小化摘要。
- py1/py2 日志追加，无明确大小轮转；无显式 SIGINT/SIGTERM 清理流程。参考 iOS17 实现存在日志裁剪和原子状态输出，但其配置域、启用机制、运行环境均不同，不能直接复用。参考源码 main.m blob 8ec3687cef9a70cc5385642d59527190f974d580；未复制代码。
- 原版字符串中可见 swapfix.backup.json；py1/py2 定义 swapfix.protect.backup.json，但未发现该常量实际被使用，不能认为已实现完整备份恢复。

## 3. 后续后台服务设计（设计约束，尚未实现或部署）

保持现有 RC1 不变。下一阶段独立、无权限扩展的只读服务模型仅在隔离测试环境验证启动、停止、重新启动、故障恢复、卸载清理。状态机：starting -> ready / degraded -> recovered -> stopping -> stopped；记录当前状态、采样时间、配置有效性、连续错误数、退出原因、版本。统计接口拒绝访问独立标记 unavailable；不得将配置值替代真实统计。所有输出区分读取成功、策略未验证、外部统计。退出码应保留真实失败。限制日志增长，测试临时文件清理；不自动复用历史启用配置，不覆盖现有面板/守护进程，不写系统参数。卸载恢复验收仅针对新程序自己创建的测试文件和进程，不承诺自动还原旧系统策略。

## 4. 设备证据门槛

首先从普通 mobile 用户会话查询已安装 com.gavin.swapfix 的版本、当前服务状态和独立系统统计。若系统拒绝查询，保留错误，不提升权限、不修改权限、不改服务。实际服务未核实前，不部署替换服务或移除 Python 依赖。仅上传筛选后的状态字段；无需上传完整包含地址的旧状态 JSON。之后才决定是否需要新的只读服务测试；不重复 RC1 既有验收。完整原生功能替换及系统参数验证仍未完成。


## 5. 服务契约复核及设备状态判定

再次直接读取 0.6.4、py1、py2 的 Debian control、postinst、prerm 以及 LaunchDaemon plist，不执行归档中的程序。
- 0.6.4 和 py1/py2 均声明 com.gavin.swapfixd、RunAtLoad=true、KeepAlive=true；节流分别为 10 秒与 30 秒。Python 版额外声明 Background 类型。相同服务标识意味着不能把两个实现作为独立并行服务。
- Python 版在安装时生成解释器副本；该副本不在包的文件清单中。若找不到解释器，脚本没有明确报错退出；若找不到签名工具，也仅提示警告。服务装载/启动错误被忽略。卸载脚本没有明确清理生成的副本。不得直接推断设备存在这些残留，更不能删除整个 Python 环境。
- 现有包版本未知时，不以已知可用的 py1 代替真实安装状态。服务查询若成功，state=running 且有 pid 仅说明查询时进程存在，不证明策略有效。未运行、查询被拒绝、找不到服务必须分别记录；权限拒绝不是服务不存在。单次查询不能证实长期健康，历史 last exit code 也不能单独证明当前失败。
- 本轮仍缺设备服务查询证据。RC1 继续冻结；不提交安装、卸载、权限、系统策略或服务启动改动，不构建重复诊断包。真机状态明确后再确定是否需要独立服务测试。
