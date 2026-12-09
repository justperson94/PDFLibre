import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:provider/provider.dart';

import '../l10n/strings.dart';
import '../providers/pdf_provider.dart';
import '../providers/settings_provider.dart';
import '../services/compression_service.dart';
import '../services/file_service.dart';
import '../services/output_file_service.dart';
import '../theme/app_theme.dart';
import '../widgets/viewer/corrected_page.dart';
import '../utils/pdf_open_helper.dart';

/// Retains the compression intent while selecting a PDF from the home screen.
Future<void> openCompression(
  BuildContext context, {
  bool pickFile = false,
}) async {
  final provider = context.read<PdfProvider>();
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final s = S.of(context);
  if (pickFile) {
    final path = await FileService.pickPdfFile(dialogTitle: s.compressPdf);
    if (path == null || !context.mounted) return;
    final opened = await loadPdfInteractive(context, provider, path);
    if (opened != PdfOpenResult.success) {
      if (opened == PdfOpenResult.error) {
        messenger.showSnackBar(SnackBar(content: Text(s.cannotOpenFile)));
      }
      return;
    }
  }
  if (!navigator.mounted || provider.originalPdfBytes == null) return;
  final input = CompressionInput(
    bytes: provider.originalPdfBytes!,
    sourcePath: provider.originalFilePath,
    password: provider.currentPassword,
    pageOrder: List.of(provider.pageOrder),
    rotations: Map.of(provider.rotations),
    corrections: Map.of(provider.corrections),
  );
  await showDialog<void>(
    context: navigator.context,
    barrierDismissible: false,
    builder: (_) => CompressionDialog(input: input),
  );
}

class CompressionDialog extends StatefulWidget {
  const CompressionDialog({super.key, required this.input, this.createJob});
  final CompressionInput input;
  final CompressionJob Function()? createJob;

  @override
  State<CompressionDialog> createState() => _CompressionDialogState();
}

class _CompressionDialogState extends State<CompressionDialog> {
  CompressionMode _mode = CompressionMode.lossless;
  int _quality = 80;
  CompressionJob? _job;
  CompressionResult? _result;
  Uint8List? _originalBytes;
  Uint8List? _resultBytes;
  Future<void>? _task;
  bool _busy = false;
  bool _saving = false;
  bool _closing = false;
  bool _allowPop = false;
  String? _error;
  int _page = 1;
  final _zoom = TransformationController();

