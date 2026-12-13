# SwapFix 2.1.6 静态比对与 RH8 移植验收

**适配目标**　iPhone 14 Pro Max，iPhone15,3，iOS 16.5 (20F66)，RootHide Dopamine 3.0.13-30。设备判断用机型和系统构建号。没有自动识别越狱小版本。无需 Hello Memory Status。

**交付范围**　以 2.1.6 的安装包为行为对照，沿用 0.7.1 原生工程的移植分支。版本 0.7.1~rh8，包名 com.swapfix.rh071。可以从仓库重新构建本测试版。未还原原生二进制的逐行源码，未实现内核读写、扩容、禁止回收、强制整 App 换出和全局冻结策略修改。

## 逆向依据

对收到的原件离线读取 control、文件清单、plist、配置键、脚本文本、Mach-O 头和可见的 Objective-C 方法符号。没有执行原包脚本或加载原二进制。输入由 SHA-256 锁定。

| 原件 | SHA-256 |
| --- | --- |
| com.gavin.swapfix_2.1.6_iphoneos-arm64e.deb | 1b178be78df1a24e8ae8ee43c5bb987c06e98a7b0f4efe338ab2d153a124da26 |
| SwapFix-0.7.1-src.zip | 69d2446e30f9b0ed04dc21979bd824a4cb979a5fc4a9d98c48b711a6ccf5fed7 |
| 压缩包内 docs/SwapFix-移植指南.md | a29fc1df17a3740e9f930f4b5163efc0e2819614e02bafe62b7cbdc54f19e21d |

在拥有两份输入的目录用 Python 3.11+ 和 dpkg-deb 运行仓库的 scripts/compare_ui.py，按表格顺序传入 DEB 和 ZIP。输出与 [comparison.json](comparison.json) 比较。脚本只从原件提取静态证据，构建 RH8 不需要这两个原件。

* 2.1.6 的数据区有 22 个普通文件，包括 10 个 Python 文件。设置面板为 97,920 字节 arm64e bundle，启动器为 69,088 字节 arm64 可执行文件。两者最低系统均为 16.0，包依赖写的是 15.0 起。签名命令存在无法证明签名被设备接受。
* 2.1.6 的 profiles.json 对 iPhone15,3 仅列 20E252。没有 20F66 精确项。0.7.1 指南中的作者参考设备也与本机不一致。
* 从 4 个面板类识别到 37 个独立实例方法符号，27 个可与 0.7.1 同类的显式实现按名称对应，余下 10 个为属性读写或析构。名称吻合不能说明函数体相同。图标和 PreferenceLoader 入口逐字节相同，Info.plist 与 Root.plist 不同。
* 原版安装脚本包含可能重签共享 Python 和调整路径链接的逻辑。RH8 不复制原安装脚本，也不尝试撤销其他软件做过的系统修改。原包与本包不能并装。

## 模块对应

| 2.1.6 证据 | RH8 实现 | 验收边界 |
| --- | --- | --- |
| SwapFix 主类，updateSwapHeader 和刷新定时器 | Prefs/SwapFixController.m、Common.h | 当前 Swap 总量、已用、余量、加密状态，面板可见时刷新，未知与零分开。 |
| SwapFixAppPicker 和 protect_bids | Prefs/SwapFixAppPicker.m、Legacy.h | 搜索本机第三方主程序，预览名单，自选最多 3 项。apps.plist 是候选缓存，不作已选名单。导入前检查两份路径及当前配置，导入后关闭保护。 |
| SwapFixCapacityPicker、swap_gb、swap_all_apps | Legacy.h、Inspect.h | 分开显示旧目标和系统读数。旧目标不会生效。系统分配量变化无法证明插件扩容。 |
| SwapFixAgePicker、swap_ripe_age | Legacy.h | 类存在，2.1.6 的 Root.plist 没有列出该入口。按 0.7.1 的三档文字预览，不推定当前生效值。 |
| Python 服务中的 dry_run、原版操作请求 | Legacy.h | 只展示旧偏好的布尔值，无法据此判定原服务运行模式。忽略操作请求、重载请求和旧开关。 |
| 保护名单与后台调度 | Policy.h、Daemon/ | 原版面板和脚本常量指向 90，0.7.1 指南写 95。RH8 保留 RH 系列的可选 0 → 40 实验，跳过冻结或带系统断言的进程，默认关闭。不保证应用常驻。 |
| 原版检查、诊断入口 | Inspect.h、Daemon/DiagnosticRequest.h | 重新实现为本机系统读数、回执检查与匿名报告，检查含义与原版不同。无 Python 进程，无上传。 |
| 原版启动器、LaunchDaemon、安装与卸载 | layout、build.mk、scripts/verify_deb.py | 原生服务及面板双切片，RootHide 路径，验证加载类、安装文件和签名页。 |

## 对移植指南逐项核对

| 章节 | 处理与未完成项 |
| --- | --- |
| 一、二 | 依据用户提供的设备回显设置双重目标判断。未远程登录或接管设备。 |
| 三至五、附录 | 未进行内核定位、补丁或跨版本偏移复制。相应的内核容量上限、回收、冻结和逐 App 换出量均未验证。 |
| 六、七 | 使用原生服务、独立偏好、RootHide Theos 与 16.5 SDK。无需改动 Python。CI 执行编译、打包和静态校验。 |
| 八 | 手动查询指南列出的 11 个 sysctl。包括 Swap、整 App 换出、两类空闲延迟、冻结页和进程上下限、私有与共享页比例、每日降档、候选档。仅读取，不设目标值。服务启动、重启后加载和保护效果需设备确认。 |
| 九、十 | 无匹配配置时不套用相邻版本。保存前校验，损坏时拒绝覆盖。关闭后有未决项时提示复核。 |

## 真机验收

旧 RH 版本升级前先关闭保护并确认 confirmed、pending、error 均为 0。原开关会保留。安装后完全退出并重开设置，核对 RH8 标题。无需安装 Python 或 Hello Memory Status。在 NewTerm 以 mobile 运行以下单次查询。

```sh
dpkg-query -W com.swapfix.rh071
swapfixd --selftest
swapfixd --report
swapfixd --diagnose
swapfixd --status
```

1. 关闭保护后核对机型、当前配置、回执版本及年龄。回执超过 180 秒或时间在未来会被拒绝。报告中的计数来自有时间标记的回执，系统数值是当次读取，两者可能有时间差。进程异常退出后，缓存回执在过期前仍可能有效。按需诊断另行请求服务响应。
2. JSON 仅输出设备匹配结果、配置状态、系统数值、匿名计数和预设的异常类型。不会导出所选名单、进程编号、原始日志或配置标识。可选计数不可读时为 null，0 表示实际读到零。基础检查通过只表明目标匹配、Swap 可读且配置与回执符合检查规则。无名单的初装允许配置尚未建立。
3. 单测一个 App。先验证选择、备份、恢复，再开保护并切到后台。确认计数只反映当前回执。关保护后查看 pending、confirmed 和 error。若 released 增加而 restored 仍为零，只能确认服务释放记录，不能声称主动恢复成功。若出现异常，保持保护关闭，退出测试 App，等待复核。不要把正在复核的记录当成已成功恢复。
4. 重新进入越狱环境后再次核对回执和按需诊断。CI 模拟检查无法证明真机加载、后台存活时间、闪存写入或电量收益。
