import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/widgets/viewer/rotation_editor.dart';

import 'test_harness.dart';

void main() {
  testWidgets('grid toggling preserves the accessible rotation handle', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        wrapWithApp(
          Scaffold(
            body: RotationEditor(
              pageChild: const ColoredBox(color: Colors.white),
              pageSize: const Size(595, 842),
              currentPage: 2,
              pageCount: 3,
              onCancel: () {},
              onApply: (_) {},
            ),
          ),
        ),
      );
      final handle = find.byKey(const ValueKey('rotation-drag-handle'));
      final originalId = tester.getSemantics(handle).id;
      for (var i = 0; i < 10; i++) {
        await tester.tap(find.byTooltip('More options'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(CheckedPopupMenuItem<String>, 'Show grid'),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(handle).id,
          originalId,
          reason: 'A decorative guide must not replace the accessible control.',
        );
        expect(tester.takeException(), isNull);
      }
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'drag keeps its focused handle and continues after grid appears',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          wrapWithApp(
            Scaffold(
              body: RotationEditor(
                pageChild: const ColoredBox(color: Colors.white),
                pageSize: const Size(595, 842),
                currentPage: 2,
                pageCount: 3,
                onCancel: () {},
                onApply: (_) {},
              ),
            ),
          ),
        );
        final handle = find.byKey(const ValueKey('rotation-drag-handle'));
        final originalId = tester.getSemantics(handle).id;
        Focus.of(
          tester.element(
            find.descendant(of: handle, matching: find.byType(Icon)),
          ),
        ).requestFocus();
        await tester.pump();
        final originalFocus = FocusManager.instance.primaryFocus;
        final start = tester.getCenter(handle);
        final gesture = await tester.startGesture(start);
        await gesture.moveTo(start + const Offset(30, 4));
        await tester.pump();
        expect(find.byKey(const ValueKey('rotation-grid')), findsOneWidget);
        final field = find.byKey(const ValueKey('rotation-angle-field'));
        double angle() =>
            double.parse(tester.widget<TextField>(field).controller!.text);
        final firstAngle = angle();
        await gesture.moveTo(start + const Offset(100, 25));
        await tester.pump();
        expect(angle(), greaterThan(firstAngle));
        expect(tester.getSemantics(handle).id, originalId);
        expect(FocusManager.instance.primaryFocus, same(originalFocus));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('rotation-grid')), findsNothing);
        expect(tester.getSemantics(handle).id, originalId);
        final releasedAngle = angle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(angle(), closeTo(releasedAngle + .1, .001));
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );
}
