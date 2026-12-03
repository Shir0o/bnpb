import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One-time, best-effort removal of every artifact the deleted in-app AI
/// features left behind on an upgraded device:
///
/// - provider credentials in secure storage (Gemini, Anthropic, Hugging Face)
/// - `ai.*` SharedPreferences keys and the removed Ask screen's history
/// - downloaded model files (`ai_models/`) and the semantic vector index
///   (`semantic_vectors.db`)
///
/// The service never touches the encrypted database, contacts,
/// interactions, prayer data, backups, MCP token, or the database key.
/// Individual failures are swallowed so a transient secure-storage or
/// filesystem error can never block app startup; nothing about the
/// removed credentials or model paths is logged.
class AiRemovalCleanupService {
  AiRemovalCleanupService({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _doneFlagKey = 'ai_removal_cleanup_done';

  /// Secure-storage keys that held in-app AI provider credentials.
  static const List<String> _secureKeys = [
    'gemini_api_key', // legacy pre-V2 Gemini key (already purge-targeted)
    'gemini_api_key_v2', // cloud backend key
    'anthropic_api_key',
    'ai.huggingface_token',
  ];

  /// SharedPreferences keys owned by removed AI features.
  static const List<String> _prefKeys = [
    'ask_page.query_history',
    'ai_recommendations_cache',
    'ai_recommendations_fingerprint',
    'ai_recommendations_timestamp',
    'legacy_gemini_purged',
  ];

  /// Preference keys to remove by prefix: every surviving `ai.*` flag,
  /// backend selector, and per-provider model id.
  static const String _prefPrefix = 'ai.';

  final FlutterSecureStorage _storage;

  /// Runs the cleanup once per install. Returns `true` when the cleanup
  /// actually ran. Later launches skip straight past it.
  Future<bool> runIfNeeded() async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_doneFlagKey) ?? false) return false;
    } catch (_) {
      // If preferences cannot be read, still attempt the best-effort sweep.
    }
    final complete = await cleanup();
    if (complete) {
      try {
        await prefs?.setBool(_doneFlagKey, true);
      } catch (_) {
        // Best-effort: without the flag the next launch just re-runs the
        // (idempotent) cleanup.
      }
    }
    return true;
  }

  /// Explicit purge that ignores the one-time flag (used by purge-all).
  /// Returns `false` when a remnant could not be removed.
  Future<bool> purge() => cleanup();

  /// Best-effort sweep. No individual failure is fatal. Returns `false` when
  /// any remnant could not be removed, so the one-time flag is not set and the
  /// sweep is retried on the next launch.
  Future<bool> cleanup() async {
    var complete = true;
    for (final key in _secureKeys) {
      try {
        await _storage.delete(key: key);
      } catch (_) {
        complete = false;
      }
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final doomed = prefs
          .getKeys()
          .where(
              (key) => key.startsWith(_prefPrefix) || _prefKeys.contains(key))
          .toList();
      for (final key in doomed) {
        if (!await prefs.remove(key)) {
          complete = false;
        }
      }
    } catch (_) {
      complete = false;
    }

    try {
      final dir = await getApplicationSupportDirectory();
      final aiModels = Directory(p.join(dir.path, 'ai_models'));
      if (await aiModels.exists()) {
        await aiModels.delete(recursive: true);
      }
      for (final name in const [
        'semantic_vectors.db',
        'semantic_vectors.db-wal',
        'semantic_vectors.db-shm',
      ]) {
        final file = File(p.join(dir.path, name));
        if (await file.exists()) {
          await file.delete();
        }
      }
    } catch (_) {
      complete = false;
    }
    return complete;
  }
}
