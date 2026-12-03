import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'mcp_queue_tools.dart';

/// App-hosted, loopback-only MCP HTTP server exposing the Tempo review queue.
///
/// Protocol: minimal MCP `2025-03-26` over a plain HTTP JSON-RPC 2.0 endpoint.
/// Clients POST one JSON-RPC message to `/mcp`; requests (with an id) get one
/// JSON-RPC response; notifications (no id) get `202 Accepted` with no body.
///
/// Security posture:
/// - binds only to 127.0.0.1 (preferred port 27891, ephemeral fallback)
/// - requires a per-install bearer token (`Authorization: Bearer ...`)
/// - rejects requests whose `Host` is not `127.0.0.1`/`localhost`/`[::1]` on
///   the server's own port, and rejects any request carrying an `Origin`
///   header (browsers)
/// - caps request bodies at 1 MiB
/// - sets `application/json`, sends no CORS headers, and never logs request
///   bodies, tokens, or user data
class McpQueueServer {
  McpQueueServer({required McpQueueTools tools, required this.bearerToken})
      : _tools = tools;

  static const protocolVersion = '2025-03-26';
  static const serverName = 'bnpb-local-mcp';
  static const serverVersion = '1.15.0';
  static const maxBodyBytes = 1024 * 1024;

  /// The per-install bearer token this server requires.
  final String bearerToken;

  final McpQueueTools _tools;
  HttpServer? _server;
  bool _stopping = false;

  bool get isRunning => _server != null;

  /// The loopback URL of the `/mcp` endpoint, or null while not running.
  String? get url {
    final server = _server;
    if (server == null) return null;
    return 'http://127.0.0.1:${server.port}/mcp';
  }

  int? get port => _server?.port;

