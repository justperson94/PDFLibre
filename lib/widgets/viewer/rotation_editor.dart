import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../../dialogs/progress_dialog.dart';
import '../../l10n/strings.dart';
import '../../models/page_correction.dart';
import '../../services/deskew_service.dart';
import '../../services/deskew_detector.dart';
import '../../services/pdf_service.dart';
import '../../theme/app_theme.dart';

class RotationPreviewSelection {
  const RotationPreviewSelection({
    required this.degrees,
    required this.pageIndices,
    required this.keepAll,
    this.corrections,
  });
  final double degrees;
  final List<int> pageIndices;
  final bool keepAll;
  final Map<int, PageCorrection>? corrections;
}

/// Shared manual/automatic correction editor. The caller commits one batch.
class RotationEditor extends StatefulWidget {
  const RotationEditor({
    super.key,
    required this.pageChild,
    required this.pageSize,
    required this.currentPage,
    required this.pageCount,
    required this.onCancel,
    required this.onApply,
    this.initialDegrees = 0,
    this.baseDegrees = 0,
    this.initialKeepAll = true,
    this.editing = true,
    this.initialCorrections = const {},
    this.onAuto,
    this.onViewPage,
  });

  final Widget pageChild;
  final Size pageSize;
  final int currentPage;
  final int pageCount;
  final double initialDegrees;
  final double baseDegrees;
  final bool initialKeepAll;
  final bool editing;
  final Map<int, PageCorrection> initialCorrections;
  final Future<List<DeskewPageResult>> Function(
    List<int> pages,
    Map<int, PageCorrection> drafts,
    void Function(int, int) progress,
  )?
  onAuto;
  final ValueChanged<int>? onViewPage;
  final VoidCallback onCancel;
  final ValueChanged<RotationPreviewSelection> onApply;

  @override
  State<RotationEditor> createState() => _RotationEditorState();
}

