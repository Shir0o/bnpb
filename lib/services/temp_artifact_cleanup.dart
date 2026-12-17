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

  static Future<bool> run() async {
    var complete = true;
    try {
      final tempDir = await getTemporaryDirectory();
      if (!await tempDir.exists()) return complete;
      await for (final entity in tempDir.list(followLinks: false)) {
        final name = p.basename(entity.path);
        final isManagedDir = entity is Directory &&
            (name == syncDirName || name.startsWith(exportDirPrefix));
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
}
