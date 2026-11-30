import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../l10n/strings.dart';
import '../../models/page_mix.dart';
import '../../theme/app_theme.dart';
import 'page_thumbnail_tile.dart';

/// Collapsible source tray for the 페이지 혼합 mode.
///
/// Mirrors the Pencil `Source Tray` spec: color-dotted header with file
/// meta + selection badge; range input, "전체 추가" button, collapse toggle;
/// expandable horizontal strip of [PageThumbnailTile]s.
class SourceTrayWidget extends StatefulWidget {
  const SourceTrayWidget({
    super.key,
    required this.source,
    required this.document,
    required this.selection,
    required this.outputCountFor,
    required this.onTogglePage,
    required this.onAddAll,
    required this.onAddSelection,
    required this.onAddRange,
    required this.onRemove,
    required this.onSelectAll,
    required this.onClearSelection,
    this.initiallyExpanded = true,
  });

  final SourcePdf source;
  final PdfDocument document;
  final Set<int> selection;
  final int Function(int pageIndex) outputCountFor;
  final void Function(int pageIndex) onTogglePage;
  final VoidCallback onAddAll;
  final VoidCallback onAddSelection;
  final void Function(String rangeText) onAddRange;
  final VoidCallback onRemove;
  final VoidCallback onSelectAll;
  final VoidCallback onClearSelection;
  final bool initiallyExpanded;

  @override
  State<SourceTrayWidget> createState() => _SourceTrayWidgetState();
}

class _SourceTrayWidgetState extends State<SourceTrayWidget> {
  late bool _expanded = widget.initiallyExpanded;
  final _rangeController = TextEditingController();
  final _rangeFocus = FocusNode();
  String? _rangeError;

  bool get _allSelected =>
      widget.selection.length == widget.source.info.pageCount &&
      widget.source.info.pageCount > 0;

  @override
  void initState() {
    super.initState();
    // 포커스 상태에 따라 트레이 단축키를 켜고 끄기 위해 rebuild한다.
    _rangeFocus.addListener(_onRangeFocusChanged);
  }

  void _onRangeFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _rangeFocus.removeListener(_onRangeFocusChanged);
    _rangeFocus.dispose();
    _rangeController.dispose();
    super.dispose();
  }

  void _submitRange() {
    final text = _rangeController.text.trim();
    if (text.isEmpty) return;
    try {
      widget.onAddRange(text);
      _rangeController.clear();
      setState(() => _rangeError = null);
    } catch (e) {
      setState(() => _rangeError = context.s.invalidRange);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final s = context.s;
    final info = widget.source.info;

    return Shortcuts(
      // 범위 입력 필드에 포커스가 있는 동안에는 트레이 단축키를 끈다 —
      // Cmd/Ctrl+A는 텍스트 전체선택, Esc/Enter는 필드 기본 동작이어야
      // 하는데 트레이 단축키가 먼저 가로채는 것을 방지한다.
      shortcuts: _rangeFocus.hasFocus
          ? const <ShortcutActivator, Intent>{}
          : <ShortcutActivator, Intent>{
              const SingleActivator(LogicalKeyboardKey.keyA, meta: true):
                  const _SelectAllIntent(),
              const SingleActivator(LogicalKeyboardKey.keyA, control: true):
                  const _SelectAllIntent(),
              const SingleActivator(LogicalKeyboardKey.escape):
                  const _ClearSelectionIntent(),
              const SingleActivator(LogicalKeyboardKey.enter):
                  const _AppendSelectionIntent(),
            },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _SelectAllIntent: CallbackAction<_SelectAllIntent>(
            onInvoke: (_) {
              widget.onSelectAll();
              return null;
            },
          ),
          _ClearSelectionIntent: CallbackAction<_ClearSelectionIntent>(
            onInvoke: (_) {
              widget.onClearSelection();
              return null;
            },
          ),
          _AppendSelectionIntent: CallbackAction<_AppendSelectionIntent>(
            onInvoke: (_) {
              if (widget.selection.isNotEmpty) widget.onAddSelection();
              return null;
            },
          ),
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surfacePrimary,
            borderRadius: BorderRadius.circular(AppTheme.roundedSm * 2),
            border: Border.all(color: colors.borderSubtle, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header row
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      runSpacing: 4,
                      children: [
                        _ColorDot(color: widget.source.colorTag),
                        Text(
                          info.fileName,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: colors.foregroundPrimary,
                          ),
                        ),
                        Text(
                          s.pageMeta(info.pageCount, info.fileSize),
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.foregroundMuted,
                          ),
                        ),
                        if (widget.selection.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.surfaceSecondary,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              s.selectedCount(widget.selection.length),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: colors.foregroundSecondary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppTheme.spacingSm),
                  _RangeInput(
                    controller: _rangeController,
                    focusNode: _rangeFocus,
                    hintText: s.rangeInputHint,
                    errorText: _rangeError,
                    onSubmitted: _submitRange,
                  ),
                  const SizedBox(width: AppTheme.spacingSm),
                  _TrayActionButton(
                    icon: LucideIcons.check,
                    label: _allSelected ? s.clearSelection : s.selectAll,
                    onTap: _allSelected
                        ? widget.onClearSelection
                        : widget.onSelectAll,
                    filled: false,
                  ),
                  const SizedBox(width: AppTheme.spacingXs),
                  // Always show 선택 추가 — disabled when no selection — so the
                  // button row doesn't jitter as selection comes and goes.
                  _TrayActionButton(
                    icon: LucideIcons.listPlus,
                    label: s.addSelection,
                    onTap: widget.selection.isEmpty
                        ? null
                        : widget.onAddSelection,
                    filled: false,
                  ),
                  const SizedBox(width: AppTheme.spacingXs),
                  _TrayActionButton(
                    icon: LucideIcons.plus,
                    label: s.addAll,
                    onTap: widget.onAddAll,
                    filled: true,
                  ),
                  const SizedBox(width: AppTheme.spacingSm),
                  IconButton(
                    tooltip: _expanded ? s.collapseTray : s.expandTray,
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    color: colors.foregroundMuted,
                    onPressed: () => setState(() => _expanded = !_expanded),
                    icon: Icon(
                      _expanded
                          ? LucideIcons.chevronUp
                          : LucideIcons.chevronDown,
                      semanticLabel: _expanded ? s.collapseTray : s.expandTray,
                    ),
                  ),
                  IconButton(
                    tooltip: s.removeSource,
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    color: colors.foregroundMuted,
                    onPressed: widget.onRemove,
                    icon: Icon(LucideIcons.x, semanticLabel: s.removeSource),
                  ),
                ],
              ),
              if (_expanded) ...[
                const SizedBox(height: AppTheme.spacingSm),
                _ThumbnailStrip(
                  source: widget.source,
                  document: widget.document,
                  selection: widget.selection,
                  outputCountFor: widget.outputCountFor,
                  onTogglePage: widget.onTogglePage,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectAllIntent extends Intent {
  const _SelectAllIntent();
}

class _ClearSelectionIntent extends Intent {
  const _ClearSelectionIntent();
}

class _AppendSelectionIntent extends Intent {
  const _AppendSelectionIntent();
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _RangeInput extends StatelessWidget {
  const _RangeInput({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.onSubmitted,
    this.errorText,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final String? errorText;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      width: 160,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        style: TextStyle(fontSize: 11, color: colors.foregroundPrimary),
        decoration: InputDecoration(
          hintText: hintText,
          hintStyle: TextStyle(fontSize: 11, color: colors.foregroundMuted),
          errorText: errorText,
          errorStyle: TextStyle(fontSize: 10, color: colors.danger),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 6,
          ),
          filled: true,
          fillColor: colors.surfaceSecondary,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppTheme.roundedMd),
            borderSide: BorderSide(color: colors.borderSubtle, width: 1),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppTheme.roundedMd),
            borderSide: BorderSide(color: colors.borderSubtle, width: 1),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppTheme.roundedMd),
            borderSide: BorderSide(color: colors.accentPrimary, width: 1.5),
          ),
        ),
        onSubmitted: (_) => onSubmitted(),
      ),
    );
  }
}

