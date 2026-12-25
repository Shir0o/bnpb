import 'dart:convert';
import 'dart:io';

import 'package:bnpb/services/sync_coordinator.dart';
import 'package:bnpb/services/google_drive_service.dart';
import 'package:crypto/crypto.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';

import '../db/db_helper.dart';
import 'security_service.dart';
import 'reminder_coordinator.dart';
import 'sync_encryption.dart';
import 'sync_crypto.dart';
import 'sync_folder.dart';
import 'sync_migrator.dart';

enum SyncType { local, googleDrive }

class SyncConfigurationException implements Exception {
  final String message;

  const SyncConfigurationException(this.message);

  @override
  String toString() => message;
}

class SyncConfigurationStatus {
  final SyncType syncType;
  final bool canSync;
  final String label;
  final String detail;
  final String? path;

  const SyncConfigurationStatus({
    required this.syncType,
    required this.canSync,
    required this.label,
    required this.detail,
    this.path,
  });
}

class SyncService {
  static final SyncService _instance = SyncService._internal();
  factory SyncService() => _instance;
  SyncService._internal() {
    SecurityService.addPurgeListener(_forgetEncryptionInMemory);
  }

  static const String _prefKeySyncDir = 'sync_directory_path';
  static const String _prefKeySyncType = 'sync_type';
  static const String _prefKeyDriveCursorPrefix = 'google_drive_sync_cursor_';
  // The encryption state of the last successful sync. When it changes (or
  // on the first sync of a build with sync encryption), skipped files are
  // retried and the Drive cursor is ignored so every file is listed again.
  // Saved only once a sync under the new state completes, so a failed sync
  // retries the full listing.
  static const String _prefKeyEncryptionMarker = 'sync_encryption_marker';

  /// Drive's listing can lag and device clocks drift, so incremental listings
  /// re-check this much before the cursor. Processed files are deduped.
  static const Duration _driveCursorOverlap = Duration(seconds: 60);
  static const Duration _liveSyncBaseInterval = Duration(seconds: 10);
  static const Duration _liveSyncMaxInterval = Duration(minutes: 2);

  SyncCoordinator _coordinator = SyncCoordinator(DBHelper());

  @visibleForTesting
  set syncCoordinator(SyncCoordinator coordinator) =>
      _coordinator = coordinator;
  GoogleDriveService _googleDrive = GoogleDriveService();

  @visibleForTesting
  set googleDriveService(GoogleDriveService service) => _googleDrive = service;

  SyncEncryptionService _encryption = SyncEncryptionService();

  SyncEncryptionService get encryption => _encryption;

  @visibleForTesting
  set syncEncryptionService(SyncEncryptionService service) =>
      _encryption = service;

  /// The encryption state found by the last sync, for Settings.
  final ValueNotifier<SyncEncryptionState?> encryptionState = ValueNotifier(
    null,
  );

  final StreamController<void> _syncCompleteController =
      StreamController<void>.broadcast();

  bool _isSyncing = false;
  DateTime? _lastSyncTime;

  Timer? _liveSyncTimer;
  Duration _liveSyncInterval = _liveSyncBaseInterval;
  // Bumped whenever the loop starts or stops, so in-flight ticks from an
  // earlier run don't reschedule themselves.
  int _liveSyncGeneration = 0;

  Stream<void> get onSyncComplete => _syncCompleteController.stream;

  /// Broadcasts a sync-complete signal to active views (e.g. after database restore).
  void notifySyncComplete() {
    if (!_syncCompleteController.isClosed) {
      _syncCompleteController.add(null);
    }
  }

  /// Live Google Drive sync: forward every app lifecycle change here.
  ///
  /// [AppLifecycleState.resumed] starts the loop and syncs right away (the
  /// returned future completes after that sync); `inactive` keeps it running;
  /// `hidden`, `paused` and `detached` stop it. The loop only runs while the
  /// sync type is Google Drive.
  Future<void> handleLifecycleState(AppLifecycleState state) async {
    switch (state) {
      case AppLifecycleState.resumed:
        _stopLiveSync();
        await _liveSyncTick(_liveSyncGeneration);
      case AppLifecycleState.inactive:
        break;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _stopLiveSync();
    }
  }

