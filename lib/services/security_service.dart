import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../constants/storage.dart';
import '../db/db_helper.dart';
import 'ai_removal_cleanup.dart';
import 'sync_crypto.dart';

/// Coordinates secure storage, biometric authentication, and data purging.
class SecurityService {
  SecurityService._();

  static final SecurityService _instance = SecurityService._();
  static SecurityService? _testOverride;

  /// Singleton accessor.
  factory SecurityService() => _testOverride ?? _instance;

  @visibleForTesting
  static void overrideForTest(SecurityService service) {
    _testOverride = service;
  }

  @visibleForTesting
  static void resetTestOverride() {
    _testOverride = null;
  }

  static const _dbKeyStorageKey = 'db_encryption_key';
  static const _passwordHashKey = 'lock_password_hash';
  static const _passwordSaltKey = 'lock_password_salt';
  static const _biometricToggleKey = 'lock_biometric_enabled';
  // Format-v1 sync passphrase (only read now, to upgrade to the sync key).
  static const _syncPassphraseKey = 'sync_passphrase';
  // The shared sync key {keyId, DEK}. The passphrase is never stored.
  static const _syncKeyV2Key = 'sync_key_v2';
  // Earlier sync keys this device used, kept read-only so files written
  // under them stay readable after the folder's key changes.
  static const _syncKeyringKey = 'sync_keyring_v2';

  /// Sync preferences a purge removes (cursors are removed by prefix).
  static const syncPrefsToPurge = [
    'sync_encryption_key_id',
    'sync_encryption_key_since',
    'sync_encryption_marker',
    'sync_skipped_files',
    'sync_directory_path',
    'sync_type',
  ];

  static final List<void Function()> _purgeListeners = [];

  /// Registers [listener] to run after [secureDeleteAllData], so services
  /// can drop keys and state they hold in memory.
  static void addPurgeListener(void Function() listener) {
    if (!_purgeListeners.contains(listener)) _purgeListeners.add(listener);
  }

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  final LocalAuthentication _localAuth = LocalAuthentication();

  /// Lazily generates and returns the SQLCipher key used to encrypt the database.
  Future<String> obtainDatabaseKey() async {
    try {
      final existing = await _secureStorage.read(key: _dbKeyStorageKey);
      if (existing != null && existing.isNotEmpty) {
        return existing;
      }
    } catch (_) {
      if (kDebugMode) {
        debugPrint('Secure storage read failed, checking fallback.');
      }
    }

    try {
      final fallback = await _getFallbackKey();
      if (fallback != null) return fallback;
    } catch (_) {
      if (kDebugMode) {
        debugPrint('Fallback key read failed.');
      }
    }

    final random = Random.secure();
    final bytes = List<int>.generate(64, (_) => random.nextInt(256));
    final encoded = base64Encode(bytes);

    try {
      await _secureStorage.write(key: _dbKeyStorageKey, value: encoded);
    } catch (_) {
      if (kDebugMode) {
        debugPrint('Secure storage write failed, saving to fallback.');
      }
      await _saveFallbackKey(encoded);
    }
    return encoded;
  }

