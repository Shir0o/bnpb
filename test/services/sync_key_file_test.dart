import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bnpb/services/sync_crypto.dart';
import 'package:bnpb/services/sync_encryption.dart';
import 'package:bnpb/services/sync_folder.dart';
import 'package:bnpb/services/sync_key_file.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/sync_crypto_fakes.dart';

const passphrase = 'correct horse battery staple';

void main() {
  late FakeSyncFolder folder;
  late RecordingCryptoRunner runner;
  late SyncEncryptionService service;

  SyncEncryptionService newService({SyncKdf kdf = fakeKdf}) =>
      SyncEncryptionService(
        runCrypto: runner.call,
        kdf: kdf,
        passphraseParams: minKdfParams,
        recoveryParams: minKdfParams,
      );

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    folder = FakeSyncFolder();
    runner = RecordingCryptoRunner();
    service = newService();
    countingKdfCalls = 0;
  });

  Future<String?> stored(String key) => const FlutterSecureStorage().read(
        key: key,
      );

  group('key file with real Argon2id', () {
    test('creates and unlocks with the passphrase', () {
      final key = SyncKey.generate();
      final slot = SyncKeyFile.wrap(
        key,
        SyncKeySlotType.passphrase,
        syncPassphraseSecret(passphrase),
        minKdfParams,
      );
      final file = SyncKeyFile(
        keyId: key.keyId,
        createdAt: DateTime.utc(2026),
        slots: [slot],
      );
      final parsed = SyncKeyFile.parse(file.encode());
      final unlocked = parsed.unlock(
        SyncKeySlotType.passphrase,
        syncPassphraseSecret(passphrase),
      );
      expect(unlocked.keyId, key.keyId);
      expect(unlocked.dek, key.dek);
      expect(
        () => parsed.unlock(
          SyncKeySlotType.passphrase,
          syncPassphraseSecret('wrong passphrase!!'),
        ),
        throwsA(isA<SyncKeyUnlockException>()),
      );
    });
  });

  test('the key file holds no DEK or passphrase in the clear', () async {
    final result = await service.enable(folder, passphrase);
    final raw = utf8.decode(folder.bytesOf(SyncKeyFile.fileName));
    final json = jsonDecode(raw) as Map<String, dynamic>;
    expect(json['format'], 'bnpb-sync-key');
    expect(json['version'], 1);
    expect(json['keyId'], result.key.keyIdHex);
    final slot = (json['slots'] as List).first as Map<String, dynamic>;
    expect(slot['kdf'], 'argon2id');
    expect(raw, isNot(contains(base64Encode(result.key.dek))));
    expect(raw, isNot(contains(passphrase)));
  });

  test('the production passphrase cost is 64 MiB, t=3, p=1', () {
    expect(SyncKdfParams.passphrase.memoryKiB, 65536);
    expect(SyncKdfParams.passphrase.iterations, 3);
    expect(SyncKdfParams.passphrase.parallelism, 1);
    expect(SyncKdfParams.passphrase.inBounds, isTrue);
    expect(SyncKdfParams.recoveryCode.inBounds, isTrue);
  });

  test('enable caches only {keyId, DEK} and shows a recovery code', () async {
    final result = await service.enable(folder, passphrase);
    expect(result.recoveryCode, isNotNull);
    expect(SyncRecoveryCode.parse(result.recoveryCode!), isNotNull);
    expect(
      result.recoveryCode!.replaceAll('-', ''),
      hasLength(SyncRecoveryCode.length),
    );
    final cached = SyncKey.fromStorage(await stored('sync_key_v2'))!;
    expect(cached.dek, result.key.dek);
    expect(await stored('sync_passphrase'), isNull);
    expect(runner.calls, greaterThanOrEqualTo(2),
        reason: 'both slots are wrapped through the crypto runner');
  });

  test('passphrases shorter than 12 characters are refused', () async {
    expect(
      () => service.enable(folder, 'short pass'),
      throwsA(isA<SyncKeyFileException>()),
    );
    expect(folder.files, isEmpty);
  });

  test('a new device unlocks with the passphrase; a wrong one fails', () async {
    final created = await service.enable(folder, passphrase);

    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final other = newService();
    expect(
      (await other.resolve(folder)).status,
      SyncEncryptionStatus.locked,
    );
    await expectLater(
      other.unlock(folder, passphrase: 'not the passphrase'),
      throwsA(isA<SyncKeyUnlockException>()),
    );
    final key = await other.unlock(folder, passphrase: passphrase);
    expect(key.dek, created.key.dek);
    final state = await other.resolve(folder);
    expect(state.status, SyncEncryptionStatus.on);
    expect(state.key!.dek, created.key.dek);
  });

  test('the recovery code unlocks the key', () async {
    final created = await service.enable(folder, passphrase);
    FlutterSecureStorage.setMockInitialValues({});
    final other = newService();
    final key = await other.unlock(
      folder,
      recoveryCode: created.recoveryCode!.toLowerCase().replaceAll('-', ' '),
    );
    expect(key.dek, created.key.dek);
    await expectLater(
      other.unlock(folder, recoveryCode: 'AAAA'),
      throwsA(isA<SyncKeyFileException>()),
    );
  });

  test('out-of-bounds KDF parameters are rejected without running the KDF',
      () async {
    final key = testSyncKey();
    for (final params in const [
      SyncKdfParams(memoryKiB: 1024, iterations: 3),
      SyncKdfParams(memoryKiB: 4 * 1024 * 1024, iterations: 3),
      SyncKdfParams(memoryKiB: 256 * 1024, iterations: 3),
      SyncKdfParams(memoryKiB: 65536, iterations: 1),
      SyncKdfParams(memoryKiB: 65536, iterations: 7),
      SyncKdfParams(memoryKiB: 65536, iterations: 1000),
      SyncKdfParams(memoryKiB: 65536, iterations: 3, parallelism: 64),
    ]) {
      folder = FakeSyncFolder();
      final slot = SyncKeyFile.wrap(
        key,
        SyncKeySlotType.passphrase,
        syncPassphraseSecret(passphrase),
        params,
        kdf: fakeKdf,
      );
      folder.add(
        SyncKeyFile.fileName,
        SyncKeyFile(
          keyId: key.keyId,
          createdAt: DateTime.utc(2026),
          slots: [slot],
        ).encode(),
      );
      countingKdfCalls = 0;
      runner.calls = 0;
      final s = newService(kdf: countingKdf);
      await expectLater(
        s.unlock(folder, passphrase: passphrase),
        throwsA(isA<SyncKeyFileException>()),
      );
      expect(countingKdfCalls, 0, reason: '$params');
      expect(runner.calls, 0, reason: '$params');
    }
  });

  test('the KDF bounds are 19-128 MiB and 2-6 passes; our costs fit', () {
    expect(SyncKdfParams.maxMemoryKiB, 128 * 1024);
    expect(SyncKdfParams.maxIterations, 6);
    expect(SyncKdfParams.passphrase.inBounds, isTrue);
    expect(SyncKdfParams.recoveryCode.inBounds, isTrue);
  });

  test('a key file with more than two slots of a type is rejected', () {
    final key = testSyncKey();
    SyncKeySlot slot() => SyncKeyFile.wrap(
          key,
          SyncKeySlotType.passphrase,
          syncPassphraseSecret(passphrase),
          minKdfParams,
          kdf: fakeKdf,
        );
    final two = SyncKeyFile(
      keyId: key.keyId,
      createdAt: DateTime.utc(2026),
      slots: [slot(), slot()],
    );
    expect(SyncKeyFile.parse(two.encode()).slots, hasLength(2));
    final three = SyncKeyFile(
      keyId: key.keyId,
      createdAt: DateTime.utc(2026),
      slots: [slot(), slot(), slot()],
    );
    expect(
      () => SyncKeyFile.parse(three.encode()),
      throwsA(isA<SyncKeyFileException>()),
    );
  });

  test('an unlock tries at most two key files of the folder key', () async {
    final key = testSyncKey();
    for (var i = 0; i < 5; i++) {
      folder.add(
        SyncKeyFile.fileName,
        SyncKeyFile(
          keyId: key.keyId,
          createdAt: DateTime.utc(2026),
          slots: [
            SyncKeyFile.wrap(
              key,
              SyncKeySlotType.passphrase,
              syncPassphraseSecret('some other passphrase $i'),
              minKdfParams,
              kdf: fakeKdf,
            ),
          ],
        ).encode(),
      );
    }
    await expectLater(
      newService(kdf: countingKdf).unlock(folder, passphrase: passphrase),
      throwsA(isA<SyncKeyUnlockException>()),
    );
    expect(countingKdfCalls, SyncKeyFile.maxFilesTried);
  });

  test(
      'unlocking the folder key in a key mismatch keeps the old key '
      'read-only and re-exports what was written under it', () async {
    // The folder's key file holds K2.
    final folderKey = (await service.enable(folder, passphrase)).key;
    // This device still has K1, used since March.
    final oldKey = testSyncKey(5);
    FlutterSecureStorage.setMockInitialValues({
      'sync_key_v2': oldKey.toStorage(),
      'sync_passphrase': 'an older v1 passphrase',
    });
    SharedPreferences.setMockInitialValues({
      SyncEncryptionService.keySincePref: '2026-03-01T00:00:00.000Z',
      'sync_last_export_time': '2026-06-01T00:00:00.000Z',
      'sync_export_catch_up_v1': true,
    });
    final device = newService();
    expect(
      (await device.resolve(folder)).status,
      SyncEncryptionStatus.keyMismatch,
    );

    final unlocked = await device.unlock(folder, passphrase: passphrase);

    expect(unlocked.keyIdHex, folderKey.keyIdHex);
    expect(
      (await device.retiredKeys()).map((k) => k.keyIdHex),
      [oldKey.keyIdHex],
      reason: 'the old key is never dropped',
    );
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('sync_last_export_time'),
      '2026-03-01T00:00:00.000Z',
      reason: 'changes exported under the old key are exported again',
    );
    expect(
      await stored('sync_passphrase'),
      'an older v1 passphrase',
      reason: 'unlocking never deletes the v1 passphrase',
    );
    final state = await device.resolve(folder);
    expect(state.status, SyncEncryptionStatus.on);
    expect(state.retiredKeys.single.keyIdHex, oldKey.keyIdHex);
    expect(state.marker, contains(oldKey.keyIdHex));
  });

  test('turning encryption on warns about files under an unknown key',
      () async {
    folder.add(
      'phone_1_data.enc',
      SyncFileV2.encrypt(
        utf8.encode('{"version":2}'),
        key: testSyncKey(3),
        stem: 'phone_1',
      ),
    );
    await expectLater(
      service.enable(folder, passphrase),
      throwsA(
        isA<SyncUnknownEncryptedFilesException>()
            .having((e) => e.count, 'count', 1),
      ),
    );
    expect(folder.names, isNot(contains(SyncKeyFile.fileName)));

    final result = await service.enable(
      folder,
      passphrase,
      allowUnknownEncryptedFiles: true,
    );
    expect(result.key.keyIdHex, isNot(testSyncKey(3).keyIdHex));
  });

  test('turning encryption on waits for a late key file from another device',
      () async {
    final slow = _LateKeyFolder(otherPassphrase: passphrase)
      ..settleDelay = const Duration(milliseconds: 100);
    final result = await service.enable(slow, passphrase);
    expect(
      result.key.keyIdHex,
      slow.otherKey.keyIdHex,
      reason: 'the earlier key file arrived during the wait and wins',
    );
    expect(result.recoveryCode, isNull);
  });

  test('a passphrase change keeps the DEK, so old files stay readable',
      () async {
    final created = await service.enable(folder, passphrase);
    final oldFile = SyncFileV2.encrypt(
      utf8.encode('{"version":2}'),
      key: created.key,
      stem: 'a_1',
    );

    final recovery = await service.setPassphrase(
      folder,
      'a brand new sync passphrase',
    );
    expect(recovery, isNull, reason: 'the existing recovery slot is kept');
    expect(
      folder.names.where((n) => n == SyncKeyFile.fileName),
      hasLength(1),
      reason: 'the old key file is deleted after the new one is written',
    );

    FlutterSecureStorage.setMockInitialValues({});
    final other = newService();
    await expectLater(
      other.unlock(folder, passphrase: passphrase),
      throwsA(isA<SyncKeyUnlockException>()),
    );
    final key = await other.unlock(
      folder,
      passphrase: 'a brand new sync passphrase',
    );
    expect(key.dek, created.key.dek);
    expect(
      utf8.decode(SyncFileV2.decrypt(oldFile, key: key, stem: 'a_1')),
      '{"version":2}',
    );
    // The recovery code still works after the change.
    FlutterSecureStorage.setMockInitialValues({});
    expect(
      (await newService().unlock(folder, recoveryCode: created.recoveryCode))
          .dek,
      created.key.dek,
    );
  });

  test('a keyId mismatch stops sync', () async {
    await service.enable(folder, passphrase);
    // This device has some other key cached.
    FlutterSecureStorage.setMockInitialValues({
      'sync_key_v2': testSyncKey(5).toStorage(),
    });
    final state = await newService().resolve(folder);
    expect(state.status, SyncEncryptionStatus.keyMismatch);
    expect(state.paused, isTrue);
    expect(state.key, isNull);
  });

  test('with two key files, the earliest decides the folder key', () async {
    final first = await service.enable(folder, passphrase);
    // A second device's key file, created later with another key.
    final late = SyncKey.generate();
    folder.add(
      SyncKeyFile.fileName,
      SyncKeyFile(
        keyId: late.keyId,
        createdAt: DateTime.utc(2027),
        slots: [
          SyncKeyFile.wrap(
            late,
            SyncKeySlotType.passphrase,
            syncPassphraseSecret(passphrase),
            minKdfParams,
            kdf: fakeKdf,
          ),
        ],
      ).encode(),
    );
    final files = await service.readKeyFiles(folder);
    expect(files.first.$2.keyIdHex, first.key.keyIdHex);
    expect((await service.resolve(folder)).status, SyncEncryptionStatus.on);

    FlutterSecureStorage.setMockInitialValues({});
    final other = newService();
    final key = await other.unlock(folder, passphrase: passphrase);
    expect(key.keyIdHex, first.key.keyIdHex);
  });

  test('a device racing to enable joins the earliest key file', () async {
    // Another device's key file appears between this device's check and
    // its write; it is earlier, so this device must use it.
    final winner = SyncKey.generate();
    final racing = _RacingFolder(() {
      folder.add(
        SyncKeyFile.fileName,
        SyncKeyFile(
          keyId: winner.keyId,
          createdAt: DateTime.utc(2025),
          slots: [
            SyncKeyFile.wrap(
              winner,
              SyncKeySlotType.passphrase,
              syncPassphraseSecret(passphrase),
              minKdfParams,
              kdf: fakeKdf,
            ),
          ],
        ).encode(),
        createdTime: DateTime.utc(2025),
      );
    }, folder);
    final result = await service.enable(racing, passphrase);
    expect(result.key.keyIdHex, winner.keyIdHex);
    expect(result.recoveryCode, isNull);
    expect(folder.files, hasLength(1), reason: 'the losing file is deleted');
    expect((await service.resolve(folder)).status, SyncEncryptionStatus.on);
  });

  test('a racing device with another passphrase gets a conflict', () async {
    final winner = SyncKey.generate();
    final racing = _RacingFolder(() {
      folder.add(
        SyncKeyFile.fileName,
        SyncKeyFile(
          keyId: winner.keyId,
          createdAt: DateTime.utc(2025),
          slots: [
            SyncKeyFile.wrap(
              winner,
              SyncKeySlotType.passphrase,
              syncPassphraseSecret('someone else entirely'),
              minKdfParams,
              kdf: fakeKdf,
            ),
          ],
        ).encode(),
        createdTime: DateTime.utc(2025),
      );
    }, folder);
    await expectLater(
      service.enable(racing, passphrase),
      throwsA(isA<SyncKeyConflictException>()),
    );
    expect(await stored('sync_key_v2'), isNull);
    expect(folder.files, hasLength(1));
  });

  group('resolve', () {
    test('no key file and no key pauses until encryption or plaintext opt-in',
        () async {
      final state = await service.resolve(folder);
      expect(state.status, SyncEncryptionStatus.off);
      expect(state.setupRequired, isTrue);
      expect(state.paused, isTrue);

      SharedPreferences.setMockInitialValues({
        SyncEncryptionService.plaintextSyncPref: true,
      });
      final optedIn = await newService().resolve(folder);
      expect(optedIn.status, SyncEncryptionStatus.off);
      expect(optedIn.setupRequired, isFalse);
      expect(optedIn.paused, isFalse);
      expect(optedIn.marker, isNot(state.marker));
    });

    test('a stored v1 passphrase without a key file is legacy v1', () async {
      FlutterSecureStorage.setMockInitialValues({
        'sync_passphrase': 'an older passphrase',
      });
      final state = await service.resolve(folder);
      expect(state.status, SyncEncryptionStatus.legacyV1);
      expect(state.legacyPassphrase, 'an older passphrase');
    });

    test(
        'the v1 passphrase unlocks a matching key file and is kept for the '
        'v1 files still to convert', () async {
      final created = await service.enable(folder, passphrase);
      FlutterSecureStorage.setMockInitialValues({
        'sync_passphrase': passphrase,
      });
      SharedPreferences.setMockInitialValues({});
      final state = await newService().resolve(folder);
      expect(state.status, SyncEncryptionStatus.on);
      expect(state.key!.dek, created.key.dek);
      expect(await stored('sync_passphrase'), passphrase);
    });

    test(
        'a v1 passphrase that does not match leaves the device locked and '
        'is tried only once', () async {
      await service.enable(folder, passphrase);
      FlutterSecureStorage.setMockInitialValues({
        'sync_passphrase': 'a different older one',
      });
      runner.calls = 0;
      final other = newService();
      expect(
        (await other.resolve(folder)).status,
        SyncEncryptionStatus.locked,
      );
      final callsAfterFirst = runner.calls;
      expect(callsAfterFirst, greaterThan(0));
      expect(
        (await other.resolve(folder)).status,
        SyncEncryptionStatus.locked,
      );
      expect(runner.calls, callsAfterFirst);
    });

    test('a missing key file keeps encrypting and asks to restore', () async {
      final created = await service.enable(folder, passphrase);
      folder.files.clear();
      final state = await service.resolve(folder);
      expect(state.status, SyncEncryptionStatus.keyFileMissing);
      expect(state.key!.dek, created.key.dek);
      expect(state.paused, isFalse);

      final recovery = await service.setPassphrase(folder, passphrase);
      expect(recovery, isNotNull, reason: 'a restored file gets a new code');
      expect((await service.resolve(folder)).status, SyncEncryptionStatus.on);
    });

    test(
        'a device that knew a key but lost it does not fall back to '
        'plaintext when the key file disappears', () async {
      await service.enable(folder, passphrase);
      folder.files.clear();
      FlutterSecureStorage.setMockInitialValues({});
      final state = await service.resolve(folder);
      expect(state.status, SyncEncryptionStatus.keyFileMissing);
      expect(state.paused, isTrue);

      await service.forgetKey();
      expect((await service.resolve(folder)).status, SyncEncryptionStatus.off);
    });

    test('a damaged key file pauses sync instead of turning it off', () async {
      folder.add(SyncKeyFile.fileName, utf8.encode('{"format":"nope"}'));
      final state = await service.resolve(folder);
      expect(state.status, SyncEncryptionStatus.keyFileDamaged);
      expect(state.paused, isTrue);
    });

    test('a damaged copy next to a valid key file is ignored', () async {
      await service.enable(folder, passphrase);
      folder.add('bnpb-sync-key (1).json', utf8.encode('{"trunc'));
      expect((await service.resolve(folder)).status, SyncEncryptionStatus.on);
    });

    test('a key file from a newer BNPB pauses sync', () async {
      final created = await service.enable(folder, passphrase);
      final json = jsonDecode(utf8.decode(folder.bytesOf(SyncKeyFile.fileName)))
          as Map<String, dynamic>;
      folder.files.clear();
      folder.add(
        SyncKeyFile.fileName,
        utf8.encode(jsonEncode({...json, 'version': 2})),
      );
      final state = await service.resolve(folder);
      expect(state.status, SyncEncryptionStatus.needsNewerApp);
      expect(state.paused, isTrue);
      expect(state.key!.keyIdHex, created.key.keyIdHex);

      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      expect(
        (await newService().resolve(folder)).status,
        SyncEncryptionStatus.needsNewerApp,
        reason: 'never treated as unencrypted, even on a new device',
      );
    });

    test(
        'a device without the key remembers the folder key, so a vanished '
        'key file pauses sync rather than going unencrypted', () async {
      await service.enable(folder, passphrase);
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      final device = newService();
      expect(
        (await device.resolve(folder)).status,
        SyncEncryptionStatus.locked,
      );
      folder.files.clear();
      final state = await device.resolve(folder);
      expect(state.status, SyncEncryptionStatus.keyFileMissing);
      expect(state.paused, isTrue);
    });
  });

  group('recovery codes', () {
    test('format and parse round-trip', () {
      for (var i = 0; i < 50; i++) {
        final bytes = SyncRecoveryCode.generate();
        final code = SyncRecoveryCode.format(bytes);
        expect(code, matches(RegExp(r'^([A-Z2-7]{4}-){6}[A-Z2-7]{2}$')));
        expect(SyncRecoveryCode.parse(code), bytes);
        expect(SyncRecoveryCode.parse(code.toLowerCase()), bytes);
      }
    });

    test('rejects malformed codes', () {
      expect(SyncRecoveryCode.parse(''), isNull);
      expect(SyncRecoveryCode.parse('A' * 25), isNull);
      expect(SyncRecoveryCode.parse('1' * 26), isNull);
    });
  });
}

