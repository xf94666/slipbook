# SlipBook 任务验证清单（任务类型 → 必测矩阵 + 回归哨兵）

> 放在 `.agents/skills/verify-slipbook/checklists.md`，任何 SlipBook 改动收尾按本文件执行。
> 旧 WebView 时代的哨兵 S-01~S-20 随旧版删除已停用；编号保留不复用，现行哨兵从 S-21 起。新哨兵只追加不改号。

## 1. 每个任务都必做的固定步骤

1. **改动范围锁**：动手前 3–5 行写清「改什么 / 明确不改什么 / 验收路径 / 文件边界」。
2. **定任务类型**：按改动文件路径查 §2.1，只跑对应必测项 + 收尾全量回归（小文档改动可只跑对应文档检查）。
3. **语法/静态检查**：Flutter 用 `flutter analyze --no-pub`；JS/MJS 用 `node --check <文件>`。
4. **定向验证**：先跑与改动最相关的测试文件，再跑全量门禁；记录**本次新跑出的输出**。
5. **真实环境验证**：涉及页面、Android、Windows 打包的按类型执行并写清设备类型；未验证项写明原因。
6. **文档与规范同步**：改需求项更新 `docs/requirements.md` 对应行与 `docs/ai/CHANGELOG.md`；架构/坑更新 `STATE.md`；复杂需求更新 `plans/`；重大决定补 `adr/`；收尾跑 `node tools/check-docs.mjs`。
7. **收尾检查**：`git status`/`git diff --cached` 只含预期文件，无密钥/数据/构建产物；按 §5 汇报。

## 2. 任务类型 → 必测矩阵

### 2.1 改动路径 → 任务类型速查

| 改动路径 | 任务类型 | 必看文件 |
| --- | --- | --- |
| `*.md`、`.agents/**`、`tools/**` | A 文档 / 规范 / 工具 | §2.2 A |
| `flutter_app/lib/**`（页面/交互/样式/编辑器） | B 应用功能 / 界面 | §2.2 B + `flutter_app/TESTING.md` |
| `server/**`、`shared/**`、`auth-center/**`、`tests/**` | C 服务端 / 数据 | §2.2 C |
| `flutter_app/windows/**`、安装包/自动更新脚本 | D 桌面 / 安装包 | §2.2 D |
| `flutter_app/android/**`、原生桥接、Android 构建/安装脚本 | E 移动端原生 / 构建 | §2.2 E |
| 版本号、tag、发版、发布说明 | F 发版 / 版本号 | §2.2 F |
| 跨模块新功能 / 重构 | G 应用综合改动 | §2.2 G + 相关哨兵 |

### 2.2 各类型必测项

