import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:bnpb/main.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/services/contact_name_resolver.dart';
import 'package:bnpb/services/time_tracker_parser.dart';
import 'package:bnpb/services/time_tracker_sync_service.dart';
import 'package:bnpb/widgets/contact_avatar.dart';
import 'package:bnpb/widgets/contact_multi_select.dart';
import 'package:bnpb/widgets/crisp_toast.dart';
import 'package:bnpb/widgets/quick_create_contact_dialog.dart';

const String _all = 'all';
const String _needsPerson = 'needs-person';
const String _ready = 'ready';

String _records(int count) => count == 1 ? '1 record' : '$count records';

/// A bottom sheet for reviewing [CandidateInteraction]s staged from a time
/// tracking export and saving them to the interaction history. A record can
/// only be saved once it has at least one person.
class TimeTrackerStagingSheet extends StatefulWidget {
  final List<CandidateInteraction> candidates;
  final List<Contact> contacts;
  final List<String> nameMarkers;
  final ValueChanged<List<CandidateInteraction>> onConfirm;

  /// Stores the people confirmed for a record, so they survive closing the
  /// sheet before saving.
  final Future<void> Function(CandidateInteraction)? onPeopleConfirmed;
  final Future<void> Function(List<String>)? onDismissCandidates;
  final Future<void> Function(List<String>)? onRestoreCandidates;
  final VoidCallback? onDismiss;

  const TimeTrackerStagingSheet({
    super.key,
    required this.candidates,
    required this.contacts,
    required this.onConfirm,
    this.nameMarkers = TimeTrackerSyncService.defaultNameMarkers,
    this.onPeopleConfirmed,
    this.onDismissCandidates,
    this.onRestoreCandidates,
    this.onDismiss,
  });

  @override
  State<TimeTrackerStagingSheet> createState() =>
      _TimeTrackerStagingSheetState();
}

class _TimeTrackerStagingSheetState extends State<TimeTrackerStagingSheet> {
  static final DateFormat _dateFormat = DateFormat('EEE, MMM d, y, h:mm a');

  late List<CandidateInteraction> _items;
  late final Map<String, Contact> _contactsById = {
    for (final contact in widget.contacts) contact.id: contact,
  };

  /// Names in each record that still need an answer, by fingerprint.
  late final Map<String, List<UnresolvedName>> _unresolved;

  /// [_all], [_needsPerson], [_ready], or a contact id.
  String _filter = _all;
  String? _editingTitle;

  /// The record and name whose add-contact form is open.
  (String, String)? _addingName;
  List<CandidateInteraction>? _lastDismissed;
  Timer? _undoTimer;

  @override
  void initState() {
    super.initState();
    _items = widget.candidates.map((e) => e.copyWith()).toList()
      ..sort(
        (a, b) => (b.occurredAt ?? DateTime(0))
            .compareTo(a.occurredAt ?? DateTime(0)),
      );
    _unresolved = TimeTrackerParser.findUnresolvedNames(
      _items,
      contacts: widget.contacts,
      markers: widget.nameMarkers,
    );
  }

  @override
  void dispose() {
    _undoTimer?.cancel();
    super.dispose();
  }

  List<Contact> _peopleIn(CandidateInteraction item) => [
        for (final id in item.matchedContactIds)
          if (_contactsById[id] case final contact?) contact,
      ];

  List<UnresolvedName> _openNames(CandidateInteraction item) =>
      _unresolved[item.fingerprint] ?? const [];

  bool _matchesFilter(CandidateInteraction item, String filter) {
    final needsPerson = _peopleIn(item).isEmpty || _openNames(item).isNotEmpty;
    return switch (filter) {
      _all => true,
      _needsPerson => needsPerson,
      _ready => !needsPerson && item.possibleDuplicateOf == null,
      _ => item.matchedContactIds.contains(filter),
    };
  }

  /// Remembers the people of [item] once none of its names are open anymore.
  Future<void> _confirmPeople(CandidateInteraction item) async {
    final people = _peopleIn(item);
    if (people.isEmpty || _openNames(item).isNotEmpty) return;
    item.matchedContactIds = [for (final contact in people) contact.id];
    try {
      await widget.onPeopleConfirmed?.call(item);
    } catch (e) {
      debugPrint('Error storing confirmed people: $e');
      if (mounted) {
        CrispToast.show(context, 'Could not remember who you were with');
      }
    }
  }

