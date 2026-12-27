import 'dart:convert';
import 'dart:io';

import 'package:bnpb/db/daos/contact_prayed_dao.dart';
import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/prayer_list.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/interaction.dart';
import 'package:bnpb/models/prayer_request.dart';
import 'package:bnpb/models/relationship.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:bnpb/services/sync_cipher.dart';
import 'package:bnpb/services/sync_crypto.dart';

/// Why an import left a delta file unprocessed. A skipped file is retried
/// when the device's encryption state changes, or when the file itself
/// changes (its size or modified time).
enum SyncSkipReason {
  /// A plaintext or format-v1 file on a device that has a sync key: held for
  /// "Encrypt existing sync files" rather than imported, so nobody with write
  /// access to the folder can inject changes.
  heldForMigration,

  /// An encrypted file this device has no key (or v1 passphrase) for.
  locked,

  /// A v2 file encrypted under a different sync key.
  wrongKey,

  /// Damaged, tampered, renamed, or under the wrong v1 passphrase.
  unreadable,

  /// A newer file format: needs a newer BNPB.
  needsNewerApp,
}

/// A delta file an import skipped, and the size and modified time it had
/// then. A file that changes since is read again.
class SyncSkippedFile {
  final SyncSkipReason reason;
  final String? fingerprint;

  const SyncSkippedFile(this.reason, this.fingerprint);
}

class SyncCoordinator {
  static const _lastExportKey = 'sync_last_export_time';
  // Set once an export has run with the instant-based updatedSince queries
  // (#313). Cursors saved before that were applied by text comparison and may
  // have skipped edits, so the first export after upgrading ignores the cursor.
  static const _catchUpDoneKey = 'sync_export_catch_up_v1';
  static const _deviceIdKey = 'sync_device_id';
  static const _processedFilesKey = 'sync_processed_files';
  static const _skippedFilesKey = 'sync_skipped_files';

  static const deltaJsonSuffix = '_data.json';
  static const deltaEncSuffix = '_data.enc';

  final DBHelper _db;
  final SyncCryptoRunner _runCrypto;

  /// The shared sync key. When set, new deltas are format-v2 `.enc` files and
  /// plaintext or v1 deltas are held for the migrator instead of imported.
  SyncKey? syncKey;

  /// A format-v1 sync passphrase, used only while [syncKey] is null: v1
  /// files are read with it and new deltas are written as v1.
  String? syncPassphrase;

  /// Earlier sync keys this device used, kept so files written under them
  /// can still be read. Never used to write.
  List<SyncKey> retiredKeys = const [];

  SyncCoordinator(
    this._db, {
    this.syncKey,
    this.syncPassphrase,
    SyncCryptoRunner? runCrypto,
  }) : _runCrypto = runCrypto ?? runSyncCryptoInIsolate;

  /// `<deviceId>_<epochMs>` for a delta file name, or null if [name] isn't a
  /// delta file.
  static String? deltaStem(String name) {
    if (name.endsWith(deltaJsonSuffix)) {
      return name.substring(0, name.length - deltaJsonSuffix.length);
    }
    if (name.endsWith(deltaEncSuffix)) {
      return name.substring(0, name.length - deltaEncSuffix.length);
    }
    return null;
  }

  static bool isDeltaFile(String name) => deltaStem(name) != null;

  /// Processed files are recorded by stem, so a `.json` delta and its `.enc`
  /// copy count once. Older builds recorded the full `.json` name.
  static bool isProcessed(Set<String> processed, String name) {
    final stem = deltaStem(name);
    if (stem == null) return processed.contains(name);
    return processed.contains(stem) ||
        processed.contains('$stem$deltaJsonSuffix');
  }

  /// Identifies a file's content for [SyncSkippedFile]: its size and
  /// modified time.
  static String fingerprint(int? size, DateTime? modified) =>
      '${size ?? '?'}:${modified?.toUtc().millisecondsSinceEpoch ?? '?'}';

  /// Moves the export cursor back to [to] (or to the start when null), so
  /// the next export includes every change made since then. Used when this
  /// device's sync key is replaced: what it exported under the old key is
  /// exported again under the new one.
  static Future<void> rewindExportCursor(DateTime? to) async {
    final prefs = await SharedPreferences.getInstance();
    if (to == null) {
      await prefs.remove(_lastExportKey);
      return;
    }
    final current = prefs.getString(_lastExportKey);
    final currentTime = current == null ? null : DateTime.tryParse(current);
    if (currentTime == null || currentTime.isBefore(to)) return;
    await prefs.setString(_lastExportKey, to.toUtc().toIso8601String());
  }

  static int deltaTimestamp(String name) {
    final stem = deltaStem(name) ?? name;
    final lastUnderscore = stem.lastIndexOf('_');
    if (lastUnderscore == -1) return 0;
    return int.tryParse(stem.substring(lastUnderscore + 1)) ?? 0;
  }

