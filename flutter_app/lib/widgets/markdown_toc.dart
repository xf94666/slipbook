import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/markdown/markdown_blocks.dart';
import '../core/theme/app_theme.dart';

typedef MarkdownTocTap =
    void Function(MarkdownHeading heading, {required bool closeDrawer});

/// 详情页与编辑页共用的 Markdown 目录列表；通过 keyPrefix 保持各自测试 key 不变。
class MarkdownTocItems extends StatelessWidget {
  const MarkdownTocItems({
    super.key,
    required this.headings,
    required this.inDrawer,
    required this.keyPrefix,
    required this.onTap,
    this.activeBlock,
    this.highlightActive = false,
  });

  final List<MarkdownHeading> headings;
  final bool inDrawer;
  final String keyPrefix;
  final MarkdownTocTap onTap;
  final int? activeBlock;
  final bool highlightActive;

  @override
  Widget build(BuildContext context) {
    final active = activeBlock ?? headings.first.blockIndex;
    return ListView.builder(
      key: ValueKey('$keyPrefix-list-${inDrawer ? 'drawer' : 'rail'}'),
      primary: false,
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: headings.length,
      itemBuilder: (context, index) {
        final heading = headings[index];
        final indent = (heading.level - 1).clamp(0, 5).toDouble() * 14;
        final label = heading.text.trim().isEmpty ? '（无标题）' : heading.text;
        final isActive = highlightActive && heading.blockIndex == active;
        final text = Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: heading.level <= 2 ? 13 : 12,
            fontWeight: heading.level <= 2 || isActive
                ? FontWeight.w600
                : FontWeight.w400,
            color: isActive ? AppColors.accentDeep : AppColors.ink2,
          ),
        );
        return InkWell(
          key: ValueKey('$keyPrefix-item:$index'),
          onTap: () => onTap(heading, closeDrawer: inDrawer),
          child: highlightActive
              ? Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  color: isActive ? AppColors.accentSoft : null,
                  padding: EdgeInsets.fromLTRB(16 + indent, 12, 16, 12),
                  child: text,
                )
              : Padding(
                  padding: EdgeInsets.fromLTRB(16 + indent, 9, 16, 9),
                  child: text,
                ),
        );
      },
    );
  }
}

class MarkdownTocDrawer extends StatelessWidget {
  const MarkdownTocDrawer({
    super.key,
    required this.headings,
    required this.keyPrefix,
    required this.drawerKey,
    required this.closeKey,
    required this.onClose,
    required this.onTap,
    this.activeBlock,
    this.highlightActive = false,
  });

  final List<MarkdownHeading> headings;
  final String keyPrefix;
  final Key drawerKey;
  final Key closeKey;
  final VoidCallback onClose;
  final MarkdownTocTap onTap;
  final int? activeBlock;
  final bool highlightActive;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    return Drawer(
      key: drawerKey,
      width: math.min(320, screenWidth * 0.82),
      backgroundColor: AppColors.card,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
              child: Row(
                children: [
                  Icon(Icons.toc, size: 18, color: AppColors.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '目录 · ${headings.length}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                  IconButton(
                    key: closeKey,
                    tooltip: '关闭目录',
                    onPressed: onClose,
                    icon: const Icon(Icons.close, size: 19),
                    color: AppColors.muted,
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: MarkdownTocItems(
                headings: headings,
                inDrawer: true,
                keyPrefix: keyPrefix,
                activeBlock: activeBlock,
                highlightActive: highlightActive,
                onTap: onTap,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MarkdownTocRail extends StatelessWidget {
  const MarkdownTocRail({
    super.key,
    required this.headings,
    required this.keyPrefix,
    required this.onTap,
    this.activeBlock,
    this.highlightActive = false,
    this.onCollapse,
    this.collapseKey,
  });

  final List<MarkdownHeading> headings;
  final String keyPrefix;
  final MarkdownTocTap onTap;
  final int? activeBlock;
  final bool highlightActive;
  final VoidCallback? onCollapse;
  final Key? collapseKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('$keyPrefix-rail'),
      width: 232,
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border(left: BorderSide(color: AppColors.line)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: onCollapse == null
                  ? const EdgeInsets.fromLTRB(16, 16, 16, 10)
                  : const EdgeInsets.fromLTRB(16, 10, 4, 6),
              child: Row(
                children: [
                  Icon(Icons.toc, size: 17, color: AppColors.accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '目录 · ${headings.length}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                  if (onCollapse != null)
                    IconButton(
                      key: collapseKey,
                      tooltip: '收起目录',
                      onPressed: onCollapse,
                      icon: const Icon(Icons.chevron_right, size: 19),
                      color: AppColors.muted,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: MarkdownTocItems(
                headings: headings,
                inDrawer: false,
                keyPrefix: keyPrefix,
                activeBlock: activeBlock,
                highlightActive: highlightActive,
                onTap: onTap,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
