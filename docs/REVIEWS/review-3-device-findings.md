# 评审记录 3：本机实测发现（N20）与 v1.1.3 热修复

- 时间：2026-12-08，真机（iPhone15,3 / 20F66 / Dopamine rootHide 3.0.13-30），v1.1.2 安装后。

## N20 · P0 · `swapfixd --enable` 崩溃：data parameter is nil

- **复现**：本机 NewTerm 执行 `/var/jb/usr/local/bin/swapfixd --enable` →
  `*** Terminating app due to uncaught exception 'NSInvalidArgumentException', reason: "data parameter is nil"`（11:28 实测）。
- **根因**：`LoadPrefs()`（Daemon/swapfixd.m）在偏好 plist 存在、但尚无 `protect_bids`
  键时，走备份恢复分支：
  ```objc
  [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:gBackupPath] options:0 error:nil];
  ```
  首次 `--enable` 会先写偏好文件（enable_apply=true），随后 RunApply 再次 LoadPrefs 时
  命中该分支；此时 `swapfix.protect.backup.json` 不存在 → data=nil → 抛异常。
  KeepAlive=true 的 LaunchDaemon 会因此崩溃循环。
- **修复（v1.1.3）**：备份数据先判空：
  ```objc
  NSData *backupData = [NSData dataWithContentsOfFile:gBackupPath];
  if (backupData.length > 0) { ... JSONObjectWithData ... }
  ```
- **影响面**：仅首启写入开关路径；`--probe` 不受影响（首次 probe 时偏好文件尚不存在，
  走 `return @{}` 分支）。用户已写入的 enable_apply 在升级后会被 daemon 自动应用一次
  （写前读当前值、写后回读、sysctl 复核的安全流程不变）。
- **教训**：所有 `JSONObjectWithData:`/`dataWithContentsOfFile:` 组合必须判空；
  已复查全仓库，其余 JSON 调用（WriteStatus 的 dataWithJSONObject、面板 statusFooter）
  均有保护或数据来源合法。

## 附带核对

- 升级路径：dpkg 覆盖安装 → postinst bootout/bootstrap/kickstart → 新 daemon 常驻。
- 崩溃循环期间的任何内核写入：无（写入仅在 ApplyEnabled 且定位校验通过后进行；
  LoadPrefs 在定位之前崩溃，未到达写路径）。
