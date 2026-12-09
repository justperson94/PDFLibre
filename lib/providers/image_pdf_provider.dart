import 'package:flutter/foundation.dart';

import '../models/image_pdf.dart';

/// Owns the image sequence and bounded undo/redo history for one editor.
class ImagePdfProvider extends ChangeNotifier {
  List<PdfImageItem> _items = [];
  final List<List<PdfImageItem>> _undo = [];
  final List<List<PdfImageItem>> _redo = [];
  String? _selectedId;

  List<PdfImageItem> get items => List.unmodifiable(_items);
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  PdfImageItem? get selected => _items.isEmpty
      ? null
      : _items.firstWhere(
          (item) => item.id == _selectedId,
          orElse: () => _items.first,
        );

  void select(String id) {
    _selectedId = id;
    notifyListeners();
  }

  void _change(List<PdfImageItem> items) {
    _undo.add(_items);
    if (_undo.length > 50) _undo.removeAt(0);
    _redo.clear();
    _items = items;
    notifyListeners();
  }

  void add(List<PdfImageItem> items) {
    if (items.isEmpty) return;
    _selectedId = items.first.id;
    _change([..._items, ...items]);
  }

  void remove(String id) =>
      _change(_items.where((item) => item.id != id).toList());
  void rotate(String id) => _change([
    for (final item in _items) item.id == id ? item.rotated() : item,
  ]);
  void reorder(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex--;
    if (newIndex == oldIndex) return;
    final next = [..._items];
    final item = next.removeAt(oldIndex);
    next.insert(newIndex, item);
    _change(next);
  }

  void undo() {
    if (!canUndo) return;
    _redo.add(_items);
    _items = _undo.removeLast();
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    _undo.add(_items);
    _items = _redo.removeLast();
    notifyListeners();
  }
}