/// Runs [onCreate] just before the wrapped folder's first create, as if
/// another device wrote a key file at the same moment.
class _RacingFolder extends FakeSyncFolder {
  _RacingFolder(this.onCreate, this.inner);

  final void Function() onCreate;
  final FakeSyncFolder inner;
  bool _raced = false;

  @override
  Future<List<SyncFolderEntry>> list({String? nameContains}) =>
      inner.list(nameContains: nameContains);

  @override
  Future<Uint8List> read(SyncFolderEntry entry) => inner.read(entry);

  @override
  Future<SyncFolderEntry> create(String name, List<int> bytes) async {
    if (!_raced) {
      _raced = true;
      onCreate();
    }
    return inner.create(name, bytes);
  }

  @override
  Future<void> delete(SyncFolderEntry entry) => inner.delete(entry);
}

/// A folder where another device's key file, created a moment before this
/// device's, only shows up a little after this device writes its own.
class _LateKeyFolder extends FakeSyncFolder {
  _LateKeyFolder({required this.otherPassphrase});

  final String otherPassphrase;
  final SyncKey otherKey = testSyncKey(8);

  @override
  Future<SyncFolderEntry> create(String name, List<int> bytes) async {
    final created = await super.create(name, bytes);
    if (name == SyncKeyFile.fileName) {
      Timer(const Duration(milliseconds: 20), () {
        add(
          SyncKeyFile.fileName,
          SyncKeyFile(
            keyId: otherKey.keyId,
            createdAt: DateTime.utc(2025),
            slots: [
              SyncKeyFile.wrap(
                otherKey,
                SyncKeySlotType.passphrase,
                syncPassphraseSecret(otherPassphrase),
                minKdfParams,
                kdf: fakeKdf,
              ),
            ],
          ).encode(),
          createdTime: DateTime.utc(2025),
        );
      });
    }
    return created;
  }
}