  Future<String> getDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceIdKey);
    if (id == null) {
      id = const Uuid().v4();
      await prefs.setString(_deviceIdKey, id);
    }
    return id;
  }

  Future<DateTime?> _getLastExportTime() async {
    final prefs = await SharedPreferences.getInstance();
    final str = prefs.getString(_lastExportKey);
    return str != null ? DateTime.parse(str) : null;
  }

  Future<void> _updateLastExportTime(DateTime time) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastExportKey, time.toIso8601String());
  }

  Future<Set<String>> getProcessedFiles() async {
    return _getProcessedFiles();
  }

  Future<Set<String>> _getProcessedFiles() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_processedFilesKey) ?? []).toSet();
  }

  Future<void> _markFileProcessed(String filename) async {
    final prefs = await SharedPreferences.getInstance();
    final list = (prefs.getStringList(_processedFilesKey) ?? []).toList();
    list.add(deltaStem(filename) ?? filename);
    await prefs.setStringList(_processedFilesKey, list);
  }

  /// Delta files left unprocessed for an encryption reason, by file name.
  Future<Map<String, SyncSkipReason>> getSkippedFiles() async => {
        for (final e in (await getSkippedFileRecords()).entries)
          e.key: e.value.reason,
      };

  /// Skipped delta files with the fingerprint each had when skipped.
  Future<Map<String, SyncSkippedFile>> getSkippedFileRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_skippedFilesKey);
    if (raw == null) return {};
    SyncSkipReason? reasonOf(Object? name) =>
        SyncSkipReason.values.where((r) => r.name == name).firstOrNull;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final result = <String, SyncSkippedFile>{};
      for (final entry in map.entries) {
        final value = entry.value;
        // Entries saved before fingerprints have none, so they're read again.
        final reason = value is Map ? reasonOf(value['r']) : reasonOf(value);
        if (reason == null) continue;
        result[entry.key] = SyncSkippedFile(
          reason,
          value is Map ? value['f'] as String? : null,
        );
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveSkippedFiles(Map<String, SyncSkippedFile> skipped) async {
    final prefs = await SharedPreferences.getInstance();
    if (skipped.isEmpty) {
      await prefs.remove(_skippedFilesKey);
      return;
    }
    await prefs.setString(
      _skippedFilesKey,
      jsonEncode({
        for (final e in skipped.entries)
          e.key: {'r': e.value.reason.name, 'f': e.value.fingerprint},
      }),
    );
  }

  /// Forgets skipped files so the next import retries them.
  Future<void> clearSkippedFiles() => _saveSkippedFiles({});

  /// Forgets the skipped files with [reason] only.
  Future<void> removeSkippedFiles(SyncSkipReason reason) async {
    final records = await getSkippedFileRecords();
    records.removeWhere((_, record) => record.reason == reason);
    await _saveSkippedFiles(records);
  }

  /// Forgets skipped files that are no longer in the sync folder. [present]
  /// must be the names from a complete listing.
  Future<void> pruneSkippedFiles(Set<String> present) async {
    final records = await getSkippedFileRecords();
    final before = records.length;
    records.removeWhere((name, _) => !present.contains(name));
    if (records.length != before) await _saveSkippedFiles(records);
  }

  Future<SyncResult> exportChanges(Directory syncDir) async {
    final prefs = await SharedPreferences.getInstance();
    final lastExport = prefs.getBool(_catchUpDoneKey) == true
        ? await _getLastExportTime()
        : null;
    final now = DateTime.now().toUtc();

    // Fetch changes
    final contacts = await _db.getContactsModifiedSince(lastExport);
    final interactions = await _db.getInteractionsModifiedSince(lastExport);
    final prayers = await _db.getPrayerRequestsModifiedSince(lastExport);
    final prayerLists = await _db.getPrayerListsModifiedSince(lastExport);
    final relationships = await _db.getRelationshipsModifiedSince(lastExport);
    final prayedLog = await _db.getPrayedLogModifiedSince(lastExport);
    final contactPrayedLog =
        await _db.getContactPrayedLogModifiedSince(lastExport);
    final timeTrackerCandidates =
        await _db.getTimeTrackerCandidatesModifiedSince(lastExport);

    if (contacts.isEmpty &&
        interactions.isEmpty &&
        prayers.isEmpty &&
        prayerLists.isEmpty &&
        relationships.isEmpty &&
        prayedLog.isEmpty &&
        contactPrayedLog.isEmpty &&
        timeTrackerCandidates.isEmpty) {
      return const SyncResult(exportedCount: 0, importedCount: 0);
    }

    // Enrich Prayer Requests with interactionSyncId for remote resolution
    final interactionIds = prayers
        .map((p) => p.interactionId)
        .where((id) => id != null)
        .cast<int>()
        .toSet()
        .toList();

    final interactionSyncIds = <int, String>{};
    if (interactionIds.isNotEmpty) {
      final db = await _db.database;
      final chunkSize = 900;
      for (var i = 0; i < interactionIds.length; i += chunkSize) {
        final end = (i + chunkSize < interactionIds.length)
            ? i + chunkSize
            : interactionIds.length;
        final chunk = interactionIds.sublist(i, end);
        final placeholders = List.filled(chunk.length, '?').join(',');

        final rows = await db.query(
          'interactions',
          columns: ['id', 'syncId'],
          where: 'id IN ($placeholders)',
          whereArgs: chunk,
        );

        for (final row in rows) {
          final id = row['id'] as int;
          final syncId = row['syncId'] as String?;
          if (syncId != null) {
            interactionSyncIds[id] = syncId;
          }
        }
      }
    }

    final enrichedPrayers = <Map<String, dynamic>>[];
    for (final p in prayers) {
      final map = p.toMap();
      if (p.interactionId != null) {
        final iSyncId = interactionSyncIds[p.interactionId!];
        if (iSyncId != null) {
          map['interactionSyncId'] = iSyncId;
        }
      }
      enrichedPrayers.add(map);
    }

    final data = {
      'version': 2,
      'deviceId': await getDeviceId(),
      'timestamp': now.toIso8601String(),
      'integrityCheck': 'valid',
      'contacts': contacts.map((c) => c.toMap()).toList(),
      'timeTrackerCandidates':
          timeTrackerCandidates.map((c) => c.toJson()).toList(),
      'interactions': interactions.map((i) => i.toMap()).toList(),
      'prayerRequests': enrichedPrayers,
      'prayedLog': prayedLog,
      'contactPrayedLog': contactPrayedLog,
      'relationships': relationships.map((r) => r.toMap()).toList(),
      'prayerLists': prayerLists.map((l) {
        final map = l.toMap();
        map['contactIds'] = l.contactIds;
        return map;
      }).toList(),
    };

    final jsonStr = jsonEncode(data);
    final deviceId = await getDeviceId();
    final successTimestamp = now.millisecondsSinceEpoch;
    final stem = '${deviceId}_$successTimestamp';
    final key = syncKey;
    final passphrase = syncPassphrase;
    final String filename;
    final List<int> content;
    if (key != null) {
      filename = '$stem$deltaEncSuffix';
      content = await _encryptV2(_runCrypto, jsonStr, key, stem);
    } else if (passphrase != null && passphrase.isNotEmpty) {
      filename = '$stem$deltaJsonSuffix';
      content = utf8.encode(await _encryptV1(_runCrypto, jsonStr, passphrase));
    } else {
      filename = '$stem$deltaJsonSuffix';
      content = utf8.encode(jsonStr);
    }

    final tempFile = File(p.join(syncDir.path, '$filename.tmp'));
    await tempFile.writeAsBytes(content, flush: true);
    final finalFile = File(p.join(syncDir.path, filename));
    await tempFile.rename(finalFile.path);

    await _updateLastExportTime(now);
    await prefs.setBool(_catchUpDoneKey, true);

    return SyncResult(
      exportedFileName: filename,
      exportedCount: contacts.length +
          interactions.length +
          prayers.length +
          prayerLists.length +
          relationships.length +
          prayedLog.length +
          contactPrayedLog.length +
          timeTrackerCandidates.length,
      importedCount: 0,
    );
  }

  /// Imports the delta files in [syncDir]. [fingerprints] gives the
  /// remote fingerprint of downloaded files (Drive); otherwise each file's
  /// size and modified time are used. When [syncDir] is the sync folder
  /// itself ([completeListing]), skip records for files no longer there are
  /// dropped.
  Future<SyncResult> importChanges(
    Directory syncDir, {
    Map<String, String>? fingerprints,
    bool completeListing = true,
  }) async {
    if (!await syncDir.exists()) {
      return const SyncResult(exportedCount: 0, importedCount: 0);
    }

    final deviceId = await getDeviceId();
    final processed = await _getProcessedFiles();
    final skipped = await getSkippedFileRecords();

    final listed =
        await syncDir.list().where((f) => f is File).cast<File>().toList();
    if (completeListing) {
      final present = listed.map((f) => p.basename(f.path)).toSet();
      skipped.removeWhere((name, _) => !present.contains(name));
    }
    final files = listed.where((f) {
      final name = p.basename(f.path);
      return isDeltaFile(name) &&
          !name.startsWith(deviceId) &&
          !isProcessed(processed, name);
    }).toList();

    files.sort((a, b) {
      final timeA = deltaTimestamp(p.basename(a.path));
      final timeB = deltaTimestamp(p.basename(b.path));
      return timeA.compareTo(timeB);
    });

    int importCount = 0;

    for (final file in files) {
      final name = p.basename(file.path);
      try {
        final String fingerprint;
        final remote = fingerprints?[name];
        if (remote != null) {
          fingerprint = remote;
        } else {
          final stat = await file.stat();
          fingerprint = SyncCoordinator.fingerprint(stat.size, stat.modified);
        }
        // Skipped before and unchanged since: nothing new to read.
        if (skipped[name]?.fingerprint == fingerprint) continue;
        skipped.remove(name);

        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;

        final decoded = await _decodeDelta(bytes, name);
        final reason = decoded.skip;
        if (reason != null) {
          debugPrint('Skipping sync file $name: ${reason.name}');
          skipped[name] = SyncSkippedFile(reason, fingerprint);
          continue;
        }

        await importSyncData(decoded.data!);
        await _markFileProcessed(name);
        processed.add(deltaStem(name)!);
        importCount++;
      } catch (e) {
        // Not marked processed or skipped: retried on the next sync.
        if (kDebugMode) {
          debugPrint('Error importing sync file (${e.runtimeType})');
        }
      }
    }

    // A held `.json` file whose `.enc` copy was imported is done.
    skipped.removeWhere((name, _) => isProcessed(processed, name));
    await _saveSkippedFiles(skipped);

    return SyncResult(exportedCount: 0, importedCount: importCount);
  }

  Future<({Map<String, dynamic>? data, SyncSkipReason? skip})> _decodeDelta(
    Uint8List bytes,
    String name,
  ) async {
    ({Map<String, dynamic>? data, SyncSkipReason? skip}) skip(
      SyncSkipReason reason,
    ) =>
        (data: null, skip: reason);

    final key = syncKey;
    if (SyncFileV2.hasMagic(bytes)) {
      try {
        final keyId = SyncFileV2.peekKeyId(bytes);
        final match = [if (key != null) key, ...retiredKeys]
            .where((k) => constantTimeEquals(keyId, k.keyId))
            .firstOrNull;
        if (match == null) {
          return skip(
            key == null ? SyncSkipReason.locked : SyncSkipReason.wrongKey,
          );
        }
        final data =
            await _decryptV2(_runCrypto, bytes, match, deltaStem(name)!);
        return (data: data, skip: null);
      } on SyncFileException catch (e) {
        return skip(switch (e.error) {
          SyncFileError.unsupportedVersion => SyncSkipReason.needsNewerApp,
          SyncFileError.wrongKey => SyncSkipReason.wrongKey,
          _ => SyncSkipReason.unreadable,
        });
      } on FormatException {
        return skip(SyncSkipReason.unreadable);
      }
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return skip(SyncSkipReason.unreadable);
    }
    if (SyncCipher.isEncryptedEnvelope(decoded)) {
      if (key != null) return skip(SyncSkipReason.heldForMigration);
      final passphrase = syncPassphrase;
      if (passphrase == null || passphrase.isEmpty) {
        return skip(SyncSkipReason.locked);
      }
      try {
        final data = await _decryptV1(
          _runCrypto,
          decoded as Map<String, dynamic>,
          passphrase,
        );
        return (data: data, skip: null);
      } on SyncCipherException {
        return skip(SyncSkipReason.unreadable);
      }
    }
    if (decoded is Map<String, dynamic> && decoded.containsKey('version')) {
      // Legacy plaintext delta: imported only while no sync key is set.
      if (key != null) return skip(SyncSkipReason.heldForMigration);
      return (data: decoded, skip: null);
    }
    return skip(SyncSkipReason.unreadable);
  }

  // Static so the closures sent to the crypto isolate capture only their
  // arguments, never the coordinator or its database.
  static Future<Uint8List> _encryptV2(
    SyncCryptoRunner run,
    String json,
    SyncKey key,
    String stem,
  ) =>
      run(() => SyncFileV2.encrypt(utf8.encode(json), key: key, stem: stem));

  static Future<Map<String, dynamic>> _decryptV2(
    SyncCryptoRunner run,
    Uint8List bytes,
    SyncKey key,
    String stem,
  ) =>
      run(() {
        final json = jsonDecode(
          utf8.decode(SyncFileV2.decrypt(bytes, key: key, stem: stem)),
        );
        if (json is! Map<String, dynamic> || !json.containsKey('version')) {
          throw const SyncFileException(SyncFileError.authFailed);
        }
        return json;
      });

  static Future<String> _encryptV1(
    SyncCryptoRunner run,
    String json,
    String passphrase,
  ) =>
      run(() => SyncCipher.encryptPayload(json, passphrase));

  static Future<Map<String, dynamic>> _decryptV1(
    SyncCryptoRunner run,
    Map<String, dynamic> envelope,
    String passphrase,
  ) =>
      run(() => SyncCipher.decryptPayload(envelope, passphrase));

  Future<void> importSyncData(Map<String, dynamic> data) async {
    // Merge Contacts
    if (data['contacts'] != null) {
      await _mergeContacts(data['contacts'] as List);
    }

    // Merge Interactions
    if (data['interactions'] != null) {
      await _mergeInteractions(data['interactions'] as List);
    }

    // Merge time tracking candidates (after contacts/interactions; their
    // matchedContactIds are not foreign keys so ordering does not matter)
    if (data['timeTrackerCandidates'] != null) {
      await _mergeTimeTrackerCandidates(data['timeTrackerCandidates'] as List);
    }

    // Merge Prayer Requests
    if (data['prayerRequests'] != null) {
      await _mergePrayerRequests(data['prayerRequests'] as List);
    }

    // Merge Prayed Log (after prayer requests, which it references)
    if (data['prayedLog'] != null) {
      await _mergePrayedLog(data['prayedLog'] as List);
    }

    // Merge per-person prayed log (after contacts, which it references)
    if (data['contactPrayedLog'] != null) {
      await _mergeContactPrayedLog(data['contactPrayedLog'] as List);
    }

    // Merge Prayer Lists
    if (data['prayerLists'] != null) {
      await _mergePrayerLists(data['prayerLists'] as List);
    }

    // Merge Relationships
    if (data['relationships'] != null) {
      await _mergeRelationships(data['relationships'] as List);
    }
  }

  Future<void> _mergeContacts(List<dynamic> remoteList) async {
    final remoteContacts = remoteList
        .map((item) => Contact.fromMap(Map<String, dynamic>.from(item)))
        .toList();

    final remoteIds = remoteContacts.map((c) => c.id).toList();

    // Batch fetch existing local contacts
    final existingRows = await _db.contactDao.chunkedQuery(
      table: 'contacts',
      inColumn: 'id',
      values: remoteIds,
    );

    final localContacts = <String, DateTime>{};
    for (final row in existingRows) {
      final id = row['id'] as String;
      final updatedAtStr = row['updatedAt'] as String;
      localContacts[id] = DateTime.parse(updatedAtStr);
    }

    final db = await _db.database;
    for (final remote in remoteContacts) {
      final localUpdatedAt = localContacts[remote.id];

      if (localUpdatedAt == null) {
        await _db.upsertContactFromSync(db, remote, isUpdate: false);
      } else if (remote.updatedAt.isAfter(localUpdatedAt)) {
        await _db.upsertContactFromSync(db, remote, isUpdate: true);
      }
    }
  }

  /// Returns the subset of [ids] that exist in the local `contacts` table.
  /// Used to defensively drop references to contacts that haven't been
  /// imported yet (e.g. because their creation file hasn't synced down),
  /// instead of letting a foreign-key violation abort an entire import.
  Future<Set<String>> _existingContactIds(Iterable<String> ids) async {
    final unique = ids.where((id) => id.isNotEmpty).toSet();
    if (unique.isEmpty) return {};

    final db = await _db.database;
    final existing = <String>{};
    const chunkSize = 900;
    final list = unique.toList();
    for (var i = 0; i < list.length; i += chunkSize) {
      final end = (i + chunkSize < list.length) ? i + chunkSize : list.length;
      final chunk = list.sublist(i, end);
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await db.query(
        'contacts',
        columns: ['id'],
        where: 'id IN ($placeholders)',
        whereArgs: chunk,
      );
      existing.addAll(rows.map((r) => r['id'] as String));
    }
    return existing;
  }

  Future<void> _mergeInteractions(List<dynamic> remoteList) async {
    if (remoteList.isEmpty) return;

    final db = await _db.database;
    final remoteInteractions = remoteList
        .map((item) => Interaction.fromMap(Map<String, dynamic>.from(item)))
        .toList();

    final syncIds = remoteInteractions.map((i) => i.syncId).toList();

    // Batch fetch existing local interactions by syncId
    final localInteractions = <String, Map<String, dynamic>>{};
    if (syncIds.isNotEmpty) {
      final rows = await _db.interactionDao.chunkedQuery(
        table: 'interactions',
        inColumn: 'syncId',
        values: syncIds,
      );
      for (final row in rows) {
        localInteractions[row['syncId'] as String] = row;
      }
    }

    // Batch fetch existing contact IDs for all participant IDs
    final allParticipantIds = {
      for (final i in remoteInteractions) ...i.participantIds,
    };
    final existingContactIds = await _existingContactIds(allParticipantIds);

    await db.transaction((txn) async {
      final batch = txn.batch();

      for (final remote in remoteInteractions) {
        final missingContactIds = remote.participantIds.toSet().difference(
              existingContactIds,
            );
        if (missingContactIds.isNotEmpty) {
          debugPrint(
            'Skipping unknown contact(s) $missingContactIds for interaction '
            '${remote.syncId}',
          );
        }

        final localRow = localInteractions[remote.syncId];

        if (localRow == null) {
          if (remote.deletedAt != null) continue;

          final map = remote.toMap(includeId: false, encodeAttachments: true);
          map.remove('participantIds');
          map['updatedAt'] = remote.updatedAt.toIso8601String();
          map['deletedAt'] = remote.deletedAt?.toIso8601String();
          map['syncId'] = remote.syncId;

          batch.insert('interactions', map);
        } else {
          final localUpdated = DateTime.parse(localRow['updatedAt'] as String);
          if (remote.updatedAt.isAfter(localUpdated)) {
            final localId = localRow['id'] as int;
            final map = remote.toMap(includeId: false, encodeAttachments: true);
            map.remove('participantIds');
            map['updatedAt'] = remote.updatedAt.toIso8601String();
            map['deletedAt'] = remote.deletedAt?.toIso8601String();

            batch.update(
              'interactions',
              map,
              where: 'id = ?',
              whereArgs: [localId],
            );
          }
        }
      }

      final results = await batch.commit();

      final participantBatch = txn.batch();
      int index = 0;

      for (final remote in remoteInteractions) {
        final validParticipantIds =
            remote.participantIds.where(existingContactIds.contains).toList();

        final localRow = localInteractions[remote.syncId];

        if (localRow == null) {
          if (remote.deletedAt != null) continue;

          final localId = results[index] as int;
          index++;

          participantBatch.delete(
            'interaction_participants',
            where: 'interactionId = ?',
            whereArgs: [localId],
          );

          for (final participantId in validParticipantIds) {
            participantBatch.insert('interaction_participants', {
              'interactionId': localId,
              'contactId': participantId,
            });
          }
        } else {
          final localUpdated = DateTime.parse(localRow['updatedAt'] as String);
          if (remote.updatedAt.isAfter(localUpdated)) {
            final localId = localRow['id'] as int;
            index++;

            participantBatch.delete(
              'interaction_participants',
              where: 'interactionId = ?',
              whereArgs: [localId],
            );

            for (final participantId in validParticipantIds) {
              participantBatch.insert('interaction_participants', {
                'interactionId': localId,
                'contactId': participantId,
              });
            }
          }
        }
      }

      await participantBatch.commit(noResult: true);
    });
  }

  /// Merges remote time tracking candidates last-write-wins by
  /// fingerprint/updatedAt (see [CandidateInteractionDao.mergeRemoteRows]).
  /// Decisions propagate in both directions so dismissing or importing a
  /// candidate on one device settles it on the other.
  Future<void> _mergeTimeTrackerCandidates(List<dynamic> remoteList) async {
    if (remoteList.isEmpty) return;
    final remoteCandidates = <CandidateInteraction>[];
    for (final item in remoteList) {
      try {
        remoteCandidates.add(
          CandidateInteraction.fromJson(Map<String, dynamic>.from(item)),
        );
      } catch (e) {
        debugPrint('Skipping malformed remote time tracking candidate: $e');
      }
    }
    if (remoteCandidates.isEmpty) return;
    await _db.candidateInteractionDao.mergeRemoteRows(remoteCandidates);
  }

  Future<void> _mergePrayerRequests(List<dynamic> remoteList) async {
    final db = await _db.database;

    final remotePrayers = <PrayerRequest>[];
    final remoteInteractionSyncIds =
        <String, String>{}; // prayerSyncId -> interactionSyncId
    final interactionSyncIds = <String>{};

    for (final item in remoteList) {
      final map = Map<String, dynamic>.from(item);
      final remotePrayer = PrayerRequest.fromMap(map);
      remotePrayers.add(remotePrayer);

      final interactionSyncId = map['interactionSyncId'] as String?;
      if (interactionSyncId != null) {
        remoteInteractionSyncIds[remotePrayer.syncId] = interactionSyncId;
        interactionSyncIds.add(interactionSyncId);
      }
    }

    // Fetch local interaction IDs by syncId
    final localInteractionIds = <String, int>{}; // syncId -> id
    if (interactionSyncIds.isNotEmpty) {
      final interactionRows = await _db.interactionDao.chunkedQuery(
        table: 'interactions',
        inColumn: 'syncId',
        values: interactionSyncIds.toList(),
      );
      for (final row in interactionRows) {
        localInteractionIds[row['syncId'] as String] = row['id'] as int;
      }
    }

    // Fetch local prayer requests by syncId
    final localPrayerRequests = <String, Map<String, dynamic>>{};
    final syncIds = remotePrayers.map((p) => p.syncId).toList();

    if (syncIds.isNotEmpty) {
      final prayerRows = await _db.prayerRequestDao.chunkedQuery(
        table: 'prayer_requests',
        inColumn: 'syncId',
        values: syncIds,
      );
      for (final row in prayerRows) {
        localPrayerRequests[row['syncId'] as String] = row;
      }
    }

    // A prayer request's contactId and its participants are foreign keys;
    // skip references to contacts that haven't been imported locally yet
    // instead of letting the whole batch (and every other prayer request in
    // this file) roll back. A zero-contact (general) request has no
    // contactId to check and imports like any other row.
    final existingContactIds = await _existingContactIds({
      for (final p in remotePrayers)
        if (p.contactId.isNotEmpty) p.contactId,
      for (final p in remotePrayers) ...p.participantIds,
    });

    await db.transaction((txn) async {
      final batch = txn.batch();

      for (final remote in remotePrayers) {
        final unknownContact = remote.contactId.isNotEmpty &&
            !existingContactIds.contains(remote.contactId);
        if (unknownContact) {
          debugPrint(
            'Skipping prayer request ${remote.syncId}: unknown contact '
            '${remote.contactId}',
          );
          continue;
        }
        final interactionSyncId = remoteInteractionSyncIds[remote.syncId];
        int? localInteractionId;
        if (interactionSyncId != null) {
          localInteractionId = localInteractionIds[interactionSyncId];
        }

        final localRow = localPrayerRequests[remote.syncId];

        if (localRow == null) {
          if (remote.deletedAt != null) continue;

          final map = remote.toMap(includeId: false);
          map.remove('participantIds');
          map['updatedAt'] = remote.updatedAt.toIso8601String();
          map['deletedAt'] = remote.deletedAt?.toIso8601String();
          map['syncId'] = remote.syncId;
          if (localInteractionId != null) {
            map['interactionId'] = localInteractionId;
          } else {
            map.remove('interactionId');
          }

          batch.insert('prayer_requests', map);
        } else {
          final localUpdated = DateTime.parse(localRow['updatedAt'] as String);
          if (remote.updatedAt.isAfter(localUpdated)) {
            final localId = localRow['id'] as int;
            final map = remote.toMap(includeId: false);
            map.remove('participantIds');
            map['updatedAt'] = remote.updatedAt.toIso8601String();
            map['deletedAt'] = remote.deletedAt?.toIso8601String();
            if (localInteractionId != null) {
              map['interactionId'] = localInteractionId;
            } else {
              map.remove('interactionId');
            }

            batch.update(
              'prayer_requests',
              map,
              where: 'id = ?',
              whereArgs: [localId],
            );
          }
        }
      }

      final results = await batch.commit();

      // Now handle participants - this needs to be done after the first batch
      // because we need the generated IDs for new prayer requests
      final participantBatch = txn.batch();

      int index = 0;
      for (final remote in remotePrayers) {
        final unknownContact = remote.contactId.isNotEmpty &&
            !existingContactIds.contains(remote.contactId);
        if (unknownContact) continue;

        final localRow = localPrayerRequests[remote.syncId];
        final validParticipantIds = remote.participantIds.where(
          existingContactIds.contains,
        );

        if (localRow == null) {
          if (remote.deletedAt != null) continue;

          final localId = results[index] as int;
          index++;

          participantBatch.delete(
            'prayer_request_participants',
            where: 'prayerRequestId = ?',
            whereArgs: [localId],
          );

          for (final participantId in validParticipantIds) {
            participantBatch.insert('prayer_request_participants', {
              'prayerRequestId': localId,
              'contactId': participantId,
            });
          }
        } else {
          final localUpdated = DateTime.parse(localRow['updatedAt'] as String);
          if (remote.updatedAt.isAfter(localUpdated)) {
            final localId = localRow['id'] as int;
            index++;

            participantBatch.delete(
              'prayer_request_participants',
              where: 'prayerRequestId = ?',
              whereArgs: [localId],
            );

            for (final participantId in validParticipantIds) {
              participantBatch.insert('prayer_request_participants', {
                'prayerRequestId': localId,
                'contactId': participantId,
              });
            }
          }
        }
      }

      await participantBatch.commit(noResult: true);
    });
  }

  Future<void> _mergePrayedLog(List<dynamic> remoteList) async {
    if (remoteList.isEmpty) return;

    final remoteEntries =
        remoteList.map((item) => Map<String, dynamic>.from(item)).toList();

    // Entries reference their request by syncId; resolve to local ids.
    final requestRows = await _db.prayerRequestDao.chunkedQuery(
      table: 'prayer_requests',
      inColumn: 'syncId',
      values: {
        for (final e in remoteEntries) e['prayerRequestSyncId'] as String,
      }.toList(),
    );
    final localRequestIds = {
      for (final row in requestRows) row['syncId'] as String: row['id'] as int,
    };

    final localRows = await _db.prayerRequestDao.chunkedQuery(
      table: 'prayer_request_prayed_log',
      inColumn: 'syncId',
      values: [for (final e in remoteEntries) e['syncId'] as String],
    );
    final localUpdatedAt = {
      for (final row in localRows)
        row['syncId'] as String: DateTime.parse(row['updatedAt'] as String),
    };

    final db = await _db.database;
    await db.transaction((txn) async {
      final batch = txn.batch();

      for (final remote in remoteEntries) {
        final syncId = remote['syncId'] as String;
        final requestId = localRequestIds[remote['prayerRequestSyncId']];
        if (requestId == null) {
          debugPrint(
            'Skipping prayed log $syncId: unknown prayer request '
            '${remote['prayerRequestSyncId']}',
          );
          continue;
        }

        final row = {
          'syncId': syncId,
          'prayerRequestId': requestId,
          'prayedAt': remote['prayedAt'],
          'updatedAt': remote['updatedAt'],
          'deletedAt': remote['deletedAt'],
        };

        final localUpdated = localUpdatedAt[syncId];
        if (localUpdated == null) {
          if (remote['deletedAt'] != null) continue;
          batch.insert('prayer_request_prayed_log', row);
        } else if (DateTime.parse(remote['updatedAt'] as String)
            .isAfter(localUpdated)) {
          batch.update(
            'prayer_request_prayed_log',
            row,
            where: 'syncId = ?',
            whereArgs: [syncId],
          );
        }
      }

      await batch.commit(noResult: true);
    });
  }

  Future<void> _mergeContactPrayedLog(List<dynamic> remoteList) async {
    if (remoteList.isEmpty) return;

    final remoteEntries =
        remoteList.map((item) => Map<String, dynamic>.from(item)).toList();
    final dao = _db.contactPrayedDao;

    final contactRows = await dao.chunkedQuery(
      table: 'contacts',
      inColumn: 'id',
      values: {for (final e in remoteEntries) e['contactId'] as String}
          .toList(),
    );
    final knownContacts = {for (final row in contactRows) row['id'] as String};

    final localRows = await dao.chunkedQuery(
      table: ContactPrayedDao.table,
      inColumn: 'syncId',
      values: [for (final e in remoteEntries) e['syncId'] as String],
    );
    final localUpdatedAt = {
      for (final row in localRows)
        row['syncId'] as String: DateTime.parse(row['updatedAt'] as String),
    };

    final db = await _db.database;
    await db.transaction((txn) async {
      final batch = txn.batch();

      for (final remote in remoteEntries) {
        final syncId = remote['syncId'] as String;
        final contactId = remote['contactId'] as String;
        if (!knownContacts.contains(contactId)) {
          debugPrint(
            'Skipping contact prayed log $syncId: unknown contact $contactId',
          );
          continue;
        }

        final row = {
          'syncId': syncId,
          'contactId': contactId,
          'prayedAt': remote['prayedAt'],
          'updatedAt': remote['updatedAt'],
          'deletedAt': remote['deletedAt'],
        };

        final localUpdated = localUpdatedAt[syncId];
        if (localUpdated == null) {
          if (remote['deletedAt'] != null) continue;
          batch.insert(ContactPrayedDao.table, row);
        } else if (DateTime.parse(remote['updatedAt'] as String)
            .isAfter(localUpdated)) {
          batch.update(
            ContactPrayedDao.table,
            row,
            where: 'syncId = ?',
            whereArgs: [syncId],
          );
        }
      }

      await batch.commit(noResult: true);
    });
  }

  Future<void> _mergePrayerLists(List<dynamic> remoteLists) async {
    if (remoteLists.isEmpty) return;

    final db = await _db.database;

    final remotePrayerLists = remoteLists
        .map((item) => PrayerList.fromMap(Map<String, dynamic>.from(item)))
        .toList();

    // Fetch existing local lists (this also deduplicates local lists)
    final localLists = (await _db.prayerListDao.getPrayerLists()).toList();

    for (var remoteList in remotePrayerLists) {
      final isDefault = remoteList.name.trim().toLowerCase() ==
          PrayerList.defaultListName.toLowerCase();

      // Look up local list by id first, then fallback to case-insensitive name
      PrayerList? localList =
          localLists.where((l) => l.id == remoteList.id).firstOrNull;
      localList ??= localLists
          .where(
            (l) =>
                l.name.trim().toLowerCase() ==
                remoteList.name.trim().toLowerCase(),
          )
          .firstOrNull;

      if (localList == null) {
        if (remoteList.deletedAt == null) {
          if (isDefault && remoteList.id != PrayerList.defaultListId) {
            remoteList = remoteList.copyWith(id: PrayerList.defaultListId);
          }
          await _db.upsertPrayerListFromSync(db, remoteList);
          localLists.add(remoteList);
        }
        continue;
      }

      final String canonicalId;
      if (isDefault ||
          localList.id == PrayerList.defaultListId ||
          remoteList.id == PrayerList.defaultListId) {
        canonicalId = PrayerList.defaultListId;
      } else {
        canonicalId = localList.id;
      }

      if (remoteList.deletedAt != null) {
        if (remoteList.updatedAt.isAfter(localList.updatedAt)) {
          final deletedList = remoteList.copyWith(id: canonicalId);
          await _db.upsertPrayerListFromSync(db, deletedList);
          if (localList.id != canonicalId) {
            await db.delete(
              'prayer_list_members',
              where: 'listId = ?',
              whereArgs: [localList.id],
            );
            await db.delete(
              'prayer_lists',
              where: 'id = ?',
              whereArgs: [localList.id],
            );
          }
          localLists.removeWhere(
            (l) =>
                l.id == canonicalId ||
                l.id == localList!.id ||
                l.id == remoteList.id,
          );
        }
        continue;
      }

      // Merge / union contact IDs so neither device loses contacts
      final mergedContactIds = {
        ...localList.contactIds,
        ...remoteList.contactIds,
      }.toList();

      final remoteIsNewer = remoteList.updatedAt.isAfter(localList.updatedAt);
      final metadataSource = remoteIsNewer ? remoteList : localList;

      final mergedList = metadataSource.copyWith(
        id: canonicalId,
        contactIds: mergedContactIds,
      );

      // Clean up old non-canonical IDs if they differed
      if (localList.id != canonicalId) {
        await db.delete(
          'prayer_list_members',
          where: 'listId = ?',
          whereArgs: [localList.id],
        );
        await db.delete(
          'prayer_lists',
          where: 'id = ?',
          whereArgs: [localList.id],
        );
      }
      if (remoteList.id != canonicalId) {
        await db.delete(
          'prayer_list_members',
          where: 'listId = ?',
          whereArgs: [remoteList.id],
        );
        await db.delete(
          'prayer_lists',
          where: 'id = ?',
          whereArgs: [remoteList.id],
        );
      }

      await _db.upsertPrayerListFromSync(db, mergedList);
      localLists.removeWhere(
        (l) =>
            l.id == canonicalId ||
            l.id == localList!.id ||
            l.id == remoteList.id,
      );
      localLists.add(mergedList);
    }
  }

  Future<void> _mergeRelationships(List<dynamic> remoteRels) async {
    for (final item in remoteRels) {
      final remote = Relationship.fromMap(Map<String, dynamic>.from(item));

      final existingContactIds = await _existingContactIds([
        remote.sourceContactId,
        remote.targetContactId,
      ]);
      if (!existingContactIds.contains(remote.sourceContactId) ||
          !existingContactIds.contains(remote.targetContactId)) {
        debugPrint(
          'Skipping relationship ${remote.sourceContactId} -> '
          '${remote.targetContactId}: unknown contact(s)',
        );
        continue;
      }

      final existing = await _db.relationshipDao.getRelationshipsForContact(
        remote.sourceContactId,
      );
      final match = existing.any(
        (r) =>
            r.targetContactId == remote.targetContactId &&
            r.type == remote.type,
      );

      if (!match) {
        await _db.relationshipDao.upsertRelationship(
          Relationship(
            sourceContactId: remote.sourceContactId,
            targetContactId: remote.targetContactId,
            type: remote.type,
            notes: remote.notes,
            updatedAt: remote.updatedAt,
          ),
        );
      }
    }
  }
}

class SyncResult {
  final int exportedCount;
  final int importedCount;

  /// The delta file this export wrote, if any.
  final String? exportedFileName;

  const SyncResult({
    required this.exportedCount,
    required this.importedCount,
    this.exportedFileName,
  });
}
