import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/services/file_service.dart';

class _Picker extends FilePicker {
  String? initial;
  String? result;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async {
    initial = initialDirectory;
    return result;
  }
}

void main() {
  test(
    'fixed output folder takes priority, missing folder falls back',
    () async {
      final picker = _Picker();
      final root = await Directory.systemTemp.createTemp('pdflibre-folder-');
      final recent = await Directory('${root.path}/recent').create();
      final fixed = await Directory('${root.path}/fixed').create();
      FilePicker.platform = picker;
      try {
        picker.result = recent.path;
        await FileService.pickSaveDirectory();
        picker.result = null;

        await FileService.pickSaveDirectory(
          initialDirectoryOverride: fixed.path,
        );
        expect(picker.initial, fixed.path);
        await fixed.delete();
        await FileService.pickSaveDirectory(
          initialDirectoryOverride: fixed.path,
        );
        expect(picker.initial, recent.path);
        await FileService.pickSaveDirectory();
        expect(picker.initial, recent.path);
      } finally {
        await root.delete(recursive: true);
      }
    },
  );
}
