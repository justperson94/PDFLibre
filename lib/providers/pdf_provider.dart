import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../l10n/strings.dart';
import '../services/file_service.dart';
import '../models/page_correction.dart';
import '../services/pdf_edit_service.dart';
import '../services/pdf_deskew_transform.dart';
import '../utils/pdf_open_helper.dart';

/// Provider for managing PDF document state
class PdfProvider extends ChangeNotifier {
  PdfDocument? _document;
  Uint8List? _pdfBytes;
  Uint8List? _originalPdfBytes;
  int _version = 0;
  int _viewerVersion = 0;
  String _originalFilePath = '';
  String _fileName = '';
  String _fileSize = '';
  int _currentPage = 1;
  bool _isGridView = false;
  bool _isLoading = false;
  String? _error;

  /// Rotation angle per page (original page index -> 0, 90, 180, 270)
  final Map<int, int> _rotations = {};
  final Map<int, PageCorrection> _corrections = {};

  /// Page display order (display index -> original page index)
  List<int> _pageOrder = [];

  /// The password that successfully unlocked the current document, if any.
  /// Held in memory only — never persisted — so the secondary
  /// [PdfViewer.data] load that pdfrx performs in the body widget can
  /// supply the same password without prompting the user a second time.
  String? _password;

  Timer? _encodeTimer;
  bool _rebuilding = false;
  bool _rebuildRequested = false;
  bool _disposed = false;

  // === Getters ===
  PdfDocument? get document => _document;
  Uint8List? get pdfBytes => _pdfBytes;
  Uint8List? get originalPdfBytes => _originalPdfBytes;
  int get version => _version;
  int get viewerVersion => _viewerVersion;
  bool get hasDocument => _document != null;
  int get pageCount => _document?.pages.length ?? 0;
  int get currentPage => _currentPage;
  bool get isGridView => _isGridView;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String get fileName => _fileName;
  String get fileSize => _fileSize;
  String get originalFilePath => _originalFilePath;
  Map<int, int> get rotations => Map.unmodifiable(_rotations);
  Map<int, PageCorrection> get corrections => Map.unmodifiable(_corrections);
  PageCorrection getPageCorrection(int displayIndex) =>
      _corrections[getOriginalPageIndex(displayIndex)] ??
      const PageCorrection(0);

  PdfEditInput snapshot() {
    if (_originalPdfBytes == null) throw StateError('No document');
    return PdfEditInput(
      bytes: _originalPdfBytes!,
      sourcePath: _originalFilePath,
      pageOrder: _pageOrder,
      rotations: _rotations,
      corrections: _corrections,
      password: _password,
    );
  }

  /// Replace the full original-index correction map as one history operation.
  void applyCorrections(Map<int, PageCorrection> values) {
    if (_document == null) return;
    for (final e in values.entries) {
      if (e.key < 0 ||
          e.key >= pageCount ||
          !e.value.degrees.isFinite ||
          e.value.degrees.abs() > 180) {
        throw ArgumentError('Invalid correction');
      }
    }
    _corrections
      ..clear()
      ..addAll(values);
    _version++;
    notifyListeners();
    _scheduleRebuild();
  }

  List<int> get pageOrder => List.unmodifiable(_pageOrder);

  /// True when the currently-loaded document required (and was unlocked
  /// with) a password.
  bool get isEncrypted => _password != null;

  /// The password that unlocked the current document, if any. In-memory
  /// only; surfaced to flows that need to re-encrypt or decrypt via the
  /// bundled qpdf binary.
  String? get currentPassword => _password;

  /// A PasswordProvider that immediately returns the cached password for the
  /// currently-loaded document, or null if the document was not encrypted.
  /// Use when handing the same bytes to a secondary pdfrx widget (e.g. the
  /// in-app viewer) that performs its own open call.
  PdfPasswordProvider? get viewerPasswordProvider {
    final pw = _password;
    if (pw == null) return null;
    return () => pw;
  }

  /// Original page index for a given display index
  int getOriginalPageIndex(int displayIndex) => _pageOrder[displayIndex];

  /// Returns rotation angle for a given display index
  int getPageRotation(int displayIndex) =>
      _rotations[_pageOrder[displayIndex]] ?? 0;

