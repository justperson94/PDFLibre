// Executable design preview using PDFLibre's production shell and components.
// flutter run -d linux -t tool/rotation_mockup.dart
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:pdf/pdf.dart' show PdfColors, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pdflibre/app.dart';
import 'package:pdflibre/providers/history_provider.dart';
import 'package:pdflibre/providers/pdf_provider.dart';
import 'package:pdflibre/providers/settings_provider.dart';
import 'package:pdflibre/screens/main_screen.dart';
import 'package:pdflibre/utils/constants.dart';

SemanticsHandle? _semantics;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  pdfrxFlutterInitialize(dismissPdfiumWasmWarnings: true);
  // macOS discards native semantics updates while the app is inactive. Let
  // its enable/disable signal recreate the complete tree on activation, as
  // lib/main.dart does. A permanent Dart handle would keep only incremental
  // updates flowing into a newly created, empty native accessibility bridge.
  // The opt-in override exists only to reproduce the old QA startup failure.
  if (!Platform.isMacOS ||
      const bool.fromEnvironment('ROTATION_FORCE_SEMANTICS')) {
    _semantics = SemanticsBinding.instance.ensureSemantics();
  }
  debugPrint('Rotation mockup forced semantics: ${_semantics != null}');
  // The executable preview keeps settings in memory, away from user preferences.
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
  final settings = SettingsProvider();
  await settings.load();
  await settings.setLanguage(AppLanguage.ko);
  await settings.setThemeMode(
    const String.fromEnvironment('ROTATION_THEME') == 'dark'
        ? AppThemeMode.dark
        : AppThemeMode.light,
  );
  await AppConstants.loadVersionInfo();
  final pdf = PdfProvider();
  final input = const String.fromEnvironment('ROTATION_DEMO_PDF');
  final path = input.isEmpty ? await createRotationExamplePdf() : input;
  if (!await pdf.loadPdf(path)) {
    throw StateError(pdf.error ?? 'Cannot load preview PDF');
  }
  pdf.setPage(math.min(2, pdf.pageCount));
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: pdf),
        ChangeNotifierProvider(create: (_) => HistoryProvider()),
        ChangeNotifierProvider.value(value: settings),
      ],
      child: PDFLibreApp(
        mainScreenBuilder: (_) =>
            const MainScreen(initialDetailedRotation: true),
      ),
    ),
  );
}

Future<String> createRotationExamplePdf() async {
  final document = pw.Document();
  for (var page = 1; page <= 3; page++) {
    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(50),
        build: (_) => pw.Center(
          child: pw.Transform.rotateBox(
            angle: -2.3 * math.pi / 180,
            child: pw.SizedBox(
              width: 470,
              height: 660,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'PDFLIBRE  /  FIELD NOTES',
                    style: const pw.TextStyle(
                      fontSize: 10,
                      color: PdfColors.grey600,
                    ),
                  ),
                  pw.SizedBox(height: 18),
                  pw.Text(
                    'Inspection report',
                    style: pw.TextStyle(
                      fontSize: 30,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 10),
                  pw.Text(
                    'FACILITY 02     /     30 NOVEMBER 2026',
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                  pw.SizedBox(height: 20),
                  pw.Divider(),
                  pw.SizedBox(height: 20),
                  pw.Text(
                    '01   Inspection overview',
                    style: pw.TextStyle(
                      fontSize: 15,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 12),
                  pw.Text(
                    'Routine inspection of the facility and its equipment. The document was scanned at a slight angle. Use the rotation handle to align the text with the grid.',
                    style: const pw.TextStyle(fontSize: 12, lineSpacing: 6),
                  ),
                  pw.SizedBox(height: 28),
                  pw.TableHelper.fromTextArray(
                    headers: ['INSPECTION ITEM', 'RESULT'],
                    data: [
                      ['General condition', 'Normal'],
                      ['Safety equipment', 'Checked'],
                      ['Access routes', 'Clear'],
                      ['Follow-up action', 'None'],
                    ],
                    headerStyle: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                    ),
                    cellStyle: const pw.TextStyle(fontSize: 11),
                    cellPadding: const pw.EdgeInsets.all(10),
                    headerDecoration: const pw.BoxDecoration(
                      color: PdfColors.grey200,
                    ),
                    border: pw.TableBorder.all(
                      color: PdfColors.grey400,
                      width: .5,
                    ),
                  ),
                  pw.SizedBox(height: 28),
                  pw.Text(
                    '02   Additional notes',
                    style: pw.TextStyle(
                      fontSize: 15,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 12),
                  pw.Text(
                    'All areas have been checked. This is a synthetic sample for reviewing the PDFLibre rotation interface.',
                    style: const pw.TextStyle(fontSize: 12, lineSpacing: 6),
                  ),
                  pw.Spacer(),
                  pw.Divider(),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        'PDFLibre / sample document',
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                      pw.Text('$page / 3'),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
  final directory = await Directory.systemTemp.createTemp(
    'pdflibre_rotation_mockup_',
  );
  final file = File('${directory.path}/스캔예시.pdf');
  await file.writeAsBytes(await document.save());
  return file.path;
}
