import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../main.dart';
import '../models/contact.dart';
import 'contact_avatar.dart';
import 'crisp_toast.dart';
import 'quick_create_contact_dialog.dart';

/// A search-and-pick sheet for choosing contacts.
///
/// The search box and the "Add … to contacts" button stay put at the top and
/// the picked people stay put at the bottom, so nothing moves while picking.
/// Picking or adding someone keeps the search text and results; the text is
/// replaced by the next thing typed after tapping the search box.
class ContactMultiSelect extends StatefulWidget {
  const ContactMultiSelect({
    super.key,
    required this.contacts,
    this.initialSelectedIds = const {},
    this.title = 'Who were you with?',
    this.subtitle,
    this.suggestedName,
    this.onContactCreated,
  });

  final List<Contact> contacts;
  final Set<String> initialSelectedIds;
  final String title;
  final String? subtitle;

  /// A name that isn't a contact yet: offered for adding, and used to list
  /// people with a similar first name first.
  final String? suggestedName;

  /// Called for every contact added here, even when the sheet is cancelled.
  final ValueChanged<Contact>? onContactCreated;

  static Future<List<String>?> show(
    BuildContext context, {
    required List<Contact> contacts,
    Set<String> initialSelectedIds = const {},
    String title = 'Who were you with?',
    String? subtitle,
    String? suggestedName,
    ValueChanged<Contact>? onContactCreated,
  }) {
    return showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => ContactMultiSelect(
        contacts: contacts,
        initialSelectedIds: initialSelectedIds,
        title: title,
        subtitle: subtitle,
        suggestedName: suggestedName,
        onContactCreated: onContactCreated,
      ),
    );
  }

  @override
  State<ContactMultiSelect> createState() => _ContactMultiSelectState();
}

class _ContactMultiSelectState extends State<ContactMultiSelect> {
  final TextEditingController _searchController = TextEditingController();
  late final List<Contact> _contacts = List.of(widget.contacts)
    ..sort(_byDisplayName);
  late final Set<String> _selectedIds = Set.of(widget.initialSelectedIds);
  late String? _suggestedName = widget.suggestedName;
  String _query = '';
  bool _replaceOnTap = false;
  bool _isAdding = false;

