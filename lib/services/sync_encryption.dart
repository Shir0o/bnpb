import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'security_service.dart';
import 'sync_crypto.dart';
import 'sync_folder.dart';
import 'sync_key_file.dart';

/// Where this device stands with sync encryption, given its cached key and
/// the key file in the sync folder.
enum SyncEncryptionStatus {
  /// No key file and no key: plaintext sync, as before encryption existed.
  off,

  /// No key file, but this device still has a format-v1 sync passphrase.
  /// Sync keeps reading and writing v1 files until encryption is turned on.
  legacyV1,

  /// The cached key matches the folder's key file: encrypted sync.
  on,

  /// The folder has a key file but this device has no key. Sync is paused
  /// until the passphrase or recovery code is entered.
  locked,

  /// The cached key doesn't match the folder's key file. Sync is stopped.
  keyMismatch,

  /// This device has used a sync key but the folder has no key file. It keeps
  /// encrypting (if it still has the key) and asks the user to restore the
  /// key file or confirm turning encryption off.
  keyFileMissing,
}

class SyncEncryptionState {
  final SyncEncryptionStatus status;

  /// The key to encrypt and decrypt with ([SyncEncryptionStatus.on], or
  /// [SyncEncryptionStatus.keyFileMissing] when this device has the key).
  final SyncKey? key;

  /// The format-v1 passphrase ([SyncEncryptionStatus.legacyV1] only).
  final String? legacyPassphrase;

  /// The keyId of the folder's winning key file, if any.
  final String? folderKeyId;

  final bool folderHasRecoveryCode;

  const SyncEncryptionState(
    this.status, {
    this.key,
    this.legacyPassphrase,
    this.folderKeyId,
    this.folderHasRecoveryCode = false,
  });

  /// Whether import and export must not run.
  bool get paused =>
      status == SyncEncryptionStatus.locked ||
      status == SyncEncryptionStatus.keyMismatch ||
      (status == SyncEncryptionStatus.keyFileMissing && key == null);

  /// Changes whenever files skipped under the old state may now be readable.
  String get marker => '${status.name}:${key?.keyIdHex ?? folderKeyId ?? ''}';
}

/// Thrown by [SyncEncryptionService.enable] when another device created a key
/// file at the same time with a different passphrase.
class SyncKeyConflictException extends SyncKeyFileException {
  const SyncKeyConflictException()
      : super('Another device turned on sync encryption at the same time. '
            'Enter the passphrase you used there.');
}

class SyncEnableResult {
  /// The recovery code to show once, or null if none was created (or this
  /// device joined a key another device created at the same time).
  final String? recoveryCode;
  final SyncKey key;

  const SyncEnableResult(this.key, {this.recoveryCode});
}

/// Manages the sync key: the key file in the sync folder and the {keyId,
/// DEK} cached in secure storage. Key derivation always runs through
/// [runCrypto], off the UI isolate.
class SyncEncryptionService {
  /// keyId of the last sync key this device used. Not secret. Lets a device
  /// notice the key file disappearing even if its cached key can't be read.
  static const knownKeyIdPref = 'sync_encryption_key_id';

  SyncEncryptionService({
    SyncCryptoRunner? runCrypto,
    this.kdf = argon2idKdf,
    this.passphraseParams = SyncKdfParams.passphrase,
    this.recoveryParams = SyncKdfParams.recoveryCode,
  }) : runCrypto = runCrypto ?? runSyncCryptoInIsolate;

  final SyncCryptoRunner runCrypto;
  final SyncKdf kdf;
  final SyncKdfParams passphraseParams;
  final SyncKdfParams recoveryParams;

  // keyIds already tried with the v1 passphrase this session, so a failing
  // passphrase doesn't rerun the KDF on every sync.
  final Set<String> _legacyUnlockTried = {};

  // Parsed key files by entry id and createdTime, so a live sync doesn't
  // re-download an unchanged key file.
  final Map<String, (DateTime?, SyncKeyFile)> _keyFileCache = {};

