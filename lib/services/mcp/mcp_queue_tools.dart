import 'dart:convert';

import '../../models/candidate_interaction.dart';
import '../../models/contact_stage.dart';

/// What the MCP queue tools may read or stage. The app's DAOs are the only
/// implementation; tests inject a fake. Keeps tool code free of SQL.
abstract class McpQueueStore {
  /// Counts for `pending` and `drafted` (other statuses are not the queue).
  Future<Map<String, int>> queueCounts();

  /// A page of queue rows (or dismissed rows when [dismissed]), newest
  /// first, already in compact MCP shape.
  Future<List<Map<String, Object?>>> queuePage({
    required int offset,
    required int limit,
    bool dismissed = false,
  });

  /// One compact queue row, or null when the fingerprint is unknown or has no
  /// content (decided tombstones are not surfaced).
  Future<Map<String, Object?>?> candidate(String fingerprint);

  /// Minimal contact matches: id, display name, stage, location. No notes,
  /// email, phone.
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

  /// Returns dismissed rows among [fingerprints] to pending; returns those
  /// restored. Unknown or not-dismissed fingerprints are skipped.
  Future<Set<String>> restoreCandidates(List<String> fingerprints);

  /// Updates only the given fields of a live contact. A null argument leaves
  /// the field unchanged; an empty string clears it (except [name]). Returns
  /// `{"ok": true, "contact": {...}}` or `{"ok": false, "error": ...}`.
  Future<Map<String, Object?>> updateContact({
    required String id,
    String? name,
    String? nickname,
    String? location,
    String? stage,
  });

  /// Soft-deletes a live contact (synced as a tombstone). Returns
  /// `{"ok": true, "id": ...}` or `{"ok": false, "error": ...}`.
  Future<Map<String, Object?>> deleteContact(String id);

  /// Distinct non-empty locations across live contacts, for consistent
  /// spelling when setting a location.
  Future<List<String>> listLocations();
}