- **A 文档 / 规范 / 工具**：新增/修改的命令、路径、脚本名逐条核实真实存在且可执行；相对链接目标存在；`node tools/check-docs.mjs` 通过（根目录与子目录各跑一次）；`git diff --stat` 只含预期文件；需求表列数与状态符号合法；`CHANGELOG.md` 有本次记录；检查是否残留旧 Web/旧品牌/旧测试名（`check-docs` 应拦住）。
- **B 应用功能 / 界面**：`flutter analyze --no-pub` 0 issues；相关 `flutter test --no-pub test/<name>_test.dart` 通过，收尾跑全量 `flutter test --no-pub`；界面改动在可见入口/流程验证布局、文案、交互与状态；数据保存类改动验证重进/重载后仍生效，不只看提示。
- **C 服务端 / 数据**：改动文件 `node --check` 通过；跑相关 `node tests/<name>-test.mjs`；改公共鉴权/存储/同步/工具时跑全部 13 个测试（清单见 §2.3）；改回调/鉴权边界补安全回归；不写真实 token/密钥。
- **D 桌面 / 安装包**：`flutter analyze --no-pub`、相关/全量 Flutter 测试通过；`pwsh -NoProfile -File flutter_app/scripts/build_windows_installer.ps1` 通过；核对产物位于 `flutter_app/dist/<版本>/SlipBook-<版本>-Windows-Setup.exe` 并记录大小/SHA256；**实际启动主界面**冒烟，检查插件注册；仅构建成功不算通过。
- **E 移动端原生 / 构建**：用原始签名 keystore 构建（不得自动生成新 keystore）；`pwsh -NoProfile -File flutter_app/scripts/verify.ps1 -BuildApk` 输出 ABI=arm64-v8a、大小与 SHA256；需要模拟器包另跑 `-BuildEmulator`；真机/模拟器安装走 `flutter_app/scripts/install_android.ps1`，实际点击受影响原生入口并查无崩溃；只连到非目标设备时标「未验证」。
- **F 发版 / 版本号**：版本号三段式 SemVer 且仅发版时升级；核对 `flutter_app/pubspec.yaml`、`flutter_app/windows/installer/slipbook.iss`、`flutter_app/scripts/build_windows_installer.ps1` 的版本与产物路径一致；跑 Flutter 全量门禁 + 相关 Node 测试；按需重打 Android/Windows 包并冒烟；清点 `docs/requirements.md` 的「已发布但还欠复验」；发布说明按 Keep a Changelog 风格写用户可感知的「新增/变更/修复/移除/安全」，不写内部实现/提交号/本机信息；未获明确授权不 tag/不合并/不发布。
- **G 应用综合改动**：按受影响模块叠加 B/C/D/E；新模块补对应测试与哨兵；检查模块边界与依赖方向（`features -> state -> data -> core`，`shared/widgets/core` 不反向依赖 features/routes），确认没有复制已有公共组件；公共行为变化跑全量 Flutter 测试与相关 Node 测试；必要时更新架构说明/ADR。

### 2.3 服务端 / 全量 Node 回归清单（13 个）

在仓库根目录逐个串行执行，全部退出码 0：

```powershell
$tests = @(
  'account-password-test.mjs','admin-test.mjs','auth-center-backend-test.mjs',
  'auth-center-test.mjs','auth-center-ui-guard-test.mjs','auth-oauth-test.mjs',
  'desktop-update-test.mjs','feedback-cli-test.mjs','feedback-test.mjs',
  'health-test.mjs','security-test.mjs','shadow-auth-test.mjs','sync-test.mjs'
)
foreach ($t in $tests) { Write-Host "=== $t ==="; node "tests/$t"; if ($LASTEXITCODE -ne 0) { break } }
```

Flutter 全量门禁：在 `flutter_app/` 下 `pwsh -NoProfile -File scripts/verify.ps1`，观察 `Core verification passed.` 与 `VERIFY OK`。

## 3. 回归哨兵（老问题 / 易误报点，逐条复查）

