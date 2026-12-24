## 改动内容

<!-- 做了什么、为什么；关联的目标清单编号（如 A3、F2）或 Issue -->

## 验证

- [ ] `bash tests/unit/run.sh` 通过（若涉及 C++/ZIP/清单）
- [ ] `python scripts/gen_payload_version.py --check` 与 `python scripts/release/bump_version.py --print` 通过
- [ ] 真机验证（设备/系统/构建类型/步骤；涉及启动、安装、退出、前后台时请附 `导出诊断` 摘要且无 `crash.log`）
- [ ] 修改补丁文件时 `patch -p1 --dry-run` 对基线通过，且补丁以 LF 行尾重新生成
- [ ] 界面/行为变化已同步 `docs/CHANGELOG.md` 与相关文档（错误码、兼容性、架构等）

## 检查清单

- [ ] 未提交签名材料、真实游戏 XAP 或任何受版权保护的文件
- [ ] 新增第三方组件已在 `THIRD-PARTY-NOTICES.md` 与 `LICENSES/` 登记
- [ ] 改动托管负载时已重新生成并提交 `PayloadVersion.ets`
