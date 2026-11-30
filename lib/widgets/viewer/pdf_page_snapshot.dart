import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../l10n/strings.dart';

/// Renders once per page; dragging a preview does not rerender PDFium.
class PdfPageSnapshot extends StatefulWidget {
  const PdfPageSnapshot({super.key, required this.page});
  final PdfPage page;
  @override
  State<PdfPageSnapshot> createState() => _PdfPageSnapshotState();
}

class _PdfPageSnapshotState extends State<PdfPageSnapshot> {
  ui.Image? _image;
  int _generation = 0;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _render();
  }

  @override
  void didUpdateWidget(PdfPageSnapshot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page) {
      _image?.dispose();
      _image = null;
      _render();
    }
  }

  Future<void> _render() async {
    final generation = ++_generation;
    _failed = false;
    PdfImage? pixels;
    ui.Image? image;
    try {
      final page = widget.page;
      const width = 1200.0;
      pixels = await page.render(
        fullWidth: width,
        fullHeight: width * page.height / page.width,
      );
      if (pixels == null) throw StateError('Page rendering returned no pixels');
      image = await pixels.createImage();
      if (mounted && generation == _generation) {
        setState(() => _image = image);
        image = null;
      }
    } catch (error) {
      debugPrint('[PDFLibre] Rotation preview render failed: $error');
      if (mounted && generation == _generation) setState(() => _failed = true);
    } finally {
      pixels?.dispose();
      image?.dispose();
    }
  }

  @override
  void dispose() {
    _generation++;
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_image != null) return RawImage(image: _image, fit: BoxFit.fill);
    if (_failed) return Center(child: Text(context.s.previewUnavailable));
    return const Center(
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }
}
