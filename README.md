# Hack

个人补丁工具集合。

## 下载最新版本

直接下载最新 Release 中对应的压缩包（链接始终指向最新版本）：

- [Antigravity-Patch-CN.zip](https://github.com/wangchenge6/Hack/releases/latest/download/Antigravity-Patch-CN.zip) — Google Antigravity 区域资格补丁（支持 **Antigravity 2.40.0 ～ 2.41.3**）
- [Typora-Patch.zip](https://github.com/wangchenge6/Hack/releases/latest/download/Typora-Patch.zip) — Typora 去弹窗补丁（支持 **Typora 1.14.10 ～ 1.14.15**）

完整发布记录：[Releases](https://github.com/wangchenge6/Hack/releases)

## 目录与当前版本

| 工具 | 目录 | 当前版本 | 支持的应用版本 |
|---|---|---|---|
| Antigravity-Patch-CN | [Antigravity-Patch-CN/](Antigravity-Patch-CN/) | 1.0.0 | Antigravity 2.40.0 ～ 2.41.3（Windows x64） |
| Typora-Patch | [Typora-Patch/](Typora-Patch/) | 1.0.0 | Typora 1.14.10 ～ 1.14.15（Windows x64） |

- [Antigravity-Patch-CN](Antigravity-Patch-CN/)：`ineligible → inexigible`，不限版本、自动定位安装目录，支持还原与旧备份清理
- [Typora-Patch](Typora-Patch/)：拦截试用期 License Info 弹窗（无白框闪烁）+ 隐藏未激活角标，不改 `app.asar`，支持还原与旧备份清理

## 独立更新说明

两个工具各自维护版本号（见各目录下的 `VERSION` 文件），互不影响：

- 任一工具更新时，只更新该目录与它的 `VERSION` 版本号，然后发布新的合并 Release（如 `v1.0.1`）；未更新的工具保持原内容一起打进 Release 即可。
- 本页及 Release 中的下载链接使用 `/releases/latest/download/<包名>`，始终自动指向最新 Release 中的两个压缩包，无需改链接。
