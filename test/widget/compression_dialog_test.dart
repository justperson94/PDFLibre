import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/dialogs/compression_dialog.dart';
import 'package:pdflibre/providers/settings_provider.dart';
import 'package:pdflibre/services/compression_service.dart';
import 'package:pdfrx/pdfrx.dart';

import '../helpers/test_pdf.dart';
import 'test_harness.dart';

class SavePicker extends FilePicker {
  String? nextPath;
  String? lastInitialDirectory;
  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    lastInitialDirectory = initialDirectory;
    return nextPath;
  }
}

class FixedFolderSettings extends SettingsProvider {
  FixedFolderSettings(this.folder);
  final String folder;
  @override
  SaveLocationMode get saveMode => SaveLocationMode.fixedFolder;
  @override
  String get saveFolder => folder;
}

void main() {
  final pdfium = Platform.environment['PDFIUM_PATH'];
  final native = pdfium != null && Platform.environment['QPDF_PATH'] != null;
  late Directory dir;
  late File source;
  late SavePicker picker;

  Future<void> until(WidgetTester tester, bool Function() predicate) async {
    for (var i = 0; i < 100 && !predicate(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(predicate(), isTrue);
  }

  Future<List<Directory>> jobs() async => Directory.systemTemp
      .list()
      .where(
        (e) =>
            e is Directory &&
            e.path.split('/').last.startsWith('pdflibre_compress_'),
      )
      .cast<Directory>()
      .toList();

  Future<void> open(
    WidgetTester tester, {
    String? binaryPath,
    double textScale = 1,
  }) async {
    await tester.binding.setSurfaceSize(const Size(900, 578));
    await tester.pumpWidget(
      wrapWithApp(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => CompressionDialog(
                  createJob: () => CompressionJob(
                    binaryPath: binaryPath ?? Platform.environment['QPDF_PATH'],
                  ),
                  input: CompressionInput(
                    bytes: buildSequentialPdf(2),
                    sourcePath: source.path,
                    pageOrder: [0, 1],
                  ),
                ),
              ),
              child: const Text('Open compression'),
            ),
          ),
        ),
        settings: FixedFolderSettings(dir.path),
        textScale: textScale,
      ),
    );
    await tester.tap(find.text('Open compression'));
    await tester.pumpAndSettle();
  }

  setUpAll(() async {
    if (!native) return;
    Pdfrx.pdfiumModulePath = pdfium;
    Pdfrx.getCacheDirectory = () => Directory.systemTemp.path;
    await PdfrxEntryFunctions.instance.compute((String? path) {
      Pdfrx.pdfiumModulePath = path;
      return true;
    }, pdfium);
    await PdfrxEntryFunctions.instance.init();
  });
  tearDownAll(() async {
    if (native) await PdfrxEntryFunctions.instance.stopBackgroundWorker();
  });
  setUp(() async {
    picker = SavePicker();
    FilePicker.platform = picker;
    dir = await Directory.systemTemp.createTemp('pdflibre_dialog_test_');
    source = File('${dir.path}/input.pdf');
    await source.writeAsBytes(buildSequentialPdf(2));
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  testWidgets('Compression controls fit 200% text at minimum window size', (
    tester,
  ) async {
    await open(tester, textScale: 2);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Adjust image quality'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.binding.setSurfaceSize(null);
  }, skip: !native);

  testWidgets(
    'Save picker cancel retains result; original is protected; retry saves the same bytes',
    (tester) async {
      final before = (await tester.runAsync(jobs))!;
      await open(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Compress'));
      await until(tester, () => find.text('Compressed').evaluate().isNotEmpty);
      final temp = (await tester.runAsync(
        jobs,
      ))!.singleWhere((d) => !before.any((b) => b.path == d.path));
      final resultBytes = await tester.runAsync(
        () => File('${temp.path}/compressed.pdf').readAsBytes(),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(picker.lastInitialDirectory, dir.path);
      expect(find.text('Compressed'), findsOneWidget);
      expect(await tester.runAsync(temp.exists), isTrue);
      picker.nextPath = source.path;
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await until(
        tester,
        () => find
            .text('Choose a different name from the original.')
            .evaluate()
            .isNotEmpty,
      );
      picker.nextPath = '${dir.path}/saved.pdf';
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await until(
        tester,
        () => find.byType(CompressionDialog).evaluate().isEmpty,
      );
      expect(
        await tester.runAsync(() => File(picker.nextPath!).readAsBytes()),
        resultBytes,
      );
      expect(await tester.runAsync(temp.exists), isFalse);
      expect(await tester.runAsync(source.readAsBytes), buildSequentialPdf(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
    },
    skip: !native,
  );

  testWidgets(
    'Missing qpdf shows an error and allows closing without a result',
    (tester) async {
      await open(tester, binaryPath: '${dir.path}/missing-qpdf');
      await tester.tap(find.widgetWithText(FilledButton, 'Compress'));
      await until(
        tester,
        () => find.textContaining('Compression failed.').evaluate().isNotEmpty,
      );
      expect(find.text('Compressed'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await until(
        tester,
        () => find.byType(CompressionDialog).evaluate().isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
    },
    skip: !native,
  );

  testWidgets(
    'Changing settings invalidates result and closing discards a new result',
    (tester) async {
      final before = (await tester.runAsync(jobs))!;
      await open(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Compress'));
      await until(tester, () => find.text('Compressed').evaluate().isNotEmpty);
      final temp = (await tester.runAsync(
        jobs,
      ))!.singleWhere((d) => !before.any((b) => b.path == d.path));
      await tester.tap(find.text('Change settings'));
      await until(
        tester,
        () =>
            find.text('Keep quality').evaluate().isNotEmpty &&
            find.text('Compressing…').evaluate().isEmpty,
      );
      expect(await tester.runAsync(temp.exists), isFalse);
      await tester.tap(find.text('Adjust image quality'));
      await tester.pump();
      expect(find.byType(Slider), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Compress'));
      await until(tester, () => find.text('Compressed').evaluate().isNotEmpty);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await until(
        tester,
        () => find.byType(CompressionDialog).evaluate().isEmpty,
      );
      expect(
        (await tester.runAsync(
          jobs,
        ))!.where((d) => !before.any((b) => b.path == d.path)),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
    },
    skip: !native,
  );
}
