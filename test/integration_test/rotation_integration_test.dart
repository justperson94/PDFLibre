import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';
import 'package:pdflibre/models/edit_command.dart';
import 'package:pdflibre/models/page_correction.dart';
import 'package:pdflibre/providers/history_provider.dart';
import 'package:pdflibre/providers/pdf_provider.dart';
import 'package:pdflibre/services/compression_service.dart';
import 'package:pdflibre/services/deskew_detector.dart';
import 'package:pdflibre/services/deskew_service.dart';
import 'package:pdflibre/services/pdf_edit_service.dart';
import 'package:pdflibre/services/pdf_service.dart';
import 'deskew_pdf_test.dart' show fixture, detectPage;

void main() {
  final pdfium = Platform.environment['PDFIUM_PATH'];
  final qpdf = Platform.environment['QPDF_PATH'];
  group(
    'integrated rotation output',
    () {
      late Directory temp;
      late Uint8List bytes;
      late String source;
      setUpAll(() async {
        Pdfrx.pdfiumModulePath = pdfium;
        Pdfrx.getCacheDirectory = () => Directory.systemTemp.path;
        await PdfrxEntryFunctions.instance.compute((String? path) {
          Pdfrx.pdfiumModulePath = path;
        }, pdfium);
        await PdfrxEntryFunctions.instance.init();
        temp = await Directory.systemTemp.createTemp('pdflibre-integrated-');
        bytes = await fixture();
        source = '${temp.path}/source.pdf';
        await File(source).writeAsBytes(bytes);
      });
      tearDownAll(() async {
        await temp.delete(recursive: true);
        await PdfrxEntryFunctions.instance.stopBackgroundWorker();
      });
      PdfEditInput input({
        Map<int, PageCorrection> corrections = const {},
        Map<int, int> rotations = const {},
        List<int> order = const [0, 1, 2, 3],
        Uint8List? data,
        String? password,
      }) => PdfEditInput(
        bytes: data ?? bytes,
        sourcePath: source,
        pageOrder: order,
        rotations: rotations,
        corrections: corrections,
        password: password,
      );

      test(
        'manual 45 degrees, quarter turn and reorder preserve the same page',
        () async {
          final original = await PdfDocument.openData(bytes);
          final doc = await PdfEditService.open(
            input(
              order: [3, 0, 2, 1],
              rotations: {3: 90},
              corrections: {3: const PageCorrection(45)},
            ),
          );
          try {
            final p = original.pages[3];
            final side = (p.width + p.height) / math.sqrt(2);
            expect(doc.pages[0].width, closeTo(side, .01));
            expect(doc.pages[0].height, closeTo(side, .01));
            expect(
              (await doc.pages[0].loadText())!.fullText,
              contains('ORIGINAL SEARCHABLE TEXT'),
            );
            final a = await original.pages[1].render();
            final b = await doc.pages[3].render();
            try {
              expect(b!.pixels, a!.pixels);
            } finally {
              a?.dispose();
              b?.dispose();
            }
          } finally {
            await doc.dispose();
            await original.dispose();
          }
        },
      );

      test(
        'fixed canvas crops; keep all expands without rasterizing text',
        () async {
          final fixed = await PdfEditService.open(
            input(
              rotations: {3: 90},
              corrections: {3: const PageCorrection(27.5, keepAll: false)},
            ),
          );
          final grown = await PdfEditService.open(
            input(
              rotations: {3: 90},
              corrections: {3: const PageCorrection(27.5)},
            ),
          );
          final original = await PdfDocument.openData(bytes);
          try {
            expect(
              fixed.pages[3].width,
              closeTo(original.pages[3].height, .001),
            );
            expect(
              fixed.pages[3].height,
              closeTo(original.pages[3].width, .001),
            );
            expect(grown.pages[3].width, greaterThan(fixed.pages[3].width));
            expect(
              (await grown.pages[3].loadText())!.fullText,
              contains('SEARCHABLE'),
            );
          } finally {
            await fixed.dispose();
            await grown.dispose();
            await original.dispose();
          }
        },
      );

      test(
        'auto analyses existing correction and does not apply it twice',
        () async {
          final edits = input(corrections: {0: const PageCorrection(-2.8)});
          final session = DeskewSession(
            DeskewInput(
              bytes: bytes,
              sourcePath: source,
              pageOrder: edits.pageOrder,
              rotations: edits.rotations,
              corrections: edits.corrections,
            ),
          );
          try {
            final results = await session.analyze([0, 1, 2]);
            expect(results[0].estimate.status, DeskewStatus.aligned);
            expect(results[1].estimate.status, DeskewStatus.aligned);
            expect(results[2].estimate.status, DeskewStatus.uncertain);
          } finally {
            await session.dispose();
          }
        },
      );

      test(
        'immediate save, undo/redo and page reorder use the latest edit snapshot',
        () async {
          final pdf = PdfProvider();
          final history = HistoryProvider();
          try {
            expect(await pdf.loadPdf(source), isTrue);
            history.execute(
              CorrectPagesCommand(
                before: pdf.corrections,
                after: {
                  0: const PageCorrection(-2.8),
                  3: const PageCorrection(20),
                },
              ),
              pdf,
            );
            history.undo(pdf);
            expect(pdf.corrections, isEmpty);
            history.redo(pdf);
            history.execute(ReorderPageCommand(oldIndex: 3, newIndex: 0), pdf);
            expect(pdf.getPageCorrection(0).degrees, 20);
            final path = '${temp.path}/immediate.pdf';
            await PdfEditService.save(pdf.snapshot(), path);
            final doc = await PdfDocument.openFile(path);
            try {
              expect(
                (await doc.pages[0].loadText())!.fullText,
                contains('SEARCHABLE'),
              );
              expect(
                (await detectPage(doc.pages[1])).status,
                DeskewStatus.aligned,
              );
            } finally {
              await doc.dispose();
            }
            // Wait for the provider's separate debounced viewer to complete as well.
            final deadline = DateTime.now().add(const Duration(seconds: 10));
            while (pdf.viewerVersion < 2 && DateTime.now().isBefore(deadline)) {
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
            expect(pdf.viewerVersion, greaterThanOrEqualTo(2));
            final viewer = await PdfDocument.openData(pdf.pdfBytes!);
            try {
              expect(
                (await detectPage(viewer.pages[1])).status,
                DeskewStatus.aligned,
              );
            } finally {
              await viewer.dispose();
            }
            expect(await File(source).readAsBytes(), bytes);
            await expectLater(
              PdfEditService.save(pdf.snapshot(), source),
              throwsArgumentError,
            );
          } finally {
            pdf.dispose();
            history.dispose();
          }
        },
      );

      test(
        'split, image conversion and merge retain corrected display order',
        () async {
          final edits = input(
            order: [3, 0, 1, 2],
            corrections: {0: const PageCorrection(-2.8)},
          );
          final split = await PdfDocument.openData(
            await PdfEditService.encode(edits, displayPages: [1, 0]),
          );
          final doc = await PdfEditService.open(edits);
          try {
            expect(
              (await detectPage(split.pages[0])).status,
              DeskewStatus.aligned,
            );
            expect(
              (await split.pages[1].loadText())!.fullText,
              contains('SEARCHABLE'),
            );
            final individual = '${temp.path}/individual.pdf';
            await PdfEditService.savePages(doc, edits, [1], individual);
            final individualDoc = await PdfDocument.openFile(individual);
            try {
              expect(individualDoc.pages, hasLength(1));
              expect(
                (await detectPage(individualDoc.pages[0])).status,
                DeskewStatus.aligned,
              );
            } finally {
              await individualDoc.dispose();
            }
            final images = '${temp.path}/images';
            await PdfService.convertPagesToImages(
              document: doc,
              pageIndices: [1],
              outputDir: images,
              format: 'PNG',
              dpi: 72,
            );
            final decoded = img.decodePng(
              await File('$images/page_2.png').readAsBytes(),
            )!;
            expect(decoded.width, closeTo(doc.pages[1].width, 1));
            final pixels = decoded.getBytes(order: img.ChannelOrder.bgra);
            expect(
              DeskewDetector.detect(
                pixels,
                decoded.width,
                decoded.height,
              ).status,
              DeskewStatus.aligned,
            );
            final merged = await PdfDocument.openData(
              await PdfService.mergePages(pages: [doc.pages[1], doc.pages[0]]),
            );
            try {
              expect(
                (await detectPage(merged.pages[0])).status,
                DeskewStatus.aligned,
              );
              expect(
                (await merged.pages[1].loadText())!.fullText,
                contains('SEARCHABLE'),
              );
            } finally {
              await merged.dispose();
            }
          } finally {
            await doc.dispose();
            await split.dispose();
          }
        },
      );

      test(
        'compressed and saved corrected files preserve encryption and page order',
        () async {
          final encrypted = '${temp.path}/encrypted.pdf';
          expect(
            (await Process.run(qpdf!, [
              '--encrypt',
              'test-password',
              'owner-password',
              '256',
              '--',
              source,
              encrypted,
            ])).exitCode,
            0,
          );
          final protected = await File(encrypted).readAsBytes();
          final edits = input(
            data: protected,
            password: 'test-password',
            order: [3, 0, 1, 2],
            corrections: {0: const PageCorrection(-2.8)},
          );
          final saved = '${temp.path}/protected-output.pdf';
          await PdfEditService.save(edits, saved, qpdfPath: qpdf);
          expect(
            (await Process.run(qpdf, ['--check', saved])).exitCode,
            isNot(0),
          );
          final result = await CompressionJob(binaryPath: qpdf).run(
            CompressionInput(
              bytes: protected,
              sourcePath: encrypted,
              password: 'test-password',
              pageOrder: edits.pageOrder,
              rotations: edits.rotations,
              corrections: edits.corrections,
            ),
            mode: CompressionMode.lossless,
          );
          try {
            for (final file in [File(saved), result.original, result.output]) {
              expect(
                (await Process.run(qpdf, [
                  '--password=test-password',
                  '--check',
                  file.path,
                ])).exitCode,
                0,
              );
              expect(
                (await Process.run(qpdf, ['--check', file.path])).exitCode,
                isNot(0),
              );
              final doc = await PdfDocument.openFile(
                file.path,
                passwordProvider: () => 'test-password',
              );
              try {
                expect(
                  (await doc.pages[0].loadText())!.fullText,
                  contains('SEARCHABLE'),
                );
                expect(
                  (await detectPage(doc.pages[1])).status,
                  DeskewStatus.aligned,
                );
              } finally {
                await doc.dispose();
              }
            }
          } finally {
            await result.dispose();
          }
        },
        skip: qpdf == null,
      );
    },
    skip: pdfium == null ? 'Set PDFIUM_PATH for native verification' : false,
  );
}
