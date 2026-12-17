import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bnpb/services/sync_cipher.dart';
import 'package:bnpb/services/sync_crypto.dart';
import 'package:bnpb/services/sync_folder.dart';
import 'package:bnpb/services/sync_migrator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/sync_crypto_fakes.dart';

const v1Passphrase = 'an earlier sync passphrase';

/// Records create/read/delete order by file name.
class _LoggingFolder extends FakeSyncFolder {
  final List<String> log = [];

  @override
  Future<SyncFolderEntry> create(String name, List<int> bytes) {
    log.add('create $name');
    return super.create(name, bytes);
  }

  @override
  Future<Uint8List> read(SyncFolderEntry entry) {
    log.add('read ${entry.name}');
    return super.read(entry);
  }

  @override
  Future<void> delete(SyncFolderEntry entry) {
    log.add('delete ${entry.name}');
    return super.delete(entry);
  }
}

void main() {
  final key = testSyncKey(1);
  late RecordingCryptoRunner runner;

  setUp(() => runner = RecordingCryptoRunner());

  String delta(String id) => jsonEncode({
        'version': 2,
        'deviceId': 'phone',
        'contacts': [
          {'id': id, 'firstName': 'Name $id'},
        ],
      });

  SyncMigrator migrator(
    SyncFolder folder, {
    List<String> v1 = const [],
    SyncKey? withKey,
    List<SyncKey> oldKeys = const [],
    DateTime? createdBefore,
    Future<void> Function()? beforeFirstDelete,
  }) =>
      SyncMigrator(
        folder,
        key: withKey ?? key,
        oldKeys: oldKeys,
        v1Passphrases: v1,
        createdBefore: createdBefore,
        beforeFirstDelete: beforeFirstDelete,
        runCrypto: runner.call,
      );

  Uint8List sealed(String stem, String id, {SyncKey? withKey}) =>
      SyncFileV2.encrypt(
        utf8.encode(delta(id)),
        key: withKey ?? key,
        stem: stem,
      );

  String decryptName(FakeSyncFolder folder, String name) => utf8.decode(
        SyncFileV2.decrypt(
          folder.bytesOf(name),
          key: key,
          stem: name.replaceAll('_data.enc', ''),
        ),
      );

  test(
      'encrypts every delta, deleting each source only after its copy '
      'verifies', () async {
    final folder = _LoggingFolder()
      ..add('phone_1_data.json', utf8.encode(delta('a')))
      ..add('mac_2_data.json', utf8.encode(delta('b')))
      ..add('bnpb-sync-key.json', utf8.encode('{}'));
    final progress = <String>[];

    final report = await migrator(folder).encryptExisting(
      onProgress: (done, total) => progress.add('$done/$total'),
    );

    expect(report.complete, isTrue);
    expect(report.converted, 2);
    expect(folder.names, [
      'bnpb-sync-key.json',
      'mac_2_data.enc',
      'phone_1_data.enc',
    ]);
    expect(decryptName(folder, 'phone_1_data.enc'), delta('a'));
    expect(decryptName(folder, 'mac_2_data.enc'), delta('b'));
    for (final stem in ['phone_1', 'mac_2']) {
      final create = folder.log.indexOf('create ${stem}_data.enc');
      final verify = folder.log.lastIndexOf('read ${stem}_data.enc');
      final delete = folder.log.indexOf('delete ${stem}_data.json');
      expect(create, greaterThanOrEqualTo(0));
      expect(verify, greaterThan(create));
      expect(delete, greaterThan(verify));
    }
    expect(progress.first, '0/2');
    expect(progress.last, '2/2');
    expect(
      runner.calls,
      6,
      reason: 'encrypt, check and verify run off the UI',
    );
  });

  test('a copy that fails verification keeps the source', () async {
    final folder = FakeSyncFolder()
      ..add('phone_1_data.json', utf8.encode(delta('a')))
      ..corruptReads['phone_1_data.enc'] = Uint8List(60);

    final report = await migrator(folder).encryptExisting();

    expect(report.verifyFailed, 1);
    expect(report.complete, isFalse);
    expect(folder.names, ['phone_1_data.json']);
  });

  test('a rerun after a crash between create and delete finishes cleanly',
      () async {
    final folder = FakeSyncFolder()
      ..add('phone_1_data.json', utf8.encode(delta('a')))
      ..add(
        'phone_1_data.enc',
        SyncFileV2.encrypt(utf8.encode(delta('a')), key: key, stem: 'phone_1'),
      );

    final report = await migrator(folder).encryptExisting();

    expect(report.alreadyDone, 1);
    expect(report.converted, 0);
    expect(folder.names, ['phone_1_data.enc']);
  });

  test('a damaged earlier copy is replaced', () async {
    final folder = FakeSyncFolder()
      ..add('phone_1_data.json', utf8.encode(delta('a')))
      ..add('phone_1_data.enc', Uint8List(70));

    final report = await migrator(folder).encryptExisting();

    expect(report.converted, 1);
    expect(folder.names, ['phone_1_data.enc']);
    expect(decryptName(folder, 'phone_1_data.enc'), delta('a'));
  });

  test('v1 files migrate with the earlier passphrase', () async {
    final folder = FakeSyncFolder()
      ..add(
        'phone_1_data.json',
        utf8.encode(SyncCipher.encryptPayload(delta('a'), v1Passphrase)),
      );

    final report = await migrator(
      folder,
      v1: ['wrong one first', v1Passphrase],
    ).encryptExisting();

    expect(report.converted, 1);
    expect(jsonDecode(decryptName(folder, 'phone_1_data.enc')),
        jsonDecode(delta('a')));
  });

  test('v1 files without a matching passphrase are left and reported',
      () async {
    final folder = FakeSyncFolder()
      ..add(
        'phone_1_data.json',
        utf8.encode(SyncCipher.encryptPayload(delta('a'), v1Passphrase)),
      );

    final report = await migrator(folder).encryptExisting();

    expect(report.needsPassphrase, 1);
    expect(folder.names, ['phone_1_data.json']);
  });

  test('a corrupt source is left in place and reported', () async {
    final folder = FakeSyncFolder()
      ..add('phone_1_data.json', utf8.encode('{"not":"a delta"'))
      ..add('phone_2_data.json', utf8.encode(delta('b')));

    final report = await migrator(folder).encryptExisting();

    expect(report.unreadable, 1);
    expect(report.converted, 1);
    expect(folder.names, ['phone_1_data.json', 'phone_2_data.enc']);
  });

  test(
      'unencrypted files written after encryption was turned on wait for '
      'confirmation', () async {
    final folder = FakeSyncFolder()
      ..add(
        'phone_1_data.json',
        utf8.encode(delta('a')),
        createdTime: DateTime.utc(2026, 5),
      )
      ..add(
        'stranger_2_data.json',
        utf8.encode(delta('b')),
        createdTime: DateTime.utc(2026, 7),
      );
    final encryptedSince = DateTime.utc(2026, 6);

    final report =
        await migrator(folder, createdBefore: encryptedSince).encryptExisting();

    expect(report.converted, 1);
    expect(report.laterFiles, 1);
    expect(report.laterDeviceIds, {'stranger'});
    expect(report.complete, isFalse);
    expect(folder.names, ['phone_1_data.enc', 'stranger_2_data.json']);

    final confirmed = await migrator(folder, createdBefore: encryptedSince)
        .encryptExisting(includeLaterFiles: true);
    expect(confirmed.converted, 1);
    expect(confirmed.complete, isTrue);
    expect(folder.names, ['phone_1_data.enc', 'stranger_2_data.enc']);
  });

  test('files BNPB may not delete are left before any copy is made', () async {
    final folder = _LoggingFolder()
      ..undeletable.add('theirs_1_data.json')
      ..add('theirs_1_data.json', utf8.encode(delta('a')));

    final report = await migrator(folder).encryptExisting();

    expect(report.cannotDelete, 1);
    expect(report.complete, isFalse);
    expect(folder.log.where((l) => l.startsWith('create')), isEmpty);
    expect(folder.names, ['theirs_1_data.json']);
  });

  test('a failed check before the first delete stops the run', () async {
    final folder = _LoggingFolder()
      ..add('phone_1_data.json', utf8.encode(delta('a')))
      ..add('phone_2_data.json', utf8.encode(delta('b')));
    var checks = 0;

    await expectLater(
      migrator(
        folder,
        beforeFirstDelete: () async {
          checks++;
          throw const SyncMigrationAborted('the key file changed');
        },
      ).encryptExisting(),
      throwsA(isA<SyncMigrationAborted>()),
    );

    expect(checks, 1);
    expect(folder.log.where((l) => l.startsWith('delete')), isEmpty);
    expect(
        folder.names, containsAll(['phone_1_data.json', 'phone_2_data.json']));
  });

  group('re-encrypting files under an earlier key', () {
    final oldKey = testSyncKey(5);

    test('on Drive, each file gets a verified copy under the folder key',
        () async {
      final folder = FakeSyncFolder()
        ..add('me_1_data.enc', sealed('me_1', 'a', withKey: oldKey))
        ..add('phone_2_data.enc', sealed('phone_2', 'b'));

      final report =
          await migrator(folder, oldKeys: [oldKey]).reencryptExisting();

      expect(report.complete, isTrue);
      expect(report.converted, 1);
      expect(report.total, 1, reason: 'files already under the key count no');
      expect(folder.names, ['me_1_data.enc', 'phone_2_data.enc']);
      expect(
        SyncFileV2.peekKeyId(folder.bytesOf('me_1_data.enc')),
        key.keyId,
      );
      expect(decryptName(folder, 'me_1_data.enc'), delta('a'));
    });

    test('a rerun after a crash keeps the verified copy', () async {
      final folder = FakeSyncFolder()
        ..add('me_1_data.enc', sealed('me_1', 'a', withKey: oldKey))
        ..add('me_1_data.enc', sealed('me_1', 'a'));

      final report =
          await migrator(folder, oldKeys: [oldKey]).reencryptExisting();

      expect(report.alreadyDone, 1);
      expect(folder.names, ['me_1_data.enc']);
      expect(decryptName(folder, 'me_1_data.enc'), delta('a'));
    });

    test('in a local folder the file is replaced in place', () async {
      final dir = await Directory.systemTemp.createTemp('sync_rekey');
      addTearDown(() => dir.delete(recursive: true));
      File(p.join(dir.path, 'me_1_data.enc'))
          .writeAsBytesSync(sealed('me_1', 'a', withKey: oldKey));

      final report = await migrator(LocalSyncFolder(dir), oldKeys: [oldKey])
          .reencryptExisting();

      expect(report.converted, 1);
      final bytes = File(p.join(dir.path, 'me_1_data.enc')).readAsBytesSync();
      expect(SyncFileV2.peekKeyId(bytes), key.keyId);
      expect(
        utf8.decode(SyncFileV2.decrypt(bytes, key: key, stem: 'me_1')),
        delta('a'),
      );
      expect(dir.listSync(), hasLength(1));
    });

    test('duplicate copies under the old key are each converted', () async {
      final folder = FakeSyncFolder()
        ..add('me_1_data.enc', sealed('me_1', 'a', withKey: oldKey))
        ..add('me_1_data.enc', sealed('me_1', 'a', withKey: oldKey));

      final report =
          await migrator(folder, oldKeys: [oldKey]).reencryptExisting();

      expect(report.complete, isTrue);
      expect(folder.names, everyElement('me_1_data.enc'));
      for (final entry in await folder.list()) {
        expect(SyncFileV2.peekKeyId(await folder.read(entry)), key.keyId);
      }
    });

    test('files under a key nobody here has are reported', () async {
      final folder = FakeSyncFolder()
        ..add('x_1_data.enc', sealed('x_1', 'a', withKey: testSyncKey(9)));
      final report =
          await migrator(folder, oldKeys: [oldKey]).reencryptExisting();
      expect(report.wrongKey, 1);
      expect(report.complete, isFalse);
    });
  });

  group('reverse migration', () {
    test('also converts v1 files and counts the ones left', () async {
      final folder = FakeSyncFolder()
        ..add('phone_1_data.enc', sealed('phone_1', 'a'))
        ..add(
          'phone_2_data.json',
          utf8.encode(SyncCipher.encryptPayload(delta('b'), v1Passphrase)),
        )
        ..add('phone_3_data.json', utf8.encode(delta('c')));
      expect(await migrator(folder).countV1Files(), 1);
      final withoutPassphrase = await migrator(folder).checkDecryptable();
      expect(withoutPassphrase.complete, isTrue,
          reason: 'a v1 file with no passphrase here is left alone');
      expect(withoutPassphrase.total, 1);

      final report =
          await migrator(folder, v1: [v1Passphrase]).decryptExisting();

      expect(report.complete, isTrue);
      expect(report.converted, 2);
      expect(folder.names, [
        'phone_1_data.json',
        'phone_2_data.json',
        'phone_3_data.json',
      ]);
      expect(
        jsonDecode(utf8.decode(folder.bytesOf('phone_2_data.json'))),
        jsonDecode(delta('b')),
      );
      expect(await migrator(folder).countV1Files(), 0);
    });

    test('the check before turning off changes nothing', () async {
      final folder = _LoggingFolder()
        ..add('phone_1_data.enc', sealed('phone_1', 'a'))
        ..add('x_2_data.enc', sealed('x_2', 'b', withKey: testSyncKey(9)));

      final check = await migrator(folder).checkDecryptable();

      expect(check.checkedOnly, isTrue);
      expect(check.wrongKey, 1);
      expect(check.complete, isFalse);
      expect(
        folder.log.where((l) => !l.startsWith('read')),
        isEmpty,
      );
    });

    test('decrypts every delta back to its original JSON', () async {
      final folder = FakeSyncFolder()
        ..add(
          'phone_1_data.enc',
          SyncFileV2.encrypt(
            utf8.encode(delta('a')),
            key: key,
            stem: 'phone_1',
          ),
        );

      final report = await migrator(folder).decryptExisting();

      expect(report.complete, isTrue);
      expect(folder.names, ['phone_1_data.json']);
      expect(utf8.decode(folder.bytesOf('phone_1_data.json')), delta('a'));
    });

    test('files under another key are left and reported', () async {
      final folder = FakeSyncFolder()
        ..add(
          'phone_1_data.enc',
          SyncFileV2.encrypt(
            utf8.encode(delta('a')),
            key: testSyncKey(2),
            stem: 'phone_1',
          ),
        );

      final report = await migrator(folder).decryptExisting();

      expect(report.wrongKey, 1);
      expect(report.complete, isFalse);
      expect(folder.names, ['phone_1_data.enc']);
    });
  });

  test('local folder: encrypt and decrypt round trip with no leftovers',
      () async {
    final dir = await Directory.systemTemp.createTemp('sync_migrate');
    addTearDown(() => dir.delete(recursive: true));
    File(p.join(dir.path, 'phone_1_data.json')).writeAsStringSync(delta('a'));
    File(p.join(dir.path, 'phone_2_data.json')).writeAsStringSync(delta('b'));
    final folder = LocalSyncFolder(dir);

    final forward = await migrator(folder).encryptExisting();
    expect(forward.converted, 2);
    List<String> names() =>
        dir.listSync().map((f) => p.basename(f.path)).toList()..sort();
    expect(names(), ['phone_1_data.enc', 'phone_2_data.enc']);
    final sealed = File(p.join(dir.path, 'phone_1_data.enc')).readAsBytesSync();
    expect(
      utf8.decode(SyncFileV2.decrypt(sealed, key: key, stem: 'phone_1')),
      delta('a'),
    );

    final back = await migrator(folder).decryptExisting();
    expect(back.converted, 2);
    expect(names(), ['phone_1_data.json', 'phone_2_data.json']);
    expect(
      File(p.join(dir.path, 'phone_2_data.json')).readAsStringSync(),
      delta('b'),
    );
  });
}
