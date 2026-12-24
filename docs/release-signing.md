# 发布签名与上架准备（F5）

> 现状：仓库内 `hap/build-profile.json5` 的 `signingConfigs` 为空；本机发布验证使用的是**调试证书 + 调试 Profile 的 release 构建**（`buildMode=release`，签名仍为 debug 材料）。正式发布 Profile 与 AppGallery 上架材料需要开发者账号侧资源，本仓库只提供流程、校验与清单。

## 签名材料纪律

- 证书（`.p12`）、Profile（`.p7b`）、密码、密钥别名**永不进仓库**；CI 通过 Secrets 注入（`WPR_SIGNING_*`，release workflow 仅读取 `secrets.*`）。
- 仓库只保留 `signingConfigs: []` 占位与本文档说明；本地构建时临时注入（`scripts/release/release.sh` 通过 `WPR_SIGNING_PROFILE`/`WPR_SIGNING_CONFIG_JSON` 注入并在 `trap` 中恢复）。
- 签名材料仅存放在构建机受控目录与 GitHub Secrets；泄露即吊销并重新生成。

## Release 构建注意点

1. **Profile 类型**：调试 Profile 的 ACL 对 `prctl(0x6a6974)`（OHOS JIT 解锁）放行；**正式发布 Profile 需确认 JIT 能力仍被允许**（Mono JIT 依赖）。验证步骤：
   - 用正式 Profile 构建 `buildMode=release` 的签名 HAP；
   - 安装到一台未开开发者模式的设备（或至少不同设备），启动 Bejeweled；
   - `runtime_status.txt == RUNNING`、`game.log` 无 `JIT` 失败行、`crash.log` 为空 → JIT 正常；
   - 若被拒：在 AppGallery 应用信息中申请/说明 JIT 能力（或评估 AOT/解释器回退，属后续工作）。
2. **release 日志**：`buildMode=release` 下宿主抑制 INFO 级日志（减少开销）；排查问题使用 debug 包或导出诊断。
3. **校验和**：每次 Release 同时上传 `*.sha256`；`docs/release-checklist.md` 要求把 HAP 的 SHA-256 与签名证书指纹写入 Release 说明。
4. **版本一致性**：`About` 页（`BuildInfo.ets`）/ `app.json5` / git tag / Release 四处一致（`release.yml` 校验 tag 与 `app.json5`）。

## 发布说明模板（Release notes）

```
WPR for HarmonyOS vX.Y.Z
- 版本：X.Y.Z（versionCode NNNNNNN）
- 运行时负载：p-xxxxxxxxxxxxxxxx（N 个文件）
- 提交：<git commit>
- 签名证书指纹（SHA-256）：<cert fingerprint>
- HAP SHA-256：<sha256>
- 校验：hdc install -r wpr-harmony-signed.hap && 对照 SHA-256
- 变更：见 docs/CHANGELOG.md
- 权限：仅 ohos.permission.VIBRATE（游戏触感反馈）；无网络权限
- 数据与隐私：不联网、不收集数据、诊断日志仅本地，导出需用户主动操作
- 第三方许可：见 THIRD-PARTY-NOTICES.md 与 LICENSES/（FFmpeg LGPL-2.1+ 重链接脚本 native/relink-ffmpeg.sh）
```

## AppGallery 上架材料清单

| 材料 | 说明 | 状态 |
|---|---|---|
| 应用名称 / 简介 / 详细描述 | 说明是 WP7/8 XNA 游戏运行器，不内置游戏，用户自行导入已购/已解密 XAP | 文案见 README，提交时按 AppGallery 字段拆分 |
| 应用图标 / 截图 | `docs/screenshots/`（主菜单、游戏画面、模式选择）+ 新 UI 截图 | 已有 3 张，可补充关于/存储/成就截图 |
| 隐私标签 | 不收集个人信息、不联网、无第三方 SDK（仅本地运行的第三方运行时库）；权限仅振动 | 本文档 + README「权限与隐私」 |
| 软件著作权 / 资质 | 自有代码 MIT；第三方许可见 NOTICES；若上架需要软著请自行申请 | 待办（账号侧） |
| JIT 能力说明 | Mono 6.12 JIT 用于运行用户导入的 .NET/XNA 游戏程序集；`prctl(0x6a6974)` 解锁本进程 JIT | 本文档「Release 构建注意点 1」 |
| 测试账号 / 演示视频 | 无需账号；演示视频建议展示导入自建 testgame（不含第三方游戏本体） | 待办（账号侧） |

## 当前限制（如实声明）

- 未在本仓库内完成正式 Profile 的 JIT 验证（需要正式发布证书与 Profile，属账号侧资源）；流程与验收步骤如上，取得材料后按步骤执行并在 `docs/release-checklist.md` 记录结果。
- 上架区域/类目、软著与商店审核要求以 AppGallery 官方最新要求为准。
