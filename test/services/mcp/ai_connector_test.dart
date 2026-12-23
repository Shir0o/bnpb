import 'dart:convert';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/services/mcp/ai_connector.dart';
import 'package:bnpb/services/reminder_coordinator.dart';
import 'package:bnpb/services/reminder_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockReminderService extends Mock implements ReminderService {}

class _MockReminderCoordinator extends Mock implements ReminderCoordinator {}

const _token = 'test-sync-token-0123456789-0123456789';

/// Stands in for the Worker in `mcp/`.
class _FakeWorker {
  final List<http.Request> requests = [];
  List<Map<String, Object?>> queue = [];
  List<Map<String, dynamic>>? snapshot;
  http.Response? answer;
  bool isOffline = false;

  late final client = MockClient((request) async {
    requests.add(request);
    if (isOffline) throw http.ClientException('offline');
    if (answer != null) return answer!;
    if (request.headers['authorization'] != 'Bearer $_token') {
      return _json({'error': 'The sync token was not accepted.'}, 401);
    }
    switch ('${request.method} ${request.url.path}') {
      case 'PUT /sync':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        snapshot = List<Map<String, dynamic>>.from(body['contacts'] as List);
        return _json({'contacts': snapshot!.length});
      case 'DELETE /sync':
        snapshot = null;
        queue = [];
        return _json({'erased': true});
      case 'GET /changes':
        return _json({'changes': queue});
      case 'POST /changes/ack':
        final ids = (jsonDecode(request.body) as Map)['ids'] as List;
        queue = [
          for (final change in queue)
            if (!ids.contains(change['id'])) change,
        ];
        return _json({'removed': ids.length});
    }
    return _json({'error': 'Not found.'}, 404);
  });

