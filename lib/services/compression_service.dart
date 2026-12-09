import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'output_file_service.dart';
import '../models/page_correction.dart';
import 'pdf_edit_service.dart';
import 'qpdf_service.dart';

enum CompressionMode { lossless, imageQuality }

class CompressionCancelled implements Exception {}

/// Immutable source snapshot; page edits are applied before comparison.
class CompressionInput {
  const CompressionInput({
    required this.bytes,
    required this.sourcePath,
    this.password,
    this.pageOrder = const [],
    this.rotations = const {},
    this.corrections = const {},
  });
  final Uint8List bytes;
  final String sourcePath;
  final String? password;
  final List<int> pageOrder;
  final Map<int, int> rotations;
  final Map<int, PageCorrection> corrections;
}

/// Owns exactly the files shown in the result preview until saved or discarded.
class CompressionResult {
  CompressionResult._(
    this.directory,
    this.original,
    this.output,
    this.originalSize,
    this.size,
  );
  final Directory directory;
  final File original;
  final File output;
  final int originalSize;
  final int size;
  Future<void>? _disposal;
  bool get isDisposed => _disposal != null;

  Future<void> saveTo(String path, {required String sourcePath}) async {
    if (isDisposed) throw StateError('Result disposed');
    if (await OutputFileService.isSource(path, [sourcePath])) {
      throw ArgumentError('Cannot overwrite source');
    }
    await output.copy(path);
  }

  Future<void> dispose() => _disposal ??= _delete();
  Future<void> _delete() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  }
}

/// One cancellable qpdf job. Ownership of the private temp directory transfers
/// to the result only on success. Every other exit removes partial output.
class CompressionJob {
  CompressionJob({String? binaryPath, this.tempRoot})
    : _binaryPath = binaryPath ?? QpdfService.binaryPath;
  final String? _binaryPath;
  final Directory? tempRoot;
  bool _cancelled = false;
  bool _started = false;
  Process? _process;
  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _process?.kill(
      Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
    );
  }

  void _checkCancelled() {
    if (_cancelled) throw CompressionCancelled();
  }

  Future<CompressionResult> run(
    CompressionInput input, {
    required CompressionMode mode,
    int quality = 80,
  }) async {
    if (_started) throw StateError('Job already started');
    _started = true;
    _checkCancelled();
    if (quality < 1 || quality > 100) throw ArgumentError.value(quality);
    if (_binaryPath == null || !await File(_binaryPath).exists()) {
      throw const QpdfException(QpdfError.notFound, 'qpdf is unavailable');
    }
    final dir = await (tempRoot ?? Directory.systemTemp).createTemp(
      'pdflibre_compress_',
    );
    var transferred = false;
    try {
      final source = File(p.join(dir.path, 'source.pdf'));
      await source.writeAsBytes(input.bytes, flush: true);
      var original = source;
      final changedOrder = input.pageOrder.indexed.any(
        (entry) => entry.$1 != entry.$2,
      );
      final changedRotation = input.rotations.values.any((r) => r % 360 != 0);
      if (input.corrections.isNotEmpty) {
        final edits = PdfEditInput(
          bytes: input.bytes,
          sourcePath: input.sourcePath,
          pageOrder: input.pageOrder,
          rotations: input.rotations,
          corrections: input.corrections,
          password: input.password,
        );
        final bytes = await PdfEditService.encode(
          edits,
          preserveEncryption: false,
        );
        _checkCancelled();
        final raw = File(p.join(dir.path, 'corrected.pdf'));
        await raw.writeAsBytes(bytes);
        original = raw;
        if (input.password != null) {
          original = File(p.join(dir.path, 'edited.pdf'));
          await _run(dir, [
            '--copy-encryption=${source.path}',
            '--encryption-file-password=${input.password}',
            raw.path,
            original.path,
          ]);
        }
      } else if (changedOrder || changedRotation) {
        original = File(p.join(dir.path, 'edited.pdf'));
        await _run(dir, [
          if (input.password != null) '--password=${input.password}',
          source.path,
          if (changedOrder) ...[
            '--pages',
            '.',
            input.pageOrder.map((i) => i + 1).join(','),
            '--',
          ],
          for (final entry in input.pageOrder.indexed)
            if ((input.rotations[entry.$2] ?? 0) % 360 != 0)
              '--rotate=+${input.rotations[entry.$2]! % 360}:${entry.$1 + 1}',
          original.path,
        ]);
      }
      _checkCancelled();
      final output = File(p.join(dir.path, 'compressed.pdf'));
      await _run(dir, [
        if (input.password != null) '--password=${input.password}',
        '--object-streams=generate',
        '--compress-streams=y',
        '--recompress-flate',
        '--compression-level=9',
        if (mode == CompressionMode.imageQuality) ...[
          '--optimize-images',
          '--jpeg-quality=$quality',
        ],
        original.path,
        output.path,
      ]);
      _checkCancelled();
      final result = CompressionResult._(
        dir,
        original,
        output,
        await original.length(),
        await output.length(),
      );
      _checkCancelled();
      transferred = true;
      return result;
    } finally {
      if (!transferred && await dir.exists()) await dir.delete(recursive: true);
    }
  }

  Future<void> _run(Directory dir, List<String> args) async {
    _checkCancelled();
    // Passwords stay out of argv. Reject newlines in qpdf's line-based args.
    if (args.any((arg) => arg.contains('\n') || arg.contains('\r'))) {
      throw const FormatException('Unsupported newline in qpdf argument');
    }
    final argFile = File(p.join(dir.path, 'arguments'));
    await argFile.writeAsString(args.join('\n'));
    _checkCancelled();
    final process = await Process.start(_binaryPath!, ['@${argFile.path}']);
    _process = process;
    if (_cancelled) {
      process.kill(
        Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
      );
    }
    final stdoutDone = process.stdout.drain<void>();
    final stderrDone = process.stderr.transform(utf8.decoder).join();
    try {
      final exit = await process.exitCode;
      await stdoutDone;
      final error = await stderrDone;
      _checkCancelled();
      if (exit != 0 && exit != 3) {
        throw QpdfException(QpdfError.unknown, error.trim());
      }
      if (exit == 3) {
        debugPrint('[PDFLibre] Compression completed with qpdf warnings');
      }
    } finally {
      _process = null;
      if (await argFile.exists()) await argFile.delete();
    }
  }
}
