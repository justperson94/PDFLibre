import 'dart:io';

import 'package:path/path.dart' as p;

/// New feature exports must never replace any of their source files.
class OutputFileService {
  static String pdfPath(String path) =>
      p.extension(path).toLowerCase() == '.pdf' ? path : '$path.pdf';

  static Future<bool> isSource(String output, Iterable<String> sources) async {
    final normalized = p.normalize(p.absolute(output));
    for (final source in sources) {
      final sourcePath = p.normalize(p.absolute(source));
      if (Platform.isWindows || Platform.isMacOS) {
        if (normalized.toLowerCase() == sourcePath.toLowerCase()) return true;
      } else if (normalized == sourcePath) {
        return true;
      }
      if (await File(output).exists() &&
          await File(source).exists() &&
          await FileSystemEntity.identical(
            await File(output).resolveSymbolicLinks(),
            await File(source).resolveSymbolicLinks(),
          )) {
        return true;
      }
    }
    return false;
  }
}
