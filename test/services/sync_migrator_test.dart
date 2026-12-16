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
  }) =>
      SyncMigrator(
        folder,
        key: withKey ?? key,
        v1Passphrases: v1,
        runCrypto: runner.call,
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
    expect(runner.calls, 4, reason: 'encrypt and verify run off the UI');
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

  group('reverse migration', () {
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
