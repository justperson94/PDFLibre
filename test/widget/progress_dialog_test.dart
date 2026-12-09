import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/dialogs/progress_dialog.dart';

import 'test_harness.dart';

typedef _Task =
    Future<void> Function(void Function(int, int) progress, CancelToken token);

void main() {
  Future<void> mount(
    WidgetTester tester, {
    required _Task task,
    required ValueChanged<bool> completed,
    Duration showDelay = Duration.zero,
    Duration minVisibleDuration = Duration.zero,
    VoidCallback? onCancel,
    ValueChanged<BuildContext>? captureContext,
  }) async {
    await tester.pumpWidget(
      wrapWithApp(
        Scaffold(
          body: Builder(
            builder: (context) {
              captureContext?.call(context);
              return ElevatedButton(
                onPressed: () async => completed(
                  await runWithProgressDialog(
                    context: context,
                    title: 'Test processing',
                    showDelay: showDelay,
                    minVisibleDuration: minVisibleDuration,
                    onCancel: onCancel,
                    task: task,
                  ),
                ),
                child: const Text('Start'),
              );
            },
          ),
        ),
      ),
    );
  }

  testWidgets('fast task starts immediately and never opens a delayed dialog', (
    tester,
  ) async {
    final task = Completer<void>();
    var started = false;
    bool? result;
    await mount(
      tester,
      showDelay: const Duration(milliseconds: 300),
      task: (_, _) {
        started = true;
        return task.future;
      },
      completed: (value) => result = value,
    );
    await tester.tap(find.text('Start'));
    expect(started, isTrue);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(Dialog), findsNothing);
    task.complete();
    await tester.pump();
    expect(result, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'slow task shows latest progress and cancellation waits for task',
    (tester) async {
      final task = Completer<void>();
      late CancelToken token;
      var cancelCalls = 0;
      bool? result;
      await mount(
        tester,
        showDelay: const Duration(milliseconds: 300),
        task: (progress, cancelToken) {
          token = cancelToken;
          progress(2, 5);
          return task.future;
        },
        onCancel: () {
          expect(token.isCancelled, isTrue);
          cancelCalls++;
        },
        completed: (value) => result = value,
      );
      await tester.tap(find.text('Start'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Test processing'), findsOneWidget);
      expect(find.text('40%'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pump();
      expect(token.isCancelled, isTrue);
      expect(cancelCalls, 1);
      expect(find.text('Cancelling...'), findsNWidgets(2));
      expect(
        tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
        isNull,
      );
      expect(result, isNull);
      expect(find.byType(Dialog), findsOneWidget);
      task.complete();
      await tester.pumpAndSettle();
      expect(result, isFalse);
      expect(find.byType(Dialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('default call displays immediately and completes successfully', (
    tester,
  ) async {
    final task = Completer<void>();
    bool? result;
    await mount(
      tester,
      task: (_, _) => task.future,
      completed: (value) => result = value,
    );
    await tester.tap(find.text('Start'));
    await tester.pump();
    expect(find.byType(Dialog), findsOneWidget);
    task.complete();
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('synchronous error returns false without a late dialog', (
    tester,
  ) async {
    bool? result;
    await mount(
      tester,
      showDelay: const Duration(milliseconds: 300),
      minVisibleDuration: const Duration(milliseconds: 250),
      task: (_, _) => throw StateError('Synthetic processing failure'),
      completed: (value) => result = value,
    );
    await tester.tap(find.text('Start'));
    await tester.pump();
    expect(result, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cancel during minimum visibility changes completed result to false',
    (tester) async {
      final task = Completer<void>();
      bool? result;
      var cancelled = false;
      await mount(
        tester,
        minVisibleDuration: const Duration(milliseconds: 800),
        task: (_, _) => task.future,
        onCancel: () => cancelled = true,
        completed: (value) => result = value,
      );
      await tester.tap(find.text('Start'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      task.complete();
      await tester.pump();
      expect(result, isNull);
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pump();
      expect(cancelled, isTrue);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(result, isFalse);
      expect(find.byType(Dialog), findsNothing);
    },
  );

  testWidgets('disposed caller cannot open a delayed dialog', (tester) async {
    final task = Completer<void>();
    bool? result;
    await mount(
      tester,
      showDelay: const Duration(milliseconds: 300),
      task: (_, _) => task.future,
      completed: (value) => result = value,
    );
    await tester.tap(find.text('Start'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 400));
    task.complete();
    await tester.pumpAndSettle();
    expect(result, isFalse);
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('completion removes only its own route under another dialog', (
    tester,
  ) async {
    final task = Completer<void>();
    bool? result;
    late BuildContext launcher;
    await mount(
      tester,
      task: (_, _) => task.future,
      completed: (value) => result = value,
      captureContext: (context) => launcher = context,
    );
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    unawaited(
      showDialog<void>(
        context: launcher,
        builder: (_) => const AlertDialog(content: Text('Unrelated dialog')),
      ),
    );
    await tester.pumpAndSettle();
    task.complete();
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(find.text('Unrelated dialog'), findsOneWidget);
    expect(find.text('Test processing'), findsNothing);
    expect(tester.takeException(), isNull);
    Navigator.of(launcher, rootNavigator: true).pop();
    await tester.pumpAndSettle();
  });
}
