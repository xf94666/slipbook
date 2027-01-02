# 数据库 v8 重构方案（基础表 + 扩展表）

> 状态：已完成（已合入 `refactor/structure`，待用户授权合并/发布）
> 更新：2027-01-02
> 关联需求：结构重构（无独立 `#n`，影响现有条目/资料/模板/备份导入）
> 分支 / PR：`refactor/structure`

## 目标

- 以后加功能尽量只新增扩展表或 `app_meta` key，不再改 `documents` 等基础表列，避免每次都要导出/导入。
- 去掉 v7 的历史包袱：分类/标签双轨（分类表 + 行内 JSON）、资料双份（`files` + `entries` 影子 `file_<id>`）、`entries` 宽表（正文 + `history` JSON + `linked_file_ids`）、时间戳存本地 ISO 文本、`_createSchema`/`_upgradeSchema` 两套 DDL、无外键。

## 表结构（`schemaVersion = 8`）

| 层 | 表 | 说明 |
| --- | --- | --- |
| 基础表 | `documents` | 统一笔记（`kind='note'`）与资料（`kind='file'`）：`id/title/category_id/content_hash/in_stream/pinned/created_at/updated_at/trashed_at`（毫秒整数） |
| 基础表 | `doc_bodies` | `doc_id` → `body`，正文单独存，列表查询不拖大字段 |
| 结构表 | `categories` | `id/name UNIQUE/created_at` |
| 结构表 | `tags` | `id/name UNIQUE/created_at/standalone`（保留旧 `listTags` 的空标签语义） |
| 关联表 | `doc_tags` / `template_tags` | `(owner_id, tag_id, position)`，保留标签顺序 |
| 扩展表 | `doc_attachment` | 资料原件 1:1：`doc_id/ext/size/stored_name/sha256` |
| 扩展表 | `doc_revisions` | 编辑历史 1:N：`doc_id/at/delta/size/first` |
| 扩展表 | `legacy_file_links` | 旧 `linkedFileIds`：`doc_id/file_id/position`；`file_id` 不设外键，保留缺失 id（如 `'gone'`） |
| 扩展表 | `templates` | 模板：`category_id` 关联分类，标签走 `template_tags` |
| 系统表 | `app_meta` | KV 杂项状态 |
| 系统表 | `schema_migrations` | 已执行迁移登记 |

约定：

- 时间统一 UTC 毫秒 `INTEGER`；迁移时旧 ISO 文本用 `legacyDateToMs` 换算。
- `content_hash` 只由标题+正文+分类+排序标签+附件 `sha256` 计算，扩展表字段默认不进指纹。
- 所有 upsert 用 `INSERT ... ON CONFLICT DO UPDATE`，不用 `ConflictAlgorithm.replace`（避免 REPLACE 触发级联删除子表）。
- `onConfigure` 开启 `PRAGMA foreign_keys = ON`，删除笔记/资料靠子表 `ON DELETE CASCADE` 级联。
- `documents.trashed_at` 对资料文档表示「时间轴条目进回收站」，`FileRepository.listFiles` 不按它过滤；`in_stream` 表示时间轴是否有 `file_<id>` 条目。

## 迁移

- 新库 `0→8` 与旧库 `old→8` 共用 `_migrate` 链：`1..7` 复刻旧版 DDL（供旧版本历史库升级），`8` 执行 v8 迁移并登记 `schema_migrations`。
- v8 在事务内：旧表 `rename` 为 `_v7_*` → 删旧索引 → 建新表 → 搬数据 → drop `_v7_*` → `PRAGMA foreign_key_check`。
- 搬数据：`files` 行与同名 `file_<id>` 影子条目合并为 `kind='file'` 文档（影子字段优先，`in_stream=1`；没有影子的资料 `in_stream=0`）；旧分类表 ∪ 各表分类名；旧 `tags` 表记 `standalone=1`、条目/资料/模板标签名记 0；`history` 展开进 `doc_revisions`；`linkedFileIds` 进 `legacy_file_links`；模板进新 `templates` + `template_tags`。

## 仓库实现

- `EntryRepository`/`FileRepository`/`TemplateRepository` 接口与 `Entry`/`LibraryFile`/`EntryTemplate` 模型保持不变，只重写 `Sqlite*` 实现和 `AppDatabase`；控制器与 UI 基本不动（`LibraryFile` 增加可选 `sha256`，`FilesController` 导入时计算）。
- 资料文档对 `EntryRepository` 映射为旧视图 `Entry(id: 'file_<fileId>', linkedFileIds: [fileId])`；`saveEntry(file_<id>)` 更新对应 `kind='file'` 文档元数据并置 `in_stream=1`；`deleteEntry`/`purgeExpiredTrash` 对资料文档只清 `in_stream`（purge 同时清 `trashed_at`）。
- `renameCategory`/`deleteCategory`/`renameTag`/`deleteTag` 通过关联表同时作用于文档与模板。

## 导出/导入

- `DataExporter` 输出格式 v3：`format/schema: 3`，`data.documents` 统一列表（`kind/title/content/category/tags/linkedFileIds/pinned/inStream/createdAt/updatedAt/history/attachment`），原件放 `docs/<storedName>`，`manifest.json` 记录 `documents` 总数、file 文档数、原件数与 sha256。
- `LegacyImporter` 按 `payload['format'] == 3` 分派 v3 分支；旧 0.7.x/8.7.2 包（`records + filesCache`）仍按原逻辑导入。新导出只保证向后兼容未来版本，不做向旧版反投影。

## 验证

- 新增 `flutter_app/test/db_migration_v8_test.dart`：v7 全量数据升级、影子资料的回收站/删除语义、外键级联、分类标签改名删除同步模板。
- 更新既有测试：`entry_repository_test.dart`（回收站直接写 `documents.trashed_at` 毫秒）、`backup_verify_test.dart`（manifest 文档计数）、`entry_linked_files_test.dart`（保存多步异步的测试推进方式）。
- 必跑：`flutter analyze --no-pub`、`flutter test --no-pub`。
