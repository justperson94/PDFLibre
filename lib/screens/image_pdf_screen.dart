import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../l10n/strings.dart';
import '../models/image_pdf.dart';
import '../providers/image_pdf_provider.dart';
import '../providers/settings_provider.dart';
import '../services/file_service.dart';
import '../services/image_pdf_service.dart';
import '../services/output_file_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common/reorder_handle.dart';

class ImagePdfScreen extends StatefulWidget {
  const ImagePdfScreen({super.key, this.initialPaths = const []});
  final List<String> initialPaths;

  @override
  State<ImagePdfScreen> createState() => _ImagePdfScreenState();
}

class _ImagePdfScreenState extends State<ImagePdfScreen> {
  final _model = ImagePdfProvider();
  final _margin = TextEditingController(text: '10');
  ImagePaper _paper = ImagePaper.a4;
  ImageOrientation _orientation = ImageOrientation.auto;
  bool _busy = false;
  bool _dragging = false;

  ImagePdfSettings get _settings => ImagePdfSettings(
    paper: _paper,
    orientation: _orientation,
    marginMm: double.tryParse(_margin.text) ?? double.nan,
  );

  @override
  void initState() {
    super.initState();
    if (widget.initialPaths.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _add(widget.initialPaths),
      );
    }
  }

  @override
  void dispose() {
    _model.dispose();
    _margin.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final paths = await FileService.pickImages(
        dialogTitle: S.of(context).addImages,
      );
      if (mounted) await _add(paths);
    } catch (e) {
      debugPrint('[PDFLibre] Image picker failed: $e');
      if (mounted) _message(S.of(context).imageLoadFailed);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _add(List<String> paths) async {
    if (_busy || paths.isEmpty) return;
    setState(() => _busy = true);
    try {
      final items = await ImagePdfService.load(paths);
      if (mounted) _model.add(items);
    } catch (e) {
      debugPrint('[PDFLibre] Image import failed: $e');
      if (mounted) _message(S.of(context).imageLoadFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || !_settings.isValid || _model.items.isEmpty) return;
    final s = S.of(context);
    final preferences = context.read<SettingsProvider>();
    setState(() => _busy = true);
    try {
      final chosen = await FileService.pickSaveFile(
        defaultName:
            '${p.basenameWithoutExtension(_model.items.first.path)}.pdf',
        extension: 'pdf',
        dialogTitle: s.saveAsPdf,
        initialDirectoryOverride:
            preferences.saveMode == SaveLocationMode.fixedFolder
            ? preferences.saveFolder
            : null,
      );
      if (chosen == null || !mounted) return;
      final path = OutputFileService.pdfPath(chosen);
      if (await OutputFileService.isSource(
        path,
        _model.items.map((item) => item.path),
      )) {
        if (mounted) _message(s.sourceOverwriteBlocked);
        return;
      }
      final bytes = await ImagePdfService.generate(_model.items, _settings);
      if (!mounted) return;
      await File(path).writeAsBytes(bytes, flush: true);
      if (mounted) _message(s.saveComplete);
    } catch (e) {
      debugPrint('[PDFLibre] Image PDF save failed: $e');
      if (mounted) _message(s.saveFailed(e.toString()));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final colors = context.colors;
    return PopScope(
      canPop: !_busy,
      child: CallbackShortcuts(
        bindings: {
          SingleActivator(
            LogicalKeyboardKey.keyO,
            meta: Platform.isMacOS,
            control: !Platform.isMacOS,
          ): () {
            if (!_busy) _pick();
          },
          SingleActivator(
            LogicalKeyboardKey.keyS,
            meta: Platform.isMacOS,
            control: !Platform.isMacOS,
          ): _save,
          SingleActivator(
            LogicalKeyboardKey.keyZ,
            meta: Platform.isMacOS,
            control: !Platform.isMacOS,
          ): () {
            if (!_busy) _model.undo();
          },
          SingleActivator(
            LogicalKeyboardKey.keyZ,
            meta: Platform.isMacOS,
            control: !Platform.isMacOS,
            shift: true,
          ): () {
            if (!_busy) _model.redo();
          },
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: DropTarget(
              onDragEntered: (_) {
                if (!_busy) setState(() => _dragging = true);
              },
              onDragExited: (_) => setState(() => _dragging = false),
              onDragDone: (details) {
                setState(() => _dragging = false);
                _add(details.files.map((f) => f.path).toList());
              },
              child: ListenableBuilder(
                listenable: _model,
                builder: (context, _) => Column(
                  children: [
                    Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: colors.toolbarBg,
                        border: Border(
                          bottom: BorderSide(color: colors.borderSubtle),
                        ),
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: s.close,
                            onPressed: _busy
                                ? null
                                : () => Navigator.pop(context),
                            icon: Icon(
                              LucideIcons.arrowLeft,
                              size: 18,
                              semanticLabel: s.close,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            s.imageToPdf,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _pick,
                            icon: const Icon(LucideIcons.plus, size: 16),
                            label: Text(s.addImages),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: s.undoTooltip(
                              Platform.isMacOS ? 'Cmd' : 'Ctrl',
                            ),
                            onPressed: !_busy && _model.canUndo
                                ? _model.undo
                                : null,
                            icon: Icon(
                              LucideIcons.undo2,
                              size: 18,
                              semanticLabel: s.undoTooltip(
                                Platform.isMacOS ? 'Cmd' : 'Ctrl',
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: s.redoTooltip(
                              Platform.isMacOS ? 'Cmd' : 'Ctrl',
                            ),
                            onPressed: !_busy && _model.canRedo
                                ? _model.redo
                                : null,
                            icon: Icon(
                              LucideIcons.redo2,
                              size: 18,
                              semanticLabel: s.redoTooltip(
                                Platform.isMacOS ? 'Cmd' : 'Ctrl',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final compact = constraints.maxWidth < 900;
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                width: compact ? 200 : 250,
                                child: _list(),
                              ),
                              Expanded(child: _preview()),
                              SizedBox(
                                width: compact ? 220 : 260,
                                child: _pageSettings(),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    Container(
                      height: 64,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(color: colors.borderSubtle),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (_busy) ...[
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colors.accentPrimary,
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          FilledButton(
                            onPressed:
                                !_busy &&
                                    _settings.isValid &&
                                    _model.items.isNotEmpty
                                ? _save
                                : null,
                            style: FilledButton.styleFrom(
                              backgroundColor: colors.accentPrimary,
                              foregroundColor: colors.onAccent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            child: Text(_busy ? s.working : s.saveAsPdf),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _list() {
    final s = S.of(context);
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.sidebarBg,
        border: Border(right: BorderSide(color: colors.borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(s.images, style: const TextStyle(fontSize: 13)),
          ),
          if (_model.items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                s.imageListEmpty,
                style: TextStyle(fontSize: 12, color: colors.foregroundMuted),
              ),
            ),
          Expanded(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              itemCount: _model.items.length,
              onReorder: _busy ? (_, _) {} : _model.reorder,
              itemBuilder: (context, index) {
                final item = _model.items[index];
                final selected = _model.selected?.id == item.id;
                return Material(
                  key: ValueKey(item.id),
                  color: selected
                      ? colors.accentPrimary.withValues(alpha: 0.1)
                      : Colors.transparent,
                  child: InkWell(
                    onTap: () => _model.select(item.id),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        children: [
                          ReorderHandle(
                            index: index,
                            label: p.basename(item.path),
                            onEarlier: !_busy && index > 0
                                ? () => _model.reorder(index, index - 1)
                                : null,
                            onLater: !_busy && index < _model.items.length - 1
                                ? () => _model.reorder(index, index + 2)
                                : null,
                          ),
                          SizedBox(
                            width: 42,
                            height: 56,
                            child: RotatedBox(
                              quarterTurns: item.quarterTurns,
                              child: Image.memory(
                                item.thumbnail,
                                excludeFromSemantics: true,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${index + 1}. ${p.basename(item.path)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                Row(
                                  children: [
                                    IconButton(
                                      tooltip:
                                          '${s.rotateRight}: ${p.basename(item.path)}',
                                      constraints: const BoxConstraints(
                                        minWidth: 30,
                                        minHeight: 30,
                                      ),
                                      padding: EdgeInsets.zero,
                                      onPressed: _busy
                                          ? null
                                          : () => _model.rotate(item.id),
                                      icon: Icon(
                                        LucideIcons.rotateCw,
                                        size: 14,
                                        semanticLabel:
                                            '${s.rotateRight}: ${p.basename(item.path)}',
                                      ),
                                    ),
                                    IconButton(
                                      tooltip:
                                          '${s.delete}: ${p.basename(item.path)}',
                                      constraints: const BoxConstraints(
                                        minWidth: 30,
                                        minHeight: 30,
                                      ),
                                      padding: EdgeInsets.zero,
                                      onPressed: _busy
                                          ? null
                                          : () => _model.remove(item.id),
                                      icon: Icon(
                                        LucideIcons.x,
                                        size: 14,
                                        semanticLabel:
                                            '${s.delete}: ${p.basename(item.path)}',
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _preview() {
    final item = _model.selected;
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceSecondary,
        border: _dragging
            ? Border.all(color: colors.accentPrimary, width: 2)
            : null,
      ),
      padding: const EdgeInsets.all(32),
      child: item == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    LucideIcons.imagePlus,
                    size: 48,
                    color: colors.foregroundMuted,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    S.of(context).dropImages,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 18),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'JPG · PNG',
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.foregroundMuted,
                    ),
                  ),
                ],
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final settings = _settings.isValid
                    ? _settings
                    : ImagePdfSettings(
                        paper: _paper,
                        orientation: _orientation,
                        marginMm: 0,
                      );
                final format = settings.formatFor(item);
                return Center(
                  child: AspectRatio(
                    aspectRatio: format.width / format.height,
                    child: LayoutBuilder(
                      builder: (context, paper) => Container(
                        color: Colors.white,
                        padding: EdgeInsets.all(
                          format.marginLeft / format.width * paper.maxWidth,
                        ),
                        child: RotatedBox(
                          quarterTurns: item.quarterTurns,
                          child: Image.memory(
                            item.bytes,
                            semanticLabel: p.basename(item.path),
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _pageSettings() {
    final s = S.of(context);
    return Container(
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: context.colors.borderSubtle)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.pageSetup,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 24),
            DropdownButtonFormField<ImagePaper>(
              isExpanded: true,
              initialValue: _paper,
              decoration: InputDecoration(
                labelText: s.paper,
                border: const OutlineInputBorder(),
              ),
              items: ImagePaper.values
                  .map(
                    (value) => DropdownMenuItem(
                      value: value,
                      child: Text(value == ImagePaper.a4 ? 'A4' : 'Letter'),
                    ),
                  )
                  .toList(),
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _paper = value!),
            ),
            const SizedBox(height: 20),
            DropdownButtonFormField<ImageOrientation>(
              isExpanded: true,
              initialValue: _orientation,
              decoration: InputDecoration(
                labelText: s.orientation,
                border: const OutlineInputBorder(),
              ),
              items: [
                DropdownMenuItem(
                  value: ImageOrientation.auto,
                  child: Text(s.automatic),
                ),
                DropdownMenuItem(
                  value: ImageOrientation.portrait,
                  child: Text(s.portrait),
                ),
                DropdownMenuItem(
                  value: ImageOrientation.landscape,
                  child: Text(s.landscape),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _orientation = value!),
            ),
            const SizedBox(height: 20),
            TextField(
              key: const ValueKey('image-margin'),
              controller: _margin,
              enabled: !_busy,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: s.marginMm,
                border: const OutlineInputBorder(),
                errorMaxLines: 2,
                errorText: _settings.isValid
                    ? null
                    : s.marginError(_settings.maxMarginMm.ceil()),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 20),
            Tooltip(
              message: s.fitExplanation,
              child: Text(
                s.fitWithoutCropping,
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