  void _linkPerson(CandidateInteraction item, UnresolvedName name, String id) {
    setState(() {
      if (!item.matchedContactIds.contains(id)) item.matchedContactIds.add(id);
      _openNames(item).remove(name);
    });
    unawaited(_confirmPeople(item));
  }

  /// Links a just-added contact to every record that names them as [name].
  /// Returns how many records that were.
  int _linkNewContact(Contact contact, String name) {
    _contactsById[contact.id] = contact;
    var linked = 0;
    for (final item in _items) {
      final match = _openNames(item)
          .where((n) => n.isNew && n.text.toLowerCase() == name.toLowerCase())
          .firstOrNull;
      if (match == null) continue;
      _linkPerson(item, match, contact.id);
      linked++;
    }
    return linked;
  }

  Future<void> _pickPeople(CandidateInteraction item) async {
    final newName = _openNames(item).where((n) => n.isNew).firstOrNull?.text;
    final ids = await ContactMultiSelect.show(
      context,
      contacts: _contactsById.values.toList(),
      initialSelectedIds: item.matchedContactIds.toSet(),
      subtitle: item.summary,
      suggestedName: newName,
      onContactCreated: (contact) => setState(
        () => _linkNewContact(contact, contact.displayName),
      ),
    );
    if (ids == null || !mounted) return;
    setState(() {
      item.matchedContactIds = ids;
      _unresolved[item.fingerprint] = [];
      _addingName = null;
    });
    unawaited(_confirmPeople(item));
  }

  void _save(List<CandidateInteraction> items) {
    for (final item in items) {
      item.matchedContactIds = [for (final c in _peopleIn(item)) c.id];
    }
    widget.onConfirm(items);
    final saved = items.map((e) => e.fingerprint).toSet();
    setState(() {
      _items.removeWhere((e) => saved.contains(e.fingerprint));
      _resetEmptyPersonFilter();
    });
    if (_items.isEmpty) Navigator.of(context).maybePop();
  }

  /// A person's filter disappears with their last record.
  void _resetEmptyPersonFilter() {
    if (_filter == _needsPerson || _filter == _ready) return;
    if (!_items.any((e) => _matchesFilter(e, _filter))) _filter = _all;
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String action,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return confirmed == true && mounted;
  }

  Future<void> _saveReady(List<CandidateInteraction> items) async {
    final confirmed = await _confirm(
      title: 'Save ${_records(items.length)}?',
      message: 'They will be added to your interaction history.',
      action: 'Save',
    );
    if (confirmed) _save(items);
  }

  Future<void> _skipAll(List<CandidateInteraction> items) async {
    final confirmed = await _confirm(
      title: 'Skip ${_records(items.length)}?',
      message: 'They will not be suggested again.',
      action: 'Skip',
    );
    if (confirmed) await _dismissItems(items);
  }

