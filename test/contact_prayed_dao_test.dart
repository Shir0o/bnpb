import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/services/sync_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;
  late DBHelper dbHelper;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await db.execute('PRAGMA foreign_keys = ON');
    dbHelper = DBHelper();
    DBHelper.setDatabaseForTest(db);
    await dbHelper.createSchemaForTest(db);
    for (final id in ['c1', 'c2']) {
      await db.insert('contacts', {
        'id': id,
        'firstName': id,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
    }
  });

  tearDown(() async {
    await db.close();
  });

  test('v27 migration adds the contact prayed log table', () async {
    final fresh = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 27),
    );
    addTearDown(fresh.close);

    await DBHelper().migrateForTest(fresh, 26, 27);

    final tables = await fresh.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name = 'contact_prayed_log'",
    );
    expect(tables, hasLength(1));
  });

  test('togglePrayedToday adds, then tombstones the same day', () async {
    final dao = dbHelper.contactPrayedDao;
    final morning = DateTime(2026, 12, 19, 8);

    expect(await dao.togglePrayedToday('c1', now: morning), isTrue);
    expect((await dao.getPrayedDates(['c1']))['c1'], [morning]);

    expect(
      await dao.togglePrayedToday('c1', now: DateTime(2026, 12, 19, 21)),
      isFalse,
    );
    expect(await dao.getPrayedDates(['c1']), isEmpty);

    final rows = await db.query('contact_prayed_log');
    expect(rows, hasLength(1));
    expect(rows.single['deletedAt'], isNotNull);
  });

  test('getPrayedDates is ascending, per contact, and counts a day once',
      () async {
    final dao = dbHelper.contactPrayedDao;
    await dao.togglePrayedToday('c1', now: DateTime(2026, 12, 17, 9));
    await dao.togglePrayedToday('c1', now: DateTime(2026, 12, 12, 9));
    await dao.togglePrayedToday('c2', now: DateTime(2026, 12, 14, 9));
    // A second device logged Dec 12 too; it arrives through sync.
    await db.insert('contact_prayed_log', {
      'syncId': 'other-device',
      'contactId': 'c1',
      'prayedAt': DateTime(2026, 12, 12, 18).toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    });

    final dates = await dao.getPrayedDates(['c1', 'c2']);
    expect(dates['c1'], [DateTime(2026, 12, 12, 9), DateTime(2026, 12, 17, 9)]);
    expect(dates['c2'], [DateTime(2026, 12, 14, 9)]);
  });

  test('sync rows round-trip through importSyncData', () async {
    final dao = dbHelper.contactPrayedDao;
    final remoteTime = DateTime.utc(2026, 12, 18, 7);
    final entry = {
      'syncId': 'remote-1',
      'contactId': 'c1',
      'prayedAt': remoteTime.toIso8601String(),
      'updatedAt': remoteTime.toIso8601String(),
      'deletedAt': null,
    };
    final coordinator = SyncCoordinator(dbHelper);

    await coordinator.importSyncData({
      'contactPrayedLog': [
        entry,
        {...entry, 'syncId': 'orphan', 'contactId': 'unknown'},
      ],
    });
    expect((await dao.getPrayedDates(['c1']))['c1'], [remoteTime.toLocal()]);
    expect(await db.query('contact_prayed_log'), hasLength(1));

    final exported = await dao.getPrayedLogForSync(
      updatedSince: remoteTime.subtract(const Duration(minutes: 1)),
    );
    expect(exported.single['syncId'], 'remote-1');
    expect(exported.single['contactId'], 'c1');

    final deletedAt = remoteTime.add(const Duration(hours: 1));
    await coordinator.importSyncData({
      'contactPrayedLog': [
        {
          ...entry,
          'updatedAt': deletedAt.toIso8601String(),
          'deletedAt': deletedAt.toIso8601String(),
        },
      ],
    });
    expect(await dao.getPrayedDates(['c1']), isEmpty);
  });

  test('clearAllData removes the contact prayed log', () async {
    await dbHelper.contactPrayedDao.togglePrayedToday('c1');
    await dbHelper.clearAllData();
    expect(await db.query('contact_prayed_log'), isEmpty);
  });
}
