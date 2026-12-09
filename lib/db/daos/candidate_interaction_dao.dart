import 'dart:convert';

import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../models/candidate_interaction.dart';
import '../base_dao.dart';
import '../updated_since.dart';

/// A validation failure raised by [CandidateInteractionDao.stageResolution].
/// The message is safe to surface to an MCP client: it never carries contact
/// data, only fingerprints/ids the caller supplied.
class StageResolutionException implements Exception {
  StageResolutionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Persists the time tracking staging queue in the encrypted database.
///
/// Identity is the CSV record [CandidateInteraction.fingerprint]: rows are
/// deduplicated by it, decisions (imported/dismissed) are recorded on it, and
/// sync merges remote rows against it last-write-wins by `updatedAt`.
class CandidateInteractionDao extends BaseDao {
  CandidateInteractionDao(super.dbHelper);

  static const _table = 'candidate_interactions';
  static const _queueStatuses = ['pending', 'drafted'];

  /// Inserts [candidates] that are not yet known locally (matched by
  /// fingerprint). Existing rows are never overwritten, so user edits and
  /// recorded decisions survive repeat parses of the same CSV.
  ///
  /// Returns how many rows were inserted.
  Future<int> insertParsedCandidates(
    List<CandidateInteraction> candidates,
  ) async {
    if (candidates.isEmpty) return 0;

    final fingerprints = candidates.map((c) => c.fingerprint).toList();
    final knownRows = await chunkedQuery(
      table: _table,
      inColumn: 'fingerprint',
      values: fingerprints,
    );
    final known = knownRows.map((row) => row['fingerprint'] as String).toSet();

    final fresh =
        candidates.where((c) => !known.contains(c.fingerprint)).toList();
    if (fresh.isEmpty) return 0;

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      var inserted = 0;
      for (final candidate in fresh) {
        final count = await txn.insert(
          _table,
          _toRow(candidate, updatedAt: now),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        inserted += count > 0 ? 1 : 0;
      }
      return inserted;
    });
  }

  /// Pending and drafted candidates, newest first. Migrated tombstones
  /// (imported/dismissed) carry no occurredAt and are excluded.
  Future<List<CandidateInteraction>> loadQueue() async {
    final db = await database;
    final placeholders = List.filled(_queueStatuses.length, '?').join(',');
    final rows = await db.query(
      _table,
      where: 'status IN ($placeholders) AND occurredAt IS NOT NULL',
      whereArgs: _queueStatuses,
      orderBy: 'occurredAt DESC',
    );
    return rows.map(_fromRow).toList();
  }

  /// A page of the review queue (pending and drafted), or of dismissed rows
  /// when [dismissed] is true, newest first. Migrated tombstones carry no
  /// occurredAt and are excluded. Stable secondary sort on fingerprint so
  /// page boundaries are deterministic.
  Future<List<CandidateInteraction>> getQueuePage({
    required int offset,
    required int limit,
    bool dismissed = false,
  }) async {
    final db = await database;
    final statuses =
        dismissed ? [CandidateStatus.dismissed.name] : _queueStatuses;
    final placeholders = List.filled(statuses.length, '?').join(',');
    final rows = await db.query(
      _table,
      where: 'status IN ($placeholders) AND occurredAt IS NOT NULL',
      whereArgs: statuses,
      orderBy: 'occurredAt DESC, fingerprint ASC',
      limit: limit,
      offset: offset,
    );
    return rows.map(_fromRow).toList();
  }

  /// The candidate with [fingerprint], whatever its status, or null. Decided
  /// tombstone rows are included so callers can refuse to re-stage them.
  Future<CandidateInteraction?> getCandidateByFingerprint(
    String fingerprint,
  ) async {
    final db = await database;
    final rows = await db.query(
      _table,
      where: 'fingerprint = ?',
      whereArgs: [fingerprint],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  /// Row counts per status, tombstones included.
  Future<Map<CandidateStatus, int>> getQueueCounts() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT status, COUNT(*) AS n FROM $_table GROUP BY status',
    );
    final counts = {
      for (final status in CandidateStatus.values) status: 0,
    };
    for (final row in rows) {
      final status = candidateStatusFromName(row['status'] as String?);
      counts[status] = (counts[status] ?? 0) + (row['n'] as int? ?? 0);
    }
    return counts;
  }

