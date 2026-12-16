import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'google_drive_service.dart';
import 'security_service.dart';

/// A file in the sync folder. [id] is the Drive file ID, or the local path.
class SyncFolderEntry {
  final String id;
  final String name;
  final DateTime? createdTime;
  final DateTime? modifiedTime;
  final int? size;

  /// False when Drive says this app can't delete the file (for example, a
  /// file another account put in the folder).
  final bool canDelete;

  const SyncFolderEntry({
    required this.id,
    required this.name,
    this.createdTime,
    this.modifiedTime,
    this.size,
    this.canDelete = true,
  });
}

/// The shared sync folder, on Google Drive or a local (often cloud-synced)
/// directory. Used for the sync key file and for migrating delta files.
abstract class SyncFolder {
  /// Lists files, optionally only those whose name contains [nameContains].
  Future<List<SyncFolderEntry>> list({String? nameContains});

  Future<Uint8List> read(SyncFolderEntry entry);

  /// Writes a new file. On Drive this always creates a new file rather than
  /// updating one in place, so Drive keeps no old revision of the content.
  Future<SyncFolderEntry> create(String name, List<int> bytes);

  /// Deletes a file permanently: Drive's delete (not Trash), or a local
  /// overwrite-then-delete. A file that is already gone counts as deleted.
  Future<void> delete(SyncFolderEntry entry);

  /// How long a file written here may take to reach other devices' copies of
  /// the folder. Turning encryption on waits this long and checks again for
  /// another device's key file before using its own.
  Duration get settleDelay;
}

class LocalSyncFolder implements SyncFolder {
  final Directory directory;

  /// A cloud-synced folder (iCloud, Dropbox, OneDrive) can take a while to
  /// bring in another device's key file.
  static Duration defaultSettleDelay = const Duration(seconds: 5);

  LocalSyncFolder(this.directory, {Duration? settleDelay})
      : settleDelay = settleDelay ?? defaultSettleDelay;

  @override
  final Duration settleDelay;

  @override
  Future<List<SyncFolderEntry>> list({String? nameContains}) async {
    if (!await directory.exists()) return const [];
    final entries = <SyncFolderEntry>[];
    await for (final entity in directory.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name.endsWith('.tmp')) continue;
      if (nameContains != null && !name.contains(nameContains)) continue;
      final stat = await entity.stat();
      entries.add(
        SyncFolderEntry(
          id: entity.path,
          name: name,
          createdTime: stat.modified,
          modifiedTime: stat.modified,
          size: stat.size,
        ),
      );
    }
    return entries;
  }

  @override
  Future<Uint8List> read(SyncFolderEntry entry) => File(entry.id).readAsBytes();

  @override
  Future<SyncFolderEntry> create(String name, List<int> bytes) async {
    final target = File(p.join(directory.path, name));
    final temp = File('${target.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(target.path);
    final stat = await target.stat();
    return SyncFolderEntry(
      id: target.path,
      name: name,
      createdTime: stat.modified,
      modifiedTime: stat.modified,
      size: stat.size,
    );
  }

  @override
  Future<void> delete(SyncFolderEntry entry) async {
    final file = File(entry.id);
    if (await file.exists()) await SecurityService.securelyWipeFile(file);
  }
}

class DriveSyncFolder implements SyncFolder {
  final GoogleDriveService drive;

  DriveSyncFolder(this.drive);

  @override
  Duration get settleDelay => Duration.zero;

  @override
  Future<List<SyncFolderEntry>> list({String? nameContains}) async {
    final files = nameContains == null
        ? await drive.listSyncFiles()
        : await drive.listSyncFilesNamed(nameContains);
    return [
      for (final f in files)
        if (f.id != null && f.name != null)
          SyncFolderEntry(
            id: f.id!,
            name: f.name!,
            createdTime: f.createdTime,
            modifiedTime: f.modifiedTime,
            size: int.tryParse(f.size ?? ''),
            canDelete: f.capabilities?.canDelete ?? true,
          ),
    ];
  }

  @override
  Future<Uint8List> read(SyncFolderEntry entry) =>
      drive.downloadFileBytes(entry.id);

  @override
  Future<SyncFolderEntry> create(String name, List<int> bytes) async {
    final file = await drive.createSyncFile(name, bytes);
    return SyncFolderEntry(
      id: file.id!,
      name: file.name ?? name,
      createdTime: file.createdTime,
    );
  }

  @override
  Future<void> delete(SyncFolderEntry entry) =>
      drive.deleteFile(entry.id, name: entry.name);
}
