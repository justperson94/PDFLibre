import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/models/image_pdf.dart';
import 'package:pdflibre/providers/image_pdf_provider.dart';

PdfImageItem item(String id) => PdfImageItem(
  id: id,
  path: '$id.png',
  bytes: Uint8List(0),
  thumbnail: Uint8List(0),
  width: 100,
  height: 200,
);

void main() {
  test(
    'Add, reorder, rotate and remove can be undone and redone without changing source items',
    () {
      final model = ImagePdfProvider();
      addTearDown(model.dispose);
      final first = item('a');
      model.add([first, item('b'), item('c')]);
      model.reorder(0, 3);
      expect(model.items.map((e) => e.id), ['b', 'c', 'a']);
      model.rotate('a');
      expect(model.items.last.quarterTurns, 1);
      expect(first.quarterTurns, 0);
      model.remove('c');
      expect(model.items.map((e) => e.id), ['b', 'a']);
      model.undo();
      model.undo();
      model.undo();
      expect(model.items.map((e) => e.id), ['a', 'b', 'c']);
      model.redo();
      model.redo();
      model.redo();
      expect(model.items.map((e) => e.id), ['b', 'a']);
      expect(model.items.last.quarterTurns, 1);
    },
  );

  test('A new edit after undo clears redo and selection remains valid', () {
    final model = ImagePdfProvider();
    addTearDown(model.dispose);
    model.add([item('a'), item('b')]);
    model.select('b');
    model.remove('b');
    expect(model.selected?.id, 'a');
    model.undo();
    model.rotate('a');
    expect(model.canRedo, isFalse);
    model.remove('a');
    model.remove('b');
    expect(model.selected, isNull);
  });

  test(
    'Margins accept arbitrary decimals, reject non-finite and full-page margins',
    () {
      expect(const ImagePdfSettings(marginMm: 12.75).isValid, isTrue);
      expect(const ImagePdfSettings(marginMm: 0).isValid, isTrue);
      expect(const ImagePdfSettings(marginMm: 105).isValid, isFalse);
      expect(const ImagePdfSettings(marginMm: double.nan).isValid, isFalse);
      expect(const ImagePdfSettings(marginMm: -1).isValid, isFalse);
    },
  );
}
