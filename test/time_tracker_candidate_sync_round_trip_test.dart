import 'dart:convert';
import 'dart:io';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/services/sync_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tempDir;
  late Directory syncDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('candidate_sync');
    syncDir = Directory(p.join(tempDir.path, 'shared'));
    await syncDir.create();
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// A phone/mac pair sharing a sync folder. Each device has its own
  /// database and preference store; only one is active at a time because
  /// [DBHelper] resolves the database through a static test override
  /// (same topology as the mobile/macOS integration test).
  Future<_Device> createDevice(String deviceId) async {
    final db = await databaseFactory.openDatabase(
      p.join(tempDir.path, '$deviceId.db'),
    );
    await DBHelper().createSchemaForTest(db);
    return _Device(deviceId, db);
  }

  Map<String, Object?> rowFor(
    String fingerprint, {
    required String occurredAt,
    required String updatedAt,
    String status = 'pending',
    String summary = 'Lunch w/ Abel',
    String matchedContactIds = '["c1"]',
  }) =>
      {
        'syncId': 'sync-$fingerprint',
        'fingerprint': fingerprint,
        'occurredAt': occurredAt,
        'durationMinutes': 60,
        'activityName': 'Lunch',
        'summary': summary,
        'medium': 'In Person',
        'rawComment': 'w/ Abel',
        'matchedContactIds': matchedContactIds,
        'selected': 1,
        'status': status,
        'updatedAt': updatedAt,
      };

  test('phone candidates export, mac imports, and a mac decision wins back',
      () async {
    final mobile = await createDevice('mobile-client');
    final mac = await createDevice('mac-client');

    // A staged candidate on the phone, referencing a contact the mac does
    // not have locally yet.
    await mobile.activate();
    await mobile.db.insert(
      'candidate_interactions',
      rowFor(
        'fp-1',
        occurredAt: '2026-01-02T10:00:00Z',
        updatedAt: '2026-01-01T00:00:00.000Z',
      ),
    );

    final export = await mobile.coordinator.exportChanges(syncDir);
    expect(export.exportedCount, 1);
    await mobile.savePreferences();

    final exported = jsonDecode(
      await File(syncDir.listSync().single.path).readAsString(),
    ) as Map<String, dynamic>;
    expect(exported['timeTrackerCandidates'], hasLength(1));

    await mac.activate();
    final macImport = await mac.coordinator.importChanges(syncDir);
    expect(macImport.importedCount, 1);

    final macRows = await mac.db.query(
      'candidate_interactions',
      where: 'fingerprint = ?',
      whereArgs: ['fp-1'],
    );
    expect(macRows, hasLength(1));
    // The matched contact is kept even though it is unknown locally.
    expect(macRows.single['matchedContactIds'], '["c1"]');
    // The sender's timestamp is preserved, not replaced with the receiver's
    // import time, so later edits still resolve correctly.
    expect(
      macRows.single['updatedAt'],
      '2026-01-01T00:00:00.000Z',
    );

    final macQueue = await DBHelper().candidateInteractionDao.loadQueue();
    expect(macQueue.single.fingerprint, 'fp-1');

    // The mac dismisses the candidate; the decision is strictly newer.
    await DBHelper().candidateInteractionDao.setStatusByFingerprints(
      ['fp-1'],
      CandidateStatus.dismissed,
    );
    final macExport = await mac.coordinator.exportChanges(syncDir);
    expect(macExport.exportedCount, 1);
    await mac.savePreferences();

    await mobile.activate();
    await mobile.coordinator.importChanges(syncDir);
    final phoneRow = await mobile.db.query(
      'candidate_interactions',
      where: 'fingerprint = ?',
      whereArgs: ['fp-1'],
    );
    expect(phoneRow.single['status'], 'dismissed');
    expect(await DBHelper().candidateInteractionDao.loadQueue(), isEmpty);
  });

  test('a 1200-row backlog exports, imports and re-serializes intact',
      () async {
    final mobile = await createDevice('mobile-client');
    final mac = await createDevice('mac-client');

    await mobile.activate();
    final dao = DBHelper().candidateInteractionDao;
    final candidates = List.generate(
      1200,
      (i) => CandidateInteraction(
        fingerprint: 'fp-$i',
        occurredAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
        durationMinutes: 30,
        activityName: 'Activity $i',
        summary: 'Summary $i',
        matchedContactIds: ['c${i % 7}'],
        rawComment: 'w/ c${i % 7}',
      ),
    );
    expect(await dao.insertParsedCandidates(candidates), 1200);

    final export = await mobile.coordinator.exportChanges(syncDir);
    expect(export.exportedCount, greaterThanOrEqualTo(1200));
    await mobile.savePreferences();

    await mac.activate();
    final macImport = await mac.coordinator.importChanges(syncDir);
    expect(macImport.importedCount, 1);

    final macQueue = await DBHelper().candidateInteractionDao.loadQueue();
    expect(macQueue, hasLength(1200));
    // Newest first across the whole imported backlog.
    expect(
      macQueue.first.occurredAt,
      DateTime.utc(2026, 1, 1).add(const Duration(minutes: 1199)),
    );

    // The serialized export survives a JSON round trip with all fields.
    final exported = jsonDecode(
      await File(syncDir.listSync().single.path).readAsString(),
    ) as Map<String, dynamic>;
    final wireRows = exported['timeTrackerCandidates'] as List<dynamic>;
    expect(wireRows, hasLength(1200));
    final parsed = wireRows
        .map((e) => CandidateInteraction.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    expect(parsed.map((c) => c.fingerprint), contains('fp-1199'));
    expect(parsed.first.status, CandidateStatus.pending);
  });
}

class _Device {
  static const _lastExportKey = 'sync_last_export_time';
  static const _processedFilesKey = 'sync_processed_files';
  static const _catchUpKey = 'sync_export_catch_up_v1';

  final String deviceId;
  final Database db;
  final Map<String, Object> _preferences;
  late final SyncCoordinator coordinator;

  _Device(this.deviceId, this.db)
      : _preferences = <String, Object>{'sync_device_id': deviceId} {
    coordinator = SyncCoordinator(DBHelper());
  }

  Future<void> activate() async {
    DBHelper.setDatabaseForTest(db);
    SharedPreferences.setMockInitialValues(_preferences);
  }

  Future<void> savePreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final lastExport = prefs.getString(_lastExportKey);
    final processed = prefs.getStringList(_processedFilesKey);
    final catchUp = prefs.getBool(_catchUpKey);
    if (lastExport != null) _preferences[_lastExportKey] = lastExport;
    if (processed != null) _preferences[_processedFilesKey] = processed;
    if (catchUp != null) _preferences[_catchUpKey] = catchUp;
  }
}