  SecurityService get _security => SecurityService();

  /// Valid key files in [folder], earliest first. The earliest decides the
  /// folder's key; damaged or unsupported files are ignored.
  Future<List<(SyncFolderEntry, SyncKeyFile)>> readKeyFiles(
    SyncFolder folder,
  ) async {
    final entries = (await folder.list(nameContains: 'bnpb-sync-key'))
        .where((e) => SyncKeyFile.isKeyFileName(e.name))
        .toList();
    final result = <(SyncFolderEntry, SyncKeyFile)>[];
    for (final entry in entries) {
      final cached = _keyFileCache[entry.id];
      if (cached != null && cached.$1 == entry.createdTime) {
        result.add((entry, cached.$2));
        continue;
      }
      try {
        final file = SyncKeyFile.parse(await folder.read(entry));
        _keyFileCache[entry.id] = (entry.createdTime, file);
        result.add((entry, file));
      } on SyncKeyFileException catch (e) {
        debugPrint('Ignoring sync key file ${entry.name}: $e');
      }
    }
    result.sort((a, b) {
      final at = a.$1.createdTime ?? a.$2.createdAt;
      final bt = b.$1.createdTime ?? b.$2.createdAt;
      final byTime = at.compareTo(bt);
      return byTime != 0 ? byTime : a.$1.id.compareTo(b.$1.id);
    });
    return result;
  }

  Future<SyncKey?> _cachedKey() async {
    try {
      return await _security.getSyncKey();
    } catch (_) {
      return null;
    }
  }

  Future<String?> _legacyPassphrase() async {
    try {
      return await _security.getSyncPassphrase();
    } catch (_) {
      return null;
    }
  }

  Future<void> _deleteLegacyPassphrase() async {
    try {
      await _security.setSyncPassphrase(null);
    } catch (_) {}
  }

  Future<void> _storeKey(SyncKey key) async {
    await _security.setSyncKey(key);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(knownKeyIdPref, key.keyIdHex);
  }

  /// Works out this device's encryption state for [folder]. If the folder
  /// has a key file, this device has no key, and a v1 passphrase is stored,
  /// tries that passphrase once (off the UI isolate).
  Future<SyncEncryptionState> resolve(SyncFolder folder) async {
    final files = await readKeyFiles(folder);
    final cached = await _cachedKey();
    final prefs = await SharedPreferences.getInstance();
    final knownKeyId = prefs.getString(knownKeyIdPref);

    if (files.isEmpty) {
      if (cached != null || knownKeyId != null) {
        return SyncEncryptionState(
          SyncEncryptionStatus.keyFileMissing,
          key: cached,
        );
      }
      final legacy = await _legacyPassphrase();
      if (legacy != null) {
        return SyncEncryptionState(
          SyncEncryptionStatus.legacyV1,
          legacyPassphrase: legacy,
        );
      }
      return const SyncEncryptionState(SyncEncryptionStatus.off);
    }

    final winner = files.first.$2;
    final hasRecovery = winner.hasRecoverySlot;
    if (cached != null) {
      if (constantTimeEquals(cached.keyId, winner.keyId)) {
        if (knownKeyId != cached.keyIdHex) {
          await prefs.setString(knownKeyIdPref, cached.keyIdHex);
        }
        return SyncEncryptionState(
          SyncEncryptionStatus.on,
          key: cached,
          folderKeyId: winner.keyIdHex,
          folderHasRecoveryCode: hasRecovery,
        );
      }
      return SyncEncryptionState(
        SyncEncryptionStatus.keyMismatch,
        folderKeyId: winner.keyIdHex,
        folderHasRecoveryCode: hasRecovery,
      );
    }

    final legacy = await _legacyPassphrase();
    if (legacy != null && !_legacyUnlockTried.contains(winner.keyIdHex)) {
      try {
        final key = await unlock(folder, passphrase: legacy);
        return SyncEncryptionState(
          SyncEncryptionStatus.on,
          key: key,
          folderKeyId: winner.keyIdHex,
          folderHasRecoveryCode: hasRecovery,
        );
      } on SyncKeyFileException {
        // Different passphrase: the user has to enter the new one.
        _legacyUnlockTried.add(winner.keyIdHex);
      }
    }
    return SyncEncryptionState(
      SyncEncryptionStatus.locked,
      folderKeyId: winner.keyIdHex,
      folderHasRecoveryCode: hasRecovery,
    );
  }

