import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/providers/pdf_provider.dart';
import 'package:pdfrx/pdfrx.dart';

class _Page extends Fake implements PdfPage {
  _Page(this.pageNumber);
  @override
  final int pageNumber;
  @override
  PdfPageRotation get rotation => PdfPageRotation.none;
}

class _Document extends Fake implements PdfDocument {
  @override
  List<PdfPage> pages = List.generate(3, (i) => _Page(i + 1));
  bool disposed = false;
  @override
  Future<void> dispose() async => disposed = true;
}

class _Target extends _Document {
  final assembly = Completer<void>();
  Completer<void>? release;
  int encodes = 0;
  @override
  Future<bool> assemble() async {
    await assembly.future;
    return true;
  }

  @override
  Future<Uint8List> encodePdf({
    bool incremental = false,
    bool removeSecurity = false,
  }) async {
    encodes++;
    return Uint8List.fromList([
      for (final page in pages) page.pageNumber * 4 + page.rotation.index,
    ]);
  }

  @override
  Future<void> dispose() async {
    await release?.future;
    disposed = true;
  }
}

class _Backend extends Fake implements PdfrxEntryFunctions {
  final opened = <_Document>[];
  final opening = Completer<void>();
  Completer<void>? openGate;
  final sources = <_Document>[];
  final targets = <_Target>[];
  int maxSources = 0;
  int maxTargets = 0;

  @override
  Future<PdfDocument> openData(
    Uint8List data, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    String? sourceName,
    bool allowDataOwnershipTransfer = false,
    bool useProgressiveLoading = false,
    void Function()? onDispose,
  }) async {
    final doc = _Document();
    opened.add(doc);
    if (!opening.isCompleted) opening.complete();
    await openGate?.future;
    if (sourceName == 'temp_source') {
      sources.add(doc);
      final active = sources.where((d) => !d.disposed).length;
      if (active > maxSources) maxSources = active;
    }
    return doc;
  }

  @override
  Future<PdfDocument> createNew({required String sourceName}) async {
    final doc = _Target();
    targets.add(doc);
    final active = targets.where((d) => !d.disposed).length;
    if (active > maxTargets) maxTargets = active;
    return doc;
  }
}

void main() {
  late Directory directory;
  late _Backend backend;
  late PdfProvider provider;
  late PdfrxEntryFunctions previous;
  var disposed = false;
  void disposeProvider() {
    if (!disposed) provider.dispose();
    disposed = true;
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('pdflibre-rebuild-');
    await File('${directory.path}/source.pdf').writeAsBytes([1]);
    previous = PdfrxEntryFunctions.instance;
    backend = _Backend();
    PdfrxEntryFunctions.instance = backend;
    provider = PdfProvider();
    disposed = false;
  });
  tearDown(() async {
    disposeProvider();
    for (var i = 0; i < 8; i++) {
      for (final target in backend.targets) {
        if (!target.assembly.isCompleted) target.assembly.complete();
        final release = target.release;
        if (release != null && !release.isCompleted) release.complete();
      }
      await Future<void>.value();
    }
    PdfrxEntryFunctions.instance = previous;
    await directory.delete(recursive: true);
  });

  Future<void> open(WidgetTester tester) async {
    expect(
      await tester.runAsync(
        () => provider.loadPdf('${directory.path}/source.pdf'),
      ),
      isTrue,
    );
  }

  testWidgets('disposing during open releases the arriving document', (
    tester,
  ) async {
    await tester.runAsync(() async {
      backend.openGate = Completer<void>();
      final loading = provider.loadPdf('${directory.path}/source.pdf');
      await backend.opening.future;
      disposeProvider();
      backend.openGate!.complete();
      expect(await loading, isFalse);
      expect(backend.opened.single.disposed, isTrue);
    });
  });

  testWidgets(
    'rapid edits coalesce and await native cleanup before rebuilding',
    (tester) async {
      await open(tester);
      provider.applyReorder(0, 2);
      await tester.pump(const Duration(milliseconds: 301));
      expect(backend.targets, hasLength(1));
      final first = backend.targets.single;
      first.release = Completer<void>();
      provider.applyReorder(2, 0);
      provider.applyRotation(1, clockwise: true);
      await tester.pump(const Duration(milliseconds: 301));
      expect(backend.targets, hasLength(1));
      first.assembly.complete();
      await tester.pump();
      expect(
        first.encodes,
        0,
        reason: 'Superseded results must not allocate PDF bytes',
      );
      expect(
        backend.targets,
        hasLength(1),
        reason: 'Native cleanup is still pending',
      );
      first.release!.complete();
      await tester.pump();
      expect(backend.targets, hasLength(2));
      final latest = backend.targets.last;
      latest.assembly.complete();
      await tester.pump();
      expect(provider.pdfBytes, [4, 9, 12]);
      expect(provider.viewerVersion, 2);
      expect(backend.maxSources, 1);
      expect(backend.maxTargets, 1);
      expect(backend.targets.every((d) => d.disposed), isTrue);
      expect(backend.sources.every((d) => d.disposed), isTrue);
    },
  );

  for (final action in ['close', 'dispose']) {
    testWidgets(
      '$action discards pending edits without encoding or reopening',
      (tester) async {
        await open(tester);
        provider.applyReorder(0, 2);
        await tester.pump(const Duration(milliseconds: 301));
        final first = backend.targets.single;
        provider.applyRotation(1, clockwise: true);
        await tester.pump(const Duration(milliseconds: 301));
        if (action == 'close') {
          provider.closeDocument();
        } else {
          disposeProvider();
        }
        for (final target in backend.targets) {
          if (!target.assembly.isCompleted) target.assembly.complete();
        }
        await tester.pump();
        expect(backend.targets, hasLength(1));
        expect(first.encodes, 0);
        expect(backend.targets.every((d) => d.disposed), isTrue);
        expect(backend.sources.every((d) => d.disposed), isTrue);
        if (action == 'close') {
          expect(provider.pdfBytes, isNull);
          expect(provider.hasDocument, isFalse);
        }
      },
    );
  }
}
