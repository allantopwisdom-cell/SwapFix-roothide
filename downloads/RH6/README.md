# SwapFix RH6 · 2.2.0+rh6

[下载 DEB](https://github.com/allantopwisdom-cell/SwapFix-roothide/raw/refs/heads/downloads-rh6/downloads/RH6/SwapFix-RH6.deb) · [备用 ZIP](https://github.com/allantopwisdom-cell/SwapFix-roothide/raw/refs/heads/downloads-rh6/downloads/RH6/SwapFix-RH6.zip) · [SHA-256](./SHA256SUMS)

2026-12-18 · **测试版** · 51 项离线测试通过。设备接口和安装脚本使用模拟输入，未完成 iPhone 端验证。

适用目标为 iPhone 14 Pro Max，iPhone15,3 / iOS 16.5 / 20F66。面向 RootHide Dopamine 3.0.13-30。

依赖 Python 3.8 或更高版本、PreferenceLoader。只验证包结构和模拟行为，未在手机上实测。

与 RH5 使用相同软件包标识，允许直接升级。保留 RH5 命令、偏好、服务名和目录。

与原包和 rh071 冲突。升级前请核对 RH5 状态，旧版移除脚本会尝试还原它改过的值。

不要同时使用 RH4、Hello Memory Status 等工具调整同一参数。避免在主力机试用。



1. 设置 → SwapFix RH6。首次安装总开关默认关闭，升级沿用已有选择。

2. NewTerm 运行 swapfix-rh6 仅查看状态。选项左侧实心圆表示已选，空心表示未选。

3. 在已有管理权限的交互终端执行 swapfix-rh6 --sync，核对目标，输入 RH6 确认或直接回车取消。

   此命令按所选项同步，包含对已取消项目的还原。未提供额外权限，无法绕过系统拒绝。

4. 原 RH5 的五项包括冻结页数上限、下限、每日降级次数上限和两个空闲延迟。上限已高于

   262144 页时不下调。其他四项目标为 64、4、0 秒、0 秒。缩短空闲延迟可能增加应用重载。

5. 可选的四项是私有与共享页比例、候选档位上限、最少进程数、冻结进程上限。目标为 0、40、0、32。

   仅允许约定的起始值。任何参数都可能被 iOS 拒绝，按项记录。读数匹配不能证明保活、续航或流畅度改善。

6. 后台任务由 launchd 调度，约每 300 秒检查，可能受休眠影响。默认重启后待确认。

   可选重启恢复依赖上一次完成的检查、可验证的时间和相同的设置。若条件不足，需用 --sync 确认。

   手动同步时间不会算作后台检查时间。状态保存在扩展目录的 status.json，不含应用名单。

7. 关掉总开关后请先同步并查看结果，再卸载。若值被其他策略改变不会强制覆盖，恢复不保证成功。

   原值记录损坏、未确认恢复、异常中断时避免反复同步。请完整重启设备再核对。

8. 系统 Swap 状态、总量、用量、整 App 换出标志和回收计数均仅读取。此包未实现禁止回收、修改容量、

   强制整 App 换出或 Jetsam 应用名单维护。回收计数为零不代表已禁用回收。

