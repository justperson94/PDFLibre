import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdflibre/models/image_pdf.dart';
import 'package:pdflibre/services/compression_service.dart';
import 'package:pdflibre/services/image_pdf_service.dart';
import 'package:pdflibre/services/output_file_service.dart';
import 'package:pdfrx/pdfrx.dart';

import '../helpers/test_pdf.dart';

void main() {
  final pdfium = Platform.environment['PDFIUM_PATH'];
  final qpdf = Platform.environment['QPDF_PATH'];
  group(
    'Real PDF creation and compression',
    skip: pdfium == null || qpdf == null
        ? 'Set PDFIUM_PATH and QPDF_PATH to run native file integration tests.'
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

      test(
        'Both compression modes use measured bytes; save copies exact result and dispose removes temp',
        () async {
          final bytes = await ImagePdfService.generate(
            items,
            const ImagePdfSettings(),
          );
          final source = File('${dir.path}/input.pdf');
          await source.writeAsBytes(bytes);
          for (final mode in CompressionMode.values) {
            final result = await CompressionJob(binaryPath: qpdf, tempRoot: dir)
                .run(
                  CompressionInput(
                    bytes: bytes,
                    sourcePath: source.path,
                    pageOrder: [0, 1],
                  ),
                  mode: mode,
                  quality: 65,
                );
            final resultBytes = await result.output.readAsBytes();
            expect(result.size, resultBytes.length);
            expect(result.originalSize, bytes.length);
            final saved = File('${dir.path}/${mode.name}.pdf');
            await result.saveTo(saved.path, sourcePath: source.path);
            expect(await saved.readAsBytes(), resultBytes);
            final doc = await PdfDocument.openFile(saved.path);
            expect(doc.pages, hasLength(2));
            await doc.dispose();
            await result.dispose();
            await result.dispose();
            expect(await result.directory.exists(), isFalse);
            expect(await saved.exists(), isTrue);
            expect(await source.readAsBytes(), bytes);
          }
        },
      );

      test(
        'Compression preserves current page order and rotations, including encryption',
        () async {
          final raw = File('${dir.path}/raw.pdf');
          await raw.writeAsBytes(buildSequentialPdf(3));
          final encrypted = File('${dir.path}/encrypted.pdf');
          final encryption = await Process.run(qpdf!, [
            '--encrypt',
            'test-pass',
            'test-pass',
            '256',
            '--',
            raw.path,
            encrypted.path,
          ]);
          expect(encryption.exitCode, 0);
          final bytes = await encrypted.readAsBytes();
          final result = await CompressionJob(binaryPath: qpdf, tempRoot: dir)
              .run(
                CompressionInput(
                  bytes: bytes,
                  sourcePath: encrypted.path,
                  password: 'test-pass',
                  pageOrder: [2, 0, 1],
                  rotations: {2: 90},
                ),
                mode: CompressionMode.lossless,
              );
          final doc = await PdfDocument.openFile(
            result.output.path,
            passwordProvider: () => 'test-pass',
          );
          try {
            expect(doc.pages, hasLength(3));
            expect(doc.pages[0].width, 200);
            expect(doc.pages[0].height, 102);
            expect(doc.pages[1].width, 100);
            expect(doc.isEncrypted, isTrue);
          } finally {
            await doc.dispose();
            await result.dispose();
          }
        },
      );

      test(
        'Malformed input and pre-cancellation clean all job files',
        () async {
          final input = CompressionInput(
            bytes: items.first.bytes,
            sourcePath: 'bad.pdf',
          );
          final before = await dir.list().map((e) => e.path).toList();
          await expectLater(
            CompressionJob(
              binaryPath: qpdf,
              tempRoot: dir,
            ).run(input, mode: CompressionMode.lossless),
            throwsException,
          );
          final job = CompressionJob(binaryPath: qpdf, tempRoot: dir)..cancel();
          await expectLater(
            job.run(input, mode: CompressionMode.lossless),
            throwsA(isA<CompressionCancelled>()),
          );
          expect(
            await dir.list().map((e) => e.path).toList(),
            unorderedEquals(before),
          );
        },
      );

      test(
        'Cancellation kills an active subprocess and removes partial output',
        () async {
          if (Platform.isWindows) return;
          final script = File('${dir.path}/slow-qpdf');
          await script.writeAsString('#!/bin/sh\nexec /bin/sleep 30\n');
          await Process.run('/bin/chmod', ['+x', script.path]);
          final job = CompressionJob(binaryPath: script.path, tempRoot: dir);
          final timer = Timer(const Duration(milliseconds: 250), job.cancel);
          final watch = Stopwatch()..start();
          try {
            await expectLater(
              job.run(
                CompressionInput(
                  bytes: buildSequentialPdf(1),
                  sourcePath: 'input.pdf',
                ),
                mode: CompressionMode.lossless,
              ),
              throwsA(isA<CompressionCancelled>()),
            );
            expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
            expect(
              await dir.list().where((e) => e is Directory).toList(),
              isEmpty,
            );
          } finally {
            timer.cancel();
          }
        },
      );

      test('Source protection also catches a symlink', () async {
        final source = File('${dir.path}/source.pdf');
        await source.writeAsBytes(buildSequentialPdf(1));
        final result = await CompressionJob(binaryPath: qpdf, tempRoot: dir)
            .run(
              CompressionInput(
                bytes: await source.readAsBytes(),
                sourcePath: source.path,
              ),
              mode: CompressionMode.lossless,
            );
        try {
          await expectLater(
            result.saveTo(source.path, sourcePath: source.path),
            throwsArgumentError,
          );
          if (!Platform.isWindows) {
            final link = Link('${dir.path}/link.pdf');
            await link.create(source.path);
            expect(
              await OutputFileService.isSource(link.path, [source.path]),
              isTrue,
            );
          }
        } finally {
          await result.dispose();
        }
      });
    },
  );
}
