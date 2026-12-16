import 'package:flutter/material.dart';

import '../db/db_helper.dart';
import '../main.dart'; // To access CrispColorScheme extension on ColorScheme
import '../models/contact.dart';
import '../models/prayer_request.dart';
import '../widgets/crisp_toast.dart';
import '../widgets/log_prayer_request_sheet.dart';
import '../widgets/prayer_diary_card.dart';
import '../widgets/skeleton_loader.dart';
import 'prayer_request_details_page.dart';

/// Displays every prayer request with its prayer record and quick actions.
class PrayerDiaryPage extends StatefulWidget {
  /// Initial tab: 'All', 'Pending' (or 'Praying'), 'Answered' or 'Archived'.
  final String initialFilter;
  const PrayerDiaryPage({super.key, this.initialFilter = 'All'});

  @override
  State<PrayerDiaryPage> createState() => _PrayerDiaryPageState();
}

class _PrayerDiaryPageState extends State<PrayerDiaryPage> {
  final DBHelper _dbHelper = DBHelper();
  final Map<String, Contact> _contactLookup = {};
  List<Contact> _contacts = [];
  List<PrayerRequest> _requests = [];
  Map<int, List<DateTime>> _prayedDates = {};
  bool _isLoading = false;

  /// Selected tab; null means All.
  PrayerRequestStatus? _filter;

  static const _tabs = <(String, PrayerRequestStatus?)>[
    ('All', null),
    ('Praying', PrayerRequestStatus.pending),
    ('Answered', PrayerRequestStatus.answered),
    ('Archived', PrayerRequestStatus.archived),
  ];

  @override
  void initState() {
    super.initState();
    _filter = switch (widget.initialFilter) {
      'Pending' || 'Praying' => PrayerRequestStatus.pending,
      'Answered' => PrayerRequestStatus.answered,
      'Archived' => PrayerRequestStatus.archived,
      _ => null,
    };
    _loadRequests();
  }

  Future<void> _loadRequests() async {
    setState(() {
      _isLoading = true;
    });

    try {
      final results = await Future.wait([
        _dbHelper.getPrayerRequests(),
        _dbHelper.getContacts(),
      ]);

      if (!mounted) {
        return;
      }

      final requests = results[0] as List<PrayerRequest>;
      _sortRequests(requests);
      final prayedDates = await _loadPrayedDates(requests);

      if (!mounted) {
        return;
      }

      final contacts = List<Contact>.from(results[1] as List<Contact>)
        ..sort(
          (a, b) =>
              a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()),
        );

      setState(() {
        _requests = requests;
        _prayedDates = prayedDates;
        _contacts = contacts;
        _contactLookup
          ..clear()
          ..addEntries(
            contacts.map((contact) => MapEntry(contact.id, contact)),
          );
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  /// The prayer record decorates the list, so a failure here leaves the
  /// requests visible with an empty record rather than blanking the page.
  Future<Map<int, List<DateTime>>> _loadPrayedDates(
    List<PrayerRequest> requests,
  ) async {
    try {
      return await _dbHelper.prayerRequestDao.getPrayedDates(
        requests.map((r) => r.id).whereType<int>().toList(),
      );
    } catch (error) {
      debugPrint('Failed to load prayed dates: $error');
      return {};
    }
  }

  Future<void> _openLogPrayerRequestSheet() async {
    bool didSave = false;
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        return LogPrayerRequestSheet(
          availableContacts: List<Contact>.from(_contacts),
          onSaved: (_) {
            didSave = true;
          },
        );
      },
    );

    if (!mounted || !didSave) {
      return;
    }

    await _loadRequests();

    if (!mounted) {
      return;
    }

    final message = result == 'updated'
        ? 'Prayer request updated.'
        : 'Prayer request added.';
    CrispToast.show(context, message);
  }

  Future<void> _openPrayerRequestDetails(PrayerRequest request) async {
    final participants = request.participantIds
        .map((id) => _contactLookup[id])
        .whereType<Contact>()
        .toList();

    final didUpdate = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => PrayerRequestDetailsPage(
          request: request,
          initialContacts: participants,
        ),
      ),
    );

    if (!mounted) return;

