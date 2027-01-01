import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'sync_cipher.dart';
import 'sync_coordinator.dart';
import 'sync_crypto.dart';
import 'sync_folder.dart';

typedef SyncMigrationProgress = void Function(int done, int total);

/// What a migration run did. Files that weren't converted are left in place.
class SyncMigrationReport {
  int total = 0;

  /// A new copy was written and verified, then the old file deleted.
  int converted = 0;

  /// A copy from an earlier, interrupted run verified; the old file deleted.
  int alreadyDone = 0;

  /// Not a delta file this build can read (damaged, or a newer format).
  int unreadable = 0;

  /// A format-v1 file none of the given passphrases opened.
  int needsPassphrase = 0;

  /// An encrypted file under a sync key this device doesn't have.
  int wrongKey = 0;

  /// The new copy didn't read back identically; the old file was kept.
  int verifyFailed = 0;

  /// A read, write or delete failed; rerunning retries it.
  int errors = 0;

  /// Drive won't let this app delete the file (for example, another account
  /// owns it), so no copy was made.
  int cannotDelete = 0;

  /// Unencrypted files created after encryption was turned on, left alone
  /// until the user confirms them (see [laterDeviceIds]).
  int laterFiles = 0;

  /// The device ids that wrote [laterFiles].
  final Set<String> laterDeviceIds = {};

  /// Set when a check before converting found files that can't be
  /// converted, so nothing was changed.
  bool checkedOnly = false;

  bool get complete =>
      unreadable == 0 &&
      needsPassphrase == 0 &&
      wrongKey == 0 &&
      verifyFailed == 0 &&
      errors == 0 &&
      cannotDelete == 0 &&
      laterFiles == 0;

  /// Files that are in their new form after this run.
  int get done => converted + alreadyDone;

  /// Adds the counts of a second run over the same folder.
  void add(SyncMigrationReport other) {
    total += other.total;
    converted += other.converted;
    alreadyDone += other.alreadyDone;
    unreadable += other.unreadable;
    needsPassphrase += other.needsPassphrase;
    wrongKey += other.wrongKey;
    verifyFailed += other.verifyFailed;
    errors += other.errors;
    cannotDelete += other.cannotDelete;
    laterFiles += other.laterFiles;
    laterDeviceIds.addAll(other.laterDeviceIds);
    checkedOnly = checkedOnly || other.checkedOnly;
  }
}

class _Skip implements Exception {
  final void Function(SyncMigrationReport) count;
  const _Skip(this.count);
}

/// How to convert one source file: its plaintext and the target form.
class _Conversion {
  const _Conversion(this.targetSuffix, this.plain, this.encode, this.decode);

  final String targetSuffix;
  final Uint8List plain;
  final Future<Uint8List> Function(Uint8List plain, String stem) encode;

  /// Reads a target file back to plaintext, to check it.
  final Future<Uint8List> Function(Uint8List bytes, String stem) decode;
}

/// "Encrypt existing sync files", re-encrypting files under an earlier key,
/// and turning encryption off. Idempotent and safe to interrupt: each file
/// is written in its new form as a new file, read back and its plaintext
/// SHA-256 compared with the source, and only then is the source deleted
/// permanently.
class SyncMigrator {
  SyncMigrator(
    this.folder, {
    this.key,
    this.oldKeys = const [],
    this.v1Passphrases = const [],
    this.createdBefore,
    this.beforeFirstDelete,
    SyncCryptoRunner? runCrypto,
    this.batchSize = 5,
  }) : _runCrypto = runCrypto ?? runSyncCryptoInIsolate;

  final SyncFolder folder;

  /// The folder's current sync key: new encrypted files use it.
  final SyncKey? key;

  /// Earlier keys whose files are read (and re-encrypted under [key]).
  final List<SyncKey> oldKeys;

  /// Passphrases to try on format-v1 files, in order.
  final List<String> v1Passphrases;

  /// When encryption was turned on. [encryptExisting] converts unencrypted
  /// files created after it only when asked to.
  final DateTime? createdBefore;