  @override
  void dispose() {
    _job?.cancel();
    _result?.dispose().catchError(
      (Object e) => debugPrint('[PDFLibre] Temp cleanup failed: $e'),
    );
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _compress() async {
    if (_busy || _saving || _closing) return;
    final job = widget.createJob?.call() ?? CompressionJob();
    _job = job;
    setState(() {
      _busy = true;
      _error = null;
    });
    _task = _run(job);
    await _task;
  }

  Future<void> _run(CompressionJob job) async {
    CompressionResult? pending;
    try {
      pending = await job.run(widget.input, mode: _mode, quality: _quality);
      final original = await pending.original.readAsBytes();
      final output = await pending.output.readAsBytes();
      if (!mounted || _closing || job.isCancelled) return;
      setState(() {
        _result = pending;
        _originalBytes = original;
        _resultBytes = output;
      });
      pending = null;
    } on CompressionCancelled {
      // Explicit cancellation returns to settings after the job cleans up.
    } catch (e) {
      debugPrint('[PDFLibre] Compression failed: $e');
      if (mounted && !_closing) {
        setState(() {
          _error = e.toString().contains('unrecognized argument --jpeg-quality')
              ? S.of(context).qualityUnsupported
              : S.of(context).compressionFailed;
        });
      }
    } finally {
      await pending?.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _discard() async {
    final result = _result;
    setState(() {
      _result = null;
      _originalBytes = null;
      _resultBytes = null;
      _zoom.value = Matrix4.identity();
    });
    // Unmount data-backed previews before releasing their result owner.
    await WidgetsBinding.instance.endOfFrame;
    await result?.dispose();
  }

  Future<void> _close() async {
    if (_closing || _saving) return;
    _closing = true;
    _job?.cancel();
    await _task;
    if (!mounted) return;
    try {
      await _discard();
      if (!mounted) return;
      setState(() => _allowPop = true);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) Navigator.pop(context);
    } catch (e) {
      debugPrint('[PDFLibre] Compression cleanup failed: $e');
      if (mounted) {
        setState(() {
          _closing = false;
          _error = S.of(context).compressionFailed;
        });
      }
    }
  }

  Future<void> _changeSettings() async {
    setState(() => _busy = true);
    try {
      await _discard();
    } catch (e) {
      debugPrint('[PDFLibre] Result cleanup failed: $e');
      if (mounted) setState(() => _error = S.of(context).compressionFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final result = _result;
    if (result == null || _saving) return;
    final s = S.of(context);
    final settings = context.read<SettingsProvider>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    var saved = false;
    try {
      final chosen = await FileService.pickSaveFile(
        defaultName:
            '${p.basenameWithoutExtension(widget.input.sourcePath)}_compressed.pdf',
        extension: 'pdf',
        dialogTitle: s.saveDialogTitle,
        initialDirectoryOverride:
            settings.saveMode == SaveLocationMode.fixedFolder
            ? settings.saveFolder
            : null,
      );
      if (chosen == null || !mounted) return;
      final path = OutputFileService.pdfPath(chosen);
      if (await OutputFileService.isSource(path, [widget.input.sourcePath])) {
        if (mounted) setState(() => _error = s.sourceOverwriteBlocked);
        return;
      }
      await result.saveTo(path, sourcePath: widget.input.sourcePath);
      saved = true;
      messenger.showSnackBar(SnackBar(content: Text(s.saveComplete)));
    } catch (e) {
      debugPrint('[PDFLibre] Compressed PDF save failed: $e');
      if (mounted) setState(() => _error = s.saveFailed(e.toString()));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (saved && mounted) await _close();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final colors = context.colors;
    final result = _result;
    final reduced = result != null && result.size < result.originalSize;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Dialog(
        backgroundColor: colors.surfacePrimary,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: colors.borderSubtle),
        ),
        child: SizedBox(
          width: 900,
          height: 680,
          child: Column(
            children: [
              Container(
                height: 64,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  children: [
                    Text(
                      s.compressPdf,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: s.close,
                      onPressed: _saving || _closing ? null : _close,
                      icon: Icon(
                        LucideIcons.x,
                        size: 18,
                        semanticLabel: s.close,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${p.basename(widget.input.sourcePath)} · ${FileService.formatFileSize(result?.originalSize ?? widget.input.bytes.length)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.foregroundSecondary,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (result == null) ...[
                        Wrap(
                          spacing: 8,
                          children: [
                            ChoiceChip(
                              label: Text(s.lossless),
                              selectedColor: colors.accentPrimary,
                              backgroundColor: colors.surfacePrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                                side: BorderSide(color: colors.borderSubtle),
                              ),
                              labelStyle: TextStyle(
                                color: _mode == CompressionMode.lossless
                                    ? colors.onAccent
                                    : colors.foregroundPrimary,
                              ),
                              selected: _mode == CompressionMode.lossless,
                              onSelected: _busy
                                  ? null
                                  : (_) => setState(
                                      () => _mode = CompressionMode.lossless,
                                    ),
                            ),
                            ChoiceChip(
                              label: Text(s.imageQuality),
                              selectedColor: colors.accentPrimary,
                              backgroundColor: colors.surfacePrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                                side: BorderSide(color: colors.borderSubtle),
                              ),
                              labelStyle: TextStyle(
                                color: _mode == CompressionMode.imageQuality
                                    ? colors.onAccent
                                    : colors.foregroundPrimary,
                              ),
                              selected: _mode == CompressionMode.imageQuality,
                              onSelected: _busy
                                  ? null
                                  : (_) => setState(
                                      () =>
                                          _mode = CompressionMode.imageQuality,
                                    ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _mode == CompressionMode.lossless
                              ? s.losslessDescription
                              : s.qualityDescription,
                          style: TextStyle(
                            fontSize: 13,
                            color: colors.foregroundSecondary,
                          ),
                        ),
                        if (_mode == CompressionMode.imageQuality)
                          Row(
                            children: [
                              Expanded(
                                child: Slider(
                                  value: _quality.toDouble(),
                                  semanticFormatterCallback: (v) =>
                                      '${s.quality}: ${v.round()}%',
                                  min: 10,
                                  max: 100,
                                  divisions: 90,
                                  label: '$_quality',
                                  onChanged: _busy
                                      ? null
                                      : (v) => setState(
                                          () => _quality = v.round(),
                                        ),
                                ),
                              ),
                              SizedBox(width: 36, child: Text('$_quality')),
                            ],
                          ),
                      ] else ...[
                        Text(
                          '${FileService.formatFileSize(result.originalSize)} → ${FileService.formatFileSize(result.size)}',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          reduced
                              ? s.reduction(
                                  ((1 - result.size / result.originalSize) *
                                          100)
                                      .toStringAsFixed(1),
                                )
                              : s.noReduction,
                          style: TextStyle(
                            fontSize: 13,
                            color: colors.foregroundSecondary,
                          ),
                        ),
                      ],
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            _error!,
                            semanticsLabel: _error!,
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.danger,
                            ),
                          ),
                        ),
                      const SizedBox(height: 16),
                      Expanded(
                        child: _busy
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircularProgressIndicator(
                                      color: colors.accentPrimary,
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      _job?.isCancelled == true
                                          ? s.cancelling
                                          : s.compressionRunning,
                                    ),
                                  ],
                                ),
                              )
                            : Row(
                                children: [
                                  Expanded(
                                    child: _preview(
                                      _originalBytes ?? widget.input.bytes,
                                      s.original,
                                      edited: result != null,
                                    ),
                                  ),
                                  if (_resultBytes != null) ...[
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: _preview(
                                        _resultBytes!,
                                        s.compressedResult,
                                        edited: true,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                      ),
                      if (!_busy)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: s.previousPage,
                              onPressed: _page > 1
                                  ? () => setState(() {
                                      _page--;
                                      _zoom.value = Matrix4.identity();
                                    })
                                  : null,
                              icon: Icon(
                                LucideIcons.chevronLeft,
                                size: 18,
                                semanticLabel: s.previousPage,
                              ),
                            ),
                            Text('$_page / ${widget.input.pageOrder.length}'),
                            IconButton(
                              tooltip: s.nextPage,
                              onPressed: _page < widget.input.pageOrder.length
                                  ? () => setState(() {
                                      _page++;
                                      _zoom.value = Matrix4.identity();
                                    })
                                  : null,
                              icon: Icon(
                                LucideIcons.chevronRight,
                                size: 18,
                                semanticLabel: s.nextPage,
                              ),
                            ),
                            const SizedBox(width: 12),
                            ValueListenableBuilder<Matrix4>(
                              valueListenable: _zoom,
                              builder: (context, value, _) => TextButton.icon(
                                onPressed: () {
                                  _zoom.value = value.getMaxScaleOnAxis() > 1
                                      ? Matrix4.identity()
                                      : Matrix4.diagonal3Values(2, 2, 1);
                                },
                                icon: Icon(
                                  value.getMaxScaleOnAxis() > 1
                                      ? LucideIcons.zoomOut
                                      : LucideIcons.zoomIn,
                                  size: 16,
                                ),
                                label: Text(
                                  '${(value.getMaxScaleOnAxis() * 100).round()}%',
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              Container(
                height: 64,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: colors.borderSubtle)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (result != null) ...[
                      TextButton(
                        onPressed: _saving || _busy ? null : _changeSettings,
                        child: Text(s.changeSettings),
                      ),
                      const SizedBox(width: 8),
                    ],
                    OutlinedButton(
                      onPressed: _saving || _closing
                          ? null
                          : (_busy
                                ? () {
                                    _job?.cancel();
                                    setState(() {});
                                  }
                                : _close),
                      child: Text(s.cancel),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _busy || _saving || _closing
                          ? null
                          : (result == null ? _compress : _save),
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.accentPrimary,
                        foregroundColor: colors.onAccent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      child: Text(result == null ? s.compressAction : s.save),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _preview(Uint8List bytes, String label, {required bool edited}) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(label, style: const TextStyle(fontSize: 12)),
        ),
        Expanded(
          child: ColoredBox(
            color: context.colors.surfaceSecondary,
            child: ClipRect(
              child: InteractiveViewer(
                alignment: Alignment.center,
                transformationController: _zoom,
                minScale: 1,
                maxScale: 4,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: PdfDocumentViewBuilder(
                    documentRef: PdfDocumentRefData(
                      bytes,
                      sourceName:
                          '${widget.input.sourcePath}-$label-${_result?.directory.path ?? "source"}',
                      passwordProvider: widget.input.password == null
                          ? null
                          : () => widget.input.password,
                    ),
                    errorBuilder: (context, error, stackTrace) =>
                        Center(child: Text(S.of(context).previewUnavailable)),
                    builder: (context, doc) {
                      if (doc == null) return const SizedBox();
                      final pageIndex = edited
                          ? _page - 1
                          : widget.input.pageOrder[_page - 1];
                      final rotation = edited
                          ? null
                          : PdfPageRotation.values[(doc
                                        .pages[pageIndex]
                                        .rotation
                                        .index +
                                    ((widget.input.rotations[pageIndex] ?? 0) ~/
                                        90)) %
                                4];
                      final pageView = PdfPageView(
                        document: doc,
                        pageNumber: pageIndex + 1,
                        rotationOverride: rotation,
                      );
                      if (edited) return pageView;
                      final page = doc.pages[pageIndex];
                      final swap =
                          ((widget.input.rotations[pageIndex] ?? 0) ~/ 90)
                              .isOdd;
                      return CorrectedPage(
                        pageSize: Size(
                          swap ? page.height : page.width,
                          swap ? page.width : page.height,
                        ),
                        correction: widget.input.corrections[pageIndex],
                        child: pageView,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
