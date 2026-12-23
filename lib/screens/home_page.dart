import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../main.dart' show CrispColorScheme;

import '../db/db_helper.dart';
import '../models/contact.dart';
import '../models/interaction.dart';
import '../models/prayer_request.dart';
import '../services/contact_search_service.dart';
import '../services/contact_service.dart';
import '../services/period_review_service.dart';
import '../services/reminder_coordinator.dart';
import '../services/sync_service.dart';
import '../services/google_drive_service.dart';
import '../services/time_tracker_sync_service.dart';
import '../widgets/time_tracker_staging_sheet.dart';
import '../widgets/backup_restore_sheet.dart';
import '../widgets/contact_avatar.dart';
import '../widgets/crisp_toast.dart';
import '../widgets/export_options_sheet.dart';
import '../widgets/log_interaction_sheet.dart';
import '../widgets/home_page_skeleton.dart';
import '../widgets/people_card.dart';
import '../widgets/recommendations_skeleton.dart';
import '../widgets/skeleton_loader.dart';
import '../models/recurring_log_pattern.dart';
import '../services/recurring_log_pattern_service.dart';
import '../services/recurring_log_preferences.dart';
import '../services/import_duplicate_detector.dart';
import '../services/import_service.dart';
import '../services/backup_service.dart';
import '../services/follow_up_recommendation_service.dart';
import 'contact_details_page.dart';
import 'import_duplicate_review_page.dart';
import 'prayer_diary_page.dart';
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
class PrayerInsightsEmptyState extends StatelessWidget {
  const PrayerInsightsEmptyState({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Text(
      'Log prayer requests from a contact to receive reminders and celebrate answered prayers here.',
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.outline,
      ),
    );
  }
}