  void _close() {
    widget.onDismiss?.call();
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mediaQuery = MediaQuery.of(context);
    final visible = _items.where((e) => _matchesFilter(e, _filter)).toList();
    final keyboardOpen = mediaQuery.viewInsets.bottom > 0;

    return Padding(
      padding: EdgeInsets.only(bottom: mediaQuery.viewInsets.bottom),
      child: SizedBox(
        height: mediaQuery.size.height * 0.9,
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(theme),
                _buildFilters(colorScheme),
                Divider(height: 1, color: colorScheme.cardBorder),
                Expanded(
                  child: ColoredBox(
                    color: colorScheme.surfaceTint,
                    child: visible.isEmpty
                        ? Center(
                            child: Text(
                              _items.isEmpty
                                  ? 'All caught up'
                                  : 'No records here',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.secondaryText,
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(14),
                            itemCount: visible.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 12),
                            itemBuilder: (context, index) =>
                                _buildCard(visible[index], theme),
                          ),
                  ),
                ),
                if (!keyboardOpen) _buildBulkAction(visible, theme),
              ],
            ),
            if (_lastDismissed != null)
              Positioned(
                left: 16,
                right: 16,
                bottom: 88,
                child: _buildUndoSnackBar(theme),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Review ${_records(_items.length)}',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  'Nothing is saved until you say so.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.secondaryText,
                  ),
                ),
              ],
            ),
          ),
          TextButton(onPressed: _close, child: const Text('Later')),
        ],
      ),
    );
  }

  Widget _buildFilters(ColorScheme colorScheme) {
    // Counted in one pass: the queue can hold thousands of records.
    final counts = {_all: _items.length, _needsPerson: 0, _ready: 0};
    final people = <Contact>{};
    for (final item in _items) {
      for (final filter in [
        if (_matchesFilter(item, _needsPerson)) _needsPerson,
        if (_matchesFilter(item, _ready)) _ready,
        for (final contact in _peopleIn(item)) contact.id,
      ]) {
        counts[filter] = (counts[filter] ?? 0) + 1;
      }
      people.addAll(_peopleIn(item));
    }
    final filters = [
      (_all, 'All'),
      (_needsPerson, 'Needs a person'),
      (_ready, 'Ready'),
      for (final contact in people) (contact.id, contact.displayName),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 0, 12, 6),
      child: Row(
        children: [
          for (final (filter, label) in filters)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text('$label ${counts[filter]}'),
                selected: _filter == filter,
                showCheckmark: false,
                selectedColor: colorScheme.greenTint,
                labelStyle: TextStyle(
                  color: _filter == filter
                      ? colorScheme.primary
                      : colorScheme.secondaryText,
                  fontWeight: FontWeight.w600,
                ),
                shape: const StadiumBorder(),
                onSelected: (_) => setState(() => _filter = filter),
              ),
            ),
        ],
      ),
    );
  }

  /// Saves everything ready in the current filter, or skips everything that
  /// still needs a person when that is the filter.
  Widget _buildBulkAction(List<CandidateInteraction> visible, ThemeData theme) {
    final skip = _filter == _needsPerson;
    final items = skip
        ? visible
        : visible.where((e) => _matchesFilter(e, _ready)).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(double.infinity, 50)),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.colorScheme.cardBorder)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: skip
              ? OutlinedButton(
                  style: style,
                  onPressed: () => _skipAll(items),
                  child: Text('Skip all ${items.length}'),
                )
              : FilledButton(
                  style: style,
                  onPressed: () => _saveReady(items),
                  child: Text('Save ${items.length} ready to history'),
                ),
        ),
      ),
    );
  }

  Widget _buildUndoSnackBar(ThemeData theme) {
    final count = _lastDismissed?.length ?? 0;
    return Material(
      color: theme.colorScheme.aiCardBg,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 8, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${_records(count)} skipped',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: Colors.white,
                ),
              ),
            ),
            TextButton(
              onPressed: _undoLastDismiss,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: const Text('Undo'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(CandidateInteraction item, ThemeData theme) {
    final colorScheme = theme.colorScheme;
    final people = _peopleIn(item);
    final openNames = _openNames(item);
    final isEditing = _editingTitle == item.fingerprint;
    final quiet = TextButton.styleFrom(
      foregroundColor: colorScheme.secondaryText,
    );

    return Card(
      key: ValueKey(item.fingerprint),
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isEditing)
                  _TitleField(
                    initialTitle: item.summary,
                    onDone: (title) {
                      setState(() {
                        if (title.isNotEmpty) item.summary = title;
                        _editingTitle = null;
                      });
                      unawaited(_confirmPeople(item));
                    },
                  )
                else
                  Text(
                    item.summary,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                const SizedBox(height: 2),
                Text(
                  [
                    _dateFormat.format(item.occurredAt ?? DateTime(0)),
                    if (item.durationMinutes case final minutes?)
                      '$minutes min',
                  ].join(' \u00b7 '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.secondaryText,
                  ),
                ),
                if (people.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final contact in people)
                        Chip(
                          avatar: ContactAvatar(contact: contact, radius: 10),
                          label: Text(contact.displayName),
                        ),
                      TextButton(
                        onPressed: () => _pickPeople(item),
                        child: const Text('Change people'),
                      ),
                    ],
                  ),
                if (item.possibleDuplicateOf != null)
                  _buildNotice(
                    'You may have saved this already. '
                    '${item.duplicateReason ?? ''}',
                    theme,
                  ),
                for (final name in openNames)
                  _buildOpenName(item, name, theme, alone: people.isEmpty),
                if (people.isEmpty && openNames.isEmpty)
                  _buildQuestion(
                    theme,
                    text: 'No name found in this record.',
                    children: [
                      OutlinedButton(
                        onPressed: () => _pickPeople(item),
                        child: const Text('Choose who you were with'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: colorScheme.hairline),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      style: quiet,
                      onPressed: () => _dismissItems([item]),
                      child: const Text('Skip'),
                    ),
                    if (!isEditing)
                      TextButton(
                        style: quiet,
                        onPressed: () => setState(
                          () => _editingTitle = item.fingerprint,
                        ),
                        child: const Text('Edit title'),
                      ),
                  ],
                ),
                if (people.isNotEmpty)
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: colorScheme.greenTint,
                      foregroundColor: colorScheme.primary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                    onPressed: () => _save([item]),
                    child: Text(
                      item.possibleDuplicateOf == null
                          ? 'Save to history'
                          : 'Save anyway',
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotice(String text, ThemeData theme) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: theme.colorScheme.dangerTint,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: theme.colorScheme.dangerBorder),
      ),
      child: Text(text.trim(), style: theme.textTheme.bodySmall),
    );
  }

  Widget _buildQuestion(
    ThemeData theme, {
    required String text,
    required List<Widget> children,
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceTint,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }

  Widget _buildOpenName(
    CandidateInteraction item,
    UnresolvedName name,
    ThemeData theme, {
    required bool alone,
  }) {
    if (!name.isNew) {
      final options = [
        for (final id in name.contactIds)
          if (_contactsById[id] case final contact?) contact,
      ]..sort((a, b) => _lastSeen(b).compareTo(_lastSeen(a)));
      return _buildQuestion(
        theme,
        text: 'Which ${name.text}?',
        children: [
          for (final contact in options.take(4))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _buildOption(
                contact,
                theme,
                onTap: () => _linkPerson(item, name, contact.id),
              ),
            ),
          TextButton(
            onPressed: () => _pickPeople(item),
            child: const Text('Someone else'),
          ),
        ],
      );
    }

    final key = (item.fingerprint, name.text);
    if (_addingName == key) {
      final others = _items
          .where(
            (other) =>
                other != item &&
                _openNames(other).any(
                  (n) =>
                      n.isNew &&
                      n.text.toLowerCase() == name.text.toLowerCase(),
                ),
          )
          .length;
      return _buildQuestion(
        theme,
        text: 'New contact',
        children: [
          _NewContactForm(
            name: name.text,
            note: others == 0
                ? null
                : 'Also matches ${others == 1 ? '1 other record' : '$others other records'} with this name.',
            onCancel: () => setState(() => _addingName = null),
            onCreated: (contact) {
              final count = _linkNewContact(contact, name.text);
              setState(() => _addingName = null);
              CrispToast.show(
                context,
                '${contact.displayName} added and matched to ${_records(count)}',
              );
            },
          ),
        ],
      );
    }

    return _buildQuestion(
      theme,
      text: '${name.text} isn\u2019t in your contacts yet.',
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(13),
            ),
          ),
          icon: const Icon(Icons.person_add_outlined, size: 20),
          label: Text('Add ${name.text} to contacts'),
          onPressed: () => setState(() => _addingName = key),
        ),
        if (alone)
          TextButton(
            onPressed: () => _pickPeople(item),
            child: const Text('Choose someone else'),
          ),
      ],
    );
  }

  static DateTime _lastSeen(Contact contact) =>
      contact.interactions.firstOrNull?.occurredAt ?? DateTime(0);

  Widget _buildOption(
    Contact contact,
    ThemeData theme, {
    required VoidCallback onTap,
  }) {
    final details = [
      if (contact.location case final location? when location.isNotEmpty)
        location,
      if (contact.interactions.isNotEmpty)
        'last seen ${DateFormat('MMM d, y').format(_lastSeen(contact))}',
    ].join(' \u00b7 ');
    return Material(
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(color: theme.colorScheme.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        horizontalTitleGap: 10,
        leading: ContactAvatar(contact: contact, radius: 16),
        title: Text(
          contact.displayName,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: details.isEmpty ? null : Text(details),
        onTap: onTap,
      ),
    );
  }

  Future<void> _dismissItems(List<CandidateInteraction> items) async {
    if (items.isEmpty) return;
    final fingerprints = items.map((e) => e.fingerprint).toList();
    try {
      await widget.onDismissCandidates?.call(fingerprints);
    } catch (e) {
      if (mounted) {
        CrispToast.show(
          context,
          'Could not skip the record: ${e.runtimeType}',
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      final dismissed = fingerprints.toSet();
      _items.removeWhere((e) => dismissed.contains(e.fingerprint));
      _lastDismissed = items;
      _resetEmptyPersonFilter();
    });
    _undoTimer?.cancel();
    _undoTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _lastDismissed = null);
    });
  }

  Future<void> _undoLastDismiss() async {
    final restored = _lastDismissed;
    if (restored == null || restored.isEmpty) return;
    _undoTimer?.cancel();
    final fingerprints = restored.map((e) => e.fingerprint).toList();
    try {
      await widget.onRestoreCandidates?.call(fingerprints);
    } catch (e) {
      if (mounted) {
        CrispToast.show(
          context,
          'Could not restore the record: ${e.runtimeType}',
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _lastDismissed = null;
      final existing = _items.map((e) => e.fingerprint).toSet();
      for (final item in restored) {
        if (existing.add(item.fingerprint)) {
          _items.add(item);
        }
      }
      _items.sort(
        (a, b) => (b.occurredAt ?? DateTime(0))
            .compareTo(a.occurredAt ?? DateTime(0)),
      );
    });
  }
}