  void _stopLiveSync() {
    _liveSyncGeneration++;
    _liveSyncTimer?.cancel();
    _liveSyncTimer = null;
  }

  /// One live sync: a full Drive sync that ignores the cooldown and never
  /// throws. Failures back off the interval; a success resets it.
  Future<void> _liveSyncTick(int generation) async {
    // Not rescheduling ends the loop, e.g. after switching to a local folder.
    if (await getSyncType() != SyncType.googleDrive) return;
    if (generation != _liveSyncGeneration) return;

    // A tick that would overlap a running sync is skipped, not queued.
    if (!_isSyncing) {
      try {
        await _syncNow();
        _liveSyncInterval = _liveSyncBaseInterval;
      } catch (e) {
        final doubled = _liveSyncInterval * 2;
        _liveSyncInterval =
            doubled > _liveSyncMaxInterval ? _liveSyncMaxInterval : doubled;
        if (kDebugMode) {
          print('Live sync failed, next try in $_liveSyncInterval: $e');
        }
      }
    }

    if (generation != _liveSyncGeneration) return;
    _liveSyncTimer?.cancel();
    _liveSyncTimer = Timer(_liveSyncInterval, () => _liveSyncTick(generation));
  }

  @visibleForTesting
  void resetForTest() {
    _stopLiveSync();
    _liveSyncInterval = _liveSyncBaseInterval;
    _lastSyncTime = null;
    _isSyncing = false;
  }

