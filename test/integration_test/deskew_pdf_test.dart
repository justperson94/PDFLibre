import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdflibre/services/deskew_detector.dart';
import 'package:pdflibre/services/deskew_service.dart';
import 'package:pdflibre/services/pdf_deskew_transform.dart';
import 'package:pdfrx/pdfrx.dart';

import '../unit/deskew_detector_test.dart' show textPage;

Future<Uint8List> fixture() async {
  final pdf = pw.Document();
  for (final degrees in [2.8, 0.0]) {
    final image = img.copyRotate(textPage(), angle: degrees);
    final png = Uint8List.fromList(img.encodePng(image));
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(
          image.width.toDouble(),
          image.height.toDouble(),
        ),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.fill),
      ),
    );
  }
  final blank = img.Image(width: 20, height: 20, numChannels: 4);
  img.fill(blank, color: img.ColorRgba8(255, 255, 255, 255));
  pdf.addPage(
    pw.Page(
      build: (_) =>
          pw.Image(pw.MemoryImage(Uint8List.fromList(img.encodePng(blank)))),
    ),
  );
  pdf.addPage(pw.Page(build: (_) => pw.Text('ORIGINAL SEARCHABLE TEXT 12345')));
  return pdf.save();
}

Future<DeskewEstimate> detectPage(PdfPage page) async {
  final image = await page.render(
    fullWidth: page.width,
    fullHeight: page.height,
    backgroundColor: 0xFFFFFFFF,
  );
  try {
    return DeskewDetector.detect(image!.pixels, image.width, image.height);
  } finally {
    image?.dispose();
  }
}

