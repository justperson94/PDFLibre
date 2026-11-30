import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/providers/pdf_provider.dart';
import 'package:pdflibre/services/compression_service.dart';
import 'package:pdflibre/services/pdf_service.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  final fixture = Platform.environment['PDFLIBRE_LARGE_PDF'];
  final report = Platform.environment['PDFLIBRE_PERFORMANCE_REPORT'];
  final pdfium = Platform.environment['PDFIUM_PATH'];
  final qpdf = Platform.environment['QPDF_PATH'];
  test(
    '600-page image PDF loads, renders, edits and compresses',
    () async {
      Pdfrx.pdfiumModulePath = pdfium;
      Pdfrx.getCacheDirectory = () => Directory.systemTemp.path;
      await PdfrxEntryFunctions.instance.compute((String? path) {
        Pdfrx.pdfiumModulePath = path;
      }, pdfium);
      await PdfrxEntryFunctions.instance.init();
      final directory = await Directory.systemTemp.createTemp(
        'pdflibre_large_',
      );
      final provider = PdfProvider();
      final results = <String, dynamic>{
        'fixture_bytes': await File(fixture!).length(),
      };
      final samples = <Map<String, int>>[];
      final total = Stopwatch()..start();
      void memory(String stage) {
        results['rss_$stage'] = ProcessInfo.currentRss;
        results['peak_rss_$stage'] = ProcessInfo.maxRss;
      }

      CompressionResult? compressed;
      try {
        memory('start');
        final opening = Stopwatch()..start();
        expect(await provider.loadPdf(fixture), isTrue);
        results['open_ms'] = opening.elapsedMilliseconds;
        expect(provider.pageCount, 600);
        memory('open');
        for (final page in [0, 1, 50, 100, 200, 300, 400, 500, 598, 599]) {
          final watch = Stopwatch()..start();
          final pixels = await provider.document!.pages[page].render(
            fullWidth: 595,
            fullHeight: 842,
          );
          expect(pixels, isNotNull);
          expect(pixels!.pixels.any((v) => v != 255), isTrue);
          pixels.dispose();
          samples.add({
            'page': page + 1,
            'render_ms': watch.elapsedMilliseconds,
          });
        }
        results['renders'] = samples;
        memory('rendered');
        final splitWatch = Stopwatch()..start();
        final split = File('${directory.path}/last-first.pdf');
        await PdfService.splitToFile(
          source: provider.document!,
          pageIndices: [599, 0],
          rotations: {599: 90},
          outputPath: split.path,
        );
        results['split_ms'] = splitWatch.elapsedMilliseconds;
        final reopened = await PdfDocument.openFile(split.path);
        try {
          expect(reopened.pages.length, 2);
          expect(reopened.pages.first.width, 842);
          expect(
            (await reopened.pages.first.loadText())!.fullText,
            contains('page 600'),
          );
          expect(
            (await reopened.pages.last.loadText())!.fullText,
            contains('page 1 of'),
          );
        } finally {
          await reopened.dispose();
        }
        final compressWatch = Stopwatch()..start();
        compressed = await CompressionJob(binaryPath: qpdf, tempRoot: directory)
            .run(
              CompressionInput(
                bytes: provider.originalPdfBytes!,
                sourcePath: fixture,
                pageOrder: List.generate(600, (i) => i),
              ),
              mode: CompressionMode.lossless,
            );
        results['compress_ms'] = compressWatch.elapsedMilliseconds;
        results['compressed_bytes'] = compressed.size;
        final count = await Process.run(qpdf!, [
          '--show-npages',
          compressed.output.path,
        ]);
        expect(count.stdout.toString().trim(), '600');
        final check = await Process.run(qpdf, [
          '--check',
          compressed.output.path,
        ]);
        expect(check.exitCode, 0);
        memory('compressed');
        await compressed.dispose();
        expect(await compressed.directory.exists(), isFalse);
        // Reopen/close repeatedly; report the plateau rather than assuming GC timing.
        final cycles = <int>[];
        for (var i = 0; i < 3; i++) {
          provider.closeDocument();
          expect(await provider.loadPdf(fixture), isTrue);
          final pixels = await provider.document!.pages.last.render(
            fullWidth: 160,
            fullHeight: 226,
          );
          pixels?.dispose();
          cycles.add(ProcessInfo.currentRss);
        }
        results['reopen_rss_bytes'] = cycles;
        results['total_ms'] = total.elapsedMilliseconds;
        memory('end');
        if (report != null) {
          await File(
            report,
          ).writeAsString(const JsonEncoder.withIndent('  ').convert(results));
        }
        // ignore: avoid_print
        print('PERFORMANCE ${jsonEncode(results)}');
      } finally {
        provider.dispose();
        await compressed?.dispose();
        await directory.delete(recursive: true);
        await PdfrxEntryFunctions.instance.stopBackgroundWorker();
      }
    },
    skip: fixture == null || pdfium == null || qpdf == null,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
