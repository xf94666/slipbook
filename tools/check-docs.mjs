#!/usr/bin/env node
// SlipBook 文档与规范自检：从脚本自身位置定位仓库根，任意 cwd 运行结果一致。
// 检查：必需文档、Skill frontmatter、requirements 主表结构/状态、plans 状态字段、
// 相对链接、连续重复行、旧 Web/旧品牌/旧路径残留、未批准的永久 skip 测试。
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const errors = [];
const warnings = [];

const checkFiles = [
  'AGENTS.md',
  'README.md',
  'docs/requirements.md',
  'docs/ai/STATE.md',
  'docs/ai/CHANGELOG.md',
  'docs/command-failure-playbook.md',
  'docs/plans/_template.md',
  'docs/adr/README.md',
  'docs/adr/0000-template.md',
  'flutter_app/TESTING.md',
  '.agents/skills/slipbook-dev/SKILL.md',
  '.agents/skills/feature-delivery/SKILL.md',
  '.agents/skills/verify-slipbook/SKILL.md',
  '.agents/skills/verify-slipbook/checklists.md',
];

for (const rel of checkFiles) {
  if (!fs.existsSync(path.join(root, rel))) {
    errors.push(`${rel}: missing required document`);
  }
}

const skipDirs = new Set([
  '.git', 'node_modules', '.local', 'build', 'dist', '.dart_tool', '.idea',
  'ephemeral', 'vendor', '.gradle', 'DerivedData',
]);

function walk(dir, filter) {
  const out = [];
  if (!fs.existsSync(dir)) return out;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      if (skipDirs.has(entry.name)) continue;
      out.push(...walk(full, filter));
    } else if (entry.isFile() && filter(full)) {
      out.push(path.relative(root, full).replaceAll('\\', '/'));
    }
  }
  return out;
}

const allFiles = walk(root, (f) => f.endsWith('.md'));
if (allFiles.length === 0) {
  errors.push('no markdown files scanned — check repository root resolution');
}

// 旧 WebView / 旧仓库时代残留（历史记录文件除外；明确写“已删除/停用/历史”的行允许）
const stalePatterns = [
  { regex: /(?:^|[^a-zA-Z])web\/(?:js|css|\*\*)/, label: 'old WebView path web/**' },
  { regex: /\bqb\.(?:auth|local\.v1)\b/, label: 'old localStorage key qb.*' },
  { regex: /verify-quizbook|scripts\/verify\.mjs/, label: 'deleted verify harness' },
  { regex: /com\.quizbook\.shijian|android\/version\.txt/, label: 'old Android identity/version file' },
  { regex: /preview-mobile|ui-test-local|lan-ui-test|auth-restore-test|version-consistency-test\.mjs/, label: 'deleted old web test name' },
  { regex: /\.github\/workflows\/ci\.yml/, label: 'nonexistent CI workflow reference' },
  { regex: /fix\/entry-picker-filter-20270101/, label: 'stale feature branch name' },
];

const legacyAllowRe = /旧名|旧版|历史|保留|不改|已删除|已停用|不再|停用|归档|勿再|deprecated|legacy|CN=QuizBook|原 `CN=QuizBook`/i;
const historyOnlyRe = /^(docs\/ai\/CHANGELOG\.md|docs\/adr\/\d)/;

