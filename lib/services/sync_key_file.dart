import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/key_derivators/api.dart' show Argon2Parameters;
import 'package:pointycastle/key_derivators/argon2.dart';

import 'sync_crypto.dart';

/// Argon2id cost for one key-file slot. Memory is in KiB.
class SyncKdfParams {
  final int memoryKiB;
  final int iterations;
  final int parallelism;

  const SyncKdfParams({
    required this.memoryKiB,
    required this.iterations,
    this.parallelism = 1,
  });

  /// Passphrase slots: 64 MiB, t=3, p=1. Runs once per device, off the UI
  /// isolate.
  static const passphrase = SyncKdfParams(memoryKiB: 65536, iterations: 3);

  /// Recovery-code slots. The code is 128 random bits, so a slow KDF adds
  /// nothing; this is the cheapest cost the reader accepts.
  static const recoveryCode = SyncKdfParams(
    memoryKiB: minMemoryKiB,
    iterations: minIterations,
  );

  // Bounds the reader checks before running the KDF, so a planted key file
  // can't force a huge (or trivially cheap) derivation. With at most
  // [SyncKeyFile.maxSlotsPerType] slots tried in each of
  // [SyncKeyFile.maxFilesTried] files, an unlock costs at most four
  // derivations of 128 MiB and 6 passes.
  static const int minMemoryKiB = 19 * 1024;
  static const int maxMemoryKiB = 128 * 1024;
  static const int minIterations = 2;
  static const int maxIterations = 6;
  static const int minParallelism = 1;
  static const int maxParallelism = 4;

  bool get inBounds =>
      memoryKiB >= minMemoryKiB &&
      memoryKiB <= maxMemoryKiB &&
      iterations >= minIterations &&
      iterations <= maxIterations &&
      parallelism >= minParallelism &&
      parallelism <= maxParallelism;
}

/// Derives a 32-byte key-encryption key. Must be a top-level or static
/// function so it can be sent to a background isolate.
typedef SyncKdf = Uint8List Function(
  Uint8List secret,
  Uint8List salt,
  SyncKdfParams params,
);

Uint8List argon2idKdf(Uint8List secret, Uint8List salt, SyncKdfParams params) {
  final generator = Argon2BytesGenerator()
    ..init(
      Argon2Parameters(
        Argon2Parameters.ARGON2_id,
        salt,
        desiredKeyLength: 32,
        iterations: params.iterations,
        memory: params.memoryKiB,
        lanes: params.parallelism,
        version: Argon2Parameters.ARGON2_VERSION_13,
      ),
    );
  return generator.process(secret);
}

enum SyncKeySlotType { passphrase, recovery }

class SyncKeyFileException implements Exception {
  final String message;
  const SyncKeyFileException(this.message);

  @override
  String toString() => message;
}

/// A key file written by a newer BNPB: this build can't use it, and must not
/// treat the folder as unencrypted either.
class SyncKeyFileNewerVersionException extends SyncKeyFileException {
  const SyncKeyFileNewerVersionException()
      : super('The sync key file needs a newer version of BNPB');
}

/// The passphrase or recovery code didn't unwrap any slot.
class SyncKeyUnlockException extends SyncKeyFileException {
  const SyncKeyUnlockException()
      : super(
          "That passphrase doesn't match the sync key used by your other "
          'devices',
        );
}

class SyncKeySlot {
  final SyncKeySlotType type;
  final SyncKdfParams params;
  final Uint8List salt;
  final Uint8List nonce;
  final Uint8List wrapped;

  const SyncKeySlot({
    required this.type,
    required this.params,
    required this.salt,
    required this.nonce,
    required this.wrapped,
  });

  static const int saltLength = 16;
  static const int nonceLength = 12;
  static const int wrappedLength = SyncKey.dekLength + 16;

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'kdf': 'argon2id',
        'm': params.memoryKiB,
        't': params.iterations,
        'p': params.parallelism,
        'salt': base64Encode(salt),
        'nonce': base64Encode(nonce),
        'wrapped': base64Encode(wrapped),
      };

  static SyncKeySlot fromJson(Map<String, dynamic> json) {
    final type =
        SyncKeySlotType.values.where((t) => t.name == json['type']).firstOrNull;
    if (type == null || json['kdf'] != 'argon2id') {
      throw const SyncKeyFileException('Unsupported key slot');
    }
    final m = json['m'], t = json['t'], p = json['p'];
    if (m is! int || t is! int || p is! int) {
      throw const SyncKeyFileException('Invalid key slot parameters');
    }
    final slot = SyncKeySlot(
      type: type,
      params: SyncKdfParams(memoryKiB: m, iterations: t, parallelism: p),
      salt: base64Decode(json['salt'] as String),
      nonce: base64Decode(json['nonce'] as String),
      wrapped: base64Decode(json['wrapped'] as String),
    );
    if (slot.salt.length != saltLength ||
        slot.nonce.length != nonceLength ||
        slot.wrapped.length != wrappedLength) {
      throw const SyncKeyFileException('Invalid key slot');
    }
    return slot;
  }
}

