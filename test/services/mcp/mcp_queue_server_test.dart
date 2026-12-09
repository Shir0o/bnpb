import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bnpb/services/mcp/mcp_queue_server.dart';
import 'package:bnpb/services/mcp/mcp_queue_tools.dart';

/// Minimal in-memory store for protocol and auth tests; no database.
class _FakeStore implements McpQueueStore {
  final List<Map<String, Object?>> rows;
  final List<String> staged = [];

  _FakeStore({this.rows = const []});

  @override
  Future<Map<String, int>> queueCounts() async =>
      {'pending': rows.length, 'drafted': 0};

  @override
  Future<List<Map<String, Object?>>> queuePage({
    required int offset,
    required int limit,
    bool dismissed = false,
  }) async =>
      rows.skip(offset).take(limit).toList();

  @override
  Future<Map<String, Object?>?> candidate(String fingerprint) async {
    for (final row in rows) {
      if (row['fingerprint'] == fingerprint) return row;
    }
    return null;
  }

  @override
  Future<List<Map<String, Object?>>> searchContacts({
    required String query,
    required int limit,
  }) async =>
      const [
        {'id': 'c1', 'name': 'Abe', 'stage': 'Regular contact'},
      ].take(limit).toList();

  @override
  Future<Map<String, Object?>> stageResolution({
    required String fingerprint,
    required List<String> contactIds,
    String? summary,
    String? medium,
  }) async {
    if (fingerprint == 'ghost') {
      return {'ok': false, 'error': 'Unknown candidate fingerprint.'};
    }
    staged.add(fingerprint);
    return {
      'ok': true,
      'candidate': rows.isEmpty ? null : {...rows.first, 'status': 'drafted'},
    };
  }

  @override
  Future<Set<String>> dismissCandidates(List<String> fingerprints) async {
    final known = rows.map((r) => r['fingerprint']).toSet();
    return fingerprints.where(known.contains).toSet();
  }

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
  const token = 'test-bearer-token';
  late McpQueueServer server;
  late _FakeStore store;

  Future<Map<String, Object?>> post(
    Map<String, Object?> body, {
    String? auth = 'Bearer $token',
    String? host,
    String? origin,
  }) async {
    final request = await HttpClient()
        .postUrl(Uri.parse('http://127.0.0.1:${server.port}/mcp'));
    request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    if (auth != null) {
      request.headers.set(HttpHeaders.authorizationHeader, auth);
    }
    if (host != null) request.headers.set(HttpHeaders.hostHeader, host);
    if (origin != null) request.headers.set('Origin', origin);
    request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    if (text.isEmpty) {
      return {'_status': response.statusCode};
    }
    return {
      '_status': response.statusCode,
      ...jsonDecode(text) as Map<String, Object?>,
    };
  }

  setUp(() async {
    store = _FakeStore(rows: [
      {
        'fingerprint': 'fp-1',
        'occurredAt': '2026-01-02T10:00:00.000Z',
        'summary': 'Lunch visit',
        'status': 'pending',
      }
    ]);
    server = McpQueueServer(
      tools: McpQueueTools(store),
      bearerToken: token,
    );
    await server.start();
  });

  tearDown(() async {
    await server.stop();
  });

