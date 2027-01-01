import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'security_service.dart';
import 'sync_coordinator.dart';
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

  /// This device has used or seen a sync key but the folder has no key file.
  /// It keeps encrypting (if it has the key; otherwise sync is paused) and
  /// asks the user to restore the key file or confirm turning encryption off.
  /// Never falls back to unencrypted sync on its own.
  keyFileMissing,

  /// The folder's only key files can't be read (damaged or cut short). Sync
  /// is paused rather than treated as unencrypted.
  keyFileDamaged,

  /// The folder has a key file from a newer BNPB. Sync is paused until this
  /// device is updated.
  needsNewerApp,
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

  /// Whether the user explicitly agreed that sync may run without encryption
  /// while [status] is [SyncEncryptionStatus.off].
  final bool plaintextOptIn;

  /// Earlier keys this device used: files under them can still be read.
  final List<SyncKey> retiredKeys;

  const SyncEncryptionState(
    this.status, {
    this.key,
    this.legacyPassphrase,
    this.folderKeyId,
    this.folderHasRecoveryCode = false,
    this.plaintextOptIn = false,
    this.retiredKeys = const [],
  });

  /// Encryption is off and the user has not chosen to sync unencrypted yet.
  bool get setupRequired =>
      status == SyncEncryptionStatus.off && !plaintextOptIn;

  /// The file formats this build reads: delta format v2 and key file v1.
  /// Part of [marker], so files skipped as "needs a newer app" are retried
  /// after an update that reads more.
  static const supportedFormats =
      'd${SyncFileV2.version}k${SyncKeyFile.formatVersion}';

  /// Whether import and export must not run.
  bool get paused => switch (status) {
        SyncEncryptionStatus.locked ||
        SyncEncryptionStatus.keyMismatch ||
        SyncEncryptionStatus.keyFileDamaged ||
        SyncEncryptionStatus.needsNewerApp =>
          true,
        SyncEncryptionStatus.keyFileMissing => key == null,
        SyncEncryptionStatus.off => !plaintextOptIn,
        _ => false,
      };

  /// Changes whenever files skipped under the old state may now be readable.
  String get marker => [
        status.name,
        plaintextOptIn ? 'plain' : '',
        key?.keyIdHex ?? folderKeyId ?? '',
        retiredKeys.map((k) => k.keyIdHex).join(','),
        supportedFormats,
      ].join(':');
}

/// Thrown by [SyncEncryptionService.enable] when another device created a key
/// file at the same time with a different passphrase.
class SyncKeyConflictException extends SyncKeyFileException {
  const SyncKeyConflictException()
      : super('Another device turned on sync encryption at the same time. '
            'Enter the passphrase you used there.');
}

/// Thrown by [SyncEncryptionService.enable] when the folder already has
/// encrypted delta files under a key this device doesn't have. A new key
/// can't read them; the caller asks before going ahead.
class SyncUnknownEncryptedFilesException extends SyncKeyFileException {
  final int count;
  const SyncUnknownEncryptedFilesException(this.count)
      : super('The sync folder already has encrypted sync files under a key '
            "this device doesn't have");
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
  /// keyId of the last sync key this device used or saw in the folder. Not
  /// secret. Lets a device notice the key file disappearing, so it never
  /// falls back to unencrypted sync on its own.
  static const knownKeyIdPref = 'sync_encryption_key_id';

  /// When this device started using its current key, so replacing the key
  /// can re-export everything it exported under the old one.
  static const keySincePref = 'sync_encryption_key_since';