/// `bnpb-sync-key.json`: the random sync key (DEK), wrapped under a
/// passphrase-derived key (and optionally a recovery code), stored in the
/// sync folder. Without the passphrase or recovery code the file is useless.
class SyncKeyFile {
  static const String fileName = 'bnpb-sync-key.json';
  static const String format = 'bnpb-sync-key';
  static const int formatVersion = 1;

  /// A key file has at most this many slots of each type. This build writes
  /// one; a file with more is rejected as damaged.
  static const int maxSlotsPerType = 2;

  /// An unlock tries at most this many key files for the folder's key (a
  /// passphrase change briefly leaves two).
  static const int maxFilesTried = 2;

  final Uint8List keyId;
  final DateTime createdAt;
  final List<SyncKeySlot> slots;

  SyncKeyFile({
    required this.keyId,
    required this.createdAt,
    required this.slots,
  });

  String get keyIdHex => hexEncode(keyId);

  bool get hasRecoverySlot =>
      slots.any((s) => s.type == SyncKeySlotType.recovery);

  /// Whether [name] looks like a key file, including copies a file-sync
  /// client may create on conflict (`bnpb-sync-key (1).json`).
  static bool isKeyFileName(String name) =>
      name.startsWith('bnpb-sync-key') && name.endsWith('.json');

  List<int> encode() => utf8.encode(
        jsonEncode({
          'format': format,
          'version': formatVersion,
          'keyId': keyIdHex,
          'createdAt': createdAt.toUtc().toIso8601String(),
          'slots': slots.map((s) => s.toJson()).toList(),
        }),
      );

