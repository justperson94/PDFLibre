import 'dart:ui' show SemanticsAction, SemanticsFlag;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/models/page_mix.dart';
import 'package:pdflibre/models/pdf_file_info.dart';
import 'package:pdflibre/widgets/page_mix/source_tray_widget.dart';
import 'package:pdflibre/dialogs/convert_dialog.dart';
import 'package:pdflibre/dialogs/split_dialog.dart';
import 'package:pdflibre/dialogs/settings_dialog.dart';
import 'package:pdflibre/widgets/common/choice_control.dart';
import 'package:pdflibre/providers/history_provider.dart';
import 'package:pdflibre/providers/pdf_provider.dart';
import 'package:pdflibre/screens/empty_state_screen.dart';
import 'package:pdflibre/screens/image_pdf_screen.dart';
import 'package:pdflibre/widgets/toolbar/top_toolbar.dart';
import 'package:pdflibre/theme/app_theme.dart';
import 'package:pdflibre/widgets/common/reorder_handle.dart';
import 'package:pdflibre/widgets/page_mix/output_page_tile.dart';
import 'package:pdflibre/widgets/page_mix/page_thumbnail_tile.dart';
import 'package:pdflibre/widgets/sidebar/page_thumbnail.dart';
import 'package:pdflibre/widgets/sidebar/sidebar.dart';
import 'package:pdflibre/widgets/toolbar/view_toggle.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

class _Page extends Fake implements PdfPage {
  _Page(this.pageNumber);
  @override
  final int pageNumber;
  int renders = 0;
  @override
  double get width => 595;
  @override
  double get height => 842;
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
  }) async {
    renders++;
    return null;
  }
}

class _Document extends Fake implements PdfDocument {
  @override
  final List<_Page> pages = List.generate(600, (i) => _Page(i + 1));
}

