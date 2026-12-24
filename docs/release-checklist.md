# 发版清单（G6）

本清单描述一次正式发版（v0.2.0 / v0.3.0 / v1.0.0）的完整步骤，验收标准是 **About 页 / `app.json5` / git tag / GitHub Release 四处版本一致**。

1. **确认待发布内容**
   - `WPR-完善目标清单.md` 中本批次目标项均已 ✅；
   - `docs/CHANGELOG.md` 已写入本版本条目；
   - 无未提交改动：`git status` 干净。
2. **更新负载版本（B2）**
   - 若改动了 `hap/entry/src/main/resources/rawfile/wpr_runtime/` 任一文件：
     `python3 scripts/gen_payload_version.py`（生成 `service/PayloadVersion.ets`）；
   - 校验：`python3 scripts/gen_payload_version.py --check` 通过。
3. **提升版本号（G6）**
   - `python3 scripts/release/bump_version.py 0.2.0`
   - 同步更新 `app.json5` 的 `versionName` / `versionCode` 与 `common/BuildInfo.ets`（版本、提交、构建时间）。
4. **单测**
   - `bash tests/unit/run.sh`：XAP 校验夹具 31/31 + ZIP 安全断言全部通过。
5. **构建发布 HAP**
   - 准备签名配置 JSON（`WPR_SIGNING_PROFILE` 指向，含 `signingConfigs`，材料不入库）；
   - `scripts/release/release.sh 0.2.0`（构建 release 签名包、写 `dist/` 与 SHA-256、commit/tag/push、创建 Release 草稿）。
   - 发布仓 `hap/build-profile.json5` 必须保持 `signingConfigs: []`。
6. **真机冒烟**
   - 安装：`hdc install -r dist/wpr-harmony-v0.2.0.hap`；
   - 设备端冒烟：`python3 scripts/e2e/smoke_device.py`（启动→点启动→RUNNING→退出回归→前后台切换）；
   - 确认 About 页版本与 tag 一致、无 `crash.log`。
7. **发布**
   - 补全 Release 说明（校验和、证书指纹、已知问题、升级说明）；
   - 取消草稿并发布。
8. **回写记忆与文档**
   - 更新 `WPR-HarmonyOS-移植计划书.md` §13 与 `README.md` 的下载区/SHA-256。
