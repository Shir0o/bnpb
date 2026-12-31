import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../main.dart' show CrispColorScheme;

import '../db/db_helper.dart';
import '../models/contact.dart';
import '../models/interaction.dart';
import '../services/contact_search_service.dart';
import '../services/contact_service.dart';
import '../services/period_review_service.dart';
import '../services/reminder_coordinator.dart';
import '../services/sync_service.dart';
import '../services/google_drive_service.dart';
import '../services/time_tracker_sync_service.dart';
import '../widgets/time_tracker_staging_sheet.dart';
import '../widgets/backup_restore_sheet.dart';
import '../widgets/crisp_page_header.dart';
import '../widgets/crisp_toast.dart';
import '../widgets/export_options_sheet.dart';
import '../widgets/home_page_skeleton.dart';
import '../widgets/people_card.dart';
import '../services/import_duplicate_detector.dart';
import '../services/import_service.dart';
import '../services/backup_service.dart';
import '../services/temp_artifact_cleanup.dart';
import 'contact_details_page.dart';
import 'import_duplicate_review_page.dart';
import 'add_contact_page.dart';
import 'review_page.dart';
import '../widgets/smooth_expansion_tile.dart';
import '../widgets/hide_on_scroll_scaffold.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _SuggestionTile extends StatelessWidget {
  const _SuggestionTile({
    required this.contact,
    required this.onTap,
    this.match,
  });

  final Contact contact;
  final VoidCallback onTap;
  final ContactMatch? match;

  @override
  Widget build(BuildContext context) {
    final displayName = contact.fullName.isNotEmpty
        ? contact.fullName
        : (contact.nickname ?? contact.firstName);

    final subtitleParts = <String>[];
    final description = match?.matchDescription;
    final snippet = match?.snippet;
    if (description != null && description.trim().isNotEmpty) {
      subtitleParts.add(description.trim());
    }
    if (snippet != null && snippet.trim().isNotEmpty) {
      subtitleParts.add(snippet.trim());
    }

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      dense: true,
      title: Text(displayName),
      subtitle: subtitleParts.isNotEmpty
          ? Text(
              subtitleParts.join(' • '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            )
          : null,
      trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
      onTap: onTap,
    );
  }
}

