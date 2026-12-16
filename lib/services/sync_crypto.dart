import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;

/// Runs a crypto computation. Production code runs it on a background
/// isolate so key derivation and AES-GCM never block the UI isolate; tests
/// inject a runner that records the call and runs it inline.
///
/// The computation must only capture sendable values (bytes, strings, plain
/// data objects), never `this` of a service.
typedef SyncCryptoRunner = Future<T> Function<T>(T Function() computation);

Future<T> runSyncCryptoInIsolate<T>(T Function() computation) =>
    Isolate.run<T>(computation);

/// The shared sync key: a random 32-byte data-encryption key (DEK) and its
/// 16-byte id. Devices cache only this, never the passphrase.
class SyncKey {
  static const int keyIdLength = 16;
  static const int dekLength = 32;

  final Uint8List keyId;
  final Uint8List dek;

  SyncKey(this.keyId, this.dek) {
    if (keyId.length != keyIdLength || dek.length != dekLength) {
      throw ArgumentError('Invalid sync key length');
    }
  }

  factory SyncKey.generate() =>
      SyncKey(randomSyncBytes(keyIdLength), randomSyncBytes(dekLength));

  String get keyIdHex => hexEncode(keyId);

  String toStorage() =>
      jsonEncode({'keyId': keyIdHex, 'dek': base64Encode(dek)});

  static SyncKey? fromStorage(String? value) {
    if (value == null || value.isEmpty) return null;
    try {
      final map = jsonDecode(value) as Map<String, dynamic>;
      return SyncKey(
        hexDecode(map['keyId'] as String),
        base64Decode(map['dek'] as String),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Why a v2 sync file could not be opened.
enum SyncFileError {
  /// The file doesn't start with the `BNPB` magic: not a v2 file.
  notV2,

  /// Shorter than a header plus a GCM tag.
  truncated,

  /// A newer format version this build can't read.
  unsupportedVersion,

  /// Encrypted under a different sync key.
  wrongKey,

  /// The GCM tag didn't verify: wrong key, tampered, renamed or corrupt.
  authFailed,
}

class SyncFileException implements Exception {
  final SyncFileError error;
  const SyncFileException(this.error);

  @override
  String toString() => 'SyncFileException(${error.name})';
}

/// Format v2 of a sync delta file (`<deviceId>_<epochMs>_data.enc`):
///
/// | offset | bytes | field                                  |
/// |--------|-------|----------------------------------------|
/// | 0      | 4     | magic `BNPB`                           |
/// | 4      | 1     | format version `0x02`                  |
/// | 5      | 16    | keyId                                  |
/// | 21     | 12    | random nonce                           |
/// | 33     | n+16  | AES-256-GCM ciphertext, then the tag   |
///
/// The AAD is the 33 header bytes plus the file stem `<deviceId>_<epochMs>`,
/// so a renamed or copied file fails to decrypt.
class SyncFileV2 {
  SyncFileV2._();

  static const List<int> magic = [0x42, 0x4E, 0x50, 0x42]; // "BNPB"
  static const int version = 0x02;
  static const int nonceLength = 12;
  static const int tagLength = 16;
  static const int headerLength = 4 + 1 + SyncKey.keyIdLength + nonceLength;
  static const int minLength = headerLength + tagLength;

  /// Whether [bytes] start with the v2 magic (any version).
  static bool hasMagic(List<int> bytes) {
    if (bytes.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  static Uint8List encrypt(
    List<int> plaintext, {
    required SyncKey key,
    required String stem,
    Uint8List? nonce,
  }) {
    final n = nonce ?? randomSyncBytes(nonceLength);
    final header = Uint8List(headerLength)
      ..setRange(0, 4, magic)
      ..[4] = version
      ..setRange(5, 5 + SyncKey.keyIdLength, key.keyId)
      ..setRange(5 + SyncKey.keyIdLength, headerLength, n);
    final sealed = aes256GcmSeal(
      key: key.dek,
      nonce: n,
      plaintext: plaintext,
      aad: _aad(header, stem),
    );
    return Uint8List(headerLength + sealed.length)
      ..setRange(0, headerLength, header)
      ..setRange(headerLength, headerLength + sealed.length, sealed);
  }

  /// Reads the keyId of a v2 file without decrypting it.
  static Uint8List peekKeyId(Uint8List bytes) {
    _checkHeader(bytes);
    return Uint8List.sublistView(bytes, 5, 5 + SyncKey.keyIdLength);
  }

  static Uint8List decrypt(
    Uint8List bytes, {
    required SyncKey key,
    required String stem,
  }) {
    _checkHeader(bytes);
    final keyId = Uint8List.sublistView(bytes, 5, 5 + SyncKey.keyIdLength);
    if (!constantTimeEquals(keyId, key.keyId)) {
      throw const SyncFileException(SyncFileError.wrongKey);
    }
    final header = Uint8List.sublistView(bytes, 0, headerLength);
    final nonce = Uint8List.sublistView(
      bytes,
      5 + SyncKey.keyIdLength,
      headerLength,
    );
    try {
      return aes256GcmOpen(
        key: key.dek,
        nonce: Uint8List.fromList(nonce),
        sealed: Uint8List.sublistView(bytes, headerLength),
        aad: _aad(header, stem),
      );
    } catch (_) {
      throw const SyncFileException(SyncFileError.authFailed);
    }
  }

  static void _checkHeader(Uint8List bytes) {
    if (!hasMagic(bytes)) throw const SyncFileException(SyncFileError.notV2);
    if (bytes.length < minLength) {
      throw const SyncFileException(SyncFileError.truncated);
    }
    if (bytes[4] != version) {
      throw const SyncFileException(SyncFileError.unsupportedVersion);
    }
  }

  static Uint8List _aad(List<int> header, String stem) =>
      Uint8List.fromList([...header, ...utf8.encode(stem)]);
}

/// AES-256-GCM encryption: returns the ciphertext followed by the 16-byte
/// tag.
Uint8List aes256GcmSeal({
  required Uint8List key,
  required Uint8List nonce,
  required List<int> plaintext,
  required Uint8List aad,
}) =>
    _aesGcm(key)
        .encryptBytes(plaintext, iv: enc.IV(nonce), associatedData: aad)
        .bytes;

/// AES-256-GCM decryption of ciphertext followed by its tag. Throws if the
/// tag doesn't verify.
Uint8List aes256GcmOpen({
  required Uint8List key,
  required Uint8List nonce,
  required Uint8List sealed,
  required Uint8List aad,
}) =>
    Uint8List.fromList(
      _aesGcm(
        key,
      ).decryptBytes(enc.Encrypted(sealed),
          iv: enc.IV(nonce), associatedData: aad),
    );

enc.Encrypter _aesGcm(Uint8List key) =>
    enc.Encrypter(enc.AES(enc.Key(key), mode: enc.AESMode.gcm));

Uint8List randomSyncBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

String hexEncode(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List hexDecode(String hex) {
  if (hex.length.isOdd) throw const FormatException('Odd-length hex');
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}
