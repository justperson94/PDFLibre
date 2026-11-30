import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../../l10n/strings.dart';
import '../../theme/app_theme.dart';

/// Drag handle with the same moves available through a keyboard/click menu.
class ReorderHandle extends StatelessWidget {
  const ReorderHandle({
    super.key,
    this.index,
    required this.label,
    this.onEarlier,
    this.onLater,
    this.color,
  });

  final int? index;
  final String label;
  final VoidCallback? onEarlier;
  final VoidCallback? onLater;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final enabled = onEarlier != null || onLater != null;
    final menu = PopupMenuButton<bool>(
      tooltip: '${s.reorder}: $label',
      enabled: enabled,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 160),
      icon: Icon(
        LucideIcons.gripVertical,
        size: 14,
        color: color ?? context.colors.foregroundMuted,
        semanticLabel: '${s.reorder}: $label',
      ),
      onSelected: (earlier) => earlier ? onEarlier?.call() : onLater?.call(),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: true,
          enabled: onEarlier != null,
          child: Text(s.moveEarlier),
        ),
        PopupMenuItem(
          value: false,
          enabled: onLater != null,
          child: Text(s.moveLater),
        ),
      ],
    );
    final child = SizedBox(width: 28, height: 32, child: menu);
    return index == null
        ? child
        : ReorderableDragStartListener(
            index: index!,
            enabled: enabled,
            child: child,
          );
  }
}
