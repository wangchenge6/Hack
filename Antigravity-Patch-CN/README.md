# Antigravity Patch CN（Windows x64）

Google Antigravity IDE 的本地化补丁工具（简体中文界面），**支持 Antigravity 2.40.0 ～ 2.43.0（Windows x64）**：自动识别 `language_server.exe` 中的区域资格字符串（`ineligible` → `inexigible`，等长替换）并打补丁。

## 功能

- 修改 `resources\bin\language_server.exe` 中的区域资格字符串（`ineligible` → `inexigible`，等长替换），绕过客户端区域限制
- 自动定位 Antigravity 安装目录（也支持手动选择）
- **去除版本限制**：不再校验 `Antigravity.exe` 版本号和文件 SHA-256；支持 2.40.0 ～ 2.43.0，其他版本只要包含 `ineligible` 特征也可安装
- 安装前自动备份原始文件，支持一键还原；备份保存在**脚本同目录 `backup\`**（已加入 `.gitignore`，不会上传 GitHub），并自动兼容迁移旧位置 `%LOCALAPPDATA%\Antigravity-RU-Patcher\backups` 的备份
- **旧备份清理**：界面「旧备份清理…」可一键清理旧版本备份与旧位置遗留备份，保留当前版本的有效备份（清理前会列出清单并确认）
- 界面风格与 Typora-Patch 统一：白底、圆角窗口、红色圆形关闭按钮、日志框
- 保留可选界面翻译支持（压缩包内带 `localization` 目录时生效）

## 使用

1. 关闭 Antigravity
2. 双击 `安装.vbs`（或运行 `Install.ps1`）
3. 点击「安装补丁」，完成后启动 Antigravity；需要恢复原版时点击「还原原版」
4. 「旧备份清理…」可清理过期旧备份（保留当前版本备份）

命令行方式：

```powershell
# 安装区域补丁
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Action install -AppPath "$env:LOCALAPPDATA\Programs\Antigravity"

# 还原原版
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Action restore -AppPath "$env:LOCALAPPDATA\Programs\Antigravity"

# 查看状态
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Action status -AppPath "$env:LOCALAPPDATA\Programs\Antigravity"

# 列出 / 清理旧备份
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Action cleanup-list -AppPath "$env:LOCALAPPDATA\Programs\Antigravity"
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Action cleanup -AppPath "$env:LOCALAPPDATA\Programs\Antigravity"
```

备份位置：`脚本目录\backup\<自动检测到的版本>\language_server.original`（`backup\` 已被 `.gitignore` 忽略，不会提交到 GitHub；老位置 `%LOCALAPPDATA%\Antigravity-RU-Patcher\backups` 的备份会在需要时自动迁移）

## 版本支持

- **支持范围：Antigravity 2.40.0 ～ 2.43.0（Windows x64）**
- 脚本不再读取或强制比对 `release-manifest.json` 中的版本号与哈希；通过字节级特征扫描判断状态：

- 含 `ineligible`（且无 `inexigible`）：原版，可安装
- 含 `inexigible`（且无 `ineligible`）：已打补丁
- 两者都无：提示不支持

`release-manifest.json` 仅作为历史资料保留，不再用于限制安装。

## 说明

- 本工具只绕过客户端区域资格检查；Google 登录及服务端仍可能按 IP/账号区域限制，通常需要可用的 VPN 才能正常登录，能否成功取决于 Google。
- 修改官方客户端文件可能违反其服务条款，使用风险自负。
- 参考 / 原始项目：[NizeroXs/RUSSKI-ANTIGRAVITY](https://github.com/NizeroXs/RUSSKI-ANTIGRAVITY)，MIT License（见 `LICENSE.txt`）。