    if (didUpdate == true) {
      await _loadRequests();
    }
  }

  Future<void> _togglePrayed(PrayerRequest request) async {
    final id = request.id;
    if (id == null) return;
    final now = DateTime.now();
    try {
      final logged = await _dbHelper.prayerRequestDao.togglePrayedToday(
        id,
        now: now,
      );
      if (!mounted) return;
      setState(() {
        final dates = (_prayedDates[id] ?? const <DateTime>[])
            .where(
              (d) =>
                  d.year != now.year ||
                  d.month != now.month ||
                  d.day != now.day,
            )
            .toList();
        if (logged) dates.add(now);
        _prayedDates = {..._prayedDates, id: dates};
      });
    } catch (error) {
      if (!mounted) return;
      debugPrint('Failed to update prayer record for $id: $error');
      CrispToast.show(
        context,
        'Could not update the prayer record. Tap Pray to try again.',
      );
    }
  }

  Future<void> _updateReflectionNote(
    PrayerRequest request,
    String? note,
  ) async {
    final id = request.id;
    if (id == null) return;
    try {
      await _dbHelper.prayerRequestDao.updateReflectionNotes(id, note);
      if (!mounted) return;
      CrispToast.show(context, 'Note saved.');
      await _loadRequests();
    } catch (error) {
      if (!mounted) return;
      debugPrint('Failed to update prayer note for $id: $error');
      CrispToast.show(
        context,
        'Could not save the note. Please try again.',
      );
    }
  }

  Future<void> _setStatus(
    PrayerRequest request,
    PrayerRequestStatus status,
    String? comment,
  ) async {
    final id = request.id;
    if (id == null) return;
    try {
      await _dbHelper.prayerRequestDao.setStatus(id, status, comment: comment);
      if (!mounted) return;
      CrispToast.show(context, _statusChangeMessage(status));
      await _loadRequests();
    } catch (error) {
      if (!mounted) return;
      debugPrint('Failed to update prayer request $id: $error');
      CrispToast.show(
        context,
        'Could not update this prayer. Please try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: colorScheme.surfaceTint,
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 16,
        title: const Text('Prayer diary'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: IconButton.filled(
              tooltip: 'Log prayer request',
              onPressed: _openLogPrayerRequestSheet,
              style: IconButton.styleFrom(
                backgroundColor: colorScheme.primary,
                foregroundColor: colorScheme.onPrimary,
                fixedSize: const Size(44, 44),
              ),
              icon: const Icon(Icons.add, size: 20),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(onRefresh: _loadRequests, child: _buildBody()),
    );
  }

  Widget _buildBody() {
    final loadingFirstPage = _isLoading && _requests.isEmpty;

    return Column(
      children: [
        _buildTabs(loading: loadingFirstPage),
        Expanded(
          child: loadingFirstPage
              ? _buildLoadingState()
              : _requests.isEmpty
                  ? _buildEmptyState()
                  : _buildPrayerList(),
        ),
      ],
    );
  }

  Widget _buildTabs({required bool loading}) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(bottom: BorderSide(color: colorScheme.cardBorder)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < _tabs.length; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              _buildTab(
                _tabs[i].$1,
                _tabs[i].$2,
                colorScheme,
                loading: loading,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTab(
    String label,
    PrayerRequestStatus? status,
    ColorScheme colorScheme, {
    required bool loading,
  }) {
    final selected = _filter == status;
    final count = status == null
        ? _requests.length
        : _requests.where((r) => r.status == status).length;
    final labelStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w700,
      color: selected ? colorScheme.onSurface : colorScheme.secondaryText,
    );
    final countStyle = TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w700,
      color: selected ? colorScheme.primary : colorScheme.secondaryText,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final countLabel =
        loading ? 'loading' : '$count ${count == 1 ? 'request' : 'requests'}';

    return Semantics(
      label: '$label, $countLabel',
      selected: selected,
      button: true,
      excludeSemantics: true,
      child: Material(
        color: selected ? colorScheme.surface : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: selected
              ? BorderSide(color: colorScheme.cardBorder)
              : BorderSide.none,
        ),
        child: InkWell(
          onTap: () => setState(() => _filter = status),
          borderRadius: BorderRadius.circular(9),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: labelStyle),
                  const SizedBox(width: 5),
                  Text(loading ? '—' : '$count', style: countStyle),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingState() {
    return SkeletonLoader(
      duration: const Duration(seconds: 6),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        children: const [
          _PrayerDiaryCardSkeleton(),
          SizedBox(height: 10),
          _PrayerDiaryCardSkeleton(),
          SizedBox(height: 10),
          _PrayerDiaryCardSkeleton(),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    final theme = Theme.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      children: [
        Icon(
          Icons.self_improvement_outlined,
          size: 56,
          color: theme.colorScheme.outline,
        ),
        const SizedBox(height: 16),
        Text(
          'No prayers yet',
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
            color: theme.colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Keep a record of your prayers and celebrate how they are answered.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.secondaryText,
          ),
        ),
        const SizedBox(height: 20),
        Center(
          child: FilledButton.icon(
            onPressed: _openLogPrayerRequestSheet,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Log prayer request'),
          ),
        ),
      ],
    );
  }

  Widget _buildFilteredEmptyState() {
    final theme = Theme.of(context);
    final label = switch (_filter) {
      PrayerRequestStatus.answered => 'answered',
      PrayerRequestStatus.archived => 'archived',
      PrayerRequestStatus.pending => 'active',
      null => '',
    };
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      children: [
        Text(
          label.isEmpty
              ? 'No prayers in this view yet.'
              : 'No $label prayers yet.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => setState(() => _filter = null),
          child: const Text('Show all prayers'),
        ),
      ],
    );
  }

  Widget _buildPrayerList() {
    final filtered = _filter == null
        ? _requests
        : _requests.where((r) => r.status == _filter).toList();

    if (filtered.isEmpty) {
      return _buildFilteredEmptyState();
    }

    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      itemCount: filtered.length,
      itemBuilder: (context, index) {
        final request = filtered[index];
        return PrayerDiaryCard(
          key: ValueKey(request.id ?? request.syncId),
          request: request,
          names: _namesFor(request),
          initials: _initialsFor(request),
          prayedDates: _prayedDates[request.id] ?? const [],
          onOpen: () => _openPrayerRequestDetails(request),
          onTogglePrayed: () => _togglePrayed(request),
          onSetStatus: (status, comment) =>
              _setStatus(request, status, comment),
          onEditNote: (note) => _updateReflectionNote(request, note),
        );
      },
    );
  }

  void _sortRequests(List<PrayerRequest> requests) {
    requests.sort((a, b) {
      // Group 1: Pending (comes first)
      // Group 2: Answered and Archived (comes after)
      final aIsPending = a.status == PrayerRequestStatus.pending;
      final bIsPending = b.status == PrayerRequestStatus.pending;

      if (aIsPending && !bIsPending) return -1;
      if (!aIsPending && bIsPending) return 1;

      // Within groups, sort by date descending
      final aDate = a.answeredAt ?? a.requestedAt;
      final bDate = b.answeredAt ?? b.requestedAt;
      return bDate.compareTo(aDate);
    });
  }

  String _statusChangeMessage(PrayerRequestStatus status) {
    switch (status) {
      case PrayerRequestStatus.pending:
        return 'Prayer request reopened.';
      case PrayerRequestStatus.answered:
        return 'Prayer request marked as answered.';
      case PrayerRequestStatus.archived:
        return 'Prayer request archived.';
    }
  }

  String _namesFor(PrayerRequest request) {
    if (request.participantIds.isEmpty) {
      // A general prayer is not attached to any contact.
      return 'General prayer';
    }
    final names = request.participantIds
        .map(_displayNameForContact)
        .whereType<String>()
        .join(', ');
    return names.isEmpty ? 'Unknown contact' : names;
  }

  String _initialsFor(PrayerRequest request) {
    for (final id in request.participantIds) {
      final contact = _contactLookup[id];
      if (contact != null) return contact.initials;
    }
    return '?';
  }

  String? _displayNameForContact(String contactId) {
    final contact = _contactLookup[contactId];
    if (contact == null) {
      return null;
    }

    if (contact.fullName.isNotEmpty) {
      return contact.fullName;
    }

    final nickname = contact.nickname ?? '';
    return nickname.isNotEmpty ? nickname : null;
  }
}

class _PrayerDiaryCardSkeleton extends StatelessWidget {
  const _PrayerDiaryCardSkeleton();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              SkeletonBox(width: 38, height: 38, shape: BoxShape.circle),
              SizedBox(width: 12),
              Expanded(child: SkeletonBox(width: 128, height: 14)),
              SizedBox(width: 8),
              SkeletonBox(width: 54, height: 20),
            ],
          ),
          const SizedBox(height: 12),
          const SkeletonBox(width: double.infinity, height: 13),
          const SizedBox(height: 6),
          const SkeletonBox(width: 220, height: 13),
          const SizedBox(height: 10),
          const SkeletonBox(width: 112, height: 10),
          const SizedBox(height: 12),
          const SkeletonBox(
            width: double.infinity,
            height: 36,
            borderRadius: BorderRadius.all(Radius.circular(10)),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(
                child: SkeletonBox(
                  height: 42,
                  borderRadius: BorderRadius.all(Radius.circular(11)),
                ),
              ),
              const SizedBox(width: 6),
              const SkeletonBox(
                width: 42,
                height: 42,
                borderRadius: BorderRadius.all(Radius.circular(11)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
