import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/providers/pdf_provider.dart';
import 'package:pdflibre/services/compression_service.dart';
import 'package:pdfrx/pdfrx.dart';

import '../helpers/test_pdf.dart';

void main() {
  final pdfium = Platform.environment['PDFIUM_PATH'];
  final qpdf = Platform.environment['QPDF_PATH'];

  group(
    'Edited document replacement and compression',
    skip: pdfium == null || qpdf == null
        ? 'Set PDFIUM_PATH and QPDF_PATH for native integration tests.'
        : false,
    () {
      setUpAll(() async {
        Pdfrx.pdfiumModulePath = pdfium;
        Pdfrx.getCacheDirectory = () => Directory.systemTemp.path;
        await PdfrxEntryFunctions.instance.compute((String? path) {
          Pdfrx.pdfiumModulePath = path;
        }, pdfium);
        await PdfrxEntryFunctions.instance.init();
      });
      tearDownAll(() => PdfrxEntryFunctions.instance.stopBackgroundWorker());

      for (final failure in ['corrupt', 'missing', 'password-cancel']) {
        test(
          '$failure retains the encrypted source and exported edits',
          () async {
            final dir = await Directory.systemTemp.createTemp(
              'pdflibre_integrated_',
            );
            final provider = PdfProvider();
            CompressionResult? result;
            try {
              final raw = File('${dir.path}/raw.pdf');
              await raw.writeAsBytes(buildSequentialPdf(3));
              final source = File('${dir.path}/protected.pdf');
              final encryption = await Process.run(qpdf!, [
                '--encrypt',
                'test-pass',
                'test-pass',
                '256',
                '--',
                raw.path,
                source.path,
              ]);
              expect(encryption.exitCode, 0);
              final original = await source.readAsBytes();
              expect(
                await provider.loadPdf(
                  source.path,
                  passwordProvider: () => 'test-pass',
                ),
                isTrue,
              );
              provider.applyReorder(2, 0);
              provider.applyRotation(2, clockwise: true);
              provider.setPage(2);

              var replacement = '${dir.path}/missing.pdf';
              if (failure == 'corrupt') {
                replacement = '${dir.path}/corrupt.pdf';
                await File(replacement).writeAsString('not a PDF');
              } else if (failure == 'password-cancel') {
                replacement = '${dir.path}/another-protected.pdf';
                await source.copy(replacement);
              }
              expect(
                await provider.loadPdf(
                  replacement,
                  passwordProvider: () => null,
                ),
                isFalse,
              );
              expect(provider.originalPdfBytes, original);
              expect(provider.currentPassword, 'test-pass');
              expect(provider.currentPage, 2);
              expect(provider.pageOrder, [2, 0, 1]);

              result = await CompressionJob(binaryPath: qpdf, tempRoot: dir)
                  .run(
                    CompressionInput(
                      bytes: provider.originalPdfBytes!,
                      sourcePath: provider.originalFilePath,
                      password: provider.currentPassword,
                      pageOrder: provider.pageOrder,
                      rotations: provider.rotations,
                    ),
                    mode: CompressionMode.lossless,
                  );
              final saved = File('${dir.path}/saved.pdf');
              await result.saveTo(saved.path, sourcePath: source.path);
              expect(
                await saved.readAsBytes(),
                await result.output.readAsBytes(),
              );
              final doc = await PdfDocument.openFile(
                saved.path,
                passwordProvider: () => 'test-pass',
              );
              try {
                expect(doc.isEncrypted, isTrue);
                expect(doc.pages.map((p) => (p.width, p.height)), [
                  (200.0, 102.0),
                  (100.0, 200.0),
                  (101.0, 200.0),
                ]);
              } finally {
                await doc.dispose();
              }
              expect(await source.readAsBytes(), original);
              await result.dispose();
              expect(await result.directory.exists(), isFalse);
              expect(await saved.exists(), isTrue);
            } finally {
              provider.dispose();
              await result?.dispose();
              await dir.delete(recursive: true);
            }
          },
        );
      }
    },
  );
}