  // The Worker sends UTF-8 without naming a charset.
  http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
        utf8.encode(jsonEncode(body)),
        status,
        headers: {'content-type': 'application/json'},
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late DBHelper dbHelper;
  late _FakeWorker worker;
  late AiConnector connector;
  late _MockReminderService reminders;
  late _MockReminderCoordinator coordinator;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    dbHelper = DBHelper();
    DBHelper.setDatabaseForTest(db);
    await dbHelper.createSchemaForTest(db);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});

    reminders = _MockReminderService();
    when(() => reminders.cancelAllForContact(any())).thenAnswer((_) async {});
    ReminderService.overrideForTest(reminders);
    coordinator = _MockReminderCoordinator();
    when(() => coordinator.scheduleReviewPrompts()).thenAnswer((_) async {});
    ReminderCoordinator.overrideForTest(coordinator);

    worker = _FakeWorker();
    connector = AiConnector(client: worker.client);
  });

  tearDown(() async {
    ReminderService.resetTestOverride();
    ReminderCoordinator.resetTestOverride();
    await db.close();
  });

  AiConnectorSettings settings([String url = 'https://bnpb.example.com']) =>
      AiConnectorSettings.parse(url, _token);

  Future<void> addAda() => dbHelper.contactDao.insertContact(
        Contact(
          id: 'ada',
          firstName: 'Ada',
          middleName: 'May',
          lastName: 'Example',
          nickname: 'Addy',
          location: 'Springfield',
          stage: 'Regular contact',
          email: 'private-email@example.com',
          phone: 'private-phone',
          notes: 'private-notes',
          firstMeetingNotes: 'private-first-meeting',
        ),
      );

  Future<void> addVisit(String contactId) async {
    final id = await db.insert('interactions', {
      'syncId': 'visit-$contactId',
      'occurredAt': '2026-01-02T10:00:00.000Z',
      'summary': 'private-visit',
      'medium': 'Phone',
      'updatedAt': '2026-01-02T10:00:00.000Z',
    });
    await db.insert('interaction_participants', {
      'interactionId': id,
      'contactId': contactId,
    });
  }

  Future<Map<String, Object?>> row(String id) async =>
      (await db.query('contacts', where: 'id = ?', whereArgs: [id])).single;

  Map<String, Object?> add(String id, Map<String, String> contact) =>
      {'id': id, 'op': 'add', 'contact': contact};
  Map<String, Object?> update(String id, Map<String, String> changes) =>
      {'id': id, 'op': 'update', 'contactId': 'ada', 'changes': changes};
  Map<String, Object?> delete(String id, String contactId) =>
      {'id': id, 'op': 'delete', 'contactId': contactId};

  Future<List<ConnectorChange>> queued() async => [
        for (final review in await connector.pendingChanges()) review.change,
      ];

  group('settings', () {
    test('accept the address with or without /mcp', () {
      for (final url in [
        'https://bnpb.example.com',
        ' https://bnpb.example.com/ ',
        'https://bnpb.example.com/mcp',
        'https://bnpb.example.com/mcp/',
      ]) {
        expect('${settings(url).baseUrl}', 'https://bnpb.example.com');
      }
    });

    test('refuse anything that could send the token somewhere else', () {
      for (final url in [
        '',
        'bnpb.example.com',
        'http://bnpb.example.com',
        'https://user@bnpb.example.com',
        'https://bnpb.example.com/other',
        'https://bnpb.example.com?x=1',
      ]) {
        expect(
          () => settings(url),
          throwsA(isA<AiConnectorException>()),
          reason: url,
        );
      }
      expect(
        () => AiConnectorSettings.parse('https://bnpb.example.com', 'short'),
        throwsA(isA<AiConnectorException>()),
      );
    });
  });

  test('is off, and sends nothing, until it is turned on', () async {
    expect(await connector.settings(), isNull);
    await expectLater(
      connector.publish(),
      throwsA(isA<AiConnectorException>()),
    );
    await expectLater(
      connector.pendingChanges(),
      throwsA(isA<AiConnectorException>()),
    );
    expect(worker.requests, isEmpty);
  });

  test('publishes names, places and stages, and nothing else', () async {
    await addAda();
    await addVisit('ada');
    await dbHelper.contactDao.insertContact(
      Contact(id: 'gone', firstName: 'Deleted'),
    );
    await dbHelper.deleteContact('gone');

    final publication = await connector.turnOn(settings());

    expect(publication.contacts, 1);
    expect(worker.snapshot, [
      {
        'id': 'ada',
        'name': 'Ada May Example',
        'nickname': 'Addy',
        'location': 'Springfield',
        'stage': 'Regular contact',
      },
    ]);
    expect(worker.requests.single.body, isNot(contains('private')));
    expect((await connector.lastPublication())!.contacts, 1);
    expect(await connector.settings(), isNotNull);
  });

  test('stays off when the first publish fails', () async {
    worker.isOffline = true;
    await expectLater(
      connector.turnOn(settings()),
      throwsA(isA<AiConnectorException>()),
    );
    expect(await connector.settings(), isNull);
  });

  test('says what the connector answered, or that it was not reached',
      () async {
    Matcher failure(String text) => throwsA(
          isA<AiConnectorException>()
              .having((e) => e.message, 'message', contains(text)),
        );
    await expectLater(
      connector.turnOn(
        AiConnectorSettings.parse(
          'https://bnpb.example.com',
          'another-token-that-is-long-enough-0000',
        ),
      ),
      failure('sync token was not accepted'),
    );
    worker.answer = http.Response('<html>', 502);
    await expectLater(connector.turnOn(settings()), failure('502'));
    worker.answer = http.Response(
      '',
      302,
      headers: {'location': 'https://elsewhere.example.com/sync'},
    );
    await expectLater(connector.turnOn(settings()), failure('302'));
    expect(
      worker.requests.map((request) => request.url.host).toSet(),
      {'bnpb.example.com'},
    );
    worker.isOffline = true;
    await expectLater(connector.turnOn(settings()), failure('Could not reach'));
  });

  group('with the connector on', () {
    setUp(() async {
      await addAda();
      await connector.turnOn(settings());
    });

    test('reviews show what would change against this device', () async {
      worker.queue = [
        add('1', {'name': '王 小明', 'location': 'Springfield'}),
        update('2', {'nickname': '', 'location': 'Shelbyville'}),
        delete('3', 'ada'),
      ];
      final [added, updated, deleted] = await connector.pendingChanges();

      expect(added.title, 'Add 王 小明');
      expect(added.details, ['Location: Springfield']);
      expect(updated.title, 'Change Ada May Example');
      expect(updated.details, [
        'Nickname: Addy → none',
        'Location: Springfield → Shelbyville',
      ]);
      expect(deleted.title, 'Delete Ada May Example');
      expect(deleted.warning, contains('notes, contact details'));
      expect(
        [added, updated, deleted].every((review) => review.canApply),
        isTrue,
      );
    });

    test('a deletion warns about interactions, but not for a bare contact',
        () async {
      await dbHelper.contactDao
          .insertContact(Contact(id: 'ben', firstName: 'Ben'));
      await dbHelper.contactDao
          .insertContact(Contact(id: 'cy', firstName: 'Cy'));
      await addVisit('cy');
      worker.queue = [delete('1', 'ben'), delete('2', 'cy')];

      final [ben, cy] = await connector.pendingChanges();
      expect(ben.warning, isNull);
      expect(cy.warning, 'Also has 1 interaction.');
    });

    test('changes that no longer fit cannot be applied', () async {
      worker.queue = [
        add('1', {'name': 'ada may example'}),
        add('2', {'name': ''}),
        add('3', {'name': 'New Person', 'stage': 'Best friend'}),
        update('4', {'location': 'Springfield'}),
        update('5', {'name': ''}),
        delete('6', 'nobody'),
        {'id': '7', 'op': 'read_notes', 'contactId': 'ada'},
      ];
      final reviews = await connector.pendingChanges();
      expect(reviews.map((review) => review.canApply).toSet(), {false});

      final before = await db.query('contacts');
      expect(
        await connector.apply(reviews.map((review) => review.change)),
        0,
      );
      expect(await db.query('contacts'), before);
      expect(worker.queue, hasLength(7));
    });

    test('adding fills only the allowed fields', () async {
      worker.queue = [
        add('1', {
          'name': 'Mary Ann Wilson',
          'stage': 'Group meeting',
          'notes': 'injected',
          'email': 'injected@example.com',
        }),
      ];
      expect(await connector.apply(await queued()), 1);

      final added = (await db.query(
        'contacts',
        where: 'firstName = ?',
        whereArgs: ['Mary'],
      ))
          .single;
      expect(added['lastName'], 'Ann Wilson');
      expect(added['stage'], 'Group meeting');
      expect(added['location'], isNull);
      expect(added['notes'], isNull);
      expect(added['email'], isNull);
      expect(worker.queue, isEmpty);
      expect(worker.snapshot, hasLength(2));
    });

    test('updating leaves everything else about the contact alone', () async {
      await addVisit('ada');
      final before = await row('ada');
      worker.queue = [
        update(
            '1', {'name': 'Ada Sample', 'nickname': '', 'stage': 'Laboring'}),
      ];
      expect(await connector.apply(await queued()), 1);

      final after = await row('ada');
      expect(after['firstName'], 'Ada');
      expect(after['middleName'], '');
      expect(after['lastName'], 'Sample');
      expect(after['nickname'], isNull);
      expect(after['stage'], 'Laboring');
      for (final column in ['location', 'email', 'phone', 'notes']) {
        expect(after[column], before[column], reason: column);
      }
      expect(after['updatedAt'], isNot(before['updatedAt']));
      final contact = await dbHelper.getContactById('ada');
      expect(contact!.interactions, hasLength(1));
      expect(contact.firstMeetingNotes, 'private-first-meeting');

      final move = (await db.query('stage_moves')).single;
      expect(move['fromStage'], 'Regular contact');
      expect(move['toStage'], 'Laboring');
    });

    test('changing only the place keeps a middle name', () async {
      worker.queue = [
        update('1', {'location': 'Shelbyville'}),
      ];
      await connector.apply(await queued());
      expect((await row('ada'))['middleName'], 'May');
      expect((await row('ada'))['location'], 'Shelbyville');
      expect(await db.query('stage_moves'), isEmpty);
    });

    test('deleting is a soft delete that also cancels reminders', () async {
      worker.queue = [delete('1', 'ada')];
      expect(await connector.apply(await queued()), 1);

      expect((await row('ada'))['deletedAt'], isNotNull);
      expect((await row('ada'))['notes'], 'private-notes');
      verify(() => reminders.cancelAllForContact('ada')).called(1);
      verify(() => coordinator.scheduleReviewPrompts()).called(1);
      expect(worker.snapshot, isEmpty);
    });

    test('a reminder problem does not leave the change on the queue', () async {
      when(() => reminders.cancelAllForContact(any()))
          .thenThrow(StateError('no plugin'));
      worker.queue = [delete('1', 'ada')];
      expect(await connector.apply(await queued()), 1);
      expect(worker.queue, isEmpty);
    });

    test('applies only what was chosen, and discards without applying',
        () async {
      worker.queue = [
        add('1', {'name': 'Ben'}),
        add('2', {'name': 'Cy'}),
        delete('3', 'ada'),
      ];
      final [first, second, third] = await queued();
      await connector.apply([second]);
      await connector.discard([third]);

      expect(worker.queue.map((change) => change['id']), [first.id]);
      expect(
        (await dbHelper.getContacts()).map((contact) => contact.fullName),
        unorderedEquals(['Ada May Example', 'Cy']),
      );
    });

    test('turning it off erases the published copy and the settings', () async {
      await connector.turnOff();
      expect(worker.snapshot, isNull);
      expect(await connector.settings(), isNull);
      expect(await connector.lastPublication(), isNull);
      expect(await db.query('contacts'), hasLength(1));
    });

    test('stays on when erasing fails, unless told otherwise', () async {
      worker.isOffline = true;
      await expectLater(
        connector.turnOff(),
        throwsA(isA<AiConnectorException>()),
      );
      expect(await connector.settings(), isNotNull);

      await connector.turnOff(evenIfUnreachable: true);
      expect(await connector.settings(), isNull);
    });

    test('turns off when the connector was already deleted', () async {
      worker.answer = http.Response('<html>Not found</html>', 404);
      await connector.turnOff();
      expect(await connector.settings(), isNull);
    });
  });
}
