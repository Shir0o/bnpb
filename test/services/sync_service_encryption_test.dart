import 'dart:convert';
import 'dart:io';

import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/services/sync_cipher.dart';
import 'package:bnpb/services/sync_coordinator.dart';
import 'package:bnpb/services/sync_crypto.dart';
import 'package:bnpb/services/sync_encryption.dart';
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

  test('without a sync folder there is nothing to check', () async {
    SharedPreferences.setMockInitialValues({'sync_type': 'local'});
    expect(await service.refreshEncryptionState(), isNull);
  });
}
