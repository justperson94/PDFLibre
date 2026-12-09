import 'dart:io';
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import '../models/page_correction.dart';
import 'output_file_service.dart';
import 'pdf_deskew_transform.dart';
import 'qpdf_service.dart';
import 'pdf_service.dart';

/// Immutable edit snapshot. All maps use original, zero-based page indices.
class PdfEditInput {
  PdfEditInput({
    required this.bytes,
    required this.sourcePath,
    required List<int> pageOrder,
    Map<int, int> rotations = const {},
    Map<int, PageCorrection> corrections = const {},
    this.password,
  }) : pageOrder = List.unmodifiable(pageOrder),
       rotations = Map.unmodifiable(rotations),
       corrections = Map.unmodifiable(corrections);
  final Uint8List bytes;
  final String sourcePath;
  final List<int> pageOrder;
  final Map<int, int> rotations;
  final Map<int, PageCorrection> corrections;
  final String? password;
}

/// Shared vector-preserving path for viewer, deskew, export and compression.
class PdfEditService {
  static Future<PdfDocument> open(
    PdfEditInput input, {
    List<int>? displayPages,
  }) async {
    final source = await PdfDocument.openData(
      input.bytes,
      passwordProvider: input.password == null ? null : () => input.password,
    );
    PdfDocument? target;
    var keepSource = false;
    try {
      if (input.pageOrder.length != source.pages.length ||
          input.pageOrder.toSet().length != source.pages.length ||
          input.pageOrder.any((i) => i < 0 || i >= source.pages.length)) {
        throw ArgumentError('Invalid page order');
      }
      final order = displayPages == null
          ? input.pageOrder
          : [for (final i in displayPages) input.pageOrder[i]];
      if (displayPages == null &&
          input.pageOrder.indexed.every((e) => e.$1 == e.$2) &&
          input.rotations.values.every((a) => a % 360 == 0)) {
        // Fine rotation can edit this fresh copy in place, retaining the
        // document-level outline and metadata when page order is unchanged.
        await PdfPageTransform.apply(source, input.corrections);
        keepSource = true;
        return source;
      }
      target = await PdfDocument.createNew(sourceName: 'edited.pdf');
      target.pages = [
        for (final i in order)
          source.pages[i].rotatedBy(
            PdfPageRotation.values[(((input.rotations[i] ?? 0) % 360) ~/ 90) %
                4],
          ),
      ];
      await target.assemble();
      // pdfrx 2.2 retains source-backed wrappers until every page is reloaded.
      await target.reloadPages(
        pageNumbersToReload: List.generate(target.pages.length, (i) => i + 1),
      );
      await PdfPageTransform.apply(target, {
        for (final e in order.indexed)
          if (input.corrections.containsKey(e.$2))
            e.$1: input.corrections[e.$2]!,
      });
      final result = target;
      target = null;
      return result;
    } finally {
      await target?.dispose();
      if (!keepSource) await source.dispose();
    }
  }

  static Future<Uint8List> encode(
    PdfEditInput input, {
    List<int>? displayPages,
    bool preserveEncryption = true,
    String? qpdfPath,
  }) async {
    final document = await open(input, displayPages: displayPages);
    late final Uint8List bytes;
    try {
      bytes = await document.encodePdf(removeSecurity: true);
    } finally {
      await document.dispose();
    }
    return preserveEncryption
        ? protect(bytes, input, qpdfPath: qpdfPath)
        : bytes;
  }

  static Future<Uint8List> protect(
    Uint8List bytes,
    PdfEditInput input, {
    String? qpdfPath,
  }) async {
    if (input.password == null) return bytes;
    final binary = qpdfPath ?? QpdfService.binaryPath;
    if (binary == null) {
      throw StateError('qpdf is required to preserve encryption');
    }
    if (input.password!.contains('\n') || input.password!.contains('\r')) {
      throw const FormatException('Unsupported newline in PDF password');
    }
    final temp = await Directory.systemTemp.createTemp('pdflibre-edit-');
    try {
      final source = File('${temp.path}/source.pdf');
      final raw = File('${temp.path}/raw.pdf');
      final output = File('${temp.path}/protected.pdf');
      await source.writeAsBytes(input.bytes);
      await raw.writeAsBytes(bytes);
      final args = File('${temp.path}/arguments');
      await args.writeAsString(
        [
          '--copy-encryption=${source.path}',
          '--encryption-file-password=${input.password}',
          raw.path,
          output.path,
        ].join('\n'),
      );
      final result = await Process.run(binary, ['@${args.path}']);
      if (result.exitCode != 0 && result.exitCode != 3) {
        throw StateError('Cannot preserve PDF encryption');
      }
      return await output.readAsBytes();
    } finally {
      await temp.delete(recursive: true);
    }
  }

  static Future<void> save(
    PdfEditInput input,
    String path, {
    List<int>? displayPages,
    String? qpdfPath,
  }) async {
    if (await OutputFileService.isSource(path, [input.sourcePath])) {
      throw ArgumentError('The source PDF cannot be overwritten');
    }
    final bytes = await encode(
      input,
      displayPages: displayPages,
      qpdfPath: qpdfPath,
    );
    await File(path).writeAsBytes(bytes);
  }

  /// Reuses one edited document across individual splits of a large PDF.
  static Future<void> savePages(
    PdfDocument document,
    PdfEditInput input,
    List<int> displayPages,
    String path, {
    String? qpdfPath,
  }) async {
    if (await OutputFileService.isSource(path, [input.sourcePath])) {
      throw ArgumentError('The source PDF cannot be overwritten');
    }
    final bytes = await PdfService.splitPages(
      source: document,
      pageIndices: displayPages,
    );
    await File(
      path,
    ).writeAsBytes(await protect(bytes, input, qpdfPath: qpdfPath));
  }
}
