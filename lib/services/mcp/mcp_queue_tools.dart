import 'dart:convert';

import '../../models/candidate_interaction.dart';

/// What the MCP queue tools may read or stage. The app's DAOs are the only
/// implementation; tests inject a fake. Keeps tool code free of SQL.
abstract class McpQueueStore {
  /// Counts for `pending` and `drafted` (other statuses are not the queue).
  Future<Map<String, int>> queueCounts();

  /// A page of queue rows, newest first, already in compact MCP shape.
  Future<List<Map<String, Object?>>> queuePage({
    required int offset,
    required int limit,
  });

  /// One compact queue row, or null when the fingerprint is unknown or has no
  /// content (decided tombstones are not surfaced).
  Future<Map<String, Object?>?> candidate(String fingerprint);

  /// Minimal contact matches: id, display name, stage. No notes, email, phone.
  Future<List<Map<String, Object?>>> searchContacts({
    required String query,
    required int limit,
  });

  /// Stages a draft resolution. Returns `{"ok": true, "candidate": {...}}` or
  /// `{"ok": false, "error": "<validation message>"}`.
  Future<Map<String, Object?>> stageResolution({
    required String fingerprint,
    required List<String> contactIds,
    String? summary,
    String? medium,
  });

  /// Dismisses queue rows among [fingerprints]; returns those dismissed.
  /// Unknown or already decided fingerprints are skipped.
  Future<Set<String>> dismissCandidates(List<String> fingerprints);

  /// Creates a name-only contact, or returns the existing non-deleted
  /// contact whose display name matches [name] (case-insensitive). Returns
  /// `{"id", "name", "stage", "created"}`.
  Future<Map<String, Object?>> createContact(String name);
}

/// Read/stage MCP tool surface for the synced Tempo review queue.
///
/// Read-only except [stageResolution] and [dismissCandidates], which write
/// only to queue rows (drafted/dismissed status), and `create_contact`,
/// which adds a name-only contact so a staged row can reference it. It never
/// creates interactions, edits or deletes contacts, runs raw SQL, or exports
/// data. Applying drafts stays the in-app staging sheet.
class McpQueueTools {
  McpQueueTools(this._store);

  static const maxPageLimit = 100;
  static const maxContactSearchLimit = 20;
  static const defaultPageLimit = 50;
  static const defaultSearchLimit = 10;
  static const maxContactNameLength = 200;

  final McpQueueStore _store;

