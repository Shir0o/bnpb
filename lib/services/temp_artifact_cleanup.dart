import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Removes export and sync working files from the temporary directory.
///
/// Operations normally clean up in a `finally` block, but a process kill can
/// leave plaintext contact data behind. This sweep runs on startup and during
/// secure purge. Returns `false` when an artifact could not be removed.
class TempArtifactCleanup {
  const TempArtifactCleanup._();

  /// Prefix for each export operation's private temp directory.
  static const String exportDirPrefix = 'bnpb_export_';

  /// Google Drive sync staging directory.
  static const String syncDirName = 'google_sync';

  /// Shared export copies created by `share_plus`.
  static const String sharePlusDirName = 'share_plus';

  /// Picked import copies created by `file_picker` (Android).
  static const String filePickerDirName = 'file_picker';

  /// Picked import copies created by `file_picker` on Apple platforms.
  static const String flutterFilePickerDirName = 'flutter_file_picker';

  static const Set<String> _managedDirNames = {
    syncDirName,
    sharePlusDirName,
    filePickerDirName,
    flutterFilePickerDirName,
  };

  static Future<bool> run() async {
    var complete = true;
    try {
      final tempDir = await getTemporaryDirectory();
      if (!await tempDir.exists()) return complete;
      await for (final entity in tempDir.list(followLinks: false)) {
        final name = p.basename(entity.path);
        final isManagedDir = entity is Directory &&
            (_managedDirNames.contains(name) ||
                name.startsWith(exportDirPrefix));
        final isLegacyExport =
            entity is File && name.startsWith('contacts_export_');
        if (!isManagedDir && !isLegacyExport) continue;
        try {
          await entity.delete(recursive: true);
        } catch (_) {
          complete = false;
        }
      }
    } catch (_) {
      complete = false;
    }
    return complete;
  }

  /// Deletes a picked import file only when it is a temporary copy created by
  /// `file_picker`, never the user's original file on desktop/macOS.
  static Future<void> deletePickedFileIfCached(String path) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final tempPath = p.canonicalize(tempDir.path);
      final targetPath = p.canonicalize(path);
      final relative = p.relative(targetPath, from: tempPath);
      if (relative == '.' ||
          relative == '..' ||
          relative.startsWith('..${p.separator}') ||
          p.isAbsolute(relative)) {
        return;
      }
      final firstSegment = p.split(relative).first;
      final inPickerDir = firstSegment == filePickerDirName ||
          firstSegment == flutterFilePickerDirName;
      // iOS exports picked documents directly under the temp directory in
      // UUID subdirectories, so any temp path is a picker copy there.
      final isMobileTempCopy = Platform.isAndroid || Platform.isIOS;
      if (!inPickerDir && !isMobileTempCopy) return;
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort cleanup; a non-cache path or missing file is ignored.
    }
  }
}
