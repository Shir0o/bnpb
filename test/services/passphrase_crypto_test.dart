import 'dart:convert';
import 'dart:typed_data';

import 'package:bnpb/services/passphrase_crypto.dart';
import 'package:bnpb/services/pbkdf2.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PBKDF2-HMAC-SHA256 matches RFC 6070-derived vectors', () {
    expect(
      _hex(pbkdf2HmacSha256('password', utf8.encode('salt'), 1)),
      '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
    );
    expect(
      _hex(pbkdf2HmacSha256('password', utf8.encode('salt'), 2)),
      'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
    );
  });

  test('round-trips bytes with PBKDF2 and AES-256-GCM', () {
    final plaintext = utf8.encode('private contact export');
    final envelope = PassphraseCrypto.encrypt(
      plaintext,
      'correct horse battery staple',
      iterationCount: 10000,
    );

    final map = jsonDecode(envelope) as Map<String, dynamic>;
    expect(map['format'], PassphraseCrypto.format);
    expect(map['kdf'], 'pbkdf2-hmac-sha256');
    expect(map['iterations'], 10000);
    expect(base64Decode(map['salt'] as String), hasLength(16));
    expect(base64Decode(map['nonce'] as String), hasLength(12));
    expect(envelope.contains('private contact export'), isFalse);

    final decrypted = PassphraseCrypto.decrypt(
      envelope,
      'correct horse battery staple',
    );
    expect(utf8.decode(decrypted), 'private contact export');
  });

  test('uses a fresh random salt and nonce per encryption', () {
    final first = jsonDecode(
      PassphraseCrypto.encrypt([1, 2, 3], 'pass', iterationCount: 10000),
    ) as Map<String, dynamic>;
    final second = jsonDecode(
      PassphraseCrypto.encrypt([1, 2, 3], 'pass', iterationCount: 10000),
    ) as Map<String, dynamic>;

    expect(first['salt'], isNot(second['salt']));
    expect(first['nonce'], isNot(second['nonce']));
    expect(first['ciphertext'], isNot(second['ciphertext']));
  });

  test('rejects a wrong passphrase', () {
    final envelope = PassphraseCrypto.encrypt(
      [1, 2, 3],
      'right',
      iterationCount: 10000,
    );

    expect(
      () => PassphraseCrypto.decrypt(envelope, 'wrong'),
      throwsA(isA<PassphraseCryptoException>()),
    );
  });

  test('rejects tampered ciphertext', () {
    final envelope = PassphraseCrypto.encrypt(
      [1, 2, 3],
      'right',
      iterationCount: 10000,
    );
    final map = jsonDecode(envelope) as Map<String, dynamic>;
    final sealed = base64Decode(map['ciphertext'] as String);
    final tampered = Uint8List.fromList(sealed)..[0] ^= 0xff;
    map['ciphertext'] = base64Encode(tampered);
    final tamperedEnvelope = jsonEncode(map);

    expect(
      () => PassphraseCrypto.decrypt(tamperedEnvelope, 'right'),
      throwsA(isA<PassphraseCryptoException>()),
    );
  });
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