  /// Set only when the user explicitly agreed to sync without encryption.
  static const plaintextSyncPref = 'sync_plaintext_opt_in';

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
  ) async =>
      (await _scanKeyFiles(folder)).valid;

  Future<
      ({
        List<(SyncFolderEntry, SyncKeyFile)> valid,
        int damaged,
        int newer,
      })> _scanKeyFiles(SyncFolder folder) async {
    final entries = (await folder.list(nameContains: 'bnpb-sync-key'))
        .where((e) => SyncKeyFile.isKeyFileName(e.name))
        .toList();
    final valid = <(SyncFolderEntry, SyncKeyFile)>[];
    var damaged = 0, newer = 0;
    for (final entry in entries) {
      final cached = _keyFileCache[entry.id];
      if (cached != null && cached.$1 == entry.createdTime) {
        valid.add((entry, cached.$2));
        continue;
      }
      try {
        final file = SyncKeyFile.parse(await folder.read(entry));
        _keyFileCache[entry.id] = (entry.createdTime, file);
        valid.add((entry, file));
      } on SyncKeyFileNewerVersionException {
        newer++;
      } on SyncKeyFileException catch (e) {
        if (kDebugMode) {
          debugPrint('Sync key file is unreadable: ${e.runtimeType}');
        }
        damaged++;
      }
    }
    valid.sort((a, b) {
      final at = a.$1.createdTime ?? a.$2.createdAt;
      final bt = b.$1.createdTime ?? b.$2.createdAt;
      final byTime = at.compareTo(bt);
      return byTime != 0 ? byTime : a.$1.id.compareTo(b.$1.id);
    });
    return (valid: valid, damaged: damaged, newer: newer);
  }

  /// This device's sync key, if it has one.
  Future<SyncKey?> cachedKey() => _cachedKey();

  /// A stored format-v1 passphrase, if any.
  Future<String?> legacyPassphrase() => _legacyPassphrase();

  /// When this device started using its current sync key, if recorded.
  Future<DateTime?> keySince() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(keySincePref);
    return raw == null ? null : DateTime.tryParse(raw);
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

  /// Deletes a stored format-v1 passphrase. Callers do this only once no
  /// v1 file is left in the sync folder.
  Future<void> deleteLegacyPassphrase() async {
    try {
      await _security.setSyncPassphrase(null);
    } catch (_) {}
  }

  /// Earlier sync keys this device keeps for reading old files.
  Future<List<SyncKey>> retiredKeys() async {
    try {
      return await _security.getSyncKeyring();
    } catch (_) {
      return const [];
    }
  }

  /// Drops retired keys once no file under them is left.
  Future<void> dropRetiredKeys(Iterable<String> keyIdHexes) async {
    final drop = keyIdHexes.toSet();
    final keys = await retiredKeys();
    final kept = keys.where((k) => !drop.contains(k.keyIdHex)).toList();
    if (kept.length != keys.length) await _security.setSyncKeyring(kept);
  }

  /// Caches [key] as this device's sync key. A different key cached before
  /// is never dropped: it moves to the read-only keyring, and the export
  /// cursor goes back to when this device started using it, so what it
  /// exported under the old key is exported again under the new one.
  Future<void> _storeKey(SyncKey key) async {
    final prefs = await SharedPreferences.getInstance();
    final previous = await _cachedKey();
    final replacing =
        previous != null && !constantTimeEquals(previous.keyId, key.keyId);
    if (replacing) {
      final keyring = await retiredKeys();
      if (!keyring.any((k) => constantTimeEquals(k.keyId, previous.keyId))) {
        await _security.setSyncKeyring([...keyring, previous]);
      }
      final since = prefs.getString(keySincePref);
      await SyncCoordinator.rewindExportCursor(
        since == null ? null : DateTime.tryParse(since),
      );
    }
    await _security.setSyncKey(key);
    await prefs.setString(knownKeyIdPref, key.keyIdHex);
    await prefs.remove(plaintextSyncPref);
    if (replacing || previous == null || !prefs.containsKey(keySincePref)) {
      await prefs.setString(
        keySincePref,
        DateTime.now().toUtc().toIso8601String(),
      );
    }
  }

  /// Number of encrypted delta files in [folder] under a key this device
  /// has neither cached nor retired.
  Future<int> countUnknownEncryptedFiles(SyncFolder folder) async {
    final known = [
      if (await _cachedKey() case final SyncKey key) key,
      ...await retiredKeys(),
    ];
    final files = (await folder.list())
        .where((e) => e.name.endsWith(SyncCoordinator.deltaEncSuffix));
    if (known.isEmpty) return files.length;
    var count = 0;
    for (final entry in files) {
      try {
        final keyId = SyncFileV2.peekKeyId(await folder.read(entry));
        if (!known.any((k) => constantTimeEquals(k.keyId, keyId))) count++;
      } catch (_) {
        count++;
      }
    }
    return count;
  }

  /// Drops key files and unlock attempts this service remembers, e.g. after
  /// a purge.
  void clearCaches() {
    _keyFileCache.clear();
    _legacyUnlockTried.clear();
  }

  /// Works out this device's encryption state for [folder]. If the folder
  /// has a key file, this device has no key, and a v1 passphrase is stored,
  /// tries that passphrase once (off the UI isolate).
  Future<SyncEncryptionState> resolve(SyncFolder folder) async {
    final scan = await _scanKeyFiles(folder);
    final files = scan.valid;
    final cached = await _cachedKey();
    final retired = await retiredKeys();
    final prefs = await SharedPreferences.getInstance();
    final knownKeyId = prefs.getString(knownKeyIdPref);

    // A key file this build can't read never means "unencrypted".
    if (scan.newer > 0) {
      return SyncEncryptionState(
        SyncEncryptionStatus.needsNewerApp,
        key: cached,
        retiredKeys: retired,
      );
    }
    if (files.isEmpty && scan.damaged > 0) {
      return SyncEncryptionState(
        SyncEncryptionStatus.keyFileDamaged,
        key: cached,
        retiredKeys: retired,
      );
    }

    if (files.isEmpty) {
      if (cached != null || knownKeyId != null) {
        return SyncEncryptionState(
          SyncEncryptionStatus.keyFileMissing,
          key: cached,
          retiredKeys: retired,
        );
      }
      final legacy = await _legacyPassphrase();
      if (legacy != null) {
        return SyncEncryptionState(
          SyncEncryptionStatus.legacyV1,
          legacyPassphrase: legacy,
        );
      }
      return SyncEncryptionState(
        SyncEncryptionStatus.off,
        plaintextOptIn: prefs.getBool(plaintextSyncPref) ?? false,
      );
    }

    final winner = files.first.$2;
    final hasRecovery = winner.hasRecoverySlot;
    // Remembered even on a device without the key, so the key file
    // vanishing later pauses sync instead of turning encryption off.
    if (knownKeyId != winner.keyIdHex) {
      await prefs.setString(knownKeyIdPref, winner.keyIdHex);
    }
    if (cached != null) {
      if (constantTimeEquals(cached.keyId, winner.keyId)) {
        return SyncEncryptionState(
          SyncEncryptionStatus.on,
          key: cached,
          folderKeyId: winner.keyIdHex,
          folderHasRecoveryCode: hasRecovery,
          retiredKeys: retired,
        );
      }
      return SyncEncryptionState(
        SyncEncryptionStatus.keyMismatch,
        folderKeyId: winner.keyIdHex,
        folderHasRecoveryCode: hasRecovery,
        retiredKeys: retired,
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
          retiredKeys: retired,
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
      retiredKeys: retired,
    );
  }

  /// Turns encryption on for [folder]: creates a random sync key, wraps it
  /// under [passphrase] (and a new recovery code if asked), writes the key
  /// file, and caches the key once this device's file is confirmed as the
  /// earliest one.
  ///
  /// Throws [SyncUnknownEncryptedFilesException] if the folder already has
  /// encrypted files under a key this device doesn't have, unless
  /// [allowUnknownEncryptedFiles] is set.
  Future<SyncEnableResult> enable(
    SyncFolder folder,
    String passphrase, {
    bool createRecoveryCode = true,
    bool allowUnknownEncryptedFiles = false,
  }) async {
    _checkPassphrase(passphrase);
    final scan = await _scanKeyFiles(folder);
    if (scan.valid.isNotEmpty || scan.newer > 0 || scan.damaged > 0) {
      throw const SyncKeyFileException(
        'Sync encryption is already on. Enter its passphrase instead.',
      );
    }
    if (!allowUnknownEncryptedFiles) {
      final unknown = await countUnknownEncryptedFiles(folder);
      if (unknown > 0) throw SyncUnknownEncryptedFilesException(unknown);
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
    // file wins, and nothing is encrypted under a key that lost. A
    // cloud-synced local folder may bring in the other device's file late,
    // so wait for it before checking.
    if (folder.settleDelay > Duration.zero) {
      await Future<void>.delayed(folder.settleDelay);
    }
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
  /// it. A different key cached before is kept read-only (see [_storeKey]).
  /// A stored v1 passphrase is kept: v1 files may still need it.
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
    // the old one, so try the newest files of the winning key. At most
    // [SyncKeyFile.maxFilesTried], so planted copies can't multiply the KDF
    // work.
    final winnerId = files.first.$2.keyIdHex;
    final candidates = files
        .where((f) => f.$2.keyIdHex == winnerId)
        .toList()
        .reversed
        .take(SyncKeyFile.maxFilesTried);
    SyncKeyFileException? lastError;
    for (final (_, file) in candidates) {
      try {
        final key = await _unlock(runCrypto, file, type, secret, kdf);
        await _storeKey(key);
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

  /// Replaces the recovery code of the folder's key with a new one and
  /// returns it, to show once. Needs this device's key to match the folder.
  Future<String> replaceRecoveryCode(SyncFolder folder) async {
    final key = await _cachedKey();
    final files = await readKeyFiles(folder);
    if (key == null ||
        files.isEmpty ||
        !constantTimeEquals(files.first.$2.keyId, key.keyId)) {
      throw const SyncKeyFileException(
        "This device's sync key doesn't match the sync folder",
      );
    }
    final same =
        files.where((f) => constantTimeEquals(f.$2.keyId, key.keyId)).toList();
    final current = same.last.$2;
    final code = SyncRecoveryCode.generate();
    final slot = await _wrap(
      runCrypto,
      key,
      SyncKeySlotType.recovery,
      code,
      recoveryParams,
      kdf,
    );
    final file = SyncKeyFile(
      keyId: current.keyId,
      createdAt: current.createdAt,
      slots: [
        ...current.slots.where((s) => s.type != SyncKeySlotType.recovery),
        slot,
      ],
    );
    final created = await folder.create(SyncKeyFile.fileName, file.encode());
    for (final (entry, _) in same) {
      if (entry.id == created.id) continue;
      await folder.delete(entry);
      _keyFileCache.remove(entry.id);
    }
    _keyFileCache.remove(created.id);
    return SyncRecoveryCode.format(code);
  }

  /// Deletes every key file in [folder] (after the reverse migration).
  Future<void> deleteKeyFiles(SyncFolder folder) async {
    for (final (entry, _) in await readKeyFiles(folder)) {
      await folder.delete(entry);
      _keyFileCache.remove(entry.id);
    }
  }

  /// Forgets this device's sync key, its retired keys and the known keyId:
  /// the device goes back to unencrypted sync. Only for after every
  /// encrypted file has been converted back. A stored v1 passphrase is the
  /// caller's to delete once no v1 file is left.
  Future<void> forgetKey() async {
    await _security.setSyncKey(null);
    await _security.setSyncKeyring(const []);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(knownKeyIdPref);
    await prefs.remove(keySincePref);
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