  /// Runs once, before the first file is deleted. Throwing stops the run
  /// before anything is deleted.
  final Future<void> Function()? beforeFirstDelete;

  final int batchSize;
  final SyncCryptoRunner _runCrypto;

  Future<void>? _guard;

  Future<void> _delete(SyncFolderEntry entry) async {
    await (_guard ??= beforeFirstDelete?.call() ?? Future.value());
    await folder.delete(entry);
  }

  /// Converts every plaintext or v1 `*_data.json` delta to a v2 `.enc`
  /// file. Files created after [createdBefore] are counted in
  /// [SyncMigrationReport.laterFiles] and left alone unless
  /// [includeLaterFiles] is set.
  Future<SyncMigrationReport> encryptExisting({
    bool includeLaterFiles = false,
    SyncMigrationProgress? onProgress,
  }) {
    final key = _requireKey();
    return _run(
      isSource: (e) => e.name.endsWith(SyncCoordinator.deltaJsonSuffix),
      holdBack: includeLaterFiles ? null : _isLater,
      plan: (bytes, stem) async => _Conversion(
        SyncCoordinator.deltaEncSuffix,
        await _readJsonSource(bytes),
        (plain, stem) => _encrypt(_runCrypto, plain, key, stem),
        (bytes, stem) => _decrypt(_runCrypto, bytes, key, stem),
      ),
      onProgress: onProgress,
    );
  }

  /// Re-encrypts every `.enc` delta under one of [oldKeys] with [key]. Files
  /// already under [key] are left as they are.
  Future<SyncMigrationReport> reencryptExisting({
    SyncMigrationProgress? onProgress,
  }) {
    final key = _requireKey();
    return _run(
      isSource: (e) => e.name.endsWith(SyncCoordinator.deltaEncSuffix),
      plan: (bytes, stem) async {
        final keyId = _peekKeyId(bytes);
        if (constantTimeEquals(keyId, key.keyId)) return null;
        return _Conversion(
          SyncCoordinator.deltaEncSuffix,
          await _decryptWith(bytes, stem, keyId, oldKeys),
          (plain, stem) => _encrypt(_runCrypto, plain, key, stem),
          (bytes, stem) => _decrypt(_runCrypto, bytes, key, stem),
        );
      },
      onProgress: onProgress,
    );
  }

  /// Converts every encrypted delta (v2 under [key] or [oldKeys], and v1
  /// files one of [v1Passphrases] opens) back to a plaintext `*_data.json`
  /// file. Other v1 files are left as they are.
  Future<SyncMigrationReport> decryptExisting({
    SyncMigrationProgress? onProgress,
  }) =>
      _run(
        isSource: _isEncryptedCandidate,
        plan: _planDecrypt,
        onProgress: onProgress,
      );

  /// Reads every file [decryptExisting] would convert, without writing or
  /// deleting anything, and counts the ones it couldn't convert.
  Future<SyncMigrationReport> checkDecryptable() =>
      _run(isSource: _isEncryptedCandidate, plan: _planDecrypt, dryRun: true);

  /// The number of format-v1 delta files in the folder.
  Future<int> countV1Files() async {
    var count = 0;
    for (final entry in await folder.list()) {
      if (!entry.name.endsWith(SyncCoordinator.deltaJsonSuffix)) continue;
      try {
        final decoded = jsonDecode(utf8.decode(await folder.read(entry)));
        if (SyncCipher.isEncryptedEnvelope(decoded)) count++;
      } catch (_) {}
    }
    return count;
  }

  SyncKey _requireKey() {
    final key = this.key;
    if (key == null) throw StateError('SyncMigrator needs a sync key');
    return key;
  }

  bool _isLater(SyncFolderEntry entry) {
    final before = createdBefore;
    if (before == null) return false;
    final created = entry.createdTime;
    return created == null || created.isAfter(before);
  }

  static bool _isEncryptedCandidate(SyncFolderEntry e) =>
      e.name.endsWith(SyncCoordinator.deltaEncSuffix) ||
      e.name.endsWith(SyncCoordinator.deltaJsonSuffix);