  /// Stages a draft resolution for [fingerprint]: sets status to `drafted`,
  /// selects the row, and stamps `statusChangedAt`/`updatedAt`. Never creates
  /// an [Interaction]; the existing staging-sheet import flow does that after
  /// sync. Refuses unknown fingerprints, already-decided rows, unknown or
  /// empty contact ids, and rows without content (tombstones).
  Future<CandidateInteraction> stageResolution({
    required String fingerprint,
    required List<String> contactIds,
    String? summary,
    String? medium,
  }) async {
    if (contactIds.isEmpty) {
      throw StageResolutionException('At least one contact id is required.');
    }
    final uniqueContactIds = contactIds.toSet().toList();
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(
        _table,
        where: 'fingerprint = ?',
        whereArgs: [fingerprint],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StageResolutionException('Unknown candidate fingerprint.');
      }
      final existing = _fromRow(rows.single);
      if (existing.occurredAt == null ||
          existing.status == CandidateStatus.imported ||
          existing.status == CandidateStatus.dismissed) {
        throw StageResolutionException(
          'Candidate already imported or dismissed.',
        );
      }

      final placeholders = List.filled(uniqueContactIds.length, '?').join(',');
      final knownContacts = await txn.query(
        'contacts',
        columns: const ['id'],
        where: 'id IN ($placeholders) AND deletedAt IS NULL',
        whereArgs: uniqueContactIds,
      );
      final knownIds = knownContacts.map((row) => row['id'] as String).toSet();
      final missing = uniqueContactIds.where((id) => !knownIds.contains(id));
      if (missing.isNotEmpty) {
        throw StageResolutionException(
          'Unknown contact id(s): ${missing.join(', ')}',
        );
      }

      final now = DateTime.now().toUtc().toIso8601String();
      final statusPlaceholders =
          List.filled(_queueStatuses.length, '?').join(',');
      final changed = await txn.update(
        _table,
        {
          'status': CandidateStatus.drafted.name,
          'selected': 1,
          'statusChangedAt': now,
          'updatedAt': now,
          'matchedContactIds': jsonEncode(uniqueContactIds),
          if (summary != null) 'summary': summary,
          if (medium != null) 'medium': medium,
        },
        where: 'fingerprint = ? AND status IN ($statusPlaceholders)',
        whereArgs: [fingerprint, ..._queueStatuses],
      );
      if (changed != 1) {
        throw StageResolutionException(
          'Candidate already imported or dismissed.',
        );
      }

      final updated = await txn.query(
        _table,
        where: 'fingerprint = ?',
        whereArgs: [fingerprint],
        limit: 1,
      );
      return _fromRow(updated.single);
    });
  }

  /// Dismisses queue rows (pending/drafted, with content) among [fingerprints]
  /// and returns the fingerprints actually dismissed. Unknown or already
  /// decided fingerprints are skipped: unlike [setStatusByFingerprints], no
  /// tombstones are created, so an MCP client cannot invent rows.
  Future<Set<String>> dismissQueueCandidates(
    Iterable<String> fingerprints,
  ) async {
    final fps = fingerprints.toSet();
    if (fps.isEmpty) return {};
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final statusPlaceholders =
        List.filled(_queueStatuses.length, '?').join(',');
    final dismissed = <String>{};
    await db.transaction((txn) async {
      for (final fingerprint in fps) {
        final changed = await txn.update(
          _table,
          {
            'status': CandidateStatus.dismissed.name,
            'statusChangedAt': now,
            'updatedAt': now,
          },
          where: 'fingerprint = ? AND status IN ($statusPlaceholders) '
              'AND occurredAt IS NOT NULL',
          whereArgs: [fingerprint, ..._queueStatuses],
        );
        if (changed == 1) dismissed.add(fingerprint);
      }
    });
    return dismissed;
  }

  /// Returns dismissed rows with content among [fingerprints] to `pending` and
  /// returns the fingerprints restored. Other rows are skipped.
  Future<Set<String>> restoreDismissedCandidates(
    Iterable<String> fingerprints,
  ) async {
    final fps = fingerprints.toSet();
    if (fps.isEmpty) return {};
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final restored = <String>{};
    await db.transaction((txn) async {
      for (final fingerprint in fps) {
        final changed = await txn.update(
          _table,
          {
            'status': CandidateStatus.pending.name,
            'statusChangedAt': now,
            'updatedAt': now,
          },
          where: 'fingerprint = ? AND status = ? AND occurredAt IS NOT NULL',
          whereArgs: [fingerprint, CandidateStatus.dismissed.name],
        );
        if (changed == 1) restored.add(fingerprint);
      }
    });
    return restored;
  }

  /// Updates the content and status of the row matching [candidate]'s
  /// fingerprint and bumps its `updatedAt`. No-op when the row is unknown so
  /// updates cannot resurrect dismissed candidates.
  Future<void> updateCandidate(CandidateInteraction candidate) async {
    final db = await database;
    await db.update(
      _table,
      _contentRow(
        candidate,
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      ),
      where: 'fingerprint = ?',
      whereArgs: [candidate.fingerprint],
    );
  }

  /// Applies [status] to [fingerprints]: existing rows are updated (optionally
  /// recording the created interaction via
  /// [createdInteractionSyncIdByFingerprint]), and fingerprints with no row
  /// become content-less tombstones so the decision survives future syncs.
  Future<void> setStatusByFingerprints(
    Iterable<String> fingerprints,
    CandidateStatus status, {
    Map<String, String>? createdInteractionSyncIdByFingerprint,
  }) async {
    final fps = fingerprints.toSet();
    if (fps.isEmpty) return;

    final existingRows = await chunkedQuery(
      table: _table,
      inColumn: 'fingerprint',
      values: fps.toList(),
    );
    final existing =
        existingRows.map((r) => r['fingerprint'] as String).toSet();
    final missing = fps.difference(existing);

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      for (final fingerprint in existing) {
        await txn.update(
          _table,
          {
            'status': status.name,
            'statusChangedAt': now,
            'updatedAt': now,
            if (createdInteractionSyncIdByFingerprint != null)
              'createdInteractionSyncId':
                  createdInteractionSyncIdByFingerprint[fingerprint],
          },
          where: 'fingerprint = ?',
          whereArgs: [fingerprint],
        );
      }

      for (final fingerprint in missing) {
        await txn.insert(
            _table,
            _tombstoneRow(
              fingerprint: fingerprint,
              syncId: null,
              status: status,
              createdInteractionSyncId:
                  createdInteractionSyncIdByFingerprint?[fingerprint],
              updatedAt: now,
            ));
      }
    });
  }

  /// All known fingerprints mapped to their current status, tombstones
  /// included. Used to filter re-parsed CSV rows.
  Future<Map<String, CandidateStatus>> getKnownFingerprintStatuses() async {
    final db = await database;
    final rows = await db.query(
      _table,
      columns: const ['fingerprint', 'status'],
    );
    return {
      for (final row in rows)
        row['fingerprint'] as String:
            candidateStatusFromName(row['status'] as String?),
    };
  }

  /// Fingerprints currently in [status].
  Future<Set<String>> getFingerprintsByStatus(CandidateStatus status) async {
    final db = await database;
    final rows = await db.query(
      _table,
      columns: const ['fingerprint'],
      where: 'status = ?',
      whereArgs: [status.name],
    );
    return rows.map((row) => row['fingerprint'] as String).toSet();
  }

  /// Re-suggests dismissed candidates: rows with real content return to
  /// `pending`; content-less tombstones are deleted so the next CSV parse
  /// re-inserts them from scratch, mirroring the legacy preference behavior.
  Future<void> clearDismissed() async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await txn.update(
        _table,
        {
          'status': CandidateStatus.pending.name,
          'statusChangedAt': now,
          'updatedAt': now,
        },
        where: "status = ? AND occurredAt IS NOT NULL",
        whereArgs: [CandidateStatus.dismissed.name],
      );
      await txn.delete(
        _table,
        where: 'status = ? AND occurredAt IS NULL',
        whereArgs: [CandidateStatus.dismissed.name],
      );
    });
  }

  /// Restamps `updatedAt` on the review queue rows (pending and drafted) so
  /// the next device-sync export resends them. Imported and dismissed rows
  /// are decisions already shared with the other devices and are left alone.
  /// Returns the number of rows restamped.
  Future<int> markQueueForResend() async {
    final db = await database;
    final placeholders = List.filled(_queueStatuses.length, '?').join(',');
    return db.update(
      _table,
      {'updatedAt': DateTime.now().toUtc().toIso8601String()},
      where: 'status IN ($placeholders)',
      whereArgs: _queueStatuses,
    );
  }

  /// One-time import of the legacy preference state (see
  /// [TimeTrackerSyncService]): staged rows keep their resolved status, and
  /// imported/dismissed fingerprints without a staged row become
  /// content-less tombstones. Runs in a single transaction so a failure
  /// leaves no half-migrated state behind.
  Future<void> migrateLegacy({
    required List<CandidateInteraction> staged,
    required Set<String> importedFingerprints,
    required Set<String> dismissedFingerprints,
  }) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final stagedFingerprints = staged.map((c) => c.fingerprint).toSet();

    await db.transaction((txn) async {
      for (final candidate in staged) {
        await txn.insert(
          _table,
          _toRow(candidate, updatedAt: now),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      for (final fingerprint
          in importedFingerprints.difference(stagedFingerprints)) {
        await txn.insert(
          _table,
          _tombstoneRow(
            fingerprint: fingerprint,
            syncId: null,
            status: CandidateStatus.imported,
            createdInteractionSyncId: null,
            updatedAt: now,
          ),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      for (final fingerprint
          in dismissedFingerprints.difference(stagedFingerprints)) {
        await txn.insert(
          _table,
          _tombstoneRow(
            fingerprint: fingerprint,
            syncId: null,
            status: CandidateStatus.dismissed,
            createdInteractionSyncId: null,
            updatedAt: now,
          ),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  /// Deletes pending/drafted rows for [fingerprints]; imported/dismissed
  /// decisions are kept.
  Future<void> deleteQueueRows(Iterable<String> fingerprints) async {
    final fps = fingerprints.toList();
    if (fps.isEmpty) return;

    final db = await database;
    final placeholders = List.filled(_queueStatuses.length, '?').join(',');
    await db.transaction((txn) async {
      for (var i = 0; i < fps.length; i += 900) {
        final end = (i + 900 < fps.length) ? i + 900 : fps.length;
        final chunk = fps.sublist(i, end);
        final inPlaceholders = List.filled(chunk.length, '?').join(',');
        await txn.delete(
          _table,
          where:
              'fingerprint IN ($inPlaceholders) AND status IN ($placeholders)',
          whereArgs: [...chunk, ..._queueStatuses],
        );
      }
    });
  }

  /// Drops pending/drafted rows whose fingerprint is not in [fingerprints].
  Future<void> retainQueueRows(Set<String> fingerprints) async {
    final db = await database;
    final placeholders = List.filled(_queueStatuses.length, '?').join(',');
    final rows = await db.query(
      _table,
      columns: const ['fingerprint'],
      where: 'status IN ($placeholders)',
      whereArgs: _queueStatuses,
    );
    final stale = rows
        .map((row) => row['fingerprint'] as String)
        .where((fingerprint) => !fingerprints.contains(fingerprint))
        .toList();
    if (stale.isEmpty) return;
    await deleteQueueRows(stale);
  }

  /// Rows changed after [since], tombstones included, for sync export.
  Future<List<CandidateInteraction>> getModifiedSince(DateTime? since) async {
    final db = await database;
    var rows = await db.query(
      _table,
      where: since != null ? updatedSinceDateClause : null,
      whereArgs: since != null ? [updatedSinceDateArg(since)] : null,
      orderBy: 'updatedAt DESC',
    );
    if (since != null) {
      rows = rowsUpdatedAfter(rows, since);
    }
    return rows.map(_fromRow).toList();
  }

  /// Merges remote rows last-write-wins by fingerprint and `updatedAt`.
  ///
  /// A row wins wholesale when its `updatedAt` is strictly newer; the winner's
  /// syncId is adopted so both devices converge on the same identity. Local
  /// rows are never downgraded by stale remote payloads.
  Future<void> mergeRemoteRows(List<CandidateInteraction> remote) async {
    if (remote.isEmpty) return;

    final localRows = await chunkedQuery(
      table: _table,
      inColumn: 'fingerprint',
      values: remote.map((c) => c.fingerprint).toList(),
    );
    final localByFingerprint = {
      for (final row in localRows)
        row['fingerprint'] as String: Map<String, dynamic>.from(row),
    };

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      for (final candidate in remote) {
        final local = localByFingerprint[candidate.fingerprint];
        if (local == null) {
          await txn.insert(
            _table,
            _toRow(
              candidate,
              updatedAt: candidate.updatedAt?.toUtc().toIso8601String() ?? now,
            ),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          continue;
        }

        final remoteUpdatedAt = candidate.updatedAt;
        final localUpdatedAt =
            DateTime.parse(local['updatedAt'] as String? ?? '');
        if (remoteUpdatedAt == null ||
            !remoteUpdatedAt.isAfter(localUpdatedAt)) {
          continue;
        }

        var syncId = candidate.syncId ?? local['syncId'] as String?;
        if (syncId != null && syncId != (local['syncId'] as String?)) {
          // Another local row may already own the remote syncId; keep the
          // local identity rather than violating the unique constraint.
          final taken = await txn.query(
            _table,
            columns: const ['fingerprint'],
            where: 'syncId = ? AND fingerprint != ?',
            whereArgs: [syncId, candidate.fingerprint],
            limit: 1,
          );
          if (taken.isNotEmpty) syncId = local['syncId'] as String?;
        }

        final localStatus = candidateStatusFromName(local['status'] as String?);
        final localDecision = localStatus == CandidateStatus.imported ||
            localStatus == CandidateStatus.dismissed;
        final remoteDecision = candidate.status == CandidateStatus.imported ||
            candidate.status == CandidateStatus.dismissed;
        final localStatusChangedAt = local['statusChangedAt'] == null
            ? null
            : DateTime.parse(local['statusChangedAt'] as String);
        final remoteStatusChangedAt = candidate.statusChangedAt;
        final explicitReopen = !remoteDecision &&
            localStatusChangedAt != null &&
            remoteStatusChangedAt != null &&
            remoteStatusChangedAt.isAfter(localStatusChangedAt);

        if (localDecision && !remoteDecision && !explicitReopen) {
          // A content edit on another device must not resurrect a decided
          // candidate and invite a duplicate import. Keep the decision and
          // its timestamp, but accept the newer content.
          await txn.update(
            _table,
            {
              'syncId': syncId,
              ..._contentRow(
                candidate,
                updatedAt: remoteUpdatedAt.toUtc().toIso8601String(),
              ),
              'status': localStatus.name,
              'statusChangedAt':
                  localStatusChangedAt?.toUtc().toIso8601String(),
              'createdInteractionSyncId': local['createdInteractionSyncId'],
              'deletedAt': candidate.deletedAt?.toIso8601String(),
            },
            where: 'fingerprint = ?',
            whereArgs: [candidate.fingerprint],
          );
          continue;
        }

        await txn.update(
          _table,
          {
            'syncId': syncId,
            ..._contentRow(
              candidate,
              updatedAt: remoteUpdatedAt.toUtc().toIso8601String(),
            ),
            'status': candidate.status.name,
            if (candidate.createdInteractionSyncId != null)
              'createdInteractionSyncId': candidate.createdInteractionSyncId,
            'deletedAt': candidate.deletedAt?.toIso8601String(),
          },
          where: 'fingerprint = ?',
          whereArgs: [candidate.fingerprint],
        );
      }
    });
  }

  Map<String, Object?> _toRow(
    CandidateInteraction candidate, {
    required String updatedAt,
  }) {
    return {
      'syncId': candidate.syncId ?? const Uuid().v4(),
      ..._contentRow(candidate, updatedAt: updatedAt),
      'status': candidate.status.name,
      'createdInteractionSyncId': candidate.createdInteractionSyncId,
      'deletedAt': candidate.deletedAt?.toIso8601String(),
    };
  }

  Map<String, Object?> _contentRow(
    CandidateInteraction candidate, {
    required String updatedAt,
  }) {
    return {
      'fingerprint': candidate.fingerprint,
      'occurredAt': candidate.occurredAt?.toIso8601String(),
      'durationMinutes': candidate.durationMinutes,
      'activityName': candidate.activityName,
      'summary': candidate.summary,
      'medium': candidate.medium,
      'rawComment': candidate.rawComment,
      'matchedContactIds': jsonEncode(candidate.matchedContactIds),
      'selected': candidate.selected ? 1 : 0,
      'possibleDuplicateOf': candidate.possibleDuplicateOf,
      'duplicateReason': candidate.duplicateReason,
      'statusChangedAt': candidate.statusChangedAt?.toUtc().toIso8601String(),
      'updatedAt': updatedAt,
    };
  }

  Map<String, Object?> _tombstoneRow({
    required String fingerprint,
    required String? syncId,
    required CandidateStatus status,
    required String? createdInteractionSyncId,
    required String updatedAt,
  }) {
    return {
      'syncId': syncId ?? const Uuid().v4(),
      'fingerprint': fingerprint,
      'occurredAt': null,
      'activityName': '',
      'summary': '',
      'medium': 'In Person',
      'rawComment': '',
      'matchedContactIds': '[]',
      'selected': 0,
      'status': status.name,
      'createdInteractionSyncId': createdInteractionSyncId,
      'statusChangedAt': updatedAt,
      'updatedAt': updatedAt,
    };
  }

  CandidateInteraction _fromRow(Map<String, Object?> row) {
    final matchedContactIds =
        jsonDecode(row['matchedContactIds'] as String? ?? '[]')
                as List<dynamic>? ??
            [];
    final occurredAt = row['occurredAt'] as String?;
    return CandidateInteraction(
      fingerprint: row['fingerprint'] as String,
      occurredAt: occurredAt == null ? null : DateTime.parse(occurredAt),
      durationMinutes: row['durationMinutes'] as int?,
      activityName: row['activityName'] as String? ?? '',
      summary: row['summary'] as String? ?? '',
      medium: row['medium'] as String? ?? 'In Person',
      matchedContactIds: matchedContactIds.map((e) => e.toString()).toList(),
      rawComment: row['rawComment'] as String? ?? '',
      selected: (row['selected'] as int? ?? 0) == 1,
      possibleDuplicateOf: row['possibleDuplicateOf'] as String?,
      duplicateReason: row['duplicateReason'] as String?,
      syncId: row['syncId'] as String?,
      status: candidateStatusFromName(row['status'] as String?),
      updatedAt: row['updatedAt'] == null
          ? null
          : DateTime.parse(row['updatedAt'] as String),
      deletedAt: row['deletedAt'] == null
          ? null
          : DateTime.parse(row['deletedAt'] as String),
      createdInteractionSyncId: row['createdInteractionSyncId'] as String?,
      statusChangedAt: row['statusChangedAt'] == null
          ? null
          : DateTime.parse(row['statusChangedAt'] as String),
    );
  }
}
