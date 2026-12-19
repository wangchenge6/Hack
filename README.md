# Hack

个人补丁工具集合。

## 下载

| 工具 | 当前版本 | 支持的应用版本 | 下载 | 发布页 |
|---|---|---|---|---|
| Antigravity-Patch-CN | 2.42.0 | Antigravity 2.40.0 ～ 2.42.0（Windows x64） | [Antigravity-Patch-CN.zip](https://github.com/wangchenge6/Hack/releases/download/Antigravity-Patch-CN-v2.42.0/Antigravity-Patch-CN.zip) | [发布页](https://github.com/wangchenge6/Hack/releases/tag/Antigravity-Patch-CN-v2.42.0) |
| Typora-Patch | 1.14.15 | Typora 1.14.10 ～ 1.14.15（Windows x64） | [Typora-Patch.zip](https://github.com/wangchenge6/Hack/releases/download/Typora-Patch-v1.14.15/Typora-Patch.zip) | [发布页](https://github.com/wangchenge6/Hack/releases/tag/Typora-Patch-v1.14.15) |

全部发布记录：[Releases](https://github.com/wangchenge6/Hack/releases)

## 历史版本（永久保留）

发布新版本时只**新增**对应工具的新 Tag/Release，不删除旧版本；旧版本仍可下载：

- Antigravity-Patch-CN
  - [v2.42.0（当前）](https://github.com/wangchenge6/Hack/releases/tag/Antigravity-Patch-CN-v2.42.0) · [下载](https://github.com/wangchenge6/Hack/releases/download/Antigravity-Patch-CN-v2.42.0/Antigravity-Patch-CN.zip)
  - [v2.41.3（历史）](https://github.com/wangchenge6/Hack/releases/tag/Antigravity-Patch-CN-v2.41.3) · [下载](https://github.com/wangchenge6/Hack/releases/download/Antigravity-Patch-CN-v2.41.3/Antigravity-Patch-CN.zip)
- Typora-Patch
  - [v1.14.15（当前）](https://github.com/wangchenge6/Hack/releases/tag/Typora-Patch-v1.14.15) · [下载](https://github.com/wangchenge6/Hack/releases/download/Typora-Patch-v1.14.15/Typora-Patch.zip)

## 工具说明

- [Antigravity-Patch-CN](Antigravity-Patch-CN/) — Google Antigravity 区域资格补丁：`ineligible → inexigible`，不限版本、自动定位安装目录，支持还原与旧备份清理
- [Typora-Patch](Typora-Patch/) — Typora 去弹窗补丁：拦截试用期 License Info 弹窗（无白框闪烁）+ 隐藏未激活角标，不改 `app.asar`，支持还原与旧备份清理

## 版本管理

两个工具**各自独立版本**，互不影响；某个工具更新时只发该工具的新版本：

- 版本号规则：**版本号 = 当前支持的最新应用版本**（各目录 `VERSION` 文件）；更新记录见各目录 `CHANGELOG.md`
  - Antigravity-Patch-CN 当前支持到 Antigravity 2.42.0 → 版本号 `2.42.0`
  - Typora-Patch 当前支持到 Typora 1.14.15 → 版本号 `1.14.15`
- Tag 格式：`<工具目录名>-v<版本>`，例如：
  - `Antigravity-Patch-CN-v2.42.0`
  - `Typora-Patch-v1.14.15`
- Release：每个 Tag 对应一个独立 Release，只包含该工具的 zip 压缩包；更新一个工具不会改动另一个工具的既有 Release，另一个工具继续使用原版本
- 下载链接：主页表格中的链接精确指向各工具当前版本的 Release 附件；某工具发布新版本时同步更新该工具对应的版本号与链接即可（流程见 [RELEASE.md](RELEASE.md)）
- **历史版本：旧 Tag / Release / 附件永久保留，发布新版本时只新增、不删除**