| ID | 哨兵（必须成立的事实） | 怎么查 | 类型 | 历史 |
| --- | --- | --- | --- | --- |
| S-21 | 即时编辑器回车换行、连续换行、切换编辑块后仍保持焦点与输入法连接 | `test/editor_focus_test.dart`（`hasFocus`、`testTextInput.isVisible`、日志无 `clearClient/hide`） | Flutter/编辑器 | 2026-12-26 焦点修复 |
| S-22 | 表格增删行列后恰好一个单元格保持焦点且键盘仍显示；删除行/列焦点落到相邻单元格或表头；删唯一数据行落到表头 | `test/editor_focus_test.dart`、`test/live_markdown_editor_test.dart` | Flutter/表格 | 2026-12-26 焦点修复 |
| S-23 | 点击行号选中该行（不能取消已由单元格选中的行），随后删除目标正确 | `test/editor_focus_test.dart` 删除行列用例 | Flutter/表格 | 2026-12-26 焦点修复 |
| S-24 | 表格行列增删时 controller、FocusNode、GlobalKey 一起迁移，内容不串行/串列；活动编辑器重建不丢输入连接 | `test/live_markdown_editor_test.dart`、`test/editor_focus_test.dart` | Flutter/表格 | 2026-12-26 焦点修复 |
| S-25 | 编辑页连续输入合并撤销、结构操作独立成步、重做分支截断；删除表格行/列或整表后可撤销恢复 | `test/edit_history_test.dart`、`test/widget_test.dart`、`test/live_markdown_editor_test.dart` | Flutter/编辑器 | 2026-12-26 撤销实现 |
| S-26 | Android 发布默认只构建 arm64-v8a 单架构包，不含其他架构引擎/业务库；模拟器另用 x86_64 | `verify.ps1 -BuildApk` / `-BuildEmulator` 的 ABI 断言与 `dist/` 产物 | Flutter/Android | 2026-12-26 包体积优化 |
| S-27 | 导出/导入/自动备份保留 manifest 与逐项校验；自动备份 ZIP 写出完整 | `test/backup_verify_test.dart`、`test/data_exporter_test.dart`、`test/legacy_importer_test.dart` | Flutter/备份 | 2026-12-26 备份与校验 |
| S-28 | 渲染页按 Markdown 原文保真：连续空行/空格行逐个保留一行高度不折叠；空标记块不显示标记字符但留高度并可点回编辑；详情预览与编辑页渲染规则一致，原文不变 | `test/live_markdown_editor_test.dart`、`test/markdown_blocks_test.dart`、`test/markdown_view_test.dart` | Flutter/编辑器 | 2026-12-27 / B11 8.5.1 二次修复 |
| S-29 | 空任务块（`- [ ] `）文字区可点击进入编辑；空段落/空白块有最小高度可点 | `test/live_markdown_editor_test.dart` | Flutter/编辑器 | 2026-12-27 反馈 |
| S-30 | 编辑页保存保留置顶及未改字段；无改动保存不写库、不刷新 `updatedAt`、不加历史；重选同分类/标签不保存 | `test/widget_test.dart`（无改动保存不刷新更新时间与历史、编辑保存保留置顶） | Flutter/数据 | 2026-12-27 反馈 |
| S-31 | 详情页任务勾选按出现顺序写回正文，多块勾选再点可取消且不误改其他项；`MarkdownView` 不传 `onToggleTask` 时只读 | `test/markdown_view_test.dart`、`test/widget_test.dart` | Flutter/渲染 | 2026-12-27；2026-12-29 补充 |
| S-32 | 即时渲染内 Ctrl+A 交给宿主切原文模式并全选整篇（不是只选当前块） | `test/editor_focus_test.dart`、`test/widget_test.dart` | Flutter/编辑器 | 2026-12-27 反馈 |
| S-33 | 日历概览可按分类/标签筛选，本月统计与当天列表同步过滤，「全部」可清空 | `test/widget_test.dart` | Flutter/日历 | 2026-12-27 反馈 |
| S-34 | 详情/编辑页滚动锚点恢复、目录（默认收起/长目录滚动/跳转/忽略代码块与引用）、复制全文保留原文与空白、手机编辑页胶囊/工具栏布局、平板保持原样；块锚点测试覆盖用户手动滚动不被拉回 | `test/widget_test.dart`、`test/live_markdown_editor_test.dart`、`test/markdown_blocks_test.dart` | Flutter/编辑器 | 2026-12-29 B13/B14/B16/B17/B19 |
| S-35 | 详情页与编辑页顶部「原文/渲染」按钮显示当前状态（图标+文字），不显示下一步动作 | `test/widget_test.dart` | Flutter/编辑器 | 2026-12-29 反馈 |
| S-36 | Windows 发布包能启动：`data/app.so` 含 Dart 插件注册（`SharedPreferencesWindows`/`FileSelectorWindows`/`registerWith`）；插件不可用时启动降级（内存偏好 + `%APPDATA%\com.slipbook\slipbook`），不整屏失败 | `scripts/check_windows_bundle.ps1` + 实际启动 `Release\slipbook.exe`；`test/app_startup_test.dart` | Flutter/Windows/发版 | 2026-12-30 8.7.0 启动失败 |
| S-37 | 详情预览点任务勾选立即生效；保存未落盘时连续快速点多个任务不丢前一次、连点同一任务可取消，最终正文一致 | `test/widget_test.dart`（快速连续勾选、连点取消） | Flutter/详情预览 | 2026-12-30 反馈 |
| S-38 | 分享页与「插入文档」选择器复用主页同款搜索与筛选：搜索框可清空；筛选条只平铺常用分类（最多 4）+已选标签+「更多筛选」；「更多筛选」可按标签筛且不提供新建分类/标签；「全部」清空；详情/编辑页不再出现「添加资料/关联资料」入口，旧 `linkedFileIds` 保存后原样保留 | `test/widget_test.dart`、`test/entry_linked_files_test.dart` | Flutter/选择与筛选 | 2027-01-01 反馈 |
| S-39 | 文档/Skill 无旧 Web 时代路径与旧测试命令残留；必需文档齐全、Skill frontmatter 合法、链接不断、无未批准 skip；`check-docs` 从任意 cwd 运行均 scanned > 0 且通过 | `node tools/check-docs.mjs`（根目录与子目录各一次） | 文档/规范 | 2027-01-02 规范整理 |