void main() {
  final pdfium = Platform.environment['PDFIUM_PATH'];
  final qpdf = Platform.environment['QPDF_PATH'];
  group(
    'native PDF straightening',
    () {
      late Directory temp;
      late Uint8List bytes;
      setUpAll(() async {
        Pdfrx.pdfiumModulePath = pdfium;
        Pdfrx.getCacheDirectory = () => Directory.systemTemp.path;
        await PdfrxEntryFunctions.instance.compute((String? path) {
          Pdfrx.pdfiumModulePath = path;
        }, pdfium);
        await PdfrxEntryFunctions.instance.init();
        temp = await Directory.systemTemp.createTemp('pdflibre-deskew-test-');
        bytes = await fixture();
        await File('${temp.path}/original.pdf').writeAsBytes(bytes);
        final example = Platform.environment['PDFLIBRE_DESKEW_FIXTURE_OUT'];
        if (example != null) await File(example).writeAsBytes(bytes);
      });
      tearDownAll(() async {
        await temp.delete(recursive: true);
        await PdfrxEntryFunctions.instance.stopBackgroundWorker();
      });
      DeskewInput input({
        Uint8List? data,
        String? password,
        List<int> order = const [0, 1, 2, 3],
        Map<int, int> rotations = const {},
      }) => DeskewInput(
        bytes: data ?? bytes,
        sourcePath: '${temp.path}/original.pdf',
        pageOrder: order,
        rotations: rotations,
        password: password,
      );

      test(
        'saved scan is level, untouched pages and selectable text survive',
        () async {
          final session = DeskewSession(input());
          try {
            final results = await session.analyze([0, 1, 2]);
            expect(results[0].estimate.degrees, closeTo(-2.8, .2));
            expect(results[0].estimate.status, DeskewStatus.correction);
            expect(results[1].estimate.status, DeskewStatus.aligned);
            expect(results[2].estimate.status, DeskewStatus.uncertain);
            final originalWidth = session.document.pages[0].width;
            final originalText =
                (await session.document.pages[3].loadText())!.fullText;
            final result = await session.prepareOutput({
              0: results[0].estimate.degrees,
            });
            final saved = '${temp.path}/saved.pdf';
            await session.save(result, saved);
            final document = await PdfDocument.openFile(saved);
            try {
              expect(document.pages, hasLength(4));
              expect(document.pages[0].width, greaterThan(originalWidth));
              expect(
                (await detectPage(document.pages[0])).status,
                DeskewStatus.aligned,
              );
              expect(document.pages[1].width, session.document.pages[1].width);
              expect(
                document.pages[1].height,
                session.document.pages[1].height,
              );
              final before = await session.document.pages[1].render();
              final after = await document.pages[1].render();
              try {
                expect(after!.pixels, before!.pixels);
              } finally {
                before?.dispose();
                after?.dispose();
              }
              expect(
                (await document.pages[3].loadText())!.fullText,
                originalText,
              );
              expect(
                await File('${temp.path}/original.pdf').readAsBytes(),
                bytes,
              );
              if (qpdf != null) {
                final check = await Process.run(qpdf, ['--check', saved]);
                expect(
                  check.exitCode,
                  0,
                  reason: '${check.stdout} ${check.stderr}',
                );
              }
            } finally {
              await document.dispose();
            }
          } finally {
            await session.dispose();
          }
        },
      );

      test(
        'arbitrary transform preserves searchable text and page count',
        () async {
          final document = await PdfDocument.openData(bytes);
          try {
            await PdfDeskewTransform.apply(document, {3: -4.2});
            final reopened = await PdfDocument.openData(
              await document.encodePdf(),
            );
            try {
              expect(reopened.pages, hasLength(4));
              expect(
                (await reopened.pages[3].loadText())!.fullText,
                contains('ORIGINAL SEARCHABLE TEXT 12345'),
              );
            } finally {
              await reopened.dispose();
            }
          } finally {
            await document.dispose();
          }
        },
      );

      test(
        'existing order and 90 degree rotations are included in snapshot',
        () async {
          final session = DeskewSession(
            input(order: [3, 0, 2, 1], rotations: {1: 90}),
          );
          try {
            await session.open();
            expect(
              (await session.document.pages[0].loadText())!.fullText,
              contains('ORIGINAL SEARCHABLE TEXT'),
            );
            expect(session.document.pages[3].width, 1000);
            expect(session.document.pages[3].height, 720);
            final output = await session.prepareOutput({1: -2.8});
            final doc = await PdfDocument.openFile(output.path);
            try {
              expect(
                (await doc.pages[0].loadText())!.fullText,
                contains('ORIGINAL SEARCHABLE TEXT'),
              );
              expect(
                (await detectPage(doc.pages[1])).status,
                DeskewStatus.aligned,
              );
              expect(doc.pages[3].width, 1000);
            } finally {
              await doc.dispose();
            }
          } finally {
            await session.dispose();
          }
        },
      );

      test(
        'source overwrite, invalid angles and cancellation are rejected',
        () async {
          final session = DeskewSession(input());
          try {
            await session.open();
            await expectLater(
              PdfDeskewTransform.apply(session.document, {0: double.nan}),
              throwsArgumentError,
            );
            await expectLater(
              PdfDeskewTransform.apply(session.document, {4: 1}),
              throwsArgumentError,
            );
            final file = await session.prepareOutput({0: -2.8});
            final temporaryPath = file.path;
            await expectLater(
              session.save(file, input().sourcePath),
              throwsArgumentError,
            );
            session.cancel();
            await expectLater(
              session.prepareOutput({0: -2.8}),
              throwsA(isA<DeskewCancelled>()),
            );
            await session.dispose();
            expect(await File(temporaryPath).exists(), isFalse);
            expect(await File(input().sourcePath).readAsBytes(), bytes);
          } finally {
            await session.dispose();
          }
        },
      );

      test('password survives reordered corrected output', () async {
        final encrypted = '${temp.path}/encrypted.pdf';
        final result = await Process.run(qpdf!, [
          '--encrypt',
          'deskew-test',
          'owner-test',
          '256',
          '--',
          '${temp.path}/original.pdf',
          encrypted,
        ]);
        expect(result.exitCode, 0);
        final session = DeskewSession(
          input(
            data: await File(encrypted).readAsBytes(),
            password: 'deskew-test',
            order: [3, 0, 1, 2],
          ),
          qpdfPath: qpdf,
        );
        try {
          await session.open();
          final output = await session.prepareOutput({1: -2.8});
          expect(
            (await Process.run(qpdf, ['--check', output.path])).exitCode,
            isNot(0),
          );
          expect(
            (await Process.run(qpdf, [
              '--password=deskew-test',
              '--check',
              output.path,
            ])).exitCode,
            0,
          );
          final doc = await PdfDocument.openFile(
            output.path,
            passwordProvider: () => 'deskew-test',
          );
          try {
            expect(doc.pages, hasLength(4));
            expect(
              (await detectPage(doc.pages[1])).status,
              DeskewStatus.aligned,
            );
          } finally {
            await doc.dispose();
          }
        } finally {
          await session.dispose();
        }
      }, skip: qpdf == null);
    },
    skip: pdfium == null
        ? 'Set PDFIUM_PATH for native PDF verification'
        : false,
  );
}
