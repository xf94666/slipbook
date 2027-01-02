---
name: slipbook-dev
description: SlipBook 日常开发、构建、分支、提交与发版规范；改代码、跑测试、打包 Android/Windows 或准备提交时读取。
---

# SlipBook 开发与交付规范（slipbook-dev）

## 开工顺序

0. **先读用户级 `dev-change-workflow`**（通用架构边界、授权/提交、测试验证、评审闭环）；本 Skill 只写 SlipBook 专属命令、结构与流程差异。
1. 再读本仓库 `AGENTS.md`、`docs/ai/STATE.md`、`docs/requirements.md` 相关行和本次牵涉的项目 Skill；先 `git status --short --branch` 看清分支与未提交文件。
2. 写 3–5 行范围锁：改什么 / 明确不改什么 / 验收路径 / 文件边界；用户只要求分析或“先别做”时保持只读。
3. 一个任务一个分支/worktree：从最新 `origin/main` 切出；不碰主工作区里用户的未提交文件；不擅自重置、覆盖或删除用户文件。
4. 修改前先看 `docs/ai/STATE.md` 的模块边界；跨模块结构或数据库结构变化先写方案并经用户确认。

## 当前仓库结构（2027-01-02 重构后）

- `flutter_app/`：SlipBook 客户端（Android + Windows，`name: slipbook`，包名 `com.slipbook.app`，版本见 `pubspec.yaml`）。
  - `lib/core/`：通用逻辑（Markdown 块解析 `core/markdown/markdown_blocks.dart`、schema helpers 等）。
  - `lib/data/`：SQLite v8、仓库、导入导出/备份、资料存储；模型只保留当前字段，不恢复旧 `toDbMap/fromDbMap`。
  - `lib/state/`：`SessionController` 只做账号/数据空间门面；备份、同步、导入分别在 `session_backup.dart`、`session_sync.dart`、`import_coordinator.dart`。
  - `lib/features/`：页面按功能划分；编辑页草稿/保存逻辑在 `features/editor/editor_persistence.dart`。
  - `lib/widgets/`：共享组件（如 `markdown_toc.dart`、主页/选择页共用筛选条）；不得在多个页面复制同款筛选/选择器。
- `server/server.js`：只做启动、TLS、静态资源与桌面桥；`server/app.js` 组装路由与公共中间件；接口在 `server/routes/{admin,auth,desktop,feedback,health,sync}.js`。
- `shared/http.mjs`、`shared/router.mjs`：服务端与 `auth-center/server.mjs` 共用 HTTP/路由工具，不反向依赖业务目录。
- `tests/`：13 个 Node 回归测试（`tests/*-test.mjs`）；`tools/`：管理、反馈与 `check-docs.mjs`；`docs/`：需求、状态、决策与排障。
- 旧 WebView `web/**`、`server/lib/{store,exam,docx}.js`、`tools/import.js`、旧 Web 测试脚本与 `verify-slipbook/scripts/verify.mjs` 已删除，勿再引用或恢复。

## 改动规则（高内聚、低耦合、开闭原则）

- **先找现有抽象再写新代码**：搜索是否已有同类控制器、组件、路由或仓库；共享能力抽到 `core/`、`widgets/`、`shared/`，页面/路由只做编排。
- **新功能优先加模块，不改中心文件**：新增接口放独立 route 文件并由 `server/app.js` 注册；新增页面功能拆到对应 feature；新增存储能力经 repository/迁移层，避免在巨型页面或控制器里堆分支。
- **依赖方向单向**：`features -> state -> data -> core`，`widgets/core/shared` 不导入 `features/` 或 `server/routes/`；页面不直接写 SQL；路由不塞业务实现。
- **按职责拆分**：一个类/文件同时承担备份、同步、导入、UI 等多类变化原因时拆开；抽公共组件后删除旧副本，不留两套行为。
- **数据兼容**：v8 表结构以显式迁移为准（`documents/doc_bodies/categories/tags/doc_tags/doc_attachment/doc_revisions/legacy_file_links/templates/template_tags/app_meta/schema_migrations`），不改旧迁移、不复活旧表；解析旧 JSON/异常走保护分支并 `debugPrint`，不阻断启动。
- **不顺手扩大范围**：无关旧问题记入 `docs/requirements.md` 或 `STATE.md`，不在本次夹带修复。

