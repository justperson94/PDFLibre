import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdflibre/models/image_pdf.dart';
import 'package:pdflibre/services/image_pdf_service.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  final pdfium = Platform.environment['PDFIUM_PATH'];
  group(
    'Real PDF creation from images',
    skip: pdfium == null
        ? 'Set PDFIUM_PATH to run native file integration tests.'
        : false,
    () {
      late Directory dir;
      late List<PdfImageItem> items;
      setUpAll(() async {
        Pdfrx.pdfiumModulePath = pdfium;
        Pdfrx.getCacheDirectory = () => Directory.systemTemp.path;
        await PdfrxEntryFunctions.instance.compute((String? path) {
          Pdfrx.pdfiumModulePath = path;
          return true;
        }, pdfium);
        await PdfrxEntryFunctions.instance.init();
      });
      tearDownAll(() => PdfrxEntryFunctions.instance.stopBackgroundWorker());
      setUp(() async {
        dir = await Directory.systemTemp.createTemp('pdflibre_feature_test_');
        final image = img.Image(width: 400, height: 200);
        for (final pixel in image) {
          pixel.setRgb(pixel.y < 100 ? 240 : 20, 30, pixel.y < 100 ? 20 : 240);
        }
        final png = File('${dir.path}/landscape.png');
        final jpg = File('${dir.path}/landscape.jpg');
        await png.writeAsBytes(img.encodePng(image));
        await jpg.writeAsBytes(img.encodeJpg(image));
        items = await ImagePdfService.load([png.path, jpg.path]);
      });
      tearDown(() async {
        await dir.delete(recursive: true);
      });

      test(
        'JPG/PNG preserve sources; one image per page, auto orientation and clockwise rotation',
        () async {
          final original = await File(items[0].path).readAsBytes();
          final bytes = await ImagePdfService.generate([
            items[0],
            items[1].rotated(),
          ], const ImagePdfSettings());
          final doc = await PdfDocument.openData(bytes);
          try {
            expect(doc.pages, hasLength(2));
            expect(doc.pages[0].width, closeTo(841.89, 0.1));
            expect(doc.pages[1].width, closeTo(595.28, 0.1));
            final pixels = await doc.pages[1].render(
              fullWidth: 210,
              fullHeight: 297,
            );
            try {
              final left = (148 * pixels!.width + 60) * 4;
              final right = (148 * pixels.width + 150) * 4;
              expect(
                pixels.pixels[left],
                greaterThan(200),
                reason: 'Blue at left after clockwise turn',
              );
              expect(
                pixels.pixels[right + 2],
                greaterThan(200),
                reason: 'Red at right after clockwise turn',
              );
            } finally {
              pixels?.dispose();
            }
            expect(await File(items[0].path).readAsBytes(), original);
          } finally {
            await doc.dispose();
          }
        },
      );

      test(
        'Custom 17.5 mm margin and contain fit leave white paper without cropping',
        () async {
          final bytes = await ImagePdfService.generate(
            [items.first],
            const ImagePdfSettings(
              orientation: ImageOrientation.portrait,
              marginMm: 17.5,
            ),
          );
          final doc = await PdfDocument.openData(bytes);
          try {
            final pixels = await doc.pages.first.render(
              fullWidth: 420,
              fullHeight: 594,
            );
            try {
              int red(int x, int y) =>
                  pixels!.pixels[(y * pixels.width + x) * 4 + 2];
              int blue(int x, int y) =>
                  pixels!.pixels[(y * pixels.width + x) * 4];
              expect(red(34, 250), greaterThan(250));
              expect(blue(34, 250), greaterThan(250));
              expect(red(37, 250), greaterThan(200));
              expect(blue(37, 250), lessThan(40));
              expect(blue(382, 340), greaterThan(200));
            } finally {
              pixels?.dispose();
            }
          } finally {
            await doc.dispose();
          }
        },
      );

      test(
        'Invalid images, empty export and invalid margins fail before output',
        () async {
          final bad = File('${dir.path}/broken.png');
          await bad.writeAsString('not an image');
          await expectLater(
            ImagePdfService.load([bad.path]),
            throwsFormatException,
          );
          expect(
            () => ImagePdfService.generate([], const ImagePdfSettings()),
            throwsArgumentError,
          );
          for (final margin in [-1.0, 105.0, double.nan, double.infinity]) {
            expect(
              () => ImagePdfService.generate(
                items,
                ImagePdfSettings(marginMm: margin),
              ),
              throwsArgumentError,
            );
          }
        },
      );

      test('EXIF orientation is normalized consistently', () async {
        final image = img.Image(width: 80, height: 40);
        img.fill(image, color: img.ColorRgb8(0, 120, 200));
        image.exif.imageIfd.orientation = 6;
        final file = File('${dir.path}/phone.jpg');
        await file.writeAsBytes(img.encodeJpg(image));
        final loaded = (await ImagePdfService.load([file.path])).single;
        expect(loaded.width, 40);
        expect(loaded.height, 80);
        expect(loaded.aspectRatio, 0.5);
      });
    },
  );
}
