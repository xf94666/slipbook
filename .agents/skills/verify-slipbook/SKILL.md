---
name: verify-slipbook
description: SlipBook 改动验证与回归清单入口；改代码、测试、构建脚本、文档或准备交付时读取，按任务类型确定必测项、真实验证与回归哨兵。
---

# SlipBook 验证入口（verify-slipbook）

本目录管“这类改动必须测什么、怎么留证据、老问题怎么防复发”；通用测试分层、禁止 skip、评审与返工闭环先读用户级 `dev-change-workflow`：

- 任务类型 → 必测矩阵、回归哨兵、新问题回写、收工汇报模板：见 [checklists.md](./checklists.md)。
- Flutter 命令、测试分层、功能→测试矩阵与真机边界：见 [`flutter_app/TESTING.md`](../../../flutter_app/TESTING.md)。
- 日常开发/构建/发版命令：见 [`slipbook-dev/SKILL.md`](../slipbook-dev/SKILL.md)。
- 命令失败与环境坑：见 [`docs/command-failure-playbook.md`](../../../docs/command-failure-playbook.md)。

## 当前验证体系（2027-01-02 重构后）

- **Flutter**：`cd flutter_app` 后跑 `pwsh -NoProfile -File scripts/verify.ps1`（`flutter analyze --no-pub` + `flutter test --no-pub`）；按需加 `-BuildApk`、`-BuildEmulator`、`-BuildWindows`。定向用 `flutter test --no-pub test/<file>_test.dart`。
- **Node / 服务端**：改 `server/`、`shared/`、`auth-center/`、`tools/`、`tests/` 先 `node --check`，再跑相关 `node tests/<name>-test.mjs`；公共鉴权/存储/同步/工具改动跑全部 13 个测试。
- **Android**：arm64 发布包用原始签名构建并通过 `verify.ps1 -BuildApk` 的 ABI 断言；真机/模拟器安装统一 `pwsh -NoProfile -File flutter_app/scripts/install_android.ps1`，核对启动无崩溃。
- **Windows**：`pwsh -NoProfile -File flutter_app/scripts/build_windows_installer.ps1` 会构建 release、跑 `check_windows_bundle.ps1` 并编译 Inno Setup；打包后实际启动主界面冒烟。
- **文档 / 规范 / Skill**：`node tools/check-docs.mjs`（任意 cwd，必须 scanned > 0、0 errors）；修改的命令/路径逐条核实存在。
- 旧 WebView `web/**` 相关页面驱动脚本（原 `verify-slipbook/scripts/verify.mjs`、`features/*.md` 旧配方）已随旧版删除，勿再引用或恢复；旧哨兵 S-01~S-20 停用、编号不复用。

## 铁律

- 只认**本次实际运行的新鲜输出**；没跑过写“未验证”，skipped / 部分覆盖不算通过。
- 修 bug 先写会失败的复现用例；改行为补真实行为断言，不写静态匹配/占位断言。
- 验收优先级：真机/实机 > 模拟器 > 宿主测试；模拟器/宿主测试在汇报里写清设备类型，不冒充真机。
- 同一问题第二次出现，按 `checklists.md` §4 写回哨兵、测试矩阵或 `STATE.md`，不靠口头记忆。
- 未获用户明确授权不提交/推送/合并/发版；验证过程不修改真实用户数据，使用临时目录/假仓库/测试实例。