class _RotationEditorState extends State<RotationEditor> {
  final _canvasKey = GlobalKey();
  late final TextEditingController _angle;
  late final TextEditingController _range;
  late double _degrees;
  late bool _keepAll;
  bool _grid = false;
  bool _dragging = false;
  bool _compare = false;
  bool _angleValid = true;
  int _scope = 0;
  double _dragStart = 0;
  double _dragDegrees = 0;
  final Map<int, PageCorrection> _drafts = {};
  List<DeskewPageResult>? _results;
  final Set<int> _selected = {};
  bool _busy = false;
  bool _review = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _degrees = widget.initialDegrees;
    _keepAll = widget.initialKeepAll;
    _angle = TextEditingController(text: _degrees.toStringAsFixed(1));
    _drafts.addAll(widget.initialCorrections);
    _range = TextEditingController(text: '${widget.currentPage}');
  }

  @override
  void didUpdateWidget(RotationEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentPage != widget.currentPage) {
      final draft = _drafts[widget.currentPage - 1];
      _degrees = draft?.degrees ?? widget.initialDegrees;
      _keepAll = draft?.keepAll ?? widget.initialKeepAll;
      _angle.text = _degrees.toStringAsFixed(1);
      _angleValid = true;
      _compare = false;
    }
  }

  void _remember() {
    _drafts[widget.currentPage - 1] = PageCorrection(
      _degrees,
      keepAll: _keepAll,
    );
    if (_results != null) _selected.add(widget.currentPage - 1);
  }

  Future<void> _auto() async {
    if (_busy || _pages.isEmpty || widget.onAuto == null) return;
    final pages = List<int>.of(_pages);
    _remember();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      var results = const <DeskewPageResult>[];
      Object? failure;
      final completed = await runWithProgressDialog(
        context: context,
        title: context.sRead.rotationAuto,
        showDelay: const Duration(milliseconds: 300),
        minVisibleDuration: const Duration(milliseconds: 250),
        onCancel: widget.onCancel,
        task: (progress, cancelToken) async {
          try {
            results = await widget.onAuto!(pages, Map.of(_drafts), progress);
          } on DeskewCancelled {
            cancelToken.cancel();
          } catch (error) {
            failure = error;
            rethrow;
          }
        },
      );
      if (!mounted) return;
      if (failure != null) throw failure!;
      if (!completed) return;
      setState(() {
        _results = results;
        _selected.clear();
        for (final result in results) {
          final before = _drafts[result.pageIndex] ?? const PageCorrection(0);
          if (!result.estimate.canApply) {
            // Running analysis twice must retain pending corrections that
            // already made the page level, until the user applies or cancels.
            final original =
                widget.initialCorrections[result.pageIndex] ??
                const PageCorrection(0);
            if (result.estimate.status == DeskewStatus.aligned &&
                before != original) {
              _selected.add(result.pageIndex);
            }
            continue;
          }
          final angle =
              ((before.degrees + result.estimate.degrees + 180) % 360) - 180;
          _drafts[result.pageIndex] = PageCorrection(
            (angle * 10).round() / 10,
            keepAll: before.keepAll,
          );
          _selected.add(result.pageIndex);
        }
        final current = _drafts[widget.currentPage - 1];
        if (current != null) {
          _degrees = current.degrees;
          _keepAll = current.keepAll;
        }
        _angle.text = _degrees.toStringAsFixed(1);
        _review = results.length > 1;
      });
    } on DeskewCancelled {
      // Closing the editor cancels the analysis without changing the document.
    } catch (e) {
      debugPrint('[PDFLibre] Automatic alignment failed: $e');
      if (mounted) setState(() => _error = context.sRead.rotationAutoFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<int, PageCorrection> get _selection => _results == null
      ? {for (final i in _pages) i: PageCorrection(_degrees, keepAll: _keepAll)}
      : {for (final i in _selected) i: _drafts[i]!};

  @override
  void dispose() {
    _angle.dispose();
    _range.dispose();
    super.dispose();
  }

  void _change(double value, {bool updateText = true}) {
    if (_busy) return;
    setState(() {
      _degrees = (value.clamp(-180, 180) * 10).round() / 10;
      _compare = false;
      _angleValid = true;
      if (updateText) _angle.text = _degrees.toStringAsFixed(1);
      _remember();
    });
  }

  List<int> get _pages {
    if (_scope == 0) return [widget.currentPage - 1];
    if (_scope == 2) return List.generate(widget.pageCount, (i) => i);
    try {
      return PdfService.parsePageRange(_range.text, widget.pageCount);
    } on FormatException {
      return [];
    } on RangeError {
      return [];
    }
  }

  double _bearing(Offset globalPosition) {
    final box = _canvasKey.currentContext!.findRenderObject()! as RenderBox;
    final delta =
        box.globalToLocal(globalPosition) - box.size.center(Offset.zero);
    return math.atan2(delta.dy, delta.dx) * 180 / math.pi;
  }

  Widget _preview(BuildContext context) {
    final c = context.colors;
    final s = context.s;
    return ColoredBox(
      color: c.surfaceSecondary,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                s.rotationDragHint,
                style: TextStyle(fontSize: 11, color: c.foregroundMuted),
              ),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final radians =
                    (_compare ? 0 : widget.baseDegrees + _degrees) *
                    math.pi /
                    180;
                final w = widget.pageSize.width;
                final h = widget.pageSize.height;
                final rotated = Size(
                  (w * math.cos(radians)).abs() + (h * math.sin(radians)).abs(),
                  (h * math.cos(radians)).abs() + (w * math.sin(radians)).abs(),
                );
                final bounds = _keepAll || _compare ? rotated : widget.pageSize;
                final scale = math.max(
                  0.01,
                  math.min(
                    (constraints.maxWidth - 80) / math.max(rotated.width, w),
                    (constraints.maxHeight - 90) / math.max(rotated.height, h),
                  ),
                );
                final center = Offset(
                  constraints.maxWidth / 2,
                  constraints.maxHeight / 2,
                );
                final radius = h * scale / 2 + 28;
                final handle =
                    center +
                    Offset(math.sin(radians), -math.cos(radians)) * radius;
                return Stack(
                  key: _canvasKey,
                  clipBehavior: Clip.hardEdge,
                  children: [
                    Center(
                      child: Container(
                        width: bounds.width * scale,
                        height: bounds.height * scale,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          boxShadow: [
                            BoxShadow(
                              color: Color(0x20000000),
                              blurRadius: 14,
                              offset: Offset(0, 3),
                            ),
                          ],
                        ),
                        child: ClipRect(
                          child: OverflowBox(
                            minWidth: w * scale,
                            maxWidth: w * scale,
                            minHeight: h * scale,
                            maxHeight: h * scale,
                            child: Transform.rotate(
                              key: const ValueKey('rotation-page-transform'),
                              angle: radians,
                              child: SizedBox(
                                width: w * scale,
                                height: h * scale,
                                child: widget.pageChild,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.editing && (_grid || _dragging))
                      Positioned.fill(
                        key: const ValueKey('rotation-grid-layer'),
                        child: IgnorePointer(
                          child: CustomPaint(
                            key: const ValueKey('rotation-grid'),
                            painter: _RotationGrid(c.accentPrimary),
                          ),
                        ),
                      ),
                    if (widget.editing && !_compare) ...[
                      if (_dragging || _grid)
                        Center(
                          key: const ValueKey('rotation-outline-layer'),
                          child: IgnorePointer(
                            child: Transform.rotate(
                              angle: radians,
                              child: Container(
                                width: w * scale,
                                height: h * scale,
                                decoration: BoxDecoration(
                                  border: Border.all(color: c.accentPrimary),
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        // Keep the gesture, focus and semantics node alive when
                        // inserting/removing the decorative Positioned layer.
                        key: const ValueKey('rotation-handle-layer'),
                        left: handle.dx - 20,
                        top: handle.dy - 20,
                        child: CallbackShortcuts(
                          bindings: {
                            const SingleActivator(
                              LogicalKeyboardKey.arrowLeft,
                            ): () =>
                                _change(_degrees - .1),
                            const SingleActivator(
                              LogicalKeyboardKey.arrowRight,
                            ): () =>
                                _change(_degrees + .1),
                          },
                          child: GestureDetector(
                            dragStartBehavior: DragStartBehavior.down,
                            onPanStart: (details) {
                              _dragStart = _bearing(details.globalPosition);
                              _dragDegrees = _degrees;
                              setState(() => _dragging = true);
                            },
                            onPanEnd: (_) => setState(() => _dragging = false),
                            onPanCancel: () =>
                                setState(() => _dragging = false),
                            onPanUpdate: (details) {
                              final delta =
                                  (_bearing(details.globalPosition) -
                                          _dragStart +
                                          540) %
                                      360 -
                                  180;
                              _change((_dragDegrees + delta + 540) % 360 - 180);
                            },
                            child: Material(
                              color: c.surfacePrimary,
                              shape: CircleBorder(
                                side: BorderSide(color: c.borderSubtle),
                              ),
                              elevation: 1,
                              child: IconButton(
                                key: const ValueKey('rotation-drag-handle'),
                                tooltip: s.rotationHandle,
                                onPressed: () {},
                                constraints: const BoxConstraints.tightFor(
                                  width: 40,
                                  height: 40,
                                ),
                                icon: Icon(
                                  LucideIcons.rotateCw,
                                  size: 16,
                                  color: c.accentPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _options(BuildContext context) {
    final s = context.s;
    return PopupMenuButton<String>(
      enabled: !_busy,
      tooltip: s.rotationOptions,
      icon: const Icon(LucideIcons.moreHorizontal, size: 18),
      onSelected: (value) {
        if (value == 'reset') {
          _change(0);
          return;
        }
        setState(() {
          switch (value) {
            case 'grid':
              _grid = !_grid;
            case 'compare':
              _compare = !_compare;
            case 'keep':
              _keepAll = !_keepAll;
              _remember();
          }
        });
      },
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: 'grid',
          checked: _grid,
          child: Text(s.rotationGrid),
        ),
        CheckedPopupMenuItem(
          value: 'keep',
          checked: _keepAll,
          child: Text(s.rotationKeepAll),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'compare',
          child: Text(_compare ? s.rotationCorrected : s.rotationCompare),
        ),
        PopupMenuItem(value: 'reset', child: Text(s.rotationReset)),
      ],
    );
  }

  Widget _controls(BuildContext context) {
    final c = context.colors;
    final s = context.s;
    final pages = _pages;
    final labels = [s.currentPage, s.pageRange, s.allPages];
    return Container(
      key: const ValueKey('rotation-controls'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.surfacePrimary,
        border: Border(top: BorderSide(color: c.borderSubtle)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.rotationAngle,
                    style: TextStyle(
                      fontSize: 12,
                      color: c.foregroundSecondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: '−0.1°',
                    onPressed: _busy ? null : () => _change(_degrees - .1),
                    icon: const Icon(LucideIcons.minus, size: 16),
                  ),
                  SizedBox(
                    width: 100,
                    child: Semantics(
                      label: s.rotationAngle,
                      child: TextField(
                        key: const ValueKey('rotation-angle-field'),
                        enabled: !_busy,
                        controller: _angle,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 16,
                          color: c.foregroundPrimary,
                        ),
                        decoration: InputDecoration(
                          suffixText: '°',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                          border: const OutlineInputBorder(),
                          errorText: _angleValid ? null : '±180°',
                        ),
                        onChanged: (value) {
                          final parsed = double.tryParse(
                            value.replaceAll('−', '-'),
                          );
                          if (parsed == null ||
                              !parsed.isFinite ||
                              parsed < -180 ||
                              parsed > 180) {
                            setState(() => _angleValid = false);
                          } else {
                            _change(parsed, updateText: false);
                          }
                        },
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '+0.1°',
                    onPressed: _busy ? null : () => _change(_degrees + .1),
                    icon: const Icon(LucideIcons.plus, size: 16),
                  ),
                ],
              ),
              Semantics(
                label: s.rotationScope,
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int>(
                    key: const ValueKey('rotation-scope'),
                    value: _scope,
                    isDense: true,
                    style: TextStyle(fontSize: 12, color: c.foregroundPrimary),
                    dropdownColor: c.surfacePrimary,
                    items: [
                      for (var i = 0; i < labels.length; i++)
                        DropdownMenuItem(value: i, child: Text(labels[i])),
                    ],
                    onChanged: _busy
                        ? null
                        : (value) => setState(() {
                            _scope = value!;
                            _results = null;
                            _selected.clear();
                          }),
                  ),
                ),
              ),
              if (widget.onAuto != null)
                TextButton.icon(
                  key: const ValueKey('rotation-auto'),
                  onPressed: _busy || pages.isEmpty || !_angleValid
                      ? null
                      : _auto,
                  icon: const Icon(LucideIcons.wand2, size: 16),
                  label: Text(s.rotationAuto),
                ),
              _options(context),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(onPressed: widget.onCancel, child: Text(s.cancel)),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    key: const ValueKey('rotation-apply'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: c.accentPrimary,
                      foregroundColor: c.onAccent,
                      elevation: 0,
                    ),
                    onPressed: _busy || !_angleValid || _selection.isEmpty
                        ? null
                        : () => widget.onApply(
                            RotationPreviewSelection(
                              degrees: _degrees,
                              pageIndices: List.unmodifiable(_selection.keys),
                              keepAll: _keepAll,
                              corrections: Map.unmodifiable(_selection),
                            ),
                          ),
                    child: Text(s.rotationApply),
                  ),
                ],
              ),
            ],
          ),
          if (_error != null) Text(_error!, style: TextStyle(color: c.danger)),
          if (_results != null) ...[
            TextButton(
              onPressed: !_busy && _results!.length > 1
                  ? () => setState(() => _review = !_review)
                  : null,
              child: Text(
                s.rotationAutoSummary(
                  _selected.length,
                  _results!
                      .where((r) => r.estimate.status == DeskewStatus.aligned)
                      .length,
                  _results!
                      .where((r) => r.estimate.status == DeskewStatus.uncertain)
                      .length,
                ),
              ),
            ),
            if (_review)
              SizedBox(
                height: 110,
                child: ListView.builder(
                  itemCount: _results!.length,
                  itemBuilder: (context, index) {
                    final result = _results![index];
                    final i = result.pageIndex;
                    final correction = _drafts[i] ?? const PageCorrection(0);
                    return CheckboxListTile(
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _selected.contains(i),
                      onChanged: _busy
                          ? null
                          : (checked) => setState(() {
                              if (checked == true) {
                                _drafts[i] = correction;
                                _selected.add(i);
                              } else {
                                _selected.remove(i);
                              }
                            }),
                      title: Text(
                        '${s.pageLabel(i + 1)} · ${correction.degrees.toStringAsFixed(1)}°',
                      ),
                      subtitle: result.estimate.status == DeskewStatus.uncertain
                          ? Text(s.rotationUncertain)
                          : null,
                      secondary: IconButton(
                        tooltip: s.pageLabel(i + 1),
                        onPressed: _busy
                            ? null
                            : () => widget.onViewPage?.call(i + 1),
                        icon: const Icon(LucideIcons.eye, size: 16),
                      ),
                    );
                  },
                ),
              ),
          ],
          if (_scope == 1)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: TextField(
                  key: const ValueKey('rotation-range-field'),
                  enabled: !_busy,
                  controller: _range,
                  decoration: InputDecoration(
                    labelText: s.pageRange,
                    hintText: s.rangeHint,
                    errorText: pages.isEmpty ? s.invalidRange : null,
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {
                    _results = null;
                    _selected.clear();
                  }),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: ExcludeFocus(
          excluding: _busy,
          child: AbsorbPointer(absorbing: _busy, child: _preview(context)),
        ),
      ),
      if (widget.editing) _controls(context),
    ],
  );
}

class _RotationGrid extends CustomPainter {
  const _RotationGrid(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: .12)
      ..strokeWidth = 1;
    for (var x = size.width / 2 % 24; x < size.width; x += 24) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = size.height / 2 % 24; y < size.height; y += 24) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    paint.color = color.withValues(alpha: .35);
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      paint,
    );
  }

  @override
  bool shouldRepaint(_RotationGrid oldDelegate) => oldDelegate.color != color;
}
