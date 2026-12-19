# 发布流程（独立版本管理）

两个工具各自维护版本，更新其中一个时不会影响另一个。

**历史版本保留：发布新版本时只新增该工具的 Tag / Release / zip，绝不删除旧的 Tag / Release / 附件；旧版本永久保留供下载。**

**版本号规则：版本号 = 当前支持的最新应用版本**
- Antigravity-Patch-CN：支持到 2.42.0 时版本号为 `2.42.0`
- Typora-Patch：支持到 1.14.15 时版本号为 `1.14.15`

## 1. 更新工具与版本号

1. 修改目标工具目录（`Antigravity-Patch-CN/` 或 `Typora-Patch/`）中的文件
2. 修改该目录的 `VERSION` 为当前支持的最新应用版本（如 Antigravity 升级支持到 `2.43.0`，则改为 `2.43.0`）
3. 在该目录的 `CHANGELOG.md` 顶部添加本次变更（版本号写新的应用版本）
4. 更新根 `README.md` 表格中该工具的「当前版本 / 下载 / 发布页」链接（只改这一行）

## 2. 提交与打标签

```powershell
git add -A
git commit -m "feat(<工具>): <变更说明>"
git push origin main
```

Tag 规则：`<工具目录名>-v<版本>`，两个工具互不冲突：

```powershell
# Antigravity-Patch-CN 发新版本时（示例：支持到 2.42.0）
git tag -a Antigravity-Patch-CN-v2.42.0 -m "Antigravity-Patch-CN v2.42.0"
git push origin Antigravity-Patch-CN-v2.42.0

# Typora-Patch 发新版本时（示例：支持到 1.14.16）
git tag -a Typora-Patch-v1.14.16 -m "Typora-Patch v1.14.16"
git push origin Typora-Patch-v1.14.16
```

## 3. 打包与发布

只打包本次更新的工具（压缩包不包含 `backup/`）：

- `Antigravity-Patch-CN.zip`：`Antigravity-Patch-CN/` 下的 `Install.ps1`、`安装.vbs`、`README.md`、`请先阅读我.txt`、`LICENSE.txt`、`release-manifest.json`、`VERSION`、`CHANGELOG.md`
- `Typora-Patch.zip`：`Typora-Patch/` 下的 `Typora-Patch.ps1`、`启动.vbs`、`说明.txt`、`VERSION`、`CHANGELOG.md`

然后在该 Tag 上创建同名 GitHub Release，附上对应的 zip 即可：

```powershell
# 示例（需 GH_TOKEN 或已登录 gh/git 凭据）
curl -X POST -H "Authorization: Bearer <TOKEN>" -H "Content-Type: application/json" `
  -d '{"tag_name":"Antigravity-Patch-CN-v2.42.0","name":"Antigravity-Patch-CN v2.42.0","body":"更新说明"}' `
  https://api.github.com/repos/wangchenge6/Hack/releases
```

上传附件后，另一个工具不需要任何操作，其最新 Release 保持原样；本工具的旧版本 Release 也保持不变。
