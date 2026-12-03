import 'dart:io';

import 'package:bnpb/db/db_helper.dart';
import 'package:path/path.dart' as p;
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/services/sync_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A general (zero-contact) prayer request created on one device must reach
/// the other through the normal Drive/local-folder sync: exported with a
/// null contactId, imported without being skipped, with its participants
/// still empty and the sender's timestamps preserved.
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sync_zero_contact');
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('a general prayer syncs from device A to device B', () async {
    final updatedAt = DateTime.utc(2026, 6, 1, 9);
    final requestedAt = DateTime.utc(2026, 6, 1, 8);

    // Device A: a contact and a general prayer with no participants.
    SharedPreferences.setMockInitialValues({});
    final dbA = await databaseFactory.openDatabase(
      p.join(tempDir.path, 'device-a.db'),
    );
    DBHelper.setDatabaseForTest(dbA);
    await DBHelper().createSchemaForTest(dbA);
    await DBHelper().insertContact(Contact(id: 'c1', firstName: 'Ann'));
    // Insert directly so the row carries a fixed updatedAt (the DAO stamps
    // its own clock on insert); the assertion below checks that the receiver
    // preserves the sender's timestamp.
    await dbA.insert('prayer_requests', {
      'syncId': 'pr-general-1',
      'contactId': null,
      'description': 'Pray for our city',
      'status': 'pending',
      'requestedAt': requestedAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    });

    await SyncCoordinator(DBHelper()).exportChanges(tempDir);

    // Device B: fresh database, imports A's file.
    SharedPreferences.setMockInitialValues({});
    final dbB = await databaseFactory.openDatabase(
      p.join(tempDir.path, 'device-b.db'),
    );
    DBHelper.setDatabaseForTest(dbB);
    await DBHelper().createSchemaForTest(dbB);

    final result = await SyncCoordinator(DBHelper()).importChanges(tempDir);
    expect(result.importedCount, 1);

    final contacts = await DBHelper().getContacts(includeDeleted: true);
    expect(contacts, hasLength(1));

    final prayers = await DBHelper().getPrayerRequests(includeDeleted: true);
    expect(prayers, hasLength(1));
    expect(prayers.single.description, 'Pray for our city');
    expect(prayers.single.participantIds, isEmpty);
    expect(prayers.single.updatedAt, updatedAt);
    expect(prayers.single.requestedAt, requestedAt);
    expect(prayers.single.contactId, '');

    await dbA.close();
    await dbB.close();
  });
}
