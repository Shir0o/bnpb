import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/services/mcp/db_mcp_queue_store.dart';
import 'package:bnpb/services/mcp/mcp_queue_tools.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late DBHelper dbHelper;
  late Database db;
  late DbMcpQueueStore store;
  late McpQueueTools tools;

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    dbHelper = DBHelper();
    DBHelper.setDatabaseForTest(db);
    await dbHelper.createSchemaForTest(db);
    store = DbMcpQueueStore(dbHelper);
    tools = McpQueueTools(store);
  });

  tearDown(() => db.close());

  Future<void> insertContact(String id, {String? first, String? last}) =>
      db.insert('contacts', {
        'id': id,
        'firstName': first ?? 'Abe',
        'lastName': last,
        'notes': 'private notes',
        'email': 'abe@example.com',
        'phone': '555-0100',
        'stage': 'Regular contact',
        'updatedAt': '2026-01-01T00:00:00.000Z',
      });

  Future<void> insertCandidate(String fingerprint) async {
    await dbHelper.candidateInteractionDao.insertParsedCandidates([
      CandidateInteraction(
        fingerprint: fingerprint,
        occurredAt: DateTime.parse('2026-01-02T10:00:00Z'),
        durationMinutes: 45,
        activityName: 'Contact',
        summary: 'Lunch visit',
        matchedContactIds: const [],
        rawComment: 'Lunch with the family',
      ),
    ]);
  }

  test('queue_counts reflects the synced queue', () async {
    await insertCandidate('fp-1');
    await insertCandidate('fp-2');
    await dbHelper.candidateInteractionDao
        .setStatusByFingerprints(['fp-2'], CandidateStatus.drafted);

    final counts = await store.queueCounts();
    expect(counts, {'pending': 1, 'drafted': 1});
  });

  test('search_contacts returns id, name, stage, location — never notes or email',
      () async {
    await insertContact('c1', first: 'Abel', last: 'Mbeki');
    final contacts = await store.searchContacts(query: 'abel', limit: 5);
    expect(contacts, hasLength(1));
    final row = contacts.single;
    expect(row['id'], 'c1');
    expect(row['name'], 'Abel Mbeki');
    expect(row['stage'], 'Regular contact');
    expect(row.keys.toSet(), {'id', 'name', 'stage', 'location'});
    final encoded = await tools.call('search_contacts', {'query': 'abel'});
    final text = (encoded as Map)['contacts'] as List;
    expect(text, isNotEmpty);
  });

  test('stage_candidate_resolution drafts without creating an interaction',
      () async {
    await insertCandidate('fp-draft');
    await insertContact('c1');

    final result = await tools.call('stage_candidate_resolution', {
      'fingerprint': 'fp-draft',
      'contactIds': ['c1'],
      'summary': 'Lunch visit',
      'medium': 'Phone',
    });

    final map = result;
    expect(map['ok'], true);
    final candidate = map['candidate']! as Map<String, Object?>;
    expect(candidate['status'], 'drafted');
    expect(candidate['selected'], true);
    expect(candidate['matchedContactIds'], ['c1']);

    final interactions = await db.query('interactions');
    expect(interactions, isEmpty);

    final participants = await db.query('interaction_participants');
    expect(participants, isEmpty);
  });

  test('unknown fingerprint and unknown contact are refused with messages',
      () async {
    await insertCandidate('fp-ok');
    await insertContact('c1');

    final unknownFingerprint = await tools.call(
      'stage_candidate_resolution',
      {
        'fingerprint': 'ghost',
        'contactIds': ['c1'],
      },
    );
    expect(unknownFingerprint['ok'], false);
    expect(unknownFingerprint['error'], 'Unknown candidate fingerprint.');

    final unknownContact = await tools.call(
      'stage_candidate_resolution',
      {
        'fingerprint': 'fp-ok',
        'contactIds': ['c1', 'ghost-contact'],
      },
    );
    expect(unknownContact['ok'], false);
    expect(unknownContact['error'], contains('ghost-contact'));

    // Refusals leave the queue untouched.
    final counts = await store.queueCounts();
    expect(counts, {'pending': 1, 'drafted': 0});
  });

  group('create_contact', () {
    test('creates a name-only contact usable for staging and search', () async {
      await insertCandidate('fp-new');

      final result =
          await tools.call('create_contact', {'name': '  Mary   Wilson '});
      expect(result['created'], true);
      expect(result['name'], 'Mary Wilson');
      final id = result['id']! as String;

      final row =
          (await db.query('contacts', where: 'id = ?', whereArgs: [id])).single;
      expect(row['firstName'], 'Mary');
      expect(row['lastName'], 'Wilson');
      expect(row['updatedAt'], isNotNull);

      final found = await tools.call('search_contacts', {'query': 'wilson'});
      expect((found['contacts']! as List).single['id'], id);

      final staged = await tools.call('stage_candidate_resolution', {
        'fingerprint': 'fp-new',
        'contactIds': [id],
      });
      expect(staged['ok'], true);
    });

    test('single-word names have no last name', () async {
      final result = await tools.call('create_contact', {'name': 'Diego'});
      final row = (await db
              .query('contacts', where: 'id = ?', whereArgs: [result['id']]))
          .single;
      expect(row['firstName'], 'Diego');
      expect(row['lastName'], isNull);
    });

    test('returns the existing contact for a case-insensitive name match',
        () async {
      await insertContact('c-mary', first: 'Mary', last: 'Wilson');

      final result =
          await tools.call('create_contact', {'name': 'mary wilson'});
      expect(result['created'], false);
      expect(result['id'], 'c-mary');
      expect(await db.query('contacts'), hasLength(1));
    });

    test('ignores soft-deleted contacts when matching', () async {
      await insertContact('c-gone', first: 'Jin');
      await db.update('contacts', {'deletedAt': '2026-02-01T00:00:00.000Z'});

      final result = await tools.call('create_contact', {'name': 'Jin'});
      expect(result['created'], true);
      expect(result['id'], isNot('c-gone'));
    });

    test('rejects empty, blank, missing and non-string names', () async {
      for (final args in <Map<String, Object?>>[
        {'name': ''},
        {'name': '   '},
        {},
        {'name': 42},
        {'name': 'x' * (McpQueueTools.maxContactNameLength + 1)},
      ]) {
        final result = await tools.call('create_contact', args);
        expect(result['error'], isA<String>(), reason: '$args');
      }
      expect(await db.query('contacts'), isEmpty);
    });
  });

  group('update_contact', () {
    test('renames and sets location without touching private fields', () async {
      await insertContact('c-1', first: 'Mark', last: 'F');

      final result = await tools.call('update_contact', {
        'id': 'c-1',
        'name': ' Mark   Fan ',
        'location': 'Newport Beach',
        'stage': 'Regular contact',
      });
      expect(result['ok'], true);
      expect(result['contact'], {
        'id': 'c-1',
        'name': 'Mark Fan',
        'stage': 'Regular contact',
        'location': 'Newport Beach',
      });

      final row = (await db.query('contacts')).single;
      expect(row['lastName'], 'Fan');
      expect(row['notes'], 'private notes');
      expect(row['email'], 'abe@example.com');
      expect(row['updatedAt'], isNot('2026-01-01T00:00:00.000Z'));
      expect(await tools.call('list_locations', {}), {
        'locations': ['Newport Beach'],
      });
    });

    test('single-word name clears the last name; empty string clears location',
        () async {
      await insertContact('c-1', first: 'Eli', last: 'X');
      await db.update('contacts', {'location': 'Somewhere'});

      await tools.call('update_contact', {
        'id': 'c-1',
        'name': 'Eli',
        'location': '',
      });
      final row = (await db.query('contacts')).single;
      expect(row['firstName'], 'Eli');
      expect(row['lastName'], isNull);
      expect(row['location'], isNull);
    });

    test('rejects unknown ids, bad stages and empty updates', () async {
      await insertContact('c-1');
      for (final args in <Map<String, Object?>>[
        {'id': 'ghost', 'location': 'X'},
        {'id': 'c-1', 'stage': 'Best friend'},
        {'id': 'c-1'},
        {'id': 'c-1', 'name': '  '},
        {'id': 'c-1', 'location': 7},
        {'location': 'X'},
      ]) {
        final result = await tools.call('update_contact', args);
        expect(result['ok'] == true, false, reason: '$args');
      }
      expect((await db.query('contacts')).single['updatedAt'],
          '2026-01-01T00:00:00.000Z');
    });
  });

  group('delete_contact', () {
    test('soft-deletes a live contact once', () async {
      await insertContact('c-1');

      expect((await tools.call('delete_contact', {'id': 'c-1'}))['ok'], true);
      expect((await db.query('contacts')).single['deletedAt'], isNotNull);
      expect(
        (await tools.call('search_contacts', {'query': 'Abe'}))['contacts'],
        isEmpty,
      );
      expect((await tools.call('delete_contact', {'id': 'c-1'}))['ok'], false);
    });
  });

  test('restore_candidates returns dismissed rows to pending', () async {
    await insertCandidate('fp-1');
    await insertCandidate('fp-2');
    await tools.call('dismiss_candidates', {
      'fingerprints': ['fp-1'],
    });

    final dismissed = await tools.call('list_candidates', {'dismissed': true});
    expect(
      (dismissed['candidates']! as List).map((r) => (r as Map)['fingerprint']),
      ['fp-1'],
    );

    final result = await tools.call('restore_candidates', {
      'fingerprints': ['fp-1', 'fp-2', 'ghost'],
    });
    expect(result, {
      'restored': 1,
      'skipped': ['fp-2', 'ghost'],
    });
    expect(await store.queueCounts(), {'pending': 2, 'drafted': 0});
  });

  test('candidate returns null for unknown fingerprints', () async {
    await insertCandidate('fp-known');
    expect((await store.candidate('fp-known'))?['fingerprint'], 'fp-known');
    expect(await store.candidate('nope'), isNull);
  });
}
