import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../main.dart'; // To access CrispColorScheme extension on ColorScheme
import '../models/prayer_request.dart';

/// One request in the prayer diary: its status, the request, then who it is
/// for and its prayer record beside the quick actions (pending) or above its
/// outcome (closed).
///
/// Answering or archiving first expands an inline, optional comment field;
/// the status change is only sent once the user confirms it.
class PrayerDiaryCard extends StatefulWidget {
  const PrayerDiaryCard({
    super.key,
    required this.request,
    required this.names,
    required this.initials,
    required this.prayedDates,
    required this.onOpen,
    required this.onTogglePrayed,
    required this.onSetStatus,
    required this.onEditNote,
    this.now,
  });

  final PrayerRequest request;

  /// Participant names, already joined for display.
  final String names;

  /// One entry per participant with a known contact.
  final List<String> initials;

  /// Days this request was prayed for, ascending.
  final List<DateTime> prayedDates;

  final VoidCallback onOpen;
  final VoidCallback onTogglePrayed;

  /// Moves the request to a status; [comment] is null when left blank.
  final Future<void> Function(PrayerRequestStatus status, String? comment)
      onSetStatus;

  /// Updates the outcome note without changing status or dates.
  final Future<void> Function(String? note) onEditNote;

  /// Overrides "today" for tests.
  final DateTime? now;

  @override
  State<PrayerDiaryCard> createState() => _PrayerDiaryCardState();
}

class _PrayerDiaryCardState extends State<PrayerDiaryCard> {
  final TextEditingController _comment = TextEditingController();

  /// The status being composed (answered or archived), or null when the
  /// comment field is closed.
  PrayerRequestStatus? _composing;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  void _startComposing(PrayerRequestStatus status) {
    _comment.clear();
    setState(() => _composing = status);
  }

