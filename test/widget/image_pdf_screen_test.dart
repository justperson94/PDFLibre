import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdflibre/screens/empty_state_screen.dart';
import 'package:pdflibre/screens/image_pdf_screen.dart';
import 'package:pdflibre/widgets/toolbar/top_toolbar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

class ImageSavePicker extends FilePicker {
  String? output;
  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async => output;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'Image drag order, undo, validation and cancelled save retain the edit',
    (tester) async {
      final picker = ImageSavePicker();
      FilePicker.platform = picker;
      final dir = await tester.runAsync(() async {
        final temp = await Directory.systemTemp.createTemp(
          'pdflibre_image_ui_',
        );
        final image = img.Image(width: 40, height: 20);
        img.fill(image, color: img.ColorRgb8(220, 50, 40));
        await File('${temp.path}/a.png').writeAsBytes(img.encodePng(image));
        await File('${temp.path}/b.png').writeAsBytes(img.encodePng(image));
        return temp;
      });
      addTearDown(() async {
        await dir!.delete(recursive: true);
        await tester.binding.setSurfaceSize(null);
      });
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      await tester.pumpWidget(
        wrapWithApp(
          ImagePdfScreen(
            initialPaths: ['${dir!.path}/a.png', '${dir.path}/b.png'],
          ),
        ),
      );
      for (
        var i = 0;
        i < 100 && find.text('2. b.png').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('2. b.png'), findsOneWidget);
      final handles = find.byType(ReorderableDragStartListener);
      expect(
        tester.widget<ReorderableDragStartListener>(handles.last).enabled,
        isTrue,
      );
      final drag = await tester.startGesture(tester.getCenter(handles.last));
      await tester.pump(const Duration(milliseconds: 150));
      await drag.moveBy(const Offset(0, 20));
      await drag.moveBy(const Offset(0, -144));
      await tester.pumpAndSettle();
      await drag.moveBy(const Offset(0, -40));
      await tester.pumpAndSettle();
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.text('1. b.png'), findsOneWidget);
      await tester.tap(
        find.byTooltip('Undo (${Platform.isMacOS ? 'Cmd' : 'Ctrl'}+Z)'),
      );
      await tester.pumpAndSettle();
      expect(find.text('1. a.png'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('image-margin')),
        '17.5',
      );
      await tester.pump();
      final save = find.widgetWithText(FilledButton, 'Save as PDF');
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('1. a.png'), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      await tester.enterText(find.byKey(const ValueKey('image-margin')), '-1');
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Toolbar with compression fits the minimum desktop width', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 578));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(wrapWithApp(const Scaffold(body: TopToolbar())));
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Compress PDF'), findsOneWidget);
  });

  testWidgets('Home exposes image PDF before choosing any files', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(wrapWithApp(const EmptyStateScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Images → PDF'), findsOneWidget);
    expect(find.text('Compress'), findsOneWidget);
    await tester.tap(find.text('Images → PDF'));
    await tester.pumpAndSettle();
    expect(find.byType(ImagePdfScreen), findsOneWidget);
    expect(find.text('Page setup'), findsOneWidget);
    expect(find.text('Margin (mm)'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save as PDF'),
          )
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Custom margin validation and settings fit a minimum-size window',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 578));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(wrapWithApp(const ImagePdfScreen()));
      await tester.enterText(
        find.byKey(const ValueKey('image-margin')),
        '12.75',
      );
      await tester.pump();
      expect(find.textContaining('Enter a value'), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('image-margin')), '105');
      await tester.pump();
      expect(find.textContaining('Enter a value'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
