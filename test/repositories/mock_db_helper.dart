import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:bnpb/db/db_helper.dart';

import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/notification_preference.dart';
import 'package:bnpb/models/interaction.dart';
import 'package:bnpb/models/prayer_request.dart';
import 'package:bnpb/models/relationship.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/models/prayer_list.dart';
import 'package:bnpb/models/stage_move.dart';

import 'package:bnpb/db/daos/candidate_interaction_dao.dart';
import 'package:bnpb/db/daos/contact_dao.dart';
import 'package:bnpb/db/daos/contact_prayed_dao.dart';
import 'package:bnpb/db/daos/interaction_dao.dart';
import 'package:bnpb/db/daos/prayer_request_dao.dart';
import 'package:bnpb/db/daos/relationship_dao.dart';
import 'package:bnpb/db/daos/prayer_list_dao.dart';

class MockDBHelper implements DBHelper {
  final Map<String, String> appState = {};

  @override
  Future<String?> getAppState(String key) async => appState[key];

  @override
  Future<void> setAppState(String key, String value) async {
    appState[key] = value;
  }

  @override
  Future<void> deleteAppState(String key) async {
    appState.remove(key);
  }

  late final CandidateInteractionDao _candidateInteractionDao =
      _MockCandidateInteractionDao(this);
  @override
  ContactDao get contactDao => throw UnimplementedError();
  @override
  InteractionDao get interactionDao => throw UnimplementedError();
  @override
  PrayerRequestDao get prayerRequestDao => throw UnimplementedError();
  @override
  RelationshipDao get relationshipDao => throw UnimplementedError();
  @override
  PrayerListDao get prayerListDao => throw UnimplementedError();
  @override
  ContactPrayedDao get contactPrayedDao => throw UnimplementedError();
  @override
  CandidateInteractionDao get candidateInteractionDao =>
      _candidateInteractionDao;

  @override
  Future<Database> get database => throw UnimplementedError();

  @override
  Future<void> close() async {}

  @override
  Future<void> createSchemaForTest(Database db) async {}

  @override
  Future<void> migrateForTest(Database db, int oldVersion, int newVersion) =>
      throw UnimplementedError();

  @override
  Future<void> insertContact(Contact contact) => throw UnimplementedError();

