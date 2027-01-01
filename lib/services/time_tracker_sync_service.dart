import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bnpb/db/daos/candidate_interaction_dao.dart';
import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/interaction.dart';
import 'package:bnpb/services/candidate_collision_detector.dart';
import 'package:bnpb/services/contact_name_resolver.dart';
import 'package:bnpb/services/google_drive_service.dart';
import 'package:bnpb/services/time_tracker_parser.dart';

/// Service managing background check, download, parsing, and staging of time
/// tracking CSV records from Google Drive.
///
/// The staging queue lives in the encrypted database (via
/// [CandidateInteractionDao]) so decisions survive restarts and sync across
/// devices; the legacy SharedPreferences keys are migrated into it once.
class TimeTrackerSyncService extends ChangeNotifier {
  static const String _prefKeyImportedFingerprints =
      'stt_imported_fingerprints';
  static const String _prefKeyDismissedFingerprints =
      'stt_dismissed_fingerprints';
  static const String _prefKeyStagedCandidates = 'stt_staged_candidates';
  static const String _prefKeyDbMigrationDone = 'stt_candidate_db_migrated_v1';
  static const String _prefKeyDriveFolder = 'stt_drive_folder_name';
  static const String _prefKeyNameMarkers = 'stt_name_markers';
  static const String _prefKeyTitleBackfillDone = 'stt_title_backfill_v2';
  static const String csvImportEnabledPref = 'time_tracker_csv_import_enabled';
  static const String defaultDriveFolderName = 'Time track';

  /// Names of the automatic CSV export: Tempo's, then the legacy Simple Time
  /// Tracker name. The newest file under either name is read.
  static const List<String> exportFilePrefixes = [
    'tempo_records_automatic',
    'stt_records_automatic',
  ];
  static const List<String> defaultNameMarkers = ['w/', 'with '];

  final GoogleDriveService _driveService;
  final DBHelper _dbHelper;
  List<CandidateInteraction> _stagingQueue = [];
  bool _isSyncing = false;

  /// Fingerprints of candidates a [commitCandidates] call is saving right now.
  final Set<String> _committing = {};

  /// Creates a [TimeTrackerSyncService].
  TimeTrackerSyncService({GoogleDriveService? driveService, DBHelper? dbHelper})
      : _driveService = driveService ?? GoogleDriveService(),
        _dbHelper = dbHelper ?? DBHelper() {
    _loadFuture = _loadStagedCandidates();
  }

  late final Future<void> _loadFuture;

  /// Completes once the persisted staging queue has been loaded.
  Future<void> ensureLoaded() => _loadFuture;

  /// Re-parses every staged candidate from its raw comment so names the
  /// parser used to miss get linked and guessed ones are undone. Returns how
  /// many changed.
  Future<int> refreshStagedCandidates({required List<Contact> contacts}) async {
    await _loadFuture;
    if (contacts.isEmpty || _stagingQueue.isEmpty) return 0;

    final markers = await getNameMarkers();
    final resolver = ContactNameResolver(contacts);
    var changed = 0;
    for (var i = 0; i < _stagingQueue.length; i++) {
      final item = _stagingQueue[i];
      final updated = TimeTrackerParser.reparseCandidate(
        item,
        contacts: contacts,
        markers: markers,
        resolver: resolver,
      );
      if (updated.summary != item.summary ||
          updated.selected != item.selected ||
          !setEquals(
            updated.matchedContactIds.toSet(),
            item.matchedContactIds.toSet(),
          )) {
        _stagingQueue[i] = updated;
        await _dao.updateCandidate(updated);
        changed++;
      }
    }
    if (changed > 0) {
      notifyListeners();
    }
    return changed;
  }

  /// The list of candidate interactions currently staged for review.
  List<CandidateInteraction> get stagingQueue =>
      List.unmodifiable(_stagingQueue);

  /// Whether a sync operation is currently active.
  bool get isSyncing => _isSyncing;

  /// Whether there are candidate interactions pending review.
  bool get hasStagedCandidates => _stagingQueue.isNotEmpty;

  CandidateInteractionDao get _dao => _dbHelper.candidateInteractionDao;

