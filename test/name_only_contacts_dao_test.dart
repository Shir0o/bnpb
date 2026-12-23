import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/services/sync_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;
  late DBHelper dbHelper;
  final past = DateTime.utc(2026, 1, 1).toIso8601String();

  Future<void> addContact(String id, [Map<String, Object?> extra = const {}]) =>
      db.insert('contacts', {
        'id': id,
        'firstName': id,
        'updatedAt': past,
        ...extra,
      });

  Future<int> addInteraction(String contactId, {String? deletedAt}) async {
    final id = await db.insert('interactions', {
      'syncId': 'interaction-$contactId',
      'occurredAt': past,
      'summary': 'Coffee',
      'medium': 'In Person',
      'updatedAt': past,
      'deletedAt': deletedAt,
    });
    await db.insert('interaction_participants', {
      'interactionId': id,
      'contactId': contactId,
    });
    return id;
  }

  Future<int> addPrayer(
    String key, {
    String? contactId,
    String? status,
    String? deletedAt,
  }) =>
      db.insert('prayer_requests', {
        'syncId': 'prayer-$key',
        'contactId': contactId,
        'description': 'Request',
        'status': status ?? 'pending',
        'requestedAt': past,
        'updatedAt': past,
        'deletedAt': deletedAt,
      });

  Future<void> addCandidate(String contactId, String status) =>
      db.insert('candidate_interactions', {
        'syncId': 'candidate-$contactId',
        'fingerprint': 'candidate-$contactId',
        'matchedContactIds': '["$contactId"]',
        'status': status,
      });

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
  });

  tearDown(() async {
    await db.close();
  });

  test('a name, with or without a location, is name-only', () async {
    await addContact('name');
    await addContact('full', {
      'middleName': 'Middle',
      'lastName': 'Last',
      'location': 'Irvine',
    });
    await addContact('blank', {
      'nickname': '',
      'email': '',
      'phone': ' ',
      'notes': '',
    });

    expect(await dbHelper.getNameOnlyContactIds(), {'name', 'full', 'blank'});
  });

  test('any recorded detail or history keeps a contact out', () async {
    await addContact('plain');

    for (final field in ['nickname', 'email', 'phone', 'notes', 'stage']) {
      await addContact('has-$field', {field: 'x'});
    }

    for (final id in [
      'met',
      'interacted',
      'prayer-owner',
      'prayer-participant',
      'prayer-answered',
      'prayed-for',
      'listed',
      'related-source',
      'related-target',
      'stage-moved',
      'reminder-setting',
      'awaiting-review',
      'awaiting-draft',
      'routine',
    ]) {
      await addContact(id);
    }
    await db.insert('meet_contexts', {
      'contactId': 'met',
      'firstMeetingNotes': 'At a picnic',
    });
    await addInteraction('interacted');
    await addPrayer('owner', contactId: 'prayer-owner');
    await addPrayer('answered',
        contactId: 'prayer-answered', status: 'answered');
    final shared = await addPrayer('participant');
    await db.insert('prayer_request_participants', {
      'prayerRequestId': shared,
      'contactId': 'prayer-participant',
    });
    await dbHelper.contactPrayedDao.togglePrayedToday('prayed-for');
    await db.insert('prayer_lists', {'id': 'list', 'name': 'List'});
    await db.insert('prayer_list_members', {
      'listId': 'list',
      'contactId': 'listed',
    });
    await db.insert('relationships', {
      'sourceContactId': 'related-source',
      'targetContactId': 'related-target',
      'type': 'Friend',
    });
    await db.insert('stage_moves', {
      'syncId': 'move',
      'contactId': 'stage-moved',
      'toStage': 'Regular contact',
      'movedAt': past,
    });
    await db.insert('notification_preferences', {
      'scopeType': 'contact',
      'scopeId': 'reminder-setting',
      'channel': 'followUp',
      'enabled': 0,
    });
    await addCandidate('awaiting-review', 'pending');
    await addCandidate('awaiting-draft', 'drafted');
    await dbHelper.setAppState(
      'routines',
      '{"key":{"canonicalIdentity":{"participantIds":["routine"]}}}',
    );

    expect(await dbHelper.getNameOnlyContactIds(), {'plain'});
  });

  test('details that were removed again do not count', () async {
    for (final id in ['interaction', 'prayer', 'toggled', 'list', 'decided']) {
      await addContact(id);
    }
    await addInteraction('interaction', deletedAt: past);
    await addPrayer('gone', contactId: 'prayer', deletedAt: past);
    final prayed = dbHelper.contactPrayedDao;
    await prayed.togglePrayedToday('toggled');
    await prayed.togglePrayedToday('toggled');
    await db.insert('prayer_lists', {
      'id': 'gone',
      'name': 'Gone',
      'deletedAt': past,
    });
    await db.insert('prayer_list_members', {
      'listId': 'gone',
      'contactId': 'list',
    });
    await addCandidate('decided', 'dismissed');

    expect(
      await dbHelper.getNameOnlyContactIds(),
      {'interaction', 'prayer', 'toggled', 'list', 'decided'},
    );
  });

  test('deleteContacts tombstones only the given contacts; restore undoes it',
      () async {
    for (final id in ['a', 'b', 'c']) {
      await addContact(id, {'location': 'Irvine'});
    }

    await dbHelper.deleteContacts(['a', 'b']);
    expect((await dbHelper.getContacts()).map((c) => c.id), ['c']);
    expect(await dbHelper.getNameOnlyContactIds(), {'c'});
    final deleted = await dbHelper.getContactsModifiedSince(
      DateTime.utc(2026, 1, 2),
    );
    expect(deleted.map((c) => c.id).toSet(), {'a', 'b'});
    expect(deleted.every((c) => c.deletedAt != null), isTrue);

    // Another device that already received the deletion sends it back.
    final echo = deleted.map((c) => c.toMap()).toList();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await dbHelper.restoreContacts(['a', 'b']);
    await SyncCoordinator(dbHelper).importSyncData({'contacts': echo});

    final restored = await dbHelper.getContacts();
    expect(restored.map((c) => c.id).toSet(), {'a', 'b', 'c'});
    expect(restored.every((c) => c.location == 'Irvine'), isTrue);
  });
}
