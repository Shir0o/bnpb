import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../db/db_helper.dart';
import '../../models/contact.dart';
import '../../models/contact_stage.dart';
import '../contact_service.dart';
import '../reminder_coordinator.dart';
import '../reminder_service.dart';

/// A connector problem worded for the user. Never carries contact data.
class AiConnectorException implements Exception {
  const AiConnectorException(this.message, {this.isGone = false});

  final String message;

  /// Nothing answers for a connector at that address any more.
  final bool isGone;

  @override
  String toString() => message;
}

/// Where the user's own connector runs and the token the app sends to it.
class AiConnectorSettings {
  const AiConnectorSettings._(this.baseUrl, this.token);

  /// Accepts the Worker's address with or without the `/mcp` that AI apps use.
  factory AiConnectorSettings.parse(String url, String token) {
    var text = url.trim().replaceFirst(RegExp(r'/+$'), '');
    if (text.endsWith('/mcp')) text = text.substring(0, text.length - 4);
    final uri = Uri.tryParse(text);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.path.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const AiConnectorException(
        'Enter the connector address, starting with https://',
      );
    }
    final trimmed = token.trim();
    if (trimmed.length < 32) {
      throw const AiConnectorException(
        'The sync token needs at least 32 characters.',
      );
    }
    return AiConnectorSettings._(uri, trimmed);
  }

  final Uri baseUrl;
  final String token;
}

/// The last snapshot this device published.
class AiConnectorPublication {
  const AiConnectorPublication({required this.contacts, required this.at});

  final int contacts;
  final DateTime at;
}

/// One change an AI app queued. [fields] holds the new values of `name`,
/// `nickname`, `location` and `stage` that it sets; empty clears a field.
class ConnectorChange {
  const ConnectorChange({
    required this.id,
    required this.op,
    this.contactId,
    this.fields = const {},
  });

  /// Reads only the fields the connector may change; anything else the server
  /// sends is dropped.
  factory ConnectorChange.fromJson(Map<String, dynamic> json) {
    final raw = json['op'] == 'add' ? json['contact'] : json['changes'];
    return ConnectorChange(
      id: json['id'] is String ? json['id'] as String : '',
      op: json['op'] is String ? json['op'] as String : '',
      contactId:
          json['contactId'] is String ? json['contactId'] as String : null,
      fields: {
        if (raw is Map)
          for (final field in const ['name', 'nickname', 'location', 'stage'])
            if (raw[field] is String) field: (raw[field] as String).trim(),
      },
    );
  }

  final String id;
  final String op;
  final String? contactId;
  final Map<String, String> fields;

  bool get isDelete => op == 'delete';
}

/// A queued change compared with the contacts on this device.
class ConnectorReview {
  const ConnectorReview({
    required this.change,
    required this.title,
    this.details = const [],
    this.warning,
    this.problem,
  });

  final ConnectorChange change;
  final String title;

  /// What would change, one line per field.
  final List<String> details;

  /// What else a deletion would take with it.
  final String? warning;

  /// Why the change can't be applied, or null when it can.
  final String? problem;

  bool get canApply => problem == null;
}

/// The optional AI connector: publishes contacts' names, places and stages to
/// the user's own Cloudflare Worker (`mcp/`), and applies the changes an AI app
/// queued there once the user has reviewed them.
///
/// Off until the user turns it on. Nothing else about a contact is read for
/// publishing, and the Worker can never change BNPB by itself.
class AiConnector {
  AiConnector({
    http.Client? client,
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  })  : _client = client,
        _storage = storage;

  static const _urlKey = 'connector_url';
  static const _tokenKey = 'connector_sync_token';
  static const _publishedAtKey = 'connector_published_at';
  static const _publishedCountKey = 'connector_published_count';
  static const _timeout = Duration(seconds: 20);

  final http.Client? _client;
  final FlutterSecureStorage _storage;

  DBHelper get _dbHelper => DBHelper();

  /// The saved settings, or null while the connector is off.
  Future<AiConnectorSettings?> settings() async {
    final url = await _storage.read(key: _urlKey);
    final token = await _storage.read(key: _tokenKey);
    if (url == null || token == null) return null;
    return AiConnectorSettings.parse(url, token);
  }

  Future<AiConnectorPublication?> lastPublication() async {
    final prefs = await SharedPreferences.getInstance();
    final at = DateTime.tryParse(prefs.getString(_publishedAtKey) ?? '');
    final contacts = prefs.getInt(_publishedCountKey);
    if (at == null || contacts == null) return null;
    return AiConnectorPublication(contacts: contacts, at: at);
  }

  /// Publishes with [settings] and, once that worked, keeps them.
  Future<AiConnectorPublication> turnOn(AiConnectorSettings settings) async {
    final publication = await _publish(settings);
    await _storage.write(key: _urlKey, value: settings.baseUrl.toString());
    await _storage.write(key: _tokenKey, value: settings.token);
    return publication;
  }

  /// Replaces the published snapshot with the contacts as they are now.
  Future<AiConnectorPublication> publish() async => _publish(await _required());

