import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/widgets/toolbar/top_toolbar.dart';
import 'package:pdflibre/widgets/viewer/rotation_editor.dart';

import 'test_harness.dart';

void main() {
  Widget editor({
    ValueChanged<RotationPreviewSelection>? onApply,
    double scale = 1,
  }) => wrapWithApp(
    Scaffold(
      body: RotationEditor(
        pageChild: const ColoredBox(color: Colors.white),
        pageSize: const Size(595, 842),
        currentPage: 2,
        pageCount: 3,
        onCancel: () {},
        onApply: onApply ?? (_) {},
      ),
    ),
    textScale: scale,
  );

  Future<void> size(
    WidgetTester tester, [
    Size value = const Size(1200, 720),
  ]) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = value;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('fine angle and apply affect the current page selection only', (
    tester,
  ) async {
    await size(tester);
    RotationPreviewSelection? applied;
    await tester.pumpWidget(editor(onApply: (value) => applied = value));
    await tester.tap(find.byTooltip('+0.1°'));
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('rotation-angle-field')))
          .controller!
          .text,
      '0.1',
    );
    await tester.enterText(
      find.byKey(const ValueKey('rotation-angle-field')),
      '-2.3',
    );
    await tester.tap(find.byKey(const ValueKey('rotation-apply')));
    expect(applied!.degrees, -2.3);
    expect(applied!.pageIndices, [1]);
    expect(applied!.keepAll, isTrue);
  });

  testWidgets(
    'drag rotates the preview and original comparison restores zero',
    (tester) async {
      await size(tester);
      await tester.pumpWidget(editor());
      final handle = tester.getCenter(
        find.byKey(const ValueKey('rotation-drag-handle')),
      );
      final gesture = await tester.startGesture(handle);
      await gesture.moveTo(handle + const Offset(12, 2));
      await gesture.moveTo(handle + const Offset(90, 18));
      await gesture.up();
      await tester.pump();
      final degrees = double.parse(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('rotation-angle-field')),
            )
            .controller!
            .text,
      );
      expect(degrees, greaterThan(1));
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show original'));
      await tester.pumpAndSettle();
      var transform = tester
          .widget<Transform>(
            find.byKey(const ValueKey('rotation-page-transform')),
          )
          .transform;
      expect(transform.entry(0, 1), closeTo(0, 1e-9));
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show correction'));
      await tester.pumpAndSettle();
      transform = tester
          .widget<Transform>(
            find.byKey(const ValueKey('rotation-page-transform')),
          )
          .transform;
      expect(
        transform.entry(0, 1),
        closeTo(-math.sin(degrees * math.pi / 180), 1e-9),
      );
    },
  );

  testWidgets(
    'range validation prevents invalid pages and preserves explicit selection',
    (tester) async {
      await size(tester);
      RotationPreviewSelection? applied;
      await tester.pumpWidget(editor(onApply: (value) => applied = value));
      await tester.tap(find.byKey(const ValueKey('rotation-scope')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Page range').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('rotation-range-field')),
        '4',
      );
      await tester.pump();
      expect(
        tester
            .widget<ElevatedButton>(
              find.byKey(const ValueKey('rotation-apply')),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(
        find.byKey(const ValueKey('rotation-range-field')),
        '1, 3',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('rotation-apply')));
      expect(applied!.pageIndices, [0, 2]);
      await tester.tap(find.byKey(const ValueKey('rotation-scope')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All pages').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rotation-apply')));
      expect(applied!.pageIndices, [0, 1, 2]);
    },
  );

  testWidgets('minimum desktop viewer at 200 percent text has no overflow', (
    tester,
  ) async {
    await size(tester, const Size(660, 484));
    await tester.pumpWidget(editor(scale: 2));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('rotation-apply')), findsOneWidget);
  });

  testWidgets('simple controls show one angle label and hide optional guides', (
    tester,
  ) async {
    await size(tester);
    await tester.pumpWidget(editor());
    expect(find.text('Rotation angle'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(find.byKey(const ValueKey('rotation-grid')), findsNothing);
    expect(find.text('Prevent clipping'), findsNothing);
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<String>, 'Show grid'),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rotation-grid')), findsOneWidget);
    expect(find.text('Rotation angle'), findsOneWidget);
  });

  testWidgets('detail action is opt-in and fits the existing 900px toolbar', (
    tester,
  ) async {
    await size(tester, const Size(900, 600));
    await tester.pumpWidget(wrapWithApp(const Scaffold(body: TopToolbar())));
    expect(find.byTooltip('Fine rotation'), findsNothing);
    var tapped = false;
    await tester.pumpWidget(
      wrapWithApp(
        Scaffold(body: TopToolbar(onDetailedRotation: () => tapped = true)),
      ),
    );
    await tester.tap(find.byTooltip('Fine rotation'));
    expect(tapped, isTrue);
    expect(tester.takeException(), isNull);
  });
}
