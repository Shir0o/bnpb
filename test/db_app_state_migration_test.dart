import 'package:bnpb/db/db_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  test('v26 migration adds the encrypted app_state table', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 26),
    );
    addTearDown(db.close);

    await DBHelper().migrateForTest(db, 25, 26);

    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'app_state'",
    );
    expect(tables, hasLength(1));

    await db.insert('app_state', {'key': 'k', 'value': 'v'});
    final rows =
        await db.query('app_state', where: 'key = ?', whereArgs: ['k']);
    expect(rows.single['value'], 'v');
  });
}
