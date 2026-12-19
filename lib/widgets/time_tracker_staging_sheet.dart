import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:bnpb/main.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/widgets/contact_multi_select.dart';
import 'package:bnpb/widgets/crisp_toast.dart';

/// A bottom sheet for reviewing, editing, and confirming [CandidateInteraction]s
/// staged from a time tracking export before importing them into BNPB.
class TimeTrackerStagingSheet extends StatefulWidget {
  final List<CandidateInteraction> candidates;
  final List<Contact> contacts;
  final ValueChanged<List<CandidateInteraction>> onConfirm;
  final Future<void> Function(List<String>)? onDismissCandidates;
  final Future<void> Function(List<String>)? onRestoreCandidates;
  final VoidCallback? onDismiss;

  const TimeTrackerStagingSheet({
    super.key,
    required this.candidates,
    required this.contacts,
    required this.onConfirm,
    this.onDismissCandidates,
    this.onRestoreCandidates,
    this.onDismiss,
  });

  @override
  State<TimeTrackerStagingSheet> createState() =>
      _TimeTrackerStagingSheetState();
}

class _TimeTrackerStagingSheetState extends State<TimeTrackerStagingSheet> {
  late List<CandidateInteraction> _items;
  // Filter state: null = All, 'unassigned' = no contact, else a contact id.
  String? _filter;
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
  }

  @override
  void dispose() {
    _undoTimer?.cancel();
    super.dispose();
  }

  int get _selectedCount => _items.where((e) => e.selected).length;

  int get _unassignedCount =>
      _items.where((e) => e.matchedContactIds.isEmpty).length;

  List<CandidateInteraction> get _filteredItems {
    if (_filter == null) return _items;
    if (_filter == 'unassigned') {
      return _items.where((e) => e.matchedContactIds.isEmpty).toList();
    }
    return _items.where((e) => e.matchedContactIds.contains(_filter)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final dateFormat = DateFormat('MMM d, yyyy  h:mm a');

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.timer_outlined, color: colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Time Tracking Staging Queue',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        widget.onDismiss?.call();
                        Navigator.of(context).maybePop();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Review detected records from your time tracking export before adding to BNPB history.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.secondaryText,
                  ),
                ),
                const Divider(height: 20),
                _buildFilterRow(theme),
                const SizedBox(height: 8),
                Expanded(
                  child: _filteredItems.isEmpty
                      ? Center(
                          child: Text(
                            _items.isEmpty
                                ? 'No records left to review'
                                : 'No records match this filter',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.secondaryText,
                            ),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: _filteredItems.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final item = _filteredItems[index];
                            return _buildCandidateTile(
                              item,
                              dateFormat,
                              theme,
                            );
                          },
                        ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.clear_all, size: 18),
                      label: const Text('Dismiss all unassigned'),
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.secondaryText,
                      ),
                      onPressed: _unassignedCount > 0
                          ? _confirmDismissAllUnassigned
                          : null,
                    ),
                    const Spacer(),
                  ],
                ),
                Row(
                  children: [
                    TextButton(
                      onPressed: () {
                        widget.onDismiss?.call();
                        Navigator.of(context).maybePop();
                      },
                      child: const Text('Later'),
                    ),
                    const Spacer(),
                    ElevatedButton(
                      onPressed:
                          _selectedCount > 0 ? _confirmImportSelected : null,
                      child: Text('Import $_selectedCount Selected'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_lastDismissed != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: _buildUndoSnackBar(theme),
            ),
        ],
      ),
    );
  }

  Widget _buildUndoSnackBar(ThemeData theme) {
    final dismissedCount = _lastDismissed?.length ?? 0;
    final message = dismissedCount == 1
        ? 'Record dismissed'
        : '$dismissedCount records dismissed';
    return Material(
      elevation: 6,
      color: theme.colorScheme.inverseSurface,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onInverseSurface,
                ),
              ),
            ),
            TextButton(
              onPressed: _undoLastDismiss,
              child: Text(
                'UNDO',
                style: TextStyle(
                  color: theme.colorScheme.onInverseSurface,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterRow(ThemeData theme) {
    final contacts = widget.contacts;
    // Contacts that actually appear in the queue.
    final matchedIds = <String>{
      for (final item in _items) ...item.matchedContactIds,
    };
    final relevantContacts =
        contacts.where((c) => matchedIds.contains(c.id)).toList();

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _filterChip(
            label: 'All (${_items.length})',
            selected: _filter == null,
            onSelected: () => setState(() => _filter = null),
          ),
          _filterChip(
            label: 'Unassigned',
            selected: _filter == 'unassigned',
            onSelected: () => setState(() => _filter = 'unassigned'),
          ),
          for (final contact in relevantContacts)
            _filterChip(
              label: contact.fullName.isNotEmpty
                  ? contact.fullName
                  : contact.firstName,
              selected: _filter == contact.id,
              onSelected: () => setState(() => _filter = contact.id),
            ),
        ],
      ),
    );
  }

  Widget _filterChip({
    required String label,
    required bool selected,
    required VoidCallback onSelected,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FilterChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: selected,
        onSelected: (_) => onSelected(),
      ),
    );
  }

  Widget _buildCandidateTile(
    CandidateInteraction item,
    DateFormat dateFormat,
    ThemeData theme,
  ) {
    // Find matched contact names
    final matchedContacts = widget.contacts
        .where((c) => item.matchedContactIds.contains(c.id))
        .toList();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: item.selected,
            onChanged: (val) {
              setState(() {
                item.selected = val ?? false;
              });
            },
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.summary,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      tooltip: 'Edit summary',
                      onPressed: () => _editCandidate(item),
                    ),
                    IconButton(
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      tooltip: 'Import this item',
                      onPressed: () => _commitSingle(item),
                    ),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline, size: 18),
                      tooltip: 'Dismiss this item',
                      onPressed: () => _dismissCandidate(item),
                    ),
                  ],
                ),
                Text(
                  '${dateFormat.format(item.occurredAt ?? DateTime(0))} (${item.durationMinutes ?? 0}m)',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.secondaryText,
                  ),
                ),
                if (item.possibleDuplicateOf != null) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: Colors.amber.shade700,
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 14,
                          color: Colors.amber.shade800,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            item.duplicateReason ??
                                'Possible duplicate of existing interaction',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.amber.shade900,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final contact in matchedContacts)
                      Chip(
                        label: Text(
                          contact.fullName.isNotEmpty
                              ? contact.fullName
                              : contact.firstName,
                          style: const TextStyle(fontSize: 12),
                        ),
                        avatar: const CircleAvatar(
                          radius: 10,
                          child: Icon(Icons.person, size: 12),
                        ),
                        deleteIcon: const Icon(Icons.close, size: 14),
                        onDeleted: () {
                          setState(() {
                            item.matchedContactIds.remove(contact.id);
                          });
                        },
                      ),
                    ActionChip(
                      label: const Text(
                        '+ Add Contact',
                        style: TextStyle(fontSize: 12),
                      ),
                      onPressed: () => _pickContact(item),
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

  Future<void> _editCandidate(CandidateInteraction item) async {
    final controller = TextEditingController(text: item.summary);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Summary'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: 'Summary'),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (confirmed == true && controller.text.trim().isNotEmpty) {
      setState(() {
        item.summary = controller.text.trim();
      });
    }
  }

  Future<void> _pickContact(CandidateInteraction item) async {
    final selectedIds = await ContactMultiSelect.show(
      context,
      contacts: widget.contacts,
      initialSelectedIds: item.matchedContactIds.toSet(),
      title: 'Select Attendees',
    );

    if (selectedIds != null) {
      setState(() {
        item.matchedContactIds = selectedIds;
      });
    }
  }

  void _commitSingle(CandidateInteraction item) {
    widget.onConfirm([item]);
    setState(() {
      _items.removeWhere((e) => e.fingerprint == item.fingerprint);
    });
    if (_items.isEmpty) {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _confirmImportSelected() async {
    final count = _selectedCount;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import selected?'),
        content: Text('Add $count record(s) to your BNPB interaction history?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Import'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final confirmedItems = _items.where((e) => e.selected).toList();
    widget.onConfirm(confirmedItems);
    Navigator.of(context).maybePop();
  }

  Future<void> _confirmDismissAllUnassigned() async {
    final unassigned =
        _items.where((e) => e.matchedContactIds.isEmpty).toList();
    if (unassigned.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Dismiss unassigned?'),
        content: Text(
          'Dismiss ${unassigned.length} record(s) with no contact? '
          'They will not be suggested again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Dismiss'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    await _dismissItems(unassigned);
  }

  Future<void> _dismissItems(List<CandidateInteraction> items) async {
    if (items.isEmpty) return;
    final fingerprints = items.map((e) => e.fingerprint).toList();
    try {
      await widget.onDismissCandidates?.call(fingerprints);
    } catch (e) {
      if (mounted) {
        CrispToast.show(context, 'Could not dismiss the record: $e');
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      final dismissed = fingerprints.toSet();
      _items.removeWhere((e) => dismissed.contains(e.fingerprint));
      _lastDismissed = items;
    });
    _undoTimer?.cancel();
    _undoTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _lastDismissed = null);
    });
  }

  Future<void> _dismissCandidate(CandidateInteraction item) =>
      _dismissItems([item]);

  Future<void> _undoLastDismiss() async {
    final restored = _lastDismissed;
    if (restored == null || restored.isEmpty) return;
    _undoTimer?.cancel();
    final fingerprints = restored.map((e) => e.fingerprint).toList();
    try {
      await widget.onRestoreCandidates?.call(fingerprints);
    } catch (e) {
      if (mounted) {
        CrispToast.show(context, 'Could not restore the record: $e');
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