/// Displays the empty prayer insights call-to-action when no requests exist.
class _HomePageState extends State<HomePage>
    with
        WidgetsBindingObserver,
        TickerProviderStateMixin,
        AutomaticKeepAliveClientMixin {
  final DBHelper _dbHelper = DBHelper();
  List<Contact> _contacts = [];
  List<Contact> _filteredContacts = [];
  // Optimization: Cache grouped contacts to avoid O(N) grouping in every build.
  List<MapEntry<String, List<Contact>>> _groupedFilteredContacts = [];
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final Map<String, Contact> _contactLookup = {};
  final ContactSearchService _searchService = ContactSearchService();

  String? _anchorContactId;
  final GlobalKey _anchorKey = GlobalKey();

  bool _isBulkSelectMode = false;
  final Set<String> _selectedContactIds = {};
  final TimeTrackerSyncService _timeTrackerSyncService =
      TimeTrackerSyncService();
  Map<String, ContactMatch> _activeMatches = {};
  PeriodReviewData? _reviewData;
  final Set<String> _expandedLocations = <String>{};

  bool _isInitialLoad = true;
  bool _showRefreshSkeleton = false;
  bool _wasKeyboardVisible = false;
  StreamSubscription<void>? _syncSubscription;
  StreamSubscription<void>? _contactsChangedSubscription;
  VoidCallback? _timeTrackerListener;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _performInitialLoad();
    _searchController.addListener(_filterContacts);
    _searchFocusNode.addListener(() {
      setState(() {});
    });
    _syncSubscription = SyncService().onSyncComplete.listen((_) {
      if (mounted) {
        _fetchContacts(forceRefresh: true);
      }
    });
    _contactsChangedSubscription = ContactService().onContactsChanged.listen((
      _,
    ) {
      if (mounted) {
        _fetchContacts(forceRefresh: true);
      }
    });
  }

  Future<void> _performInitialLoad() async {
    // Decision: No longer enforcing a minimum delay for the skeleton.
    // If data is ready instantly (e.g., from cache or fast DB), we transition immediately.
    // This prevents the "flashing" effect where a skeleton is shown for a fixed duration.
    await _fetchContacts();

    if (mounted) {
      setState(() {
        _isInitialLoad = false;
      });
      _setupTimeTrackerSync();
    }
  }

  void _setupTimeTrackerSync() {
    _timeTrackerListener = () {
      if (mounted) setState(() {});
    };
    _timeTrackerSyncService.addListener(_timeTrackerListener!);
    _backfillImportedTitles();
    _checkTimeTrackerUpdates();
  }

  Future<void> _backfillImportedTitles() async {
    try {
      final fixed = await _timeTrackerSyncService.backfillImportedTitles(
        contacts: _contacts,
        loadInteractions: () => DBHelper().getInteractions(),
        saveInteraction: DBHelper().updateInteraction,
      );
      if (fixed > 0 && mounted) {
        _fetchContacts(forceRefresh: true);
        CrispToast.show(context, 'Repaired $fixed imported interactions');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Time tracking title backfill skipped: ${e.runtimeType}');
      }
    }
  }

  Future<void> _checkTimeTrackerUpdates() async {
    await _timeTrackerSyncService.refreshStagedCandidates(contacts: _contacts);
    if (_timeTrackerSyncService.hasStagedCandidates) {
      _showTimeTrackerStagingSheet();
      return;
    }

    try {
      if (!await _timeTrackerSyncService.isCsvImportEnabled()) return;
      final googleUser = await GoogleDriveService().currentUser;
      if (googleUser != null) {
        final candidates = await _timeTrackerSyncService.syncFromDrive(
          contacts: _contacts,
        );
        if (candidates.isNotEmpty && mounted) {
          _showTimeTrackerStagingSheet();
        }
      }
    } catch (e) {
      debugPrint('Silent time tracking check skipped: $e');
    }
  }

  Future<void> _showTimeTrackerStagingSheet() async {
    await _timeTrackerSyncService.refreshStagedCandidates(contacts: _contacts);
    final nameMarkers = await _timeTrackerSyncService.getNameMarkers();
    if (!mounted || _timeTrackerSyncService.stagingQueue.isEmpty) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => TimeTrackerStagingSheet(
        candidates: _timeTrackerSyncService.stagingQueue,
        contacts: _contacts,
        nameMarkers: nameMarkers,
        onPeopleConfirmed: _timeTrackerSyncService.savePeople,
        onDismissCandidates: (fingerprints) =>
            _timeTrackerSyncService.dismissCandidates(fingerprints),
        onRestoreCandidates: (fingerprints) =>
            _timeTrackerSyncService.restoreDismissedCandidates(fingerprints),
        onConfirm: (confirmed) async {
          await _timeTrackerSyncService.commitCandidates(
            confirmed,
            saveInteraction: (Interaction interaction) =>
                DBHelper().insertInteraction(interaction),
          );
          if (mounted) {
            _fetchContacts(forceRefresh: true);
            CrispToast.show(
              context,
              confirmed.length == 1
                  ? 'Saved to history'
                  : 'Saved ${confirmed.length} records to history',
            );
          }
        },
      ),
    );
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    final bottomInset = WidgetsBinding
        .instance.platformDispatcher.views.first.viewInsets.bottom;
    final isKeyboardVisible = bottomInset > 0.0;

    // If keyboard was visible and now is not, and we have focus, un-focus to close suggestions.
    if (_wasKeyboardVisible &&
        !isKeyboardVisible &&
        _searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
    _wasKeyboardVisible = isKeyboardVisible;
  }

  Future<void> _fetchContacts({
    bool forceRefresh = false,
    bool useSkeleton = false,
  }) async {
    if (useSkeleton) {
      setState(() {
        _showRefreshSkeleton = true;
      });
    }

    // If using skeleton, enforce minimum delay to prevent flashing
    final minDelay =
        useSkeleton ? const Duration(milliseconds: 300) : Duration.zero;

    await Future.wait([
      (() async {
        final contacts = await ContactService().getContacts(forceRefresh: true);
        _applyContactsSnapshot(contacts);
        await Future.wait([
          _loadReviewData(),
        ]);
      })(),
      if (useSkeleton) Future.delayed(minDelay),
    ]);

    if (mounted && useSkeleton) {
      setState(() {
        _showRefreshSkeleton = false;
      });
    }
  }

  Future<void> _loadReviewData() async {
    try {
      final data = await PeriodReviewService().build(
        period: ReviewPeriod.month,
      );
      if (!mounted) return;
      setState(() {
        _reviewData = data;
      });
    } catch (e) {
      debugPrint('Failed to load period review data: $e');
    }
  }

  Future<void> _applyContactsSnapshot(List<Contact> contacts) async {
    if (!mounted) return;

    final sortedContacts = List<Contact>.from(contacts)
      ..sort((a, b) {
        final lastNameA = a.lastName?.toLowerCase() ?? '';
        final lastNameB = b.lastName?.toLowerCase() ?? '';
        final lastNameComparison = lastNameA.compareTo(lastNameB);
        if (lastNameComparison != 0) {
          return lastNameComparison;
        }
        final firstA = a.firstName.toLowerCase();
        final firstB = b.firstName.toLowerCase();
        if (firstA != firstB) {
          return firstA.compareTo(firstB);
        }
        final nicknameA = a.nickname?.toLowerCase() ?? '';
        final nicknameB = b.nickname?.toLowerCase() ?? '';
        return nicknameA.compareTo(nicknameB);
      });

    final lookup = {for (final contact in sortedContacts) contact.id: contact};

    _searchService.index(sortedContacts);

    final filtered = await _applyFilters(sortedContacts);
    if (!mounted) return;

    final grouped = _groupContactsByLocation(filtered).entries.toList();

    setState(() {
      _contacts = sortedContacts;
      _contactLookup
        ..clear()
        ..addAll(lookup);
      _filteredContacts = filtered;
      _groupedFilteredContacts = grouped;
    });
  }

  Future<List<Contact>> _applyFilters(List<Contact> source) async {
    final query = _searchController.text.trim();
    List<Contact> baseList;
    if (query.isEmpty) {
      _activeMatches = {};
      baseList = source;
    } else {
      final matches = await _searchService.search(query);
      if (_searchController.text.trim() != query) {
        return [];
      }
      _activeMatches = {for (final match in matches) match.contact.id: match};
      baseList = matches.map((match) => match.contact).toList();
    }

    return baseList;
  }

  Future<void> _filterContacts() async {
    final queryBefore = _searchController.text.trim();

    final filtered = await _applyFilters(_contacts);
    if (!mounted) return;
    if (_searchController.text.trim() != queryBefore) {
      return;
    }

    final grouped = _groupContactsByLocation(filtered).entries.toList();
    setState(() {
      _filteredContacts = filtered;
      _groupedFilteredContacts = grouped;
    });
  }

  Widget _buildSearchSuggestions() {
    final query = _searchController.text.trim();

    // Show suggestions if query is empty BUT search bar is focused
    // Note: We used to check keyboard visibility here, but it caused issues on initial focus (frame 0).
    // Instead, we handle "unfocus on keyboard close" via WidgetsBindingObserver.
    if (query.isEmpty) {
      if (!_searchFocusNode.hasFocus) {
        return const SizedBox.shrink();
      }
      final suggestions = _searchService.getSuggestions();
      if (suggestions.isEmpty) {
        return const SizedBox.shrink();
      }
      return _buildSuggestionsCard(
        suggestions,
        key: const ValueKey('suggestions'),
      );
    }

    final suggestions = _filteredContacts
        .take(5)
        .map((c) => ContactMatch(contact: c, score: 0))
        .toList();

    if (suggestions.isEmpty) {
      return const SizedBox.shrink();
    }

    return _buildSuggestionsCard(
      suggestions,
      key: ValueKey('results_${suggestions.length}'),
    );
  }

  Widget _buildSuggestionsCard(List<ContactMatch> matches, {Key? key}) {
    final theme = Theme.of(context);

    return Card(
      key: key,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int index = 0; index < matches.length; index++) ...[
            if (index != 0)
              Divider(height: 1, color: theme.colorScheme.outlineVariant),
            _SuggestionTile(
              contact: matches[index].contact,
              // If it's a search result, use the active match details.
              // If it's a suggestion (score 1.0 from getSuggestions), use its description.
              match:
                  _activeMatches[matches[index].contact.id] ?? matches[index],
              onTap: () => _navigateToContactDetails(matches[index].contact),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTimeTrackerCard() {
    final count = _timeTrackerSyncService.stagingQueue.length;
    if (count == 0) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      margin: const EdgeInsets.only(top: 14),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.primary.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        label:
            'Time Tracking Staging Queue ($count). Tap to review and import pending records',
        child: InkWell(
          onTap: _showTimeTrackerStagingSheet,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.timer_outlined,
                    size: 20,
                    color: colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Time Tracking Staging Queue ($count)',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'Tap to review and import pending records',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: colorScheme.secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReviewAlertCard() {
    final data = _reviewData;
    if (data == null || !data.showAlert) return const SizedBox.shrink();

    final colorScheme = Theme.of(context).colorScheme;
    // Darkened (lightened in dark mode) so the small text stays readable on
    // the danger tint.
    final dangerText =
        Color.lerp(colorScheme.error, colorScheme.onSurface, 0.3)!;

    return Container(
      margin: const EdgeInsets.only(top: 14),
      child: Semantics(
        button: true,
        label: '${data.alertTitle}. ${data.alertSub}',
        child: Material(
          color: colorScheme.dangerTint,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: _openReview,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: colorScheme.error,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          data.alertTitle,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          data.alertSub,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: dangerText,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: dangerText,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openReview() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const ReviewPage()))
        .then((_) {
      if (mounted) {
        _fetchContacts(forceRefresh: true);
      }
    });
  }

  /// Groups the given list of contacts by their location.
  /// If a contact’s location is empty or null, assign "Unknown" as the location.
  Map<String, List<Contact>> _groupContactsByLocation(List<Contact> contacts) {
    final grouped = <String, List<Contact>>{};

    for (var contact in contacts) {
      final location =
          (contact.location != null && contact.location!.isNotEmpty)
              ? contact.location!
              : 'Unknown';
      grouped.putIfAbsent(location, () => []);
      grouped[location]!.add(contact);
    }

    return grouped;
  }

  Future<void> _openExportSheet() async {
    if (_contacts.isEmpty) {
      CrispToast.show(context, 'Add contacts before exporting.');
      return;
    }

    AnimationController? controller;
    if (mounted) {
      controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 400),
        reverseDuration: const Duration(milliseconds: 300),
      );
    }

    final message = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      transitionAnimationController: controller,
      builder: (context) => ExportOptionsSheet(contacts: _contacts),
    );

    // controller?.dispose(); // Do not dispose; BottomSheet takes ownership.

    if (!mounted || message == null) {
      return;
    }

    CrispToast.show(context, message);
  }

  Future<void> _openAddContact() async {
    final added = await Navigator.of(context).push<Contact>(
      MaterialPageRoute(
        builder: (_) => const AddContactPage(popOnSave: true),
      ),
    );
    if (added != null && mounted) {
      await _fetchContacts();
    }
  }

  Future<void> _openRestoreSheet() async {
    final result = await showModalBottomSheet<BackupRestoreSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => const BackupRestoreSheet(),
    );

    if (!mounted || result == null) {
      return;
    }

    switch (result) {
      case BackupRestoreSheetResult.restored:
        await _fetchContacts();
        if (!mounted) return;
        CrispToast.show(context, 'Backup restored successfully.');
        break;
      case BackupRestoreSheetResult.legacyImport:
        await _importLegacyJson();
        break;
    }
  }

  Future<void> _importLegacyJson() async {
    String? pickedPath;
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );

      if (file == null) {
        if (!mounted) return;
        CrispToast.show(context, 'No file selected.');
        return;
      }

      final filePath = file.path;
      if (filePath == null) {
        if (!mounted) return;
        CrispToast.show(context, 'Invalid file.');
        return;
      }
      pickedPath = filePath;

      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Overwrite existing data?'),
          content: const Text(
            'Importing this backup will delete all your current contacts, '
            'interactions, and prayer requests. This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Overwrite and Import'),
            ),
          ],
        ),
      );

      if (confirmed != true) return;

      final count = await _showLoading(
        () => ImportService().importJsonExport(
          File(filePath),
          onDuplicatesFound: _reviewDuplicates,
        ),
        'Importing contacts...\nThis may take a while...',
      );

      await _fetchContacts();

      if (!mounted) return;
      if (count < 0) {
        CrispToast.show(context, 'Import cancelled.');
        return;
      }
      CrispToast.show(context, '$count contacts restored successfully!');
    } catch (e) {
      if (!mounted) return;
      CrispToast.show(
        context,
        'Failed to restore contacts: ${e.runtimeType}',
      );
    } finally {
      if (pickedPath != null) {
        await TempArtifactCleanup.deletePickedFileIfCached(pickedPath);
      }
    }
  }

  Future<List<Contact>?> _reviewDuplicates(
    List<Contact> incoming,
    List<DuplicateGroup> groups,
  ) async {
    if (!mounted) return null;
    // _showLoading pushes a dialog; pop it before showing the review page,
    // then re-show after the user decides.
    Navigator.of(context, rootNavigator: true).pop();
    final resolved = await Navigator.of(context).push<List<Contact>>(
      MaterialPageRoute(
        builder: (_) =>
            ImportDuplicateReviewPage(incoming: incoming, groups: groups),
      ),
    );
    if (!mounted) return resolved;
    // Re-show loading dialog so _showLoading's finally-pop still has a target.
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 24),
            Expanded(child: Text('Importing contacts...')),
          ],
        ),
      ),
    );
    return resolved;
  }

  Future<T> _showLoading<T>(Future<T> Function() action, String message) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 24),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );

    try {
      return await action();
    } finally {
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _deleteContact(String id) async {
    final previousContacts = List<Contact>.from(_contacts);
    final optimisticContacts =
        previousContacts.where((contact) => contact.id != id).toList();

    _applyContactsSnapshot(optimisticContacts);

    try {
      await _dbHelper.deleteContact(id);
      await ReminderCoordinator().cancelAllForContact(id);
      if (mounted) {
        CrispToast.show(context, 'Contact deleted successfully.');
      }
      ContactService().invalidateContacts();
      unawaited(_fetchContacts(forceRefresh: true));
    } catch (error) {
      _applyContactsSnapshot(previousContacts);
      if (!mounted) return;
      CrispToast.show(
        context,
        'Failed to delete contact: ${error.runtimeType}',
      );
    }
  }

  Future<void> _bulkEditLocation() async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Change Location'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Enter a new location for the ${_selectedContactIds.length} selected contact(s).',
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: controller,
                  decoration: const InputDecoration(
                    labelText: 'New Location',
                    hintText: 'e.g. London, Seattle, Remote',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Please enter a location';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() == true) {
                  Navigator.pop(context, true);
                }
              },
              child: const Text('Change'),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      final newLocation = controller.text.trim();
      await _showLoading(() async {
        final dbHelper = DBHelper();
        for (final contactId in _selectedContactIds) {
          final contact = _contactLookup[contactId];
          if (contact != null) {
            final updatedContact = contact.copyWith(location: newLocation);
            await dbHelper.updateContact(updatedContact);
            await ReminderCoordinator().refreshContact(contactId);
          }
        }
        ContactService().invalidateContacts();
        await BackupService().exportBackup();
        await _fetchContacts(forceRefresh: true);
        _exitBulkSelectMode();
      }, 'Updating locations...');
    }
  }

  void _exitBulkSelectMode() {
    setState(() {
      _isBulkSelectMode = false;
      _selectedContactIds.clear();
    });
  }

  Future<void> _bulkDelete() async {
    final contacts =
        _contacts.where((c) => _selectedContactIds.contains(c.id)).toList();
    if (contacts.isEmpty) return;

    // Checked again here: the selection can hold anyone, and a sync may have
    // added details since it was made.
    final nameOnlyIds = await _dbHelper.getNameOnlyContactIds();
    if (!mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => _BulkDeleteDialog(
        contacts: contacts,
        withDetailsCount:
            contacts.where((c) => !nameOnlyIds.contains(c.id)).length,
      ),
    );
    if (confirmed != true || !mounted) return;

    final ids = contacts.map((c) => c.id).toList();
    try {
      await _showLoading(() async {
        await _dbHelper.deleteContacts(ids);
        try {
          await ReminderCoordinator().cancelAllForContacts(ids);
        } catch (error) {
          // The contacts are already deleted; Undo must stay available.
          debugPrint('Failed to cancel reminders after bulk delete: $error');
        }
        ContactService().invalidateContacts();
        await _fetchContacts(forceRefresh: true);
      }, 'Deleting contacts...');
    } catch (error) {
      if (!mounted) return;
      CrispToast.show(
        context,
        'Failed to delete contacts: ${error.runtimeType}',
      );
      return;
    }
    if (!mounted) return;

    _exitBulkSelectMode();
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text('Deleted ${_contactCount(ids.length)}'),
        duration: const Duration(seconds: 10),
        persist: false,
        action: SnackBarAction(
          label: 'UNDO',
          onPressed: () => _undoBulkDelete(ids),
        ),
      ),
    );
  }

  Future<void> _undoBulkDelete(List<String> ids) async {
    try {
      await _dbHelper.restoreContacts(ids);
      final reminders = ReminderCoordinator();
      for (final id in ids) {
        await reminders.refreshContact(id, silent: true);
      }
      await reminders.scheduleReviewPrompts();
    } catch (error) {
      if (mounted) {
        CrispToast.show(
          context,
          'Failed to restore contacts: ${error.runtimeType}',
        );
      }
    }
    ContactService().invalidateContacts();
    await _fetchContacts(forceRefresh: true);
  }

  void _navigateToContactDetails(Contact contact) {
    Navigator.of(context)
        .push<Contact>(
      MaterialPageRoute(
        builder: (context) => ContactDetailsPage(
          contact: contact,
          onDelete: () => _deleteContact(contact.id),
        ),
      ),
    )
        .then((updatedContact) {
      final targetContact = updatedContact ?? contact;
      final targetLocation =
          (targetContact.location != null && targetContact.location!.isNotEmpty)
              ? targetContact.location!
              : 'Unknown';

      setState(() {
        _anchorContactId = targetContact.id;
        if (!_expandedLocations.contains(targetLocation)) {
          _expandedLocations.add(targetLocation);
        }
      });

      _fetchContacts(forceRefresh: true).then((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_anchorContactId != null && _anchorKey.currentContext != null) {
            Scrollable.ensureVisible(
              _anchorKey.currentContext!,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
            );
            _anchorContactId = null;
          }
        });
      });
    });
  }

  @override
  void dispose() {
    if (_timeTrackerListener != null) {
      _timeTrackerSyncService.removeListener(_timeTrackerListener!);
    }
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _syncSubscription?.cancel();
    _contactsChangedSubscription?.cancel();
    super.dispose();
  }

  Widget _buildHeader() {
    final places = _contacts
        .map((c) => c.location)
        .where((l) => l != null && l.isNotEmpty)
        .toSet()
        .length;
    final people = _contacts.length;

    return CrispPageHeader(
      title: 'Contacts',
      subtitle: _isInitialLoad || _showRefreshSkeleton
          ? null
          : '${people == 1 ? '1 person' : '$people people'} · '
              '${places == 1 ? '1 place' : '$places places'}',
      actions: [
        PopupMenuButton<_HomeMenuAction>(
          tooltip: 'More options',
          position: PopupMenuPosition.under,
          onSelected: (action) {
            switch (action) {
              case _HomeMenuAction.backup:
                _openRestoreSheet();
                break;
              case _HomeMenuAction.export:
                _openExportSheet();
                break;
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(
              value: _HomeMenuAction.backup,
              child: Row(
                children: [
                  Icon(Icons.history_rounded, size: 20),
                  SizedBox(width: 12),
                  Flexible(child: Text('Backup and restore')),
                ],
              ),
            ),
            PopupMenuItem(
              value: _HomeMenuAction.export,
              child: Row(
                children: [
                  Icon(Icons.upload_rounded, size: 20),
                  SizedBox(width: 12),
                  Flexible(child: Text('Export')),
                ],
              ),
            ),
          ],
          // Inert on its own so the menu button handles the tap and tooltip.
          child: const CrispHeaderButton(
            icon: Icons.more_horiz_rounded,
            tooltip: '',
            onPressed: null,
          ),
        ),
        CrispHeaderButton(
          icon: Icons.add_rounded,
          tooltip: 'Add contact',
          onPressed: _openAddContact,
          primary: true,
        ),
      ],
    );
  }

  Widget _buildLocationGroup(MapEntry<String, List<Contact>> entry) {
    final colorScheme = Theme.of(context).colorScheme;
    final location = entry.key;
    final contactsInLocation = entry.value;
    final isExpanded = _expandedLocations.contains(location);

    return SmoothExpansionTile(
      key: PageStorageKey<String>(location),
      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
      title: Row(
        children: [
          Icon(
            Icons.location_on_outlined,
            size: 20,
            color: colorScheme.iconColor,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              location,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15,
                color: colorScheme.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: colorScheme.surfaceTint,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                '${contactsInLocation.length}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.secondaryText,
                ),
              ),
            ),
          ),
        ],
      ),
      initiallyExpanded: isExpanded,
      duration: const Duration(milliseconds: 400),
      reverseDuration: const Duration(milliseconds: 600),
      curve: Curves.fastOutSlowIn,
      onExpansionChanged: (isExpanded) {
        if (isExpanded) {
          setState(() {
            // Optimization: Expanded locations immediately display contacts since data
            // is pre-loaded locally. This removes an artificial 500ms network simulation delay
            // and its associated SkeletonLoader, removing a half-second UI bottleneck.
            _expandedLocations.add(location);
          });
        } else {
          setState(() {
            _expandedLocations.remove(location);
          });
        }
      },
      itemCount: isExpanded
          ? contactsInLocation.length
          : (contactsInLocation.length > 5 ? 5 : contactsInLocation.length),
      itemBuilder: (context, index) {
        final contact = contactsInLocation[index];
        final match = _activeMatches[contact.id];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Divider(height: 1, thickness: 1, color: colorScheme.hairline),
            PeopleCard(
              key: contact.id == _anchorContactId ? _anchorKey : null,
              compact: true,
              contact: contact,
              onTap: _isBulkSelectMode
                  ? () {
                      setState(() {
                        if (_selectedContactIds.contains(contact.id)) {
                          _selectedContactIds.remove(contact.id);
                        } else {
                          _selectedContactIds.add(contact.id);
                        }
                      });
                    }
                  : () => _navigateToContactDetails(contact),
              onLongPress: () {
                if (!_isBulkSelectMode) {
                  setState(() {
                    _isBulkSelectMode = true;
                    _selectedContactIds.add(contact.id);
                  });
                }
              },
              trailing: _isBulkSelectMode
                  ? Checkbox(
                      value: _selectedContactIds.contains(contact.id),
                      onChanged: (bool? checked) {
                        setState(() {
                          if (checked == true) {
                            _selectedContactIds.add(contact.id);
                          } else {
                            _selectedContactIds.remove(contact.id);
                          }
                        });
                      },
                      activeColor: colorScheme.primary,
                    )
                  : null,
              highlightLabel: match?.matchDescription,
              highlightText: match?.snippet,
            ),
          ],
        );
      },
    );
  }

  Widget _buildEmptyState() {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: colorScheme.greenTint,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                Icons.person_off_outlined,
                size: 30,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No contacts found',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _searchController.text.trim().isEmpty
                  ? 'Add someone to start your list.'
                  : 'Try a different search.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 14,
                color: colorScheme.secondaryText,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                shape: const StadiumBorder(),
              ),
              onPressed: _openAddContact,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add contact'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final groupedEntries = _groupedFilteredContacts;
    final searchSuggestions = _buildSearchSuggestions();
    final isShowingSuggestions = searchSuggestions is! SizedBox;

    return HideOnScrollScaffold(
      appBar: _isBulkSelectMode
          ? AppBar(
              leading: IconButton(
                icon: Icon(
                  Icons.close,
                  color: Theme.of(context).colorScheme.iconColor,
                ),
                onPressed: _exitBulkSelectMode,
              ),
              title: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '${_selectedContactIds.length} selected',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
              titleSpacing: 0,
              centerTitle: false,
              elevation: 0,
              backgroundColor: Colors.transparent,
              toolbarHeight: 64,
              actions: [
                IconButton(
                  icon: Icon(
                    Icons.select_all_rounded,
                    color: Theme.of(context).colorScheme.iconColor,
                  ),
                  tooltip: 'Select All',
                  onPressed: () {
                    setState(() {
                      _selectedContactIds.addAll(
                        _filteredContacts.map((c) => c.id),
                      );
                    });
                  },
                ),
                IconButton(
                  icon: Icon(
                    Icons.deselect,
                    color: Theme.of(context).colorScheme.iconColor,
                  ),
                  tooltip: 'Deselect All',
                  onPressed: () {
                    setState(() {
                      _selectedContactIds.clear();
                    });
                  },
                ),
                IconButton(
                  icon: Icon(
                    Icons.edit_location_alt_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  tooltip: 'Edit Location',
                  onPressed:
                      _selectedContactIds.isEmpty ? null : _bulkEditLocation,
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  color: Theme.of(context).colorScheme.error,
                  tooltip: 'Delete selected',
                  onPressed: _selectedContactIds.isEmpty ? null : _bulkDelete,
                ),
                const SizedBox(width: 14),
              ],
            )
          // Zero height: keeps the status bar inset and icon style while the
          // shared page header sits at the top of the body.
          : AppBar(toolbarHeight: 0),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _isBulkSelectMode ? const SizedBox.shrink() : _buildHeader(),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 500),
              switchInCurve: Curves.easeInOut,
              switchOutCurve: Curves.easeOut,
              child: (_isInitialLoad || _showRefreshSkeleton)
                  ? const HomePageSkeleton(key: ValueKey('home_skeleton'))
                  : RefreshIndicator(
                      key: const ValueKey('home_content'),
                      onRefresh: () => _fetchContacts(forceRefresh: true),
                      child: CustomScrollView(
                        slivers: [
                          SliverToBoxAdapter(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              child: TextField(
                                controller: _searchController,
                                focusNode: _searchFocusNode,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color:
                                      Theme.of(context).colorScheme.onSurface,
                                ),
                                decoration: InputDecoration(
                                  hintText: 'Search contacts…',
                                  hintStyle: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .secondaryText,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  isDense: true,
                                  constraints:
                                      const BoxConstraints(minHeight: 46),
                                  prefixIcon: Padding(
                                    padding: const EdgeInsets.only(
                                      left: 15,
                                      right: 11,
                                    ),
                                    child: Icon(
                                      Icons.search,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .secondaryText,
                                      size: 20,
                                    ),
                                  ),
                                  prefixIconConstraints: const BoxConstraints(
                                    minWidth: 45,
                                    minHeight: 19,
                                  ),
                                  suffixIcon: _searchController.text.isNotEmpty
                                      ? IconButton(
                                          icon:
                                              const Icon(Icons.clear, size: 18),
                                          color: Theme.of(context)
                                              .colorScheme
                                              .outline,
                                          onPressed: () {
                                            _searchController.clear();
                                          },
                                        )
                                      : null,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(13),
                                    borderSide: BorderSide.none,
                                  ),
                                  filled: true,
                                  fillColor:
                                      Theme.of(context).colorScheme.surfaceTint,
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                    horizontal: 15,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (isShowingSuggestions)
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                              sliver:
                                  SliverToBoxAdapter(child: searchSuggestions),
                            )
                          else ...[
                            SliverPadding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              sliver: SliverToBoxAdapter(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _buildTimeTrackerCard(),
                                    _buildReviewAlertCard(),
                                  ],
                                ),
                              ),
                            ),
                            if (groupedEntries.isNotEmpty) ...[
                              const SliverToBoxAdapter(
                                child: CrispSectionTitle('By place'),
                              ),
                              SliverPadding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 20),
                                // One card around all groups; a sliver decoration
                                // keeps the groups lazily built.
                                sliver: DecoratedSliver(
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .cardBorder,
                                    ),
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                  sliver: SliverPadding(
                                    padding: const EdgeInsets.all(1),
                                    sliver: SliverList(
                                      delegate: SliverChildBuilderDelegate(
                                        (context, index) => Column(
                                          children: [
                                            if (index > 0)
                                              Divider(
                                                height: 1,
                                                thickness: 1,
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .hairline,
                                              ),
                                            _buildLocationGroup(
                                              groupedEntries[index],
                                            ),
                                          ],
                                        ),
                                        childCount: groupedEntries.length,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ] else
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: _buildEmptyState(),
                              ),
                          ],
                          const SliverToBoxAdapter(child: SizedBox(height: 80)),
                        ],
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _HomeMenuAction { backup, export }

String _contactCount(int count) => count == 1 ? '1 contact' : '$count contacts';

/// Names everyone a bulk delete would remove, and warns when the selection
/// includes people with something recorded. Pops true only on Delete.
class _BulkDeleteDialog extends StatelessWidget {
  const _BulkDeleteDialog({
    required this.contacts,
    required this.withDetailsCount,
  });

  final List<Contact> contacts;
  final int withDetailsCount;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      title: Text('Delete ${_contactCount(contacts.length)}?'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (withDetailsCount > 0) ...[
            Text(
              withDetailsCount == 1
                  ? '1 of them has more than a name: notes, prayers, '
                      'interactions or other details.'
                  : '$withDetailsCount of them have more than a name: notes, '
                      'prayers, interactions or other details.',
              style: TextStyle(
                color: colorScheme.error,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
          ],
          const Text(
            'This also removes them from your synced devices. You can undo it '
            'for 10 seconds.',
          ),
          const SizedBox(height: 12),
          Text(contacts.map((c) => c.displayName).join(', ')),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: Text('Delete ${contacts.length}'),
        ),
      ],
    );
  }
}
