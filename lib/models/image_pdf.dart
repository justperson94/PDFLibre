import 'dart:typed_data';

import 'package:pdf/pdf.dart';

enum ImagePaper { a4, letter }

enum ImageOrientation { auto, portrait, landscape }

/// Immutable image and its non-destructive rotation in the output sequence.
class PdfImageItem {
  const PdfImageItem({
    required this.id,
    required this.path,
    required this.bytes,
    required this.thumbnail,
    required this.width,
    required this.height,
    this.quarterTurns = 0,
  });

  final String id;
  final String path;
  final Uint8List bytes;
  final Uint8List thumbnail;
  final int width;
  final int height;
  final int quarterTurns;
  double get aspectRatio =>
      quarterTurns.isEven ? width / height : height / width;

  PdfImageItem rotated() => PdfImageItem(
    id: id,
    path: path,
    bytes: bytes,
    thumbnail: thumbnail,
    width: width,
    height: height,
    quarterTurns: (quarterTurns + 1) % 4,
  );
}

/// Shared layout calculations for the on-screen preview and PDF export.
class ImagePdfSettings {
  const ImagePdfSettings({
    this.paper = ImagePaper.a4,
    this.orientation = ImageOrientation.auto,
    this.marginMm = 10,
  });

  final ImagePaper paper;
  final ImageOrientation orientation;
  final double marginMm;
  PdfPageFormat get baseFormat =>
      paper == ImagePaper.a4 ? PdfPageFormat.a4 : PdfPageFormat.letter;
  double get maxMarginMm => baseFormat.width / PdfPageFormat.mm / 2;
  bool get isValid =>
      marginMm.isFinite && marginMm >= 0 && marginMm < maxMarginMm;

  PdfPageFormat formatFor(PdfImageItem item) {
    final landscape =
        orientation == ImageOrientation.landscape ||
        (orientation == ImageOrientation.auto && item.aspectRatio > 1);
    final format = landscape ? baseFormat.landscape : baseFormat.portrait;
    return format.copyWith(
      marginLeft: marginMm * PdfPageFormat.mm,
      marginRight: marginMm * PdfPageFormat.mm,
      marginTop: marginMm * PdfPageFormat.mm,
      marginBottom: marginMm * PdfPageFormat.mm,
    );
  }
}