  static SyncKeyFile parse(List<int> bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map<String, dynamic> || json['format'] != format) {
        throw const SyncKeyFileException('Unsupported sync key file');
      }
      final version = json['version'];
      if (version is int && version > formatVersion) {
        throw const SyncKeyFileNewerVersionException();
      }
      if (version != formatVersion) {
        throw const SyncKeyFileException('Unsupported sync key file');
      }
      final keyId = hexDecode(json['keyId'] as String);
      if (keyId.length != SyncKey.keyIdLength) {
        throw const SyncKeyFileException('Invalid sync key id');
      }
      final slots = (json['slots'] as List)
          .map((s) => SyncKeySlot.fromJson(Map<String, dynamic>.from(s)))
          .toList();
      if (slots.isEmpty) {
        throw const SyncKeyFileException('Sync key file has no slots');
      }
      for (final type in SyncKeySlotType.values) {
        if (slots.where((s) => s.type == type).length > maxSlotsPerType) {
          throw const SyncKeyFileException('Sync key file has too many slots');
        }
      }
      return SyncKeyFile(
        keyId: keyId,
        createdAt: DateTime.parse(json['createdAt'] as String),
        slots: slots,
      );
    } on SyncKeyFileException {
      rethrow;
    } catch (_) {
      throw const SyncKeyFileException('Damaged sync key file');
    }
  }

  /// Wraps [key] for a new slot. Runs the KDF; call through a crypto runner.
  static SyncKeySlot wrap(
    SyncKey key,
    SyncKeySlotType type,
    Uint8List secret,
    SyncKdfParams params, {
    SyncKdf kdf = argon2idKdf,
  }) {
    final salt = randomSyncBytes(SyncKeySlot.saltLength);
    final nonce = randomSyncBytes(SyncKeySlot.nonceLength);
    final kek = kdf(secret, salt, params);
    final sealed = aes256GcmSeal(
      key: kek,
      nonce: nonce,
      plaintext: key.dek,
      aad: _slotAad(key.keyId, type, params, salt),
    );
    return SyncKeySlot(
      type: type,
      params: params,
      salt: salt,
      nonce: nonce,
      wrapped: sealed,
    );
  }

  /// Tries every slot of [type] with [secret]. Parameter bounds are checked
  /// before any KDF runs. Runs the KDF; call through a crypto runner.
  SyncKey unlock(
    SyncKeySlotType type,
    Uint8List secret, {
    SyncKdf kdf = argon2idKdf,
  }) {
    for (final slot in checkUnlockable(type)) {
      final kek = kdf(secret, slot.salt, slot.params);
      try {
        final dek = aes256GcmOpen(
          key: kek,
          nonce: slot.nonce,
          sealed: slot.wrapped,
          aad: _slotAad(keyId, type, slot.params, slot.salt),
        );
        return SyncKey(keyId, dek);
      } catch (_) {
        continue;
      }
    }
    throw const SyncKeyUnlockException();
  }

  /// The slots of [type], after checking their KDF parameters are within
  /// bounds. Throws without running any KDF otherwise.
  List<SyncKeySlot> checkUnlockable(SyncKeySlotType type) {
    final candidates = slots.where((s) => s.type == type).toList();
    if (candidates.isEmpty) {
      throw SyncKeyFileException(
        type == SyncKeySlotType.recovery
            ? 'This sync key has no recovery code'
            : 'This sync key has no passphrase',
      );
    }
    if (candidates.any((s) => !s.params.inBounds)) {
      throw const SyncKeyFileException(
        'Sync key file uses unsupported key-derivation settings',
      );
    }
    return candidates;
  }

  /// A copy with the passphrase slot(s) replaced by [slot]; other slots are
  /// kept.
  SyncKeyFile withPassphraseSlot(SyncKeySlot slot) => SyncKeyFile(
        keyId: keyId,
        createdAt: createdAt,
        slots: [
          slot,
          ...slots.where((s) => s.type != SyncKeySlotType.passphrase)
        ],
      );

  static Uint8List _slotAad(
    Uint8List keyId,
    SyncKeySlotType type,
    SyncKdfParams params,
    Uint8List salt,
  ) =>
      Uint8List.fromList(
        utf8.encode(
          [
            format,
            formatVersion,
            hexEncode(keyId),
            type.name,
            'argon2id',
            params.memoryKiB,
            params.iterations,
            params.parallelism,
            base64Encode(salt),
          ].join('|'),
        ),
      );
}

/// The secret bytes for a passphrase slot. Leading and trailing whitespace is
/// ignored, as in the earlier sync passphrase.
Uint8List syncPassphraseSecret(String passphrase) =>
    Uint8List.fromList(utf8.encode(passphrase.trim()));

/// Minimum sync passphrase length.
const int kSyncPassphraseMinLength = 12;

/// Recovery codes: 128 random bits shown once as 26 base32 characters.
class SyncRecoveryCode {
  SyncRecoveryCode._();

  static const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  static const int byteLength = 16;
  static const int length = 26;

  static Uint8List generate() => randomSyncBytes(byteLength);

  /// `XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XX`
  static String format(Uint8List bytes) {
    final raw = _encode(bytes);
    final groups = <String>[];
    for (var i = 0; i < raw.length; i += 4) {
      groups.add(raw.substring(i, i + 4 > raw.length ? raw.length : i + 4));
    }
    return groups.join('-');
  }

  /// Parses a typed code, ignoring case, spaces and dashes. Returns null if
  /// it isn't a valid code.
  static Uint8List? parse(String input) {
    final cleaned = input.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
    if (cleaned.length != length) return null;
    var buffer = 0;
    var bits = 0;
    final out = <int>[];
    for (final char in cleaned.split('')) {
      final value = _alphabet.indexOf(char);
      if (value < 0) return null;
      buffer = (buffer << 5) | value;
      bits += 5;
      if (bits >= 8) {
        bits -= 8;
        out.add((buffer >> bits) & 0xff);
        buffer &= (1 << bits) - 1;
      }
    }
    if (out.length != byteLength) return null;
    return Uint8List.fromList(out);
  }

  static String _encode(Uint8List bytes) {
    final out = StringBuffer();
    var buffer = 0;
    var bits = 0;
    for (final byte in bytes) {
      buffer = (buffer << 8) | byte;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        out.write(_alphabet[(buffer >> bits) & 31]);
      }
      buffer &= (1 << bits) - 1;
    }
    if (bits > 0) out.write(_alphabet[(buffer << (5 - bits)) & 31]);
    return out.toString();
  }
}
