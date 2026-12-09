import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/models/page_correction.dart';
import 'package:pdflibre/services/deskew_detector.dart';
import 'package:pdflibre/services/deskew_service.dart';
import 'package:pdflibre/widgets/viewer/rotation_editor.dart';
import 'test_harness.dart';

void main() {
  Future<void> size(
    WidgetTester tester, [
    Size value = const Size(1000, 700),
  ]) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = value;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> allPages(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('rotation-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All pages').last);
    await tester.pumpAndSettle();
  }

  testWidgets('short auto keeps controls and preview still without a dialog', (
    tester,
  ) async {
    for (final small in [false, true]) {
      await size(tester, small ? const Size(660, 484) : const Size(1000, 700));
      final result = Completer<List<DeskewPageResult>>();
      var calls = 0;
      await tester.pumpWidget(
        wrapWithApp(
          Scaffold(
            body: RotationEditor(
              pageChild: const SizedBox(),
              pageSize: const Size(595, 842),
              currentPage: 1,
              pageCount: 1,
              onCancel: () {},
              onApply: (_) => fail('Cannot apply while analyzing'),
              onAuto: (pages, drafts, progress) {
                calls++;
                return result.future;
              },
            ),
          ),
          textScale: small ? 2 : 1,
        ),
      );
      final controls = find.byKey(const ValueKey('rotation-controls'));
      final preview = find.byKey(const ValueKey('rotation-page-transform'));
      final beforeControls = tester.getRect(controls);
      final beforePreview = tester.getRect(preview);
      final auto = find.byKey(const ValueKey('rotation-auto'));
      await tester.tap(auto);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(controls), beforeControls);
      expect(tester.getRect(preview), beforePreview);
      expect(find.byType(Dialog), findsNothing);
      expect(tester.widget<TextButton>(auto).onPressed, isNull);
      expect(
        tester
            .widget<ElevatedButton>(
              find.byKey(const ValueKey('rotation-apply')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('rotation-angle-field')),
            )
            .enabled,
        isFalse,
      );
      expect(calls, 1);
      result.complete(const [
        DeskewPageResult(0, DeskewEstimate(-2, DeskewStatus.correction)),
      ]);
      await tester.pump();
      expect(find.byType(Dialog), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(Dialog), findsNothing);
      expect(tester.widget<TextButton>(auto).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('slow auto uses the common progress dialog without resizing', (
    tester,
  ) async {
    await size(tester);
    final result = Completer<List<DeskewPageResult>>();
    late void Function(int, int) progress;
    await tester.pumpWidget(
      wrapWithApp(
        Scaffold(
          body: RotationEditor(
            pageChild: const SizedBox(),
            pageSize: const Size(595, 842),
            currentPage: 1,
            pageCount: 3,
            onCancel: () {},
            onApply: (_) {},
            onAuto: (pages, drafts, onProgress) {
              progress = onProgress;
              return result.future;
            },
          ),
        ),
      ),
    );
    final controls = find.byKey(const ValueKey('rotation-controls'));
    final preview = find.byKey(const ValueKey('rotation-page-transform'));
    final beforeControls = tester.getRect(controls);
    final beforePreview = tester.getRect(preview);
    await tester.tap(find.byKey(const ValueKey('rotation-auto')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 299));
    expect(find.byType(Dialog), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(Dialog), findsOneWidget);
    progress(1, 3);
    await tester.pump();
    expect(find.text('33%'), findsOneWidget);
    expect(tester.getRect(controls), beforeControls);
    expect(tester.getRect(preview), beforePreview);
    result.complete(const [
      DeskewPageResult(0, DeskewEstimate(-2, DeskewStatus.correction)),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('rotation-angle-field')))
          .controller!
          .text,
      '-2.0',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('auto failure keeps the editor usable and shows its error', (
    tester,
  ) async {
    await size(tester);
    await tester.pumpWidget(
      wrapWithApp(
        Scaffold(
          body: RotationEditor(
            pageChild: const SizedBox(),
            pageSize: const Size(595, 842),
            currentPage: 1,
            pageCount: 1,
            onCancel: () {},
            onApply: (_) {},
            onAuto: (pages, drafts, progress) async =>
                throw StateError('analysis failed'),
          ),
        ),
      ),
    );
    final auto = find.byKey(const ValueKey('rotation-auto'));
    await tester.tap(auto);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(tester.widget<TextButton>(auto).onPressed, isNotNull);
    expect(find.textContaining('alignment failed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'auto uses per-page angles; manual adjustment and exclusions share one apply',
    (tester) async {
      await size(tester);
      RotationPreviewSelection? applied;
      await tester.pumpWidget(
        wrapWithApp(
          Scaffold(
            body: RotationEditor(
              pageChild: const SizedBox(),
              pageSize: const Size(595, 842),
              currentPage: 2,
              pageCount: 3,
              initialDegrees: 3,
              initialCorrections: const {1: PageCorrection(3)},
              onCancel: () {},
              onApply: (value) => applied = value,
              onAuto: (pages, drafts, progress) async {
                expect(pages, [0, 1, 2]);
                expect(drafts[1]!.degrees, 3);
                progress(3, 3);
                return const [
                  DeskewPageResult(
                    0,
                    DeskewEstimate(-2.4, DeskewStatus.correction),
                  ),
                  DeskewPageResult(
                    1,
                    DeskewEstimate(.4, DeskewStatus.correction),
                  ),
                  DeskewPageResult(
                    2,
                    DeskewEstimate(0, DeskewStatus.uncertain),
                  ),
                ];
              },
            ),
          ),
        ),
      );
      await allPages(tester);
      await tester.tap(find.byKey(const ValueKey('rotation-auto')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('rotation-angle-field')),
            )
            .controller!
            .text,
        '3.4',
      );
      final first = find.byType(CheckboxListTile).first;
      expect(tester.widget<CheckboxListTile>(first).value, isTrue);
      await tester.tap(first);
      await tester.enterText(
        find.byKey(const ValueKey('rotation-angle-field')),
        '-1.7',
      );
      await tester.tap(find.byKey(const ValueKey('rotation-apply')));
      expect(applied!.corrections, {1: const PageCorrection(-1.7)});
    },
  );

  testWidgets(
    'repeat auto retains a pending correction without accumulating rotation',
    (tester) async {
      await size(tester);
      var calls = 0;
      RotationPreviewSelection? applied;
      await tester.pumpWidget(
        wrapWithApp(
          Scaffold(
            body: RotationEditor(
              pageChild: const SizedBox(),
              pageSize: const Size(595, 842),
              currentPage: 1,
              pageCount: 1,
              onCancel: () {},
              onApply: (value) => applied = value,
              onAuto: (pages, drafts, progress) async {
                calls++;
                if (calls == 2) expect(drafts[0]!.degrees, -2.4);
                return [
                  DeskewPageResult(
                    0,
                    calls == 1
                        ? const DeskewEstimate(-2.4, DeskewStatus.correction)
                        : const DeskewEstimate(0, DeskewStatus.aligned),
                  ),
                ];
              },
            ),
          ),
        ),
      );
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const ValueKey('rotation-auto')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('rotation-apply')));
      expect(applied!.corrections, {0: const PageCorrection(-2.4)});
    },
  );

  testWidgets('cancel during analysis closes without applying late results', (
    tester,
  ) async {
    await size(tester);
    final result = Completer<List<DeskewPageResult>>();
    var closed = false, applied = false;
    await tester.pumpWidget(
      wrapWithApp(
        Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => closed
                ? const Text('Closed')
                : RotationEditor(
                    pageChild: const SizedBox(),
                    pageSize: const Size(595, 842),
                    currentPage: 1,
                    pageCount: 1,
                    onCancel: () => update(() => closed = true),
                    onApply: (_) => applied = true,
                    onAuto: (pages, drafts, progress) => result.future,
                  ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('rotation-auto')));
    await tester.pump();
    expect(
      tester
          .widget<ElevatedButton>(find.byKey(const ValueKey('rotation-apply')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    result.complete(const [
      DeskewPageResult(0, DeskewEstimate(-2, DeskewStatus.correction)),
    ]);
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(applied, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'visible progress cancel closes editor and discards late results',
    (tester) async {
      await size(tester);
      final result = Completer<List<DeskewPageResult>>();
      var closed = false, applied = false;
      await tester.pumpWidget(
        wrapWithApp(
          Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => closed
                  ? const Text('Closed')
                  : RotationEditor(
                      pageChild: const SizedBox(),
                      pageSize: const Size(595, 842),
                      currentPage: 1,
                      pageCount: 1,
                      onCancel: () => update(() => closed = true),
                      onApply: (_) => applied = true,
                      onAuto: (pages, drafts, progress) => result.future,
                    ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('rotation-auto')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pump();
      expect(closed, isTrue);
      expect(find.text('Closed'), findsOneWidget);
      expect(find.byType(Dialog), findsOneWidget);
      result.complete(const [
        DeskewPageResult(0, DeskewEstimate(-2, DeskewStatus.correction)),
      ]);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(applied, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('automatic results fit the minimum viewer at 200 percent text', (
    tester,
  ) async {
    await size(tester, const Size(660, 484));
    await tester.pumpWidget(
      wrapWithApp(
        Scaffold(
          body: RotationEditor(
            pageChild: const SizedBox(),
            pageSize: const Size(595, 842),
            currentPage: 1,
            pageCount: 2,
            onCancel: () {},
            onApply: (_) {},
            onAuto: (pages, drafts, progress) async => const [
              DeskewPageResult(0, DeskewEstimate(-2, DeskewStatus.correction)),
              DeskewPageResult(1, DeskewEstimate(0, DeskewStatus.uncertain)),
            ],
          ),
        ),
        textScale: 2,
      ),
    );
    await allPages(tester);
    await tester.tap(find.byKey(const ValueKey('rotation-auto')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('rotation-apply')), findsOneWidget);
  });
}
