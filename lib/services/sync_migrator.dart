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

  /// An encrypted file under another sync key.
  int wrongKey = 0;

  /// The new copy didn't read back identically; the old file was kept.
  int verifyFailed = 0;

  /// A read, write or delete failed; rerunning retries it.
  int errors = 0;

  bool get complete =>
      unreadable == 0 &&
      needsPassphrase == 0 &&
      wrongKey == 0 &&
      verifyFailed == 0 &&
      errors == 0;
}

class _Skip implements Exception {
  final void Function(SyncMigrationReport) count;
  const _Skip(this.count);
}

/// "Encrypt existing sync files" and its reverse. Idempotent and safe to
/// interrupt: each file is copied to its new form as a new file, the copy is
/// read back and its plaintext SHA-256 compared with the source, and only
/// then is the source deleted permanently.
class SyncMigrator {
  SyncMigrator(
    this.folder, {
    required this.key,
    this.v1Passphrases = const [],
    SyncCryptoRunner? runCrypto,
    this.batchSize = 5,
  }) : _runCrypto = runCrypto ?? runSyncCryptoInIsolate;

  final SyncFolder folder;
  final SyncKey key;

  /// Passphrases to try on format-v1 files, in order.
  final List<String> v1Passphrases;
  final int batchSize;
  final SyncCryptoRunner _runCrypto;

  /// Converts every plaintext or v1 `*_data.json` delta to a v2 `.enc` file.
  Future<SyncMigrationReport> encryptExisting({
    SyncMigrationProgress? onProgress,
  }) =>
      _run(
        fromSuffix: SyncCoordinator.deltaJsonSuffix,
        toSuffix: SyncCoordinator.deltaEncSuffix,
        readSource: _readJsonSource,
        encode: (plain, stem) => _encrypt(_runCrypto, plain, key, stem),
        decodeTarget: (bytes, stem) => _decrypt(_runCrypto, bytes, key, stem),
        onProgress: onProgress,
      );

  /// Converts every v2 `.enc` delta back to a plaintext `*_data.json` file.
  Future<SyncMigrationReport> decryptExisting({
    SyncMigrationProgress? onProgress,
  }) =>
      _run(
        fromSuffix: SyncCoordinator.deltaEncSuffix,
        toSuffix: SyncCoordinator.deltaJsonSuffix,
        readSource: _readEncSource,
        encode: (plain, stem) async => plain,
        decodeTarget: (bytes, stem) async => bytes,
        onProgress: onProgress,
      );

  Future<SyncMigrationReport> _run({
    required String fromSuffix,
    required String toSuffix,
    required Future<Uint8List> Function(Uint8List bytes, String stem)
        readSource,
    required Future<Uint8List> Function(Uint8List plain, String stem) encode,
    required Future<Uint8List> Function(Uint8List bytes, String stem)
        decodeTarget,
    SyncMigrationProgress? onProgress,
  }) async {
    final report = SyncMigrationReport();
    final entries = await folder.list();
    final byName = <String, List<SyncFolderEntry>>{};
    for (final e in entries) {
      byName.putIfAbsent(e.name, () => []).add(e);
    }
    final sources = entries.where((e) => e.name.endsWith(fromSuffix)).toList()
      ..sort(
        (a, b) => SyncCoordinator.deltaTimestamp(a.name)
            .compareTo(SyncCoordinator.deltaTimestamp(b.name)),
      );
    report.total = sources.length;
    var done = 0;
    onProgress?.call(done, report.total);

    Future<void> convert(SyncFolderEntry source) async {
      final stem = SyncCoordinator.deltaStem(source.name)!;
      final targetName = '$stem$toSuffix';
      try {
        final plain = await readSource(await folder.read(source), stem);
        final digest = sha256.convert(plain);

        // An earlier, interrupted run may already have written the copy.
        final existing = byName[targetName] ?? const <SyncFolderEntry>[];
        final stale = <SyncFolderEntry>[];
        for (final target in existing) {
          if (await _verifies(target, stem, digest, decodeTarget)) {
            await folder.delete(source);
            report.alreadyDone++;
            return;
          }
          stale.add(target);
        }

        final created =
            await folder.create(targetName, await encode(plain, stem));
        if (!await _verifies(created, stem, digest, decodeTarget)) {
          report.verifyFailed++;
          try {
            await folder.delete(created);
          } catch (_) {}
          return;
        }
        // Stale copies hold the same delta as the source; on a local folder
        // the new copy replaced the old one under the same path.
        for (final old in stale) {
          if (old.id != created.id) await folder.delete(old);
        }
        await folder.delete(source);
        report.converted++;
      } on _Skip catch (skip) {
        skip.count(report);
      } catch (e) {
        debugPrint('Sync migration failed for ${source.name}: $e');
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

  Future<Uint8List> _readJsonSource(Uint8List bytes, String stem) async {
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
      for (final passphrase in v1Passphrases) {
        try {
          final map = await _decryptV1(
            _runCrypto,
            decoded as Map<String, dynamic>,
            passphrase,
          );
          return Uint8List.fromList(utf8.encode(jsonEncode(map)));
        } on SyncCipherException {
          continue;
        }
      }
      throw _Skip((r) => r.needsPassphrase++);
    }
    if (decoded is Map<String, dynamic> && decoded.containsKey('version')) {
      return bytes;
    }
    throw _Skip((r) => r.unreadable++);
  }

  Future<Uint8List> _readEncSource(Uint8List bytes, String stem) async {
    try {
      if (!constantTimeEquals(SyncFileV2.peekKeyId(bytes), key.keyId)) {
        throw _Skip((r) => r.wrongKey++);
      }
      return await _decrypt(_runCrypto, bytes, key, stem);
    } on SyncFileException {
      throw _Skip((r) => r.unreadable++);
    }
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

  static Future<Map<String, dynamic>> _decryptV1(
    SyncCryptoRunner run,
    Map<String, dynamic> envelope,
    String passphrase,
  ) =>
      run(() => SyncCipher.decryptPayload(envelope, passphrase));
}