  /// Tool catalog for `tools/list`. Input schemas follow JSON Schema.
  List<Map<String, Object?>> toolDefinitions() => [
        {
          'name': 'queue_counts',
          'description':
              'Counts of Tempo review-queue candidates by status (pending, drafted).',
          'inputSchema': {'type': 'object', 'properties': {}},
        },
        {
          'name': 'list_candidates',
          'description':
              'Lists review-queue candidates, newest first. Compact rows; paginate with offset/limit.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'offset': {'type': 'integer', 'minimum': 0, 'default': 0},
              'limit': {
                'type': 'integer',
                'minimum': 1,
                'maximum': maxPageLimit,
                'default': defaultPageLimit,
              },
            },
          },
        },
        {
          'name': 'get_candidate',
          'description':
              'Returns one review-queue candidate by fingerprint, or null when unknown.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'fingerprint': {'type': 'string'},
            },
            'required': ['fingerprint'],
          },
        },
        {
          'name': 'search_contacts',
          'description':
              'Searches contacts by name for staging resolutions. Returns id, display name and stage only.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'query': {'type': 'string'},
              'limit': {
                'type': 'integer',
                'minimum': 1,
                'maximum': maxContactSearchLimit,
                'default': defaultSearchLimit,
              },
            },
            'required': ['query'],
          },
        },
        {
          'name': 'stage_candidate_resolution',
          'description':
              'Stages a draft resolution on a review-queue candidate (status drafted, selected). '
                  'Applies nothing: the BNPB app imports the batch later via its staging sheet. '
                  'Validation errors (unknown fingerprint, unknown contact ids) are returned in the result.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'fingerprint': {'type': 'string'},
              'contactIds': {
                'type': 'array',
                'items': {'type': 'string'},
                'minItems': 1,
              },
              'summary': {'type': 'string'},
              'medium': {'type': 'string'},
            },
            'required': ['fingerprint', 'contactIds'],
          },
        },
        {
          'name': 'dismiss_candidates',
          'description':
              'Dismisses review-queue candidates (pending or drafted) by fingerprint, '
                  'e.g. records with no person involved. Changes only queue status; '
                  'unknown or already decided fingerprints are returned as skipped. '
                  'Re-suggest dismissed rows from the app if needed.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'fingerprints': {
                'type': 'array',
                'items': {'type': 'string'},
                'minItems': 1,
                'maxItems': maxPageLimit,
              },
            },
            'required': ['fingerprints'],
          },
        },
        {
          'name': 'create_contact',
          'description':
              'Creates a BNPB contact from a name only (first word = first name, '
                  'rest = last name) for people with no existing contact. If a '
                  'contact with the same name already exists (case-insensitive), '
                  'returns it with created=false instead of adding a duplicate. '
                  'The returned id works in stage_candidate_resolution.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'name': {
                'type': 'string',
                'minLength': 1,
                'maxLength': maxContactNameLength,
              },
            },
            'required': ['name'],
          },
        },
      ];

  /// Runs one tool call. Returns the JSON-encodable result object; a
  /// validation problem is reported as `{"error": ...}` inside the result
  /// (never a stack trace or internal detail).
  Future<Map<String, Object?>> call(
    String name,
    Map<String, Object?> args,
  ) async {
    switch (name) {
      case 'queue_counts':
        final counts = await _store.queueCounts();
        return {
          'pending': counts['pending'] ?? 0,
          'drafted': counts['drafted'] ?? 0,
        };
      case 'list_candidates':
        final offsetError = _nonNegativeInt(args['offset'], 'offset');
        if (offsetError != null) return {'error': offsetError};
        final limit = _clampedLimit(
          args['limit'],
          maxPageLimit,
          defaultPageLimit,
        );
        final rows = await _store.queuePage(
          offset: (args['offset'] as int?) ?? 0,
          limit: limit,
        );
        return {'candidates': rows, 'count': rows.length};
      case 'get_candidate':
        final fingerprint = args['fingerprint'];
        if (fingerprint is! String || fingerprint.isEmpty) {
          return {'error': 'A fingerprint string is required.'};
        }
        return {'candidate': await _store.candidate(fingerprint)};
      case 'search_contacts':
        final query = args['query'];
        if (query is! String || query.trim().isEmpty) {
          return {'error': 'A query string is required.'};
        }
        final limit = _clampedLimit(
          args['limit'],
          maxContactSearchLimit,
          defaultSearchLimit,
        );
        return {
          'contacts': await _store.searchContacts(
            query: query.trim(),
            limit: limit,
          ),
        };
      case 'stage_candidate_resolution':
        return _stage(args);
      case 'dismiss_candidates':
        final raw = args['fingerprints'];
        if (raw is! List ||
            raw.isEmpty ||
            raw.length > maxPageLimit ||
            raw.any((fp) => fp is! String || fp.isEmpty)) {
          return {
            'error': 'fingerprints must be 1-$maxPageLimit non-empty strings.',
          };
        }
        final requested = List<String>.from(raw);
        final dismissed = await _store.dismissCandidates(requested);
        return {
          'dismissed': dismissed.length,
          'skipped':
              requested.where((fp) => !dismissed.contains(fp)).toSet().toList(),
        };
      case 'create_contact':
        final raw = args['name'];
        final contactName =
            raw is String ? raw.trim().replaceAll(RegExp(r'\s+'), ' ') : '';
        if (contactName.isEmpty || contactName.length > maxContactNameLength) {
          return {
            'error':
                'name must be a non-empty string of at most $maxContactNameLength characters.',
          };
        }
        return _store.createContact(contactName);
      default:
        return {'error': 'Unknown tool: $name'};
    }
  }

  Future<Map<String, Object?>> _stage(Map<String, Object?> args) async {
    final fingerprint = args['fingerprint'];
    if (fingerprint is! String || fingerprint.isEmpty) {
      return {'error': 'A fingerprint string is required.'};
    }
    final rawContactIds = args['contactIds'];
    if (rawContactIds is! List ||
        rawContactIds.isEmpty ||
        rawContactIds.any((id) => id is! String)) {
      return {'error': 'contactIds must be a non-empty array of strings.'};
    }
    final summary = args['summary'];
    if (summary != null && summary is! String) {
      return {'error': 'summary must be a string.'};
    }
    final medium = args['medium'];
    if (medium != null && medium is! String) {
      return {'error': 'medium must be a string.'};
    }
    return _store.stageResolution(
      fingerprint: fingerprint,
      contactIds: List<String>.from(rawContactIds),
      summary: summary as String?,
      medium: medium as String?,
    );
  }

  String? _nonNegativeInt(Object? value, String field) {
    if (value == null) return null;
    if (value is! int || value < 0) {
      return '$field must be a non-negative integer.';
    }
    return null;
  }

  int _clampedLimit(Object? value, int max, int fallback) {
    if (value is! int || value < 1) return fallback;
    return value > max ? max : value;
  }
}

/// Compact JSON for one candidate as exposed over MCP. Raw comments are part
/// of the review payload the user asked for; logs must not include them.
Map<String, Object?> mcpCandidateRow(CandidateInteraction candidate) => {
      'fingerprint': candidate.fingerprint,
      'occurredAt': candidate.occurredAt?.toIso8601String(),
      'durationMinutes': candidate.durationMinutes,
      'activityName': candidate.activityName,
      'summary': candidate.summary,
      'medium': candidate.medium,
      'rawComment': candidate.rawComment,
      'matchedContactIds': candidate.matchedContactIds,
      'status': candidate.status.name,
      'selected': candidate.selected,
    };

/// Encodes a tool result as compact JSON text content.
String mcpTextContent(Map<String, Object?> result) => jsonEncode({
      'content': [
        {'type': 'text', 'text': jsonEncode(result)},
      ]
    });
