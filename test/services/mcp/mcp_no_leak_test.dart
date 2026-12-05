import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bnpb/services/mcp/mcp_queue_server.dart';
import 'package:bnpb/services/mcp/mcp_queue_tools.dart';

/// Privacy invariants for the local MCP server:
/// 1. the server source contains no logging calls, so request bodies, bearer
///    tokens, and raw comments can never reach the console;
/// 2. responses to rejected or failing requests never echo tokens, user
///    data, stack traces, or database paths.
void main() {
  group('source-level guarantees', () {
    test('MCP server and tools never call debugPrint/print/log', () {
      final dir = Directory('lib/services/mcp');
      final sources = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();
      expect(sources, isNotEmpty);
      for (final file in sources) {
        final text = file.readAsStringSync();
        expect(text.contains('debugPrint'), isFalse,
            reason: '${file.path} must not log');
        expect(RegExp(r'\bprint\(').hasMatch(text), isFalse,
            reason: '${file.path} must not log');
        expect(text.contains('logger'), isFalse,
            reason: '${file.path} must not log');
      }
    });

    test('MCP sources never contain a SQLCipher path or the DB key', () {
      final dir = Directory('lib/services/mcp');
      for (final file in dir.listSync().whereType<File>()) {
        final text = file.readAsStringSync();
        expect(text.contains('db_encryption_key'), isFalse,
            reason: '${file.path} must not reference the database key');
        expect(text.contains('.sqlite'), isFalse,
            reason: '${file.path} must not reference database paths');
      }
    });
  });

  group('response-level guarantees', () {
    const token = 'correct-horse-battery';
    late McpQueueServer server;

    setUp(() async {
      server = McpQueueServer(
        tools: McpQueueTools(_QuietStore()),
        bearerToken: token,
      );
      await server.start();
    });

    tearDown(() => server.stop());

    Future<String> rawPost(String body, {String? auth}) async {
      final request = await HttpClient()
          .postUrl(Uri.parse('http://127.0.0.1:${server.port}/mcp'));
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      if (auth != null) {
        request.headers.set(HttpHeaders.authorizationHeader, auth);
      }
      request.add(utf8.encode(body));
      final response = await request.close();
      return utf8.decodeStream(response);
    }

    test('a rejected wrong-token request echoes no token and no payload',
        () async {
      final response = await rawPost(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': {
            'name': 'get_candidate',
            'arguments': {'fingerprint': 'fp-secret'},
          },
        }),
        auth: 'Bearer wrong-token',
      );
      expect(response, isNot(contains(token)));
      expect(response, isNot(contains('wrong-token')));
      expect(response, isNot(contains('fp-secret')));
      expect(response, isNot(contains('Exception')));
      expect(response, isNot(contains('.db')));
    });

    test('a parse error returns -32700 without echoing the raw body', () async {
      final response = await rawPost(
        '{not json, "fingerprint": "fp-secret"}',
        auth: 'Bearer $token',
      );
      final parsed = jsonDecode(response) as Map<String, Object?>;
      final error = parsed['error'] as Map<String, Object?>;
      expect(error['code'], -32700);
      expect(response, isNot(contains('fp-secret')));
    });

    test('tool responses never include stack traces or file paths', () async {
      final response = await rawPost(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': {
            'name': 'stage_candidate_resolution',
            'arguments': {
              'fingerprint': 'ghost',
              'contactIds': ['c1'],
            },
          },
        }),
      );
      expect(response, isNot(contains('Exception')));
      expect(response, isNot(contains('at /')));
      expect(response, isNot(contains('.db')));
      expect(response, isNot(contains(token)));
    });
  });
}

class _QuietStore implements McpQueueStore {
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
      {'ok': false, 'error': 'Unknown candidate fingerprint.'};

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
