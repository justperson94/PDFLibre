import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import 'deskew_detector.dart';
import '../models/page_correction.dart';
import 'pdf_edit_service.dart';
import 'output_file_service.dart';
import 'pdf_deskew_transform.dart';
import 'qpdf_service.dart';

class DeskewInput {
  const DeskewInput({
    required this.bytes,
    required this.sourcePath,
    required this.pageOrder,
    required this.rotations,
    this.password,
    this.corrections = const {},
  });
  final Uint8List bytes;
  final String sourcePath;
  final List<int> pageOrder;
  final Map<int, int> rotations;
  final String? password;
  final Map<int, PageCorrection> corrections;
  PdfEditInput get edits => PdfEditInput(
    bytes: bytes,
    sourcePath: sourcePath,
    pageOrder: pageOrder,
    rotations: rotations,
    corrections: corrections,
    password: password,
  );
}

class DeskewPageResult {
  const DeskewPageResult(this.pageIndex, this.estimate);
  final int pageIndex;
  final DeskewEstimate estimate;
}

class DeskewCancelled implements Exception {}

/// Owns a snapshot of the edited document. Analysis is sequential and only the
/// current preview image is retained by the UI. The live editor is never mutated.
class DeskewSession {
  DeskewSession(this.input, {this.qpdfPath});
  final DeskewInput input;
  final String? qpdfPath;
  PdfDocument? _document;
  bool _cancelled = false;
  Directory? _temporary;
  Process? _process;
  bool get isCancelled => _cancelled;
  PdfDocument get document => _document!;

  void cancel() {
    _cancelled = true;
    _process?.kill();
  }

  void _check() {
    if (_cancelled) throw DeskewCancelled();
  }

  Future<void> open() async {
    _check();
    final doc = await PdfEditService.open(input.edits);
    if (_cancelled) {
      await doc.dispose();
      _check();
    }
    _document = doc;
  }

  Future<List<DeskewPageResult>> analyze(
    List<int> pages, {
    void Function(int current, int total)? onProgress,
  }) async {
    _check();
    if (_document == null) await open();
    if (pages.isEmpty ||
        pages.toSet().length != pages.length ||
        pages.any((i) => i < 0 || i >= document.pages.length)) {
      throw ArgumentError('Invalid page selection');
    }
    final results = <DeskewPageResult>[];
    for (final i in pages) {
      _check();
      final page = document.pages[i];
      final scale = math.min(2, 1100 / math.max(page.width, page.height));
      final rendered = await page.render(
        fullWidth: page.width * scale,
        fullHeight: page.height * scale,
        backgroundColor: 0xFFFFFFFF,
      );
      if (rendered == null) throw StateError('Cannot render page ${i + 1}');
      late final DeskewEstimate estimate;
      try {
        _check();
        estimate = await compute(_detect, (
          Uint8List.fromList(rendered.pixels),
          rendered.width,
          rendered.height,
        ));
      } finally {
        rendered.dispose();
      }
      _check();
      results.add(DeskewPageResult(i, estimate));
      onProgress?.call(results.length, pages.length);
    }
    return results;
  }

  Future<Uint8List> preview(int pageIndex) async {
    _check();
    final page = document.pages[pageIndex];
    final scale = math.min(2, 1000 / math.max(page.width, page.height));
    final rendered = await page.render(
      fullWidth: page.width * scale,
      fullHeight: page.height * scale,
      backgroundColor: 0xFFFFFFFF,
    );
    if (rendered == null) throw StateError('Cannot render preview');
    try {
      return await compute(_png, (
        Uint8List.fromList(rendered.pixels),
        rendered.width,
        rendered.height,
      ));
    } finally {
      rendered.dispose();
    }
  }

  /// Export from a fresh copy each time; toggling results never accumulates
  /// transforms, degrades image quality, or changes the analysis snapshot.
  Future<File> prepareOutput(Map<int, double> corrections) async {
    _check();
    if (corrections.isEmpty) throw ArgumentError('No corrections selected');
    final bytes = await document.encodePdf(removeSecurity: true);
    _check();
    final outputDoc = await PdfDocument.openData(bytes);
    late final Uint8List corrected;
    try {
      await PdfDeskewTransform.apply(outputDoc, corrections);
      _check();
      corrected = await outputDoc.encodePdf(removeSecurity: true);
    } finally {
      await outputDoc.dispose();
    }
    _check();
    _temporary ??= await Directory.systemTemp.createTemp('pdflibre-deskew-');
    final raw = File(p.join(_temporary!.path, 'corrected.pdf'));
    await raw.writeAsBytes(corrected);
    _check();
    if (input.password == null) return raw;
    // Restore the original encryption and permissions, including when reordering
    // required a fresh document. Passwords never appear in process arguments.
    final source = File(p.join(_temporary!.path, 'original.pdf'));
    await source.writeAsBytes(input.bytes);
    final output = File(p.join(_temporary!.path, 'protected.pdf'));
    final args = File(p.join(_temporary!.path, 'arguments'));
    await args.writeAsString(
      [
        '--copy-encryption=${source.path}',
        '--encryption-file-password=${input.password}',
        raw.path,
        output.path,
      ].join('\n'),
    );
    final binary = qpdfPath ?? QpdfService.binaryPath;
    if (binary == null || !await File(binary).exists()) {
      throw StateError('qpdf is required to preserve password protection');
    }
    _process = await Process.start(binary, ['@${args.path}']);
    if (_cancelled) _process!.kill();
    final stdoutTask = _process!.stdout.drain<void>();
    final stderrTask = _process!.stderr.drain<void>();
    final code = await _process!.exitCode;
    await Future.wait([stdoutTask, stderrTask]);
    _process = null;
    _check();
    if (code != 0 && code != 3) {
      throw StateError('Cannot preserve PDF encryption');
    }
    return output;
  }

  Future<void> save(File prepared, String outputPath) async {
    _check();
    if (await OutputFileService.isSource(outputPath, [input.sourcePath])) {
      throw ArgumentError('The source PDF cannot be overwritten');
    }
    await prepared.copy(outputPath);
  }

  /// Caller waits for outstanding analysis/preview/export before disposal.
  Future<void> dispose() async {
    cancel();
    final doc = _document;
    _document = null;
    try {
      await doc?.dispose();
    } finally {
      final directory = _temporary;
      _temporary = null;
      if (directory != null && await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  }
}

DeskewEstimate _detect((Uint8List, int, int) input) =>
    DeskewDetector.detect(input.$1, input.$2, input.$3);

Uint8List _png((Uint8List, int, int) input) => Uint8List.fromList(
  img.encodePng(
    img.Image.fromBytes(
      width: input.$2,
      height: input.$3,
      bytes: input.$1.buffer,
      numChannels: 4,
      order: img.ChannelOrder.bgra,
    ),
  ),
);
