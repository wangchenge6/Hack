# Changelog

版本号对应当前支持的最新 Antigravity 版本。

## 2.41.3
- 支持 Antigravity 2.40.0 ～ 2.41.3（Windows x64）
- 去除版本号 / SHA-256 硬校验，按 `ineligible` 特征自动识别原版/已打补丁状态
- 界面统一为 Typora-Patch 风格（白底圆角、红色圆形关闭按钮、日志框）
- 备份改到脚本同目录 `backup\`（已加入 `.gitignore`，不随仓库/压缩包上传），并自动迁移旧位置备份
- 新增「旧备份清理…」功能，清理旧版本备份与旧位置遗留备份，保留当前版本备份
- 移除旧 mod 清理功能（`Conflicts.ps1`）
