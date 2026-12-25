import 'dart:convert';
import 'dart:io';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/services/google_drive_service.dart';
import 'package:bnpb/services/security_service.dart';
import 'package:bnpb/services/sync_coordinator.dart';
import 'package:bnpb/services/sync_encryption.dart';
import 'package:bnpb/services/sync_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/sync_crypto_fakes.dart';

class MockGoogleDriveService extends Mock implements GoogleDriveService {}

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => p.join(root, 'support');

  @override
  Future<String?> getApplicationDocumentsPath() async => p.join(root, 'docs');

  @override
  Future<String?> getTemporaryPath() async => p.join(root, 'temp');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory syncDir;
  late Map<String, String> secure;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    root = await Directory.systemTemp.createTemp('purge_test');
    for (final dir in ['support', 'docs', 'databases', 'sync', 'temp']) {
      await Directory(p.join(root.path, dir)).create();
    }
    syncDir = Directory(p.join(root.path, 'sync'));
    PathProviderPlatform.instance = _FakePathProvider(root.path);
    await databaseFactory.setDatabasesPath(p.join(root.path, 'databases'));
    // SecurityService uses sqflite_sqlcipher's own channel.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.davidmartos96.sqflite_sqlcipher'),
      (call) async => call.method == 'getDatabasesPath'
          ? p.join(root.path, 'databases')
          : null,
    );
    secure = {
      'sync_key_v2': testSyncKey().toStorage(),
      'sync_keyring_v2': jsonEncode([testSyncKey(2).toStorage()]),
      'sync_passphrase': 'an earlier sync passphrase',
      'lock_passcode_failures': '3',
      'lock_passcode_lockout_until': '2099-01-01T00:00:00.000Z',
    };
    FlutterSecureStorage.setMockInitialValues(secure);
    SharedPreferences.setMockInitialValues({
      'sync_directory_path': syncDir.path,
      'sync_type': 'local',
      'sync_encryption_key_id': testSyncKey().keyIdHex,
      'sync_encryption_marker': 'on:${testSyncKey().keyIdHex}',
      'sync_skipped_files': '{"a_1_data.json":"heldForMigration"}',
      'sync_encryption_key_since': '2026-01-01T00:00:00.000Z',
    });
  });

  tearDown(() async {
    GoogleDriveService.resetTestOverride();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('purge removes local sync key material and wipes sync files', () async {
    final doomed = [
      'a_1_data.json',
      'a_1_data.json.tmp',
      'a_2_data.enc',
      'a_3_data.enc.tmp',
    ];
    for (final name in [...doomed, 'bnpb-sync-key.json', 'notes.txt']) {
      await File(p.join(syncDir.path, name)).writeAsString('content');
    }

    await SecurityService().secureDeleteAllData();

    expect(secure.containsKey('sync_key_v2'), isFalse);
    expect(secure.containsKey('sync_keyring_v2'), isFalse);
    expect(secure.containsKey('sync_passphrase'), isFalse);
    expect(secure.containsKey('lock_passcode_failures'), isFalse);
    expect(secure.containsKey('lock_passcode_lockout_until'), isFalse);
    final left = syncDir.listSync().map((f) => p.basename(f.path)).toSet();
    expect(left.intersection(doomed.toSet()), isEmpty);
    // The shared key file is wrapped and other devices still use it; files
    // that aren't BNPB's are never touched.
    expect(left, containsAll(['bnpb-sync-key.json', 'notes.txt']));

    final prefs = await SharedPreferences.getInstance();
    for (final key in [
      'sync_encryption_key_id',
      'sync_encryption_marker',
      'sync_skipped_files',
      'sync_encryption_key_since',
      'sync_directory_path',
    ]) {
      expect(prefs.containsKey(key), isFalse, reason: key);
    }
  });

  test('purge clears leftover preference metadata and temp artifacts',
      () async {
    SharedPreferences.setMockInitialValues({
      'app_font_size': '15.0',
      'app_theme_mode': '1',
      'recurring_log.preferences': '{"a":{}}',
      'review.stageSuggestions.dismissed': '["c1:Second contact"]',
      'analytics.insights.dismissed': '["i1"]',
      'google_drive_sync_cursor_user': '2026-01-01T00:00:00.000Z',
    });
    final tempDir = Directory(p.join(root.path, 'temp'));
    final exportDir = Directory(p.join(tempDir.path, 'bnpb_export_1_ab'));
    await exportDir.create(recursive: true);
    await File(p.join(exportDir.path, 'contacts_export.csv'))
        .writeAsString('Alice');
    await File(p.join(tempDir.path, 'contacts_export_legacy.csv'))
        .writeAsString('Alice');
    final syncTemp = Directory(p.join(tempDir.path, 'google_sync'));
    await syncTemp.create();
    await File(p.join(syncTemp.path, 'a_1_data.json')).writeAsString('Alice');
    final unrelated = File(p.join(tempDir.path, 'unrelated.txt'));
    await unrelated.writeAsString('keep');

    final complete = await SecurityService().secureDeleteAllData();

    expect(complete, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
    expect(await exportDir.exists(), isFalse);
    expect(
      await File(p.join(tempDir.path, 'contacts_export_legacy.csv')).exists(),
      isFalse,
    );
    expect(await syncTemp.exists(), isFalse);
    expect(await unrelated.exists(), isTrue);
  });

  test('purge is not complete while the AI connector may hold a copy',
      () async {
    // Requests fail under the test binding, as when the connector is offline.
    secure['connector_url'] = 'https://bnpb.example.com';
    secure['connector_sync_token'] = 'test-sync-token-0123456789-0123456789';

    expect(await SecurityService().secureDeleteAllData(), isFalse);

    // Kept, so purging again can still erase the published copy.
    expect(secure.containsKey('connector_url'), isTrue);
    expect(secure.containsKey('connector_sync_token'), isTrue);
    expect(secure.containsKey('sync_key_v2'), isFalse);
  });

  test('purge also drops the sync key and state held in memory', () async {
    final sync = SyncService()
      ..syncCoordinator = (SyncCoordinator(DBHelper())
        ..syncKey = testSyncKey()
        ..retiredKeys = [testSyncKey(2)]);
    sync.encryptionState.value = SyncEncryptionState(
      SyncEncryptionStatus.on,
      key: testSyncKey(),
    );

    await SecurityService().secureDeleteAllData();

    expect(sync.encryptionState.value, isNull);
  });

  test('remote purge deletes Drive sync files and signs out', () async {
    final drive = MockGoogleDriveService();
    when(() => drive.deleteSyncFolderFiles()).thenAnswer((_) async => 3);
    when(() => drive.signOut()).thenAnswer((_) async {});
    GoogleDriveService.overrideForTest(drive);

    final complete = await SecurityService().secureDeleteAllData(
      deleteRemoteSync: true,
    );

    expect(complete, isTrue);
    verify(() => drive.deleteSyncFolderFiles()).called(1);
    verify(() => drive.signOut()).called(1);
    expect(secure.containsKey('sync_key_v2'), isFalse);
  });

  test('remote purge failure reports incomplete but still wipes local data',
      () async {
    final drive = MockGoogleDriveService();
    when(() => drive.deleteSyncFolderFiles())
        .thenThrow(Exception('Drive offline'));
    when(() => drive.signOut()).thenAnswer((_) async {});
    GoogleDriveService.overrideForTest(drive);

    final complete = await SecurityService().secureDeleteAllData(
      deleteRemoteSync: true,
    );

    expect(complete, isFalse);
    expect(secure.containsKey('sync_key_v2'), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('sync_directory_path'), isFalse);
  });
}