  /// Turns encryption on for [folder]: creates a random sync key, wraps it
  /// under [passphrase] (and a new recovery code if asked), writes the key
  /// file, and caches the key once this device's file is confirmed as the
  /// earliest one.
  Future<SyncEnableResult> enable(
    SyncFolder folder,
    String passphrase, {
    bool createRecoveryCode = true,
  }) async {
    _checkPassphrase(passphrase);
    if ((await readKeyFiles(folder)).isNotEmpty) {
      throw const SyncKeyFileException(
        'Sync encryption is already on. Enter its passphrase instead.',
      );
    }
    final key = SyncKey.generate();
    final slots = [
      await _wrap(
        runCrypto,
        key,
        SyncKeySlotType.passphrase,
        syncPassphraseSecret(passphrase),
        passphraseParams,
        kdf,
      ),
    ];
    String? recoveryCode;
    if (createRecoveryCode) {
      final code = SyncRecoveryCode.generate();
      slots.add(
        await _wrap(
          runCrypto,
          key,
          SyncKeySlotType.recovery,
          code,
          recoveryParams,
          kdf,
        ),
      );
      recoveryCode = SyncRecoveryCode.format(code);
    }
    final file = SyncKeyFile(
      keyId: key.keyId,
      createdAt: DateTime.now().toUtc(),
      slots: slots,
    );
    final created = await folder.create(SyncKeyFile.fileName, file.encode());

    // Two devices may have turned encryption on at once: the earliest key
    // file wins, and nothing is encrypted under a key that lost.
    final winner = (await readKeyFiles(folder)).firstOrNull;
    if (winner != null && !constantTimeEquals(winner.$2.keyId, key.keyId)) {
      await folder.delete(created);
      _keyFileCache.remove(created.id);
      try {
        final joined = await unlock(folder, passphrase: passphrase);
        return SyncEnableResult(joined);
      } on SyncKeyUnlockException {
        throw const SyncKeyConflictException();
      }
    }
    await _storeKey(key);
    return SyncEnableResult(key, recoveryCode: recoveryCode);
  }