## 验证命令（本次新鲜输出才算数）

- 完整步骤与任务矩阵见 `.agents/skills/verify-slipbook/checklists.md`，功能→测试矩阵见 `flutter_app/TESTING.md`。
- Flutter（在 `flutter_app/` 下；脚本会自动定位仓库根 `.local/flutter-sdk/bin/flutter.bat`）：
  - 日常门禁：`pwsh -NoProfile -File scripts/verify.ps1`（依次 `flutter analyze --no-pub` 和 `flutter test --no-pub`）。
  - 定向回归：`flutter test --no-pub test/<name>_test.dart`；改行为/修 bug 先补会失败的行为测试。
- Node / 服务端：
  - 改 JS/MJS 先 `node --check <文件>`。
  - 逐个运行相关 `node tests/<name>-test.mjs`；公共鉴权/存储/同步/工具改动跑全部 13 个：`account-password`、`admin`、`auth-center-backend`、`auth-center`、`auth-center-ui-guard`、`auth-oauth`、`desktop-update`、`feedback-cli`、`feedback`、`health`、`security`、`shadow-auth`、`sync`。
- 文档 / 规范 / Skill：`node tools/check-docs.mjs`（任意 cwd 均可，必须 scanned > 0 且 0 errors），并人工核对新增命令/路径真实存在。
- 注意：`flutter test` 输出中 skipped 不算通过；未跑真机/安装包的部分在汇报中列“未验证”。

## Android 构建与安装

- 发布用原始签名 keystore（路径、别名、密码只在本机 `.local/dev-local.md`），**禁止在空 worktree 自动生成新 keystore**；证书 DN 保留 `CN=QuizBook` 是维持签名身份所需，不是改名遗漏。
- arm64 正式包：在 `flutter_app/` 下 `pwsh -NoProfile -File scripts/verify.ps1 -BuildApk`（只产 arm64-v8a 并校验 ABI/大小/SHA256）；模拟器 x86_64 另跑 `-BuildEmulator`。
- Android release 构建不要加 `--no-pub`；若 release 注册文件被 `integration_test` 污染会启动闪退，需重新生成仅含 release 插件的注册文件。
- 真机/模拟器安装统一：`pwsh -NoProfile -File flutter_app/scripts/install_android.ps1`（可带 `-Apk`、`-Serial`）；不要用文件管理器点 APK 或 `am start` 触发安装页；不要用部署网页/无头 Chrome 冒充 APK 通过。

## Windows 构建与安装包

- 构建与打包：`pwsh -NoProfile -File flutter_app/scripts/build_windows_installer.ps1`（需要 Inno Setup 6；内部会跑 `flutter build windows --release` 与 `check_windows_bundle.ps1`）。
- 打包后必须核对产物存在，并实际启动主界面冒烟（构建成功≠可运行）；检查插件注册与降级行为，参见哨兵 S-36。
- 发版改版本号时同步 `flutter_app/pubspec.yaml`、`flutter_app/windows/installer/slipbook.iss` 与 `flutter_app/scripts/build_windows_installer.ps1` 的版本/产物路径，并重新构建验证。

## 提交、分支与发版

- **授权边界**：仅用户明确要求时提交；不自动 push、合并、建 PR、打 tag 或发版。合并/发版必须再次获得明确授权。
- **提交格式**：Conventional Commits，如 `fix(editor): 修复空任务块无法进入编辑`、`refactor(server): 拆分路由与公共 HTTP 工具`；一个独立目标一个 commit，测试与相关代码尽量同一提交，文档同步可同提交或紧随其后。
- **提交前检查**：`git status`/`git diff --cached` 只含预期文件；不夹带 keystore、证书、token、密码、数据、日志、截图、构建产物或 `.local/` 内容；工作区收尾干净。
- **版本号**：三段式 SemVer（`MAJOR.MINOR.PATCH`），仅发版时升级；普通改动不升版本。日常修复/兼容改动升 PATCH，新功能升 MINOR，不兼容变更升 MAJOR。
- **文档同步**：改需求编号项同步 `docs/requirements.md`，每次改动在 `docs/ai/CHANGELOG.md` 追加一条（含验证命令与结果），架构/踩坑变化更新 `docs/ai/STATE.md`，重大且不易回退的决定补 `docs/adr/NNNN-*.md`；不再新建分散反馈/验收文档。