  Future<AiConnectorPublication> _publish(AiConnectorSettings settings) async {
    final contacts = await _publishedContacts();
    await _send(settings, 'PUT', '/sync', {'contacts': contacts});
    final publication = AiConnectorPublication(
      contacts: contacts.length,
      at: DateTime.now(),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _publishedAtKey,
      publication.at.toUtc().toIso8601String(),
    );
    await prefs.setInt(_publishedCountKey, publication.contacts);
    return publication;
  }

  /// The data boundary: these columns are all that is ever read to publish.
  Future<List<Map<String, String>>> _publishedContacts() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'contacts',
      columns: const [
        'id',
        'firstName',
        'middleName',
        'lastName',
        'nickname',
        'location',
        'stage',
      ],
      where: 'deletedAt IS NULL',
    );
    String text(Object? value) => (value as String? ?? '').trim();
    return [
      for (final row in rows)
        {
          'id': row['id'] as String,
          'name': [row['firstName'], row['middleName'], row['lastName']]
              .map(text)
              .where((part) => part.isNotEmpty)
              .join(' '),
          'nickname': text(row['nickname']),
          'location': text(row['location']),
          'stage': text(row['stage']),
        },
    ];
  }

  /// Erases the published copy and the queue, disconnects every AI app and
  /// forgets the settings. Throws, and stays on, when the connector can't be
  /// reached, unless [evenIfUnreachable].
  Future<void> turnOff({bool evenIfUnreachable = false}) async {
    try {
      final saved = await settings();
      if (saved != null) await _send(saved, 'DELETE', '/sync');
    } on AiConnectorException catch (error) {
      if (!error.isGone && !evenIfUnreachable) rethrow;
    }
    await _storage.delete(key: _urlKey);
    await _storage.delete(key: _tokenKey);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_publishedAtKey);
    await prefs.remove(_publishedCountKey);
  }

  /// The waiting changes, compared with the contacts on this device.
  Future<List<ConnectorReview>> pendingChanges() async {
    final body = await _send(await _required(), 'GET', '/changes');
    final raw = body['changes'];
    if (raw is! List) return const [];
    return [
      for (final item in raw.whereType<Map<String, dynamic>>())
        await _review(ConnectorChange.fromJson(item)),
    ];
  }

  Future<ConnectorReview> _review(ConnectorChange change) async {
    final id = change.contactId;
    final contact = id == null ? null : await _dbHelper.getContactById(id);
    final stage = change.fields['stage'] ?? '';
    final badStage = stage.isNotEmpty && ContactStage.tryParse(stage) == null;

    switch (change.op) {
      case 'add':
        final name = change.fields['name'] ?? '';
        return ConnectorReview(
          change: change,
          title: 'Add $name',
          details: [
            for (final field in change.fields.entries)
              if (field.key != 'name' && field.value.isNotEmpty)
                '${_label(field.key)}: ${field.value}',
          ],
          problem: name.isEmpty || badStage
              ? 'BNPB can\'t use this change.'
              : await _nameExists(name)
                  ? 'Already in BNPB.'
                  : null,
        );
      case 'update':
        final current = {
          'name': contact?.fullName ?? '',
          'nickname': contact?.nickname ?? '',
          'location': contact?.location ?? '',
          'stage': contact?.stage ?? '',
        };
        final changed = [
          for (final field in change.fields.entries)
            if (field.value != current[field.key]) field,
        ];
        return ConnectorReview(
          change: change,
          title: 'Change ${contact?.displayName ?? 'a contact'}',
          details: [
            for (final field in changed)
              '${_label(field.key)}: ${_shown(current[field.key]!)} → '
                  '${_shown(field.value)}',
          ],
          problem: contact == null
              ? 'No longer in BNPB.'
              : change.fields['name']?.isEmpty == true || badStage
                  ? 'BNPB can\'t use this change.'
                  : changed.isEmpty
                      ? 'BNPB already has this.'
                      : null,
        );
      case 'delete':
        return ConnectorReview(
          change: change,
          title: 'Delete ${contact?.displayName ?? 'a contact'}',
          warning: contact == null ? null : _alsoRecorded(contact),
          problem: contact == null ? 'No longer in BNPB.' : null,
        );
      default:
        return ConnectorReview(
          change: change,
          title: 'Unknown change',
          problem: 'Update BNPB to use this change.',
        );
    }
  }

  static String _label(String field) => switch (field) {
        'name' => 'Name',
        'nickname' => 'Nickname',
        'location' => 'Location',
        _ => 'Stage',
      };

  static String _shown(String value) => value.isEmpty ? 'none' : value;

  /// Checked only on this device; the connector never learns any of it.
  static String? _alsoRecorded(Contact contact) {
    String? counted(int count, String noun) =>
        count == 0 ? null : '$count $noun${count == 1 ? '' : 's'}';
    bool has(String? value) => value != null && value.trim().isNotEmpty;
    final recorded = [
      counted(contact.interactions.length, 'interaction'),
      counted(contact.prayerRequests.length, 'prayer request'),
      counted(contact.relationships.length, 'relationship'),
      if (has(contact.notes) || has(contact.firstMeetingNotes)) 'notes',
      if (has(contact.email) || has(contact.phone)) 'contact details',
    ].nonNulls;
    return recorded.isEmpty ? null : 'Also has ${recorded.join(', ')}.';
  }

  Future<bool> _nameExists(String name) async {
    final wanted = name.toLowerCase();
    return (await _publishedContacts()).any(
      (contact) =>
          (contact['name']!.isEmpty ? contact['nickname']! : contact['name']!)
              .toLowerCase() ==
          wanted,
    );
  }

  /// Applies [changes] in order, takes them off the queue and publishes the
  /// result. Each is checked again first, because a sync may have changed the
  /// contact since the review. Returns how many were applied.
  Future<int> apply(Iterable<ConnectorChange> changes) async {
    final done = <String>[];
    var deleted = false;
    for (final change in changes) {
      if (!(await _review(change)).canApply) continue;
      switch (change.op) {
        case 'add':
          await _add(change.fields);
        case 'update':
          await _update(change.contactId!, change.fields);
        case 'delete':
          await _delete(change.contactId!);
          deleted = true;
      }
      done.add(change.id);
    }
    if (done.isEmpty) return 0;

    if (deleted) {
      await _quietly(() => ReminderCoordinator().scheduleReviewPrompts());
    }
    ContactService().notifyContactsChanged();
    await _acknowledge(done);
    await publish();
    return done.length;
  }

  /// Takes [changes] off the queue without applying them.
  Future<void> discard(Iterable<ConnectorChange> changes) =>
      _acknowledge([for (final change in changes) change.id]);

  Future<void> _acknowledge(List<String> ids) async {
    await _send(await _required(), 'POST', '/changes/ack', {'ids': ids});
  }

  static String? _orNull(String? value) =>
      value == null || value.isEmpty ? null : value;

  /// First word is the first name and the rest the last name, like the local
  /// MCP server.
  static (String, String?) _splitName(String name) {
    final space = name.indexOf(' ');
    return space < 0
        ? (name, null)
        : (name.substring(0, space), name.substring(space + 1).trim());
  }

  Future<void> _add(Map<String, String> fields) {
    final (first, last) = _splitName(fields['name']!);
    return _dbHelper.contactDao.insertContact(
      Contact(
        id: const Uuid().v4(),
        firstName: first,
        lastName: last,
        nickname: _orNull(fields['nickname']),
        location: _orNull(fields['location']),
        stage: _orNull(fields['stage']),
      ),
    );
  }

  Future<void> _update(String id, Map<String, String> fields) async {
    final contact = await _dbHelper.getContactById(id);
    if (contact == null) return;
    final name = fields['name'];
    final stage = _orNull(fields['stage']);

    // Only these columns are written, so nothing else about the contact moves.
    final values = <String, Object?>{
      if (name != null && name != contact.fullName) ...{
        'firstName': _splitName(name).$1,
        'middleName': '',
        'lastName': _splitName(name).$2,
      },
      if (fields.containsKey('nickname'))
        'nickname': _orNull(fields['nickname']),
      if (fields.containsKey('location'))
        'location': _orNull(fields['location']),
      if (fields.containsKey('stage')) 'stage': stage,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    final db = await _dbHelper.database;
    await db.update('contacts', values, where: 'id = ?', whereArgs: [id]);

    // Recorded as a stage move, as when the stage is changed by hand.
    if (stage != null && stage != contact.resolvedStageLabel) {
      await _dbHelper.setContactStage(
        contactId: id,
        toStage: stage,
        fromStage: contact.resolvedStageLabel,
      );
    }
  }

  Future<void> _delete(String id) async {
    await _dbHelper.deleteContact(id);
    await _quietly(() => ReminderService().cancelAllForContact(id));
  }

  /// The contacts are already changed; a reminder problem must not stop the
  /// queue from being cleared.
  static Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      debugPrint('AI connector: reminders not updated (${error.runtimeType})');
    }
  }

  Future<AiConnectorSettings> _required() async =>
      await settings() ??
      (throw const AiConnectorException('The AI connector is off.'));

  Future<Map<String, dynamic>> _send(
    AiConnectorSettings settings,
    String method,
    String path, [
    Object? body,
  ]) async {
    final request = http.Request(method, settings.baseUrl.replace(path: path))
      ..followRedirects = false // The token goes to this address only.
      ..headers['authorization'] = 'Bearer ${settings.token}';
    if (body != null) {
      request
        ..headers['content-type'] = 'application/json'
        ..body = jsonEncode(body);
    }

    final client = _client ?? http.Client();
    final http.Response response;
    try {
      response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_timeout);
    } on Exception {
      throw const AiConnectorException(
        'Could not reach the connector. Check the address and your connection.',
      );
    } finally {
      if (_client == null) client.close();
    }

    Object? decoded;
    try {
      decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
    } on FormatException {
      decoded = null;
    }
    if (response.statusCode == 200 && decoded is Map<String, dynamic>) {
      return decoded;
    }
    final error = decoded is Map ? decoded['error'] : null;
    throw AiConnectorException(
      error is String
          ? error
          : 'The connector answered ${response.statusCode}.',
      isGone: response.statusCode == 404 && error is! String,
    );
  }
}