  /// Unlocks the folder's key with [passphrase] or [recoveryCode] and caches
  /// it, replacing any other cached key. Deletes a stored v1 passphrase.
  Future<SyncKey> unlock(
    SyncFolder folder, {
    String? passphrase,
    String? recoveryCode,
  }) async {
    final files = await readKeyFiles(folder);
    if (files.isEmpty) {
      throw const SyncKeyFileException('The sync folder has no sync key');
    }
    final Uint8List secret;
    final SyncKeySlotType type;
    if (recoveryCode != null) {
      final parsed = SyncRecoveryCode.parse(recoveryCode);
      if (parsed == null) {
        throw const SyncKeyFileException("That isn't a valid recovery code");
      }
      secret = parsed;
      type = SyncKeySlotType.recovery;
    } else {
      secret = syncPassphraseSecret(passphrase ?? '');
      type = SyncKeySlotType.passphrase;
    }
    // A passphrase change writes a new file for the same key before deleting
    // the old one, so try every file of the winning key, newest first.
    final winnerId = files.first.$2.keyIdHex;
    final candidates =
        files.where((f) => f.$2.keyIdHex == winnerId).toList().reversed;
    SyncKeyFileException? lastError;
    for (final (_, file) in candidates) {
      try {
        final key = await _unlock(runCrypto, file, type, secret, kdf);
        await _storeKey(key);
        await _deleteLegacyPassphrase();
        return key;
      } on SyncKeyFileException catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? const SyncKeyUnlockException();
  }

  /// Sets a new passphrase for the cached key: re-wraps the key under a new
  /// salt and replaces the folder's key file (or restores a missing one).
  /// Delta files are not touched. Returns a new recovery code when a missing
  /// key file was restored with one.
  Future<String?> setPassphrase(
    SyncFolder folder,
    String passphrase, {
    bool createRecoveryCodeIfMissing = true,
  }) async {
    _checkPassphrase(passphrase);
    final key = await _cachedKey();
    if (key == null) {
      throw const SyncKeyFileException('This device has no sync key');
    }
    final files = await readKeyFiles(folder);
    if (files.isNotEmpty &&
        !constantTimeEquals(files.first.$2.keyId, key.keyId)) {
      throw const SyncKeyFileException(
        "This device's sync key doesn't match the sync folder",
      );
    }
    final same = files.where((f) => constantTimeEquals(f.$2.keyId, key.keyId));
    final slot = await _wrap(
      runCrypto,
      key,
      SyncKeySlotType.passphrase,
      syncPassphraseSecret(passphrase),
      passphraseParams,
      kdf,
    );
    var file = same.isNotEmpty
        ? same.last.$2.withPassphraseSlot(slot)
        : SyncKeyFile(
            keyId: key.keyId,
            createdAt: DateTime.now().toUtc(),
            slots: [slot],
          );
    String? recoveryCode;
    if (!file.hasRecoverySlot && createRecoveryCodeIfMissing) {
      final code = SyncRecoveryCode.generate();
      file = SyncKeyFile(
        keyId: file.keyId,
        createdAt: file.createdAt,
        slots: [
          ...file.slots,
          await _wrap(
            runCrypto,
            key,
            SyncKeySlotType.recovery,
            code,
            recoveryParams,
            kdf,
          ),
        ],
      );
      recoveryCode = SyncRecoveryCode.format(code);
    }
    final created = await folder.create(SyncKeyFile.fileName, file.encode());
    for (final (entry, _) in same) {
      if (entry.id == created.id) continue;
      await folder.delete(entry);
      _keyFileCache.remove(entry.id);
    }
    _keyFileCache.remove(created.id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(knownKeyIdPref, key.keyIdHex);
    return recoveryCode;
  }

  /// Deletes every key file in [folder] (after the reverse migration).
  Future<void> deleteKeyFiles(SyncFolder folder) async {
    for (final (entry, _) in await readKeyFiles(folder)) {
      await folder.delete(entry);
      _keyFileCache.remove(entry.id);
    }
  }

  /// Forgets this device's sync key, the known keyId and any v1 passphrase:
  /// the device goes back to plaintext sync.
  Future<void> forgetKey() async {
    await _security.setSyncKey(null);
    await _deleteLegacyPassphrase();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(knownKeyIdPref);
    _legacyUnlockTried.clear();
  }

  static void _checkPassphrase(String passphrase) {
    if (passphrase.trim().length < kSyncPassphraseMinLength) {
      throw const SyncKeyFileException(
        'Use a sync passphrase of at least $kSyncPassphraseMinLength '
        'characters',
      );
    }
  }

  // Static so the closures sent to the crypto isolate capture only these
  // arguments, never a service instance.
  static Future<SyncKeySlot> _wrap(
    SyncCryptoRunner run,
    SyncKey key,
    SyncKeySlotType type,
    Uint8List secret,
    SyncKdfParams params,
    SyncKdf kdf,
  ) =>
      run(() => SyncKeyFile.wrap(key, type, secret, params, kdf: kdf));

  static Future<SyncKey> _unlock(
    SyncCryptoRunner run,
    SyncKeyFile file,
    SyncKeySlotType type,
    Uint8List secret,
    SyncKdf kdf,
  ) {
    file.checkUnlockable(type);
    return run(() => file.unlock(type, secret, kdf: kdf));
  }
}
