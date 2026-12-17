import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../db/db_helper.dart';

/// Stores small app and relationship metadata inside the SQLCipher database
/// instead of plaintext SharedPreferences.
///
/// Values written before this store existed are read from SharedPreferences
/// once, copied into the encrypted `app_state` table, and removed from
/// SharedPreferences.
class SecureAppStateStore {
  SecureAppStateStore({DBHelper? dbHelper}) : _dbHelper = dbHelper;

  final DBHelper? _dbHelper;

  /// Resolves the current [DBHelper] at call time so test overrides apply.
  DBHelper get _stateDb => _dbHelper ?? DBHelper();

  Future<String?> readString(String key) async {
    final stored = await _readFromDb(key);
    if (stored != null) return stored;
    return _migrateLegacyString(key);
  }

  Future<void> writeString(String key, String value) =>
      _stateDb.setAppState(key, value);

  Future<void> remove(String key) => _stateDb.deleteAppState(key);

  Future<List<String>> readStringList(String key) async {
    final raw = await readString(key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.whereType<String>().toList();
    } catch (_) {
      // Corrupt value; treat as empty.
    }
    return const [];
  }

  Future<void> writeStringList(String key, List<String> values) =>
      writeString(key, jsonEncode(values));

  Future<String?> _readFromDb(String key) async {
    try {
      return await _stateDb.getAppState(key);
    } catch (_) {
      return null;
    }
  }

  Future<String?> _migrateLegacyString(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.get(key);
      final String? value;
      if (raw is String) {
        value = raw;
      } else if (raw is List) {
        value = jsonEncode(raw.map((entry) => '$entry').toList());
      } else {
        value = null;
      }
      if (value == null) return null;
      await _stateDb.setAppState(key, value);
      await prefs.remove(key);
      return value;
    } catch (_) {
      return null;
    }
  }
}

/// Shared encrypted store for dismissed relationship insights. Both the mobile
/// and macOS analytics views write the same key through it.
class AnalyticsInsightStore {
  const AnalyticsInsightStore();

  static const String key = 'analytics.insights.dismissed';

  Future<Set<String>> loadDismissed() async =>
      (await SecureAppStateStore().readStringList(key)).toSet();

  Future<void> saveDismissed(Set<String> ids) =>
      SecureAppStateStore().writeStringList(key, ids.toList());
}
