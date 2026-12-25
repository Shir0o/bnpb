import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bnpb/services/google_drive_service.dart';
import 'package:bnpb/services/sync_coordinator.dart';
import 'package:bnpb/services/sync_crypto.dart';
import 'package:bnpb/services/sync_encryption.dart';
import 'package:bnpb/services/sync_key_file.dart';
import 'package:bnpb/services/sync_service.dart';
import 'package:crypto/crypto.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/sync_crypto_fakes.dart';

class MockGoogleDriveService extends Mock implements GoogleDriveService {}

class MockGoogleSignInAccount extends Mock implements GoogleSignInAccount {}

class MockSyncCoordinator extends Mock implements SyncCoordinator {}

class MockPathProviderPlatform extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final Directory tempDir;

  MockPathProviderPlatform(this.tempDir);

  @override
  Future<String?> getTemporaryPath() async => tempDir.path;
}

/// Stands in for the sync temp dir so fake_async can drive whole syncs:
/// real directory I/O only completes on the real event loop.
class InMemoryDirectory extends Fake implements Directory {
  InMemoryDirectory(this.path);

  @override
  final String path;

  @override
  Future<bool> exists() async => true;

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) =>
      const Stream.empty();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async => this;

  @override
  Future<Directory> create({bool recursive = false}) async => this;
}

/// Stubs or verifies an import, whatever the named arguments.
Future<SyncResult> _importChanges(MockSyncCoordinator coordinator) =>
    coordinator.importChanges(
      any(),
      fingerprints: any(named: 'fingerprints'),
      completeListing: any(named: 'completeListing'),
    );

/// Runs [body] in fake time with the sync temp dir kept in memory.
void runInFakeTime(void Function(FakeAsync async) body) {
  IOOverrides.runZoned(
    () => fakeAsync(body),
    createDirectory: InMemoryDirectory.new,
  );
}

