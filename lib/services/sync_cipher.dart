import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart';

/// Passphrase-based encryption for synced delta payloads.
///
/// The sync folder/Drive is transport, not a trust boundary: every exported
/// `*_data.json` envelope is encrypted with a key derived from the shared sync
/// passphrase. Legacy plaintext deltas remain readable by the coordinator.
class SyncCipher {
  SyncCipher._();

  static const String format = 'bnpb-sync-encrypted-v1';
  static const String kdf = 'pbkdf2-hmac-sha256';
  static const int defaultIterations = 120000;
  static const int _saltLength = 16;
  static const int _ivLength = 16;

  static String encryptPayload(String plaintext, String passphrase) {
    if (passphrase.isEmpty) {
      throw const SyncCipherException('Sync passphrase is empty');
    }
    final salt = _randomBytes(_saltLength);
    final iv = IV.fromSecureRandom(_ivLength);
    final keys = _deriveKeys(passphrase, salt, defaultIterations);
    final encrypter = Encrypter(
      AES(Key(Uint8List.fromList(keys.sublist(0, 32))), mode: AESMode.cbc),
    );
    final encrypted = encrypter.encrypt(plaintext, iv: iv);
    final mac = _mac(
      keys.sublist(32),
      salt: salt,
      iv: iv.bytes,
      ciphertext: encrypted.bytes,
    );
    return jsonEncode({
      'format': format,
      'kdf': kdf,
      'iterations': defaultIterations,
      'salt': base64Encode(salt),
      'iv': base64Encode(iv.bytes),
      'ciphertext': base64Encode(encrypted.bytes),
      'mac': base64Encode(mac),
    });
  }

  static bool isEncryptedEnvelope(Object? value) {
    return value is Map && value['format'] == format;
  }

  static Map<String, dynamic> decryptPayload(
    Map<String, dynamic> envelope,
    String passphrase,
  ) {
    if (passphrase.isEmpty) {
      throw const SyncCipherException('Sync passphrase is required');
    }
    if (envelope['format'] != format || envelope['kdf'] != kdf) {
      throw const SyncCipherException('Unsupported sync file');
    }
    final iterations = envelope['iterations'];
    if (iterations is! int || iterations < 10000 || iterations > 2000000) {
      throw const SyncCipherException('Invalid sync file parameters');
    }
    try {
      final salt = base64Decode(envelope['salt'] as String);
      final iv = base64Decode(envelope['iv'] as String);
      final ciphertext = base64Decode(envelope['ciphertext'] as String);
      final mac = base64Decode(envelope['mac'] as String);
      final keys = _deriveKeys(passphrase, salt, iterations);
      final expected = _mac(
        keys.sublist(32),
        salt: salt,
        iv: iv,
        ciphertext: ciphertext,
      );
      if (!_constantTimeEquals(expected, mac)) {
        throw const SyncCipherException('Wrong sync passphrase or corrupted file');
      }
      final encrypter = Encrypter(
        AES(Key(Uint8List.fromList(keys.sublist(0, 32))), mode: AESMode.cbc),
      );
      final plain = encrypter.decrypt(
        Encrypted(Uint8List.fromList(ciphertext)),
        iv: IV(Uint8List.fromList(iv)),
      );
      final decoded = jsonDecode(plain);
      if (decoded is! Map<String, dynamic>) {
        throw const SyncCipherException('Invalid sync payload');
      }
      return decoded;
    } on SyncCipherException {
      rethrow;
    } catch (_) {
      throw const SyncCipherException('Wrong sync passphrase or corrupted file');
    }
  }

  static List<int> _deriveKeys(
    String passphrase,
    List<int> salt,
    int iterations,
  ) {
    final hmac = Hmac(sha256, utf8.encode(passphrase));
    List<int> block(int index) {
      var u = hmac
          .convert([
            ...salt,
            (index >> 24) & 0xff,
            (index >> 16) & 0xff,
            (index >> 8) & 0xff,
            index & 0xff,
          ])
          .bytes;
      final out = List<int>.from(u);
      for (var round = 1; round < iterations; round++) {
        u = hmac.convert(u).bytes;
        for (var i = 0; i < out.length; i++) {
          out[i] ^= u[i];
        }
      }
      return out;
    }

    // 64 bytes: first half AES-256 key, second half HMAC-SHA256 key.
    return [...block(1), ...block(2)];
  }

  static List<int> _mac(
    List<int> macKey, {
    required List<int> salt,
    required List<int> iv,
    required List<int> ciphertext,
  }) {
    return Hmac(sha256, macKey)
        .convert([...utf8.encode(format), ...salt, ...iv, ...ciphertext])
        .bytes;
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static List<int> _randomBytes(int length) =>
      IV.fromSecureRandom(length).bytes.toList();
}

class SyncCipherException implements Exception {
  final String message;
  const SyncCipherException(this.message);

  @override
  String toString() => message;
}