class _TitleField extends StatefulWidget {
  const _TitleField({required this.initialTitle, required this.onDone});

  final String initialTitle;
  final ValueChanged<String> onDone;

  @override
  State<_TitleField> createState() => _TitleFieldState();
}

class _TitleFieldState extends State<_TitleField> {
  late final _controller = TextEditingController(text: widget.initialTitle);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _done() => widget.onDone(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Title'),
            onSubmitted: (_) => _done(),
          ),
        ),
        const SizedBox(width: 8),
        TextButton(onPressed: _done, child: const Text('Done')),
      ],
    );
  }
}

/// Adds the person named in a record to the contacts, prefilled from [name].
class _NewContactForm extends StatefulWidget {
  const _NewContactForm({
    required this.name,
    required this.note,
    required this.onCancel,
    required this.onCreated,
  });

  final String name;
  final String? note;
  final VoidCallback onCancel;
  final ValueChanged<Contact> onCreated;

  @override
  State<_NewContactForm> createState() => _NewContactFormState();
}

class _NewContactFormState extends State<_NewContactForm> {
  late final _first = TextEditingController(text: splitName(widget.name).first);
  late final _last = TextEditingController(text: splitName(widget.name).last);
  final _location = TextEditingController();
  bool _isSaving = false;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _location.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _isSaving = true);
    try {
      final contact = await createQuickContact(
        firstName: _first.text,
        lastName: _last.text,
        location: _location.text,
      );
      if (mounted) widget.onCreated(contact);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error adding contact from review sheet: ${e.runtimeType}');
      }
      if (!mounted) return;
      setState(() => _isSaving = false);
      CrispToast.show(context, 'Could not add the contact');
    }
  }

  Widget _field(TextEditingController controller, String label) => TextField(
        controller: controller,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(labelText: label),
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _field(_first, 'First name')),
            const SizedBox(width: 10),
            Expanded(child: _field(_last, 'Last name')),
          ],
        ),
        const SizedBox(height: 10),
        _field(_location, 'Location (optional)'),
        if (widget.note != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              widget.note!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            TextButton(
              onPressed: _isSaving ? null : widget.onCancel,
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ListenableBuilder(
                listenable: _first,
                builder: (context, _) => FilledButton(
                  onPressed:
                      _isSaving || _first.text.trim().isEmpty ? null : _save,
                  child: const Text('Add to contacts'),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