for (const rel of allFiles) {
  const abs = path.join(root, rel);
  const content = fs.readFileSync(abs, 'utf8');
  const lines = content.split(/\r?\n/);

  // 1. 项目内 Skill 必须有 YAML frontmatter
  if (rel.startsWith('.agents/skills/') && rel.endsWith('/SKILL.md')) {
    const fm = content.match(/^---\r?\n([\s\S]*?)\r?\n---/);
    if (!fm) {
      errors.push(`${rel}: missing YAML frontmatter`);
    } else {
      if (!/^name:\s*\S+/m.test(fm[1])) errors.push(`${rel}: frontmatter missing name`);
      if (!/^description:\s*\S+/m.test(fm[1])) errors.push(`${rel}: frontmatter missing description`);
    }
  }

  // 2. requirements 主表：固定 6 列，状态只用固定符号
  if (rel === 'docs/requirements.md') {
    const headerRe = /\|\s*编号\s*\|\s*级别\s*\|\s*问题\s*\|\s*状态\s*\|\s*当前落点\s*\|\s*下一步 \/ 验证\s*\|/;
    if (!headerRe.test(content)) {
      errors.push(`${rel}: main status table header must be 6 columns: 编号 | 级别 | 问题 | 状态 | 当前落点 | 下一步 / 验证`);
    }
    const allowed = ['✅', '🧪', '🚧', '⬜', '➖'];
    let inTable = false;
    lines.forEach((line, idx) => {
      if (/^\|\s*编号\s*\|/.test(line)) {
        inTable = true;
        return;
      }
      if (inTable) {
        if (!line.startsWith('|')) {
          inTable = false;
          return;
        }
        const cells = line.split('|').map((s) => s.trim()).filter(Boolean);
        if (cells.length >= 6 && !cells.every((c) => /^-{2,}$/.test(c))) {
          const hit = allowed.find((s) => cells[3].includes(s));
          if (!hit) {
            errors.push(`${rel}:${idx + 1}: status must use ✅/🧪/🚧/⬜/➖`);
          }
        }
      }
    });
  }

  // 3. docs/plans 下的实际计划必须有状态字段
  if (/^docs\/plans\/.+\.md$/.test(rel) && !rel.endsWith('_template.md')) {
    if (!/状态[：:]/.test(content)) errors.push(`${rel}: plan missing 状态 field`);
  }

  // 4. 旧路径/旧品牌残留 + 连续重复行
  let prev = null;
  lines.forEach((line, idx) => {
    const lineNo = idx + 1;
    const trimmed = line.trim();
    if (!historyOnlyRe.test(rel) && !legacyAllowRe.test(line)) {
      for (const p of stalePatterns) {
        if (p.regex.test(line)) errors.push(`${rel}:${lineNo}: contains ${p.label}`);
      }
      // 旧品牌只约束面向当前开发的规范入口（历史说明文件不拦）
      const activeBrandFiles =
        rel === 'AGENTS.md' ||
        rel === 'flutter_app/TESTING.md' ||
        (rel.startsWith('.agents/skills/') && !rel.startsWith('.agents/skills/verify-slipbook/checklists.md'));
      if (activeBrandFiles && /QuizBook|拾笺/.test(line) && !/CN=QuizBook/.test(line)) {
        errors.push(`${rel}:${lineNo}: stale old brand name`);
      }
    }
    if (trimmed.length >= 25 && trimmed === prev && !trimmed.startsWith('|')) {
      warnings.push(`${rel}:${lineNo}: consecutive duplicate line`);
    }
    prev = trimmed.length > 0 ? trimmed : null;
  });

  // 5. 相对 Markdown 链接断链检查
  const linkRe = /\[[^\]]+\]\(([^)#]+)(?:#[^)]+)?\)/g;
  for (const m of content.matchAll(linkRe)) {
    const target = m[1].trim();
    if (/^[a-z][a-z0-9+.-]*:/i.test(target) || target.startsWith('#')) continue;
    if (target.includes('{{') || target.includes('<')) continue;
    const resolved = path.resolve(path.dirname(abs), target);
    if (!fs.existsSync(resolved)) errors.push(`${rel}: broken relative link -> ${target}`);
  }
}

// 6. 测试文件：未批准的永久 skip 扫描
const skipPatterns = [
  /\bskip\s*:\s*true\b/,
  /\b(?:test|testWidgets|group|it|describe)\.skip\s*\(/,
  /@pytest\.mark\.skip\b/,
  /@unittest\.skip\b/,
  /\bskipTest\s*\(/,
  /\bt\.Skip\s*\(/,
];
const testExts = new Set(['.dart', '.js', '.mjs', '.ts', '.py']);
let scannedTests = 0;
for (const dir of ['tests', 'flutter_app/test']) {
  const files = walk(path.join(root, dir), (f) => testExts.has(path.extname(f)));
  for (const rel of files) {
    scannedTests += 1;
    const lines = fs.readFileSync(path.join(root, rel), 'utf8').split(/\r?\n/);
    lines.forEach((line, idx) => {
      if (!skipPatterns.some((re) => re.test(line))) return;
      const prev = idx > 0 ? lines[idx - 1] : '';
      if (/skip-approved\s*[：:]\s*.+/.test(line) || /skip-approved\s*[：:]\s*.+/.test(prev)) return;
      errors.push(
        `${rel}:${idx + 1}: unapproved skipped test — 修好可运行、补等价覆盖，或在该行/上一行标注 "skip-approved: 原因+替代验证+清理期限"`,
      );
    });
  }
}
if (scannedTests === 0) errors.push('no test files scanned — check test directories');

console.log(`check-docs: scanned ${allFiles.length} markdown files, ${scannedTests} test files`);
for (const w of warnings) console.warn(`WARN: ${w}`);
for (const e of errors) console.error(`ERROR: ${e}`);

if (errors.length > 0) {
  console.error(`check-docs: FAILED (${errors.length} errors, ${warnings.length} warnings)`);
  process.exit(1);
}
console.log(`check-docs: PASSED (0 errors, ${warnings.length} warnings)`);
