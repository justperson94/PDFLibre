import 'dart:ffi';

import '../models/page_correction.dart';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

typedef _Handle = Pointer<Void>;
typedef _LoadC = _Handle Function(_Handle, Int32);
typedef _Load = _Handle Function(_Handle, int);
typedef _CloseC = Void Function(_Handle);
typedef _Close = void Function(_Handle);
typedef _BoundsC = Int32 Function(_Handle, Pointer<Float>);
typedef _Bounds = int Function(_Handle, Pointer<Float>);
typedef _TransformC = Int32 Function(_Handle, Pointer<Float>, Pointer<Float>);
typedef _Transform = int Function(_Handle, Pointer<Float>, Pointer<Float>);
typedef _BoxC = Void Function(_Handle, Float, Float, Float, Float);
typedef _Box = void Function(_Handle, double, double, double, double);
typedef _AnnotC =
    Void Function(_Handle, Double, Double, Double, Double, Double, Double);
typedef _Annot =
    void Function(_Handle, double, double, double, double, double, double);

/// Uses the PDFium already shipped by pdfrx, preserving text and compressed
/// images. Calls are serialized with pdfrx through useNativeDocumentHandle.
/// The canvas grows to include every corner of the original visible page.
class PdfPageTransform {
  static DynamicLibrary _module() {
    if (Pdfrx.pdfiumModulePath != null) {
      return DynamicLibrary.open(Pdfrx.pdfiumModulePath!);
    }
    if (Platform.isMacOS) return DynamicLibrary.process();
    if (Platform.isWindows) return DynamicLibrary.open('pdfium.dll');
    if (Platform.isLinux) {
      return DynamicLibrary.open(
        p.join(p.dirname(Platform.resolvedExecutable), 'lib', 'libpdfium.so'),
      );
    }
    throw UnsupportedError('Desktop PDFium is required');
  }

  static Future<void> apply(
    PdfDocument document,
    Map<int, PageCorrection> corrections,
  ) async {
    for (final entry in corrections.entries) {
      if (entry.key < 0 ||
          entry.key >= document.pages.length ||
          !entry.value.degrees.isFinite ||
          entry.value.degrees.abs() > 180) {
        throw ArgumentError('Invalid rotation page or angle');
      }
    }
    if (corrections.isEmpty) return;
    final lib = _module();
    final load = lib.lookupFunction<_LoadC, _Load>('FPDF_LoadPage');
    final close = lib.lookupFunction<_CloseC, _Close>('FPDF_ClosePage');
    final bounds = lib.lookupFunction<_BoundsC, _Bounds>(
      'FPDF_GetPageBoundingBox',
    );
    final transform = lib.lookupFunction<_TransformC, _Transform>(
      'FPDFPage_TransFormWithClip',
    );
    final media = lib.lookupFunction<_BoxC, _Box>('FPDFPage_SetMediaBox');
    final crop = lib.lookupFunction<_BoxC, _Box>('FPDFPage_SetCropBox');
    final annots = lib.lookupFunction<_AnnotC, _Annot>(
      'FPDFPage_TransformAnnots',
    );
    // Matching malloc/free from the same C runtime; no additional Dart package.
    final runtime = Platform.isWindows
        ? DynamicLibrary.open('msvcrt.dll')
        : DynamicLibrary.process();
    final allocate = runtime
        .lookupFunction<
          Pointer<Void> Function(IntPtr),
          Pointer<Void> Function(int)
        >('malloc');
    final release = runtime
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('free');
    final memory = allocate(40);
    if (memory == nullptr) throw StateError('Cannot allocate PDF transform');
    final matrix = memory.cast<Float>();
    final rect = matrix + 6;
    try {
      await document.useNativeDocumentHandle((address) {
        final doc = Pointer<Void>.fromAddress(address);
        for (final entry in corrections.entries) {
          if (entry.value.degrees.abs() < .001) continue;
          final page = load(doc, entry.key);
          if (page == nullptr) throw StateError('Cannot load PDF page');
          try {
            if (bounds(page, rect) == 0) {
              throw StateError('Cannot read page bounds');
            }
            // FS_RECTF fields: left, top, right, bottom (unrotated PDF space).
            final left = rect[0],
                top = rect[1],
                right = rect[2],
                bottom = rect[3];
            final w = right - left, h = top - bottom;
            if (w <= 0 || h <= 0) throw StateError('Invalid page bounds');
            final radians = -entry.value.degrees * math.pi / 180;
            final a = math.cos(radians), b = math.sin(radians), c = -b, d = a;
            final newWidth = entry.value.keepAll
                ? w * a.abs() + h * b.abs()
                : w;
            final newHeight = entry.value.keepAll
                ? w * b.abs() + h * a.abs()
                : h;
            final cx = (left + right) / 2, cy = (top + bottom) / 2;
            final e = newWidth / 2 - a * cx - c * cy;
            final f = newHeight / 2 - b * cx - d * cy;
            // Preserve the original crop before enlarging the page, so hidden
            // material outside the original visible area cannot be revealed.
            if (transform(page, nullptr, rect) == 0) {
              throw StateError('Cannot clip page');
            }
            matrix.asTypedList(6).setAll(0, [a, b, c, d, e, f]);
            if (transform(page, matrix, nullptr) == 0) {
              throw StateError('Cannot transform page');
            }
            annots(page, a, b, c, d, e, f);
            media(page, 0, 0, newWidth, newHeight);
            crop(page, 0, 0, newWidth, newHeight);
            // TransFormWithClip updates content streams directly. Calling
            // GenerateContent here would overwrite them with parsed objects.
          } finally {
            close(page);
          }
        }
      });
      await document.reloadPages(
        // pdfrx 2.2's partial reload assigns loaded pages from index zero.
        // Explicitly refresh all pages to preserve order and page identities.
        pageNumbersToReload: List.generate(document.pages.length, (i) => i + 1),
      );
    } finally {
      release(memory);
    }
  }
}

/// Compatibility adapter for automatic deskew proposals.
class PdfDeskewTransform {
  static Future<void> apply(PdfDocument document, Map<int, double> angles) =>
      PdfPageTransform.apply(document, {
        for (final e in angles.entries) e.key: PageCorrection(e.value),
      });
}
