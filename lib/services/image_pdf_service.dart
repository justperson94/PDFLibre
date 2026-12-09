import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/widgets.dart' as pw;

import '../models/image_pdf.dart';

/// Imports validated JPG/PNG files and creates one PDF page per image.
class ImagePdfService {
  static bool supports(String path) =>
      const ['.jpg', '.jpeg', '.png'].contains(p.extension(path).toLowerCase());

  static Future<List<PdfImageItem>> load(List<String> paths) =>
      compute(_load, paths);

  static List<PdfImageItem> _load(List<String> paths) {
    final items = <PdfImageItem>[];
    for (final path in paths) {
      if (!supports(path)) throw FormatException('Unsupported image', path);
      var bytes = File(path).readAsBytesSync();
      final decoder = img.findDecoderForData(bytes);
      if (decoder is! img.JpegDecoder && decoder is! img.PngDecoder) {
        throw FormatException('Invalid JPG/PNG', path);
      }
      var decoded = decoder!.decode(bytes);
      if (decoded == null) throw FormatException('Invalid image', path);
      // Bake EXIF orientation once so Flutter and the PDF agree, including
      // mirrored photos. Other JPEGs retain their original compressed bytes.
      if (decoded.exif.imageIfd.hasOrientation &&
          decoded.exif.imageIfd.orientation != 1) {
        decoded = img.bakeOrientation(decoded);
        bytes = Uint8List.fromList(img.encodePng(decoded));
      }
      final thumbnail = img.copyResize(
        decoded,
        width: math.min(320, decoded.width),
      );
      items.add(
        PdfImageItem(
          id: '${DateTime.now().microsecondsSinceEpoch}-${items.length}',
          path: path,
          bytes: bytes,
          thumbnail: Uint8List.fromList(img.encodePng(thumbnail)),
          width: decoded.width,
          height: decoded.height,
        ),
      );
    }
    return items;
  }

  static Future<Uint8List> generate(
    List<PdfImageItem> items,
    ImagePdfSettings settings,
  ) {
    if (items.isEmpty) throw ArgumentError('No images');
    if (!settings.isValid) throw ArgumentError('Invalid margin');
    return compute(_generate, (List<PdfImageItem>.of(items), settings));
  }

  static Future<Uint8List> _generate(
    (List<PdfImageItem>, ImagePdfSettings) request,
  ) async {
    final (items, settings) = request;
    final doc = pw.Document();
    for (final item in items) {
      final format = settings.formatFor(item);
      final availableWidth = format.availableWidth;
      final availableHeight = format.availableHeight;
      final imageWidth = item.quarterTurns.isEven ? item.width : item.height;
      final imageHeight = item.quarterTurns.isEven ? item.height : item.width;
      final scale = math.min(
        availableWidth / imageWidth,
        availableHeight / imageHeight,
      );
      final image = pw.Image(
        pw.MemoryImage(item.bytes),
        width: item.width * scale,
        height: item.height * scale,
      );
      doc.addPage(
        pw.Page(
          pageFormat: format,
          build: (_) => pw.Center(
            child: pw.Transform.rotateBox(
              angle: -item.quarterTurns * math.pi / 2,
              child: image,
            ),
          ),
        ),
      );
    }
    return doc.save();
  }
}