  Future<_Conversion?> _planDecrypt(Uint8List bytes, String stem) async {
    final Uint8List plain;
    if (SyncFileV2.hasMagic(bytes)) {
      plain = await _decryptWith(bytes, stem, _peekKeyId(bytes), [
        if (key != null) key!,
        ...oldKeys,
      ]);
    } else {
      final Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        // Not encrypted, so turning encryption off doesn't need it.
        return null;
      }
      if (!SyncCipher.isEncryptedEnvelope(decoded)) return null;
      final v1 = await _tryDecryptV1(decoded as Map<String, dynamic>);
      // A v1 file no passphrase here opens is left as it is: it isn't under
      // the sync key, so turning that off doesn't change who can read it.
      if (v1 == null) return null;
      plain = v1;
    }
    return _Conversion(
      SyncCoordinator.deltaJsonSuffix,
      plain,
      (plain, stem) async => plain,
      (bytes, stem) async {
        // The target must be plaintext, not still a v1 envelope.
        if (SyncCipher.isEncryptedEnvelope(jsonDecode(utf8.decode(bytes)))) {
          throw const FormatException('still encrypted');
        }
        return bytes;
      },
    );
  }

  Future<SyncMigrationReport> _run({
    required bool Function(SyncFolderEntry entry) isSource,
    required Future<_Conversion?> Function(Uint8List bytes, String stem) plan,
    bool Function(SyncFolderEntry entry)? holdBack,
    bool dryRun = false,
    SyncMigrationProgress? onProgress,
  }) async {
    final report = SyncMigrationReport()..checkedOnly = dryRun;
    final entries = await folder.list();
    final byName = <String, List<SyncFolderEntry>>{};
    for (final e in entries) {
      byName.putIfAbsent(e.name, () => []).add(e);
    }
    final sources = entries.where(isSource).toList()
      ..sort(
        (a, b) => SyncCoordinator.deltaTimestamp(a.name)
            .compareTo(SyncCoordinator.deltaTimestamp(b.name)),
      );
    final sourceIds = {for (final e in sources) e.id};
    report.total = sources.length;
    var done = 0;
    onProgress?.call(done, report.total);

    Future<void> convert(SyncFolderEntry source) async {
      final stem = SyncCoordinator.deltaStem(source.name)!;
      try {
        if (holdBack != null && holdBack(source)) {
          report.laterFiles++;
          report.laterDeviceIds.add(_deviceId(stem));
          return;
        }
        final original = await folder.read(source);
        final conversion = await plan(original, stem);
        if (conversion == null) {
          report.total--;
          return;
        }
        if (!source.canDelete) {
          report.cannotDelete++;
          return;
        }
        if (dryRun) return;

        final targetName = '$stem${conversion.targetSuffix}';
        final digest = sha256.convert(conversion.plain);

        // An earlier, interrupted run may already have written the copy.
        final stale = <SyncFolderEntry>[];
        for (final target in byName[targetName] ?? const <SyncFolderEntry>[]) {
          if (target.id == source.id) continue;
          if (await _verifies(target, stem, digest, conversion.decode)) {
            await _delete(source);
            report.alreadyDone++;
            return;
          }
          // Another source is converted on its own, not deleted as a copy.
          if (!sourceIds.contains(target.id)) stale.add(target);
        }

        final encoded = await conversion.encode(conversion.plain, stem);
        // Check the new form before writing it: a local folder replaces a
        // same-named source in place.
        if (sha256.convert(await conversion.decode(encoded, stem)) != digest) {
          report.verifyFailed++;
          return;
        }
        final created = await folder.create(targetName, encoded);
        if (!await _verifies(created, stem, digest, conversion.decode)) {
          report.verifyFailed++;
          try {
            if (created.id == source.id) {
              await folder.create(source.name, original);
            } else {
              await folder.delete(created);
            }
          } catch (_) {}
          return;
        }
        // Stale copies hold the same delta as the source; on a local folder
        // the new copy replaced the old one under the same path.
        for (final old in stale) {
          if (old.id != created.id) await _delete(old);
        }
        if (source.id != created.id) await _delete(source);
        report.converted++;
      } on _Skip catch (skip) {
        skip.count(report);
      } on SyncMigrationAborted {
        rethrow;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Sync migration failed: ${e.runtimeType}');
        }
        report.errors++;
      } finally {
        onProgress?.call(++done, report.total);
      }
    }

    for (var i = 0; i < sources.length; i += batchSize) {
      final end =
          i + batchSize < sources.length ? i + batchSize : sources.length;
      await Future.wait(sources.sublist(i, end).map(convert));
    }
    return report;
  }

  static String _deviceId(String stem) {
    final i = stem.lastIndexOf('_');
    return i > 0 ? stem.substring(0, i) : stem;
  }

  Future<bool> _verifies(
    SyncFolderEntry entry,
    String stem,
    Digest expected,
    Future<Uint8List> Function(Uint8List bytes, String stem) decode,
  ) async {
    try {
      final plain = await decode(await folder.read(entry), stem);
      return sha256.convert(plain) == expected;
    } catch (_) {
      return false;
    }
  }

  static Uint8List _peekKeyId(Uint8List bytes) {
    try {
      return SyncFileV2.peekKeyId(bytes);
    } on SyncFileException {
      throw _Skip((r) => r.unreadable++);
    }
  }

  Future<Uint8List> _decryptWith(
    Uint8List bytes,
    String stem,
    Uint8List keyId,
    List<SyncKey> keys,
  ) async {
    final match =
        keys.where((k) => constantTimeEquals(k.keyId, keyId)).firstOrNull;
    if (match == null) throw _Skip((r) => r.wrongKey++);
    try {
      return await _decrypt(_runCrypto, bytes, match, stem);
    } on SyncFileException {
      throw _Skip((r) => r.unreadable++);
    }
  }

  Future<Uint8List> _decryptV1(Map<String, dynamic> envelope) async =>
      await _tryDecryptV1(envelope) ??
      (throw _Skip((r) => r.needsPassphrase++));

  Future<Uint8List?> _tryDecryptV1(Map<String, dynamic> envelope) async {
    for (final passphrase in v1Passphrases) {
      try {
        final map = await _decryptV1With(_runCrypto, envelope, passphrase);
        return Uint8List.fromList(utf8.encode(jsonEncode(map)));
      } on SyncCipherException {
        continue;
      }
    }
    return null;
  }

  Future<Uint8List> _readJsonSource(Uint8List bytes) async {
    if (SyncFileV2.hasMagic(bytes)) {
      throw _Skip((r) => r.unreadable++);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw _Skip((r) => r.unreadable++);
    }
    if (SyncCipher.isEncryptedEnvelope(decoded)) {
      return _decryptV1(decoded as Map<String, dynamic>);
    }
    if (decoded is Map<String, dynamic> && decoded.containsKey('version')) {
      return bytes;
    }
    throw _Skip((r) => r.unreadable++);
  }

  // Static so the closures sent to the crypto isolate capture only their
  // arguments.
  static Future<Uint8List> _encrypt(
    SyncCryptoRunner run,
    Uint8List plain,
    SyncKey key,
    String stem,
  ) =>
      run(() => SyncFileV2.encrypt(plain, key: key, stem: stem));

  static Future<Uint8List> _decrypt(
    SyncCryptoRunner run,
    Uint8List bytes,
    SyncKey key,
    String stem,
  ) =>
      run(() => SyncFileV2.decrypt(bytes, key: key, stem: stem));

  static Future<Map<String, dynamic>> _decryptV1With(
    SyncCryptoRunner run,
    Map<String, dynamic> envelope,
    String passphrase,
  ) =>
      run(() => SyncCipher.decryptPayload(envelope, passphrase));
}

/// Thrown by a [SyncMigrator.beforeFirstDelete] check to stop a run before
/// anything is deleted.
class SyncMigrationAborted implements Exception {
  final String message;
  const SyncMigrationAborted(this.message);

  @override
  String toString() => message;
}