  @override
  Future<void> upsertContactFromSync(
    DatabaseExecutor txn,
    Contact contact, {
    required bool isUpdate,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> upsertContactRowForTest(
    DatabaseExecutor txn,
    Contact contact, {
    required bool isUpdate,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<Contact>> getContacts({
    String? contactId,
    List<String>? contactIds,
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<Contact>> getContactsModifiedSince(DateTime? since) =>
      throw UnimplementedError();

  @override
  Future<Contact?> getContactById(String id) async => null;

  @override
  Future<NotificationPreference> upsertNotificationPreference(
    NotificationPreference preference,
  ) =>
      throw UnimplementedError();

  @override
  Future<NotificationPreference?> getNotificationPreference({
    required NotificationScopeType scopeType,
    required String scopeId,
    required ReminderChannel channel,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> deleteNotificationPreference({
    required NotificationScopeType scopeType,
    required String scopeId,
    required ReminderChannel channel,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<NotificationPreference>> getNotificationPreferences({
    NotificationScopeType? scopeType,
  }) =>
      throw UnimplementedError();

  @override
  Future<int> deleteContact(String id) => throw UnimplementedError();

  @override
  Future<void> deleteContacts(List<String> ids) => throw UnimplementedError();

  @override
  Future<void> restoreContacts(List<String> ids) => throw UnimplementedError();

  @override
  Future<Set<String>> getNameOnlyContactIds() => throw UnimplementedError();

  @override
  Future<void> deleteInteraction(int id) => throw UnimplementedError();

  @override
  Future<void> deletePrayerRequest(int id) => throw UnimplementedError();

  @override
  Future<void> deleteRelationship(int id) => throw UnimplementedError();

  @override
  Future<List<Relationship>> getAllRelationships() async => [];

  @override
  Future<List<Relationship>> getRelationshipsModifiedSince(DateTime? since) =>
      throw UnimplementedError();

  @override
  Future<List<String>> getDistinctLocations() async => [];

  @override
  Future<Interaction?> getInteractionById(int interactionId) =>
      throw UnimplementedError();

  @override
  Future<List<Interaction>> getInteractions({
    DateTime? start,
    DateTime? end,
    String? contactId,
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<Interaction>> getInteractionsModifiedSince(DateTime? since) =>
      throw UnimplementedError();

  @override
  Future<List<Interaction>> getInteractionsForContact(String contactId) =>
      throw UnimplementedError();

  @override
  Future<List<String>> getPrayerCategories() => throw UnimplementedError();

  @override
  Future<List<Interaction>> getPrayerFocusInteractions({int limit = 10}) =>
      throw UnimplementedError();

  @override
  Future<Map<PrayerRequestStatus, int>> getPrayerRequestCounts() =>
      throw UnimplementedError();

  @override
  Future<List<PrayerRequest>> getPrayerRequests({
    PrayerRequestStatus? status,
    int? limit,
    bool latestAnsweredFirst = false,
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<PrayerRequest>> getPrayerRequestsModifiedSince(DateTime? since) =>
      throw UnimplementedError();

  @override
  Future<List<Map<String, Object?>>> getPrayedLogModifiedSince(
    DateTime? since,
  ) async =>
      [];

  @override
  Future<List<Map<String, Object?>>> getContactPrayedLogModifiedSince(
    DateTime? since,
  ) async =>
      [];

  @override
  Future<List<PrayerRequest>> getPrayerRequestsForContact(String contactId) =>
      throw UnimplementedError();

  @override
  Future<List<Relationship>> getRelationshipsForContact(String contactId) =>
      throw UnimplementedError();

  @override
  Future<Interaction> insertInteraction(Interaction interaction) =>
      throw UnimplementedError();

  @override
  Future<PrayerRequest> insertPrayerRequest(PrayerRequest request) =>
      throw UnimplementedError();

  @override
  Future<bool> interactionExists({
    required String contactId,
    required DateTime occurredAt,
    required String summary,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> updateContact(Contact contact) => throw UnimplementedError();

  @override
  Future<void> updateInteraction(Interaction interaction) =>
      throw UnimplementedError();

  @override
  Future<void> updatePrayerRequest(PrayerRequest request) =>
      throw UnimplementedError();

  @override
  Future<Relationship> upsertRelationship(Relationship relationship) =>
      throw UnimplementedError();

  @override
  Future<List<PrayerList>> getPrayerLists() async => [];
  @override
  Future<List<CandidateInteraction>> getTimeTrackerCandidatesModifiedSince(
          DateTime? since) async =>
      [];

  @override
  Future<List<PrayerList>> getPrayerListsModifiedSince(DateTime? since) =>
      throw UnimplementedError();

  @override
  Future<PrayerList> ensureDefaultPrayerList() async => PrayerList(
        id: PrayerList.defaultListId,
        name: PrayerList.defaultListName,
      );

  @override
  Future<PrayerList?> getPrayerList(String id) => throw UnimplementedError();

  @override
  Future<void> insertPrayerList(PrayerList list) => throw UnimplementedError();

  @override
  Future<void> updatePrayerList(PrayerList list) => throw UnimplementedError();

  @override
  Future<void> deletePrayerList(String id) => throw UnimplementedError();

  @override
  Future<void> addContactToPrayerList(String listId, String contactId) =>
      throw UnimplementedError();

  @override
  Future<void> removeContactFromPrayerList(String listId, String contactId) =>
      throw UnimplementedError();

  @override
  Future<void> replaceInteractionParticipants(
    DatabaseExecutor db,
    int id,
    List<String> participants,
  ) =>
      throw UnimplementedError();

  @override
  Future<void> replacePrayerRequestParticipants(
    DatabaseExecutor db,
    int id,
    List<String> participants,
  ) =>
      throw UnimplementedError();

  @override
  Future<void> upsertPrayerListFromSync(DatabaseExecutor db, PrayerList list) =>
      throw UnimplementedError();

  @override
  Future<List<InteractionDuplicateGroup>> findDuplicateInteractions() =>
      throw UnimplementedError();

  @override
  Future<int> deDuplicateInteractions() => throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> getGlobalMetadata() async {
    return {
      'contactCount': 0,
      'interactionCount': 0,
      'prayerCount': 0,
      'lastUpdate': null,
    };
  }

  @override
  Future<void> clearAllData() async {}

  @override
  Future<void> setContactStage({
    required String contactId,
    required String toStage,
    String? fromStage,
    DateTime? movedAt,
  }) async {}

  @override
  Future<List<StageMove>> getStageMoves({
    DateTime? start,
    DateTime? end,
  }) async =>
      [];
}

/// A read-only, empty candidate DAO for widget tests that exercise Settings
/// without a real encrypted database.
class _MockCandidateInteractionDao extends CandidateInteractionDao {
  _MockCandidateInteractionDao(super.dbHelper);

  @override
  Future<Set<String>> getFingerprintsByStatus(CandidateStatus status) async =>
      {};

  @override
  Future<List<CandidateInteraction>> loadQueue() async => [];

  @override
  Future<List<CandidateInteraction>> getModifiedSince(DateTime? since) async =>
      [];
}
