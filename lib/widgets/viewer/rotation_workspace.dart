import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../l10n/strings.dart';
import '../../models/edit_command.dart';
import '../../models/page_correction.dart';
import '../../providers/pdf_provider.dart';
import '../../providers/history_provider.dart';
import '../../services/deskew_service.dart';
import 'pdf_page_snapshot.dart';
import 'rotation_editor.dart';

class RotationWorkspace extends StatefulWidget {
  const RotationWorkspace({super.key, required this.onClose});
  final VoidCallback onClose;
  @override
  State<RotationWorkspace> createState() => _RotationWorkspaceState();
}

class _RotationWorkspaceState extends State<RotationWorkspace> {
  DeskewSession? _session;
  Future<List<DeskewPageResult>>? _analysis;

  Future<List<DeskewPageResult>> _auto(
    List<int> pages,
    Map<int, PageCorrection> drafts,
    void Function(int, int) progress,
  ) async {
    final pdf = context.read<PdfProvider>();
    final input = pdf.snapshot();
    final session = DeskewSession(
      DeskewInput(
        bytes: input.bytes,
        sourcePath: input.sourcePath,
        pageOrder: input.pageOrder,
        rotations: input.rotations,
        password: input.password,
        corrections: {
          ...input.corrections,
          for (final e in drafts.entries) input.pageOrder[e.key]: e.value,
        },
      ),
    );
    _session = session;
    final task = session.analyze(pages, onProgress: progress);
    _analysis = task;
    try {
      return await task;
    } finally {
      await session.dispose();
      if (identical(_session, session)) {
        _session = null;
        _analysis = null;
      }
    }
  }

  @override
  void dispose() {
    _session?.cancel();
    // _auto owns disposal after the in-flight native operation has finished.
    _analysis?.ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pdf = context.watch<PdfProvider>();
    final original = pdf.getOriginalPageIndex(pdf.currentPage - 1);
    final page = pdf.document!.pages[original];
    final turns = pdf.getPageRotation(pdf.currentPage - 1) ~/ 90;
    final current = pdf.getPageCorrection(pdf.currentPage - 1);
    return RotationEditor(
      pageChild: RotatedBox(
        quarterTurns: turns,
        child: PdfPageSnapshot(page: page),
      ),
      pageSize: Size(
        turns.isOdd ? page.height : page.width,
        turns.isOdd ? page.width : page.height,
      ),
      currentPage: pdf.currentPage,
      pageCount: pdf.pageCount,
      initialDegrees: current.degrees,
      initialKeepAll: current.keepAll,
      initialCorrections: {
        for (final e in pdf.pageOrder.indexed)
          if (pdf.corrections.containsKey(e.$2)) e.$1: pdf.corrections[e.$2]!,
      },
      onViewPage: pdf.setPage,
      onAuto: _auto,
      onCancel: widget.onClose,
      onApply: (selection) {
        final before = pdf.corrections;
        final after = Map<int, PageCorrection>.of(before);
        for (final e in selection.corrections!.entries) {
          final original = pdf.getOriginalPageIndex(e.key);
          if (e.value.degrees == 0) {
            after.remove(original);
          } else {
            after[original] = e.value;
          }
        }
        if (!_same(before, after)) {
          context.read<HistoryProvider>().execute(
            CorrectPagesCommand(before: before, after: after),
            pdf,
          );
        }
        widget.onClose();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.s.rotationApplied(selection.pageIndices.length),
            ),
          ),
        );
      },
    );
  }

  bool _same(Map<int, PageCorrection> a, Map<int, PageCorrection> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}
