import 'dart:convert';
import 'dart:io';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/services/security_service.dart';
import 'package:bnpb/services/sync_coordinator.dart';
import 'package:bnpb/services/sync_encryption.dart';
import 'package:bnpb/services/sync_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/sync_crypto_fakes.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => p.join(root, 'support');

  @override
  Future<String?> getApplicationDocumentsPath() async => p.join(root, 'docs');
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
    for (final dir in ['support', 'docs', 'databases', 'sync']) {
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
}
