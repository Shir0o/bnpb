import 'package:uuid/uuid.dart';

import '../../db/daos/candidate_interaction_dao.dart';
import '../../db/db_helper.dart';
import '../../models/candidate_interaction.dart';
import '../../models/contact.dart';
import '../contact_service.dart';
import '../reminder_coordinator.dart';
import 'mcp_queue_tools.dart';

/// DB-backed [McpQueueStore]. The app owns the SQLCipher database; this store
/// only calls DAO methods and maps rows to compact MCP JSON. It opens no raw
/// SQL beyond the DAOs, never touches interactions or prayers, and edits only
/// a contact's name, nickname, location and stage (plus soft delete).
class DbMcpQueueStore implements McpQueueStore {
  DbMcpQueueStore(this._dbHelper);

  final DBHelper _dbHelper;

  CandidateInteractionDao get _dao => _dbHelper.candidateInteractionDao;

  @override
  Future<Map<String, int>> queueCounts() async {
    final counts = await _dao.getQueueCounts();
    return {
      'pending': counts[CandidateStatus.pending] ?? 0,
      'drafted': counts[CandidateStatus.drafted] ?? 0,
    };
  }

  @override
  Future<List<Map<String, Object?>>> queuePage({
    required int offset,
    required int limit,
    bool dismissed = false,
  }) async {
    final rows = await _dao.getQueuePage(
      offset: offset,
      limit: limit,
      dismissed: dismissed,
    );
    return rows.map(mcpCandidateRow).toList();
  }

  @override
  Future<Map<String, Object?>?> candidate(String fingerprint) async {
    final row = await _dao.getCandidateByFingerprint(fingerprint);
    if (row == null || row.occurredAt == null) return null;
    return mcpCandidateRow(row);
  }

  @override
  Future<List<Map<String, Object?>>> searchContacts({
    required String query,
    required int limit,
  }) async {
    final db = await _dbHelper.database;
    final pattern = '%$query%';
    final rows = await db.query(
      'contacts',
      columns: _contactColumns,
      where:
          'deletedAt IS NULL AND (firstName LIKE ? OR lastName LIKE ? OR nickname LIKE ?)',
      whereArgs: [pattern, pattern, pattern],
      orderBy: 'firstName ASC',
      limit: limit,
    );
    return rows.map(_contactRow).toList();
  }

  @override
  Future<Map<String, Object?>> createContact(String name) async {
    final db = await _dbHelper.database;
    final parts = name.split(' ');
    final firstName = parts.first;
    final lastName = parts.length > 1 ? parts.sublist(1).join(' ') : null;

    // Compared in Dart: SQLite's LOWER/LIKE fold ASCII only.
    final live = await db.query(
      'contacts',
      columns: _contactColumns,
      where: 'deletedAt IS NULL',
    );
    for (final row in live) {
      final existing = _contactRow(row);
      if ((existing['name'] as String).toLowerCase() == name.toLowerCase()) {
        return {...existing, 'created': false};
      }
    }

    final contact = Contact(
      id: const Uuid().v4(),
      firstName: firstName,
      lastName: lastName,
    );
    await _dbHelper.contactDao.insertContact(contact);
    return {
      'id': contact.id,
      'name': name,
      'stage': contact.stage,
      'created': true,
    };
  }

  static const _contactColumns = [
    'id',
    'firstName',
    'lastName',
    'nickname',
    'stage',
    'location',
  ];

  Future<Map<String, Object?>?> _liveContact(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'contacts',
      columns: _contactColumns,
      where: 'id = ? AND deletedAt IS NULL',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : _contactRow(rows.single);
  }

  @override
  Future<Map<String, Object?>> updateContact({
    required String id,
    String? name,
    String? nickname,
    String? location,
    String? stage,
  }) async {
    if (await _liveContact(id) == null) {
      return {'ok': false, 'error': 'Unknown contact id: $id'};
    }
    String? orNull(String value) => value.isEmpty ? null : value;
    final values = <String, Object?>{
      if (name != null) ...{
        'firstName': name.split(' ').first,
        'lastName':
            name.contains(' ') ? name.substring(name.indexOf(' ') + 1) : null,
      },
      if (nickname != null) 'nickname': orNull(nickname),
      if (location != null) 'location': orNull(location),
      if (stage != null) 'stage': orNull(stage),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    final db = await _dbHelper.database;
    await db.update(
      'contacts',
      values,
      where: 'id = ? AND deletedAt IS NULL',
      whereArgs: [id],
    );
    return {'ok': true, 'contact': await _liveContact(id)};
  }

  @override
  Future<Map<String, Object?>> deleteContact(String id) async {
    if (await _liveContact(id) == null) {
      return {'ok': false, 'error': 'Unknown contact id: $id'};
    }
    await _dbHelper.contactDao.deleteContact(id);
    try {
      await ReminderCoordinator().cancelAllForContact(id);
    } catch (_) {
      // Code in this folder never logs; see mcp_no_leak_test.dart.
    }
    ContactService().notifyContactsChanged();
    return {'ok': true, 'id': id};
  }

  @override
  Future<List<String>> listLocations() =>
      _dbHelper.contactDao.getDistinctLocations();

  @override
  Future<Set<String>> restoreCandidates(List<String> fingerprints) =>
      _dao.restoreDismissedCandidates(fingerprints);

  Map<String, Object?> _contactRow(Map<String, Object?> row) {
    final displayName = [
      row['firstName'] ?? '',
      row['lastName'] ?? '',
    ]
        .map((part) => (part as String).trim())
        .where((p) => p.isNotEmpty)
        .join(' ');
    return {
      'id': row['id'],
      'name': displayName.isNotEmpty
          ? displayName
          : (row['nickname'] as String? ?? ''),
      'stage': row['stage'],
      'location': row['location'],
    };
  }

  @override
  Future<Map<String, Object?>> stageResolution({
    required String fingerprint,
    required List<String> contactIds,
    String? summary,
    String? medium,
  }) async {
    try {
      final candidate = await _dao.stageResolution(
        fingerprint: fingerprint,
        contactIds: contactIds,
        summary: summary,
        medium: medium,
      );
      return {
        'ok': true,
        'candidate': mcpCandidateRow(candidate),
      };
    } on StageResolutionException catch (e) {
      return {'ok': false, 'error': e.message};
    }
  }

  @override
  Future<Set<String>> dismissCandidates(List<String> fingerprints) =>
      _dao.dismissQueueCandidates(fingerprints);
}
