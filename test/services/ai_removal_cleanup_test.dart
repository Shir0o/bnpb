import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:bnpb/services/ai_removal_cleanup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

class _ThrowingStorage extends FlutterSecureStorage {
  const _ThrowingStorage();

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    throw StateError('secure storage unavailable');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  late Directory databasesDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final tmp = await Directory.systemTemp.createTemp('ai_cleanup_test');
    supportDir = Directory(p.join(tmp.path, 'support'));
    databasesDir = Directory(p.join(tmp.path, 'databases'));
    await supportDir.create(recursive: true);
    await databasesDir.create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(supportDir.path);
    await databaseFactory.setDatabasesPath(databasesDir.path);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    final tmp = supportDir.parent;
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// Seeds a real encrypted-style database with contact data in the
  /// databases path, so the test can prove cleanup leaves it alone.
  Future<void> seedDatabaseWithContact() async {
    final db = await databaseFactory.openDatabase(
      p.join(databasesDir.path, 'bnpb.db'),
    );
    await db.execute('CREATE TABLE contacts (id TEXT PRIMARY KEY, name TEXT)');
    await db.insert('contacts', {'id': 'c1', 'name': 'Joanna Park'});
    await db.close();
  }

  Future<int> contactRowCount() async {
    final db = await databaseFactory.openDatabase(
      p.join(databasesDir.path, 'bnpb.db'),
    );
    final rows = await db.query('contacts');
    await db.close();
    return rows.length;
  }

  test('deletes provider keys, ai.* prefs, model dir and vector index',
      () async {
    final storage = const FlutterSecureStorage();
    await storage.write(key: 'gemini_api_key_v2', value: 'gemini-secret');
    await storage.write(key: 'gemini_api_key', value: 'legacy-secret');
    await storage.write(key: 'anthropic_api_key', value: 'anthropic-secret');
    await storage.write(key: 'ai.huggingface_token', value: 'hf-secret');
    await storage.write(key: 'mcp_bearer_token', value: 'keep-me');
    await storage.write(key: 'db_encryption_key', value: 'keep-me-too');

    SharedPreferences.setMockInitialValues({
      'ai.features.enabled': true,
      'ai.features.backend': 'cloud',
      'ai.features.show_suggestions_on_save': true,
      'ai.features.scripture_ref_advancement': true,
      'ai.provider.cloud.model': 'gemini-2.5-flash',
      'ai.provider.local.model': 'gemma-3n-e2b-int4',
      'ask_page.query_history': '[]',
      'ai_recommendations_cache': 'stale',
      'legacy_gemini_purged': true,
      'app_theme_mode': 0,
      'recurring_log.preferences': '{}',
    });

    final aiModels = Directory(p.join(supportDir.path, 'ai_models'));
    await Directory(p.join(aiModels.path, 'partials')).create(recursive: true);
    await File(p.join(aiModels.path, 'gemma-3n-e2b-int4.task'))
        .writeAsString('model');
    await File(p.join(supportDir.path, 'semantic_vectors.db'))
        .writeAsString('vectors');
    await File(p.join(supportDir.path, 'semantic_vectors.db-wal'))
        .writeAsString('wal');
    // Non-AI support-dir data that must survive.
    await File(p.join(supportDir.path, '.db_key')).writeAsString('dbkey');
    final backupDir = Directory(p.join(supportDir.path, 'backups'));
    await backupDir.create();
    await File(p.join(backupDir.path, 'bnpb-backup.zip')).writeAsString('zip');

    await AiRemovalCleanupService().cleanup();

    for (final key in [
      'gemini_api_key',
      'gemini_api_key_v2',
      'anthropic_api_key',
      'ai.huggingface_token',
    ]) {
      expect(await storage.read(key: key), isNull);
    }
    // Non-AI secure-storage values survive.
    expect(await storage.read(key: 'mcp_bearer_token'), 'keep-me');
    expect(await storage.read(key: 'db_encryption_key'), 'keep-me-too');

    final prefs = await SharedPreferences.getInstance();
    final doomedPrefs = prefs.getKeys().where((key) => key.startsWith('ai.'));
    expect(
      doomedPrefs,
      isEmpty,
      reason: 'ai.* preferences must be removed',
    );
    expect(prefs.containsKey('ask_page.query_history'), isFalse);
    expect(prefs.containsKey('ai_recommendations_cache'), isFalse);
    expect(prefs.containsKey('legacy_gemini_purged'), isFalse);
    // Non-AI preferences survive.
    expect(prefs.containsKey('app_theme_mode'), isTrue);
    expect(prefs.containsKey('recurring_log.preferences'), isTrue);

    expect(aiModels.existsSync(), isFalse);
    expect(
      File(p.join(supportDir.path, 'semantic_vectors.db')).existsSync(),
      isFalse,
    );
    expect(
      File(p.join(supportDir.path, 'semantic_vectors.db-wal')).existsSync(),
      isFalse,
    );
    // Non-AI files survive.
    expect(File(p.join(supportDir.path, '.db_key')).existsSync(), isTrue);
    expect(
      File(p.join(backupDir.path, 'bnpb-backup.zip')).existsSync(),
      isTrue,
    );
  });

  test('does not delete the database or contact data', () async {
    await seedDatabaseWithContact();

    final aiModels = Directory(p.join(supportDir.path, 'ai_models'));
    await aiModels.create();
    await File(p.join(supportDir.path, 'semantic_vectors.db'))
        .writeAsString('vectors');

    await AiRemovalCleanupService().cleanup();

    expect(
      File(p.join(databasesDir.path, 'bnpb.db')).existsSync(),
      isTrue,
    );
    expect(await contactRowCount(), 1);
  });

  test('is best-effort: an unreadable remnant never throws or blocks',
      () async {
    // `semantic_vectors.db` as a directory makes the File.delete call throw;
    // the service must swallow it and still clear the rest.
    final vectorDir = Directory(
      p.join(supportDir.path, 'semantic_vectors.db'),
    );
    await vectorDir.create();
    await Directory(p.join(supportDir.path, 'ai_models')).create();

    await AiRemovalCleanupService().cleanup();

    expect(
      Directory(p.join(supportDir.path, 'ai_models')).existsSync(),
      isFalse,
    );
  });

  test('a failed sweep does not set the one-time flag', () async {
    final service = AiRemovalCleanupService(storage: const _ThrowingStorage());

    expect(await service.runIfNeeded(), isTrue);
    // The secure-storage blocker remains, so the next launch must retry.
    expect(await service.runIfNeeded(), isTrue);
  });

  test('runIfNeeded runs once, then skips until forced', () async {
    final aiModels = Directory(p.join(supportDir.path, 'ai_models'));
    await aiModels.create();
    await File(p.join(aiModels.path, 'model.task')).writeAsString('model');

    final service = AiRemovalCleanupService();

    expect(await service.runIfNeeded(), isTrue);
    expect(aiModels.existsSync(), isFalse);

    // Recreate remnants: the one-time flag skips further automatic runs...
    await aiModels.create();
    expect(await service.runIfNeeded(), isFalse);
    expect(aiModels.existsSync(), isTrue);

    // ...but an explicit purge always runs.
    await service.purge();
    expect(aiModels.existsSync(), isFalse);
  });
}
