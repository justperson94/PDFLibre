import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/providers/page_mix_provider.dart';
import 'package:pdflibre/screens/merge_screen.dart';
import 'package:pdflibre/screens/page_mix_view.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

class _Page extends Fake implements PdfPage {
  @override
  double get width => 400;
  @override
  double get height => 600;
  @override
  Future<PdfImage?> render({
    int x = 0,
    int y = 0,
    int? width,
    int? height,
    double? fullWidth,
    double? fullHeight,
    int? backgroundColor,
    PdfPageRotation? rotationOverride,
    PdfAnnotationRenderingMode annotationRenderingMode =
        PdfAnnotationRenderingMode.annotationAndForms,
    int flags = 0,
    PdfPageRenderCancellationToken? cancellationToken,
  }) async => null;
}

class _Document extends Fake implements PdfDocument {
  @override
  final List<PdfPage> pages = [_Page(), _Page()];
  @override
  Future<void> dispose() async {}
}

class _Backend extends Fake implements PdfrxEntryFunctions {
  @override
  Future<PdfDocument> openData(
    Uint8List data, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    String? sourceName,
    bool allowDataOwnershipTransfer = false,
    bool useProgressiveLoading = false,
    void Function()? onDispose,
  }) async => _Document();
}

class _Picker extends FilePicker {
  List<String> paths = [];
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult([
    for (final path in paths)
      PlatformFile(name: Uri.file(path).pathSegments.last, path: path, size: 1),
  ]);
}

void main() {
  late Directory root;
  late PdfrxEntryFunctions originalBackend;
  late _Picker picker;
  String path(String name) => '${root.path}/$name.pdf';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    originalBackend = PdfrxEntryFunctions.instance;
    PdfrxEntryFunctions.instance = _Backend();
    picker = _Picker();
    FilePicker.platform = picker;
    root = await Directory.systemTemp.createTemp('pdflibre-merge-');
    for (final name in ['A', 'B']) {
      await File(path(name)).writeAsBytes([1]);
    }
  });
  tearDown(() async {
    PdfrxEntryFunctions.instance = originalBackend;
    await root.delete(recursive: true);
  });

  Future<void> flush(WidgetTester tester) async {
    // File reads run outside the fake clock; placeholders keep animating.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> open(WidgetTester tester, List<String> paths) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrapWithApp(MergeScreen(initialPaths: paths)));
    for (var i = 0; i < 20; i++) {
      await flush(tester);
      if (find.byType(ReorderableDragStartListener).evaluate().length ==
          paths.length) {
        break;
      }
    }
  }

  testWidgets('duplicate PDFs remain separate reorderable rows', (
    tester,
  ) async {
    await open(tester, [path('A'), path('B'), path('B')]);
    expect(find.byType(ReorderableDragStartListener), findsNWidgets(3));
    expect(find.text('B.pdf'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('adding in Page mix updates sources and preserves File order', (
    tester,
  ) async {
    await open(tester, [path('A')]);
    await tester.tap(find.text('Page mix'));
    await flush(tester);
    PageMixProvider mix() =>
        tester.widget<PageMixView>(find.byType(PageMixView)).provider;
    expect(mix().sources.length, 1);
    picker.paths = [path('B')];
    await tester.tap(find.text('Add files').first);
    await flush(tester);
    expect(mix().sources.map((s) => s.info.fileName), ['A.pdf', 'B.pdf']);
    await tester.tap(find.text('File order'));
    await tester.pump();
    expect(find.byType(ReorderableDragStartListener), findsOneWidget);
    expect(find.text('B.pdf'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('drag changes file order without changing the active PDF', (
    tester,
  ) async {
    await open(tester, [path('A'), path('B')]);
    final rows = find.byType(ReorderableDragStartListener);
    final first = tester.getRect(rows.at(0));
    final second = tester.getRect(rows.at(1));
    final gesture = await tester.startGesture(
      Offset(second.left + 22, second.center.dy),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    for (var y = second.center.dy; y > first.top + 10; y -= 3) {
      await gesture.moveTo(Offset(first.left + 22, y));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.getTopLeft(find.text('B.pdf')).dy,
      lessThan(tester.getTopLeft(find.text('A.pdf')).dy),
    );
    expect(find.text('A.pdf — select pages'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
