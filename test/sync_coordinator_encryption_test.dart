import 'dart:convert';
import 'dart:io';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/services/sync_cipher.dart';
import 'package:bnpb/services/sync_coordinator.dart';
import 'package:bnpb/services/sync_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/sync_crypto_fakes.dart';

const v1Passphrase = 'an earlier sync passphrase';

void main() {
  late Directory tempDir;
  late Directory syncDir;
  late Database db;
  late DBHelper dbHelper;
  late RecordingCryptoRunner runner;
  final key = testSyncKey(1);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sync_encryption');
    syncDir = Directory(p.join(tempDir.path, 'shared'))..createSync();
    dbHelper = DBHelper();
    db = await databaseFactory.openDatabase(p.join(tempDir.path, 'me.db'));
    await dbHelper.createSchemaForTest(db);
    DBHelper.setDatabaseForTest(db);
    SharedPreferences.setMockInitialValues({'sync_device_id': 'me'});
    runner = RecordingCryptoRunner();
  });

  tearDown(() async {
    await db.close();
    await tempDir.delete(recursive: true);
  });

  SyncCoordinator coordinator({SyncKey? syncKey, String? passphrase}) =>
      SyncCoordinator(
        dbHelper,
        syncKey: syncKey,
        syncPassphrase: passphrase,
        runCrypto: runner.call,
      );

  String delta(String contactId) => jsonEncode({
        'version': 2,
        'deviceId': 'other',
        'timestamp': DateTime.utc(2026).toIso8601String(),
        'contacts': [
          Contact(
            id: contactId,
            firstName: 'Remote',
            lastName: contactId,
            updatedAt: DateTime.utc(2026),
          ).toMap(),
        ],
      });

  void writePlaintext(String stem, String contactId) =>
      File(p.join(syncDir.path, '${stem}_data.json'))
          .writeAsStringSync(delta(contactId));

  void writeV1(String stem, String contactId) =>
      File(p.join(syncDir.path, '${stem}_data.json')).writeAsStringSync(
        SyncCipher.encryptPayload(delta(contactId), v1Passphrase),
      );

  void writeV2(String stem, String contactId, {SyncKey? withKey}) =>
      File(p.join(syncDir.path, '${stem}_data.enc')).writeAsBytesSync(
        SyncFileV2.encrypt(
          utf8.encode(delta(contactId)),
          key: withKey ?? key,
          stem: stem,
        ),
      );

  Future<Set<String>> contactIds() async =>
      (await dbHelper.getContacts()).map((c) => c.id).toSet();

  group('import matrix', () {
    setUp(() {
      writePlaintext('other_1000', 'plain');
      writeV1('other_1001', 'v1');
      writeV2('other_1002', 'v2');
    });

    test('no key: plaintext imports, encrypted files stay unprocessed',
        () async {
      final c = coordinator();
      final result = await c.importChanges(syncDir);
      expect(result.importedCount, 1);
      expect(await contactIds(), {'plain'});
      expect(await c.getProcessedFiles(), {'other_1000'});
      expect(await c.getSkippedFiles(), {
        'other_1001_data.json': SyncSkipReason.locked,
        'other_1002_data.enc': SyncSkipReason.locked,
      });
    });

    test('v1 passphrase only: plaintext and v1 import, v2 stays', () async {
      final c = coordinator(passphrase: v1Passphrase);
      await c.importChanges(syncDir);
      expect(await contactIds(), {'plain', 'v1'});
      expect(await c.getSkippedFiles(), {
        'other_1002_data.enc': SyncSkipReason.locked,
      });
      expect(runner.calls, 1, reason: 'v1 decrypts off the UI isolate');
    });

    test('wrong v1 passphrase: the v1 file is unreadable, not processed',
        () async {
      final c = coordinator(passphrase: 'not the earlier passphrase');
      await c.importChanges(syncDir);
      expect(await c.getProcessedFiles(), {'other_1000'});
      expect(
        (await c.getSkippedFiles())['other_1001_data.json'],
        SyncSkipReason.unreadable,
      );
    });

    test('sync key: v2 imports; plaintext and v1 are held (strict)', () async {
      final c = coordinator(syncKey: key);
      final result = await c.importChanges(syncDir);
      expect(result.importedCount, 1);
      expect(await contactIds(), {'v2'});
      expect(await c.getProcessedFiles(), {'other_1002'});
      expect(await c.getSkippedFiles(), {
        'other_1000_data.json': SyncSkipReason.heldForMigration,
        'other_1001_data.json': SyncSkipReason.heldForMigration,
      });
      expect(runner.calls, 1, reason: 'v2 decrypts through the runner');
    });

    test('a different sync key: nothing imports, v2 is the wrong key',
        () async {
      final c = coordinator(syncKey: testSyncKey(2));
      await c.importChanges(syncDir);
      expect(await contactIds(), isEmpty);
      expect(await c.getProcessedFiles(), isEmpty);
      expect(
        (await c.getSkippedFiles())['other_1002_data.enc'],
        SyncSkipReason.wrongKey,
      );
      expect(runner.calls, 0, reason: 'the keyId is checked before decrypting');
    });

    test('same keyId but wrong DEK: v2 is unreadable', () async {
      final c = coordinator(syncKey: SyncKey(key.keyId, testSyncKey(3).dek));
      await c.importChanges(syncDir);
      expect(await c.getProcessedFiles(), isEmpty);
      expect(
        (await c.getSkippedFiles())['other_1002_data.enc'],
        SyncSkipReason.unreadable,
      );
    });
  });

  test('a newer format version needs a newer app', () async {
    final sealed = SyncFileV2.encrypt(
      utf8.encode(delta('future')),
      key: key,
      stem: 'other_1',
    )..[4] = 0x03;
    File(p.join(syncDir.path, 'other_1_data.enc')).writeAsBytesSync(sealed);
    final c = coordinator(syncKey: key);
    await c.importChanges(syncDir);
    expect(await c.getSkippedFiles(), {
      'other_1_data.enc': SyncSkipReason.needsNewerApp,
    });
  });

  test('a renamed v2 file does not import', () async {
    writeV2('other_1', 'renamed');
    File(p.join(syncDir.path, 'other_1_data.enc'))
        .renameSync(p.join(syncDir.path, 'other_2_data.enc'));
    final c = coordinator(syncKey: key);
    await c.importChanges(syncDir);
    expect(await contactIds(), isEmpty);
    expect(
      (await c.getSkippedFiles())['other_2_data.enc'],
      SyncSkipReason.unreadable,
    );
  });

  test('skipped files are not retried until cleared', () async {
    writeV2('other_1', 'later');
    final locked = coordinator();
    await locked.importChanges(syncDir);
    expect(await contactIds(), isEmpty);

    final unlocked = coordinator(syncKey: key);
    await unlocked.importChanges(syncDir);
    expect(await contactIds(), isEmpty, reason: 'still skipped');

    await unlocked.clearSkippedFiles();
    await unlocked.importChanges(syncDir);
    expect(await contactIds(), {'later'});
  });

  test(
      'an unreadable file is read again once it changes '
      '(e.g. a cloud folder finished syncing it)', () async {
    final file = File(p.join(syncDir.path, 'other_1_data.json'))
      ..writeAsStringSync('{"version":2,"contacts":[{"id"');
    final c = coordinator();
    await c.importChanges(syncDir);
    expect(
      (await c.getSkippedFiles())['other_1_data.json'],
      SyncSkipReason.unreadable,
    );
    // Unchanged: not read again.
    await c.importChanges(syncDir);
    expect(await contactIds(), isEmpty);

    file.writeAsStringSync(delta('complete'));
    file.setLastModifiedSync(DateTime.now().add(const Duration(seconds: 5)));
    final result = await c.importChanges(syncDir);
    expect(result.importedCount, 1);
    expect(await contactIds(), {'complete'});
    expect(await c.getSkippedFiles(), isEmpty);
  });

  test('a file that failed authentication is retried when it changes',
      () async {
    final wrongDek = SyncKey(key.keyId, testSyncKey(9).dek);
    writeV2('other_1', 'tampered', withKey: wrongDek);
    final c = coordinator(syncKey: key);
    await c.importChanges(syncDir);
    expect(
      (await c.getSkippedFiles())['other_1_data.enc'],
      SyncSkipReason.unreadable,
    );
    writeV2('other_1', 'fixed');
    File(p.join(syncDir.path, 'other_1_data.enc'))
        .setLastModifiedSync(DateTime.now().add(const Duration(seconds: 5)));
    await c.importChanges(syncDir);
    expect(await contactIds(), {'fixed'});
  });

  test('skip records for files no longer in the folder are dropped', () async {
    writeV2('other_1', 'gone');
    final c = coordinator();
    await c.importChanges(syncDir);
    expect(await c.getSkippedFiles(), hasLength(1));
    File(p.join(syncDir.path, 'other_1_data.enc')).deleteSync();
    await c.importChanges(syncDir);
    expect(await c.getSkippedFiles(), isEmpty);
  });

  test('files under a retired key still import; new files use the new key',
      () async {
    final oldKey = testSyncKey(4);
    writeV2('other_1', 'old-key', withKey: oldKey);
    final c = coordinator(syncKey: key)..retiredKeys = [oldKey];
    await c.importChanges(syncDir);
    expect(await contactIds(), {'old-key'});

    await dbHelper.insertContact(
      Contact(id: 'local', firstName: 'Local', lastName: 'Change'),
    );
    final exported = await c.exportChanges(syncDir);
    final bytes = File(p.join(syncDir.path, exported.exportedFileName!))
        .readAsBytesSync();
    expect(SyncFileV2.peekKeyId(bytes), key.keyId);
  });

  test('rewinding the export cursor only moves it back', () async {
    SharedPreferences.setMockInitialValues({
      'sync_last_export_time': '2026-06-01T00:00:00.000Z',
    });
    await SyncCoordinator.rewindExportCursor(DateTime.utc(2026, 7));
    final prefs = await SharedPreferences.getInstance();
    expect(
        prefs.getString('sync_last_export_time'), '2026-06-01T00:00:00.000Z');
    await SyncCoordinator.rewindExportCursor(DateTime.utc(2026, 3));
    expect(
        prefs.getString('sync_last_export_time'), '2026-03-01T00:00:00.000Z');
    await SyncCoordinator.rewindExportCursor(null);
    expect(prefs.getString('sync_last_export_time'), isNull);
  });

  group('stem dedupe', () {
    test('a .json delta already imported is not imported again as .enc',
        () async {
      writePlaintext('other_1', 'once');
      await coordinator().importChanges(syncDir);
      writeV2('other_1', 'once-again');
      final result = await coordinator(syncKey: key).importChanges(syncDir);
      expect(result.importedCount, 0);
      expect(await contactIds(), {'once'});
    });

    test('processed names recorded by older builds count too', () async {
      SharedPreferences.setMockInitialValues({
        'sync_device_id': 'me',
        'sync_processed_files': ['other_1_data.json'],
      });
      writeV2('other_1', 'dup');
      final result = await coordinator(syncKey: key).importChanges(syncDir);
      expect(result.importedCount, 0);
    });

    test('a held .json is cleared once its .enc copy imports', () async {
      writePlaintext('other_1', 'held');
      final c = coordinator(syncKey: key);
      await c.importChanges(syncDir);
      expect(await c.getSkippedFiles(), hasLength(1));

      writeV2('other_1', 'held');
      await c.importChanges(syncDir);
      expect(await contactIds(), {'held'});
      expect(await c.getSkippedFiles(), isEmpty);
    });
  });

  group('export', () {
    Future<void> addLocalContact() => dbHelper.insertContact(
          Contact(id: 'local', firstName: 'Secret', lastName: 'Person'),
        );

    test('with a sync key writes a v2 .enc file with no plaintext', () async {
      await addLocalContact();
      final result = await coordinator(syncKey: key).exportChanges(syncDir);
      expect(result.exportedCount, greaterThanOrEqualTo(1));
      expect(runner.calls, 1);

      final files = syncDir.listSync().whereType<File>().toList();
      expect(files, hasLength(1));
      final name = p.basename(files.single.path);
      expect(name, matches(RegExp(r'^me_\d+_data\.enc$')));
      final bytes = files.single.readAsBytesSync();
      expect(SyncFileV2.hasMagic(bytes), isTrue);
      final text = latin1.decode(bytes, allowInvalid: true);
      expect(text, isNot(contains('Secret')));
      expect(text, isNot(contains('contacts')));

      final plain = SyncFileV2.decrypt(
        bytes,
        key: key,
        stem: SyncCoordinator.deltaStem(name)!,
      );
      final json = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
      expect((json['contacts'] as List).single['firstName'], 'Secret');
    });

    test('with only a v1 passphrase still writes v1, off the UI isolate',
        () async {
      await addLocalContact();
      await coordinator(passphrase: v1Passphrase).exportChanges(syncDir);
      expect(runner.calls, 1);
      final file = syncDir.listSync().whereType<File>().single;
      expect(file.path, endsWith('_data.json'));
      final envelope = jsonDecode(file.readAsStringSync());
      expect(SyncCipher.isEncryptedEnvelope(envelope), isTrue);
    });

    test('without a key writes plaintext as before', () async {
      await addLocalContact();
      await coordinator().exportChanges(syncDir);
      expect(runner.calls, 0);
      final file = syncDir.listSync().whereType<File>().single;
      expect(file.readAsStringSync(), contains('Secret'));
    });
  });

  test('delta name helpers handle .json and .enc', () {
    expect(SyncCoordinator.deltaStem('a_1_data.json'), 'a_1');
    expect(SyncCoordinator.deltaStem('a_1_data.enc'), 'a_1');
    expect(SyncCoordinator.deltaStem('bnpb-sync-key.json'), isNull);
    expect(SyncCoordinator.deltaTimestamp('dev_123_data.enc'), 123);
    expect(SyncCoordinator.deltaTimestamp('dev_456_data.json'), 456);
  });
}
