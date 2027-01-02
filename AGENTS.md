# AGENTS.md

本仓库是 **SlipBook**：客户端在 `flutter_app/`（Flutter，Android + Windows，版本见 `flutter_app/pubspec.yaml`），配套有账号服务 `server/`（`server/app.js` + `server/routes/*`）、账号中心 `auth-center/`、公共 HTTP 工具 `shared/`、回归测试 `tests/` 与脚本 `tools/`。

> **每次开工先读用户级 `dev-change-workflow`**（通用架构边界、Git 提交/版本、测试验证、评审与返工规范）；本文件与项目 Skills 只补 SlipBook 专属路由、命令和红线。

## 按任务按需阅读（不要全量盲读）

| 任务类型 | 先读 |
| --- | --- |
| **开始任何开发 / 重构 / 提交 / 发版前（通用工程规范）** | **用户级 `dev-change-workflow/SKILL.md`（第一份先读）** |
| 日常开发、构建、分支、发版 | `.agents/skills/slipbook-dev/SKILL.md` |
| 本机路径、keystore、证书指纹、GitHub 鉴权 | `.local/dev-local.md`（不提交 Git） |
| 改动验证与回归矩阵 | `.agents/skills/verify-slipbook/checklists.md`、`flutter_app/TESTING.md` |
| 复杂新需求 / 跨模块大改造 | `.agents/skills/feature-delivery/SKILL.md` |
| 用户明确要求并行 / 多模块无依赖拆分 | `.agents/skills/fast-parallel/SKILL.md`（配合 `agent-progress-monitor`） |
| Bug、报错、异常排查 | `.agents/skills/troubleshoot/SKILL.md` |
| Shell / 构建 / ADB / Git 报错速查 | `docs/command-failure-playbook.md` |
| 需求与验收状态（唯一主表） | `docs/requirements.md` |
| 当前架构、已知坑、验证约定 | `docs/ai/STATE.md` |
| 每次改动记录 | `docs/ai/CHANGELOG.md` |
| 复杂需求方案 / 活文档 | `docs/plans/`（模板 `_template.md`） |
| 重要且不易回退的决策 | `docs/adr/`（模板 `0000-template.md`） |

## 硬性红线

- **先分析、再确认、后动手**：用户说“只看 / 分析 / 先别做”时严格只读；修改、提交、删除前说明会改什么、影响什么，得到明确执行指令再做。
- **不擅自提交/推送/合并/发版**：提交仅在用户明确要求时；未经明确授权不 push、不合并 PR、不直接推送/改动 `main`、不发版、不建 PR。子代理不得操作远端。
- **隔离分支**：一个任务一个分支/worktree，从最新 `origin/main` 切出；不顺手改无关文件；不碰主工作区里用户的未提交文件。
- **保密与干净工作区**：不提交 keystore、私钥、证书、token、密码、数据、日志、截图或构建产物；本机信息只放 `.local/`。
- **改动范围锁**：动手前用 3–5 行写清「改什么 / 明确不改什么 / 验收路径 / 文件边界」。
- **验证先证据**：改动后必须跑对应检查与回归；没有本次实际运行的新鲜输出，不宣称“已修复/已通过”；skipped 不算通过。
- **状态同步**：改动涉及 `#n`、`Bn`、`§4`、`模板` 时，在同一分支更新 `docs/requirements.md` 对应行，并在 `docs/ai/CHANGELOG.md` 追加一条记录；复杂改动更新 `docs/plans/`，架构/踩坑变化更新 `docs/ai/STATE.md`，重大且不易回退的决定补 `docs/adr/`。不再新建分散的反馈分析/验收文档。
- **文档自检**：收尾运行 `node tools/check-docs.mjs`（允许多个 cwd，脚本自定位仓库根；扫描 0 个 md 或必需文件缺失直接失败）。
- **提交信息**：采用 Conventional Commits：`<type>(<scope>): <中文摘要>`，常用 `feat/fix/refactor/docs/test/build/chore/perf`；一个独立目标一个提交，不夹带无关文件；破坏性变更用 `!` 或脚注 `BREAKING CHANGE:`（仅在用户要求提交时执行）。
- **Android 真机安装**：统一走 `pwsh -NoProfile -File flutter_app/scripts/install_android.ps1`（自动处理小米/HyperOS 静默安装校验与崩溃检查），不要用文件管理器或 `am start` 触发安装页。

## 模块边界与扩展原则（高内聚、低耦合）

- **后端单向分层**：`server/server.js` 只做启动/TLS/静态资源/桌面桥；`server/app.js` 组装公共中间件与路由；单个接口放 `server/routes/<领域>.js`；HTTP/路由工具放 `shared/`，不得反向依赖 `server/` 或 `auth-center/`。
- **Flutter 分层**：`lib/core/` 通用纯逻辑，`lib/data/` 仓库/存储/迁移，`lib/state/` 状态与协调器，`lib/features/` 按功能页面，`lib/widgets/` 可复用组件。通用组件（搜索/筛选、目录、选择器）只留一份，页面不得复制一套。
- **开闭与职责**：新功能优先新增独立路由/仓库/组件/策略并复用公共抽象，不改巨型中心文件；一个类/文件出现两个以上互不相关的变化原因就按职责拆分（如 `SessionController` 只做门面，备份/同步/导入各自独立）。
- **数据与兼容**：数据库结构以 v8 显式迁移为准，不改旧迁移脚本、不复活已删旧模块；公共解析/JSON 读取失败走保护分支并 `debugPrint`，不阻断启动或数据加载；旧字段只在兼容边界读取，新写入不再扩散。
- 完整现状和已踩坑见 `docs/ai/STATE.md`；动跨模块结构前补/更新 `docs/adr/`，并同步更新 `STATE.md` 的模块边界。

## 并行与流程轻量原则

- **小改动 / 单模块任务**：默认单代理完成「范围锁 → 定位或测试 → 最小修改 → 验证汇报」，不强行套用多代理编排。
- **仅当用户明确要求“并行 / 多 agent / 极速模式”** 或任务确需多模块无依赖拆分时才启用 `fast-parallel`：按「独立 worktree/分支 + 修改文件不重叠」拆分子任务；同一文件修改、共享入口/配置、有依赖步骤、合并与发版必须串行。
