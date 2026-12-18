# Changelog

版本号对应当前支持的最新 Typora 版本。

## 1.14.15
- 支持 Typora 1.14.10 ～ 1.14.15（Windows x64）
- 通过 `version.dll` 代理拦截试用期 License Info 弹窗（窗口从未显示，无白框闪烁）
- 通过 `base.user.css` 隐藏主窗口未激活角标
- 不改 `app.asar`，不影响正常编辑/导出
- 新增「旧备份清理…」功能，清理旧版本备份与旧版破解残留
- 备份保存在脚本同目录 `backup\`（已加入 `.gitignore`）
