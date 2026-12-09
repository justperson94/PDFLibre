import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../../l10n/strings.dart';
import '../../theme/app_theme.dart';

class ViewerToolbar extends StatelessWidget {
  const ViewerToolbar({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.onFitWidth,
    required this.onActualSize,
    required this.onFitHeight,
    required this.onPrev,
    required this.onNext,
  });

  final int currentPage;
  final int totalPages;
  final VoidCallback? onFitWidth;
  final VoidCallback? onActualSize;
  final VoidCallback? onFitHeight;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.colors;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingLg),
      decoration: BoxDecoration(
        color: c.surfacePrimary,
        border: Border(bottom: BorderSide(color: c.borderSubtle, width: 1)),
      ),
      child: Row(
        children: [
          // Page navigation
          IconButton(
            onPressed: onPrev,
            icon: Icon(
              LucideIcons.chevronLeft,
              size: 16,
              semanticLabel: s.prevPage,
            ),
            color: c.foregroundSecondary,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            tooltip: s.prevPage,
          ),
          Text(
            s.pageOf(currentPage, totalPages),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: c.foregroundPrimary,
            ),
          ),
          IconButton(
            onPressed: onNext,
            icon: Icon(
              LucideIcons.chevronRight,
              size: 16,
              semanticLabel: s.nextPage,
            ),
            color: c.foregroundSecondary,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            tooltip: s.nextPage,
          ),

          const Spacer(),

          // Fit width / Actual size / Fit height
          IconButton(
            onPressed: onFitWidth,
            icon: Icon(
              LucideIcons.moveHorizontal,
              size: 16,
              semanticLabel: s.fitWidth,
            ),
            color: c.accentPrimary,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            tooltip: s.fitWidth,
          ),
          IconButton(
            onPressed: onActualSize,
            icon: Icon(
              LucideIcons.maximize,
              size: 16,
              semanticLabel: s.actualSize,
            ),
            color: c.accentPrimary,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            tooltip: s.actualSize,
          ),
          IconButton(
            onPressed: onFitHeight,
            icon: Icon(
              LucideIcons.moveVertical,
              size: 16,
              semanticLabel: s.fitHeight,
            ),
            color: c.accentPrimary,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            tooltip: s.fitHeight,
          ),
        ],
      ),
    );
  }
}