class _TrayActionButton extends StatelessWidget {
  const _TrayActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.filled,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final disabled = onTap == null;
    final bg = disabled
        ? colors.surfaceSecondary
        : (filled ? colors.accentPrimary : colors.surfaceSecondary);
    final fg = disabled
        ? colors.foregroundMuted
        : (filled ? colors.surfacePrimary : colors.foregroundSecondary);
    return Semantics(
      button: true,
      enabled: !disabled,
      child: Opacity(
        opacity: disabled ? 0.55 : 1.0,
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(AppTheme.roundedMd),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppTheme.roundedMd),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 12, color: fg),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ThumbnailStrip extends StatelessWidget {
  const _ThumbnailStrip({
    required this.source,
    required this.document,
    required this.selection,
    required this.outputCountFor,
    required this.onTogglePage,
  });

  final SourcePdf source;
  final PdfDocument document;
  final Set<int> selection;
  final int Function(int pageIndex) outputCountFor;
  final void Function(int pageIndex) onTogglePage;

  /// 드래그 페이로드 — 선택된 페이지를 끌면 선택 전체, 아니면 그 페이지만.
  TrayDragData _dragDataFor(int pageIndex) {
    if (selection.contains(pageIndex) && selection.isNotEmpty) {
      return TrayDragData(
        sourceId: source.id,
        pageIndices: selection.toList()..sort(),
      );
    }
    return TrayDragData(sourceId: source.id, pageIndices: [pageIndex]);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 116,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemExtent: 84 + AppTheme.spacingSm,
        // 트레이를 좌우로 훑을 때 근처 썸네일을 미리 렌더해 스크롤 끊김을
        // 줄인다 (타일 84px 기준 약 7장 분량).
        cacheExtent: 600,
        itemCount: source.info.pageCount,
        itemBuilder: (_, i) {
          final tile = PageThumbnailTile(
            page: document.pages[i],
            semanticLabel:
                '${source.info.fileName}, ${context.s.pageLabel(i + 1)}',
            selected: selection.contains(i),
            sourceColor: source.colorTag,
            outputCount: outputCountFor(i),
            onTap: () => onTogglePage(i),
          );
          return Padding(
            padding: const EdgeInsets.only(right: AppTheme.spacingSm),
            child: Draggable<TrayDragData>(
              data: _dragDataFor(i),
              feedback: _DragFeedback(
                color: source.colorTag,
                count: _dragDataFor(i).pageIndices.length,
              ),
              childWhenDragging: Opacity(opacity: 0.4, child: tile),
              child: tile,
            ),
          );
        },
      ),
    );
  }
}

/// 드래그 중 커서를 따라다니는 미리보기 — 소스 색 카드에 페이지 수 표시.
class _DragFeedback extends StatelessWidget {
  const _DragFeedback({required this.color, required this.count});

  final Color color;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        width: 64,
        height: 88,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(AppTheme.roundedMd),
          boxShadow: const [
            BoxShadow(
              color: Color(0x40000000),
              blurRadius: 8,
              offset: Offset(0, 3),
            ),
          ],
        ),
        alignment: Alignment.center,
        child: Text(
          '$count',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: AppColors.onColor(color),
          ),
        ),
      ),
    );
  }
}
