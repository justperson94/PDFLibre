// QA-only entry point: exercises native PDFium in the actual macOS host.
import 'dart:convert';
import 'dart:io';
import 'package:pdfrx/pdfrx.dart';
import 'package:pdflibre/models/page_correction.dart';
import 'package:pdflibre/models/edit_command.dart';
import 'package:pdflibre/providers/pdf_provider.dart';
import 'package:pdflibre/providers/history_provider.dart';
import 'package:pdflibre/services/deskew_service.dart';
import 'package:pdflibre/services/deskew_detector.dart';
import 'package:pdflibre/services/pdf_edit_service.dart';
import 'package:pdflibre/services/compression_service.dart';
import 'package:pdflibre/services/qpdf_service.dart';
import 'rotation_mockup.dart' as demo;

Future<void> main() async {
  await demo.main();
  final folder =
      Platform.environment['PDFLIBRE_QA_OUTPUT'] ??
      '${File(Platform.resolvedExecutable).parent.parent.parent.parent.path}/rotation-native-mac';
  final output = Directory(folder)..createSync(recursive: true);
  final checks = <String>[];
  void check(bool value, String name) {
    if (!value) throw StateError(name);
    checks.add(name);
  }

  final pdf = PdfProvider();
  final history = HistoryProvider();
  try {
    final path = await demo.createRotationExamplePdf();
    check(await pdf.loadPdf(path), 'native open');
    final snapshot = pdf.snapshot();
    final session = DeskewSession(
      DeskewInput(
        bytes: snapshot.bytes,
        sourcePath: path,
        pageOrder: snapshot.pageOrder,
        rotations: {},
      ),
    );
    late final double angle;
    try {
      final results = await session.analyze([1]);
      angle = results.single.estimate.degrees;
      check(
        results.single.estimate.canApply && (angle + 2.3).abs() < .3,
        'native auto detects 2.3 degree skew',
      );
    } finally {
      await session.dispose();
    }
    history.execute(
      CorrectPagesCommand(before: {}, after: {1: PageCorrection(angle)}),
      pdf,
    );
    history.undo(pdf);
    check(pdf.corrections.isEmpty, 'undo');
    history.redo(pdf);
    check(pdf.corrections[1]!.degrees == angle, 'redo');
    history.execute(RotatePageCommand(pageIndex: 0, clockwise: true), pdf);
    history.execute(ReorderPageCommand(oldIndex: 2, newIndex: 0), pdf);
    final saved = '${output.path}/mac-corrected.pdf';
    await PdfEditService.save(pdf.snapshot(), saved);
    final opened = await PdfDocument.openFile(saved);
    try {
      check(opened.pages.length == 3, 'saved page count');
      check(
        (await opened.pages[2].loadText())!.fullText.contains(
          'Inspection report',
        ),
        'text preserved',
      );
    } finally {
      await opened.dispose();
    }
    final recheck = DeskewSession(
      DeskewInput(
        bytes: await File(saved).readAsBytes(),
        sourcePath: saved,
        pageOrder: [0, 1, 2],
        rotations: {},
      ),
    );
    try {
      check(
        (await recheck.analyze([2])).single.estimate.status ==
            DeskewStatus.aligned,
        'saved correction is level',
      );
    } finally {
      await recheck.dispose();
    }
    final edits = pdf.snapshot();
    final result = await CompressionJob().run(
      CompressionInput(
        bytes: edits.bytes,
        sourcePath: edits.sourcePath,
        pageOrder: edits.pageOrder,
        rotations: edits.rotations,
        corrections: edits.corrections,
      ),
      mode: CompressionMode.lossless,
    );
    try {
      final compressed = '${output.path}/mac-compressed.pdf';
      await result.saveTo(compressed, sourcePath: path);
      check(
        (await Process.run(QpdfService.binaryPath!, [
              '--check',
              compressed,
            ])).exitCode ==
            0,
        'compressed output qpdf check',
      );
    } finally {
      await result.dispose();
    }
    final encrypted = '${output.path}/mac-encrypted.pdf';
    await QpdfService.setPassword(
      inputPath: saved,
      outputPath: encrypted,
      userPassword: 'qa-rotation',
    );
    check(
      await pdf.loadPdf(encrypted, passwordProvider: () => 'qa-rotation'),
      'encrypted reopen',
    );
    pdf.applyCorrections({0: const PageCorrection(22.5, keepAll: false)});
    final protected = '${output.path}/mac-protected-corrected.pdf';
    await PdfEditService.save(pdf.snapshot(), protected);
    check(
      (await Process.run(QpdfService.binaryPath!, [
            '--check',
            protected,
          ])).exitCode !=
          0,
      'password retained',
    );
    check(
      (await Process.run(QpdfService.binaryPath!, [
            '--password=qa-rotation',
            '--check',
            protected,
          ])).exitCode ==
          0,
      'protected corrected output qpdf check',
    );
    await File('${output.path}/native-result.json').writeAsString(
      jsonEncode({'passed': true, 'checks': checks, 'angle': angle}),
    );
  } catch (error, stack) {
    await File('${output.path}/native-result.json').writeAsString(
      jsonEncode({
        'passed': false,
        'checks': checks,
        'error': '$error',
        'stack': '$stack',
      }),
    );
  } finally {
    pdf.dispose();
    history.dispose();
  }
}
