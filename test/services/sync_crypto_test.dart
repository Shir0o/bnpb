import 'dart:convert';
import 'dart:typed_data';

import 'package:bnpb/services/sync_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/sync_crypto_fakes.dart';

void main() {
  const stem = 'device-a_1700000000000';
  final key = testSyncKey(1);

  Matcher throwsSyncFile(SyncFileError error) => throwsA(
        isA<SyncFileException>().having((e) => e.error, 'error', error),
      );

  group('format v2 round trip', () {
    final cases = <String, List<int>>{
      'empty': const [],
      '1 byte': const [0x7b],
      'unicode': utf8.encode('{"name":"Zoë 王 🙏"}'),
      '5 MiB': List<int>.generate(5 * 1024 * 1024, (i) => i * 31 & 0xff),
    };
    for (final entry in cases.entries) {
      test(entry.key, () {
        final sealed = SyncFileV2.encrypt(entry.value, key: key, stem: stem);
        expect(
          sealed.length,
          SyncFileV2.headerLength + entry.value.length + SyncFileV2.tagLength,
        );
        expect(SyncFileV2.decrypt(sealed, key: key, stem: stem), entry.value);
      });
    }
  });

  test('the header carries magic, version and keyId, and no plaintext', () {
    final sealed = SyncFileV2.encrypt(
      utf8.encode('{"contacts":[{"firstName":"Ada"}]}'),
      key: key,
      stem: stem,
    );
    expect(sealed.sublist(0, 4), ascii.encode('BNPB'));
    expect(sealed[4], 0x02);
    expect(sealed.sublist(5, 21), key.keyId);
    expect(latin1.decode(sealed, allowInvalid: true), isNot(contains('Ada')));
    expect(SyncFileV2.peekKeyId(sealed), key.keyId);
  });

  test('1,000 encryptions use unique nonces', () {
    final nonces = <String>{};
    for (var i = 0; i < 1000; i++) {
      final sealed = SyncFileV2.encrypt(const [1, 2, 3], key: key, stem: stem);
      nonces.add(base64Encode(sealed.sublist(21, 33)));
    }
    expect(nonces, hasLength(1000));
  });

  test('a wrong DEK fails the tag', () {
    final sealed = SyncFileV2.encrypt(const [1, 2, 3], key: key, stem: stem);
    final wrongDek = SyncKey(key.keyId, testSyncKey(9).dek);
    expect(
      () => SyncFileV2.decrypt(sealed, key: wrongDek, stem: stem),
      throwsSyncFile(SyncFileError.authFailed),
    );
  });

  test('a different keyId is reported as the wrong key', () {
    final sealed = SyncFileV2.encrypt(const [1, 2, 3], key: key, stem: stem);
    expect(
      () => SyncFileV2.decrypt(sealed, key: testSyncKey(2), stem: stem),
      throwsSyncFile(SyncFileError.wrongKey),
    );
  });

  test('flipping any header, ciphertext or tag byte fails', () {
    final sealed = SyncFileV2.encrypt(
      utf8.encode('{"version":2}'),
      key: key,
      stem: stem,
    );
    for (var i = 0; i < sealed.length; i++) {
      final tampered = Uint8List.fromList(sealed)..[i] ^= 0x01;
      expect(
        () => SyncFileV2.decrypt(tampered, key: key, stem: stem),
        throwsA(isA<SyncFileException>()),
        reason: 'byte $i',
      );
    }
  });

  test('a file shorter than header plus tag is truncated', () {
    final sealed = SyncFileV2.encrypt(const [], key: key, stem: stem);
    expect(sealed.length, SyncFileV2.minLength);
    expect(SyncFileV2.minLength, 49);
    expect(
      () => SyncFileV2.decrypt(
        Uint8List.sublistView(sealed, 0, 48),
        key: key,
        stem: stem,
      ),
      throwsSyncFile(SyncFileError.truncated),
    );
  });

  test('bad magic is not a v2 file', () {
    final json = Uint8List.fromList(utf8.encode('{"version":2}'));
    expect(SyncFileV2.hasMagic(json), isFalse);
    expect(
      () => SyncFileV2.decrypt(json, key: key, stem: stem),
      throwsSyncFile(SyncFileError.notV2),
    );
  });

  test('version 0x03 is an unsupported version', () {
    final sealed = SyncFileV2.encrypt(const [1], key: key, stem: stem)
      ..[4] = 0x03;
    expect(SyncFileV2.hasMagic(sealed), isTrue);
    expect(
      () => SyncFileV2.decrypt(sealed, key: key, stem: stem),
      throwsSyncFile(SyncFileError.unsupportedVersion),
    );
  });

  test('a renamed file fails because the stem is in the AAD', () {
    final sealed = SyncFileV2.encrypt(const [1, 2], key: key, stem: stem);
    expect(
      () => SyncFileV2.decrypt(
        sealed,
        key: key,
        stem: 'device-a_1700000000001',
      ),
      throwsSyncFile(SyncFileError.authFailed),
    );
  });

  test('the cached key round-trips through secure-storage form', () {
    final restored = SyncKey.fromStorage(key.toStorage())!;
    expect(restored.keyId, key.keyId);
    expect(restored.dek, key.dek);
    expect(SyncKey.fromStorage('not json'), isNull);
    expect(SyncKey.fromStorage(null), isNull);
  });
}