class _Pdf extends PdfProvider {
  @override
  final _Document document = _Document();
  @override
  int get pageCount => 600;
  @override
  List<int> get pageOrder => List.generate(600, (i) => i);
  @override
  int getOriginalPageIndex(int index) => index;
  @override
  int getPageRotation(int index) => 0;
}

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return ((x > y ? x : y) + 0.05) / ((x < y ? x : y) + 0.05);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final entry in <String, void Function(BuildContext)>{
    'conversion': (context) {
      showConvertDialog(context);
    },
    'split': (context) {
      showSplitDialog(context);
    },
    'settings': (context) {
      showSettingsDialog(context);
    },
  }.entries) {
    testWidgets('${entry.key} controls remain usable with 200% text', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(900, 578));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        wrapWithApp(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => entry.value(context),
                child: const Text('Open'),
              ),
            ),
          ),
          pdf: _Pdf(),
          textScale: 2,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final choice = find.byType(ChoiceControl).at(1);
      expect(tester.widget<ChoiceControl>(choice).selected, isFalse);
      final label = find
          .descendant(of: choice, matching: find.byType(Text))
          .first;
      final node = Focus.of(tester.element(label));
      node.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(tester.widget<ChoiceControl>(choice).selected, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for (final entry in <String, Widget>{
    'home': const EmptyStateScreen(),
    'image editor': const ImagePdfScreen(),
    'toolbar': const Scaffold(body: TopToolbar()),
  }.entries) {
    testWidgets('${entry.key} fits 200% text at minimum window size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(900, 578));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(wrapWithApp(entry.value, textScale: 2));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('source click focuses shortcuts and 600-page tray stays lazy', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final document = _Document();
    var selection = <int>{};
    var appended = 0;
    const source = SourcePdf(
      id: 'A',
      info: PdfFileInfo(
        filePath: '/A.pdf',
        fileName: 'A.pdf',
        fileSize: '40 MB',
        pageCount: 600,
      ),
      colorTag: Colors.blue,
    );
    await tester.pumpWidget(
      wrapWithApp(
        Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => SourceTrayWidget(
              source: source,
              document: document,
              selection: selection,
              outputCountFor: (_) => 0,
              onTogglePage: (page) => update(
                () => selection.contains(page)
                    ? selection.remove(page)
                    : selection.add(page),
              ),
              onSelectAll: () => update(
                () => selection = Set.from(List.generate(600, (i) => i)),
              ),
              onClearSelection: () => update(selection.clear),
              onAddSelection: () => appended += selection.length,
              onAddAll: () {},
              onAddRange: (_) {},
              onRemove: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(PageThumbnailTile).first);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(selection.length, 600);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(appended, 600);
    // Editing the range field must keep Ctrl+A local to the text.
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '1-3');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    final input = tester
        .widget<EditableText>(find.byType(EditableText))
        .controller;
    expect(
      input.selection,
      const TextSelection(baseOffset: 0, extentOffset: 3),
    );
    expect(appended, 600);
    final scroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    await tester.pump();
    expect(find.byType(PageThumbnailTile).evaluate().length, lessThan(30));
    expect(document.pages.where((p) => p.renders > 0).length, lessThan(50));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('small enabled text and source badges have readable contrast', () {
    for (final colors in [AppColors.light, AppColors.dark]) {
      for (final surface in [
        colors.surfacePrimary,
        colors.surfaceSecondary,
        colors.surfaceTertiary,
        colors.sidebarBg,
        colors.toolbarBg,
      ]) {
        for (final text in [
          colors.foregroundPrimary,
          colors.foregroundSecondary,
          colors.foregroundMuted,
          colors.accentPrimary,
          colors.danger,
        ]) {
          expect(
            contrast(text, surface),
            greaterThanOrEqualTo(4.5),
            reason: 'Text $text on $surface',
          );
        }
      }
      expect(
        contrast(colors.onAccent, colors.accentPrimary),
        greaterThanOrEqualTo(4.5),
      );
    }
    for (final color in SourceColorPalette.colors) {
      expect(
        contrast(AppColors.onColor(color), color),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  testWidgets('reorder menu is keyboard reachable without a drag', (
    tester,
  ) async {
    var moved = false;
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      wrapWithApp(
        Scaffold(
          body: ReorderHandle(label: 'page 2', onEarlier: () => moved = true),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Move earlier'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(moved, isTrue);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('source thumbnails announce page, selection and output use', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      wrapWithApp(
        Scaffold(
          body: PageThumbnailTile(
            page: _Page(2),
            selected: true,
            sourceColor: Colors.blue,
            semanticLabel: 'A.pdf, Page 2',
            outputCount: 2,
            onTap: () {},
          ),
        ),
      ),
    );
    final data = tester
        .getSemantics(find.byType(PageThumbnailTile))
        .getSemanticsData();
    expect(data.label, 'A.pdf, Page 2');
    expect(data.value, '2 copies in output');
    // Supports Flutter 3.35 (bool) and 3.41 (Tristate).
    // ignore: deprecated_member_use
    expect(data.hasFlag(SemanticsFlag.isSelected), isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'output editing is available on keyboard focus and to screen readers',
    (tester) async {
      final semantics = tester.ensureSemantics();
      var rotations = 0;
      await tester.pumpWidget(
        wrapWithApp(
          Scaffold(
            body: Center(
              child: OutputPageTile(
                page: _Page(1),
                globalIndex: 1,
                sourceColor: Colors.orange,
                label: 'A p1',
                onTap: () {},
                onRotateCw: () => rotations++,
                onRemove: () {},
                onMoveRight: () {},
              ),
            ),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(find.byTooltip('Rotate clockwise'), findsOneWidget);
      expect(find.byTooltip('Move later'), findsOneWidget);
      await tester.tap(find.byTooltip('Rotate clockwise'));
      await tester.pump();
      expect(rotations, 1);
      final data = tester
          .getSemantics(find.byType(OutputPageTile))
          .getSemanticsData();
      expect(data.hasAction(SemanticsAction.customAction), isTrue);
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('view switch exposes the selected state', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      wrapWithApp(Scaffold(body: ViewToggle(isGrid: true, onChanged: (_) {}))),
    );
    final selected = tester
        .getSemantics(find.bySemanticsLabel('Grid view'))
        .getSemanticsData();
    // ignore: deprecated_member_use
    expect(selected.hasFlag(SemanticsFlag.isSelected), isTrue);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets(
    '600-page sidebar only mounts and renders the visible neighborhood',
    (tester) async {
      final pdf = _Pdf();
      await tester.binding.setSurfaceSize(const Size(900, 578));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        wrapWithApp(
          ChangeNotifierProvider(
            create: (_) => HistoryProvider(),
            child: Scaffold(
              body: Sidebar(
                pageCount: 600,
                selectedPage: 1,
                onPageSelected: (_) {},
              ),
            ),
          ),
          pdf: pdf,
        ),
      );
      await tester.pump();
      expect(find.byType(PageThumbnail).evaluate().length, lessThan(20));
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      await tester.pump();
      expect(find.text('Page 600'), findsOneWidget);
      expect(find.byType(PageThumbnail).evaluate().length, lessThan(20));
      expect(
        pdf.document.pages.where((page) => page.renders > 0).length,
        lessThan(40),
      );
      expect(find.text('Page 1'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
