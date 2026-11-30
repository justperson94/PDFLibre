import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:pdflibre/models/page_correction.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/providers/pdf_provider.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  final fixture = Platform.environment['PDFLIBRE_LARGE_PDF'];
  final pdfium = Platform.environment['PDFIUM_PATH'];
  final report = Platform.environment['PDFLIBRE_REBUILD_REPORT'];
  final cycles =
      int.tryParse(Platform.environment['PDFLIBRE_REBUILD_CYCLES'] ?? '') ?? 3;
  test(
    'large PDF rapid edits and fine corrections settle and close cleanly',
    () async {
      Pdfrx.pdfiumModulePath = pdfium;
      Pdfrx.getCacheDirectory = () => Directory.systemTemp.path;
      await PdfrxEntryFunctions.instance.compute((String? path) {
        Pdfrx.pdfiumModulePath = path;
      }, pdfium);
      await PdfrxEntryFunctions.instance.init();
      final provider = PdfProvider();
      final samples = <int>[];
      final stages = <Map<String, Object>>[];
      final timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
        samples.add(ProcessInfo.currentRss);
      });
      final watch = Stopwatch()..start();
      try {
        expect(cycles, greaterThan(0));
        for (var cycle = 0; cycle < cycles; cycle++) {
          expect(await provider.loadPdf(fixture!), isTrue);
          for (var step = 0; step < 2; step++) {
            provider.applyReorder(0, 599);
            await Future<void>.delayed(const Duration(milliseconds: 350));
            provider.applyRotation(0, clockwise: true);
            await Future<void>.delayed(const Duration(milliseconds: 350));
            provider.applyReorder(599, 0);
            await Future<void>.delayed(const Duration(milliseconds: 350));
            provider.applyRotation(0, clockwise: false);
            await Future<void>.delayed(const Duration(milliseconds: 350));
          }
          final before = provider.viewerVersion;
          provider.applyRotation(0, clockwise: true);
          provider.applyCorrections({
            0: const PageCorrection(2.3),
            599: const PageCorrection(-1.7, keepAll: false),
          });
          final deadline = DateTime.now().add(const Duration(seconds: 15));
          while ((identical(provider.pdfBytes, provider.originalPdfBytes) ||
                  provider.viewerVersion == before) &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          expect(provider.pageOrder, List.generate(600, (i) => i));
          expect(provider.rotations, {0: 90});
          expect(provider.viewerVersion, greaterThan(before));
          expect(provider.pdfBytes, isNot(same(provider.originalPdfBytes)));
          final result = await PdfDocument.openData(provider.pdfBytes!);
          try {
            expect(result.pages, hasLength(600));
            final radians = 2.3 * math.pi / 180;
            expect(
              result.pages.first.width,
              closeTo(842 * math.cos(radians) + 595 * math.sin(radians), 1),
            );
            expect(
              result.pages.first.height,
              closeTo(595 * math.cos(radians) + 842 * math.sin(radians), 1),
            );
            expect(result.pages.last.width, closeTo(595, 1));
            expect(result.pages.last.height, closeTo(842, 1));
            expect(
              (await result.pages.first.loadText())!.fullText,
              contains('page 1 of 600'),
            );
            expect(
              (await result.pages.last.loadText())!.fullText,
              contains('page 600 of 600'),
            );
          } finally {
            await result.dispose();
          }
          stages.add({
            'cycle': cycle + 1,
            'stage': 'settled',
            'rss': ProcessInfo.currentRss,
          });
          provider.applyReorder(0, 599);
          await Future<void>.delayed(const Duration(milliseconds: 320));
          provider.closeDocument();
          await Future<void>.delayed(const Duration(milliseconds: 800));
          expect(provider.hasDocument, isFalse);
          expect(provider.pdfBytes, isNull);
          stages.add({
            'cycle': cycle + 1,
            'stage': 'closed',
            'rss': ProcessInfo.currentRss,
          });
        }
        final result = {
          'fixture_bytes': await File(fixture!).length(),
          'cycles': cycles,
          'edits': cycles * 11,
          'elapsed_ms': watch.elapsedMilliseconds,
          'sampled_peak_rss': samples.reduce((a, b) => a > b ? a : b),
          'process_peak_rss': ProcessInfo.maxRss,
          'stages': stages,
        };
        if (report != null) {
          await File(
            report,
          ).writeAsString(const JsonEncoder.withIndent('  ').convert(result));
        }
        // ignore: avoid_print
        print('REBUILD_STRESS ${jsonEncode(result)}');
      } finally {
        timer.cancel();
        provider.dispose();
        await PdfrxEntryFunctions.instance.stopBackgroundWorker();
      }
    },
    skip: fixture == null || pdfium == null,
    timeout: Timeout(Duration(seconds: cycles * 30 + 30)),
  );
}
