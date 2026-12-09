import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/providers/pdf_provider.dart';
import 'package:pdfrx/pdfrx.dart';

class _Document extends Fake implements PdfDocument {
  bool disposed = false;
  @override
  List<PdfPage> get pages => List.generate(3, (_) => _Page());
  @override
  Future<void> dispose() async => disposed = true;
}

class _Page extends Fake implements PdfPage {}

class _Backend extends Fake implements PdfrxEntryFunctions {
  final documents = <_Document>[];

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
    if (data.first == 0) throw const FormatException('Corrupt PDF');
    if (data.first == 2 && await passwordProvider?.call() == null) {
      throw StateError('Password cancelled');
    }
    final doc = _Document();
    documents.add(doc);
    return doc;
  }
}

void main() {
  late Directory dir;
  late PdfProvider provider;
  late PdfrxEntryFunctions previousBackend;
  late _Backend backend;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pdflibre-open-test-');
    for (final entry in {
      'a.pdf': 1,
      'b.pdf': 1,
      'bad.pdf': 0,
      'locked.pdf': 2,
    }.entries) {
      await File('${dir.path}/${entry.key}').writeAsBytes([entry.value]);
    }
    previousBackend = PdfrxEntryFunctions.instance;
    backend = _Backend();
    PdfrxEntryFunctions.instance = backend;
    provider = PdfProvider();
  });

  tearDown(() async {
    provider.dispose();
    PdfrxEntryFunctions.instance = previousBackend;
    await dir.delete(recursive: true);
  });

  for (final name in ['bad.pdf', 'missing.pdf', 'locked.pdf']) {
    test('opening $name preserves the current document and edits', () async {
      expect(await provider.loadPdf('${dir.path}/a.pdf'), isTrue);
      provider.setPage(2);
      provider.applyRotation(0, clockwise: true);
      provider.applyReorder(0, 2);
      final bytes = provider.pdfBytes;
      final page = provider.currentPage;
      final order = provider.pageOrder;
      final version = provider.viewerVersion;
      final loadedStates = <bool>[];
      provider.addListener(() => loadedStates.add(provider.hasDocument));

      expect(
        await provider.loadPdf(
          '${dir.path}/$name',
          passwordProvider: () => null,
        ),
        isFalse,
      );
      expect(provider.document, same(backend.documents.first));
      expect(backend.documents.first.disposed, isFalse);
      expect(provider.pdfBytes, same(bytes));
      expect(provider.fileName, 'a.pdf');
      expect(provider.currentPage, page);
      expect(provider.pageOrder, order);
      expect(provider.rotations, {0: 90});
      expect(provider.viewerVersion, version);
      expect(provider.isLoading, isFalse);
      expect(loadedStates, everyElement(isTrue));
    });
  }

  test('a successful retry replaces and disposes the old document', () async {
    await provider.loadPdf('${dir.path}/a.pdf');
    await provider.loadPdf('${dir.path}/bad.pdf');
    expect(await provider.loadPdf('${dir.path}/b.pdf'), isTrue);
    expect(provider.fileName, 'b.pdf');
    expect(provider.error, isNull);
    expect(provider.currentPage, 1);
    expect(backend.documents.first.disposed, isTrue);
    expect(provider.document, same(backend.documents.last));
  });

  test('failed initial open remains empty and reports the error', () async {
    expect(await provider.loadPdf('${dir.path}/bad.pdf'), isFalse);
    expect(provider.hasDocument, isFalse);
    expect(provider.error, contains('Corrupt PDF'));
    expect(provider.isLoading, isFalse);
  });
}
