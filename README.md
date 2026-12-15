# Antigravity Patch CN（Windows x64）

Google Antigravity IDE 的本地化补丁工具（简体中文界面），当前适配 **Antigravity 2.41.1**。

## 功能

- 修改 `resources\bin\language_server.exe` 中的区域资格字符串（`ineligible` → `inexigible`，等长替换 25 处），绕过客户端区域限制
- 自动定位 Antigravity 安装目录，校验 `Antigravity.exe` 版本号与文件 SHA-256 哈希
- 安装前自动备份原始文件，支持一键还原
- 附带 `Conflicts.ps1`：检测并清理旧版 DNS/mods 解锁残留（计划任务、服务、hosts、NRPT 规则、环境变量等）
- 纯白背景 + 中文界面（已移除原版的俄语文字、VPN 推广模块与背景图）

## 使用

1. 关闭 Antigravity
2. 双击 `安装.vbs`（或运行 `Install.ps1`）
3. 点击「安装」，等待完成提示；需要恢复原版时点击「还原」

命令行方式：

```powershell
# 安装区域补丁
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Action install -AppPath "$env:LOCALAPPDATA\Programs\Antigravity"

# 还原原版
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Action restore -AppPath "$env:LOCALAPPDATA\Programs\Antigravity"

# 查看状态
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Action status -AppPath "$env:LOCALAPPDATA\Programs\Antigravity"
```

备份位置：`%LOCALAPPDATA%\Antigravity-RU-Patcher\backups\<version>\language_server.original`

## 版本支持

`release-manifest.json` 记录了允许的版本号、原始/补丁后 SHA-256 以及替换数量（当前：`2.41.1`，25 处）。Antigravity 升级后需要重新计算新版本哈希并更新 manifest，否则工具会拒绝安装。

## 说明

- 本工具只绕过客户端区域资格检查；Google 登录及服务端仍可能按 IP/账号区域限制，通常需要可用的 VPN 才能正常登录，能否成功取决于 Google。
- 修改官方客户端文件可能违反其服务条款，使用风险自负。
- 参考 / 原始项目：[NizeroXs/RUSSKI-ANTIGRAVITY](https://github.com/NizeroXs/RUSSKI-ANTIGRAVITY)，MIT License（见 `LICENSE.txt`）。
