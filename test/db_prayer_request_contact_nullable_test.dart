import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:bnpb/db/db_helper.dart';

/// Migration 24 -> 25 makes `prayer_requests.contactId` nullable so a
/// request can be a general prayer with zero contacts. SQLite cannot drop
/// NOT NULL in place, so the migration rebuilds the table; this test proves
/// every request row, its participants and its prayed log survive.
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Database db;
  late DBHelper dbHelper;

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    dbHelper = DBHelper();
    DBHelper.setDatabaseForTest(db);
    await dbHelper.createSchemaForTest(db);
    await db.execute('PRAGMA foreign_keys = ON');
  });

  tearDown(() => db.close());

  /// Rebuilds the v24 shape of the prayer tables (contactId NOT NULL) on
  /// top of the fresh schema, and seeds data a real device would carry.
  Future<void> seedV24() async {
    await db.execute('DROP TABLE prayer_request_participants');
    await db.execute('DROP TABLE prayer_requests');
    await db.execute('DROP TABLE IF EXISTS prayer_request_prayed_log');
    await db.execute('''
      CREATE TABLE prayer_requests (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        syncId TEXT NOT NULL UNIQUE,
        contactId TEXT NOT NULL,
        interactionId INTEGER,
        description TEXT NOT NULL,
        status TEXT NOT NULL,
        requestedAt TEXT NOT NULL,
        answeredAt TEXT,
        category TEXT,
        reflectionNotes TEXT,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
        deletedAt TEXT,
        archivedAt TEXT,
        FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE,
        FOREIGN KEY(interactionId) REFERENCES interactions(id) ON DELETE SET NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE prayer_request_participants (
        prayerRequestId INTEGER NOT NULL,
        contactId TEXT NOT NULL,
        PRIMARY KEY(prayerRequestId, contactId),
        FOREIGN KEY(prayerRequestId) REFERENCES prayer_requests(id) ON DELETE CASCADE,
        FOREIGN KEY(contactId) REFERENCES contacts(id) ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE prayer_request_prayed_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        syncId TEXT NOT NULL UNIQUE,
        prayerRequestId INTEGER NOT NULL,
        prayedAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL DEFAULT (datetime('now')),
        deletedAt TEXT
      )
    ''');
    await db.execute(
      'CREATE UNIQUE INDEX idx_prayer_requests_syncId ON prayer_requests(syncId)',
    );

    await db.insert('contacts', {
      'id': 'c1',
      'firstName': 'Ann',
      'updatedAt': '2026-01-01T00:00:00.000Z',
    });
    await db.insert('prayer_requests', {
      'id': 1,
      'syncId': 'pr-sync-1',
      'contactId': 'c1',
      'description': 'Healing for Mum',
      'status': 'answered',
      'requestedAt': '2026-02-01T00:00:00.000Z',
      'answeredAt': '2026-02-10T00:00:00.000Z',
      'category': 'Health',
      'reflectionNotes': 'She recovered',
      'updatedAt': '2026-02-10T00:00:00.000Z',
      'archivedAt': null,
      'deletedAt': null,
    });
    await db.insert('prayer_requests', {
      'id': 2,
      'syncId': 'pr-sync-2',
      'contactId': 'c1',
      'description': 'Travel safety',
      'status': 'pending',
      'requestedAt': '2026-03-01T00:00:00.000Z',
      'updatedAt': '2026-03-01T00:00:00.000Z',
    });
    await db.insert('prayer_request_participants', {
      'prayerRequestId': 1,
      'contactId': 'c1',
    });
    await db.insert('prayer_request_participants', {
      'prayerRequestId': 2,
      'contactId': 'c1',
    });
    await db.insert('prayer_request_prayed_log', {
      'syncId': 'log-sync-1',
      'prayerRequestId': 1,
      'prayedAt': '2026-02-05T08:00:00.000Z',
      'updatedAt': '2026-02-05T08:00:00.000Z',
    });
  }

  test('migration 24 -> 25 keeps every row, participant and prayed log',
      () async {
    await seedV24();

    await dbHelper.migrateForTest(db, 24, 25);

    // contactId is now nullable.
    final columns = await db.rawQuery('PRAGMA table_info(prayer_requests)');
    final contactColumn = columns.singleWhere((c) => c['name'] == 'contactId');
    expect(contactColumn['notnull'], 0);

    // Rows preserved with their content.
    final requests = await db.query(
      'prayer_requests',
      orderBy: 'id',
    );
    expect(requests, hasLength(2));
    expect(requests[0]['syncId'], 'pr-sync-1');
    expect(requests[0]['description'], 'Healing for Mum');
    expect(requests[0]['contactId'], 'c1');
    expect(requests[0]['answeredAt'], '2026-02-10T00:00:00.000Z');
    expect(requests[0]['reflectionNotes'], 'She recovered');
    expect(requests[1]['syncId'], 'pr-sync-2');
    expect(requests[1]['status'], 'pending');

    // Participants preserved.
    final participants = await db.query(
      'prayer_request_participants',
      orderBy: 'prayerRequestId',
    );
    expect(participants, hasLength(2));
    expect(participants[0]['prayerRequestId'], 1);
    expect(participants[0]['contactId'], 'c1');
    expect(participants[1]['prayerRequestId'], 2);

    // Prayed log preserved.
    final prayedLog = await db.query('prayer_request_prayed_log');
    expect(prayedLog, hasLength(1));
    expect(prayedLog.single['syncId'], 'log-sync-1');
    expect(prayedLog.single['prayerRequestId'], 1);

    // The syncId uniqueness index still exists.
    final indexes = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'index' "
      "AND tbl_name = 'prayer_requests'",
    );
    expect(
        indexes.map((i) => i['name']), contains('idx_prayer_requests_syncId'));
  });

  test('migration 24 -> 25 cleans empty and dangling legacy references',
      () async {
    await seedV24();
    await db.execute('PRAGMA foreign_keys = OFF');
    await db.update(
      'prayer_requests',
      {'contactId': ''},
      where: 'id = ?',
      whereArgs: [2],
    );
    await db.insert('prayer_requests', {
      'id': 3,
      'syncId': 'pr-sync-3',
      'contactId': 'missing-contact',
      'interactionId': 4242,
      'description': 'Legacy broken link',
      'status': 'pending',
      'requestedAt': '2026-04-01T00:00:00.000Z',
      'updatedAt': '2026-04-01T00:00:00.000Z',
    });
    await db.insert('prayer_request_participants', {
      'prayerRequestId': 3,
      'contactId': 'missing-contact',
    });
    await db.insert('prayer_request_participants', {
      'prayerRequestId': 999,
      'contactId': 'c1',
    });
    await db.execute('PRAGMA foreign_keys = ON');

    await dbHelper.migrateForTest(db, 24, 25);

    final requests = await db.query('prayer_requests', orderBy: 'id');
    expect(requests[1]['contactId'], isNull);
    expect(requests[2]['contactId'], isNull);
    expect(requests[2]['interactionId'], isNull);

    final participants = await db.query('prayer_request_participants');
    expect(participants, hasLength(2));
    expect(
      participants.where((p) => p['contactId'] == 'missing-contact'),
      isEmpty,
    );
    expect(
      participants.where((p) => p['prayerRequestId'] == 999),
      isEmpty,
    );
    final violations = await db.rawQuery('PRAGMA foreign_key_check');
    expect(violations, isEmpty);

    // A NULL-contact request with a valid participant must still hydrate
    // under that contact. The old SELECT let pr.contactId (NULL) overwrite
    // the participant's contactId and crashed the cast.
    final hydrated = await dbHelper.getContacts();
    final owner = hydrated.singleWhere((c) => c.id == 'c1');
    expect(
      owner.prayerRequests.any((r) => r.syncId == 'pr-sync-2'),
      isTrue,
    );
    final byContact =
        await dbHelper.prayerRequestDao.getPrayerRequestsForContacts(['c1']);
    expect(byContact['c1'], hasLength(2));
  });

  test('after migration a request may have a null contactId', () async {
    await seedV24();
    await dbHelper.migrateForTest(db, 24, 25);

    final id = await db.insert('prayer_requests', {
      'syncId': 'pr-sync-3',
      'contactId': null,
      'description': 'General prayer',
      'status': 'pending',
      'requestedAt': '2026-04-01T00:00:00.000Z',
      'updatedAt': '2026-04-01T00:00:00.000Z',
    });
    expect(id, greaterThan(0));

    final rows = await db.query(
      'prayer_requests',
      where: 'syncId = ?',
      whereArgs: ['pr-sync-3'],
    );
    expect(rows.single['contactId'], isNull);
  });

  test('after migration the contact foreign key is still enforced', () async {
    await seedV24();
    await dbHelper.migrateForTest(db, 24, 25);

    await expectLater(
      db.insert('prayer_requests', {
        'syncId': 'pr-sync-bad',
        'contactId': 'missing-contact',
        'description': 'Bad reference',
        'status': 'pending',
        'requestedAt': '2026-04-01T00:00:00.000Z',
        'updatedAt': '2026-04-01T00:00:00.000Z',
      }),
      throwsA(anything),
    );
  });
}
