import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bnpb/services/sync_cipher.dart';

void main() {
  test('encrypts and decrypts a sync payload with the passphrase', () {
    final plaintext = jsonEncode({
      'version': 2,
      'contacts': [
        {'name': 'Ada'}
      ]
    });
    final envelope = SyncCipher.encryptPayload(plaintext, 'shared sync phrase');
    expect(envelope, contains(SyncCipher.format));
    expect(envelope.contains('Ada'), isFalse);
    final decoded = jsonDecode(envelope) as Map<String, dynamic>;
    expect(SyncCipher.isEncryptedEnvelope(decoded), isTrue);
    expect(SyncCipher.decryptPayload(decoded, 'shared sync phrase'), {
      'version': 2,
      'contacts': [
        {'name': 'Ada'}
      ],
    });
  });

  test('rejects a wrong passphrase', () {
    final envelope = jsonDecode(
      SyncCipher.encryptPayload('{"version":2}', 'right phrase'),
    ) as Map<String, dynamic>;
    expect(
      () => SyncCipher.decryptPayload(envelope, 'wrong phrase'),
      throwsA(isA<SyncCipherException>()),
    );
  });

  test('rejects tampered ciphertext', () {
    final envelope = jsonDecode(
      SyncCipher.encryptPayload('{"version":2}', 'right phrase'),
    ) as Map<String, dynamic>;
    final ciphertext = base64Decode(envelope['ciphertext'] as String);
    ciphertext[0] ^= 0xff;
    envelope['ciphertext'] = base64Encode(ciphertext);
    expect(
      () => SyncCipher.decryptPayload(envelope, 'right phrase'),
      throwsA(isA<SyncCipherException>()),
    );
  });
}