/// Read/stage MCP tool surface for the synced Tempo review queue.
///
/// Queue writes change only queue status (drafted/dismissed/pending).
/// Contact writes cover name, nickname, location and stage, plus soft
/// delete; email, phone and notes are never read or written. It never
/// creates interactions, runs raw SQL, or exports data. Applying drafts
/// stays the in-app staging sheet.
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
              'Lists review-queue candidates (pending and drafted), newest first. '
                  'Pass dismissed=true to list dismissed rows instead. '
                  'Compact rows; paginate with offset/limit.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'dismissed': {'type': 'boolean', 'default': false},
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
          'inputSchema': _resolutionSchema,
        },
        {
          'name': 'stage_candidate_resolutions',
          'description':
              'Batch-stages draft resolutions on up to $maxPageLimit review-queue candidates. '
                  'Applies nothing: the BNPB app imports the batch later via its staging sheet. '
                  'Returns {"staged": <count>, "errors": [{"fingerprint": ..., "error": ...}]}.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'resolutions': {
                'type': 'array',
                'items': _resolutionSchema,
                'minItems': 1,
                'maxItems': maxPageLimit,
              },
            },
            'required': ['resolutions'],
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
        {
          'name': 'restore_candidates',
          'description':
              'Undoes dismiss_candidates: returns dismissed candidates to pending. '
                  'Fingerprints that are unknown or not dismissed are returned as skipped.',
          'inputSchema': _fingerprintsSchema,
        },
        {
          'name': 'update_contact',
          'description': 'Updates a contact\'s name (first word = first name, rest = last name), '
              'nickname, location or stage. Omitted fields are unchanged; an empty '
              'string clears nickname, location or stage. Stage must be one of: '
              '${_stageLabels.join(', ')}. Use list_locations for existing spellings.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'id': {'type': 'string'},
              'name': {
                'type': 'string',
                'minLength': 1,
                'maxLength': maxContactNameLength,
              },
              'nickname': {'type': 'string'},
              'location': {'type': 'string'},
              'stage': {'type': 'string'},
            },
            'required': ['id'],
          },
        },
        {
          'name': 'delete_contact',
          'description':
              'Soft-deletes a contact by id (synced to other devices as a deletion). '
                  'Remove it from staged candidates first, or their import will fail.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'id': {'type': 'string'},
            },
            'required': ['id'],
          },
        },
        {
          'name': 'list_locations',
          'description':
              'Distinct locations already used on contacts, for consistent spelling.',
          'inputSchema': {'type': 'object', 'properties': {}},
        },
      ];

  static const _fingerprintsSchema = {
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
  };

  static final _stageLabels = ContactStage.values.map((s) => s.label).toList();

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
        final dismissedArg = args['dismissed'];
        if (dismissedArg != null && dismissedArg is! bool) {
          return {'error': 'dismissed must be a boolean.'};
        }
        final rows = await _store.queuePage(
          offset: (args['offset'] as int?) ?? 0,
          limit: limit,
          dismissed: dismissedArg == true,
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
      case 'stage_candidate_resolutions':
        return _stageBatch(args);
      case 'dismiss_candidates':
        return _byFingerprints(args, 'dismissed', _store.dismissCandidates);
      case 'restore_candidates':
        return _byFingerprints(args, 'restored', _store.restoreCandidates);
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
      case 'update_contact':
        return _updateContact(args);
      case 'delete_contact':
        final id = args['id'];
        if (id is! String || id.isEmpty) {
          return {'error': 'An id string is required.'};
        }
        return _store.deleteContact(id);
      case 'list_locations':
        return {'locations': await _store.listLocations()};
      default:
        return {'error': 'Unknown tool: $name'};
    }
  }

  Future<Map<String, Object?>> _byFingerprints(
    Map<String, Object?> args,
    String resultKey,
    Future<Set<String>> Function(List<String>) apply,
  ) async {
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
    final done = await apply(requested);
    return {
      resultKey: done.length,
      'skipped': requested.where((fp) => !done.contains(fp)).toSet().toList(),
    };
  }

  Future<Map<String, Object?>> _updateContact(Map<String, Object?> args) async {
    final id = args['id'];
    if (id is! String || id.isEmpty) {
      return {'error': 'An id string is required.'};
    }
    for (final field in const ['name', 'nickname', 'location', 'stage']) {
      final value = args[field];
      if (value != null && value is! String) {
        return {'error': '$field must be a string.'};
      }
    }
    final rawName = args['name'] as String?;
    final name = rawName?.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name != null && (name.isEmpty || name.length > maxContactNameLength)) {
      return {
        'error':
            'name must be a non-empty string of at most $maxContactNameLength characters.',
      };
    }
    final stage = (args['stage'] as String?)?.trim();
    if (stage != null &&
        stage.isNotEmpty &&
        ContactStage.tryParse(stage) == null) {
      return {'error': 'stage must be one of: ${_stageLabels.join(', ')}.'};
    }
    final nickname = (args['nickname'] as String?)?.trim();
    final location = (args['location'] as String?)?.trim();
    if (name == null && nickname == null && location == null && stage == null) {
      return {
        'error': 'Give at least one of name, nickname, location or stage.',
      };
    }
    return _store.updateContact(
      id: id,
      name: name,
      nickname: nickname,
      location: location,
      stage: stage,
    );
  }

  static const Map<String, Object?> _resolutionSchema = {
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
  };

  Future<Map<String, Object?>> _stageBatch(Map<String, Object?> args) async {
    final raw = args['resolutions'];
    if (raw is! List ||
        raw.isEmpty ||
        raw.length > maxPageLimit ||
        raw.any((item) => item is! Map)) {
      return {
        'error':
            'resolutions must be 1-$maxPageLimit resolution objects.',
      };
    }
    var staged = 0;
    final errors = <Map<String, Object?>>[];
    for (final item in raw) {
      final map = Map<String, Object?>.from(item as Map);
      final result = await _stage(map);
      if (result['ok'] == true) {
        staged++;
      } else {
        errors.add({
          'fingerprint': map['fingerprint'],
          'error': result['error'] ?? 'Failed to stage resolution.',
        });
      }
    }
    return {
      'staged': staged,
      'errors': errors,
    };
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
