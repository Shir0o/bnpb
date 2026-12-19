import 'package:uuid/uuid.dart';

import '../base_dao.dart';
import '../updated_since.dart';

/// Per-person prayed log: one row each day the user marks a contact as
/// prayed for. Mirrors the prayer request prayed log; tombstones sync.
class ContactPrayedDao extends BaseDao {
  ContactPrayedDao(super.dbHelper);

  static const table = 'contact_prayed_log';

  /// Days each contact was prayed for, ascending, as the earliest log time on
  /// each local calendar day (entries synced from two devices for the same day
  /// count once). Contacts never prayed for are absent from the map.
  Future<Map<String, List<DateTime>>> getPrayedDates(
    List<String> contactIds,
  ) async {
    final rows = await chunkedQuery(
      table: table,
      inColumn: 'contactId',
      values: contactIds,
      where: 'deletedAt IS NULL',
    );

    final byContact = <String, Map<DateTime, DateTime>>{};
    for (final row in rows) {
      final prayedAt = DateTime.parse(row['prayedAt'] as String).toLocal();
      final day = DateTime(prayedAt.year, prayedAt.month, prayedAt.day);
      final days = byContact.putIfAbsent(row['contactId'] as String, () => {});
      final earliest = days[day];
      if (earliest == null || prayedAt.isBefore(earliest)) {
        days[day] = prayedAt;
      }
    }

    return {
      for (final entry in byContact.entries)
        entry.key: entry.value.values.toList()..sort(),
    };
  }

  /// Marks [contactId] as prayed for on the local calendar day of [now], or
  /// tombstones that day's entries if already marked. Returns whether the day
  /// is now marked.
  Future<bool> togglePrayedToday(String contactId, {DateTime? now}) async {
    final at = (now ?? DateTime.now()).toLocal();
    final stamp = DateTime.now().toUtc().toIso8601String();
    final db = await database;

    return db.transaction((txn) async {
      final rows = await txn.query(
        table,
        columns: ['id', 'prayedAt'],
        where: 'contactId = ? AND deletedAt IS NULL',
        whereArgs: [contactId],
      );
      final todayIds = rows
          .where((row) {
            final prayedAt =
                DateTime.parse(row['prayedAt'] as String).toLocal();
            return prayedAt.year == at.year &&
                prayedAt.month == at.month &&
                prayedAt.day == at.day;
          })
          .map((row) => row['id'] as int)
          .toList();

      if (todayIds.isNotEmpty) {
        final placeholders = List.filled(todayIds.length, '?').join(',');
        await txn.update(
          table,
          {'deletedAt': stamp, 'updatedAt': stamp},
          where: 'id IN ($placeholders)',
          whereArgs: todayIds,
        );
        return false;
      }

      await txn.insert(table, {
        'syncId': const Uuid().v4(),
        'contactId': contactId,
        'prayedAt': at.toUtc().toIso8601String(),
        'updatedAt': stamp,
      });
      return true;
    });
  }

  /// Log rows, tombstones included, for sync and export payloads. Contact ids
  /// are shared across devices, so rows carry them as they are.
  Future<List<Map<String, Object?>>> getPrayedLogForSync({
    DateTime? updatedSince,
  }) async {
    final db = await database;
    var rows = await db.query(
      table,
      columns: ['syncId', 'contactId', 'prayedAt', 'updatedAt', 'deletedAt'],
      where: updatedSince != null ? updatedSinceDateClause : null,
      whereArgs:
          updatedSince != null ? [updatedSinceDateArg(updatedSince)] : null,
    );

    if (updatedSince != null) rows = rowsUpdatedAfter(rows, updatedSince);
    return rows;
  }
}
