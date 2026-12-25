import 'dart:convert';
import 'dart:io';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/services/sync_cipher.dart';
import 'package:bnpb/services/sync_coordinator.dart';
import 'package:bnpb/services/sync_crypto.dart';
import 'package:bnpb/services/sync_encryption.dart';
import 'package:bnpb/services/sync_folder.dart';
import 'package:bnpb/services/sync_key_file.dart';
import 'package:bnpb/services/sync_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/sync_crypto_fakes.dart';

const passphrase = 'a long shared sync passphrase';

void main() {
  late Directory dir;
  late Map<String, String> secure;
  late SyncService service;

  setUpAll(() => LocalSyncFolder.defaultSettleDelay = Duration.zero);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sync_service_encryption');
    secure = {};
    FlutterSecureStorage.setMockInitialValues(secure);
    SharedPreferences.setMockInitialValues({
      'sync_type': 'local',
      'sync_directory_path': dir.path,
      'sync_device_id': 'me',
    });
    service = SyncService()
      ..syncCoordinator = SyncCoordinator(DBHelper())
      ..syncEncryptionService = SyncEncryptionService(
        runCrypto: RecordingCryptoRunner().call,
        kdf: fakeKdf,
        passphraseParams: minKdfParams,
        recoveryParams: minKdfParams,
      );
  });

  tearDown(() async {
    service.resetForTest();
    await dir.delete(recursive: true);
  });

  List<String> names() =>
      dir.listSync().map((f) => p.basename(f.path)).toList()..sort();

  String delta(String id) => jsonEncode({
        'version': 2,
        'contacts': [
          {'id': id},
        ],
      });

  test(
      'sync is paused without encryption until plaintext is explicitly allowed',
      () async {
    final before = await service.refreshEncryptionState();
    expect(before!.status, SyncEncryptionStatus.off);
    expect(before.setupRequired, isTrue);
    expect(before.paused, isTrue);

    await service.allowPlaintextSync();

    final after = service.encryptionState.value!;
    expect(after.status, SyncEncryptionStatus.off);
    expect(after.plaintextOptIn, isTrue);
    expect(after.setupRequired, isFalse);
    expect(after.paused, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(SyncEncryptionService.plaintextSyncPref), isTrue);
  });

  test('turning encryption off records the plaintext opt-in only when complete',
      () async {
    await service.enableEncryption(passphrase);
    final off = await service.turnOffEncryption();
    expect(off.complete, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(SyncEncryptionService.plaintextSyncPref), isTrue);
  });

  test('turn on, encrypt existing files, then turn off again', () async {
    File(p.join(dir.path, 'phone_1_data.json')).writeAsStringSync(delta('a'));
    File(p.join(dir.path, 'phone_2_data.json')).writeAsStringSync(
      SyncCipher.encryptPayload(delta('b'), passphrase),
    );
    // A v1 passphrase from an earlier build, with the same value.
    secure['sync_passphrase'] = passphrase;

    final enabled = await service.enableEncryption(passphrase);
    expect(enabled.recoveryCode, isNotNull);
    expect(
      service.encryptionState.value?.status,
      SyncEncryptionStatus.on,
    );

    final report = await service.encryptExistingFiles();
    expect(report.complete, isTrue);
    expect(report.converted, 2);
    expect(names(), [
      SyncKeyFile.fileName,
      'phone_1_data.enc',
      'phone_2_data.enc',
    ]);
    expect(secure.containsKey('sync_passphrase'), isFalse,
        reason: 'the v1 passphrase is deleted once it has been used');

    final off = await service.turnOffEncryption();
    expect(off.complete, isTrue);
    expect(names(), ['phone_1_data.json', 'phone_2_data.json']);
    expect(secure.containsKey('sync_key_v2'), isFalse);
    expect(
      service.encryptionState.value?.status,
      SyncEncryptionStatus.off,
    );
  });

  test('turning off keeps the key when a file could not be converted',
      () async {
    await service.enableEncryption(passphrase);
    File(p.join(dir.path, 'phone_1_data.enc')).writeAsBytesSync(
      SyncFileV2.encrypt(
        utf8.encode(delta('a')),
        key: testSyncKey(4),
        stem: 'phone_1',
      ),
    );

    final report = await service.turnOffEncryption();

    expect(report.wrongKey, 1);
    expect(names(), contains(SyncKeyFile.fileName));
    expect(secure.containsKey('sync_key_v2'), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getBool(SyncEncryptionService.plaintextSyncPref) ?? false,
      isFalse,
    );
  });

  test('another device unlocks with the passphrase', () async {
    await service.enableEncryption(passphrase);
    secure.clear();
    expect(
      (await service.refreshEncryptionState())?.status,
      SyncEncryptionStatus.locked,
    );
    await expectLater(
      service.unlockEncryption(passphrase: 'not the right passphrase'),
      throwsA(isA<SyncKeyUnlockException>()),
    );
    await service.unlockEncryption(passphrase: passphrase);
    expect(
      service.encryptionState.value?.status,
      SyncEncryptionStatus.on,
    );
  });

  test('turning off on this device converts its encrypted files back first',
      () async {
    final enabled = await service.enableEncryption(passphrase);
    // Encryption was turned off elsewhere, then this device kept encrypting.
    File(p.join(dir.path, SyncKeyFile.fileName)).deleteSync();
    File(p.join(dir.path, 'me_5_data.enc')).writeAsBytesSync(
      SyncFileV2.encrypt(
        utf8.encode(delta('late')),
        key: enabled.key,
        stem: 'me_5',
      ),
    );
    expect(
      (await service.refreshEncryptionState())?.status,
      SyncEncryptionStatus.keyFileMissing,
    );

    final report = await service.forgetEncryptionOnThisDevice();

    expect(report!.converted, 1);
    expect(names(), ['me_5_data.json']);
    expect(
      service.encryptionState.value?.status,
      SyncEncryptionStatus.off,
    );
    expect(secure.containsKey('sync_key_v2'), isFalse);
  });

  File write(String name, List<int> bytes, {DateTime? modified}) {
    final file = File(p.join(dir.path, name))..writeAsBytesSync(bytes);
    if (modified != null) file.setLastModifiedSync(modified);
    return file;
  }

  /// Puts a key file for a new key in the folder, as another device would.
  Future<SyncKey> otherDeviceEnables() async {
    final saved = Map.of(secure);
    final key = (await SyncEncryptionService(
      runCrypto: RecordingCryptoRunner().call,
      kdf: fakeKdf,
      passphraseParams: minKdfParams,
      recoveryParams: minKdfParams,
    ).enable(LocalSyncFolder(dir), passphrase))
        .key;
    secure
      ..clear()
      ..addAll(saved);
    return key;
  }

  test('encrypting existing files needs the folder key file', () async {
    await service.enableEncryption(passphrase);
    File(p.join(dir.path, SyncKeyFile.fileName)).deleteSync();
    write('phone_1_data.json', utf8.encode(delta('a')));

    await expectLater(
      service.encryptExistingFiles(),
      throwsA(isA<SyncConfigurationException>()),
    );
    expect(names(), ['phone_1_data.json']);
  });

  test(
      'unlocking the folder key after a key mismatch re-encrypts the files '
      'written under the old key', () async {
    final oldKey = testSyncKey(5);
    secure['sync_key_v2'] = oldKey.toStorage();
    final folderKey = await otherDeviceEnables();
    write(
      'me_1_data.enc',
      SyncFileV2.encrypt(utf8.encode(delta('a')), key: oldKey, stem: 'me_1'),
    );
    expect(
      (await service.refreshEncryptionState())?.status,
      SyncEncryptionStatus.keyMismatch,
    );

    final report = await service.unlockEncryption(passphrase: passphrase);

    expect(report!.complete, isTrue);
    expect(report.converted, 1);
    final bytes = File(p.join(dir.path, 'me_1_data.enc')).readAsBytesSync();
    expect(SyncFileV2.peekKeyId(bytes), folderKey.keyId);
    expect(secure.containsKey('sync_keyring_v2'), isFalse,
        reason: 'the old key is dropped once none of its files are left');
    expect(service.encryptionState.value?.status, SyncEncryptionStatus.on);
  });

  test('the old key is kept while a file under it could not be converted',
      () async {
    final oldKey = testSyncKey(5);
    secure['sync_key_v2'] = oldKey.toStorage();
    await otherDeviceEnables();
    // Right keyId, but damaged.
    final damaged = SyncFileV2.encrypt(
      utf8.encode(delta('a')),
      key: oldKey,
      stem: 'me_1',
    )..last ^= 1;
    write('me_1_data.enc', damaged);
    await service.refreshEncryptionState();

    final report = await service.unlockEncryption(passphrase: passphrase);

    expect(report!.unreadable, 1);
    expect(secure['sync_keyring_v2'], contains(oldKey.keyIdHex));

    // Once the damaged file is gone, "Encrypt existing sync files" finishes
    // the job and drops the old key.
    File(p.join(dir.path, 'me_1_data.enc')).deleteSync();
    write(
      'me_2_data.enc',
      SyncFileV2.encrypt(utf8.encode(delta('b')), key: oldKey, stem: 'me_2'),
    );
    final retry = await service.encryptExistingFiles();
    expect(retry.complete, isTrue);
    expect(retry.converted, 1);
    expect(secure.containsKey('sync_keyring_v2'), isFalse);
  });

  test(
      'the v1 passphrase is kept until a complete run leaves no v1 file, '
      'and unencrypted files written later need confirmation', () async {
    final before = DateTime.now().subtract(const Duration(hours: 1));
    write(
      'phone_1_data.json',
      utf8.encode(SyncCipher.encryptPayload(delta('a'), passphrase)),
      modified: before,
    );
    secure['sync_passphrase'] = passphrase;
    await service.enableEncryption(passphrase);
    expect(secure['sync_passphrase'], passphrase);
    // A v1 file another device wrote after encryption was turned on.
    write(
      'stranger_9_data.json',
      utf8.encode(SyncCipher.encryptPayload(delta('b'), passphrase)),
      modified: DateTime.now().add(const Duration(hours: 1)),
    );

    final first = await service.encryptExistingFiles();
    expect(first.converted, 1);
    expect(first.laterFiles, 1);
    expect(first.laterDeviceIds, {'stranger'});
    expect(secure['sync_passphrase'], passphrase,
        reason: 'a v1 file is still in the folder');

    final second = await service.encryptExistingFiles(includeLaterFiles: true);
    expect(second.complete, isTrue);
    expect(names(), [
      SyncKeyFile.fileName,
      'phone_1_data.enc',
      'stranger_9_data.enc',
    ]);
    expect(secure.containsKey('sync_passphrase'), isFalse);
  });

  test(
      'later-files check ignores a raised createdAt after the key file is '
      'rewritten', () async {
    await service.enableEncryption(passphrase);
    // After a passphrase change the key file is rewritten, so its folder
    // entry time moves. Someone with write access to the folder also edits
    // the unauthenticated createdAt inside it to hide what they wrote since
    // encryption was turned on.
    final keyFile = File(p.join(dir.path, SyncKeyFile.fileName));
    final json = jsonDecode(keyFile.readAsStringSync()) as Map<String, dynamic>;
    json['createdAt'] =
        DateTime.now().toUtc().add(const Duration(hours: 10)).toIso8601String();
    keyFile.writeAsStringSync(jsonEncode(json));
    keyFile.setLastModifiedSync(
      DateTime.now().toUtc().add(const Duration(minutes: 2)),
    );
    // Planted after encryption was turned on, before the rewrite.
    write(
      'stranger_9_data.json',
      utf8.encode(delta('b')),
      modified: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    );

    final report = await service.encryptExistingFiles();

    expect(report.laterFiles, 1);
    expect(report.laterDeviceIds, {'stranger'});
    expect(report.complete, isFalse);
    expect(names(), contains('stranger_9_data.json'));
  });

  test('encrypting existing files only forgets the files it held', () async {
    await service.enableEncryption(passphrase);
    final prefs = await SharedPreferences.getInstance();
    // As after a sync under this state.
    await prefs.setString(
      'sync_encryption_marker',
      service.encryptionState.value!.marker,
    );
    await prefs.setString(
      'sync_skipped_files',
      jsonEncode({
        'phone_1_data.json': {'r': 'heldForMigration', 'f': '1:1'},
        'x_2_data.enc': {'r': 'wrongKey', 'f': '2:2'},
      }),
    );

    await service.encryptExistingFiles();

    expect(await SyncCoordinator(DBHelper()).getSkippedFiles(), {
      'x_2_data.enc': SyncSkipReason.wrongKey,
    });
  });

  test('turning off checks every file first and changes nothing if one fails',
      () async {
    final enabled = await service.enableEncryption(passphrase);
    write(
      'phone_1_data.enc',
      SyncFileV2.encrypt(
        utf8.encode(delta('a')),
        key: enabled.key,
        stem: 'phone_1',
      ),
    );
    write(
      'x_2_data.enc',
      SyncFileV2.encrypt(
        utf8.encode(delta('b')),
        key: testSyncKey(9),
        stem: 'x_2',
      ),
    );

    final report = await service.turnOffEncryption();

    expect(report.checkedOnly, isTrue);
    expect(report.wrongKey, 1);
    expect(names(), [
      SyncKeyFile.fileName,
      'phone_1_data.enc',
      'x_2_data.enc',
    ]);
  });

  test('"turn off on this device" is refused while the folder has its key',
      () async {
    await service.enableEncryption(passphrase);
    await expectLater(
      service.forgetEncryptionOnThisDevice(),
      throwsA(isA<SyncConfigurationException>()),
    );
    expect(secure.containsKey('sync_key_v2'), isTrue);
  });

  test('a new recovery code replaces the old one', () async {
    final enabled = await service.enableEncryption(passphrase);
    final code = await service.newRecoveryCode();
    expect(code, isNot(enabled.recoveryCode));

    final other = SyncEncryptionService(
      runCrypto: RecordingCryptoRunner().call,
      kdf: fakeKdf,
      passphraseParams: minKdfParams,
      recoveryParams: minKdfParams,
    );
    secure.clear();
    await expectLater(
      other.unlock(LocalSyncFolder(dir), recoveryCode: enabled.recoveryCode),
      throwsA(isA<SyncKeyUnlockException>()),
    );
    expect(
      (await other.unlock(LocalSyncFolder(dir), recoveryCode: code)).keyIdHex,
      enabled.key.keyIdHex,
    );
    expect(
      (await other.unlock(LocalSyncFolder(dir), passphrase: passphrase))
          .keyIdHex,
      enabled.key.keyIdHex,
      reason: 'the passphrase slot is kept',
    );
  });

  test('without a sync folder there is nothing to check', () async {
    SharedPreferences.setMockInitialValues({'sync_type': 'local'});
    expect(await service.refreshEncryptionState(), isNull);
  });
}
