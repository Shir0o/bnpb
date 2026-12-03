import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/db/daos/candidate_interaction_dao.dart';
import 'package:bnpb/models/candidate_interaction.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late DBHelper dbHelper;
  late Database db;

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    dbHelper = DBHelper();
    DBHelper.setDatabaseForTest(db);
    await dbHelper.createSchemaForTest(db);
  });

  tearDown(() => db.close());

  group('candidate_interactions schema', () {
    test('fresh schema creates the table with expected columns', () async {
      final columns = await db.rawQuery(
        'PRAGMA table_info(candidate_interactions)',
      );
      final names = columns.map((c) => c['name'] as String).toSet();
      expect(
        names,
        containsAll([
          'id',
          'syncId',
          'fingerprint',
          'occurredAt',
          'durationMinutes',
          'activityName',
          'summary',
          'medium',
          'rawComment',
          'matchedContactIds',
          'selected',
          'status',
          'possibleDuplicateOf',
          'duplicateReason',
          'createdInteractionSyncId',
          'statusChangedAt',
          'updatedAt',
          'deletedAt',
        ]),
      );
    });

    test('fresh schema creates status+occurredAt and updatedAt indexes',
        () async {
      final indexes = await db.rawQuery(
        "SELECT name, sql FROM sqlite_master WHERE type = 'index' AND tbl_name = 'candidate_interactions'",
      );
      final sqls = indexes.map((i) => i['sql'].toString()).join('\n');
      expect(sqls, contains('status'));
      expect(sqls, contains('occurredAt'));
      expect(sqls, contains('updatedAt'));
    });

    test('fingerprint is unique (insert-or-ignore, original row kept)',
        () async {
      final dao = dbHelper.candidateInteractionDao;
      await dao.insertParsedCandidates([
        CandidateInteraction(
          fingerprint: 'fp-dup',
          occurredAt: DateTime.parse('2026-01-02T10:00:00Z'),
          durationMinutes: 60,
          activityName: 'Lunch',
          summary: 'Lunch w/ Abel',
          matchedContactIds: const [],
          rawComment: 'w/ Abel',
        ),
      ]);
      // A second parse of the same record is ignored, not overwritten.
      final inserted = await dao.insertParsedCandidates([
        CandidateInteraction(
          fingerprint: 'fp-dup',
          occurredAt: DateTime.parse('2026-01-03T10:00:00Z'),
          durationMinutes: 60,
          activityName: 'Dinner',
          summary: 'Dinner',
          matchedContactIds: const [],
          rawComment: '',
        ),
      ]);
      expect(inserted, 0);
      final rows = await db.query(
        'candidate_interactions',
        where: 'fingerprint = ?',
        whereArgs: ['fp-dup'],
      );
      expect(rows.single['activityName'], 'Lunch');
    });

    test('syncId is unique', () async {
      Map<String, Object?> row(String fingerprint) => {
            'syncId': 'same-sync-id',
            'fingerprint': fingerprint,
            'occurredAt': '2026-01-02T10:00:00Z',
            'activityName': 'X',
            'summary': 'X',
            'medium': 'In Person',
            'rawComment': '',
            'matchedContactIds': '[]',
            'selected': 0,
            'status': 'pending',
            'updatedAt': '2026-01-02T10:00:00Z',
          };
      await db.insert('candidate_interactions', row('fp-b'));
      await expectLater(
        db.insert('candidate_interactions', row('fp-c')),
        throwsA(anything),
      );
    });

    test('migration 22 -> 23 creates the table and preserves existing data',
        () async {
      await db.insert('contacts', {
        'id': 'c1',
        'firstName': 'Ada',
        'updatedAt': '2026-01-01T00:00:00.000Z',
      });
      // Simulate the v22 state by dropping the v23 table and its indexes.
      await db.execute(
        'DROP INDEX IF EXISTS idx_candidate_interactions_status_time',
      );
      await db.execute('DROP INDEX IF EXISTS idx_candidate_interactions_upd');
      await db.execute('DROP TABLE candidate_interactions');

      await dbHelper.migrateForTest(db, 22, 23);

      final columns = await db.rawQuery(
        'PRAGMA table_info(candidate_interactions)',
      );
      expect(columns, isNotEmpty);
      final contacts = await dbHelper.getContacts();
      expect(contacts.single.id, 'c1');
    });

    test('migration 23 -> 24 adds statusChangedAt', () async {
      await db.execute('DROP TABLE candidate_interactions');
      await db.execute('''
        CREATE TABLE candidate_interactions (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          syncId TEXT UNIQUE,
          fingerprint TEXT NOT NULL UNIQUE,
          occurredAt TEXT,
          durationMinutes INTEGER,
          activityName TEXT NOT NULL DEFAULT '',
          summary TEXT NOT NULL DEFAULT '',
          medium TEXT NOT NULL DEFAULT 'In Person',
          rawComment TEXT NOT NULL DEFAULT '',
          matchedContactIds TEXT NOT NULL DEFAULT '[]',
          selected INTEGER NOT NULL DEFAULT 0,
          status TEXT NOT NULL DEFAULT 'pending',
          possibleDuplicateOf TEXT,
          duplicateReason TEXT,
          createdInteractionSyncId TEXT,
          updatedAt TEXT NOT NULL DEFAULT '1970-01-01T00:00:00.000Z',
          deletedAt TEXT
        )
      ''');

      await dbHelper.migrateForTest(db, 23, 24);

      final columns = await db.rawQuery(
        'PRAGMA table_info(candidate_interactions)',
      );
      final names = columns.map((c) => c['name'] as String).toSet();
      expect(names, contains('statusChangedAt'));
    });
  });

  group('CandidateInteractionDao', () {
    late CandidateInteractionDao dao;

    setUp(() => dao = dbHelper.candidateInteractionDao);

    CandidateInteraction candidate(
      String fingerprint, {
      DateTime? occurredAt,
      String summary = 'Lunch w/ Abel',
      bool? selected,
      String? syncId,
      CandidateStatus status = CandidateStatus.pending,
    }) =>
        CandidateInteraction(
          fingerprint: fingerprint,
          occurredAt: occurredAt ?? DateTime.parse('2026-01-02T10:00:00Z'),
          durationMinutes: 60,
          activityName: 'Lunch',
          summary: summary,
          matchedContactIds: ['c1'],
          rawComment: 'w/ Abel',
          selected: selected,
          syncId: syncId,
          status: status,
        );

    test('insertParsedCandidates inserts unseen candidates as pending',
        () async {
      final inserted = await dao.insertParsedCandidates([
        candidate('fp-1'),
        candidate('fp-2'),
      ]);

      expect(inserted, 2);
      final queue = await dao.loadQueue();
      expect(queue, hasLength(2));
      expect(queue.first.status, CandidateStatus.pending);
      expect(queue.first.syncId, isNotNull);
      expect(queue.first.updatedAt, isNotNull);
    });

    test('insertParsedCandidates ignores known fingerprints, keeping edits',
        () async {
      await dao.insertParsedCandidates([candidate('fp-1')]);

      final before = (await dao.loadQueue()).single;
      final edited = CandidateInteraction(
        fingerprint: before.fingerprint,
        occurredAt: before.occurredAt,
        durationMinutes: before.durationMinutes,
        activityName: before.activityName,
        summary: 'User edited summary',
        medium: 'Phone',
        matchedContactIds: ['c2'],
        rawComment: before.rawComment,
        selected: false,
        syncId: before.syncId,
        updatedAt: before.updatedAt,
      );
      await dao.updateCandidate(edited);

      final inserted = await dao
          .insertParsedCandidates([candidate('fp-1'), candidate('fp-2')]);
      expect(inserted, 1);

      final queue = await dao.loadQueue();
      expect(queue, hasLength(2));
      final kept = queue.singleWhere((c) => c.fingerprint == 'fp-1');
      expect(kept.summary, 'User edited summary');
      expect(kept.medium, 'Phone');
      expect(kept.matchedContactIds, ['c2']);
      expect(kept.selected, isFalse);
    });

    test('loadQueue orders newest first and excludes imported/dismissed',
        () async {
      await dao.insertParsedCandidates([
        candidate('fp-old', occurredAt: DateTime.parse('2026-01-01T10:00:00Z')),
        candidate('fp-new', occurredAt: DateTime.parse('2026-01-05T10:00:00Z')),
        candidate('fp-mid', occurredAt: DateTime.parse('2026-01-03T10:00:00Z')),
      ]);

      await dao.setStatusByFingerprints(
        ['fp-old'],
        CandidateStatus.dismissed,
      );
      await dao.setStatusByFingerprints(['fp-new'], CandidateStatus.imported);

      final queue = await dao.loadQueue();
      expect(queue.map((c) => c.fingerprint), ['fp-mid']);
    });

    test('setStatusByFingerprints records imported and dismissed decisions',
        () async {
      await dao.insertParsedCandidates([candidate('fp-1'), candidate('fp-2')]);

      await dao.setStatusByFingerprints(
        ['fp-1'],
        CandidateStatus.imported,
        createdInteractionSyncIdByFingerprint: {'fp-1': 'interaction-sync-1'},
      );
      await dao.setStatusByFingerprints(['fp-2'], CandidateStatus.dismissed);

      expect(await dao.getFingerprintsByStatus(CandidateStatus.imported),
          {'fp-1'});
      expect(await dao.getFingerprintsByStatus(CandidateStatus.dismissed),
          {'fp-2'});
      expect(
          await dao.getFingerprintsByStatus(CandidateStatus.pending), isEmpty);

      final known = await dao.getKnownFingerprintStatuses();
      expect(known['fp-1'], CandidateStatus.imported);
      expect(known['fp-2'], CandidateStatus.dismissed);
    });

    test(
        'setStatusByFingerprints creates tombstones for fingerprints with no row',
        () async {
      await dao.setStatusByFingerprints(['fp-ghost'], CandidateStatus.imported);

      final known = await dao.getKnownFingerprintStatuses();
      expect(known['fp-ghost'], CandidateStatus.imported);
      expect(await dao.loadQueue(), isEmpty);
    });

    test('clearDismissed restores dismissed rows with content to pending',
        () async {
      await dao.insertParsedCandidates([candidate('fp-content')]);
      await dao.setStatusByFingerprints(
        ['fp-content', 'fp-tombstone'],
        CandidateStatus.dismissed,
      );

      await dao.clearDismissed();

      expect(
        await dao.getFingerprintsByStatus(CandidateStatus.dismissed),
        isEmpty,
      );
      final queue = await dao.loadQueue();
      expect(queue.single.fingerprint, 'fp-content');
      // Tombstones must not linger as content-less pending rows.
      expect(await dao.getKnownFingerprintStatuses(),
          {'fp-content': CandidateStatus.pending});
    });

    test('getModifiedSince returns rows including tombstones', () async {
      final start = DateTime.now().toUtc().subtract(
            const Duration(days: 1),
          );
      await dao.insertParsedCandidates([candidate('fp-1')]);
      await dao.setStatusByFingerprints(['fp-2'], CandidateStatus.dismissed);

      final modified = await dao.getModifiedSince(start);
      expect(modified.map((c) => c.fingerprint), containsAll(['fp-1', 'fp-2']));
      expect(modified, hasLength(2));
    });

    test('mergeRemoteRows inserts unknown remote rows', () async {
      final remote = candidate('fp-remote', syncId: 'remote-sync-1');
      await dao.mergeRemoteRows([remote]);

      final queue = await dao.loadQueue();
      expect(queue, hasLength(1));
      expect(queue.single.fingerprint, 'fp-remote');
      expect(queue.single.syncId, 'remote-sync-1');
    });

    test('mergeRemoteRows keeps local row when remote is older', () async {
      await dao.insertParsedCandidates([
        candidate('fp-1', summary: 'Local edit'),
      ]);
      final local = (await dao.loadQueue()).single;

      final older = candidate(
        'fp-1',
        summary: 'Remote original',
        syncId: 'remote-sync-1',
      );
      await dao.mergeRemoteRows([
        CandidateInteraction(
          fingerprint: older.fingerprint,
          occurredAt: older.occurredAt,
          durationMinutes: older.durationMinutes,
          activityName: older.activityName,
          summary: older.summary,
          matchedContactIds: older.matchedContactIds,
          rawComment: older.rawComment,
          syncId: older.syncId,
          status: CandidateStatus.pending,
          updatedAt: local.updatedAt!.subtract(const Duration(hours: 1)),
        ),
      ]);

      expect((await dao.loadQueue()).single.summary, 'Local edit');
    });

    test(
        'mergeRemoteRows lets newer remote win and adopts its syncId on mismatch',
        () async {
      await dao.insertParsedCandidates([
        candidate('fp-1', summary: 'Older', syncId: 'phone-sync-1'),
      ]);

      final newer = CandidateInteraction(
        fingerprint: 'fp-1',
        occurredAt: DateTime.parse('2026-01-02T10:00:00Z'),
        durationMinutes: 60,
        activityName: 'Lunch',
        summary: 'Newer remote edit',
        medium: 'Phone',
        matchedContactIds: ['c9'],
        rawComment: 'w/ Abel',
        syncId: 'mac-sync-1',
        status: CandidateStatus.dismissed,
        updatedAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      );
      await dao.mergeRemoteRows([newer]);

      final known = await dao.getKnownFingerprintStatuses();
      expect(known['fp-1'], CandidateStatus.dismissed);
      final row = await db.query(
        'candidate_interactions',
        where: 'fingerprint = ?',
        whereArgs: ['fp-1'],
      );
      expect(row.single['syncId'], 'mac-sync-1');
      expect(row.single['summary'], 'Newer remote edit');
      expect(row.single['matchedContactIds'], '["c9"]');
    });

    test('retainQueueRows preserves a backlog larger than 900 rows', () async {
      final candidates = List.generate(
        1200,
        (i) => candidate('fp-$i',
            occurredAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i))),
      );
      await dao.insertParsedCandidates(candidates);

      await dao.retainQueueRows(
        candidates.map((c) => c.fingerprint).toSet(),
      );
      expect(await dao.loadQueue(), hasLength(1200));

      final keep = candidates.take(1100).map((c) => c.fingerprint).toSet();
      await dao.retainQueueRows(keep);
      final queue = await dao.loadQueue();
      expect(queue, hasLength(1100));
      expect(queue.map((c) => c.fingerprint), isNot(contains('fp-1100')));
    });

    test('a content edit cannot resurrect an imported decision', () async {
      await dao.insertParsedCandidates([candidate('fp-1')]);
      final local = (await dao.loadQueue()).single;
      await dao.setStatusByFingerprints(
        ['fp-1'],
        CandidateStatus.imported,
        createdInteractionSyncIdByFingerprint: {'fp-1': 'interaction-1'},
      );
      final decided = (await dao.getModifiedSince(null)).single;

      await dao.mergeRemoteRows([
        CandidateInteraction(
          fingerprint: 'fp-1',
          occurredAt: local.occurredAt,
          durationMinutes: local.durationMinutes,
          activityName: local.activityName,
          summary: 'Edited on the other device',
          matchedContactIds: local.matchedContactIds,
          rawComment: local.rawComment,
          syncId: local.syncId,
          status: CandidateStatus.pending,
          updatedAt: decided.updatedAt!.add(const Duration(hours: 1)),
        ),
      ]);

      expect(
        await dao.getFingerprintsByStatus(CandidateStatus.imported),
        {'fp-1'},
      );
      expect(await dao.loadQueue(), isEmpty);
      final rows = await db.query(
        'candidate_interactions',
        where: 'fingerprint = ?',
        whereArgs: ['fp-1'],
      );
      expect(rows.single['createdInteractionSyncId'], 'interaction-1');
      expect(rows.single['summary'], 'Edited on the other device');
    });

    test('a newer explicit reopen can return a dismissed candidate', () async {
      await dao.insertParsedCandidates([candidate('fp-1')]);
      await dao.setStatusByFingerprints(
        ['fp-1'],
        CandidateStatus.dismissed,
      );
      final decided = (await dao.getModifiedSince(null)).single;
      final reopenedAt = decided.statusChangedAt!.add(const Duration(hours: 1));

      await dao.mergeRemoteRows([
        CandidateInteraction(
          fingerprint: 'fp-1',
          occurredAt: decided.occurredAt,
          durationMinutes: decided.durationMinutes,
          activityName: decided.activityName,
          summary: decided.summary,
          matchedContactIds: decided.matchedContactIds,
          rawComment: decided.rawComment,
          syncId: decided.syncId,
          status: CandidateStatus.pending,
          updatedAt: reopenedAt,
          statusChangedAt: reopenedAt,
        ),
      ]);

      final queue = await dao.loadQueue();
      expect(queue.single.fingerprint, 'fp-1');
      expect(queue.single.status, CandidateStatus.pending);
      expect(queue.single.statusChangedAt, reopenedAt);
    });

    test('a pre-fix decision without statusChangedAt stays decided', () async {
      await dao.insertParsedCandidates([candidate('fp-1')]);
      await dao.setStatusByFingerprints(
        ['fp-1'],
        CandidateStatus.imported,
        createdInteractionSyncIdByFingerprint: {'fp-1': 'interaction-1'},
      );
      final decided = (await dao.getModifiedSince(null)).single;
      // Simulate a row imported before statusChangedAt existed.
      await db.update(
        'candidate_interactions',
        {'statusChangedAt': null},
        where: 'fingerprint = ?',
        whereArgs: ['fp-1'],
      );

      await dao.mergeRemoteRows([
        CandidateInteraction(
          fingerprint: 'fp-1',
          occurredAt: decided.occurredAt,
          durationMinutes: decided.durationMinutes,
          activityName: decided.activityName,
          summary: 'Edited pending row',
          matchedContactIds: decided.matchedContactIds,
          rawComment: decided.rawComment,
          syncId: decided.syncId,
          status: CandidateStatus.pending,
          updatedAt: decided.updatedAt!.add(const Duration(hours: 1)),
          statusChangedAt: decided.updatedAt!.add(const Duration(hours: 1)),
        ),
      ]);

      expect(
        await dao.getFingerprintsByStatus(CandidateStatus.imported),
        {'fp-1'},
      );
      expect(await dao.loadQueue(), isEmpty);
    });
  });
}