class _HomePageState extends State<HomePage>
    with
        WidgetsBindingObserver,
        TickerProviderStateMixin,
        AutomaticKeepAliveClientMixin {
  final DBHelper _dbHelper = DBHelper();
  final FollowUpRecommendationService _recommendationService =
      FollowUpRecommendationService();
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
  // Name-only contacts under review; null when the list isn't limited to them.
  Set<String>? _nameOnlyIds;
  Map<PrayerRequestStatus, int> _prayerCounts = {
    for (final status in PrayerRequestStatus.values) status: 0,
  };
  List<FollowUpRecommendation> _recommendations = [];
  List<ReadyToLogSuggestion> _readyToLogItemsCache = [];
  PendingRoutine? _pendingRoutine;
  final RecurringLogPatternService _recurringLogService =
      const RecurringLogPatternService();
  final RecurringLogPreferenceStore _recurringLogStore =
      RecurringLogPreferenceStore();
  final TimeTrackerSyncService _timeTrackerSyncService =
      TimeTrackerSyncService();
  bool _isRefreshingRecommendations = false;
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
      debugPrint('Time tracking title backfill skipped: $e');
    }
  }

  Future<void> _checkTimeTrackerUpdates() async {
    await _timeTrackerSyncService.refreshStagedCandidates(contacts: _contacts);
    if (_timeTrackerSyncService.hasStagedCandidates) {
      _showTimeTrackerStagingSheet();
      return;
    }

    try {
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
    if (!mounted || _timeTrackerSyncService.stagingQueue.isEmpty) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => TimeTrackerStagingSheet(
        candidates: _timeTrackerSyncService.stagingQueue,
        contacts: _contacts,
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
              'Imported ${confirmed.length} interactions',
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
          _loadPrayerInsights(),
          _loadRecommendations(),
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

  Future<void> _loadRecommendations({bool forceRefresh = false}) async {
    if (forceRefresh) {
      setState(() => _isRefreshingRecommendations = true);
    }
    try {
      final recommendations = await _recommendationService.getRecommendations(
        forceRefresh: forceRefresh,
      );
      if (mounted) {
        setState(() {
          _recommendations = recommendations;
        });
      }
    } finally {
      if (mounted && forceRefresh) {
        setState(() => _isRefreshingRecommendations = false);
      }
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

    // Fire-and-forget: sync pass + optional async AI enrichment.
    unawaited(_rebuildReadyToLogItems());
  }

  Future<void> _loadPrayerInsights() async {
    try {
      final counts = await _dbHelper.getPrayerRequestCounts();
      if (!mounted) return;
      setState(() {
        _prayerCounts = {
          for (final status in PrayerRequestStatus.values)
            status: counts[status] ?? 0,
        };
      });
    } catch (e) {
      debugPrint('Failed to load prayer request counts: $e');
    }
  }

  Future<List<Contact>> _applyFilters(List<Contact> source) async {
    final query = _searchController.text.trim();
    final nameOnlyIds = _nameOnlyIds;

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

    if (nameOnlyIds != null) {
      return baseList.where((c) => nameOnlyIds.contains(c.id)).toList();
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

  Future<void> _rebuildReadyToLogItems() async {
    if (_contacts.isEmpty) {
      if (mounted) {
        setState(() {
          _readyToLogItemsCache = const [];
          _pendingRoutine = null;
        });
      }
      return;
    }

    final preferences = await _recurringLogStore.load();
    final result = _recurringLogService.buildDueSuggestions(
      contacts: _contacts,
      now: DateTime.now(),
      preferences: preferences,
    );
    if (mounted == false) return;

    setState(() {
      _readyToLogItemsCache = result.suggestions;
      _pendingRoutine = result.pendingConfirmations.isEmpty
          ? null
          : result.pendingConfirmations.first;
    });
  }

  Future<void> _confirmRoutine(PendingRoutine pending) async {
    final preferences = await _recurringLogStore.load();
    final updated = preferences.withPreference(
      pending.pattern.key,
      preferences.preferenceFor(pending.pattern.key).copyWith(confirmed: true),
    );
    await _recurringLogStore.save(updated);
    await _rebuildReadyToLogItems();
  }

  Future<void> _snoozePattern(String key) async {
    final preferences = await _recurringLogStore.load();
    final until = dateOnly(DateTime.now()).add(const Duration(days: 1));
    final updated = preferences.withPreference(
      key,
      preferences.preferenceFor(key).copyWith(snoozedUntil: until),
    );
    await _recurringLogStore.save(updated);
    await _rebuildReadyToLogItems();
  }

  Future<void> _stopPattern(String key) async {
    final preferences = await _recurringLogStore.load();
    final updated = preferences.withPreference(
      key,
      preferences.preferenceFor(key).copyWith(suppressed: true),
    );
    await _recurringLogStore.save(updated);
    await _rebuildReadyToLogItems();
  }

  Widget _buildTimeTrackerCard() {
    final count = _timeTrackerSyncService.stagingQueue.length;
    if (count == 0) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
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

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: colorScheme.dangerTint2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.dangerBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        label: '${data.alertTitle}. ${data.alertSub}',
        child: InkWell(
          onTap: _openReview,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: colorScheme.error,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.alertTitle,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        data.alertSub,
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
                    color: colorScheme.error,
                  ),
                ),
              ],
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

  Widget _buildReadyToLogCard() {
    final items = _readyToLogItemsCache
        .where(
          (item) =>
              item.pill != null || item.pattern.usesScripturePayload == false,
        )
        .toList();
    final pending = _pendingRoutine;
    if (items.isEmpty && pending == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final primaryColor = theme.colorScheme.primary;
    final greenTint = primaryColor.withValues(alpha: 0.12);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: primaryColor, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 11),
            child: Row(
              children: [
                Icon(Icons.history_rounded, size: 18, color: primaryColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Ready to log',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16.5,
                      letterSpacing: -0.16,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                if (items.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: greenTint,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${items.length}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: primaryColor,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (pending != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Routine detected',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${pending.pattern.displayActivity} · '
                      '${pending.pattern.cadence.description}',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: theme.colorScheme.secondaryText,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => _snoozePattern(pending.pattern.key),
                          child: const Text('Not now'),
                        ),
                        TextButton(
                          onPressed: () => _stopPattern(pending.pattern.key),
                          child: const Text('Stop'),
                        ),
                        const Spacer(),
                        FilledButton(
                          onPressed: () => _confirmRoutine(pending),
                          child: const Text('Confirm'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Column(
              children: [
                for (int i = 0; i < items.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: theme.colorScheme.hairline,
                    ),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _openLogInteractionForItem(items[i]),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          ContactAvatar(contact: items[i].contact, radius: 21),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  items[i].pattern.displayActivity,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15.5,
                                    color: theme.colorScheme.onSurface,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${items[i].contact.displayName} · '
                                  '${items[i].latestInteraction.durationMinutes ?? 0} min',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: theme.colorScheme.outline,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: greenTint,
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              items[i].pill ??
                                  (items[i].isOverdue ? 'Overdue' : 'Due'),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: primaryColor,
                              ),
                            ),
                          ),
                          PopupMenuButton<String>(
                            tooltip: 'Routine options',
                            onSelected: (value) {
                              if (value == 'snooze') {
                                _snoozePattern(items[i].pattern.key);
                              } else if (value == 'stop') {
                                _stopPattern(items[i].pattern.key);
                              }
                            },
                            itemBuilder: (context) => const [
                              PopupMenuItem(
                                value: 'snooze',
                                child: Text('Not today'),
                              ),
                              PopupMenuItem(
                                value: 'stop',
                                child: Text('Stop suggesting'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrayerInsightsCard() {
    final pendingCount = _prayerCounts[PrayerRequestStatus.pending] ?? 0;
    final answeredCount = _prayerCounts[PrayerRequestStatus.answered] ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Prayer insights',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: Theme.of(context).colorScheme.onSurface,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: InkWell(
                  onTap: () {
                    Navigator.of(context)
                        .push(
                          MaterialPageRoute(
                            builder: (_) =>
                                const PrayerDiaryPage(initialFilter: 'Pending'),
                          ),
                        )
                        .then((_) => _fetchContacts(forceRefresh: true));
                  },
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'NEEDS PRAYER',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.48, // 12 * 0.04em
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          pendingCount.toString(),
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: Theme.of(context).colorScheme.onSurface,
                            height: 1.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: InkWell(
                  onTap: () {
                    Navigator.of(context)
                        .push(
                          MaterialPageRoute(
                            builder: (_) => const PrayerDiaryPage(
                              initialFilter: 'Answered',
                            ),
                          ),
                        )
                        .then((_) => _fetchContacts(forceRefresh: true));
                  },
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'ANSWERED',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.48, // 12 * 0.04em
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          answeredCount.toString(),
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: Theme.of(context).colorScheme.onSurface,
                            height: 1.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRecommendationsCard() {
    if (_recommendations.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final topRecommendations = _recommendations.take(5).toList();

    return Material(
      // This card is always a near-black surface in both themes (matching
      // the design's fixed `--ai-card` token), so its contents intentionally
      // use fixed light-on-dark colors rather than theme-reactive ones.
      color: theme.colorScheme.aiCardBg,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(
          iconTheme: const IconThemeData(color: Color(0xFFEEF2EF)),
          textTheme: theme.textTheme.apply(
            bodyColor: const Color(0xFFFFFFFF),
            displayColor: const Color(0xFFFFFFFF),
          ),
          listTileTheme: ListTileThemeData(
            titleTextStyle: theme.textTheme.titleSmall?.copyWith(
              color: const Color(0xFFFFFFFF),
              fontWeight: FontWeight.w600,
            ),
            subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
            iconColor: const Color(0xFFEEF2EF),
          ),
        ),
        child: Builder(
          builder: (cardContext) {
            final cardTheme = Theme.of(cardContext);
            return Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.auto_awesome,
                        size: 20,
                        color: Color(0xFF5FE0A0),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Follow-up suggestions',
                          style: cardTheme.textTheme.titleMedium?.copyWith(
                            color: const Color(0xFFFFFFFF),
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (_isRefreshingRecommendations)
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        IconButton(
                          icon: const Icon(Icons.refresh, size: 20),
                          onPressed: () =>
                              _loadRecommendations(forceRefresh: true),
                          tooltip: 'Refresh suggestions',
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_isRefreshingRecommendations)
                    SkeletonLoader(
                      child: RecommendationRowsSkeleton(
                        itemCount: topRecommendations.length.clamp(1, 5),
                      ),
                    )
                  else
                    Column(
                      children: topRecommendations.map((rec) {
                        Color tagBg;
                        Color tagBorder;
                        Color tagText;
                        String priorityLabel;

                        switch (rec.priority) {
                          case RecommendationPriority.critical:
                            tagBg = const Color(0x33FF8C7A);
                            tagBorder = const Color(0xFFFF8C7A);
                            tagText = const Color(0xFFFF8C7A);
                            priorityLabel = 'CRITICAL';
                            break;
                          case RecommendationPriority.high:
                            tagBg = const Color(0x335FE0A0);
                            tagBorder = const Color(0xFF5FE0A0);
                            tagText = const Color(0xFF5FE0A0);
                            priorityLabel = 'HIGH';
                            break;
                          case RecommendationPriority.medium:
                            tagBg = const Color(0x22EEF2EF);
                            tagBorder = const Color(0x55EEF2EF);
                            tagText = const Color(0xFFEEF2EF);
                            priorityLabel = 'MEDIUM';
                            break;
                          case RecommendationPriority.low:
                            tagBg = const Color(0x229EABA3);
                            tagBorder = const Color(0x449EABA3);
                            tagText = const Color(0xFF9EABA3);
                            priorityLabel = 'LOW';
                            break;
                        }

                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: const Color(0x0EFFFFFF),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0x1AFFFFFF)),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _navigateToContactDetails(rec.contact),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  ContactAvatar(
                                    contact: rec.contact,
                                    radius: 20,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                rec.contact.displayName,
                                                style: const TextStyle(
                                                  color: Color(0xFFFFFFFF),
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 14,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: tagBg,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            4),
                                                    border: Border.all(
                                                      color: tagBorder,
                                                      width: 0.8,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    priorityLabel,
                                                    style: TextStyle(
                                                      fontSize: 9,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: tagText,
                                                      letterSpacing: 0.5,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          rec.reason,
                                          style: const TextStyle(
                                            color: Color(0xFFB0BEC5),
                                            fontSize: 12,
                                            height: 1.3,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(16),
                                      onTap: () =>
                                          _openLogInteractionForContact(
                                        rec.contact,
                                      ),
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minWidth: 48,
                                          minHeight: 48,
                                        ),
                                        child: Center(
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0x245FE0A0),
                                              borderRadius:
                                                  BorderRadius.circular(
                                                16,
                                              ),
                                              border: Border.all(
                                                color: const Color(0x805FE0A0),
                                                width: 1,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: const [
                                                Icon(
                                                  Icons.add,
                                                  size: 14,
                                                  color: Color(0xFF5FE0A0),
                                                ),
                                                SizedBox(width: 2),
                                                Text(
                                                  'Log',
                                                  style: TextStyle(
                                                    color: Color(0xFF5FE0A0),
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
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
      CrispToast.show(context, 'Failed to restore contacts: $e');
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
      CrispToast.show(context, 'Failed to delete contact: $error');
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
    final wasReviewing = _nameOnlyIds != null;
    setState(() {
      _isBulkSelectMode = false;
      _selectedContactIds.clear();
      _nameOnlyIds = null;
    });
    if (wasReviewing) _filterContacts();
  }

  /// Limits the list to name-only contacts and selects them all, so they can
  /// be looked through before a bulk action.
  Future<void> _reviewNameOnlyContacts() async {
    final ids = await _dbHelper.getNameOnlyContactIds();
    if (!mounted) return;
    if (ids.isEmpty) {
      CrispToast.show(context, 'No contacts with only a name.');
      return;
    }

    _nameOnlyIds = ids;
    _searchController.clear();
    await _filterContacts();
    if (!mounted) return;
    setState(() {
      _isBulkSelectMode = true;
      _selectedContactIds
        ..clear()
        ..addAll(_filteredContacts.map((c) => c.id));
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
      CrispToast.show(context, 'Failed to delete contacts: $error');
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
        CrispToast.show(context, 'Failed to restore contacts: $error');
      }
    }
    ContactService().invalidateContacts();
    await _fetchContacts(forceRefresh: true);
  }

  Future<void> _openLogInteractionForItem(ReadyToLogSuggestion item) async {
    final last = item.latestInteraction;
    final regular = item.pattern.identity.participantIds;
    final prefill = Interaction(
      summary: last.summary,
      medium: last.medium,
      durationMinutes: last.durationMinutes,
      location: last.location,
      notes: item.prefillNotes,
      occurredAt: DateTime.now(),
      participantIds: regular.isEmpty ? [item.contact.id] : regular,
    );
    await _openLogInteractionForContact(item.contact, customPrefill: prefill);
  }

  Future<void> _openLogInteractionForContact(
    Contact contact, {
    Interaction? customPrefill,
  }) async {
    AnimationController? controller;
    if (mounted) {
      controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 400),
        reverseDuration: const Duration(milliseconds: 300),
      );
    }

    Interaction? initial = customPrefill;
    if (initial == null && contact.interactions.isNotEmpty) {
      final last = contact.interactions.first;
      initial = Interaction(
        summary: last.summary,
        medium: last.medium,
        durationMinutes: last.durationMinutes,
        location: last.location,
        occurredAt: DateTime.now(),
        participantIds: last.participantIds.contains(contact.id)
            ? last.participantIds
            : [contact.id, ...last.participantIds],
      );
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      transitionAnimationController: controller,
      builder: (context) => LogInteractionSheet(
        contact: contact,
        existingInteractions: contact.interactions,
        availableContacts: _contacts,
        initialInteraction: initial,
        onInteractionsUpdated: (_) {
          _fetchContacts(forceRefresh: true);
          _loadRecommendations(forceRefresh: true);
        },
      ),
    );

    if (mounted) {
      _fetchContacts(forceRefresh: true);
      _loadRecommendations(forceRefresh: true);
    }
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

  Widget _buildHeaderButton({
    required IconData icon,
    required VoidCallback onTap,
    required Color backgroundColor,
    required Color iconColor,
    required String tooltip,
    required double containerSize,
    required double iconSize,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: 48,
              minHeight: 48,
            ),
            child: Center(
              child: Container(
                width: containerSize,
                height: containerSize,
                decoration: BoxDecoration(
                  color: backgroundColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: iconSize, color: iconColor),
              ),
            ),
          ),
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
    final double screenWidth = MediaQuery.of(context).size.width;
    final bool isSmallScreen = screenWidth < 390;

    final double buttonSize = isSmallScreen ? 36.0 : 42.0;
    final double buttonIconSize = isSmallScreen ? 20.0 : 23.0;
    final double buttonSpacing = isSmallScreen ? 4.0 : 6.0;
    final double titleSize = isSmallScreen ? 26.0 : 34.0;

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
          : AppBar(
              title: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'Contacts',
                  style: TextStyle(
                    fontSize: titleSize,
                    fontWeight: FontWeight.w800,
                    color: Theme.of(context).colorScheme.onSurface,
                    letterSpacing: -0.6,
                  ),
                ),
              ),
              titleSpacing: 22,
              centerTitle: false,
              elevation: 0,
              backgroundColor: Colors.transparent,
              toolbarHeight: 64,
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 18),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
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
                            case _HomeMenuAction.nameOnly:
                              _reviewNameOnlyContacts();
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
                          PopupMenuItem(
                            value: _HomeMenuAction.nameOnly,
                            child: Row(
                              children: [
                                Icon(Icons.person_outline_rounded, size: 20),
                                SizedBox(width: 12),
                                Flexible(child: Text('Name-only contacts')),
                              ],
                            ),
                          ),
                        ],
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: Center(
                            child: Container(
                              width: buttonSize,
                              height: buttonSize,
                              decoration: BoxDecoration(
                                color:
                                    Theme.of(context).colorScheme.surfaceTint,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                Icons.more_horiz_rounded,
                                size: buttonIconSize,
                                color: Theme.of(context).colorScheme.iconColor,
                              ),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: buttonSpacing),
                      _buildHeaderButton(
                        icon: Icons.add_rounded,
                        onTap: _openAddContact,
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        iconColor: Theme.of(context).colorScheme.onPrimary,
                        tooltip: 'Add contact',
                        containerSize: buttonSize,
                        iconSize: buttonIconSize,
                      ),
                    ],
                  ),
                ),
              ],
            ),
      body: AnimatedSwitcher(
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
                        padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
                        child: TextField(
                          controller: _searchController,
                          focusNode: _searchFocusNode,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Search contacts…',
                            hintStyle: TextStyle(
                              color: Theme.of(context).colorScheme.outline,
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                            prefixIcon: Padding(
                              padding: const EdgeInsets.only(
                                left: 15,
                                right: 11,
                              ),
                              child: Icon(
                                Icons.search,
                                color: Theme.of(context).colorScheme.outline,
                                size: 19,
                              ),
                            ),
                            prefixIconConstraints: const BoxConstraints(
                              minWidth: 45,
                              minHeight: 19,
                            ),
                            suffixIcon: _searchController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 18),
                                    color:
                                        Theme.of(context).colorScheme.outline,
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
                              vertical: 13,
                              horizontal: 15,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (isShowingSuggestions)
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        sliver: SliverToBoxAdapter(child: searchSuggestions),
                      )
                    else ...[
                      if (_nameOnlyIds != null)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
                          sliver: SliverToBoxAdapter(
                            child: Text(
                              'These contacts have nothing recorded besides a '
                              'name and location. Untick anyone you want to '
                              'keep.',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(
                                    color:
                                        Theme.of(context).colorScheme.outline,
                                  ),
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _buildTimeTrackerCard(),
                                _buildReviewAlertCard(),
                                _buildReadyToLogCard(),
                                const SizedBox(height: 16),
                                _buildRecommendationsCard(),
                                const SizedBox(height: 16),
                                _buildPrayerInsightsCard(),
                                const SizedBox(height: 16),
                              ],
                            ),
                          ),
                        ),
                      if (groupedEntries.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate((
                              context,
                              index,
                            ) {
                              final entry = groupedEntries[index];
                              final location = entry.key;
                              final contactsInLocation = entry.value;
                              // Every group starts open during a name-only
                              // review, without touching the saved state.
                              final isReviewing = _nameOnlyIds != null;
                              final isExpanded = isReviewing ||
                                  _expandedLocations.contains(location);

                              return Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: SmoothExpansionTile(
                                  key: PageStorageKey<String>(
                                    isReviewing
                                        ? 'name-only:$location'
                                        : location,
                                  ),
                                  tilePadding: EdgeInsets.zero,
                                  title: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          location,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 17,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurface,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .surfaceContainerLow,
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                        ),
                                        child: Text(
                                          '${contactsInLocation.length}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .outline,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  childrenPadding: const EdgeInsets.only(
                                    top: 8,
                                  ),
                                  initiallyExpanded: isExpanded,
                                  duration: const Duration(milliseconds: 400),
                                  reverseDuration: const Duration(
                                    milliseconds: 600,
                                  ),
                                  curve: Curves.fastOutSlowIn,
                                  onExpansionChanged: (isExpanded) {
                                    if (isReviewing) return;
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
                                      : (contactsInLocation.length > 5
                                          ? 5
                                          : contactsInLocation.length),
                                  itemBuilder: (context, index) {
                                    final contact = contactsInLocation[index];
                                    final match = _activeMatches[contact.id];
                                    return Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: PeopleCard(
                                        key: contact.id == _anchorContactId
                                            ? _anchorKey
                                            : null,
                                        contact: contact,
                                        onTap: _isBulkSelectMode
                                            ? () {
                                                setState(() {
                                                  if (_selectedContactIds
                                                      .contains(contact.id)) {
                                                    _selectedContactIds.remove(
                                                      contact.id,
                                                    );
                                                  } else {
                                                    _selectedContactIds.add(
                                                      contact.id,
                                                    );
                                                  }
                                                });
                                              }
                                            : () => _navigateToContactDetails(
                                                  contact,
                                                ),
                                        onLongPress: () {
                                          if (!_isBulkSelectMode) {
                                            setState(() {
                                              _isBulkSelectMode = true;
                                              _selectedContactIds.add(
                                                contact.id,
                                              );
                                            });
                                          }
                                        },
                                        trailing: _isBulkSelectMode
                                            ? Checkbox(
                                                value: _selectedContactIds
                                                    .contains(contact.id),
                                                onChanged: (bool? checked) {
                                                  setState(() {
                                                    if (checked == true) {
                                                      _selectedContactIds.add(
                                                        contact.id,
                                                      );
                                                    } else {
                                                      _selectedContactIds
                                                          .remove(contact.id);
                                                    }
                                                  });
                                                },
                                                activeColor: Theme.of(context)
                                                    .colorScheme
                                                    .primary,
                                              )
                                            : null,
                                        highlightLabel: match?.matchDescription,
                                        highlightText: match?.snippet,
                                      ),
                                    );
                                  },
                                ),
                              );
                            }, childCount: groupedEntries.length),
                          ),
                        )
                      else
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 48),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.person_off_outlined,
                                    size: 48,
                                    color:
                                        Theme.of(context).colorScheme.outline,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'No contacts found',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyLarge
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .outline,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                    const SliverToBoxAdapter(child: SizedBox(height: 80)),
                  ],
                ),
              ),
      ),
    );
  }
}

enum _HomeMenuAction { backup, export, nameOnly }

String _contactCount(int count) =>
    count == 1 ? '1 contact' : '$count contacts';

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