  static int _byDisplayName(Contact a, Contact b) =>
      a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      final query = _searchController.text.trim();
      if (_query != query) {
        setState(() {
          _query = query;
          _replaceOnTap = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Highlights the search text so typing replaces it. Without focus the
  /// highlight waits for the next tap on the search box.
  void _offerNextSearch() {
    _replaceOnTap = true;
    _selectSearchText();
  }

  void _selectSearchText() {
    _searchController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _searchController.text.length,
    );
  }

  void _toggle(Contact contact) {
    setState(() {
      if (!_selectedIds.remove(contact.id)) _selectedIds.add(contact.id);
      _offerNextSearch();
    });
  }

  Future<void> _addToContacts(String name) async {
    if (_isAdding) return;
    setState(() => _isAdding = true);
    try {
      final parts = splitName(name);
      final contact = await createQuickContact(
        firstName: parts.first,
        lastName: parts.last,
      );
      widget.onContactCreated?.call(contact);
      if (!mounted) return;
      setState(() {
        _contacts
          ..add(contact)
          ..sort(_byDisplayName);
        _selectedIds.add(contact.id);
        if (name == _suggestedName) _suggestedName = null;
        _offerNextSearch();
      });
      CrispToast.show(context, '${contact.displayName} added to contacts');
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error adding contact from picker: ${e.runtimeType}');
      }
      if (mounted) CrispToast.show(context, 'Could not add the contact');
    } finally {
      if (mounted) setState(() => _isAdding = false);
    }
  }

  /// The name the add button offers: what is typed, or the suggested name.
  String? get _nameToAdd {
    if (_query.isEmpty) return _suggestedName;
    final query = _query.toLowerCase();
    if (_contacts.any((c) => c.displayName.toLowerCase() == query)) return null;
    return _query
        .split(RegExp(r'\s+'))
        .map((w) => w.characters.first.toUpperCase() + w.substring(1))
        .join(' ');
  }

  static bool _hasWordStartingWith(Contact contact, String prefix) =>
      '${contact.fullName} ${contact.nickname ?? ''}'
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .any((word) => word.startsWith(prefix));

  List<(String, List<Contact>)> get _sections {
    if (_query.isNotEmpty) {
      final query = _query.toLowerCase();
      final matches = _contacts.where(
        (c) =>
            c.fullName.toLowerCase().contains(query) ||
            (c.nickname?.toLowerCase().contains(query) ?? false),
      );
      return [
        (
          'Matches',
          [
            ...matches.where((c) => _hasWordStartingWith(c, query)),
            ...matches.where((c) => !_hasWordStartingWith(c, query)),
          ],
        ),
      ];
    }

    final suggested = widget.suggestedName;
    final similar = <Contact>[];
    if (suggested != null) {
      final prefix =
          suggested.toLowerCase().split(' ').first.characters.take(3);
      similar.addAll(
        _contacts.where((c) => _hasWordStartingWith(c, prefix.string)),
      );
    }
    final recent = _contacts.where((c) => c.interactions.isNotEmpty).toList()
      ..sort(
        (a, b) => b.interactions.first.occurredAt
            .compareTo(a.interactions.first.occurredAt),
      );
    return [
      ('Similar to $suggested', similar),
      ('Recent', recent.take(3).toList()),
      ('All contacts', _contacts),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mediaQuery = MediaQuery.of(context);
    final nameToAdd = _nameToAdd;
    final rows = <Object>[
      for (final (label, contacts) in _sections)
        if (contacts.isNotEmpty) ...[label, ...contacts],
    ];

    return Padding(
      padding: EdgeInsets.only(bottom: mediaQuery.viewInsets.bottom),
      child: SizedBox(
        height: mediaQuery.size.height * 0.9,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(theme),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _searchController,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.search,
                    onTap: () {
                      if (!_replaceOnTap) return;
                      _replaceOnTap = false;
                      _selectSearchText();
                    },
                    decoration: InputDecoration(
                      hintText: 'Search or type a new name',
                      suffixIcon: _query.isEmpty
                          ? null
                          : TextButton(
                              onPressed: _searchController.clear,
                              child: const Text('Clear'),
                            ),
                    ),
                  ),
                  if (nameToAdd != null) ...[
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        alignment: Alignment.centerLeft,
                        backgroundColor: colorScheme.greenTint,
                        foregroundColor: colorScheme.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      icon: const Icon(Icons.person_add_outlined, size: 20),
                      label: Text('Add $nameToAdd to contacts'),
                      onPressed:
                          _isAdding ? null : () => _addToContacts(nameToAdd),
                    ),
                  ],
                ],
              ),
            ),
            Divider(height: 1, color: colorScheme.cardBorder),
            Expanded(
              child: rows.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'No contact matches. '
                        'Use the button above to add this name.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colorScheme.secondaryText,
                        ),
                      ),
                    )
                  : ListView.builder(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: rows.length,
                      itemBuilder: (context, index) => switch (rows[index]) {
                        final Contact contact => _buildContact(contact),
                        final label => Padding(
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 2),
                            child: Text(
                              '$label',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colorScheme.secondaryText,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      },
                    ),
            ),
            Divider(height: 1, color: colorScheme.cardBorder),
            _buildPicked(theme),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.title,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (widget.subtitle != null)
                Text(
                  widget.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.secondaryText,
                  ),
                ),
            ],
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _buildContact(Contact contact) {
    final location = contact.location ?? '';
    return CheckboxListTile(
      value: _selectedIds.contains(contact.id),
      onChanged: (_) => _toggle(contact),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      secondary: ContactAvatar(contact: contact, radius: 18),
      title: Text(contact.displayName),
      subtitle: location.isEmpty ? null : Text(location),
    );
  }

  Widget _buildPicked(ThemeData theme) {
    final picked = _contacts.where((c) => _selectedIds.contains(c.id)).toList();
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 48,
              child: picked.isEmpty
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'No one picked yet',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.secondaryText,
                        ),
                      ),
                    )
                  : ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final contact in picked)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: InputChip(
                              label: Text(contact.displayName),
                              deleteButtonTooltipMessage:
                                  'Remove ${contact.displayName}',
                              onDeleted: () => setState(
                                () => _selectedIds.remove(contact.id),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 6),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
              ),
              onPressed: picked.isEmpty
                  ? null
                  : () => Navigator.pop(
                        context,
                        [for (final contact in picked) contact.id],
                      ),
              child: Text(
                switch (picked.length) {
                  0 => 'Pick someone to continue',
                  1 => 'Use 1 person',
                  final n => 'Use $n people',
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
