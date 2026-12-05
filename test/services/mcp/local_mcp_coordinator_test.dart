import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bnpb/services/mcp/local_mcp_coordinator.dart';
import 'package:bnpb/services/mcp/mcp_queue_tools.dart';

class _RecordingStore implements McpQueueStore {
  @override
  Future<Map<String, int>> queueCounts() async => {'pending': 0, 'drafted': 0};

  @override
  Future<List<Map<String, Object?>>> queuePage({
    required int offset,
    required int limit,
    bool dismissed = false,
  }) async =>
      const [];

  @override
  Future<Map<String, Object?>?> candidate(String fingerprint) async => null;

  @override
  Future<List<Map<String, Object?>>> searchContacts({
    required String query,
    required int limit,
  }) async =>
      const [];

  @override
  Future<Map<String, Object?>> stageResolution({
    required String fingerprint,
    required List<String> contactIds,
    String? summary,
    String? medium,
  }) async =>
      {'ok': true};

  @override
  Future<Set<String>> dismissCandidates(List<String> fingerprints) async => {};

  @override
  Future<Map<String, Object?>> createContact(String name) async =>
      {'id': 'new', 'name': name, 'stage': null, 'created': true};

  @override
  Future<Set<String>> restoreCandidates(List<String> fingerprints) async => {};

  @override
  Future<Map<String, Object?>> updateContact({
    required String id,
    String? name,
    String? nickname,
    String? location,
    String? stage,
  }) async =>
      {
        'ok': true,
        'contact': {'id': id, 'name': name, 'location': location}
      };

  @override
  Future<Map<String, Object?>> deleteContact(String id) async =>
      {'ok': true, 'id': id};

  @override
  Future<List<String>> listLocations() async => const ['Santa Ana'];
}

void main() {
  late LocalMcpCoordinator coordinator;
  late int storeCount;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storeCount = 0;
    coordinator = LocalMcpCoordinator.instance
      ..platformIsMacOS = false
      ..tokenProviderOverride = () async {
        return 'test-token';
      }
      ..storeFactoryOverride = () {
        storeCount++;
        return _RecordingStore();
      };
    await coordinator.stop();
  });

  test('never starts when the platform is not macOS', () async {
    await SharedPreferences.getInstance()
        .then((p) => p.setBool('mcp_enabled', true));
    final started = await coordinator.startIfEnabled();
    expect(started, false);
    expect(coordinator.isRunning, false);
    expect(storeCount, 0);
  });

  test('starts only when enabled, on macOS, with a token', () async {
    coordinator.platformIsMacOS = true;

    // Off by default: no start even on macOS.
    expect(await coordinator.startIfEnabled(), false);
    expect(storeCount, 0);

    await coordinator.setEnabled(true);
    expect(coordinator.isRunning, true);
    expect(storeCount, 1);
    expect(coordinator.serverUrl, startsWith('http://127.0.0.1:'));
    expect(coordinator.isEnabled(), completion(isTrue));

    // Disabling stops the server and persists the off state.
    await coordinator.setEnabled(false);
    expect(coordinator.isRunning, false);
    expect(await coordinator.isEnabled(), isFalse);
  });

  test('does not start when the token is unavailable', () async {
    coordinator
      ..platformIsMacOS = true
      ..tokenProviderOverride = () async => null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('mcp_enabled', true);
    expect(await coordinator.startIfEnabled(), false);
    expect(coordinator.isRunning, false);
  });

  test('a failed enable turns the persisted setting back off', () async {
    coordinator
      ..platformIsMacOS = true
      ..tokenProviderOverride = () async => null;
    expect(await coordinator.setEnabled(true), false);
    expect(await coordinator.isEnabled(), isFalse);
  });

  test('startIfEnabled is idempotent while running', () async {
    coordinator.platformIsMacOS = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('mcp_enabled', true);
    expect(await coordinator.startIfEnabled(), true);
    expect(await coordinator.startIfEnabled(), true);
    expect(storeCount, 1);
    await coordinator.stop();
    expect(coordinator.isRunning, false);
  });

  test('disabling while a start is waiting cannot orphan the server', () async {
    coordinator.platformIsMacOS = true;
    final token = Completer<String?>();
    coordinator.tokenProviderOverride = () => token.future;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('mcp_enabled', true);

    final starting = coordinator.startIfEnabled();
    await Future<void>.delayed(Duration.zero);
    final stopping = coordinator.stop();
    token.complete('test-token');

    expect(await starting, true);
    await stopping;
    expect(coordinator.isRunning, false);
  });
}
