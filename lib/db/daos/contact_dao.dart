import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../models/contact.dart';
import '../base_dao.dart';
import '../updated_since.dart';

class ContactDao extends BaseDao {
  ContactDao(super.dbHelper);

  /// Insert or replace a [Contact] in the database.
  Future<void> insertContact(Contact contact) async {
    final db = await database;
    await db.transaction((txn) async {
      await upsertContactRow(txn, contact, isUpdate: false);
    });
  }

  /// Update a [Contact] in the database.
  Future<void> updateContact(Contact contact) async {
    final db = await database;
    await db.transaction((txn) async {
      await upsertContactRow(txn, contact, isUpdate: true);
    });
  }

  Future<void> upsertContactRow(
    DatabaseExecutor txn,
    Contact contact, {
    required bool isUpdate,
    bool syncNested = true,
    bool forceNowTimestamps = true,
  }) async {
    final baseMap = <String, dynamic>{
      'id': contact.id,
      'firstName': contact.firstName,
      'middleName': contact.middleName,
      'lastName': contact.lastName,
      'nickname': contact.nickname,
      'location': contact.location,
      'email': contact.email,
      'phone': contact.phone,
      'notes': contact.notes,
      'stage': contact.stage,
      'updatedAt': forceNowTimestamps
          ? DateTime.now().toUtc().toIso8601String()
          : contact.updatedAt.toIso8601String(),
      'deletedAt':
          forceNowTimestamps ? null : contact.deletedAt?.toIso8601String(),
    };

    if (isUpdate) {
      await txn.update(
        'contacts',
        baseMap,
        where: 'id = ?',
        whereArgs: [contact.id],
      );
    } else {
      await txn.insert(
        'contacts',
        baseMap,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

    await _upsertMeetContext(txn, contact);

    if (syncNested) {
      // NOTE: These call out to other DAOs ideally, but for now we'll use DBHelper instances or internal methods
      // To avoid circular dependencies, we might need to keep some logic in DBHelper or pass DAOs.
      await dbHelper.interactionDao.replaceInteractionsForContact(txn, contact);

      if (contact.prayerRequests.isNotEmpty) {
        await dbHelper.prayerRequestDao.replacePrayerRequestsForContact(
          txn,
          contact,
        );
      }
    }
  }

  Future<void> _upsertMeetContext(DatabaseExecutor txn, Contact contact) async {
    final hasContext = contact.firstMeetingNotes != null &&
        contact.firstMeetingNotes!.isNotEmpty;

    if (!hasContext) {
      await txn.delete(
        'meet_contexts',
        where: 'contactId = ?',
        whereArgs: [contact.id],
      );
      return;
    }

    await txn.insert(
        'meet_contexts',
        {
          'contactId': contact.id,
          'firstMeetingNotes': contact.firstMeetingNotes,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<Contact>> getContacts({
    String? contactId,
    List<String>? contactIds,
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) async {
    final db = await database;

    if (contactIds != null && contactIds.isEmpty && contactId == null) {
      return [];
    }

    String where = includeDeleted ? '1 = 1' : 'deletedAt IS NULL';
    List<Object?> whereArgs = [];

    if (contactId != null) {
      where += ' AND id = ?';
      whereArgs.add(contactId);
    }

    if (contactIds != null && contactIds.isNotEmpty) {
      final placeholders = List.filled(contactIds.length, '?').join(',');
      where += ' AND id IN ($placeholders)';
      whereArgs.addAll(contactIds);
    }

    if (updatedSince != null) {
      where += ' AND $updatedSinceDateClause';
      whereArgs.add(updatedSinceDateArg(updatedSince));
    }

    var contactRows = await db.query(
      'contacts',
      where: where,
      whereArgs: whereArgs,
    );

    if (updatedSince != null) {
      contactRows = rowsUpdatedAfter(contactRows, updatedSince);
    }

    if (contactRows.isEmpty) return [];

    final retrievedContactIds =
        contactRows.map((c) => c['id'] as String).toList();
    final retrievedContactIdsSet = retrievedContactIds.toSet();

    final isFetchAllActive = contactId == null &&
        (contactIds == null || contactIds.isEmpty) &&
        updatedSince == null &&
        !includeDeleted;

    // Fetch Interactions
    final interactionsByContact =
        await dbHelper.interactionDao.getInteractionsForContacts(
      retrievedContactIds,
      isFetchAllActive: isFetchAllActive,
    );

    // Fetch Prayer Requests
    final requestsByContact =
        await dbHelper.prayerRequestDao.getPrayerRequestsForContacts(
      retrievedContactIds,
      isFetchAllActive: isFetchAllActive,
    );

    // Fetch Relationships
    final relationshipsByContact =
        await dbHelper.relationshipDao.getRelationshipsForContacts(
      retrievedContactIds,
      retrievedContactIdsSet,
      isFetchAllActive: isFetchAllActive,
    );

    // Fetch Meet Contexts
    final List<Map<String, Object?>> contextRows;
    if (isFetchAllActive) {
      contextRows = await db.rawQuery('''
        SELECT mc.* FROM meet_contexts mc
        JOIN contacts c ON mc.contactId = c.id
        WHERE c.deletedAt IS NULL
      ''');
    } else {
      contextRows = await chunkedQuery(
        table: 'meet_contexts',
        inColumn: 'contactId',
        values: retrievedContactIds,
      );
    }
    final contextMap = {
      for (var r in contextRows)
        r['contactId'] as String: r['firstMeetingNotes'] as String,
    };

    return contactRows.map((row) {
      final cId = row['id'] as String;
      final contactMap = Map<String, dynamic>.from(row);
      contactMap['interactions'] =
          (interactionsByContact[cId] ?? []).map((i) => i.toMap()).toList();
      contactMap['prayerRequests'] =
          (requestsByContact[cId] ?? []).map((r) => r.toMap()).toList();
      contactMap['relationships'] =
          (relationshipsByContact[cId] ?? []).map((r) => r.toMap()).toList();
      contactMap['firstMeetingNotes'] = contextMap[cId];

      return Contact.fromMap(contactMap);
    }).toList();
  }

  Future<Contact?> getContactById(String id) async {
    final contacts = await getContacts(contactId: id);
    return contacts.isNotEmpty ? contacts.first : null;
  }

  /// Returns the distinct, non-empty `location` values across active contacts,
  /// sorted case-insensitively. Used to populate location autocomplete; does
  /// not hydrate nested data the way [getContacts] does.
  Future<List<String>> getDistinctLocations() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT DISTINCT location FROM contacts
      WHERE deletedAt IS NULL
        AND location IS NOT NULL
        AND TRIM(location) != ''
    ''');
    return rows.map((row) => (row['location'] as String).trim()).toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Future<int> deleteContact(String id) async {
    final db = await database;
    return db.update(
      'contacts',
      {
        'deletedAt': DateTime.now().toUtc().toIso8601String(),
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Soft-deletes every contact in [ids], all or none. Same tombstone as
  /// [deleteContact], so the deletions sync.
  Future<void> deleteContacts(List<String> ids) =>
      _setDeletedAt(ids, DateTime.now().toUtc().toIso8601String());

  /// Clears the tombstone on every contact in [ids]. The newer `updatedAt`
  /// makes the restore win over the deletion on other devices.
  Future<void> restoreContacts(List<String> ids) => _setDeletedAt(ids, null);

  Future<void> _setDeletedAt(List<String> ids, String? deletedAt) async {
    final db = await database;
    final updatedAt = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      for (final id in ids) {
        await txn.update(
          'contacts',
          {'deletedAt': deletedAt, 'updatedAt': updatedAt},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });
  }

  /// Ids of the active name-only contacts: nothing recorded besides a name
  /// and, optionally, a location. Used to offer contacts for deletion, so
  /// every table that can reference a contact is checked, and anything
  /// uncertain counts as recorded.
  Future<Set<String>> getNameOnlyContactIds() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT c.id FROM contacts c
      WHERE c.deletedAt IS NULL
        AND TRIM(COALESCE(c.nickname, '')) = ''
        AND TRIM(COALESCE(c.email, '')) = ''
        AND TRIM(COALESCE(c.phone, '')) = ''
        AND TRIM(COALESCE(c.notes, '')) = ''
        AND TRIM(COALESCE(c.stage, '')) = ''
        AND NOT EXISTS (
          SELECT 1 FROM meet_contexts mc
          WHERE mc.contactId = c.id
            AND TRIM(COALESCE(mc.firstMeetingNotes, '')) != ''
        )
        AND NOT EXISTS (
          SELECT 1 FROM interaction_participants ip
          JOIN interactions i ON i.id = ip.interactionId
          WHERE ip.contactId = c.id AND i.deletedAt IS NULL
        )
        AND NOT EXISTS (
          SELECT 1 FROM prayer_requests pr
          WHERE pr.contactId = c.id AND pr.deletedAt IS NULL
        )
        AND NOT EXISTS (
          SELECT 1 FROM prayer_request_participants prp
          JOIN prayer_requests pr ON pr.id = prp.prayerRequestId
          WHERE prp.contactId = c.id AND pr.deletedAt IS NULL
        )
        AND NOT EXISTS (
          SELECT 1 FROM contact_prayed_log cp
          WHERE cp.contactId = c.id AND cp.deletedAt IS NULL
        )
        AND NOT EXISTS (
          SELECT 1 FROM prayer_list_members m
          JOIN prayer_lists l ON l.id = m.listId
          WHERE m.contactId = c.id AND l.deletedAt IS NULL
        )
        AND NOT EXISTS (
          SELECT 1 FROM relationships r
          WHERE r.sourceContactId = c.id OR r.targetContactId = c.id
        )
        AND NOT EXISTS (
          SELECT 1 FROM stage_moves sm
          WHERE sm.contactId = c.id AND sm.deletedAt IS NULL
        )
        AND NOT EXISTS (
          SELECT 1 FROM notification_preferences np
          WHERE np.scopeType = 'contact' AND np.scopeId = c.id
        )
        -- Time tracking rows still waiting for review.
        AND NOT EXISTS (
          SELECT 1 FROM candidate_interactions ci
          WHERE ci.status IN ('pending', 'drafted')
            AND INSTR(ci.matchedContactIds, '"' || c.id || '"') > 0
        )
        -- Saved recurring log patterns list their regular participants here.
        AND NOT EXISTS (
          SELECT 1 FROM app_state s
          WHERE INSTR(s.value, '"' || c.id || '"') > 0
        )
    ''');
    return {for (final row in rows) row['id'] as String};
  }
}
