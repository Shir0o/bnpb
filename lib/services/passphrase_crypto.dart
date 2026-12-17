import 'dart:convert';
import 'dart:typed_data';

import 'pbkdf2.dart';
import 'sync_crypto.dart';

/// Authenticated passphrase encryption for user-facing encrypted archives.
///
/// Uses PBKDF2-HMAC-SHA256 with a random salt and AES-256-GCM. The envelope
/// carries every parameter needed to decrypt, and the GCM tag rejects wrong
/// passphrases or tampered ciphertext.
class PassphraseCrypto {
  PassphraseCrypto._();

  static const String format = 'bnpb-encrypted-export-v1';
  static const String kdf = 'pbkdf2-hmac-sha256';
  static const int iterations = 120000;
  static const int minIterations = pbkdf2MinIterations;
  static const int maxIterations = pbkdf2MaxIterations;
  static const int _saltLength = 16;
  static const int _nonceLength = 12;

  static String encrypt(
    List<int> plaintext,
    String passphrase, {
    int iterationCount = iterations,
  }) {
    if (passphrase.isEmpty) {
      throw const PassphraseCryptoException('Passphrase is empty');
    }
    if (iterationCount < minIterations || iterationCount > maxIterations) {
      throw ArgumentError.value(iterationCount, 'iterationCount');
    }
    final salt = randomSyncBytes(_saltLength);
    final nonce = randomSyncBytes(_nonceLength);
    final key = pbkdf2HmacSha256(passphrase, salt, iterationCount);
    final aad = _aad(format, kdf, iterationCount, salt);
    final sealed = aes256GcmSeal(
      key: key,
      nonce: nonce,
      plaintext: plaintext,
      aad: aad,
    );
    return jsonEncode({
      'format': format,
      'kdf': kdf,
      'iterations': iterationCount,
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'ciphertext': base64Encode(sealed),
    });
  }

  static Uint8List decrypt(String envelope, String passphrase) {
    if (passphrase.isEmpty) {
      throw const PassphraseCryptoException('Passphrase is required');
    }
    try {
      final decoded = jsonDecode(envelope);
      if (decoded is! Map<String, dynamic> ||
          decoded['format'] != format ||
          decoded['kdf'] != kdf) {
        throw const PassphraseCryptoException('Unsupported encrypted archive');
      }
      final iterationCount = decoded['iterations'];
      if (iterationCount is! int ||
          iterationCount < minIterations ||
          iterationCount > maxIterations) {
        throw const PassphraseCryptoException(
          'Invalid encrypted archive parameters',
        );
      }
      final salt = base64Decode(decoded['salt'] as String);
      final nonce = base64Decode(decoded['nonce'] as String);
      final sealed = base64Decode(decoded['ciphertext'] as String);
      if (salt.length != _saltLength ||
          nonce.length != _nonceLength ||
          sealed.length < 16) {
        throw const PassphraseCryptoException(
          'Invalid encrypted archive parameters',
        );
      }
      final key = pbkdf2HmacSha256(passphrase, salt, iterationCount);
      return aes256GcmOpen(
        key: key,
        nonce: nonce,
        sealed: sealed,
        aad: _aad(format, kdf, iterationCount, salt),
      );
    } on PassphraseCryptoException {
      rethrow;
    } catch (_) {
      throw const PassphraseCryptoException(
        'Wrong passphrase or corrupted archive',
      );
    }
  }

  static Uint8List _aad(
    String format,
    String kdf,
    int iterations,
    List<int> salt,
  ) =>
      Uint8List.fromList([
        ...utf8.encode(format),
        ...utf8.encode(kdf),
        ...utf8.encode('$iterations'),
        ...salt,
      ]);
}

class PassphraseCryptoException implements Exception {
  final String message;
  const PassphraseCryptoException(this.message);

  @override
  String toString() => message;
}