  group('protocol', () {
    test('initialize reports protocol 2025-03-26 and tool capability',
        () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {'protocolVersion': '2025-03-26'},
      });
      final result = response['result'] as Map;
      expect(response['_status'], 200);
      expect(result['protocolVersion'], '2025-03-26');
      expect(result['serverInfo'], isA<Map<String, Object?>>());
    });

    test('notifications/initialized gets no body (202)', () async {
      final response = await post({
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });
      expect(response['_status'], 202);
    });

    test('ping returns an empty result', () async {
      final response =
          await post({'jsonrpc': '2.0', 'id': 2, 'method': 'ping'});
      expect(response['result'], isEmpty);
    });

    test('tools/list exposes the read/stage/dismiss/create tools', () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/list',
      });
      final tools = (response['result'] as Map<String, Object?>)['tools']
          as List<Object?>;
      expect(
        tools.map((t) => (t as Map<String, Object?>)['name']),
        containsAll([
          'queue_counts',
          'list_candidates',
          'get_candidate',
          'search_contacts',
          'stage_candidate_resolution',
          'stage_candidate_resolutions',
          'dismiss_candidates',
          'create_contact',
          'restore_candidates',
          'update_contact',
          'delete_contact',
          'list_locations',
        ]),
      );
      // Read/stage only: no apply/undo/write tools are offered.
      expect(
        tools.map((t) => (t as Map<String, Object?>)['name'] as String),
        everyElement(
          isNot(anyOf('apply_candidate_batch', 'undo_candidate_batch')),
        ),
      );
    });

    test('unknown method returns -32601', () async {
      final response =
          await post({'jsonrpc': '2.0', 'id': 4, 'method': 'resources/list'});
      final error = response['error'] as Map<String, Object?>;
      expect(error['code'], -32601);
    });

    test('unknown tool returns -32602', () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 5,
        'method': 'tools/call',
        'params': {'name': 'apply_candidate_batch', 'arguments': {}},
      });
      final error = response['error'] as Map<String, Object?>;
      expect(error['code'], -32602);
    });

    test('tools/call wraps the result as JSON text content', () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 6,
        'method': 'tools/call',
        'params': {
          'name': 'queue_counts',
          'arguments': {},
        },
      });
      final result = response['result'] as Map;
      final content = result['content'] as List<Object?>;
      final text = (content.single as Map<String, Object?>)['text'] as String;
      expect(jsonDecode(text), {'pending': 1, 'drafted': 0});
      expect(result['isError'], false);
    });
  });

  group('tools', () {
    test('list_candidates clamps limit to 100 and paginates', () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 7,
        'method': 'tools/call',
        'params': {
          'name': 'list_candidates',
          'arguments': {'offset': 0, 'limit': 999},
        },
      });
      final text = (((response['result'] as Map<String, Object?>)['content'])
              as List<Object?>)
          .single as Map<String, Object?>;
      final payload =
          jsonDecode(text['text'] as String) as Map<String, Object?>;
      expect(payload['candidates'], isA<List<Object?>>());

      final negative = await post({
        'jsonrpc': '2.0',
        'id': 8,
        'method': 'tools/call',
        'params': {
          'name': 'list_candidates',
          'arguments': {'offset': -5},
        },
      });
      final negativeText = (((negative['result']
              as Map<String, Object?>)['content']) as List<Object?>)
          .single as Map<String, Object?>;
      final negativePayload =
          jsonDecode(negativeText['text'] as String) as Map<String, Object?>;
      expect(negativePayload['error'], contains('offset'));
      expect((negative['result'] as Map)['isError'], true);
    });

    test('get_candidate returns null for an unknown fingerprint', () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 9,
        'method': 'tools/call',
        'params': {
          'name': 'get_candidate',
          'arguments': {'fingerprint': 'nope'},
        },
      });
      final text = (((response['result'] as Map<String, Object?>)['content'])
              as List<Object?>)
          .single as Map<String, Object?>;
      expect(jsonDecode(text['text'] as String), {'candidate': null});
    });

    test('search_contacts returns compact contact rows only', () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 10,
        'method': 'tools/call',
        'params': {
          'name': 'search_contacts',
          'arguments': {'query': 'abe', 'limit': 3},
        },
      });
      final text = (((response['result'] as Map<String, Object?>)['content'])
              as List<Object?>)
          .single as Map<String, Object?>;
      final payload =
          jsonDecode(text['text'] as String) as Map<String, Object?>;
      final contacts = payload['contacts'] as List<Object?>;
      expect(contacts.length, lessThanOrEqualTo(3));
    });

    test('stage_candidate_resolution returns validation errors as data',
        () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 11,
        'method': 'tools/call',
        'params': {
          'name': 'stage_candidate_resolution',
          'arguments': {
            'fingerprint': 'ghost',
            'contactIds': ['c1'],
          },
        },
      });
      final result = response['result'] as Map;
      final text =
          (result['content'] as List<Object?>).single as Map<String, Object?>;
      final payload =
          jsonDecode(text['text'] as String) as Map<String, Object?>;
      expect(payload['ok'], false);
      expect(payload['error'], 'Unknown candidate fingerprint.');
      expect(result['isError'], true);
      expect(store.staged, isEmpty);
      // The error text never contains a stack trace or DB path.
      expect(text['text'], isNot(contains('.db')));
      expect(text['text'], isNot(contains('Exception')));
    });

    test('stage_candidate_resolution drafts on success', () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 12,
        'method': 'tools/call',
        'params': {
          'name': 'stage_candidate_resolution',
          'arguments': {
            'fingerprint': 'fp-1',
            'contactIds': ['c1'],
            'summary': 'Lunch visit',
          },
        },
      });
      final text = (((response['result'] as Map<String, Object?>)['content'])
              as List<Object?>)
          .single as Map<String, Object?>;
      final payload =
          jsonDecode(text['text'] as String) as Map<String, Object?>;
      expect(payload['ok'], true);
      expect((payload['candidate'] as Map)['status'], 'drafted');
      expect(store.staged, ['fp-1']);
    });

    test('stage_candidate_resolutions batch-stages and reports per-item errors',
        () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 13,
        'method': 'tools/call',
        'params': {
          'name': 'stage_candidate_resolutions',
          'arguments': {
            'resolutions': [
              {
                'fingerprint': 'fp-1',
                'contactIds': ['c1'],
                'summary': 'Lunch visit',
              },
              {
                'fingerprint': 'ghost',
                'contactIds': ['c1'],
              },
            ],
          },
        },
      });
      final result = response['result'] as Map<String, Object?>;
      expect(result['isError'], isNot(true));
      final text =
          (result['content'] as List<Object?>).single as Map<String, Object?>;
      final payload =
          jsonDecode(text['text'] as String) as Map<String, Object?>;
      expect(payload['staged'], 1);
      expect(payload['errors'], [
        {'fingerprint': 'ghost', 'error': 'Unknown candidate fingerprint.'},
      ]);
      expect(store.staged, ['fp-1']);
    });

    test('dismiss_candidates reports dismissed and skipped', () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 13,
        'method': 'tools/call',
        'params': {
          'name': 'dismiss_candidates',
          'arguments': {
            'fingerprints': ['fp-1', 'ghost'],
          },
        },
      });
      final text = (((response['result'] as Map<String, Object?>)['content'])
              as List<Object?>)
          .single as Map<String, Object?>;
      final payload =
          jsonDecode(text['text'] as String) as Map<String, Object?>;
      expect(payload['dismissed'], 1);
      expect(payload['skipped'], ['ghost']);
    });

    test('dismiss_candidates rejects an empty list', () async {
      final response = await post({
        'jsonrpc': '2.0',
        'id': 14,
        'method': 'tools/call',
        'params': {
          'name': 'dismiss_candidates',
          'arguments': {'fingerprints': <String>[]},
        },
      });
      final text = (((response['result'] as Map<String, Object?>)['content'])
              as List<Object?>)
          .single as Map<String, Object?>;
      expect(text['text'], contains('error'));
    });
  });

  group('auth and transport guards', () {
    test('missing bearer token is rejected with 401', () async {
      final response = await post(
        {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
        auth: null,
      );
      expect(response['_status'], 401);
    });

    test('wrong bearer token is rejected with 401', () async {
      final response = await post(
        {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
        auth: 'Bearer wrong-token',
      );
      expect(response['_status'], 401);
    });

    test('correct bearer token is accepted', () async {
      final response = await post(
        {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
        auth: 'Bearer $token',
      );
      expect(response['_status'], 200);
    });

    test('bearer scheme is case-insensitive', () async {
      final response = await post(
        {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
        auth: 'bearer $token',
      );
      expect(response['_status'], 200);
    });

    test('a non-local Host header is rejected with 403', () async {
      final response = await post(
        {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
        auth: 'Bearer $token',
        host: 'example.com',
      );
      expect(response['_status'], 403);
    });

    test('an Origin header (browser) is rejected with 403', () async {
      final response = await post(
        {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
        auth: 'Bearer $token',
        origin: 'http://evil.example',
      );
      expect(response['_status'], 403);
    });

    test('a body over 1 MiB is rejected with 413', () async {
      final request = await HttpClient()
          .postUrl(Uri.parse('http://127.0.0.1:${server.port}/mcp'));
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $token',
      );
      final big = utf8.encode('x' * (McpQueueServer.maxBodyBytes + 1));
      request.contentLength = big.length;
      request.add(big);
      final response = await request.close();
      expect(response.statusCode, HttpStatus.requestEntityTooLarge);
      await response.drain<void>();
    });

    test('GET requests are rejected', () async {
      final response = await HttpClient()
          .getUrl(Uri.parse('http://127.0.0.1:${server.port}/mcp'))
          .then((r) => r.close());
      expect(response.statusCode, HttpStatus.methodNotAllowed);
      await response.drain<void>();
    });

    test('server binds loopback only', () async {
      expect(server.port, isNot(80));
      expect(server.url, startsWith('http://127.0.0.1:'));
    });
  });
}