  /// Load a PDF file.
  ///
  /// [passwordProvider] is called when the PDF is encrypted; it returns the
  /// password to attempt, or null to abort. pdfrx will keep invoking the
  /// callback until it returns a working password or null.
  Future<bool> loadPdf(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
  }) async {
    if (_disposed) return false;
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final file = File(filePath);
      if (!file.existsSync()) {
        throw FileSystemException(S.current.fileNotFound, filePath);
      }

      // Read file as bytes and pass directly to pdfium (bypasses macOS sandbox)
      final bytes = await file.readAsBytes();
      if (_disposed) return false;

      // Wrap the caller's PasswordProvider so we can capture the password
      // that successfully unlocked the document. pdfrx invokes the provider
      // in a loop until one of its returns works; after openData returns
      // we know the most recent non-null value is the correct one.
      String? candidatePassword;
      PdfPasswordProvider? captureProvider;
      if (passwordProvider != null) {
        captureProvider = () async {
          final value = await passwordProvider();
          candidatePassword = value;
          return value;
        };
      }
      final document = await PdfDocument.openData(
        bytes,
        sourceName: filePath,
        passwordProvider: captureProvider,
      );
      if (_disposed) {
        await document.dispose();
        return false;
      }
      // Commit only after opening succeeds. A failed/cancelled replacement
      // must retain the current document, edits and the screen's context.
      _encodeTimer?.cancel();
      final previousDocument = _document;
      final previousPath = _originalFilePath;
      _document = document;
      _password = candidatePassword;
      _originalPdfBytes = bytes;
      _pdfBytes = bytes;
      _version++;
      _viewerVersion++;
      _originalFilePath = filePath;
      _fileName = Uri.file(filePath).pathSegments.last;
      _fileSize = FileService.formatFileSize(bytes.length);
      _currentPage = 1;
      _rotations.clear();
      _corrections.clear();
      _pageOrder = List.generate(_document!.pages.length, (i) => i);
      previousDocument?.dispose();
      if (previousPath.isNotEmpty && previousPath != filePath) {
        PdfPasswordCache.remove(previousPath);
      }
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      if (_disposed) return false;
      _isLoading = false;
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// Apply page rotation (for command system, based on original page index)
  void applyRotation(int originalPageIndex, {required bool clockwise}) {
    if (_document == null) return;

    final current = _rotations[originalPageIndex] ?? 0;
    final delta = clockwise ? 90 : -90;
    final newRotation = ((current + delta) % 360 + 360) % 360;

    if (newRotation == 0) {
      _rotations.remove(originalPageIndex);
    } else {
      _rotations[originalPageIndex] = newRotation;
    }

    _version++;
    debugPrint(
      '[PDFLibre] Rotate page ${originalPageIndex + 1} ${clockwise ? 'CW' : 'CCW'} 90° → $newRotation°',
    );
    notifyListeners();
    _scheduleRebuild();
  }

  /// Apply page reorder (for command system, based on display index)
  void applyReorder(int oldDisplayIndex, int newDisplayIndex) {
    if (_document == null) return;
    if (oldDisplayIndex == newDisplayIndex) return;
    if (oldDisplayIndex < 0 || oldDisplayIndex >= _pageOrder.length) return;
    if (newDisplayIndex < 0 || newDisplayIndex >= _pageOrder.length) return;

    // 현재 페이지는 "몇 번째 표시 위치"가 아니라 "어느 원본 페이지"를 보고
    // 있는지가 기준이다. 다른 페이지가 현재 위치를 가로질러 이동해도 같은
    // 원본 페이지를 계속 가리키도록, 이동 전 원본 인덱스를 기억했다가
    // 이동 후 새 표시 위치를 되찾는다.
    final currentOriginal =
        (_currentPage >= 1 && _currentPage <= _pageOrder.length)
        ? _pageOrder[_currentPage - 1]
        : null;

    final item = _pageOrder.removeAt(oldDisplayIndex);
    _pageOrder.insert(newDisplayIndex, item);

    if (currentOriginal != null) {
      _currentPage = _pageOrder.indexOf(currentOriginal) + 1;
    }

    _version++;
    debugPrint(
      '[PDFLibre] Reorder page ${oldDisplayIndex + 1} → ${newDisplayIndex + 1}',
    );
    notifyListeners();
    _scheduleRebuild();
  }

  /// Schedule debounced viewer bytes rebuild
  void _scheduleRebuild() {
    _encodeTimer?.cancel();
    _encodeTimer = Timer(
      const Duration(milliseconds: 300),
      _rebuildViewerBytes,
    );
  }

  /// Check if page order is the default order
  bool get _isDefaultOrder {
    for (var i = 0; i < _pageOrder.length; i++) {
      if (_pageOrder[i] != i) return false;
    }
    return true;
  }

  /// Debounced viewer bytes rebuild
  Future<void> _rebuildViewerBytes() async {
    if (_disposed || _document == null || _originalPdfBytes == null) return;
    if (_rebuilding) {
      _rebuildRequested = true;
      return;
    }
    _rebuilding = true;
    try {
      do {
        _rebuildRequested = false;
        await _rebuildCurrentVersion();
      } while (_rebuildRequested && !_disposed);
    } finally {
      _rebuilding = false;
    }
  }

  bool _isCurrentRebuild(int version) => !_disposed && _version == version;

  Future<void> _rebuildCurrentVersion() async {
    if (_disposed || _document == null || _originalPdfBytes == null) return;
    final versionAtStart = _version;

    if (_rotations.isEmpty && _corrections.isEmpty && _isDefaultOrder) {
      if (!identical(_pdfBytes, _originalPdfBytes)) {
        _pdfBytes = _originalPdfBytes;
        _viewerVersion++;
        notifyListeners();
      }
      return;
    }

    PdfDocument? sourceDoc;
    PdfDocument? targetDoc;
    final originalBytes = _originalPdfBytes!;
    final order = List<int>.of(_pageOrder);
    final rotations = Map<int, int>.of(_rotations);
    final corrections = Map<int, PageCorrection>.of(_corrections);
    final cachedPassword = _password;
    try {
      sourceDoc = await PdfDocument.openData(
        originalBytes,
        sourceName: 'temp_source',
        passwordProvider: cachedPassword == null ? null : () => cachedPassword,
      );
      if (!_isCurrentRebuild(versionAtStart)) return;
      targetDoc = await PdfDocument.createNew(sourceName: 'temp_target');
      if (!_isCurrentRebuild(versionAtStart)) return;

      final newPages = <PdfPage>[];
      for (final origIdx in order) {
        var page = sourceDoc.pages[origIdx];
        final turns = ((rotations[origIdx] ?? 0) % 360) ~/ 90;
        for (var t = 0; t < turns; t++) {
          page = page.rotatedCW90();
        }
        newPages.add(page);
      }
      targetDoc.pages = newPages;
      await targetDoc.assemble();
      if (!_isCurrentRebuild(versionAtStart)) return;
      if (corrections.isNotEmpty) {
        await targetDoc.reloadPages(
          pageNumbersToReload: List.generate(
            targetDoc.pages.length,
            (i) => i + 1,
          ),
        );
        await PdfPageTransform.apply(targetDoc, {
          for (final e in order.indexed)
            if (corrections.containsKey(e.$2)) e.$1: corrections[e.$2]!,
        });
      }
      final bytes = await targetDoc.encodePdf();

      if (!_isCurrentRebuild(versionAtStart)) return;

      _pdfBytes = bytes;
      _viewerVersion++;
      notifyListeners();
    } catch (e) {
      debugPrint('[PDFLibre] Rebuild viewer bytes failed: $e');
    } finally {
      // 새 작업을 시작하기 전에 네이티브 문서의 비동기 해제를 기다린다.
      // 한 문서의 해제가 실패해도 다른 문서는 반드시 해제한다.
      for (final document in [targetDoc, sourceDoc]) {
        try {
          await document?.dispose();
        } catch (e) {
          debugPrint('[PDFLibre] Rebuild document cleanup failed: $e');
        }
      }
    }
  }

  /// Close document
  void closeDocument() {
    _encodeTimer?.cancel();
    _rebuildRequested = false;
    // 진행 중인 _rebuildViewerBytes가 있다면 버전 가드에 걸려 결과를 버리게
    // 한다 — 닫힌 문서의 바이트가 _pdfBytes로 되살아나는 것을 방지.
    _version++;
    _document?.dispose();
    // Drop the cached unlock password for this file so reopening it later
    // (or by someone else on this machine) forces a fresh prompt.
    if (_originalFilePath.isNotEmpty) {
      PdfPasswordCache.remove(_originalFilePath);
    }
    _document = null;
    _pdfBytes = null;
    _originalPdfBytes = null;
    _password = null;
    _originalFilePath = '';
    _fileName = '';
    _fileSize = '';
    _currentPage = 1;
    _rotations.clear();
    _corrections.clear();
    _pageOrder = [];
    _error = null;
    notifyListeners();
  }

  // === Page navigation ===
  void setPage(int page) {
    if (page >= 1 && page <= pageCount && page != _currentPage) {
      _currentPage = page;
      notifyListeners();
    }
  }

  void nextPage() => setPage(_currentPage + 1);
  void prevPage() => setPage(_currentPage - 1);

  // === View mode ===
  void setGridView(bool isGrid) {
    if (_isGridView != isGrid) {
      _isGridView = isGrid;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _version++;
    _rebuildRequested = false;
    _encodeTimer?.cancel();
    _document?.dispose();
    _document = null;
    _pdfBytes = null;
    _originalPdfBytes = null;
    _password = null;
    super.dispose();
  }
}