void main() {
  late Directory tempDir;
  late MockGoogleDriveService googleDrive;
  late MockSyncCoordinator coordinator;
  late SyncService syncService;

  setUpAll(() {
    registerFallbackValue(Directory('.'));
    registerFallbackValue(File('.'));
    registerFallbackValue(DateTime.utc(2000));
  });

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('google_sync_test');
    PathProviderPlatform.instance = MockPathProviderPlatform(tempDir);
    SharedPreferences.setMockInitialValues({
      'sync_type': 'googleDrive',
      SyncEncryptionService.plaintextSyncPref: true,
    });
    FlutterSecureStorage.setMockInitialValues({});

    googleDrive = MockGoogleDriveService();
    coordinator = MockSyncCoordinator();
    syncService = SyncService()
      ..googleDriveService = googleDrive
      ..syncCoordinator = coordinator
      ..syncEncryptionService = SyncEncryptionService(
        runCrypto: RecordingCryptoRunner().call,
        kdf: fakeKdf,
        passphraseParams: minKdfParams,
        recoveryParams: minKdfParams,
      );

    final googleUser = MockGoogleSignInAccount();
    when(() => googleUser.email).thenReturn('desktop@example.com');
    when(() => googleDrive.currentUser).thenAnswer((_) async => googleUser);
    when(() => googleDrive.uploadFile(any(), any())).thenAnswer((_) async {});
    when(() => coordinator.getDeviceId()).thenAnswer((_) async => 'mac');
    when(() => coordinator.getProcessedFiles()).thenAnswer((_) async => {});
    when(() => coordinator.getSkippedFiles()).thenAnswer((_) async => {});
    when(() => coordinator.getSkippedFileRecords()).thenAnswer((_) async => {});
    when(() => coordinator.clearSkippedFiles()).thenAnswer((_) async {});
    when(() => coordinator.pruneSkippedFiles(any())).thenAnswer((_) async {});
    when(() => googleDrive.listSyncFilesNamed(any()))
        .thenAnswer((_) async => []);
    when(() => _importChanges(coordinator)).thenAnswer(
      (_) async => const SyncResult(exportedCount: 0, importedCount: 0),
    );
    when(() => coordinator.exportChanges(any())).thenAnswer(
      (_) async => const SyncResult(exportedCount: 0, importedCount: 0),
    );
  });

  tearDown(() {
    syncService.resetForTest();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'sync stays paused until encryption is on or plaintext is explicitly allowed',
    () async {
      SharedPreferences.setMockInitialValues({'sync_type': 'googleDrive'});

      await syncService.performSync(force: true);

      expect(syncService.encryptionState.value?.setupRequired, isTrue);
      verifyNever(() => _importChanges(coordinator));
      verifyNever(() => coordinator.exportChanges(any()));

      SharedPreferences.setMockInitialValues({
        'sync_type': 'googleDrive',
        SyncEncryptionService.plaintextSyncPref: true,
      });
      when(() => googleDrive.listSyncFiles()).thenAnswer((_) async => []);

      await syncService.performSync(force: true);

      verify(() => _importChanges(coordinator)).called(1);
      verify(() => coordinator.exportChanges(any())).called(1);
    },
  );

  test(
    'downloads every unprocessed remote delta file from mobile devices',
    () async {
      final remoteFiles = [
        drive.File()
          ..id = 'phone-1000'
          ..name = 'phone_1000_data.json',
        drive.File()
          ..id = 'phone-2000'
          ..name = 'phone_2000_data.json',
        drive.File()
          ..id = 'mac-3000'
          ..name = 'mac_3000_data.json',
      ];

      when(() => googleDrive.listSyncFiles())
          .thenAnswer((_) async => remoteFiles);
      final downloadedNames = <String>[];
      when(() => googleDrive.downloadFile(any(), any()))
          .thenAnswer((invocation) {
        final targetFile = invocation.positionalArguments[1] as File;
        downloadedNames.add(p.basename(targetFile.path));
        return targetFile.writeAsString('{}');
      });

      await syncService.performSync(force: true, rethrowErrors: true);

      expect(
        downloadedNames,
        ['phone_1000_data.json', 'phone_2000_data.json'],
        reason: 'sync exports are deltas, so skipping older mobile files loses '
            'changes before the latest export',
      );
    },
  );

  test(
    'manual Google Drive sync reports a setup error when signed out',
    () async {
      when(() => googleDrive.currentUser).thenAnswer((_) async => null);

      expect(
        () => syncService.performSync(force: true, rethrowErrors: true),
        throwsA(
          isA<SyncConfigurationException>().having(
            (error) => error.message,
            'message',
            contains('Sign in to Google Drive'),
          ),
        ),
      );
    },
  );

  test(
    'local sync status reports a missing folder before manual sync',
    () async {
      SharedPreferences.setMockInitialValues({
        'sync_type': 'local',
        'sync_directory_path': p.join(tempDir.path, 'missing'),
      });

      final status = await syncService.getConfigurationStatus();

      expect(status.canSync, isFalse);
      expect(status.label, 'Sync folder unavailable');
      expect(
        () => syncService.performSync(force: true, rethrowErrors: true),
        throwsA(isA<SyncConfigurationException>()),
      );
    },
  );

  group('live Google Drive sync', () {
    late int listCount;

    setUp(() {
      listCount = 0;
      when(() => googleDrive.listSyncFiles()).thenAnswer((_) async {
        listCount++;
        return [];
      });
    });

    /// Asserts the next tick happens exactly [interval] from now.
    void expectNextTickAfter(FakeAsync async, Duration interval) {
      final before = listCount;
      async.elapse(interval - const Duration(seconds: 1));
      expect(listCount, before, reason: 'ticked before $interval');
      async.elapse(const Duration(seconds: 1));
      expect(listCount, before + 1, reason: 'no tick after $interval');
    }

    test('resumed syncs right away and then every 10 seconds', () {
      runInFakeTime((async) {
        syncService.handleLifecycleState(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(listCount, 1);

        expectNextTickAfter(async, const Duration(seconds: 10));
        expectNextTickAfter(async, const Duration(seconds: 10));

        syncService.handleLifecycleState(AppLifecycleState.paused);
        async.flushMicrotasks();
      });
    });

    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ]) {
      test('${state.name} stops the loop', () {
        runInFakeTime((async) {
          syncService.handleLifecycleState(AppLifecycleState.resumed);
          async.flushMicrotasks();
          syncService.handleLifecycleState(state);
          async.elapse(const Duration(minutes: 5));

          expect(listCount, 1);
        });
      });
    }

    test('inactive keeps the loop running', () {
      runInFakeTime((async) {
        syncService.handleLifecycleState(AppLifecycleState.resumed);
        async.flushMicrotasks();
        syncService.handleLifecycleState(AppLifecycleState.inactive);
        async.flushMicrotasks();

        expectNextTickAfter(async, const Duration(seconds: 10));

        syncService.handleLifecycleState(AppLifecycleState.paused);
        async.flushMicrotasks();
      });
    });

    test('live ticks bypass the cooldown that performSync still respects', () {
      runInFakeTime((async) {
        syncService.performSync();
        async.flushMicrotasks();
        expect(listCount, 1);

        syncService.handleLifecycleState(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(listCount, 2, reason: 'the resume tick ignores the cooldown');
        expectNextTickAfter(async, const Duration(seconds: 10));

        syncService.handleLifecycleState(AppLifecycleState.paused);
        syncService.performSync();
        async.flushMicrotasks();
        expect(listCount, 3, reason: 'automatic syncs keep the cooldown');
      });
    });

    test('never starts with local folder sync', () {
      SharedPreferences.setMockInitialValues({
        'sync_type': 'local',
        'sync_directory_path': tempDir.path,
        SyncEncryptionService.plaintextSyncPref: true,
      });

      runInFakeTime((async) {
        syncService.handleLifecycleState(AppLifecycleState.resumed);
        async.elapse(const Duration(minutes: 5));
      });

      verifyNever(() => _importChanges(coordinator));
      verifyNever(() => coordinator.exportChanges(any()));
    });

    test('stops at the next tick after switching to local folder sync', () {
      runInFakeTime((async) {
        syncService.handleLifecycleState(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(listCount, 1);

        syncService.setSyncType(SyncType.local);
        async.elapse(const Duration(minutes: 5));

        expect(listCount, 1);
        verify(() => _importChanges(coordinator)).called(1);
      });
    });

    test('does nothing and never prompts for sign-in while signed out', () {
      when(() => googleDrive.currentUser).thenAnswer((_) async => null);

      runInFakeTime((async) {
        syncService.handleLifecycleState(AppLifecycleState.resumed);
        async.elapse(const Duration(seconds: 30));
        syncService.handleLifecycleState(AppLifecycleState.paused);
        async.flushMicrotasks();
      });

      verify(() => googleDrive.currentUser).called(greaterThan(1));
      expect(listCount, 0);
      verifyNever(() => googleDrive.signIn());
      verifyNever(() => googleDrive.requestDrivePermissions());
      verifyNever(() => _importChanges(coordinator));
    });

    test('skips a tick that would overlap a running sync', () {
      // Created in fake time below so its completion runs on fake microtasks.
      late Completer<List<drive.File>> slowListing;
      when(() => googleDrive.listSyncFiles()).thenAnswer((_) {
        listCount++;
        return listCount == 1 ? slowListing.future : Future.value([]);
      });

      runInFakeTime((async) {
        slowListing = Completer();
        syncService.performSync(force: true);
        async.flushMicrotasks();
        expect(listCount, 1);

        syncService.handleLifecycleState(AppLifecycleState.resumed);
        async.elapse(const Duration(seconds: 25));
        expect(listCount, 1, reason: 'ticks during a sync are skipped');

        slowListing.complete([]);
        async.flushMicrotasks();
        expect(listCount, 1, reason: 'skipped ticks are not queued');

        async.elapse(const Duration(seconds: 5));
        expect(listCount, 2);

        syncService.handleLifecycleState(AppLifecycleState.paused);
        async.flushMicrotasks();
      });
    });

    test('backs off after consecutive failures and resets after a success', () {
      var failing = true;
      when(() => googleDrive.listSyncFiles()).thenAnswer((_) async {
        listCount++;
        if (failing) throw Exception('offline');
        return [];
      });

      runInFakeTime((async) {
        syncService.handleLifecycleState(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(listCount, 1);

        for (final seconds in [20, 40, 80, 120, 120]) {
          expectNextTickAfter(async, Duration(seconds: seconds));
        }

        failing = false;
        expectNextTickAfter(async, const Duration(minutes: 2));
        expectNextTickAfter(async, const Duration(seconds: 10));
        expectNextTickAfter(async, const Duration(seconds: 10));

        syncService.handleLifecycleState(AppLifecycleState.paused);
        async.flushMicrotasks();
      });
    });

    test('onSyncComplete fires only when a tick imports something', () {
      var completions = 0;
      final subscription = syncService.onSyncComplete.listen(
        (_) => completions++,
      );

      runInFakeTime((async) {
        syncService.handleLifecycleState(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(completions, 0);

        when(() => _importChanges(coordinator)).thenAnswer(
          (_) async => const SyncResult(exportedCount: 0, importedCount: 1),
        );
        async.elapse(const Duration(seconds: 10));
        expect(completions, 1);

        syncService.handleLifecycleState(AppLifecycleState.paused);
        async.flushMicrotasks();
      });

      subscription.cancel();
    });
  });

  group('incremental Drive listing', () {
    final firstCreated = DateTime.utc(2026, 10, 15, 12);
    final secondCreated = DateTime.utc(2026, 10, 15, 12, 5);

    drive.File deltaFile(String name, DateTime createdTime) => drive.File()
      ..id = name
      ..name = name
      ..createdTime = createdTime;

    late Set<String> processed;

    setUp(() {
      processed = {};
      when(() => coordinator.getProcessedFiles())
          .thenAnswer((_) async => {...processed});
      when(() => googleDrive.downloadFile(any(), any())).thenAnswer(
        (invocation) =>
            (invocation.positionalArguments[1] as File).writeAsString('{}'),
      );
      when(() => _importChanges(coordinator)).thenAnswer((_) async {
        final dir = Directory(p.join(tempDir.path, 'google_sync'));
        final names = dir.listSync().map((f) => p.basename(f.path));
        processed.addAll(names);
        return SyncResult(exportedCount: 0, importedCount: names.length);
      });
      when(() => googleDrive.listSyncFilesCreatedSince(any()))
          .thenAnswer((_) async => []);
    });

    test('the first sync uses the full listing', () async {
      when(() => googleDrive.listSyncFiles()).thenAnswer((_) async => []);

      await syncService.performSync(force: true);

      verify(() => googleDrive.listSyncFiles()).called(1);
      verifyNever(() => googleDrive.listSyncFilesCreatedSince(any()));
    });

    test(
      'later syncs list files created since the newest seen, minus 60s',
      () async {
        when(() => googleDrive.listSyncFiles()).thenAnswer(
          (_) async => [
            deltaFile('phone_1000_data.json', firstCreated),
            deltaFile('mac_2000_data.json', secondCreated),
          ],
        );

        await syncService.performSync(force: true);
        await syncService.performSync(force: true);

        verify(() => googleDrive.listSyncFiles()).called(1);
        verify(
          () => googleDrive.listSyncFilesCreatedSince(
            secondCreated.subtract(const Duration(seconds: 60)),
          ),
        ).called(1);
      },
    );

    test('the cursor does not advance when the import fails', () async {
      when(() => googleDrive.listSyncFiles()).thenAnswer(
        (_) async => [deltaFile('phone_1000_data.json', firstCreated)],
      );
      await syncService.performSync(force: true);

      when(() => googleDrive.listSyncFilesCreatedSince(any())).thenAnswer(
        (_) async => [deltaFile('phone_2000_data.json', secondCreated)],
      );
      when(() => _importChanges(coordinator))
          .thenThrow(Exception('database locked'));
      await syncService.performSync(force: true);
      await syncService.performSync(force: true);

      verify(
        () => googleDrive.listSyncFilesCreatedSince(
          firstCreated.subtract(const Duration(seconds: 60)),
        ),
      ).called(2);
    });

    test('a delta file that was not imported is listed again', () async {
      when(() => googleDrive.listSyncFiles()).thenAnswer(
        (_) async => [
          deltaFile('phone_1000_data.json', firstCreated),
          deltaFile('phone_2000_data.json', secondCreated),
        ],
      );
      when(() => _importChanges(coordinator)).thenAnswer((_) async {
        processed.add('phone_2000_data.json');
        return const SyncResult(exportedCount: 0, importedCount: 1);
      });

      await syncService.performSync(force: true);
      await syncService.performSync(force: true);

      verify(
        () => googleDrive.listSyncFilesCreatedSince(
          firstCreated.subtract(const Duration(seconds: 60)),
        ),
      ).called(1);
    });

    test('files already processed are not downloaded again', () async {
      final file = deltaFile('phone_1000_data.json', firstCreated);
      when(() => googleDrive.listSyncFiles()).thenAnswer((_) async => [file]);
      when(() => googleDrive.listSyncFilesCreatedSince(any()))
          .thenAnswer((_) async => [file]);

      await syncService.performSync(force: true);
      await syncService.performSync(force: true);

      verify(() => googleDrive.downloadFile(any(), any())).called(1);
    });
  });

  group('sync encryption', () {
    final keyFileCreated = DateTime.utc(2026, 10, 1);
    late SyncKey folderKey;

    /// Puts a key file for [folderKey] in the mocked Drive folder.
    Future<void> addKeyFile() async {
      final fake = FakeSyncFolder();
      final service = SyncEncryptionService(
        runCrypto: RecordingCryptoRunner().call,
        kdf: fakeKdf,
        passphraseParams: minKdfParams,
        recoveryParams: minKdfParams,
      );
      FlutterSecureStorage.setMockInitialValues({});
      final result = await service.enable(fake, 'a long sync passphrase');
      folderKey = result.key;
      final bytes = fake.bytesOf(SyncKeyFile.fileName);
      when(() => googleDrive.listSyncFilesNamed(any())).thenAnswer(
        (_) async => [
          drive.File()
            ..id = 'key-file'
            ..name = SyncKeyFile.fileName
            ..createdTime = keyFileCreated,
        ],
      );
      when(() => googleDrive.downloadFileBytes('key-file'))
          .thenAnswer((_) async => bytes);
    }

    setUp(() {
      when(() => googleDrive.listSyncFiles()).thenAnswer((_) async => []);
      when(() => googleDrive.listSyncFilesCreatedSince(any()))
          .thenAnswer((_) async => []);
    });

    test('a key file without a key on this device pauses import and export',
        () async {
      await addKeyFile();
      FlutterSecureStorage.setMockInitialValues({});

      await syncService.performSync(force: true);

      expect(
        syncService.encryptionState.value?.status,
        SyncEncryptionStatus.locked,
      );
      verifyNever(() => _importChanges(coordinator));
      verifyNever(() => coordinator.exportChanges(any()));
    });

    test('a keyId mismatch stops sync', () async {
      await addKeyFile();
      FlutterSecureStorage.setMockInitialValues({
        'sync_key_v2': testSyncKey(9).toStorage(),
      });

      await syncService.performSync(force: true);

      expect(
        syncService.encryptionState.value?.status,
        SyncEncryptionStatus.keyMismatch,
      );
      verifyNever(() => _importChanges(coordinator));
      verifyNever(() => coordinator.exportChanges(any()));
    });

    test('with the matching key the coordinator encrypts', () async {
      await addKeyFile();
      FlutterSecureStorage.setMockInitialValues({
        'sync_key_v2': folderKey.toStorage(),
      });

      await syncService.performSync(force: true);

      expect(
        syncService.encryptionState.value?.status,
        SyncEncryptionStatus.on,
      );
      final keys = verify(() => coordinator.syncKey = captureAny()).captured;
      expect((keys.last as SyncKey).keyIdHex, folderKey.keyIdHex);
      verify(() => _importChanges(coordinator)).called(1);
      verify(() => coordinator.exportChanges(any())).called(1);
    });

    test('the first sync after upgrading ignores the Drive cursor once',
        () async {
      // A cursor saved by an older build, which never listed .enc files.
      final cursorKey = 'google_drive_sync_cursor_'
          '${sha256.convert(utf8.encode('desktop@example.com'))}';
      SharedPreferences.setMockInitialValues({
        'sync_type': 'googleDrive',
        SyncEncryptionService.plaintextSyncPref: true,
        cursorKey: DateTime.utc(2026, 11).toIso8601String(),
      });

      await syncService.performSync(force: true);
      await syncService.performSync(force: true);

      verify(() => googleDrive.listSyncFiles()).called(1);
      verify(() => googleDrive.listSyncFilesCreatedSince(any())).called(1);
    });

    test('a change of encryption state lists the whole folder again', () async {
      final cursorKey = 'google_drive_sync_cursor_'
          '${sha256.convert(utf8.encode('desktop@example.com'))}';
      SharedPreferences.setMockInitialValues({
        'sync_type': 'googleDrive',
        'sync_encryption_marker': const SyncEncryptionState(
          SyncEncryptionStatus.off,
          plaintextOptIn: true,
        ).marker,
        SyncEncryptionService.plaintextSyncPref: true,
        cursorKey: DateTime.utc(2026, 11).toIso8601String(),
      });
      await syncService.performSync(force: true);
      verifyNever(() => googleDrive.listSyncFiles());
      verifyNever(() => coordinator.clearSkippedFiles());

      await addKeyFile();
      FlutterSecureStorage.setMockInitialValues({
        'sync_key_v2': folderKey.toStorage(),
      });
      await syncService.performSync(force: true);

      verify(() => googleDrive.listSyncFiles()).called(1);
      verify(() => coordinator.clearSkippedFiles()).called(1);
    });

    test('skipped files are not downloaded again and do not hold the cursor',
        () async {
      final held = drive.File()
        ..id = 'held'
        ..name = 'phone_1000_data.json'
        ..size = '2'
        ..createdTime = DateTime.utc(2026, 10, 15, 12)
        ..modifiedTime = DateTime.utc(2026, 10, 15, 12);
      final newer = drive.File()
        ..id = 'newer'
        ..name = 'phone_2000_data.enc'
        ..createdTime = DateTime.utc(2026, 10, 15, 13);
      when(() => googleDrive.listSyncFiles())
          .thenAnswer((_) async => [held, newer]);
      when(() => googleDrive.downloadFile(any(), any())).thenAnswer(
        (invocation) =>
            (invocation.positionalArguments[1] as File).writeAsString('{}'),
      );
      final skipped = <String, SyncSkippedFile>{};
      final processed = <String>{};
      when(() => coordinator.getSkippedFileRecords())
          .thenAnswer((_) async => {...skipped});
      when(() => coordinator.getProcessedFiles())
          .thenAnswer((_) async => {...processed});
      when(() => _importChanges(coordinator)).thenAnswer((invocation) async {
        final fingerprints =
            invocation.namedArguments[#fingerprints] as Map<String, String>;
        skipped['phone_1000_data.json'] = SyncSkippedFile(
          SyncSkipReason.heldForMigration,
          fingerprints['phone_1000_data.json'],
        );
        processed.add('phone_2000');
        return const SyncResult(exportedCount: 0, importedCount: 1);
      });

      await syncService.performSync(force: true);
      when(() => googleDrive.listSyncFilesCreatedSince(any()))
          .thenAnswer((_) async => [held, newer]);
      await syncService.performSync(force: true);

      verify(() => googleDrive.downloadFile('held', any())).called(1);
      verify(() => googleDrive.downloadFile('newer', any())).called(1);
      verify(
        () => googleDrive.listSyncFilesCreatedSince(
          newer.createdTime!.subtract(const Duration(seconds: 60)),
        ),
      ).called(1);
    });

    test('a skipped file that changed on Drive is downloaded again', () async {
      drive.File remote(String size, DateTime modified) => drive.File()
        ..id = 'damaged'
        ..name = 'phone_1000_data.enc'
        ..size = size
        ..createdTime = DateTime.utc(2026, 10, 15, 12)
        ..modifiedTime = modified;
      final first = remote('10', DateTime.utc(2026, 10, 15, 12));
      final skipped = <String, SyncSkippedFile>{};
      when(() => coordinator.getSkippedFileRecords())
          .thenAnswer((_) async => {...skipped});
      when(() => googleDrive.listSyncFiles()).thenAnswer((_) async => [first]);
      when(() => googleDrive.downloadFile(any(), any())).thenAnswer(
        (invocation) =>
            (invocation.positionalArguments[1] as File).writeAsString('x'),
      );
      when(() => _importChanges(coordinator)).thenAnswer((invocation) async {
        final fingerprints =
            invocation.namedArguments[#fingerprints] as Map<String, String>;
        skipped['phone_1000_data.enc'] = SyncSkippedFile(
          SyncSkipReason.unreadable,
          fingerprints['phone_1000_data.enc'],
        );
        return const SyncResult(exportedCount: 0, importedCount: 0);
      });

      await syncService.performSync(force: true);
      when(() => googleDrive.listSyncFilesCreatedSince(any()))
          .thenAnswer((_) async => [first]);
      await syncService.performSync(force: true);
      verify(() => googleDrive.downloadFile('damaged', any())).called(1);

      final changed = remote('20', DateTime.utc(2026, 10, 15, 14));
      when(() => googleDrive.listSyncFilesCreatedSince(any()))
          .thenAnswer((_) async => [changed]);
      await syncService.performSync(force: true);
      verify(() => googleDrive.downloadFile('damaged', any())).called(1);
    });

    test(
        'the encryption state is only recorded after a successful sync, '
        'so a failed sync lists the whole folder again', () async {
      final cursorKey = 'google_drive_sync_cursor_'
          '${sha256.convert(utf8.encode('desktop@example.com'))}';
      SharedPreferences.setMockInitialValues({
        'sync_type': 'googleDrive',
        'sync_encryption_marker':
            const SyncEncryptionState(SyncEncryptionStatus.off).marker,
        cursorKey: DateTime.utc(2026, 11).toIso8601String(),
      });
      await addKeyFile();
      FlutterSecureStorage.setMockInitialValues({
        'sync_key_v2': folderKey.toStorage(),
      });
      when(() => googleDrive.listSyncFiles())
          .thenThrow(Exception('network down'));
      await syncService.performSync(force: true);

      when(() => googleDrive.listSyncFiles()).thenAnswer((_) async => []);
      await syncService.performSync(force: true);
      verify(() => googleDrive.listSyncFiles()).called(2);
      verifyNever(() => googleDrive.listSyncFilesCreatedSince(any()));

      await syncService.performSync(force: true);
      verify(() => googleDrive.listSyncFilesCreatedSince(any())).called(1);
    });

    test(
        'files an interrupted sync left in the temp folder are neither '
        'imported nor uploaded; only this export is uploaded', () async {
      final leftover = Directory(p.join(tempDir.path, 'google_sync'))
        ..createSync();
      File(p.join(leftover.path, 'mac_1_data.json')).writeAsStringSync('{}');
      File(p.join(leftover.path, 'phone_1_data.json')).writeAsStringSync('{}');
      when(() => googleDrive.listSyncFiles()).thenAnswer((_) async => []);
      List<String>? seenByImport;
      when(() => _importChanges(coordinator)).thenAnswer((invocation) async {
        final dir = invocation.positionalArguments.first as Directory;
        seenByImport = dir.listSync().map((f) => p.basename(f.path)).toList();
        return const SyncResult(exportedCount: 0, importedCount: 0);
      });
      when(() => coordinator.exportChanges(any())).thenAnswer(
        (invocation) async {
          final dir = invocation.positionalArguments.first as Directory;
          File(p.join(dir.path, 'mac_2_data.json')).writeAsStringSync('{}');
          return const SyncResult(
            exportedCount: 1,
            importedCount: 0,
            exportedFileName: 'mac_2_data.json',
          );
        },
      );

      await syncService.performSync(force: true);

      expect(seenByImport, isEmpty);
      final uploaded = verify(
        () => googleDrive.uploadFile(any(), captureAny()),
      ).captured;
      expect(uploaded, ['mac_2_data.json']);
    });

    test('skipped-file counts are grouped by reason', () async {
      when(() => coordinator.getSkippedFiles()).thenAnswer(
        (_) async => {
          'a_1_data.json': SyncSkipReason.heldForMigration,
          'a_2_data.json': SyncSkipReason.heldForMigration,
          'b_1_data.enc': SyncSkipReason.wrongKey,
        },
      );
      expect(await syncService.getSkippedFileCounts(), {
        SyncSkipReason.heldForMigration: 2,
        SyncSkipReason.wrongKey: 1,
      });
    });
  });
}