  Future<void> setSyncDirectory() async {
    final result = await FilePicker.getDirectoryPath(
      dialogTitle: 'Select Sync Folder',
    );

    if (result != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKeySyncDir, result);
    }
  }

  Future<String?> getSyncDirectory() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefKeySyncDir);
  }

  Future<SyncType> getSyncType() async {
    final prefs = await SharedPreferences.getInstance();
    final typeStr = prefs.getString(_prefKeySyncType);
    if (typeStr == 'googleDrive') return SyncType.googleDrive;
    return SyncType.local;
  }

  Future<void> setSyncType(SyncType type) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefKeySyncType,
      type == SyncType.googleDrive ? 'googleDrive' : 'local',
    );
  }

  Future<SyncConfigurationStatus> getConfigurationStatus() async {
    final syncType = await getSyncType();

    if (syncType == SyncType.local) {
      final path = await getSyncDirectory();
      if (path == null || path.trim().isEmpty) {
        return const SyncConfigurationStatus(
          syncType: SyncType.local,
          canSync: false,
          label: 'Sync folder required',
          detail: 'Choose a folder shared with your mobile device.',
        );
      }

      final directory = Directory(path);
      if (!await directory.exists()) {
        return SyncConfigurationStatus(
          syncType: SyncType.local,
          canSync: false,
          label: 'Sync folder unavailable',
          detail: 'Choose another folder or reconnect the selected location.',
          path: path,
        );
      }

      return SyncConfigurationStatus(
        syncType: SyncType.local,
        canSync: true,
        label: 'Local folder ready',
        detail: 'Changes sync through the selected shared folder.',
        path: path,
      );
    }

    final user = await _googleDrive.currentUser;
    if (user == null) {
      return const SyncConfigurationStatus(
        syncType: SyncType.googleDrive,
        canSync: false,
        label: 'Google Drive sign-in required',
        detail: 'Sign in to Google Drive with the same account used on mobile.',
      );
    }

    return SyncConfigurationStatus(
      syncType: SyncType.googleDrive,
      canSync: true,
      label: 'Google Drive ready',
      detail: 'Signed in as ${user.email}.',
    );
  }

  /// Performs a full sync: Import then Export.
  /// [force] will skip the cooldown check.
  /// [rethrowErrors] will allow exceptions to propagate (useful for manual UI sync).
  /// Returns true if any changes were imported.
  Future<bool> performSync({
    bool force = false,
    bool rethrowErrors = false,
  }) async {
    if (_isSyncing) return false;

    // Cooldown logic: avoid syncing more than once every 5 minutes automatically.
    // This prevents the "flash" effect on every app resume.
    final now = DateTime.now();
    if (!force &&
        _lastSyncTime != null &&
        now.difference(_lastSyncTime!).inMinutes < 5) {
      if (kDebugMode) {
        print('Sync skipped: cooldown active.');
      }
      return false;
    }

    try {
      return await _syncNow(validateConfiguration: rethrowErrors);
    } catch (e) {
      if (rethrowErrors) rethrow;
      return false;
    }
  }

  /// Runs one sync now and lets errors propagate. Callers check [_isSyncing].
  Future<bool> _syncNow({bool validateConfiguration = false}) async {
    _isSyncing = true;
    _lastSyncTime = DateTime.now();
    final syncType = await getSyncType();
    bool hasChanges = false;

    try {
      if (validateConfiguration) {
        await _ensureConfiguredForManualSync();
      }
      if (syncType == SyncType.local) {
        hasChanges = await _performLocalSync();
      } else {
        hasChanges = await _performGoogleSync();
      }
    } catch (e) {
      if (kDebugMode) {
        print('Sync failed: $e');
      }
      rethrow;
    } finally {
      _isSyncing = false;
      if (hasChanges) {
        _syncCompleteController.add(null);
      }
    }
    return hasChanges;
  }

  Future<void> _ensureConfiguredForManualSync() async {
    final status = await getConfigurationStatus();
    if (!status.canSync) {
      throw SyncConfigurationException(status.detail);
    }
  }

  /// The configured sync folder, or null if sync isn't set up yet.
  Future<SyncFolder?> currentSyncFolder() async {
    if (await getSyncType() == SyncType.local) {
      final path = await getSyncDirectory();
      if (path == null || path.trim().isEmpty) return null;
      final directory = Directory(path);
      if (!await directory.exists()) return null;
      return LocalSyncFolder(directory);
    }
    if (await _googleDrive.currentUser == null) return null;
    return DriveSyncFolder(_googleDrive);
  }

  Future<SyncFolder> _requireSyncFolder() async {
    final folder = await currentSyncFolder();
    if (folder == null) {
      throw const SyncConfigurationException(
        'Set up a sync folder or sign in to Google Drive first.',
      );
    }
    return folder;
  }

  /// Runs [action] while no sync is running, and keeps live sync from
  /// starting until it finishes.
  Future<T> _runExclusive<T>(Future<T> Function() action) async {
    while (_isSyncing) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    _isSyncing = true;
    try {
      return await action();
    } finally {
      _isSyncing = false;
    }
  }

  /// Checks the sync folder's key file against this device's key. Returns
  /// null when sync isn't set up.
  Future<SyncEncryptionState?> refreshEncryptionState() =>
      _runExclusive(() async {
        final folder = await currentSyncFolder();
        if (folder == null) return null;
        return (await _prepareEncryption(folder)).$1;
      });

  /// Turns sync encryption on with [passphrase]. Returns the recovery code
  /// to show once, if one was created. Throws
  /// [SyncUnknownEncryptedFilesException] when the folder already has
  /// encrypted files under a key this device doesn't have, unless
  /// [allowUnknownEncryptedFiles] is set.
  Future<SyncEnableResult> enableEncryption(
    String passphrase, {
    bool createRecoveryCode = true,
    bool allowUnknownEncryptedFiles = false,
  }) =>
      _runExclusive(() async {
        final folder = await _requireSyncFolder();
        final result = await _encryption.enable(
          folder,
          passphrase,
          createRecoveryCode: createRecoveryCode,
          allowUnknownEncryptedFiles: allowUnknownEncryptedFiles,
        );
        await _prepareEncryption(folder);
        return result;
      });

  /// Allows sync to run unencrypted until encryption is turned on. Callers
  /// must have obtained the user's explicit informed consent first.
  Future<void> allowPlaintextSync() => _runExclusive(() async {
        final folder = await _requireSyncFolder();
        final state = (await _prepareEncryption(folder)).$1;
        if (state.status != SyncEncryptionStatus.off) {
          throw const SyncConfigurationException(
            'Sync encryption is still in use. Turn it off first.',
          );
        }
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(SyncEncryptionService.plaintextSyncPref, true);
        await _prepareEncryption(folder);
      });

  /// Unlocks the folder's sync key on this device. If the device had another
  /// key (a key mismatch), the files under that key are re-encrypted with
  /// the folder's key and the report is returned; the earlier key is kept
  /// read-only until none of its files are left.
  Future<SyncMigrationReport?> unlockEncryption({
    String? passphrase,
    String? recoveryCode,
    SyncMigrationProgress? onProgress,
  }) =>
      _runExclusive(() async {
        final folder = await _requireSyncFolder();
        final previous = await _encryption.cachedKey();
        final key = await _encryption.unlock(
          folder,
          passphrase: passphrase,
          recoveryCode: recoveryCode,
        );
        await _prepareEncryption(folder);
        if (previous == null || previous.keyIdHex == key.keyIdHex) {
          return null;
        }
        return _reencryptUnderFolderKey(folder, key, onProgress);
      });

  /// Re-encrypts files under this device's retired keys with [key], then
  /// forgets those keys if no file under them is left.
  Future<SyncMigrationReport> _reencryptUnderFolderKey(
    SyncFolder folder,
    SyncKey key,
    SyncMigrationProgress? onProgress,
  ) async {
    final retired = await _encryption.retiredKeys();
    final report = await SyncMigrator(
      folder,
      key: key,
      oldKeys: retired,
      beforeFirstDelete: () => _checkFolderKey(folder, key),
    ).reencryptExisting(onProgress: onProgress);
    if (report.complete) {
      await _encryption.dropRetiredKeys(retired.map((k) => k.keyIdHex));
    }
    await _prepareEncryption(folder);
    return report;
  }

  /// Throws unless [key] is still the folder's key. Checked right before a
  /// migration deletes anything.
  Future<void> _checkFolderKey(SyncFolder folder, SyncKey key) async {
    final files = await _encryption.readKeyFiles(folder);
    if (files.isEmpty || files.first.$2.keyIdHex != key.keyIdHex) {
      throw const SyncMigrationAborted(
        "The sync folder's key changed while converting files, so nothing "
        'was deleted. Check sync encryption and try again.',
      );
    }
  }

  /// Requires encryption to be on and unlocked here; returns the state.
  Future<SyncEncryptionState> _requireOn(SyncFolder folder) async {
    final state = (await _prepareEncryption(folder)).$1;
    if (state.status != SyncEncryptionStatus.on || state.key == null) {
      throw const SyncConfigurationException(
        'Sync encryption has to be on and unlocked on this device first.',
      );
    }
    return state;
  }

  /// Sets a new passphrase for the sync key (or restores a missing key
  /// file). Returns a new recovery code if one was created.
  Future<String?> changeSyncPassphrase(String passphrase) =>
      _runExclusive(() async {
        final folder = await _requireSyncFolder();
        final code = await _encryption.setPassphrase(folder, passphrase);
        await _prepareEncryption(folder);
        return code;
      });

  /// Replaces the folder's recovery code with a new one and returns it, to
  /// show once. The old code stops working.
  Future<String> newRecoveryCode() => _runExclusive(() async {
        final folder = await _requireSyncFolder();
        await _requireOn(folder);
        final code = await _encryption.replaceRecoveryCode(folder);
        await _prepareEncryption(folder);
        return code;
      });

  /// "Encrypt existing sync files": converts plaintext and v1 deltas in the
  /// sync folder to v2. Needs encryption on, with the folder's key file
  /// present. [earlierPassphrases] (and a stored v1 passphrase) are tried on
  /// v1 files. Unencrypted files created after encryption was turned on are
  /// only converted with [includeLaterFiles]; the report lists the devices
  /// that wrote them. The stored v1 passphrase is deleted only once the run
  /// is complete and a fresh listing shows no v1 file left.
  Future<SyncMigrationReport> encryptExistingFiles({
    List<String> earlierPassphrases = const [],
    bool includeLaterFiles = false,
    SyncMigrationProgress? onProgress,
  }) =>
      _runExclusive(() async {
        final folder = await _requireSyncFolder();
        final state = await _requireOn(folder);
        final key = state.key!;
        final (keyEntry, keyFile) =
            (await _encryption.readKeyFiles(folder)).first;
        // The earliest trustworthy bound. The local record of when this
        // device started using the key and the folder entry's createdTime
        // can't be edited through the sync folder; the time inside the key
        // file isn't authenticated, so it's only a fallback. The earliest
        // wins so a passphrase change (which rewrites the file and moves its
        // entry time) can't hide files written since encryption was turned
        // on.
        final encryptedSince = [
          await _encryption.keySince(),
          keyEntry.createdTime,
          keyFile.createdAt,
        ].whereType<DateTime>().reduce(
              (a, b) => a.isBefore(b) ? a : b,
            );
        final stored = await _encryption.legacyPassphrase();
        final migrator = SyncMigrator(
          folder,
          key: key,
          oldKeys: state.retiredKeys,
          v1Passphrases: [
            for (final p in earlierPassphrases)
              if (p.trim().isNotEmpty) p.trim(),
            if (stored != null) stored,
          ],
          createdBefore: encryptedSince,
          beforeFirstDelete: () => _checkFolderKey(folder, key),
        );
        final report = await migrator.encryptExisting(
          includeLaterFiles: includeLaterFiles,
          onProgress: onProgress,
        );
        if (state.retiredKeys.isNotEmpty) {
          // Files under an earlier key of this device, left by an unlock
          // that couldn't convert them all.
          final rekey = await migrator.reencryptExisting(
            onProgress: onProgress,
          );
          if (rekey.complete) {
            await _encryption.dropRetiredKeys(
              state.retiredKeys.map((k) => k.keyIdHex),
            );
          }
          report.add(rekey);
        }
        if (stored != null &&
            report.complete &&
            await migrator.countV1Files() == 0) {
          await _encryption.deleteLegacyPassphrase();
        }
        // Files held for this are converted now; other skip records stay.
        await _coordinator.removeSkippedFiles(SyncSkipReason.heldForMigration);
        return report;
      });

  /// Converts every encrypted delta (v2, and v1 if this device has the v1
  /// passphrase) back to plaintext, after checking that every one of them
  /// can be converted. If that check fails nothing is changed and the
  /// report has [SyncMigrationReport.checkedOnly] set. The stored v1
  /// passphrase is deleted once no v1 file is left.
  Future<SyncMigrationReport> _decryptAll(
    SyncFolder folder,
    SyncKey? key,
    List<SyncKey> oldKeys,
    Future<void> Function() beforeFirstDelete,
    SyncMigrationProgress? onProgress,
  ) async {
    final stored = await _encryption.legacyPassphrase();
    final migrator = SyncMigrator(
      folder,
      key: key,
      oldKeys: oldKeys,
      v1Passphrases: [if (stored != null) stored],
      beforeFirstDelete: beforeFirstDelete,
    );
    final check = await migrator.checkDecryptable();
    if (!check.complete) return check;
    final report = await migrator.decryptExisting(onProgress: onProgress);
    if (report.complete &&
        stored != null &&
        await migrator.countV1Files() == 0) {
      await _encryption.deleteLegacyPassphrase();
    }
    return report;
  }

  /// Throws if the folder has a key file again. Checked right before
  /// "Turn off on this device" deletes anything.
  Future<void> _checkNoKeyFile(SyncFolder folder) async {
    if ((await _encryption.readKeyFiles(folder)).isNotEmpty) {
      throw const SyncMigrationAborted(
        'The sync folder has a sync key again, so nothing was deleted. '
        'Check sync encryption and try again.',
      );
    }
  }

  /// "Turn off encryption": checks that every encrypted delta can be
  /// converted back to plaintext, converts them, and if all of them
  /// converted deletes the key file and this device's keys. Other devices
  /// that still have the key ask before they stop encrypting.
  Future<SyncMigrationReport> turnOffEncryption({
    SyncMigrationProgress? onProgress,
  }) =>
      _runExclusive(() async {
        final folder = await _requireSyncFolder();
        final state = await _requireOn(folder);
        final report = await _decryptAll(
          folder,
          state.key,
          state.retiredKeys,
          () => _checkFolderKey(folder, state.key!),
          onProgress,
        );
        if (report.complete && !report.checkedOnly) {
          await _encryption.deleteKeyFiles(folder);
          await _encryption.forgetKey();
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool(SyncEncryptionService.plaintextSyncPref, true);
        }
        await _prepareEncryption(folder);
        return report;
      });

  /// Stops encrypting on this device only, after encryption was turned off
  /// elsewhere and the key file is gone. Files this device can still read
  /// are first converted back, so other devices can read them; the keys are
  /// kept if any could not be converted. Refused while the folder has its
  /// key file.
  Future<SyncMigrationReport?> forgetEncryptionOnThisDevice({
    SyncMigrationProgress? onProgress,
  }) =>
      _runExclusive(() async {
        final folder = await _requireSyncFolder();
        final state = (await _prepareEncryption(folder)).$1;
        if (state.status != SyncEncryptionStatus.keyFileMissing) {
          throw const SyncConfigurationException(
            'The sync folder still uses encryption. Use "Turn off encryption" '
            'instead.',
          );
        }
        SyncMigrationReport? report;
        if (state.key != null || state.retiredKeys.isNotEmpty) {
          report = await _decryptAll(
            folder,
            state.key,
            state.retiredKeys,
            () => _checkNoKeyFile(folder),
            onProgress,
          );
        }
        if (report == null || (report.complete && !report.checkedOnly)) {
          await _encryption.forgetKey();
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool(SyncEncryptionService.plaintextSyncPref, true);
        }
        await _prepareEncryption(folder);
        return report;
      });

  /// Delta files the last imports left unprocessed, by reason.
  Future<Map<SyncSkipReason, int>> getSkippedFileCounts() async {
    final counts = <SyncSkipReason, int>{};
    for (final reason in (await _coordinator.getSkippedFiles()).values) {
      counts[reason] = (counts[reason] ?? 0) + 1;
    }
    return counts;
  }

  /// Drops the sync key and encryption state held in memory (after a purge).
  void _forgetEncryptionInMemory() {
    _coordinator.syncKey = null;
    _coordinator.syncPassphrase = null;
    _coordinator.retiredKeys = const [];
    _encryption.clearCaches();
    encryptionState.value = null;
  }

  /// Resolves the encryption state for [folder] and configures the
  /// coordinator for it. Returns the state and whether it changed since the
  /// last successful sync.
  Future<(SyncEncryptionState, bool)> _prepareEncryption(
    SyncFolder folder,
  ) async {
    final state = await _encryption.resolve(folder);
    encryptionState.value = state;
    _coordinator.syncKey = state.key;
    _coordinator.syncPassphrase = state.legacyPassphrase;
    _coordinator.retiredKeys = state.retiredKeys;

    final prefs = await SharedPreferences.getInstance();
    final changed = prefs.getString(_prefKeyEncryptionMarker) != state.marker;
    if (changed) await _coordinator.clearSkippedFiles();
    if (state.paused) {
      debugPrint('Sync paused: encryption ${state.status.name}');
    }
    return (state, changed);
  }

  /// Records that a sync under [state] completed.
  Future<void> _commitEncryptionMarker(SyncEncryptionState state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefKeyEncryptionMarker, state.marker);
  }

  Future<bool> _performLocalSync() async {
    final syncDirPath = await getSyncDirectory();
    if (syncDirPath == null) return false;
    final syncDir = Directory(syncDirPath);
    final (encryption, _) = await _prepareEncryption(LocalSyncFolder(syncDir));
    if (encryption.paused) return false;

    try {
      // 1. Import remote changes first
      final importResult = await _coordinator.importChanges(syncDir);

      // 2. Export local changes
      await _coordinator.exportChanges(syncDir);

      await _commitEncryptionMarker(encryption);
      return importResult.importedCount > 0;
    } catch (e) {
      if (kDebugMode) {
        print('Local sync failed: $e');
      }
      rethrow;
    }
  }

  Future<bool> _performGoogleSync() async {
    final user = await _googleDrive.currentUser;
    if (user == null) {
      if (kDebugMode) {
        print('Google Sync: Skipping because user is not signed in.');
      }
      return false;
    }

    // Start from an empty temp folder: anything an earlier, interrupted sync
    // left there must not be imported or uploaded now.
    final tempDir = await getTemporaryDirectory();
    final syncTempPath = p.join(tempDir.path, 'google_sync');
    final syncTempDir = Directory(syncTempPath);
    if (await syncTempDir.exists()) {
      await syncTempDir.delete(recursive: true);
    }
    await syncTempDir.create(recursive: true);

    try {
      final (encryption, encryptionChanged) = await _prepareEncryption(
        DriveSyncFolder(_googleDrive),
      );
      if (encryption.paused) return false;

      // 1. Download files from Google Drive to temp dir. After the first
      // sync, only list files created since the cursor.
      final prefs = await SharedPreferences.getInstance();
      final cursorKey =
          '$_prefKeyDriveCursorPrefix${sha256.convert(utf8.encode(user.email))}';
      final legacyCursorKey = '$_prefKeyDriveCursorPrefix${user.email}';
      final cursorIso =
          prefs.getString(cursorKey) ?? prefs.getString(legacyCursorKey);
      if (prefs.containsKey(legacyCursorKey)) {
        if (cursorIso != null && !prefs.containsKey(cursorKey)) {
          await prefs.setString(cursorKey, cursorIso);
        }
        await prefs.remove(legacyCursorKey);
      }
      final fullListing = cursorIso == null || encryptionChanged;
      final remoteFiles = fullListing
          ? await _googleDrive.listSyncFiles()
          : await _googleDrive.listSyncFilesCreatedSince(
              DateTime.parse(cursorIso).subtract(_driveCursorOverlap),
            );
      if (fullListing) {
        await _coordinator.pruneSkippedFiles(
          remoteFiles.map((f) => f.name).whereType<String>().toSet(),
        );
      }
      final processedFiles = await _coordinator.getProcessedFiles();
      final skippedFiles = await _coordinator.getSkippedFileRecords();
      final deviceId = await _coordinator.getDeviceId();
      final fingerprints = <String, String>{
        for (final f in remoteFiles)
          if (f.name != null)
            f.name!: SyncCoordinator.fingerprint(
              int.tryParse(f.size ?? ''),
              f.modifiedTime,
            ),
      };

      final filesToDownload = remoteFiles.where((file) {
        if (file.name == null || file.id == null) return false;
        final name = file.name!;
        if (!SyncCoordinator.isDeltaFile(name)) return false;
        if (name.startsWith(deviceId)) return false;
        // Skipped and unchanged since: retried when the encryption state or
        // the file changes.
        if (skippedFiles[name]?.fingerprint == fingerprints[name]) {
          return false;
        }
        return !SyncCoordinator.isProcessed(processedFiles, name);
      }).toList()
        ..sort((a, b) {
          final timestampA = SyncCoordinator.deltaTimestamp(a.name!);
          final timestampB = SyncCoordinator.deltaTimestamp(b.name!);
          return timestampA.compareTo(timestampB);
        });

      // Download in parallel batches
      await _processInBatches<drive.File>(filesToDownload, (file) async {
        if (kDebugMode) {
          print('-> Downloading sync delta: ${file.name}');
        }
        final targetFile = File(p.join(syncTempDir.path, file.name!));
        await _googleDrive.downloadFile(file.id!, targetFile);
      });

      // 2. Run standard SyncCoordinator logic on temp dir
      // This will import the downloaded files and mark them as processed.
      final importResult = await _coordinator.importChanges(
        syncTempDir,
        fingerprints: fingerprints,
        completeListing: false,
      );

      // Advance the cursor to the newest listed file, but not past a file
      // that failed to import, so it gets listed again next time. Files
      // skipped for an encryption reason don't hold it back: they are
      // retried when the encryption state changes.
      final processedAfterImport = await _coordinator.getProcessedFiles();
      final skippedAfterImport = await _coordinator.getSkippedFileRecords();
      final notImported = filesToDownload
          .where(
            (f) =>
                !SyncCoordinator.isProcessed(processedAfterImport, f.name!) &&
                !skippedAfterImport.containsKey(f.name),
          )
          .toList();
      final nextCursor = notImported.isNotEmpty
          ? _sortedCreatedTimes(notImported).firstOrNull
          : _sortedCreatedTimes(remoteFiles).lastOrNull;
      if (nextCursor != null) {
        await prefs.setString(cursorKey, nextCursor.toUtc().toIso8601String());
      }

      // Export new local changes
      final exportResult = await _coordinator.exportChanges(syncTempDir);

      // 3. Upload this sync's export, and nothing else from the temp folder.
      final exported = exportResult.exportedFileName;
      if (exported != null) {
        await _googleDrive.uploadFile(
          File(p.join(syncTempDir.path, exported)),
          exported,
        );
      }

      await _commitEncryptionMarker(encryption);
      return importResult.importedCount > 0;
      // 4. Cleanup temp dir (handled in finally)
    } catch (e) {
      if (kDebugMode) {
        print('Google sync failed: $e');
      }
      rethrow;
    } finally {
      try {
        if (await syncTempDir.exists()) {
          await syncTempDir.delete(recursive: true);
        }
      } catch (e) {
        if (kDebugMode) {
          print('Cleanup failed: $e');
        }
      }
    }
  }

  // Legacy alias for compatibility if UI calls it
  Future<void> performBackup() async {
    // On pause/background, we at least want to export.
    // We could also import to ensure we are up to date, but export is critical for safely saving work.
    // Changing to full sync for robustness.
    await performSync();
  }

  // Legacy alias for restore
  Future<void> restoreFromLatestBackup() async {
    final syncType = await getSyncType();
    if (syncType == SyncType.local) {
      final syncDirPath = await getSyncDirectory();
      if (syncDirPath == null) return;
      final syncDir = Directory(syncDirPath);
      final (encryption, _) = await _prepareEncryption(
        LocalSyncFolder(syncDir),
      );
      if (!encryption.paused) {
        await _coordinator.importChanges(syncDir);
        await _commitEncryptionMarker(encryption);
      }
    } else {
      // For Google Drive, we need to download and merge.
      await _performGoogleSync();
    }

    await ReminderCoordinator().refreshAllContacts();
    _syncCompleteController.add(null);
  }

  Future<DateTime?> getLastBackupTime() async {
    final prefs = await SharedPreferences.getInstance();
    // Reusing the key from SyncCoordinator if possible, or we can just look at file stats?
    // SyncCoordinator uses 'sync_last_export_time'.
    final iso = prefs.getString('sync_last_export_time');
    if (iso != null) {
      return DateTime.parse(iso);
    }
    return null;
  }

  Future<bool> checkForUpdates() async {
    // Check if there are unprocessed files in sync dir.
    // For now, return false to avoid triggering the "Overwrite" dialog in main.dart.
    // Differential sync should probably happen silently or via explicit Sync.
    return false;
  }

  Future<void> _processInBatches<T>(
    List<T> items,
    Future<void> Function(T) process, {
    int batchSize = 5,
  }) async {
    for (var i = 0; i < items.length; i += batchSize) {
      final end = (i + batchSize < items.length) ? i + batchSize : items.length;
      final batch = items.sublist(i, end);
      await Future.wait(batch.map(process));
    }
  }

  List<DateTime> _sortedCreatedTimes(List<drive.File> files) =>
      files.map((f) => f.createdTime).whereType<DateTime>().toList()..sort();
}
