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

  Future<void> insertContact(String id, {String? first, String? last}) async {
    await db.insert('contacts', {
      'id': id,
      'firstName': first ?? 'Abe',
      'lastName': last,
      'updatedAt': '2026-01-01T00:00:00.000Z',
    });
  }

  Future<CandidateInteraction> insertCandidate(
    String fingerprint, {
    DateTime? occurredAt,
    String status = 'pending',
    bool selected = false,
  }) async {
    final candidate = CandidateInteraction(
      fingerprint: fingerprint,
      occurredAt: occurredAt ?? DateTime.parse('2026-01-02T10:00:00Z'),
      durationMinutes: 45,
      activityName: 'Contact',
      summary: 'Lunch visit',
      matchedContactIds: const [],
      rawComment: 'Lunch with the family',
      selected: selected,
      status: candidateStatusFromName(status),
    );
    await dbHelper.candidateInteractionDao.insertParsedCandidates([candidate]);
    return candidate;
  }

  group('queue pagination', () {
    test('returns pending and drafted rows newest first with limit/offset',
        () async {
      for (var i = 0; i < 3; i++) {
        await insertCandidate('fp-$i',
            occurredAt: DateTime.parse('2026-01-0${i + 1}T10:00:00Z'));
      }
      await insertCandidate('fp-drafted',
          occurredAt: DateTime.parse('2026-01-04T10:00:00Z'));
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-drafted'], CandidateStatus.drafted);

      final page = await dbHelper.candidateInteractionDao
          .getQueuePage(offset: 0, limit: 2);
      expect(page.map((c) => c.fingerprint).toList(), ['fp-drafted', 'fp-2']);
      expect(page.every((c) => c.status != CandidateStatus.imported), isTrue);

      final page2 = await dbHelper.candidateInteractionDao
          .getQueuePage(offset: 2, limit: 2);
      expect(page2.map((c) => c.fingerprint).toList(), ['fp-1', 'fp-0']);

      final empty = await dbHelper.candidateInteractionDao
          .getQueuePage(offset: 9, limit: 2);
      expect(empty, isEmpty);
    });

    test('excludes decided tombstones', () async {
      await insertCandidate('fp-live');
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-tombstone'], CandidateStatus.imported);
      final page = await dbHelper.candidateInteractionDao
          .getQueuePage(offset: 0, limit: 100);
      expect(page.map((c) => c.fingerprint), ['fp-live']);
    });
  });

  group('getCandidateByFingerprint', () {
    test('returns the queue row and null for unknown fingerprints', () async {
      await insertCandidate('fp-x');
      final found = await dbHelper.candidateInteractionDao
          .getCandidateByFingerprint('fp-x');
      expect(found?.fingerprint, 'fp-x');
      expect(
        await dbHelper.candidateInteractionDao
            .getCandidateByFingerprint('missing'),
        isNull,
      );
    });

    test('returns decided rows so staging can refuse them', () async {
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-old'], CandidateStatus.imported);
      final row = await dbHelper.candidateInteractionDao
          .getCandidateByFingerprint('fp-old');
      expect(row?.status, CandidateStatus.imported);
    });
  });

  group('getQueueCounts', () {
    test('counts rows by status including tombstones', () async {
      await insertCandidate('fp-p1');
      await insertCandidate('fp-p2',
          occurredAt: DateTime.parse('2026-02-02T10:00:00Z'));
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-p2'], CandidateStatus.drafted);
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-gone'], CandidateStatus.dismissed);

      final counts = await dbHelper.candidateInteractionDao.getQueueCounts();
      expect(counts[CandidateStatus.pending], 1);
      expect(counts[CandidateStatus.drafted], 1);
      expect(counts[CandidateStatus.dismissed], 1);
      expect(counts[CandidateStatus.imported] ?? 0, 0);
    });
  });

  group('stageResolution', () {
    test('sets drafted and selected and stamps both timestamps', () async {
      await insertCandidate('fp-stage');
      await insertContact('c1');
      await insertContact('c2');

      final staged = await dbHelper.candidateInteractionDao.stageResolution(
        fingerprint: 'fp-stage',
        contactIds: ['c1', 'c2'],
        summary: 'Lunch visit',
        medium: 'Phone',
      );

      expect(staged.status, CandidateStatus.drafted);
      expect(staged.selected, isTrue);
      expect(staged.matchedContactIds, ['c1', 'c2']);
      expect(staged.medium, 'Phone');
      expect(staged.summary, 'Lunch visit');
      expect(staged.statusChangedAt, isNotNull);
      expect(staged.updatedAt, isNotNull);
    });

    test('persists the draft without creating an interaction', () async {
      await insertCandidate('fp-noix');
      await insertContact('c1');

      await dbHelper.candidateInteractionDao.stageResolution(
          fingerprint: 'fp-noix',
          contactIds: ['c1'],
          summary: null,
          medium: null);

      final interactionCount =
          (await db.query('interactions', columns: ['id'])).length;
      expect(interactionCount, 0);

      final stored = await db.query('candidate_interactions',
          where: 'fingerprint = ?', whereArgs: ['fp-noix']);
      expect((stored.single['status'] as String), 'drafted');
      expect(stored.single['selected'], 1);
    });

    test('unknown fingerprint and unknown contact ids are refused', () async {
      await insertCandidate('fp-known');
      await insertContact('c1');

      expect(
        () => dbHelper.candidateInteractionDao.stageResolution(
            fingerprint: 'nope',
            contactIds: ['c1'],
            summary: null,
            medium: null),
        throwsA(isA<StageResolutionException>()),
      );
      expect(
        () => dbHelper.candidateInteractionDao.stageResolution(
            fingerprint: 'fp-known',
            contactIds: ['c1', 'ghost'],
            summary: null,
            medium: null),
        throwsA(isA<StageResolutionException>()),
      );

      // Nothing changed after the refusals.
      final row = await dbHelper.candidateInteractionDao
          .getCandidateByFingerprint('fp-known');
      expect(row?.status, CandidateStatus.pending);
    });

    test('a decided candidate is never re-drafted', () async {
      await insertCandidate('fp-imported');
      await insertContact('c1');
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-imported'], CandidateStatus.imported);

      expect(
        () => dbHelper.candidateInteractionDao.stageResolution(
            fingerprint: 'fp-imported',
            contactIds: ['c1'],
            summary: null,
            medium: null),
        throwsA(isA<StageResolutionException>()),
      );
    });

    test('empty contact list is refused', () async {
      await insertCandidate('fp-empty');
      expect(
        () => dbHelper.candidateInteractionDao.stageResolution(
            fingerprint: 'fp-empty',
            contactIds: [],
            summary: null,
            medium: null),
        throwsA(isA<StageResolutionException>()),
      );
    });
  });

  group('markQueueForResend', () {
    test('restamps only pending and drafted rows, not decisions', () async {
      await insertCandidate('fp-pending');
      await insertCandidate('fp-drafted');
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-drafted'], CandidateStatus.drafted);
      await insertCandidate('fp-imported');
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-imported'], CandidateStatus.imported);
      await insertCandidate('fp-dismissed');
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-dismissed'], CandidateStatus.dismissed);
      final before = DateTime.now().toUtc();
      await Future<void>.delayed(const Duration(milliseconds: 5));

      final count = await dbHelper.candidateInteractionDao.markQueueForResend();

      expect(count, 2);
      final exported =
          await dbHelper.candidateInteractionDao.getModifiedSince(before);
      expect(exported.map((c) => c.fingerprint).toSet(),
          {'fp-pending', 'fp-drafted'});
      final pending = await dbHelper.candidateInteractionDao
          .getCandidateByFingerprint('fp-pending');
      expect(pending?.status, CandidateStatus.pending);
      final imported = await dbHelper.candidateInteractionDao
          .getCandidateByFingerprint('fp-imported');
      expect(imported?.status, CandidateStatus.imported);
      final dismissed = await dbHelper.candidateInteractionDao
          .getCandidateByFingerprint('fp-dismissed');
      expect(dismissed?.status, CandidateStatus.dismissed);
    });
  });

  group('dismissQueueCandidates', () {
    test('dismisses pending and drafted rows and stamps timestamps', () async {
      await insertCandidate('fp-p');
      await insertCandidate('fp-d',
          occurredAt: DateTime.parse('2026-02-02T10:00:00Z'));
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-d'], CandidateStatus.drafted);

      final dismissed = await dbHelper.candidateInteractionDao
          .dismissQueueCandidates(['fp-p', 'fp-d']);

      expect(dismissed, {'fp-p', 'fp-d'});
      for (final fp in ['fp-p', 'fp-d']) {
        final row = await dbHelper.candidateInteractionDao
            .getCandidateByFingerprint(fp);
        expect(row?.status, CandidateStatus.dismissed);
        expect(row?.statusChangedAt, isNotNull);
      }
    });

    test('skips unknown and decided fingerprints without tombstoning',
        () async {
      await insertCandidate('fp-imported');
      await dbHelper.candidateInteractionDao
          .setStatusByFingerprints(['fp-imported'], CandidateStatus.imported);

      final dismissed = await dbHelper.candidateInteractionDao
          .dismissQueueCandidates(['ghost', 'fp-imported']);

      expect(dismissed, isEmpty);
      expect(
        await dbHelper.candidateInteractionDao
            .getCandidateByFingerprint('ghost'),
        isNull,
      );
      final imported = await dbHelper.candidateInteractionDao
          .getCandidateByFingerprint('fp-imported');
      expect(imported?.status, CandidateStatus.imported);
    });
  });
}