## 4. 新问题回写规则（验证中发现的问题必须沉淀）

**触发条件**（任一命中就回写，不等用户提醒）：

- 验证中发现产品 bug，或修完 bug 需要防止复发；
- 老问题再次出现（某哨兵第二次被触发）；
- 验证路径本身的坑（误报源、环境陷阱、命令过期），导致跑错或白跑。

**回写动作**：

1. 在 §3 追加/更新 `S-xx`（只增不删；复发在「历史」补日期/次数）。
2. 能自动化的就补断言：Flutter 补 `flutter_app/test/*_test.dart`，Node 补 `tests/*-test.mjs`；只改文档不改测试视为未完成回写。
3. 新用户路径补到 `flutter_app/TESTING.md` 的「功能 → 自动化测试矩阵」，并在本文件 §2.2 对应类型补必测项。
4. 提交说明写明新增/更新的哨兵编号（如 `fix(editor): ...（S-21）`）；仍无法自动化的写清手工步骤、观察条件与 `watch` 标记。

**回写记录**（追加式）：

| 日期 | 哨兵 / 矩阵 | 来源 | 说明 |
| --- | --- | --- | --- |
| 2026-12-19 | S-01…S-20 初版建立（已随旧 WebView 版停用） | 旧版历次提交 | 编号保留不复用 |
| 2026-12-26 | S-21…S-27 | 编辑器焦点/表格/撤销/备份回归 | 增加焦点/IME 三层断言、arm64 单架构校验 |
| 2026-12-30 | S-37 | 预览页连续勾选丢失 | 乐观更新 + 排队保存，补延迟假仓库用例 |
| 2027-01-01 | S-38 | 选择器复制两套筛选 | 抽公共筛选条/弹层复用，删除重复入口 |
| 2027-01-02 | S-39、全量矩阵按 Flutter/Node 现状重写 | 旧 Web 规范过期、旧校验脚本失效 | 删除旧 Web 驱动脚本与旧配方，文档检查加 stale/表结构/skip 校验 |

## 5. 收工汇报模板（按此格式给证据）

```text
任务类型：<A–G，可多选>
已运行：<命令> → <结果：通过/失败/跳过数；Node 测试逐个列出数量>；证据：<产物路径或输出摘要>
哨兵：S-xx 通过（依据）；S-yy 未验证（原因）
未验证：<项>（原因）
文档：requirements / CHANGELOG / STATE / plan / adr 更新情况；check-docs 输出
```

规则：没有本次实际运行的新鲜输出，不写「已通过」；部分覆盖不写「全部通过」；skipped 不算通过；未驱动到的入口写「未验证」+ 原因。