  /// Binds to 127.0.0.1. Prefer [port] when given; otherwise an ephemeral port.
  Future<void> start({int port = 0}) async {
    if (_server != null) return;
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
      v6Only: false,
    );
    _stopping = false;
    _server = server;
    unawaited(_serve(server));
  }

  /// Stops serving and closes the socket. Pending requests are drained.
  Future<void> stop() async {
    final server = _server;
    _server = null;
    if (server == null) return;
    _stopping = true;
    await server.close(force: false);
  }

  Future<void> _serve(HttpServer server) async {
    await for (final request in server) {
      if (_stopping) {
        unawaited(
            _reject(request, HttpStatus.serviceUnavailable, 'unavailable'));
        continue;
      }
      unawaited(_handleSafe(request));
    }
  }

  Future<void> _handleSafe(HttpRequest request) async {
    try {
      await _handle(request);
    } catch (_) {
      // Never leak internals; a generic JSON-RPC server error instead.
      try {
        await _jsonRpcError(request, null, -32603, 'Internal error.');
      } catch (_) {}
    }
  }

  Future<void> _handle(HttpRequest request) async {
    // Local transport only: refuse browsers and anything off-loopback.
    if (request.headers.value('origin') != null) {
      await _reject(request, HttpStatus.forbidden, 'Origin not allowed.');
      return;
    }
    final host = request.headers.value('host') ?? '';
    if (!_isAllowedHost(host)) {
      await _reject(request, HttpStatus.forbidden, 'Non-local host.');
      return;
    }
    if (request.uri.path != '/mcp') {
      await _reject(request, HttpStatus.notFound, 'Not found.');
      return;
    }
    if (request.method != 'POST') {
      await _reject(request, HttpStatus.methodNotAllowed, 'POST only.');
      return;
    }

    final authorization =
        request.headers.value(HttpHeaders.authorizationHeader);
    if (!_isAuthorized(authorization)) {
      await _reject(request, HttpStatus.unauthorized, 'Unauthorized.');
      return;
    }

    if (request.contentLength > maxBodyBytes) {
      await _reject(
          request, HttpStatus.requestEntityTooLarge, 'Body too large.');
      return;
    }

    final bytes = BytesBuilder(copy: false);
    var received = 0;
    await for (final chunk in request) {
      received += chunk.length;
      if (received > maxBodyBytes) {
        await _reject(
            request, HttpStatus.requestEntityTooLarge, 'Body too large.');
        return;
      }
      bytes.add(chunk);
    }

    String body;
    try {
      body = utf8.decode(bytes.takeBytes(), allowMalformed: false);
    } on FormatException {
      await _jsonRpcError(request, null, -32700, 'Parse error.');
      return;
    }
    Object? message;
    try {
      message = jsonDecode(body);
    } on FormatException {
      await _jsonRpcError(request, null, -32700, 'Parse error.');
      return;
    }
    if (message is! Map<String, Object?>) {
      await _jsonRpcError(request, null, -32600, 'Invalid request.');
      return;
    }

    await _dispatch(request, message);
  }

  Future<void> _dispatch(
    HttpRequest request,
    Map<String, Object?> message,
  ) async {
    final id = message['id'];
    final method = message['method'];
    if (method is! String) {
      await _jsonRpcError(request, id, -32600, 'Invalid request.');
      return;
    }

    if (id == null) {
      // Notification: no response body per the MCP HTTP mapping.
      if (method == 'notifications/initialized') {
        await _accept(request);
      } else {
        await _reject(request, HttpStatus.accepted, '');
      }
      return;
    }

    final params = message['params'] is Map<String, Object?>
        ? message['params'] as Map<String, Object?>
        : const <String, Object?>{};

    switch (method) {
      case 'initialize':
        await _jsonRpcResponse(request, id, {
          'protocolVersion': protocolVersion,
          'capabilities': {
            'tools': {'listChanged': false}
          },
          'serverInfo': {'name': serverName, 'version': serverVersion},
        });
      case 'ping':
        await _jsonRpcResponse(request, id, {});
      case 'tools/list':
        await _jsonRpcResponse(
            request, id, {'tools': _tools.toolDefinitions()});
      case 'tools/call':
        final name = params['name'];
        if (name is! String) {
          await _jsonRpcError(request, id, -32602, 'Invalid params.');
          return;
        }
        final arguments = params['arguments'] is Map<String, Object?>
            ? params['arguments'] as Map<String, Object?>
            : const <String, Object?>{};
        final knownTools =
            _tools.toolDefinitions().map((t) => t['name']).toSet();
        if (!knownTools.contains(name)) {
          await _jsonRpcError(request, id, -32602, 'Unknown tool.');
          return;
        }
        // Tool failures are data, not exceptions: they carry no stack traces.
        final result = await _tools.call(name, arguments);
        final isError = result.containsKey('error');
        await _jsonRpcResponse(request, id, {
          'content': [
            {'type': 'text', 'text': jsonEncode(result)},
          ],
          'isError': isError,
        });
      default:
        await _jsonRpcError(request, id, -32601, 'Method not found.');
    }
  }

  bool _isAuthorized(String? header) {
    if (header == null) return false;
    final match = RegExp(r'^Bearer[ \t]+(.+)$', caseSensitive: false)
        .firstMatch(header.trim());
    if (match == null) return false;
    return _constantTimeEquals(match.group(1)!, bearerToken);
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  bool _isAllowedHost(String host) {
    final normalized = host.trim().toLowerCase();
    String hostname;
    var portPart = '';
    if (normalized.startsWith('[')) {
      final close = normalized.indexOf(']');
      if (close < 0) return false;
      hostname = normalized.substring(0, close + 1);
      if (close + 1 < normalized.length) {
        if (normalized[close + 1] != ':') return false;
        portPart = normalized.substring(close + 2);
      }
    } else {
      final separator = normalized.lastIndexOf(':');
      hostname =
          separator > 0 ? normalized.substring(0, separator) : normalized;
      portPart = separator > 0 ? normalized.substring(separator + 1) : '';
    }
    const allowedHostnames = {'127.0.0.1', 'localhost', '[::1]'};
    if (!allowedHostnames.contains(hostname)) return false;
    final serverPort = _server?.port;
    if (serverPort == null) return false;
    // Browsers and MCP clients always send the port for a non-default port.
    if (portPart.isNotEmpty && int.tryParse(portPart) != serverPort) {
      return false;
    }
    return true;
  }

  Future<void> _jsonRpcResponse(
    HttpRequest request,
    Object? id,
    Map<String, Object?> result,
  ) async {
    await _writeJson(request, HttpStatus.ok, {
      'jsonrpc': '2.0',
      'id': id,
      'result': result,
    });
  }

  Future<void> _jsonRpcError(
    HttpRequest request,
    Object? id,
    int code,
    String message,
  ) async {
    await _writeJson(request, HttpStatus.ok, {
      'jsonrpc': '2.0',
      'id': id,
      'error': {'code': code, 'message': message},
    });
  }

  Future<void> _accept(HttpRequest request) async {
    request.response.statusCode = HttpStatus.accepted;
    await request.response.close();
  }

  Future<void> _reject(HttpRequest request, int status, String message) async {
    if (status == HttpStatus.accepted) {
      request.response.statusCode = status;
      await request.response.close();
      return;
    }
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({'error': message}));
    await request.response.close();
  }

  Future<void> _writeJson(
    HttpRequest request,
    int status,
    Map<String, Object?> payload,
  ) async {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(payload));
    await request.response.close();
  }
}
