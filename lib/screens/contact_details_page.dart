import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db/db_helper.dart';
import '../main.dart' show CrispColorScheme;
import '../models/contact.dart';
import '../models/contact_stage.dart';
import '../models/interaction.dart';
import '../services/backup_service.dart';
import '../services/contact_service.dart';
import '../services/contact_stage_service.dart';
import '../services/reminder_coordinator.dart';
import '../widgets/contact_details_skeleton.dart';
import '../widgets/contact_avatar.dart';
import '../widgets/crisp_toast.dart';
import '../widgets/log_interaction_sheet.dart';
import '../widgets/hide_on_scroll_scaffold.dart';

// Optimization: Cached DateFormats to avoid expensive parsing during scroll/build loops.
final _cardDateFormatter = DateFormat.yMMMd().add_jm();
final _cardFollowUpFormatter = DateFormat.MMMd().add_jm();
final _tileDateFormatter = DateFormat.MMMd();
final _tilePastYearFormatter = DateFormat.yMMMd();

const Map<String, String> _mediumLabels = {
  'in_person': 'In-person',
  'call': 'Call',
  'message': 'Message',
  'online': 'Online meeting',
  'other': 'Other',
};

/// Renders one bordered, flat participant chip per id — shared between
/// [ContactDetailsPage] and [InteractionDetailPage] so both screens show
/// the same styling for interaction participants.
List<Widget> _buildParticipantChips(
  BuildContext context,
  Iterable<String> participantIds,
  Map<String, Contact> contactLookup,
) {
  final theme = Theme.of(context);
  return participantIds.toSet().map((participantId) {
    final contact = contactLookup[participantId];
    final name = contact?.fullName.isNotEmpty == true
        ? contact!.fullName
        : (contact?.nickname?.isNotEmpty == true
            ? contact!.nickname!
            : participantId);
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';

    return Chip(
      avatar: contact != null
          ? ContactAvatar(contact: contact, radius: 12)
          : CircleAvatar(
              backgroundColor: theme.colorScheme.primaryContainer,
              foregroundColor: theme.colorScheme.onPrimaryContainer,
              child: Text(initial, style: const TextStyle(fontSize: 12)),
            ),
      label: Text(name),
      labelStyle: theme.textTheme.labelMedium,
      visualDensity: VisualDensity.compact,
      side: BorderSide(color: theme.colorScheme.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
  }).toList();
}

class ContactDetailsPage extends StatefulWidget {
  final Contact contact;
  final Future<void> Function() onDelete;

  ContactDetailsPage({
    super.key,
    required this.contact,
    required this.onDelete,
    ContactService? contactService,
    DBHelper? dbHelper,
  })  : _contactService = contactService ?? ContactService(),
        _dbHelper = dbHelper ?? DBHelper();

  final ContactService _contactService;
  final DBHelper _dbHelper;

  @override
  State<ContactDetailsPage> createState() => _ContactDetailsPageState();
}

class _ContactDetailsPageState extends State<ContactDetailsPage> {
  final TextEditingController _firstNameController = TextEditingController();
  final TextEditingController _middleNameController = TextEditingController();
  final TextEditingController _lastNameController = TextEditingController();
  final TextEditingController _nicknameController = TextEditingController();
  final TextEditingController _locationController = TextEditingController();
  final TextEditingController _firstMeetingNotesController =
      TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _interactionSearchController =
      TextEditingController();
  final FocusNode _locationFocusNode = FocusNode();

  List<Interaction> _interactions = [];
  List<Interaction> _filteredInteractionsCache = [];

  bool _isLoadingInteractions = false;
  String _interactionQuery = '';
  bool _isEditing = false;
  Contact? _editingSnapshot;
  bool _isInitialLoad = true;
  ContactStage? _stageOverride;

  List<Contact> _availableContacts = [];
  Map<String, Contact> _contactLookup = {};
  List<String> _locationSuggestions = [];
  bool _isLoadingReferenceData = false;

  @override
  void initState() {
    super.initState();
    final contact = widget.contact;
    // Interactions are guaranteed to be sorted by occurredAt descending.
    _interactions = List<Interaction>.from(contact.interactions);

    _applyContactData(contact);

    _interactionSearchController.addListener(_updateFilteredInteractions);

    _checkCacheAndLoad();
  }

  void _checkCacheAndLoad() {
    final service = widget._contactService;
    // Always show skeleton first (implied by default _isInitialLoad = true),
    // but decide how long to keep it.

    if (service.hasCachedInteractions(widget.contact.id)) {
      // Cache Hit: Short delay to mask secondary loads (like reference data)
      // and provide a smooth "pop" transition.
      _performInitialLoad(minDelay: const Duration(milliseconds: 300));
    } else {
      // Cache Miss: Longer delay to ensure skeleton is seen and data fetching completes.
      _performInitialLoad(minDelay: const Duration(milliseconds: 750));
    }
  }

  Future<void> _performInitialLoad({required Duration minDelay}) async {
    // Ensure both data fetching AND the minimum delay complete.
    // We include _loadReferenceData here to ensure reference data is ready
    // before the skeleton lifts, avoiding the secondary spinner.
    try {
      await Future.wait([
        _loadReferenceData(),
        _refreshInteractions(),
        Future.delayed(minDelay),
      ]);
    } catch (e) {
      debugPrint(
        'Error performing initial load in ContactDetailsPage: ${e.runtimeType}',
      );
    }

    if (mounted) {
      setState(() {
        _isInitialLoad = false;
      });
    }
  }

  void _updateFilteredInteractions() {
    final query = _interactionSearchController.text.trim().toLowerCase();
    // _interactions is already sorted by occurredAt desc.
    final sorted = List<Interaction>.from(_interactions);

    if (query.isEmpty) {
      if (mounted) {
        setState(() {
          _filteredInteractionsCache = sorted;
          _interactionQuery = query;
        });
      } else {
        _filteredInteractionsCache = sorted;
        _interactionQuery = query;
      }
      return;
    }

    final filtered = sorted.where((interaction) {
      final mediumLabel =
          _mediumLabels[interaction.medium] ?? interaction.medium;
      final matchesSummary = interaction.summary.toLowerCase().contains(query);
      final matchesLocation =
          (interaction.location ?? '').toLowerCase().contains(query);
      final matchesMedium = mediumLabel.toLowerCase().contains(query);

      return matchesSummary || matchesLocation || matchesMedium;
    }).toList();

    if (mounted) {
      setState(() {
        _filteredInteractionsCache = filtered;
        _interactionQuery = query;
      });
    } else {
      _filteredInteractionsCache = filtered;
      _interactionQuery = query;
    }
  }

  @override
  void dispose() {
    _interactionSearchController.dispose();
    _firstNameController.dispose();
    _middleNameController.dispose();
    _lastNameController.dispose();
    _nicknameController.dispose();
    _locationController.dispose();
    _firstMeetingNotesController.dispose();
    _notesController.dispose();
    _locationFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadReferenceData() async {
    setState(() {
      _isLoadingReferenceData = true;
    });

    final dbHelper = widget._dbHelper;
    final results = await Future.wait([
      dbHelper.getContacts(),
      dbHelper.getDistinctLocations(),
    ]);
    final contacts = results[0] as List<Contact>;
    final locations = results[1] as List<String>;

    setState(() {
      _contactLookup = {for (final contact in contacts) contact.id: contact};
      _availableContacts =
          contacts.where((contact) => contact.id != widget.contact.id).toList()
            ..sort(
              (a, b) =>
                  a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()),
            );
      _locationSuggestions = locations;
      _isLoadingReferenceData = false;
    });
  }

  Future<void> _refreshInteractions({bool forceRefresh = false}) async {
    // Only show local spinner if NOT in initial load (which has skeleton).
    if (!_isInitialLoad) {
      setState(() {
        _isLoadingInteractions = true;
      });
    }

    try {
      final interactions = await widget._contactService.getInteractions(
        widget.contact.id,
        forceRefresh: forceRefresh,
      );

      if (!mounted) return;
      setState(() {
        _interactions = List.from(interactions);

        _isLoadingInteractions = false;
        _updateFilteredInteractions();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingInteractions = false;
      });
      debugPrint('Error loading interactions: ${e.runtimeType}');
      CrispToast.show(
        context,
        'Unable to load interactions. Please try again.',
      );
    }
  }

  Contact _buildContactFromState({List<Interaction>? interactionsOverride}) {
    final lastNameText = _lastNameController.text.trim();
    final nicknameText = _nicknameController.text.trim();
    final locationText = _locationController.text.trim();
    final firstMeetingNotesText = _firstMeetingNotesController.text.trim();
    final notesText = _notesController.text.trim();

    return Contact(
      id: widget.contact.id,
      firstName: _firstNameController.text.trim(),
      middleName: _middleNameController.text.trim(),
      lastName: lastNameText.isEmpty ? null : lastNameText,
      nickname: nicknameText.isEmpty ? null : nicknameText,
      location: locationText.isEmpty ? null : locationText,
      firstMeetingNotes:
          firstMeetingNotesText.isEmpty ? null : firstMeetingNotesText,
      notes: notesText.isEmpty ? null : notesText,
      // Carry the persisted stage through. Without this the read-only stage
      // card falls back to the interaction-derived default, and saving an
      // edit writes NULL over the stored stage (see test/pages/
      // contact_stage_persistence_repro_test.dart).
      stage: _stageOverride?.label ?? widget.contact.stage,
      interactions: List<Interaction>.from(
        interactionsOverride ?? _interactions,
      ),
    );
  }

  void _applyContactData(Contact contact) {
    _firstNameController.text = contact.firstName;
    _middleNameController.text = contact.middleName;
    _lastNameController.text = contact.lastName ?? '';
    _nicknameController.text = contact.nickname ?? '';
    _locationController.text = contact.location ?? '';
    _firstMeetingNotesController.text = contact.firstMeetingNotes ?? '';
    _notesController.text = contact.notes ?? '';
  }

  void _startEditing() {
    setState(() {
      _editingSnapshot = _buildContactFromState();
      _isEditing = true;
    });
  }

  void _cancelEditing() {
    setState(() {
      if (_editingSnapshot != null) {
        _applyContactData(_editingSnapshot!);
      }
      _isEditing = false;
      _editingSnapshot = null;
    });
  }

  Future<void> _updateContact() async {
    final updatedContact = _buildContactFromState();
    try {
      await widget._dbHelper.updateContact(updatedContact);
      await ReminderCoordinator().refreshContact(updatedContact.id);
      widget._contactService.invalidateContacts();
      await BackupService().exportBackup();

      if (!mounted) return;
      CrispToast.show(context, 'Contact updated successfully!');

      Navigator.pop(context, updatedContact);
    } catch (error) {
      if (!mounted) return;
      CrispToast.show(
        context,
        'Failed to update contact: ${error.runtimeType}',
      );
    }
  }

  void _confirmDelete() {
    final pageContext = context;
    showDialog(
      context: pageContext,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete contact'),
          content: const Text('Are you sure you want to delete this contact?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                await widget.onDelete();
                if (!dialogContext.mounted) return;
                Navigator.of(dialogContext).pop();
                Navigator.of(pageContext).pop();
              },
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.error,
                foregroundColor: Theme.of(dialogContext).colorScheme.onError,
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  void _confirmDeleteInteraction(Interaction interaction) {
    if (interaction.id == null) return;

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete interaction'),
          content: const Text(
            'Are you sure you want to delete this interaction? This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(context);
                _deleteInteraction(interaction);
              },
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _deleteInteraction(Interaction interaction) async {
    if (interaction.id == null) return;

    await widget._dbHelper.deleteInteraction(interaction.id!);
    await ReminderCoordinator().cancelInteractionReminder(interaction);
    widget._contactService.invalidateInteractions(widget.contact.id);

    final nextInteractions = List<Interaction>.from(_interactions)
      ..removeWhere((item) => item.id == interaction.id);
    if (mounted) {
      _applyInteractionListUpdate(nextInteractions);
    }

    await BackupService().exportBackup();

    if (!mounted) return;
    CrispToast.show(context, 'Interaction removed');
  }

  void _applyInteractionListUpdate(List<Interaction> interactions) {
    final nextInteractions = List<Interaction>.from(interactions);
    setState(() {
      _interactions = nextInteractions;

      _updateFilteredInteractions();
    });
  }

  void _showQuickAddInteractionSheet() async {
    final allContacts = [widget.contact, ..._availableContacts];
    final interaction = await showModalBottomSheet<Interaction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      sheetAnimationStyle: AnimationStyle(
        duration: const Duration(milliseconds: 600),
        reverseDuration: const Duration(milliseconds: 300),
        curve: Curves.easeInOutCubicEmphasized,
        reverseCurve: Curves.easeInOutCubicEmphasized.flipped,
      ),
      builder: (context) => LogInteractionSheet(
        contact: widget.contact,
        existingInteractions: List<Interaction>.from(_interactions),
        availableContacts: allContacts,
        onInteractionsUpdated: (updated) {
          if (!mounted) return;
          widget._contactService.invalidateInteractions(widget.contact.id);
          _applyInteractionListUpdate(updated);
        },
      ),
    );

    if (!mounted || interaction == null) {
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final previewContact = _buildContactFromState();

    final detailSections = _isEditing
        ? _buildEditingSections()
        : _buildReadOnlySections(previewContact);

    return HideOnScrollScaffold(
      appBar: AppBar(
        actions: [
          if (_isEditing)
            IconButton(
              icon: const Icon(Icons.check),
              tooltip: 'Save changes',
              onPressed: _isLoadingReferenceData ? null : _updateContact,
            ),
          IconButton(
            icon: Icon(_isEditing ? Icons.close : Icons.edit_outlined),
            tooltip: _isEditing ? 'Cancel edit' : 'Edit contact',
            onPressed: _isEditing ? _cancelEditing : _startEditing,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            color: Theme.of(context).colorScheme.error,
            tooltip: 'Delete contact',
            onPressed: _confirmDelete,
          ),
        ],
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 500),
        switchInCurve: Curves.easeInOut,
        switchOutCurve: Curves.easeOut,
        child: _isInitialLoad
            ? const ContactDetailsSkeleton(key: ValueKey('skeleton'))
            : CustomScrollView(
                key: const ValueKey('content'),
                slivers: [
                  SliverToBoxAdapter(child: _buildHeader(previewContact)),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverList(
                      delegate: SliverChildListDelegate([
                        ...detailSections,
                        if (detailSections.isNotEmpty)
                          const SizedBox(height: 12),
                      ]),
                    ),
                  ),
                  ..._buildInteractionsSlivers(),
                  const SliverToBoxAdapter(child: SizedBox(height: 92)),
                ],
              ),
      ),
      floatingActionButton: SizedBox(
        height: 52,
        child: FloatingActionButton.extended(
          onPressed: _showQuickAddInteractionSheet,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          icon: const Icon(Icons.add),
          label: const Text(
            'Log interaction',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(Contact contact) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final name = contact.fullName.isNotEmpty
        ? contact.fullName
        : (contact.nickname ?? 'Unnamed contact');
    final nickname = contact.nickname;
    final location = contact.location;
    final hasLocation = location != null && location.isNotEmpty;
    final stage = (_stageOverride ?? contact.resolvedStage).label;
    final detailStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      color: colorScheme.secondaryText,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colorScheme.primary,
              borderRadius: BorderRadius.circular(20),
            ),
            // The initials repeat the name beside them and stay inside the
            // fixed square at large text sizes.
            child: ExcludeSemantics(
              child: Text(
                contact.initials,
                textScaler: TextScaler.noScaling,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 23,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onPrimary,
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontSize: 24,
                    height: 30 / 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
                if (nickname != null &&
                    nickname.isNotEmpty &&
                    nickname.toLowerCase() != name.toLowerCase())
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('Goes by $nickname', style: detailStyle),
                  ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (hasLocation) ...[
                      Icon(
                        Icons.location_on_outlined,
                        size: 15,
                        color: colorScheme.secondaryText,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(
                        hasLocation ? '$location · $stage' : stage,
                        style: detailStyle,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildInteractionsSlivers() {
    final theme = Theme.of(context);
    final title = _buildCardHeading('Interactions');

    // If loading or empty, just show the header card with appropriate content
    if (_isLoadingInteractions) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverToBoxAdapter(
            child: _buildCard(
              children: [
                title,
                const SizedBox(height: 12),
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: CircularProgressIndicator(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ];
    }

    final header = SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            title,
            const SizedBox(height: 12),
            TextField(
              controller: _interactionSearchController,
              decoration: InputDecoration(
                hintText: 'Search by summary, medium, or location',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _interactionQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () => _interactionSearchController.clear(),
                      )
                    : null,
              ),
            ),
            if (_filteredInteractionsCache.isEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'No interactions logged yet. Use the button below to record one.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.secondaryText,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    // One card around the header and the lazily built rows.
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: DecoratedSliver(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: theme.colorScheme.cardBorder),
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              header,
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (index > 0)
                        Divider(
                          height: 1,
                          thickness: 1,
                          indent: 1,
                          endIndent: 1,
                          color: theme.colorScheme.hairline,
                        ),
                      _buildInteractionTile(_filteredInteractionsCache[index]),
                    ],
                  ),
                  childCount: _filteredInteractionsCache.length,
                ),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _buildCardHeading(String text) {
    return Text(
      text,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
    );
  }

  Card _buildCard({required List<Widget> children}) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colorScheme.cardBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }

  List<Widget> _buildEditingSections() {
    final sections = <Widget>[];
    void addSection(Widget widget) {
      if (sections.isNotEmpty) {
        sections.add(const SizedBox(height: 12));
      }
      sections.add(widget);
    }

    addSection(_buildEditDetailsCard());
    return sections;
  }

  List<Widget> _buildReadOnlySections(Contact contact) {
    final sections = <Widget>[];
    void addSection(Widget? widget) {
      if (widget == null) return;
      if (sections.isNotEmpty) {
        sections.add(const SizedBox(height: 12));
      }
      sections.add(widget);
    }

    addSection(_buildStageSelectorCard(contact));
    addSection(_buildViewMeetingNotesCard(contact));
    addSection(_buildViewNotesCard(contact));
    return sections;
  }

  Widget _buildEditDetailsCard() {
    return _buildCard(
      children: [
        _buildTextField(controller: _firstNameController, label: 'First name'),
        const SizedBox(height: 16),
        _buildTextField(
          controller: _middleNameController,
          label: 'Middle name (optional)',
        ),
        const SizedBox(height: 16),
        _buildTextField(
          controller: _lastNameController,
          label: 'Last name (optional)',
        ),
        const SizedBox(height: 16),
        _buildTextField(
          controller: _nicknameController,
          label: 'Nickname (optional)',
        ),
        const SizedBox(height: 16),
        _buildSuggestionField(
          controller: _locationController,
          focusNode: _locationFocusNode,
          label: 'Location (optional)',
          suggestions: _locationSuggestions,
        ),
        const SizedBox(height: 16),
        _buildTextField(
          controller: _firstMeetingNotesController,
          label: 'First meeting notes (optional)',
          maxLines: 3,
        ),
        const SizedBox(height: 16),
        _buildTextField(
          controller: _notesController,
          label: 'Notes (optional)',
          maxLines: 5,
        ),
      ],
    );
  }

  Widget _buildStageSelectorCard(Contact contact) {
    final theme = Theme.of(context);
    final current = _stageOverride ?? contact.resolvedStage;
    final labelStyle = theme.textTheme.labelLarge!.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w700,
    );

    return _buildCard(
      children: [
        _buildCardHeading('Stage'),
        // The chips' 48dp tap areas add 4dp above and below the 40dp fill.
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            const spacing = 8.0;
            // Drop to fewer columns rather than clip or break a label at
            // large text sizes or on narrow screens.
            final painter = TextPainter(
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            );
            var widest = 0.0;
            for (final stage in ContactStage.values) {
              painter.text =
                  TextSpan(text: stage.shortLabel, style: labelStyle);
              painter.layout();
              if (painter.width > widest) widest = painter.width;
            }
            painter.dispose();

            var columns = 3;
            double chipWidth() =>
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            // 10 = the chip's horizontal padding and border.
            while (columns > 1 && chipWidth() < widest + 10) {
              columns--;
            }

            return Wrap(
              spacing: spacing,
              children: [
                for (final stage in ContactStage.values)
                  SizedBox(
                    width: chipWidth(),
                    child: _buildStageChip(
                      stage: stage,
                      isActive: stage == current,
                      labelStyle: labelStyle,
                      onTap: () => _setStage(stage),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildStageChip({
    required ContactStage stage,
    required bool isActive,
    required TextStyle labelStyle,
    required VoidCallback onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return Semantics(
      button: true,
      selected: isActive,
      label: stage.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Ink(
            decoration: BoxDecoration(
              color: isActive ? colorScheme.primary : colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isActive ? colorScheme.primary : colorScheme.cardBorder,
              ),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Center(
                  heightFactor: 1.0,
                  child: Text(
                    stage.shortLabel,
                    textAlign: TextAlign.center,
                    style: labelStyle.copyWith(
                      color: isActive
                          ? colorScheme.onPrimary
                          : colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _setStage(ContactStage stage) async {
    final current = _stageOverride ?? widget.contact.resolvedStage;
    if (stage.index == current.index) return;
    setState(() => _stageOverride = stage);
    await ContactStageService().setStage(widget.contact, stage);
    if (mounted) {
      CrispToast.show(
        context,
        '${widget.contact.displayName} → ${stage.label}',
      );
    }
  }

  Widget? _buildViewMeetingNotesCard(Contact contact) {
    final notes = contact.firstMeetingNotes;
    if (notes == null || notes.isEmpty) {
      return null;
    }
    return _buildCard(
      children: [
        _buildCardHeading('Meeting context'),
        const SizedBox(height: 12),
        _buildDetailLine('First meeting notes', notes),
      ],
    );
  }

  Widget? _buildViewNotesCard(Contact contact) {
    final notes = contact.notes;
    if (notes == null || notes.isEmpty) {
      return null;
    }
    return _buildCard(
      children: [
        _buildCardHeading('Notes'),
        const SizedBox(height: 12),
        Text(notes, style: Theme.of(context).textTheme.bodyMedium),
      ],
    );
  }

  Widget _buildDetailLine(String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(value, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }

  TextField _buildTextField({
    required TextEditingController controller,
    required String label,
    int maxLines = 1,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      textCapitalization: maxLines == 1
          ? TextCapitalization.words
          : TextCapitalization.sentences,
      decoration: _buildInputDecoration(label),
    );
  }

  Widget _buildSuggestionField({
    required TextEditingController controller,
    required FocusNode focusNode,
    required String label,
    required List<String> suggestions,
  }) {
    return RawAutocomplete<String>(
      textEditingController: controller,
      focusNode: focusNode,
      optionsBuilder: (TextEditingValue value) {
        if (suggestions.isEmpty) return const Iterable<String>.empty();
        final query = value.text.trim().toLowerCase();
        if (query.isEmpty) return suggestions;
        return suggestions.where(
          (option) => option.toLowerCase().contains(query),
        );
      },
      fieldViewBuilder: (context, textController, focusNode, onFieldSubmitted) {
        return TextField(
          controller: textController,
          focusNode: focusNode,
          textCapitalization: TextCapitalization.words,
          decoration: _buildInputDecoration(label),
          onSubmitted: (_) => onFieldSubmitted(),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final colorScheme = Theme.of(context).colorScheme;
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 0,
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(13),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: colorScheme.cardBorder),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: options.length,
                  itemBuilder: (context, index) {
                    final option = options.elementAt(index);
                    return InkWell(
                      onTap: () => onSelected(option),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Text(option),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  InputDecoration _buildInputDecoration(String label) {
    return InputDecoration(labelText: label);
  }

  Widget _buildInteractionTile(Interaction interaction) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mediumLabel = _mediumLabels[interaction.medium] ?? interaction.medium;
    final occurredAt = interaction.occurredAt;
    final dateLabel = (occurredAt.year == DateTime.now().year
            ? _tileDateFormatter
            : _tilePastYearFormatter)
        .format(occurredAt);
    final participantBadges = _buildParticipantBadges(interaction);
    final metaStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12.5,
      color: colorScheme.secondaryText,
    );
    final metadata = <Widget>[
      if (interaction.durationMinutes != null)
        _buildMetaItem(
          Icons.timer_outlined,
          '${interaction.durationMinutes} min',
          metaStyle,
        ),
      if (interaction.markForPrayer)
        _buildMetaItem(Icons.self_improvement, 'Prayer focus', metaStyle),
      if (interaction.followUpAt != null)
        _buildMetaItem(
          Icons.alarm_outlined,
          _cardFollowUpFormatter.format(interaction.followUpAt!),
          metaStyle,
        ),
    ];

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: interaction.id != null
            ? () => _openInteractionDetails(interaction)
            : null,
        // Optimization: Isolate the complex content from the InkWell ripple animation.
        // The ripple is painted on the Material widget, so wrapping the content prevents
        // it from being repainted on every frame of the splash.
        child: RepaintBoundary(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$mediumLabel · $dateLabel',
                        style: metaStyle?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        interaction.summary,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 14,
                          height: 20 / 14,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (participantBadges.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: participantBadges,
                          ),
                        ),
                      if (interaction.location != null &&
                          interaction.location!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            interaction.location!,
                            style: metaStyle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      if (interaction.notes != null &&
                          interaction.notes!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            interaction.notes!,
                            style: metaStyle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      if (metadata.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            children: metadata,
                          ),
                        ),
                    ],
                  ),
                ),
                if (_isEditing)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        tooltip: 'Edit interaction',
                        onPressed: () => _showEditInteractionSheet(interaction),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: 'Delete interaction',
                        onPressed: () => _confirmDeleteInteraction(interaction),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMetaItem(IconData icon, String label, TextStyle? style) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: style?.color),
        const SizedBox(width: 4),
        Flexible(child: Text(label, style: style)),
      ],
    );
  }

  List<Widget> _buildParticipantBadges(Interaction interaction) {
    if (interaction.participantIds.isEmpty) {
      return const [];
    }
    return _buildParticipantChips(
      context,
      interaction.participantIds,
      _contactLookup,
    );
  }

  void _showEditInteractionSheet(Interaction interaction) async {
    final allContacts = [widget.contact, ..._availableContacts];
    final updatedInteraction = await showModalBottomSheet<Interaction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (context) => LogInteractionSheet(
        contact: widget.contact,
        existingInteractions: List<Interaction>.from(_interactions),
        initialInteraction: interaction,
        availableContacts: allContacts,
        onInteractionsUpdated: (updated) {
          if (!mounted) return;
          ContactService().invalidateInteractions(widget.contact.id);
          _applyInteractionListUpdate(updated);
        },
      ),
    );

    if (!mounted || updatedInteraction == null) {
      return;
    }

    CrispToast.show(context, 'Interaction updated');
  }

  Future<void> _openInteractionDetails(Interaction interaction) async {
    if (interaction.id == null) {
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => InteractionDetailPage(
          interactionId: interaction.id!,
          initialInteraction: interaction,
          contactLookup: _contactLookup,
        ),
      ),
    );

    if (!mounted) {
      return;
    }

    await _refreshInteractions();
  }
}

class InteractionDetailPage extends StatefulWidget {
  const InteractionDetailPage({
    super.key,
    required this.interactionId,
    required this.initialInteraction,
    required this.contactLookup,
  });

  final int interactionId;
  final Interaction initialInteraction;
  final Map<String, Contact> contactLookup;

  @override
  State<InteractionDetailPage> createState() => _InteractionDetailPageState();
}

class _InteractionDetailPageState extends State<InteractionDetailPage> {
  late Interaction _interaction;
  late Map<String, Contact> _contactLookup;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _interaction = widget.initialInteraction;
    _contactLookup = Map<String, Contact>.from(widget.contactLookup);
    _refreshInteraction();
  }

  Future<void> _refreshInteraction() async {
    setState(() {
      _isLoading = true;
    });

    final dbHelper = DBHelper();
    final contacts = await dbHelper.getContacts();
    final lookup = {for (final contact in contacts) contact.id: contact};
    final latestInteraction = await dbHelper.getInteractionById(
      widget.interactionId,
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _contactLookup = lookup;
      if (latestInteraction != null) {
        _interaction = latestInteraction;
      }
      _isLoading = false;
    });
  }

  Contact? get _primaryContact {
    for (final participantId in _interaction.participantIds) {
      final contact = _contactLookup[participantId];
      if (contact != null) {
        return contact;
      }
    }
    return _contactLookup.values.isNotEmpty
        ? _contactLookup.values.first
        : null;
  }

  List<Widget> _buildParticipantBadges() {
    if (_interaction.participantIds.isEmpty) {
      return const [];
    }
    return _buildParticipantChips(
      context,
      _interaction.participantIds,
      _contactLookup,
    );
  }

  Widget _buildCard({required List<Widget> children, Color? color}) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: color ?? theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: color == null
            ? BorderSide(color: theme.colorScheme.outlineVariant, width: 0.5)
            : BorderSide.none,
      ),
      child: Column(children: children),
    );
  }

  Widget _buildDetailTile({
    required IconData icon,
    required String title,
    String? value,
  }) {
    if (value == null || value.isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    return ListTile(
      leading: Icon(icon, color: theme.colorScheme.primary),
      title: Text(
        title,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      subtitle: Text(
        value,
        style: theme.textTheme.bodyLarge?.copyWith(
          color: theme.colorScheme.onSurface,
        ),
      ),
      dense: true,
    );
  }

  Future<void> _editInteraction() async {
    final contact = _primaryContact;
    if (contact == null) {
      if (mounted) {
        CrispToast.show(
          context,
          'No contacts available to edit this interaction.',
        );
      }
      return;
    }

    final updatedInteraction = await showModalBottomSheet<Interaction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (context) => LogInteractionSheet(
        contact: contact,
        existingInteractions: const [],
        initialInteraction: _interaction,
        availableContacts: _contactLookup.values.toList(),
      ),
    );

    if (!mounted || updatedInteraction == null) {
      return;
    }

    await _refreshInteraction();
    if (!mounted) return;
    CrispToast.show(context, 'Interaction updated');
  }

  Future<void> _deleteInteraction() async {
    if (_interaction.id == null) return;

    final dbHelper = DBHelper();
    await dbHelper.deleteInteraction(_interaction.id!);
    await ReminderCoordinator().cancelInteractionReminder(_interaction);

    for (final contactId in _interaction.participantIds) {
      ContactService().invalidateInteractions(contactId);
    }

    await BackupService().exportBackup();

    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _confirmDelete() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete interaction'),
          content: const Text(
            'Are you sure you want to delete this interaction? This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(context);
                _deleteInteraction();
              },
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final participantBadges = _buildParticipantBadges();
    final mediumLabel =
        _mediumLabels[_interaction.medium] ?? _interaction.medium;

    return HideOnScrollScaffold(
      appBar: AppBar(
        title: const Text('Interaction details'),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            onPressed: _isLoading ? null : _editInteraction,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: _isLoading ? null : _confirmDelete,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refreshInteraction,
        child: ListView(
          padding: const EdgeInsets.all(16),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (_isLoading) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 16),
            ],
            // Header Section
            Text(
              _interaction.summary,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  Icons.calendar_today_outlined,
                  size: 16,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  _cardDateFormatter.format(_interaction.occurredAt),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),

            // Participants Section
            if (participantBadges.isNotEmpty) ...[
              Text(
                'Participants',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: participantBadges),
              const SizedBox(height: 24),
            ],

            // Details Card
            Text(
              'Details',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            _buildCard(
              children: [
                _buildDetailTile(
                  icon: mediumIcons[_interaction.medium] ??
                      Icons.event_note_outlined,
                  title: 'Medium',
                  value: mediumLabel,
                ),
                _buildDetailTile(
                  icon: Icons.place_outlined,
                  title: 'Location',
                  value: _interaction.location,
                ),
                _buildDetailTile(
                  icon: Icons.timer_outlined,
                  title: 'Duration',
                  value: _interaction.durationMinutes != null
                      ? '${_interaction.durationMinutes} minutes'
                      : null,
                ),
                _buildDetailTile(
                  icon: Icons.alarm_outlined,
                  title: 'Follow-up',
                  value: _interaction.followUpAt != null
                      ? _cardDateFormatter.format(_interaction.followUpAt!)
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 24),

            // Notes Section
            if (_interaction.notes != null &&
                _interaction.notes!.isNotEmpty) ...[
              Text(
                'Notes',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              _buildCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Text(
                      _interaction.notes!,
                      style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
            ],

            // Prayer Section
            if (_interaction.markForPrayer)
              _buildCard(
                color: theme.colorScheme.secondaryContainer,
                children: [
                  ListTile(
                    leading: Icon(
                      Icons.self_improvement_outlined,
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                    title: Text(
                      'Marked for prayer',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
