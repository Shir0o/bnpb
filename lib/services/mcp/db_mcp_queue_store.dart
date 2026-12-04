import '../../db/daos/candidate_interaction_dao.dart';
import '../../db/db_helper.dart';
import '../../models/candidate_interaction.dart';
import 'mcp_queue_tools.dart';

/// DB-backed [McpQueueStore]. The app owns the SQLCipher database; this store
/// only calls DAO methods and maps rows to compact MCP JSON. It opens no raw
/// SQL beyond the DAOs and never touches contacts, interactions, or prayers.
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
  }) async {
    final rows = await _dao.getQueuePage(offset: offset, limit: limit);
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
      columns: const ['id', 'firstName', 'lastName', 'nickname', 'stage'],
      where:
          'deletedAt IS NULL AND (firstName LIKE ? OR lastName LIKE ? OR nickname LIKE ?)',
      whereArgs: [pattern, pattern, pattern],
      orderBy: 'firstName ASC',
      limit: limit,
    );
    return rows.map((row) {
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
      };
    }).toList();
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