  Future<String?> _getFallbackKey() async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, '.db_key'));
    if (await file.exists()) {
      return await file.readAsString();
    }
    return null;
  }

  Future<void> _saveFallbackKey(String key) async {
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final file = File(p.join(dir.path, '.db_key'));
    await file.writeAsString(key);
  }

  // Per-install bearer token for the local MCP queue server. Kept in secure
  // storage, never SharedPreferences; the Settings view may display it
  // because the user must paste it into their MCP client config.
  static const _mcpBearerTokenKey = 'mcp_bearer_token';

  /// Returns the per-install MCP bearer token, generating and persisting one
  /// in secure storage on first use. The value is never logged.
  Future<String> getOrCreateMcpToken() async {
    final existing = await _secureStorage.read(key: _mcpBearerTokenKey);
    if (existing != null && existing.isNotEmpty) return existing;

    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final token = base64Url.encode(bytes).replaceAll('=', '');
    await _secureStorage.write(key: _mcpBearerTokenKey, value: token);
    return token;
  }

  /// Indicates whether a passcode has been configured.
  Future<bool> hasPasscode() async {
    final hash = await _secureStorage.read(key: _passwordHashKey);
    return hash != null && hash.isNotEmpty;
  }

  /// Enables or disables the passcode lock. Passing `null` clears the lock.
  Future<void> setPasscode(String? passcode) async {
    if (passcode == null || passcode.isEmpty) {
      await _secureStorage.delete(key: _passwordHashKey);
      await _secureStorage.delete(key: _passwordSaltKey);
      await _secureStorage.delete(key: _biometricToggleKey);
      return;
    }

    final salt = _generateSalt();
    final hash = _hashPasscode(passcode, salt);
    await _secureStorage.write(
      key: _passwordSaltKey,
      value: base64Encode(salt),
    );
    await _secureStorage.write(key: _passwordHashKey, value: hash);
  }

  /// Validates the supplied passcode against stored credentials.
  Future<bool> verifyPasscode(String passcode) async {
    final storedHash = await _secureStorage.read(key: _passwordHashKey);
    final storedSalt = await _secureStorage.read(key: _passwordSaltKey);
    if (storedHash == null || storedSalt == null) {
      return false;
    }

    final salt = base64Decode(storedSalt);
    final computed = _hashPasscode(passcode, salt);
    return _secureEquals(computed.codeUnits, storedHash.codeUnits);
  }

  /// Whether a shared sync passphrase has been configured.
  Future<bool> hasSyncPassphrase() async {
    final value = await _secureStorage.read(key: _syncPassphraseKey);
    return value != null && value.isNotEmpty;
  }

  /// Returns the shared sync passphrase from secure storage, if configured.
  Future<String?> getSyncPassphrase() async {
    final value = await _secureStorage.read(key: _syncPassphraseKey);
    return (value == null || value.isEmpty) ? null : value;
  }

  /// Sets or clears the shared sync passphrase.
  Future<void> setSyncPassphrase(String? passphrase) async {
    if (passphrase == null || passphrase.trim().isEmpty) {
      await _secureStorage.delete(key: _syncPassphraseKey);
      return;
    }
    await _secureStorage.write(
      key: _syncPassphraseKey,
      value: passphrase.trim(),
    );
  }

  /// Returns the cached sync key, if this device has one.
  Future<SyncKey?> getSyncKey() async =>
      SyncKey.fromStorage(await _secureStorage.read(key: _syncKeyV2Key));

  /// Caches or clears the sync key.
  Future<void> setSyncKey(SyncKey? key) async {
    if (key == null) {
      await _secureStorage.delete(key: _syncKeyV2Key);
      return;
    }
    await _secureStorage.write(key: _syncKeyV2Key, value: key.toStorage());
  }

  /// Earlier sync keys kept for reading old files.
  Future<List<SyncKey>> getSyncKeyring() async {
    final raw = await _secureStorage.read(key: _syncKeyringKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final item in jsonDecode(raw) as List)
          if (SyncKey.fromStorage(item as String?) case final SyncKey key) key,
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> setSyncKeyring(List<SyncKey> keys) async {
    if (keys.isEmpty) {
      await _secureStorage.delete(key: _syncKeyringKey);
      return;
    }
    await _secureStorage.write(
      key: _syncKeyringKey,
      value: jsonEncode([for (final k in keys) k.toStorage()]),
    );
  }

  /// Whether biometric authentication is currently toggled on.
  Future<bool> isBiometricEnabled() async {
    final value = await _secureStorage.read(key: _biometricToggleKey);
    return value == 'true';
  }

  /// Toggles biometric authentication. Returns `false` when the requested state
  /// cannot be satisfied (e.g., no biometrics available).
  Future<bool> setBiometricEnabled(bool enabled) async {
    final canUse = await canUseBiometrics();
    if (!enabled) {
      await _secureStorage.write(key: _biometricToggleKey, value: 'false');
      return true;
    }

    if (!canUse) {
      return false;
    }

    await _secureStorage.write(key: _biometricToggleKey, value: 'true');
    return true;
  }

  /// Returns true if the device is capable of using biometrics and the user has
  /// at least one biometric enrolled.
  Future<bool> canUseBiometrics() async {
    try {
      final canCheck = await _localAuth.canCheckBiometrics;
      final supported = await _localAuth.isDeviceSupported();
      final hasEnrolled = await _localAuth.getAvailableBiometrics();
      return canCheck && supported && hasEnrolled.isNotEmpty;
    } on Exception {
      return false;
    }
  }

  /// Attempts biometric authentication, returning true on success.
  Future<bool> authenticateWithBiometrics() async {
    try {
      final result = await _localAuth.authenticate(
        localizedReason: 'Unlock your private address book',
      );
      return result;
    } on Exception {
      return false;
    }
  }

  /// Securely deletes the encrypted database, rolling backups, and all stored
  /// credentials. Returns `true` when the purge completed, including removal
  /// of leftover in-app AI artifacts.
  Future<bool> secureDeleteAllData() async {
    // 1. Close any open database connection via DBHelper to release file locks.
    await DBHelper().close();

    final databasesPath = await getDatabasesPath();
    final dbFile = File(
      p.join(databasesPath, StorageConstants.databaseFileName),
    );
    final docsDir = await getApplicationDocumentsDirectory();
    final backupDir = Directory(
      p.join(docsDir.path, StorageConstants.backupDirectory),
    );

    var complete = true;

    // 2. Clear credentials from secure storage first.
    await _secureStorage.delete(key: _dbKeyStorageKey);
    await _secureStorage.delete(key: _passwordHashKey);
    await _secureStorage.delete(key: _passwordSaltKey);
    await _secureStorage.delete(key: _biometricToggleKey);
    await _secureStorage.delete(key: _mcpBearerTokenKey);
    await _secureStorage.delete(key: _syncPassphraseKey);
    await _secureStorage.delete(key: _syncKeyV2Key);
    await _secureStorage.delete(key: _syncKeyringKey);
    for (final listener in List.of(_purgeListeners)) {
      try {
        listener();
      } catch (e) {
        debugPrint('Purge listener failed: $e');
      }
    }

    // 3. Securely wipe and remove database files.
    if (await dbFile.exists()) {
      await securelyWipeFile(dbFile);
    }

    // Also wipe WAL and SHM files if they exist (common for SQLite)
    final walFile = File('${dbFile.path}-wal');
    if (await walFile.exists()) {
      await securelyWipeFile(walFile);
    }
    final shmFile = File('${dbFile.path}-shm');
    if (await shmFile.exists()) {
      await securelyWipeFile(shmFile);
    }

    // Also close any other cached databases and handle sqflite cleanup.
    await closeDatabases();

    // 4. Clean up backups and fallback key.
    if (await backupDir.exists()) {
      final backups = await backupDir.list().toList();
      await Future.wait(backups.whereType<File>().map(securelyWipeFile));
      await backupDir.delete(recursive: true);
    }

    final supportDir = await getApplicationSupportDirectory();
    final fallbackKeyFile = File(p.join(supportDir.path, '.db_key'));
    if (await fallbackKeyFile.exists()) {
      await securelyWipeFile(fallbackKeyFile);
    }

    // Clear sync configuration/cursors and any local sync files.
    final prefs = await SharedPreferences.getInstance();
    final syncDirPath = prefs.getString('sync_directory_path');
    if (syncDirPath != null && syncDirPath.trim().isNotEmpty) {
      final syncDir = Directory(syncDirPath);
      if (await syncDir.exists()) {
        final syncFiles = await syncDir.list().toList();
        await Future.wait(
          syncFiles.whereType<File>().where((file) {
            final name = p.basename(file.path);
            return name.endsWith('_data.json') ||
                name.endsWith('_data.json.tmp') ||
                name.endsWith('_data.enc') ||
                name.endsWith('_data.enc.tmp');
          }).map(securelyWipeFile),
        );
      }
    }
    final syncPrefKeys = prefs
        .getKeys()
        .where((key) => key.startsWith('google_drive_sync_cursor_'))
        .toList();
    for (final key in syncPrefKeys) {
      await prefs.remove(key);
    }
    for (final key in syncPrefsToPurge) {
      await prefs.remove(key);
    }

    // 5. Remove every remaining in-app AI artifact (model files, semantic
    // vector index, provider credentials, ai.* preferences). These don't
    // contain user data but they're large or sensitive and re-downloading
    // after a purge is the user's explicit intent.
    final aiCleanupComplete = await AiRemovalCleanupService().purge();
    if (!aiCleanupComplete) {
      complete = false;
    }

    return complete;
  }

  Future<void> closeDatabases() async {
    final databasesPath = await getDatabasesPath();
    final dbFile = File(
      p.join(databasesPath, StorageConstants.databaseFileName),
    );
    final dbPath = dbFile.path;
    try {
      await databaseFactory.deleteDatabase(dbPath);
    } on DatabaseException {
      // Ignore when the database has already been removed or was never created.
    }
  }

  bool _secureEquals(List<int> a, List<int> b) {
    if (a.length != b.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  List<int> _generateSalt() {
    final random = Random.secure();
    return List<int>.generate(32, (_) => random.nextInt(256));
  }

  String _hashPasscode(String passcode, List<int> salt) {
    final passcodeBytes = utf8.encode(passcode);
    final input = <int>[...salt, ...passcodeBytes];
    final hash = sha256.convert(input);
    return base64Encode(hash.bytes);
  }

  /// Overwrites [file] with zeros, then deletes it.
  static Future<void> securelyWipeFile(File file) async {
    final length = await file.length();
    final raf = await file.open(mode: FileMode.write);
    const chunkSize = 4096;
    final zeros = List<int>.filled(chunkSize, 0);

    var remaining = length;
    while (remaining > 0) {
      final toWrite = remaining > chunkSize ? chunkSize : remaining;
      await raf.writeFrom(zeros, 0, toWrite);
      remaining -= toWrite;
    }

    await raf.close();
    await file.delete();
  }
}
