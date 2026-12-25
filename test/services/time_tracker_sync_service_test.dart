import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/interaction.dart';
import 'package:bnpb/services/google_drive_service.dart';
import 'package:bnpb/services/time_tracker_sync_service.dart';
import 'package:googleapis/drive/v3.dart' as drive;

class MockGoogleDriveService extends Mock implements GoogleDriveService {}

/// The void staging APIs (setStagingQueue, updateCandidate, removeCandidates)
/// persist asynchronously, so tests wait for the resulting state.
Future<void> pumpUntil(bool Function() condition) async {
  for (var i = 0; i < 100; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('Condition not met in time');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('TimeTrackerSyncService', () {
    late MockGoogleDriveService mockDriveService;
    late TimeTrackerSyncService syncService;
    late Database db;

    const sampleCsv = '''
activity name,time started,time ended,comment,categories,record tags,duration,duration minutes
"Lunch",2025-09-17 11:46:37,2025-09-17 12:46:37,"w/ Abel","Essentials","Contact",1:0:0,60
"Dinner",2025-09-19 22:16:46,2025-09-19 23:03:36,"Boba w/ Benji","Essentials","Contact",0:46:50,46
''';

    final contacts = [
      Contact(id: 'c1', firstName: 'Abel', lastName: 'Smith'),
      Contact(id: 'c2', firstName: 'Benji', lastName: 'Lee'),
    ];

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        TimeTrackerSyncService.csvImportEnabledPref: true,
      });
      db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      DBHelper.setDatabaseForTest(db);
      await DBHelper().createSchemaForTest(db);
      mockDriveService = MockGoogleDriveService();
      syncService = TimeTrackerSyncService(driveService: mockDriveService);
      // Settle the constructor's async load so it cannot race the test body
      // across mock-preference resets and database overrides.
      await syncService.ensureLoaded();
    });

    tearDown(() => db.close());

    void mockDriveCsv(String csv) {
      final driveFile = drive.File()
        ..id = 'file_123'
        ..name = 'stt_records_automatic (4).csv'
        ..modifiedTime = DateTime.parse('2025-09-20 00:00:00Z');
      when(
        () => mockDriveService.findLatestFileInFolder(
          folderName: 'Time track',
          namePrefixes: TimeTrackerSyncService.exportFilePrefixes,
        ),
      ).thenAnswer((_) async => driveFile);
      when(() => mockDriveService.downloadFileAsString('file_123'))
          .thenAnswer((_) async => csv);
    }

    test(
      'getDriveFolderName defaults to Time track and can be configured',
      () async {
        expect(await syncService.getDriveFolderName(), 'Time track');
        await syncService.setDriveFolderName('My Work/Time Logs');
        expect(await syncService.getDriveFolderName(), 'My Work/Time Logs');
      },
    );

    test('name markers default to w/ and with and can be configured', () async {
      expect(await syncService.getNameMarkers(), ['w/', 'with ']);
      await syncService.setNameMarkers('@, ##');
      expect(await syncService.getNameMarkers(), ['@', '##']);
    });

    test(
      'automatic CSV import is off by default and does not query Drive',
      () async {
        SharedPreferences.setMockInitialValues({});
        final fresh = TimeTrackerSyncService(driveService: mockDriveService);
        await fresh.ensureLoaded();

        expect(await fresh.isCsvImportEnabled(), isFalse);
        expect(await fresh.syncFromDrive(contacts: contacts), isEmpty);
        verifyNever(
          () => mockDriveService.findLatestFileInFolder(
            folderName: 'Time track',
            namePrefixes: TimeTrackerSyncService.exportFilePrefixes,
          ),
        );

        await fresh.setCsvImportEnabled(true);
        expect(await fresh.isCsvImportEnabled(), isTrue);
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getBool(TimeTrackerSyncService.csvImportEnabledPref),
          isTrue,
        );
      },
    );

    test(
      'syncFromDrive queries configured folder instead of hardcoded Time track',
      () async {
        await syncService.setDriveFolderName('Custom STT Folder');

        final driveFile = drive.File()
          ..id = 'file_456'
          ..name = 'stt_records_automatic.csv'
          ..modifiedTime = DateTime.parse('2025-09-20 00:00:00Z');

        when(
          () => mockDriveService.findLatestFileInFolder(
            folderName: 'Custom STT Folder',
            namePrefixes: TimeTrackerSyncService.exportFilePrefixes,
          ),
        ).thenAnswer((_) async => driveFile);

        when(() => mockDriveService.downloadFileAsString('file_456'))
            .thenAnswer((_) async => sampleCsv);

        final candidates = await syncService.syncFromDrive(contacts: contacts);

        expect(candidates.length, 2);
        verify(
          () => mockDriveService.findLatestFileInFolder(
            folderName: 'Custom STT Folder',
            namePrefixes: TimeTrackerSyncService.exportFilePrefixes,
          ),
        ).called(1);
      },
    );

    test(
      'syncFromDrive parses candidates newest first into the DB-backed queue',
      () async {
        mockDriveCsv(sampleCsv);

        final candidates = await syncService.syncFromDrive(contacts: contacts);

        expect(candidates.length, 2);
        expect(candidates.first.activityName, 'Dinner');
        expect(candidates.last.activityName, 'Lunch');
        expect(syncService.stagingQueue.length, 2);

        // The queue survives a service reload from the database.
        final reloaded = TimeTrackerSyncService(driveService: mockDriveService);
        await reloaded.ensureLoaded();
        expect(reloaded.stagingQueue.length, 2);
      },
    );

    test(
      'items queued from the old export name survive the rename unchanged',
      () async {
        final oldFile = drive.File()
          ..id = 'export'
          ..name = 'stt_records_automatic.csv';
        when(
          () => mockDriveService.findLatestFileInFolder(
            folderName: 'Time track',
            namePrefixes: TimeTrackerSyncService.exportFilePrefixes,
          ),
        ).thenAnswer((_) async => oldFile);
        when(() => mockDriveService.downloadFileAsString('export'))
            .thenAnswer((_) async => sampleCsv);

        final before = await syncService.syncFromDrive(contacts: contacts);
        await syncService.markImported([before.last.fingerprint]);
        final queued = syncService.stagingQueue.map((c) => c.fingerprint);

        // Tempo renames the same Drive file in place.
        final renamed = drive.File()
          ..id = 'export'
          ..name = 'tempo_records_automatic.csv';
        when(
          () => mockDriveService.findLatestFileInFolder(
            folderName: 'Time track',
            namePrefixes: TimeTrackerSyncService.exportFilePrefixes,
          ),
        ).thenAnswer((_) async => renamed);

        final after = await syncService.syncFromDrive(contacts: contacts);
        expect(after.map((c) => c.fingerprint), queued);
        expect(after.single.activityName, 'Dinner');
      },
    );

    test(
      'a scan that finds no export keeps the queue as it was',
      () async {
        mockDriveCsv(sampleCsv);
        await syncService.syncFromDrive(contacts: contacts);

        when(
          () => mockDriveService.findLatestFileInFolder(
            folderName: 'Time track',
            namePrefixes: TimeTrackerSyncService.exportFilePrefixes,
          ),
        ).thenAnswer((_) async => null);
        final after = await syncService.syncFromDrive(contacts: contacts);
        expect(after, hasLength(2));
      },
    );

    test(
      'deduplication ignores fingerprints that were already confirmed and imported',
      () async {
        mockDriveCsv(sampleCsv);

        // First sync
        final candidates1 = await syncService.syncFromDrive(contacts: contacts);
        expect(candidates1.length, 2);

        // Mark the first candidate as imported
        await syncService.markImported([candidates1.last.fingerprint]);

        // Second sync should only have the unimported candidate
        final candidates2 = await syncService.syncFromDrive(contacts: contacts);
        expect(candidates2.length, 1);
        expect(candidates2.single.activityName, 'Dinner');
      },
    );

    test('existing user edits survive a repeat sync', () async {
      mockDriveCsv(sampleCsv);
      final first = await syncService.syncFromDrive(contacts: contacts);

      final edited = first.singleWhere((c) => c.activityName == 'Dinner')
        ..summary = 'My own title'
        ..medium = 'Phone call';
      syncService.updateCandidate(edited);

      final again = await syncService.syncFromDrive(contacts: contacts);
      final kept = again.singleWhere((c) => c.activityName == 'Dinner');
      expect(kept.summary, 'My own title');
      expect(kept.medium, 'Phone call');
    });

    test(
      'stagingQueue maintains candidates and allows updating or removing',
      () async {
        final candidate = CandidateInteraction(
          fingerprint: 'fp1',
          occurredAt: DateTime.now(),
          durationMinutes: 30,
          activityName: 'Coffee',
          summary: 'Coffee w/ Abel',
          matchedContactIds: ['c1'],
          rawComment: 'w/ Abel',
        );

        syncService.setStagingQueue([candidate]);
        await pumpUntil(() => syncService.stagingQueue.length == 1);

        // Update candidate
        candidate.summary = 'Morning Coffee w/ Abel';
        syncService.updateCandidate(candidate);
        expect(
          syncService.stagingQueue.first.summary,
          'Morning Coffee w/ Abel',
        );

        // Dismiss / remove candidate
        syncService.removeCandidates([candidate.fingerprint]);
        await pumpUntil(() => syncService.stagingQueue.isEmpty);
        expect(syncService.stagingQueue, isEmpty);
      },
    );

    test(
      'setStagingQueue replaces queued rows without touching tombstones',
      () async {
        mockDriveCsv(sampleCsv);
        final first = await syncService.syncFromDrive(contacts: contacts);
        await syncService.markImported([first.last.fingerprint]);

        syncService.setStagingQueue([]);
        await pumpUntil(() => syncService.stagingQueue.isEmpty);
        // The queue is empty but the recorded import survives.
        expect(
          await syncService.getImportedFingerprints(),
          contains(first.last.fingerprint),
        );
      },
    );

    test(
        'dismissCandidates persists fingerprints and filters them from future syncs',
        () async {
      mockDriveCsv(sampleCsv);

      // First sync
      final candidates1 = await syncService.syncFromDrive(contacts: contacts);
      expect(candidates1.length, 2);
      final dismissedFingerprint = candidates1.first.fingerprint;

      // Dismiss the first candidate
      await syncService.dismissCandidates([dismissedFingerprint]);
      expect(syncService.stagingQueue.length, 1);
      expect(
        await syncService.getDismissedFingerprints(),
        contains(dismissedFingerprint),
      );

      // Second sync should skip the dismissed candidate
      final candidates2 = await syncService.syncFromDrive(contacts: contacts);
      expect(candidates2.length, 1);
      expect(candidates2.single.activityName, 'Lunch');
    });

    test(
      'clearDismissed allows dismissed candidates to be suggested again',
      () async {
        mockDriveCsv(sampleCsv);

        final candidates1 = await syncService.syncFromDrive(contacts: contacts);
        await syncService.dismissCandidates([candidates1.first.fingerprint]);
        expect(await syncService.getDismissedFingerprints(), isNotEmpty);

        await syncService.clearDismissed();
        expect(await syncService.getDismissedFingerprints(), isEmpty);

        final candidates2 = await syncService.syncFromDrive(contacts: contacts);
        expect(candidates2.length, 2);
      },
    );

    test('commitCandidates records the created interaction syncId', () async {
      mockDriveCsv(sampleCsv);
      final candidates = await syncService.syncFromDrive(contacts: contacts);
      final saved = <Interaction>[];

      await syncService.commitCandidates(
        candidates,
        saveInteraction: (interaction) async => saved.add(interaction),
      );

      expect(saved, hasLength(2));
      expect(
        await syncService.getImportedFingerprints(),
        candidates.map((c) => c.fingerprint).toSet(),
      );
      expect(syncService.stagingQueue, isEmpty);

      final rows = await db.query(
        'candidate_interactions',
        where: 'status = ?',
        whereArgs: ['imported'],
      );
      final createdSyncIds =
          rows.map((row) => row['createdInteractionSyncId'] as String?).toSet();
      expect(
        createdSyncIds,
        saved.map((interaction) => interaction.syncId).toSet(),
      );
    });

    test('commitCandidates hides in-flight items and ignores a second call',
        () async {
      mockDriveCsv(sampleCsv);
      final candidates = await syncService.syncFromDrive(contacts: contacts);
      final saved = <Interaction>[];
      final gate = Completer<void>();

      final first = syncService.commitCandidates(
        candidates,
        saveInteraction: (interaction) async {
          await gate.future;
          saved.add(interaction);
        },
      );

      expect(syncService.stagingQueue, isEmpty);
      await syncService.syncFromDrive(contacts: contacts);
      expect(syncService.stagingQueue, isEmpty);

      await syncService.commitCandidates(
        candidates,
        saveInteraction: (interaction) async => saved.add(interaction),
      );
      gate.complete();
      await first;

      expect(saved, hasLength(2));
      expect(await syncService.getImportedFingerprints(), hasLength(2));
      expect(syncService.stagingQueue, isEmpty);
    });

    group('legacy preference migration', () {
      const stagedKey = 'stt_staged_candidates';
      const importedKey = 'stt_imported_fingerprints';
      const dismissedKey = 'stt_dismissed_fingerprints';
      const migrationKey = 'stt_candidate_db_migrated_v1';

      CandidateInteraction legacyStaged(String fingerprint, String summary) =>
          CandidateInteraction(
            fingerprint: fingerprint,
            occurredAt: DateTime.parse('2026-01-02T10:00:00Z'),
            durationMinutes: 60,
            activityName: 'Lunch',
            summary: summary,
            matchedContactIds: ['c1'],
            rawComment: 'w/ Abel',
          );

      String stagedJson(List<CandidateInteraction> candidates) =>
          jsonEncode(candidates.map((c) => c.toJson()).toList());

      test(
        'migrates staged, imported and dismissed preferences exactly once',
        () async {
          final staged = legacyStaged('fp-staged', 'Staged lunch');
          SharedPreferences.setMockInitialValues({
            stagedKey: stagedJson([staged]),
            importedKey: <String>['fp-imported-only'],
            dismissedKey: <String>['fp-dismissed-only'],
          });

          final service =
              TimeTrackerSyncService(driveService: mockDriveService);
          await service.ensureLoaded();

          // Staged candidate lands in the queue; decided fingerprints become
          // tombstones and stay out of the queue.
          expect(
            service.stagingQueue.single.fingerprint,
            'fp-staged',
          );
          expect(
            await service.getImportedFingerprints(),
            {'fp-imported-only'},
          );
          expect(
            await service.getDismissedFingerprints(),
            {'fp-dismissed-only'},
          );

          // Old keys are removed only after the DB transaction succeeded.
          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getString(stagedKey), isNull);
          expect(prefs.getStringList(importedKey) ?? [], isEmpty);
          expect(prefs.getStringList(dismissedKey) ?? [], isEmpty);
          expect(prefs.getBool(migrationKey), isTrue);

          // The second service load reads from the DB without re-importing.
          final again = TimeTrackerSyncService(driveService: mockDriveService);
          await again.ensureLoaded();
          expect(again.stagingQueue.single.fingerprint, 'fp-staged');
          final statuses = await DBHelper()
              .candidateInteractionDao
              .getKnownFingerprintStatuses();
          expect(statuses, hasLength(3));
        },
      );

      test('imported/dismissed decisions win over the staged state', () async {
        final staged = legacyStaged('fp-decided', 'Staged lunch');
        SharedPreferences.setMockInitialValues({
          stagedKey: stagedJson([staged]),
          dismissedKey: <String>['fp-decided'],
        });

        final service = TimeTrackerSyncService(driveService: mockDriveService);
        await service.ensureLoaded();

        expect(service.stagingQueue, isEmpty);
        expect(
          await service.getDismissedFingerprints(),
          {'fp-decided'},
        );
      });

      test('keeps legacy keys when the DB write fails', () async {
        final staged = legacyStaged('fp-staged', 'Staged lunch');
        SharedPreferences.setMockInitialValues({
          stagedKey: stagedJson([staged]),
          importedKey: <String>['fp-imported-only'],
        });

        // A closed database makes the migration transaction throw.
        final brokenDb = await databaseFactory.openDatabase(
          inMemoryDatabasePath,
        );
        await brokenDb.close();
        DBHelper.setDatabaseForTest(brokenDb);

        final service = TimeTrackerSyncService(driveService: mockDriveService);
        await service.ensureLoaded();

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(stagedKey), isNotNull);
        expect(prefs.getStringList(importedKey), isNotEmpty);
        expect(prefs.getBool(migrationKey), isNull);

        // Once the database works again the migration completes and the
        // legacy keys are dropped.
        final goodDb = await databaseFactory.openDatabase(
          inMemoryDatabasePath,
        );
        DBHelper.setDatabaseForTest(goodDb);
        await DBHelper().createSchemaForTest(goodDb);
        addTearDown(goodDb.close);

        final recovered =
            TimeTrackerSyncService(driveService: mockDriveService);
        await recovered.ensureLoaded();
        expect(recovered.stagingQueue.single.fingerprint, 'fp-staged');
        expect(prefs.getString(stagedKey), isNull);
        expect(prefs.getBool(migrationKey), isTrue);
      });
    });

    group('backfillImportedTitles', () {
      final crew = [
        Contact(id: 'c_noe', firstName: 'Noe'),
        Contact(id: 'c_sammy', firstName: 'Sammy', lastName: 'Ortiz'),
        Contact(id: 'c_fernando', firstName: 'Fernando', lastName: 'Perez'),
      ];

      Interaction legacy() => Interaction(
            id: 1,
            occurredAt: DateTime(2025, 9, 21),
            summary: 'Hangout - sammy fernando',
            medium: 'In Person',
            notes: 'noe sammy fernando',
            participantIds: const ['c_noe', 'c_other'],
          );

      test('fixes legacy titles once and adds missing participants', () async {
        final saved = <Interaction>[];
        Future<int> run() => syncService.backfillImportedTitles(
              contacts: crew,
              loadInteractions: () async => [
                legacy(),
                Interaction(
                  id: 2,
                  occurredAt: DateTime(2025, 9, 22),
                  summary: 'Game night',
                  medium: 'In Person',
                  notes: 'noe sammy fernando',
                ),
              ],
              saveInteraction: (i) async => saved.add(i),
            );

        expect(await run(), 1);
        expect(saved.single.id, 1);
        expect(saved.single.summary, 'Hangout - noe sammy fernando');
        expect(
          saved.single.participantIds,
          unorderedEquals(['c_noe', 'c_other', 'c_sammy', 'c_fernando']),
        );

        expect(await run(), 0);
        expect(saved, hasLength(1));
      });

      test('re-links marker imports only when participants are missing',
          () async {
        final saved = <Interaction>[];
        Interaction markerImport(int id, List<String> participants) =>
            Interaction(
              id: id,
              occurredAt: DateTime(2025, 9, 23),
              summary: 'Dinner - Boba',
              medium: 'In Person',
              notes: 'Boba w/ noe sammy',
              participantIds: participants,
            );

        final fixed = await syncService.backfillImportedTitles(
          contacts: crew,
          loadInteractions: () async => [
            markerImport(3, const ['c_noe']),
            markerImport(4, const ['c_noe', 'c_sammy']),
          ],
          saveInteraction: (i) async => saved.add(i),
        );

        expect(fixed, 1);
        expect(saved.single.id, 3);
        expect(saved.single.summary, 'Dinner - Boba');
        expect(
            saved.single.participantIds, unorderedEquals(['c_noe', 'c_sammy']));
      });

      test('waits for contacts before marking the backfill done', () async {
        final saved = <Interaction>[];
        expect(
          await syncService.backfillImportedTitles(
            contacts: const [],
            loadInteractions: () async => [legacy()],
            saveInteraction: (i) async => saved.add(i),
          ),
          0,
        );
        expect(
          await syncService.backfillImportedTitles(
            contacts: crew,
            loadInteractions: () async => [legacy()],
            saveInteraction: (i) async => saved.add(i),
          ),
          1,
        );
      });
    });

    group('v2 backfill and queue refresh', () {
      final crew = [
        Contact(id: 'c_noe', firstName: 'Noe'),
        Contact(id: 'c_sammy', firstName: 'Sammy', lastName: 'Ortiz'),
      ];

      Interaction dashImport(int id, List<String> participants) => Interaction(
            id: id,
            occurredAt: DateTime(2025, 9, 23),
            summary: 'Dinner - Boba – noe sammy',
            medium: 'In Person',
            notes: 'Boba – noe sammy',
            participantIds: participants,
          );

      test('reruns after v1, repairs missing people, runs once', () async {
        SharedPreferences.setMockInitialValues({'stt_title_backfill_v1': true});
        final saved = <Interaction>[];
        Future<int> run() => syncService.backfillImportedTitles(
              contacts: crew,
              loadInteractions: () async => [
                dashImport(1, const ['c_noe']),
                dashImport(2, const ['c_noe', 'c_sammy']),
              ],
              saveInteraction: (i) async => saved.add(i),
            );
        expect(await run(), 1);
        expect(saved.single.id, 1);
        expect(
            saved.single.participantIds, unorderedEquals(['c_noe', 'c_sammy']));
        expect(await run(), 0);
      });

      test('refreshStagedCandidates fills in missed people and persists',
          () async {
        syncService.setStagingQueue([
          CandidateInteraction(
            fingerprint: 'fp',
            occurredAt: DateTime(2025, 9, 23),
            durationMinutes: 30,
            activityName: 'Dinner',
            summary: 'My custom title',
            matchedContactIds: ['c_noe', 'manual'],
            rawComment: 'Boba – noe sammy',
          ),
        ]);
        await pumpUntil(() => syncService.stagingQueue.isNotEmpty);
        expect(await syncService.refreshStagedCandidates(contacts: crew), 1);
        final item = syncService.stagingQueue.single;
        expect(item.summary, 'My custom title');
        expect(item.matchedContactIds,
            unorderedEquals(['c_noe', 'manual', 'c_sammy']));

        final reloaded = TimeTrackerSyncService(driveService: mockDriveService);
        await reloaded.ensureLoaded();
        expect(reloaded.stagingQueue.single.matchedContactIds,
            contains('c_sammy'));
        expect(await syncService.refreshStagedCandidates(contacts: crew), 0);
      });

      test('undoes a guessed double match but keeps confirmed people',
          () async {
        final daniels = [
          Contact(id: 'dp', firstName: 'Daniel', lastName: 'Park'),
          Contact(id: 'dr', firstName: 'Daniel', lastName: 'Ruiz'),
        ];
        for (final c in daniels) {
          await DBHelper().insertContact(c);
        }
        syncService.setStagingQueue([
          CandidateInteraction(
            fingerprint: 'fp',
            occurredAt: DateTime(2025, 9, 23),
            durationMinutes: 30,
            activityName: 'Gym',
            summary: 'Gym w/ Daniel',
            matchedContactIds: ['dp', 'dr'],
            rawComment: 'w/ Daniel',
          ),
        ]);
        await pumpUntil(() => syncService.stagingQueue.isNotEmpty);

        expect(await syncService.refreshStagedCandidates(contacts: daniels), 1);
        final item = syncService.stagingQueue.single;
        expect(item.matchedContactIds, isEmpty);
        expect(item.selected, isFalse);

        await syncService.savePeople(
          item.copyWith(matchedContactIds: ['dr'], summary: 'Leg day'),
        );
        expect(await syncService.refreshStagedCandidates(contacts: daniels), 0);

        final reloaded = TimeTrackerSyncService(driveService: mockDriveService);
        await reloaded.ensureLoaded();
        expect(reloaded.stagingQueue.single.matchedContactIds, ['dr']);
        expect(reloaded.stagingQueue.single.summary, 'Leg day');
      });
    });
  });
}