  Future<void> _loadStagedCandidates() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool(_prefKeyDbMigrationDone) ?? false)) {
        await _migrateLegacyPreferences(prefs);
      }
      _stagingQueue = await _dao.loadQueue();
      notifyListeners();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error loading staged candidates: ${e.runtimeType}');
      }
    }
  }

  /// One-time move of the legacy preference state into the encrypted DB:
  /// staged JSON becomes pending rows, and imported/dismissed fingerprints
  /// become decision tombstones that win over the staged state. The legacy
  /// keys are only removed after the DB transaction succeeded; a marker
  /// records that the migration ran so it never runs twice.
  Future<void> _migrateLegacyPreferences(SharedPreferences prefs) async {
    final stagedJson = prefs.getString(_prefKeyStagedCandidates);
    final imported =
        (prefs.getStringList(_prefKeyImportedFingerprints) ?? []).toSet();
    final dismissed =
        (prefs.getStringList(_prefKeyDismissedFingerprints) ?? []).toSet();

    if ((stagedJson == null || stagedJson.isEmpty) &&
        imported.isEmpty &&
        dismissed.isEmpty) {
      await prefs.setBool(_prefKeyDbMigrationDone, true);
      return;
    }

    final staged = <CandidateInteraction>[];
    if (stagedJson != null && stagedJson.isNotEmpty) {
      staged.addAll(
        (jsonDecode(stagedJson) as List<dynamic>).map(
          (item) => CandidateInteraction.fromJson(item as Map<String, dynamic>),
        ),
      );
    }

    for (final candidate in staged) {
      candidate.status = dismissed.contains(candidate.fingerprint)
          ? CandidateStatus.dismissed
          : imported.contains(candidate.fingerprint)
              ? CandidateStatus.imported
              : CandidateStatus.pending;
    }

    await _dao.migrateLegacy(
      staged: staged,
      importedFingerprints: imported,
      dismissedFingerprints: dismissed,
    );

    await prefs.remove(_prefKeyStagedCandidates);
    await prefs.remove(_prefKeyImportedFingerprints);
    await prefs.remove(_prefKeyDismissedFingerprints);
    await prefs.setBool(_prefKeyDbMigrationDone, true);
  }

  Future<void> _reloadQueue() async {
    final queue = await _dao.loadQueue();
    _stagingQueue =
        queue.where((c) => !_committing.contains(c.fingerprint)).toList();
  }

  /// Retrieves the set of record fingerprints that have already been imported.
  Future<Set<String>> getImportedFingerprints() =>
      _dao.getFingerprintsByStatus(CandidateStatus.imported);

  /// Retrieves the set of record fingerprints the user explicitly dismissed.
  Future<Set<String>> getDismissedFingerprints() =>
      _dao.getFingerprintsByStatus(CandidateStatus.dismissed);

  /// Marks [fingerprints] as imported in the DB and removes them from staging.
  ///
  /// [createdInteractionSyncIds] optionally records, per fingerprint, the
  /// syncId of the interaction created from that candidate.
  Future<void> markImported(
    Iterable<String> fingerprints, {
    Map<String, String>? createdInteractionSyncIds,
  }) async {
    await _dao.setStatusByFingerprints(
      fingerprints,
      CandidateStatus.imported,
      createdInteractionSyncIdByFingerprint: createdInteractionSyncIds,
    );
    await _reloadQueue();
    notifyListeners();
  }

  /// Marks [fingerprints] as dismissed so future syncs skip them, and removes
  /// them from the staging queue without creating Interactions.
  Future<void> dismissCandidates(Iterable<String> fingerprints) async {
    await _dao.setStatusByFingerprints(
      fingerprints,
      CandidateStatus.dismissed,
    );
    await _reloadQueue();
    notifyListeners();
  }

  /// Dismissed candidates with content, newest first, for the restore UI.
  Future<List<CandidateInteraction>> getDismissedCandidates({
    int limit = 1000,
  }) =>
      _dao.getQueuePage(offset: 0, limit: limit, dismissed: true);

  /// Returns dismissed candidates among [fingerprints] to the pending queue
  /// and returns the fingerprints actually restored.
  Future<Set<String>> restoreDismissedCandidates(
    Iterable<String> fingerprints,
  ) async {
    final restored = await _dao.restoreDismissedCandidates(fingerprints);
    if (restored.isNotEmpty) {
      await _reloadQueue();
      notifyListeners();
    }
    return restored;
  }

  /// Clears all dismissed fingerprints so previously dismissed candidates
  /// are suggested again on future syncs.
  Future<void> clearDismissed() async {
    await _dao.clearDismissed();
    await _reloadQueue();
    notifyListeners();
  }

  /// Marks the review queue (pending and drafted) as changed so the next
  /// device sync sends it to other devices. Imported and dismissed decisions
  /// are not resent. Returns the number of rows.
  Future<int> resendQueue() => _dao.markQueueForResend();

  /// Replaces the current staging queue with [candidates]. Existing rows keep
  /// their recorded decisions; queued rows outside [candidates] are dropped.
  void setStagingQueue(List<CandidateInteraction> candidates) {
    unawaited(_replaceStagingQueue(candidates));
  }

  Future<void> _replaceStagingQueue(
    List<CandidateInteraction> candidates,
  ) async {
    try {
      await _dao.insertParsedCandidates(candidates);
      await _dao.retainQueueRows(candidates.map((c) => c.fingerprint).toSet());
      await _reloadQueue();
      notifyListeners();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error replacing staging queue: ${e.runtimeType}');
      }
    }
  }

  /// Updates an existing candidate in the staging queue.
  void updateCandidate(CandidateInteraction candidate) {
    final idx = _stagingQueue.indexWhere(
      (e) => e.fingerprint == candidate.fingerprint,
    );
    if (idx != -1) {
      _stagingQueue[idx] = candidate;
      unawaited(_persistCandidate(candidate));
      notifyListeners();
    }
  }

  /// Stores the people (and title) the user confirmed for [candidate], so
  /// they survive closing the review sheet and are never second-guessed.
  Future<void> savePeople(CandidateInteraction candidate) async {
    await _dao.stageResolution(
      fingerprint: candidate.fingerprint,
      contactIds: candidate.matchedContactIds,
      summary: candidate.summary,
    );
    await _reloadQueue();
    notifyListeners();
  }

  Future<void> _persistCandidate(CandidateInteraction candidate) async {
    try {
      await _dao.updateCandidate(candidate);
    } catch (e) {
      debugPrint(
        'Error persisting candidate edit: ${e.runtimeType}',
      );
    }
  }

  /// Removes candidates matching [fingerprints] from the staging queue.
  /// Only pending/drafted rows are deleted; imported/dismissed decisions are
  /// preserved.
  void removeCandidates(Iterable<String> fingerprints) {
    final fpSet = fingerprints.toSet();
    _stagingQueue.removeWhere((e) => fpSet.contains(e.fingerprint));
    unawaited(_deleteQueueRows(fpSet));
    notifyListeners();
  }

  Future<void> _deleteQueueRows(Iterable<String> fingerprints) async {
    try {
      await _dao.deleteQueueRows(fingerprints);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error removing staged candidates: ${e.runtimeType}');
      }
    }
  }

  /// Clears all candidates from the staging queue.
  void clearStagingQueue() {
    removeCandidates(_stagingQueue.map((c) => c.fingerprint));
  }

  /// Returns the configured Google Drive folder name, defaulting to [defaultDriveFolderName].
  Future<String> getDriveFolderName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefKeyDriveFolder) ?? defaultDriveFolderName;
  }

  /// Sets the configured Google Drive folder name.
  Future<void> setDriveFolderName(String folderName) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefKeyDriveFolder, folderName.trim());
    notifyListeners();
  }

  /// Returns the configured name markers, defaulting to [defaultNameMarkers].
  Future<List<String>> getNameMarkers() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_prefKeyNameMarkers);
    if (stored == null || stored.isEmpty) return List.of(defaultNameMarkers);
    return stored
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// Sets the configured name markers from a comma-separated string.
  Future<void> setNameMarkers(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefKeyNameMarkers, value.trim());
    notifyListeners();
  }

  /// Whether the user turned on Automatic CSV import, which is the only
  /// reason BNPB asks for the `drive.readonly` scope.
  Future<bool> isCsvImportEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(csvImportEnabledPref) ?? false;
  }

  /// Sets the Automatic CSV import preference.
  Future<void> setCsvImportEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(csvImportEnabledPref, enabled);
    notifyListeners();
  }

  /// Queries Google Drive for the newest `tempo_records_automatic*.csv` or
  /// `stt_records_automatic*.csv` in the
  /// configured folder (or [folderName]), parses rows tagged with "Contact",
  /// inserts candidates not yet known to the database (never overwriting
  /// recorded decisions or user edits), and returns the DB-backed queue.
  Future<List<CandidateInteraction>> syncFromDrive({
    required List<Contact> contacts,
    List<Interaction>? existingInteractions,
    String? folderName,
  }) async {
    if (!await isCsvImportEnabled()) return _stagingQueue;
    _isSyncing = true;
    notifyListeners();

    try {
      final targetFolder = folderName ?? await getDriveFolderName();
      final latestFile = await _driveService.findLatestFileInFolder(
        folderName: targetFolder,
        namePrefixes: exportFilePrefixes,
      );

      if (latestFile == null || latestFile.id == null) {
        return _stagingQueue;
      }

      final csvContent = await _driveService.downloadFileAsString(
        latestFile.id!,
      );
      final markers = await getNameMarkers();
      final parsedCandidates = TimeTrackerParser.parseCsv(
        csvContent,
        contacts: contacts,
        markers: markers,
      );

      // Rows already known to the DB (pending, drafted, imported or
      // dismissed) are skipped; their stored state wins over a re-parse.
      final known = await _dao.getKnownFingerprintStatuses();
      var newCandidates = parsedCandidates
          .where((c) => !known.containsKey(c.fingerprint))
          .toList();

      if (existingInteractions != null && existingInteractions.isNotEmpty) {
        newCandidates = CandidateCollisionDetector.detectCollisions(
          candidates: newCandidates,
          existingInteractions: existingInteractions,
        );
      }

      await _dao.insertParsedCandidates(newCandidates);
      await _reloadQueue();
      return _stagingQueue;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  /// One-time repair of interactions imported before the parser kept every
  /// name in the title and linked every named contact (see
  /// [TimeTrackerParser.repairLegacyImport]). Participants are only added,
  /// never removed.
  ///
  /// Returns how many interactions were changed. Skipped until [contacts] are
  /// loaded, since nothing can be matched without them.
  Future<int> backfillImportedTitles({
    required List<Contact> contacts,
    required Future<List<Interaction>> Function() loadInteractions,
    required Future<void> Function(Interaction interaction) saveInteraction,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (contacts.isEmpty ||
        (prefs.getBool(_prefKeyTitleBackfillDone) ?? false)) {
      return 0;
    }

    final markers = await getNameMarkers();
    final resolver = ContactNameResolver(contacts);
    var fixed = 0;
    for (final interaction in await loadInteractions()) {
      final repaired = TimeTrackerParser.repairLegacyImport(
        summary: interaction.summary,
        notes: interaction.notes,
        contacts: contacts,
        markers: markers,
        resolver: resolver,
      );
      if (repaired == null) continue;

      final participantIds = {
        ...interaction.participantIds,
        ...repaired.contactIds,
      };
      if (repaired.summary == interaction.summary &&
          participantIds.length == interaction.participantIds.toSet().length) {
        continue;
      }

      await saveInteraction(
        interaction.copyWith(
          summary: repaired.summary,
          participantIds: participantIds.toList(),
        ),
      );
      fixed++;
    }

    await prefs.setBool(_prefKeyTitleBackfillDone, true);
    return fixed;
  }

  /// Commits confirmed [CandidateInteraction]s to the database and marks their
  /// fingerprints as imported, recording each created interaction's syncId so
  /// the decision stays linked across devices.
  Future<void> commitCandidates(
    List<CandidateInteraction> candidates, {
    required Future<void> Function(Interaction interaction) saveInteraction,
  }) async {
    // Candidates already being committed are skipped, and hidden from the
    // queue until marked imported, so a re-opened sheet cannot import twice.
    final fresh =
        candidates.where((c) => _committing.add(c.fingerprint)).toList();
    if (fresh.isEmpty) return;
    final fingerprints = fresh.map((c) => c.fingerprint).toSet();
    _stagingQueue = _stagingQueue
        .where((c) => !fingerprints.contains(c.fingerprint))
        .toList();
    notifyListeners();

    final createdInteractionSyncIds = <String, String>{};
    try {
      for (final candidate in fresh) {
        final interaction = candidate.toInteraction();
        await saveInteraction(interaction);
        createdInteractionSyncIds[candidate.fingerprint] = interaction.syncId;
      }
    } finally {
      try {
        // Also covers a mid-loop failure: saved items are never re-imported.
        await markImported(
          createdInteractionSyncIds.keys,
          createdInteractionSyncIds: createdInteractionSyncIds,
        );
      } finally {
        _committing.removeAll(fingerprints);
        await _reloadQueue();
        notifyListeners();
      }
    }
  }
}