  Future<void> _editNote() async {
    final request = widget.request;
    final answered = request.status == PrayerRequestStatus.answered;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _NoteEditorDialog(
        title: answered ? 'Edit answer note' : 'Edit archive note',
        hint: answered ? 'How was it answered?' : 'Why was it archived?',
        initialText: request.reflectionNotes ?? '',
      ),
    );
    if (result == null) return;
    await widget.onEditNote(result.isEmpty ? null : result);
  }

  Future<void> _confirm() async {
    final status = _composing!;
    final text = _comment.text.trim();
    setState(() => _composing = null);
    await widget.onSetStatus(status, text.isEmpty ? null : text);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final request = widget.request;
    final isPending = request.status == PrayerRequestStatus.pending;

    return Material(
      type: MaterialType.transparency,
      child: isPending && _composing == null
          // The 48px action targets already pad the bottom and right edges.
          ? Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 4, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: _buildHeader(colorScheme),
                  ),
                  const SizedBox(height: 4),
                  _buildInfoAndActions(colorScheme),
                ],
              ),
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(colorScheme),
                  const SizedBox(height: 4),
                  _buildInfo(colorScheme),
                  const SizedBox(height: 10),
                  if (isPending)
                    _buildComposer(colorScheme)
                  else
                    _buildOutcome(colorScheme),
                ],
              ),
            ),
    );
  }

  /// Who the request is for, with its prayer record underneath.
  Widget _buildInfo(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildParticipants(colorScheme),
        const SizedBox(height: 2),
        _buildRecord(colorScheme),
      ],
    );
  }

  /// The info beside the actions, or above them once text is enlarged so far
  /// that the two no longer fit side by side.
  Widget _buildInfoAndActions(ColorScheme colorScheme) {
    final info = _buildInfo(colorScheme);
    final actions = _buildActions(colorScheme);
    if (MediaQuery.textScalerOf(context).scale(13) > 24) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [info, actions],
      );
    }
    return Row(
      children: [
        Expanded(child: info),
        const SizedBox(width: 8),
        actions,
      ],
    );
  }

  Widget _buildHeader(ColorScheme colorScheme) {
    final request = widget.request;
    final (pillLabel, pillBg, pillFg) = switch (request.status) {
      PrayerRequestStatus.pending => (
          'Praying',
          colorScheme.dangerTint,
          // Plain error on its tint is just under 4.5:1 at this size.
          Color.lerp(colorScheme.error, colorScheme.onSurface, 0.2)!,
        ),
      PrayerRequestStatus.answered => (
          'Answered',
          colorScheme.greenTint,
          colorScheme.primary,
        ),
      PrayerRequestStatus.archived => (
          'Archived',
          colorScheme.surfaceTint,
          colorScheme.secondaryText,
        ),
    };
    final category = request.category?.trim() ?? '';
    final requested = 'Requested ${_formatDay(request.requestedAt)}';
    final meta = category.isEmpty ? requested : '$category · $requested';

    // Status, date and request open the details as one 48px-tall target.
    return InkWell(
      onTap: widget.onOpen,
      borderRadius: BorderRadius.circular(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: pillBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  pillLabel,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                    color: pillFg,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  meta,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.secondaryText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(
              request.description,
              style: TextStyle(
                fontSize: 15,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildParticipants(ColorScheme colorScheme) {
    final isGeneral = widget.request.participantIds.isEmpty;
    final initials = widget.initials.isEmpty ? const ['?'] : widget.initials;

    Widget avatar(Widget child) => Container(
          width: 24,
          height: 24,
          margin: const EdgeInsets.only(right: 4),
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: colorScheme.primary,
            borderRadius: BorderRadius.circular(7),
          ),
          child: FittedBox(fit: BoxFit.scaleDown, child: child),
        );

    return Row(
      children: [
        if (isGeneral)
          avatar(
            Icon(
              Icons.self_improvement_outlined,
              size: 16,
              color: colorScheme.onPrimary,
            ),
          )
        else
          for (final value in initials.take(3))
            avatar(
              Text(
                value,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onPrimary,
                ),
              ),
            ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            widget.names,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              height: 1.25,
              fontWeight: FontWeight.w600,
              color: colorScheme.secondaryText,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRecord(ColorScheme colorScheme) {
    final dates = widget.prayedDates;
    final record = dates.isEmpty
        ? 'Not prayed for yet'
        : 'Prayed ${dates.length}× · '
            '${_prayedToday ? 'today' : 'last ${_formatDay(dates.last)}'}';

    return Row(
      children: [
        Icon(
          dates.isEmpty ? Icons.schedule : Icons.check_circle_outline,
          size: 14,
          color:
              dates.isEmpty ? colorScheme.secondaryText : colorScheme.primary,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            record,
            style: TextStyle(
              fontSize: 12,
              height: 1.25,
              fontWeight: FontWeight.w700,
              color: colorScheme.secondaryText,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOutcome(ColorScheme colorScheme) {
    final request = widget.request;
    final answered = request.status == PrayerRequestStatus.answered;
    final at = answered ? request.answeredAt : request.archivedAt;
    final label = [
      answered ? 'Answered' : 'Archived',
      if (at != null) _formatDay(at),
    ].join(' ');
    final comment = request.reflectionNotes?.trim() ?? '';

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 10),
      decoration: BoxDecoration(
        color: answered ? colorScheme.greenTint : colorScheme.surfaceTint,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: answered
                        ? colorScheme.primary
                        : colorScheme.secondaryText,
                  ),
                ),
              ),
              IconButton(
                onPressed: _editNote,
                tooltip: 'Edit note',
                icon: Icon(
                  Icons.edit_outlined,
                  size: 18,
                  color: colorScheme.iconColor,
                ),
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                padding: EdgeInsets.zero,
              ),
              TextButton(
                onPressed: () =>
                    widget.onSetStatus(PrayerRequestStatus.pending, null),
                style: TextButton.styleFrom(
                  foregroundColor: colorScheme.primary,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: _buttonTextStyle(12),
                ),
                child: const Text('Reopen'),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: InkWell(
              onTap: _editNote,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  comment.isEmpty ? 'Add a note' : comment,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: comment.isEmpty
                        ? colorScheme.secondaryText
                        : colorScheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComposer(ColorScheme colorScheme) {
    final answering = _composing == PrayerRequestStatus.answered;
    final confirmBg = answering ? colorScheme.primary : colorScheme.iconColor;
    final confirmFg = answering ? colorScheme.onPrimary : colorScheme.surface;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          answering ? 'How was it answered?' : 'Why archive it?',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _comment,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(fontSize: 14, height: 1.45),
          decoration: const InputDecoration(hintText: 'Optional comment'),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(
              onPressed: () => setState(() => _composing = null),
              style: _buttonStyle(
                colorScheme,
                bg: colorScheme.surface,
                fg: colorScheme.onSurface,
                border: colorScheme.cardBorder,
              ),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _confirm,
              style: _buttonStyle(
                colorScheme,
                bg: confirmBg,
                fg: confirmFg,
                border: confirmBg,
              ),
              child: Text(answering ? 'Mark answered' : 'Archive'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActions(ColorScheme colorScheme) {
    final prayed = _prayedToday;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label:
              prayed ? 'Prayed today. Tap to undo.' : 'Pray for this request.',
          toggled: prayed,
          button: true,
          child: ExcludeSemantics(
            child: OutlinedButton.icon(
              onPressed: widget.onTogglePrayed,
              // The record beside the button already reads "today".
              icon: prayed ? const Icon(Icons.check, size: 16) : null,
              label: Text(prayed ? 'Undo' : 'Pray'),
              style: _buttonStyle(
                colorScheme,
                bg: prayed ? colorScheme.primary : colorScheme.greenTint,
                fg: prayed ? colorScheme.onPrimary : colorScheme.primary,
                border: prayed
                    ? colorScheme.primary
                    : colorScheme.primary.withValues(alpha: 0.2),
              ),
            ),
          ),
        ),
        PopupMenuButton<PrayerRequestStatus>(
          tooltip: 'More prayer actions',
          icon: Icon(Icons.more_horiz, color: colorScheme.iconColor),
          onSelected: _startComposing,
          itemBuilder: (context) => const [
            PopupMenuItem(
              value: PrayerRequestStatus.answered,
              child: Text('Mark answered'),
            ),
            PopupMenuItem(
              value: PrayerRequestStatus.archived,
              child: Text('Archive'),
            ),
          ],
        ),
      ],
    );
  }

  ButtonStyle _buttonStyle(
    ColorScheme colorScheme, {
    required Color bg,
    required Color fg,
    required Color border,
  }) {
    return OutlinedButton.styleFrom(
      backgroundColor: bg,
      foregroundColor: fg,
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      side: BorderSide(color: border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
      textStyle: _buttonTextStyle(12.5),
    );
  }

  /// A button's text style replaces the theme's, so one without a font family
  /// falls back to the platform font. Starting from the theme keeps the app's.
  TextStyle? _buttonTextStyle(double fontSize) =>
      Theme.of(context).textTheme.labelLarge?.copyWith(
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
          );

  DateTime get _today => widget.now ?? DateTime.now();

  bool get _prayedToday {
    if (widget.prayedDates.isEmpty) return false;
    final last = widget.prayedDates.last;
    final today = _today;
    return last.year == today.year &&
        last.month == today.month &&
        last.day == today.day;
  }

  /// "Nov 3", with the year added when it isn't this year.
  String _formatDay(DateTime date) {
    final format =
        date.year == _today.year ? DateFormat.MMMd() : DateFormat.yMMMd();
    return format.format(date);
  }
}

class _NoteEditorDialog extends StatefulWidget {
  const _NoteEditorDialog({
    required this.title,
    required this.hint,
    required this.initialText,
  });

  final String title;
  final String hint;
  final String initialText;

  @override
  State<_NoteEditorDialog> createState() => _NoteEditorDialogState();
}

class _NoteEditorDialogState extends State<_NoteEditorDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: widget.hint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(''),
          child: const Text('Clear'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
