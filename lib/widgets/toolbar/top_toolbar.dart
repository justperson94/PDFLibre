import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../../l10n/strings.dart';
import '../../theme/app_theme.dart';
import '../common/app_logo.dart';
import 'toolbar_button.dart';

String _shortcutPrefix() => Platform.isMacOS ? 'Cmd' : 'Ctrl';

/// Main screen top toolbar (48px height)
class TopToolbar extends StatelessWidget {
  const TopToolbar({
    super.key,
    this.onOpenFile,
    this.onClose,
    this.onSave,
    this.onRotateCcw,
    this.onRotateCw,
    this.onDetailedRotation,
    this.onUndo,
    this.onRedo,
    this.canUndo = false,
    this.canRedo = false,
    this.onSplit,
    this.onMerge,
    this.onConvert,
    this.onCompress,
    this.onPassword,
    this.isEncrypted = false,
    this.onSettings,
  });

  final VoidCallback? onOpenFile;
  final VoidCallback? onClose;
  final VoidCallback? onSave;
  final VoidCallback? onRotateCcw;
  final VoidCallback? onRotateCw;
  final VoidCallback? onDetailedRotation;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback? onSplit;
  final VoidCallback? onMerge;
  final VoidCallback? onConvert;
  final VoidCallback? onCompress;
  final VoidCallback? onPassword;
  final bool isEncrypted;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final showLabels =
        MediaQuery.sizeOf(context).width >=
        (onDetailedRotation == null ? 1120 : 1280);
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingLg),
      decoration: BoxDecoration(
        color: context.colors.toolbarBg,
        border: Border(
          bottom: BorderSide(color: context.colors.borderSubtle, width: 1),
        ),
      ),
      child: Row(
        children: [
          // Left: branded logo + open file
          const AppLogo(),
          const SizedBox(width: AppTheme.spacingMd),
          Container(width: 1, height: 24, color: context.colors.borderSubtle),
          const SizedBox(width: AppTheme.spacingMd),
          ToolbarButton(
            icon: LucideIcons.folderOpen,
            tooltip: s.openFileTooltip(_shortcutPrefix()),
            label: showLabels ? s.openLabel : null,
            iconColor: context.colors.accentPrimary,
            onTap: onOpenFile,
          ),
          const SizedBox(width: AppTheme.spacingXs),
          ToolbarButton(
            icon: LucideIcons.save,
            tooltip: s.saveAsTooltip,
            onTap: onSave,
          ),
          const SizedBox(width: AppTheme.spacingXs),
          ToolbarButton(
            icon: LucideIcons.x,
            tooltip: s.closeDocTooltip,
            onTap: onClose,
          ),

          const Spacer(),

          // Center: Undo/Redo + tool buttons
          ToolbarButton(
            icon: LucideIcons.undo2,
            tooltip: s.undoTooltip(_shortcutPrefix()),
            onTap: canUndo ? onUndo : null,
          ),
          const SizedBox(width: AppTheme.spacingXs),
          ToolbarButton(
            icon: LucideIcons.redo2,
            tooltip: s.redoTooltip(_shortcutPrefix()),
            onTap: canRedo ? onRedo : null,
          ),
          const SizedBox(width: AppTheme.spacingSm),
          Container(width: 1, height: 24, color: context.colors.borderSubtle),
          const SizedBox(width: AppTheme.spacingSm),
          ToolbarButton(
            icon: LucideIcons.rotateCcw,
            tooltip: s.rotateLeft,
            onTap: onRotateCcw,
          ),
          const SizedBox(width: AppTheme.spacingXs),
          ToolbarButton(
            icon: LucideIcons.rotateCw,
            tooltip: s.rotateRight,
            onTap: onRotateCw,
          ),
          if (onDetailedRotation != null) ...[
            const SizedBox(width: AppTheme.spacingXs),
            ToolbarButton(
              icon: LucideIcons.slidersHorizontal,
              tooltip: s.detailedRotation,
              label: showLabels ? s.detailedRotation : null,
              iconColor: context.colors.accentPrimary,
              onTap: onDetailedRotation,
            ),
          ],
          const SizedBox(width: AppTheme.spacingSm),
          Container(width: 1, height: 24, color: context.colors.borderSubtle),
          const SizedBox(width: AppTheme.spacingSm),
          ToolbarButton(
            icon: LucideIcons.scissors,
            tooltip: s.splitLabel,
            label: showLabels ? s.splitLabel : null,
            onTap: onSplit,
          ),
          const SizedBox(width: AppTheme.spacingXs),
          ToolbarButton(
            icon: LucideIcons.merge,
            tooltip: s.mergeLabel,
            label: showLabels ? s.mergeLabel : null,
            onTap: onMerge,
          ),
          const SizedBox(width: AppTheme.spacingXs),
          ToolbarButton(
            icon: LucideIcons.image,
            tooltip: s.convertToImage,
            label: showLabels ? s.convertLabel : null,
            onTap: onConvert,
          ),
          const SizedBox(width: AppTheme.spacingXs),
          ToolbarButton(
            icon: LucideIcons.minimize2,
            tooltip: s.compressPdf,
            label: showLabels ? s.compression : null,
            onTap: onCompress,
          ),
          const SizedBox(width: AppTheme.spacingXs),
          ToolbarButton(
            icon: isEncrypted ? LucideIcons.lock : LucideIcons.unlock,
            tooltip: s.passwordManageTooltip,
            iconColor: isEncrypted ? context.colors.accentPrimary : null,
            onTap: onPassword,
          ),

          const Spacer(),

          // Right: Settings gear
          ToolbarButton(
            icon: LucideIcons.settings,
            tooltip: s.settingsTooltip(_shortcutPrefix()),
            onTap: onSettings,
          ),
        ],
      ),
    );
  }
}
