import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../db/db_helper.dart';
import '../security_service.dart';
import 'db_mcp_queue_store.dart';
import 'mcp_queue_server.dart';
import 'mcp_queue_tools.dart';

/// Owns the lifecycle of the local MCP queue server.
///
/// The server starts only on macOS, only when the user enabled it in Settings,
/// and only once the app is unlocked (the shell mounts behind SecurityGate).
/// It is stopped when the setting turns off, when the shell disposes (app
/// quit), and by [stop] from anywhere a hook exists. The bearer token comes
/// from platform secure storage, never SharedPreferences.
class LocalMcpCoordinator {
  LocalMcpCoordinator._();

  static final LocalMcpCoordinator instance = LocalMcpCoordinator._();

  static const _prefKeyEnabled = 'mcp_enabled';

  /// Overridable for tests running on non-macOS hosts.
  @visibleForTesting
  bool platformIsMacOS = Platform.isMacOS;

  /// Overridable for tests; defaults to the per-install secure-storage token.
  @visibleForTesting
  Future<String?> Function()? tokenProviderOverride;

  /// Overridable for tests that inject a fake [McpQueueStore].
  @visibleForTesting
  McpQueueStore Function()? storeFactoryOverride;

  McpQueueServer? _server;

  bool get isRunning => _server?.isRunning ?? false;

  String? get serverUrl => _server?.url;

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefKeyEnabled) ?? false;
  }

  /// Starts the server if macOS, the setting is on, and it is not running.
  /// Returns whether the server ended up running.
  Future<bool> startIfEnabled() async {
    if (isRunning) return true;
    if (!platformIsMacOS) return false;
    if (!await isEnabled()) return false;

    final tokenProvider =
        tokenProviderOverride ?? SecurityService().getOrCreateMcpToken;
    String? token;
    try {
      token = await tokenProvider();
    } catch (_) {
      return false;
    }
    if (token == null || token.isEmpty) return false;

    final store = storeFactoryOverride?.call() ?? DbMcpQueueStore(DBHelper());
    final server = McpQueueServer(
      tools: McpQueueTools(store),
      bearerToken: token,
    );
    try {
      await server.start();
    } catch (_) {
      _server = null;
      return false;
    }
    _server = server;
    return true;
  }

  /// Persists the Settings toggle and starts or stops the server accordingly.
  Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKeyEnabled, enabled);
    if (enabled) {
      await startIfEnabled();
    } else {
      await stop();
    }
  }

  Future<void> stop() async {
    await _server?.stop();
    _server = null;
  }
}
