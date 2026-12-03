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

  test('search_contacts returns id, name, stage only — never notes or email',
      () async {
    await insertContact('c1', first: 'Abel', last: 'Mbeki');
    final contacts = await store.searchContacts(query: 'abel', limit: 5);
    expect(contacts, hasLength(1));
    final row = contacts.single;
    expect(row['id'], 'c1');
    expect(row['name'], 'Abel Mbeki');
    expect(row['stage'], 'Regular contact');
    expect(row.keys.toSet(), {'id', 'name', 'stage'});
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

    final map = result as Map<String, Object?>;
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

    final unknownFingerprint = (await tools.call(
      'stage_candidate_resolution',
      {
        'fingerprint': 'ghost',
        'contactIds': ['c1'],
      },
    )) as Map<String, Object?>;
    expect(unknownFingerprint['ok'], false);
    expect(unknownFingerprint['error'], 'Unknown candidate fingerprint.');

    final unknownContact = (await tools.call(
      'stage_candidate_resolution',
      {
        'fingerprint': 'fp-ok',
        'contactIds': ['c1', 'ghost-contact'],
      },
    )) as Map<String, Object?>;
    expect(unknownContact['ok'], false);
    expect(unknownContact['error'], contains('ghost-contact'));

    // Refusals leave the queue untouched.
    final counts = await store.queueCounts();
    expect(counts, {'pending': 1, 'drafted': 0});
  });

  test('candidate returns null for unknown fingerprints', () async {
    await insertCandidate('fp-known');
    expect((await store.candidate('fp-known'))?['fingerprint'], 'fp-known');
    expect(await store.candidate('nope'), isNull);
  });
}
