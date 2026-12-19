import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../main.dart' show CrispColorScheme;
import '../models/contact.dart';
import 'add_people_to_prayer_list_sheet.dart' show CircleInitials;

/// True when [a] and [b] fall on the same local calendar day.
bool isSamePrayedDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// "Prayed 3× · last Dec 17" style summary for a person's prayed days.
String prayedRecord(List<DateTime> dates, {DateTime? now}) {
  if (dates.isEmpty) return 'Not prayed for yet';
  final today = now ?? DateTime.now();
  final last = dates.last;
  final when = isSamePrayedDay(last, today) ? 'today' : DateFormat.MMMd().format(last);
  return 'Prayed ${dates.length}× · last $when';
}

/// Bottom sheet with a person's Prayed button, count and date history.
class ContactPrayedSheet extends StatefulWidget {
  const ContactPrayedSheet({
    super.key,
    required this.contact,
    required this.dates,
    required this.onToggle,
    required this.onOpenProfile,
  });

  final Contact contact;

  /// Days prayed for, ascending.
  final List<DateTime> dates;

  /// Toggles today and returns the updated days, ascending.
  final Future<List<DateTime>> Function() onToggle;

  final VoidCallback onOpenProfile;

  static Future<void> show(
    BuildContext context, {
    required Contact contact,
    required List<DateTime> dates,
    required Future<List<DateTime>> Function() onToggle,
    required VoidCallback onOpenProfile,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ContactPrayedSheet(
        contact: contact,
        dates: dates,
        onToggle: onToggle,
        onOpenProfile: onOpenProfile,
      ),
    );
  }

  @override
  State<ContactPrayedSheet> createState() => _ContactPrayedSheetState();
}

class _ContactPrayedSheetState extends State<ContactPrayedSheet> {
  late List<DateTime> _dates = widget.dates;
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  bool _busy = false;
  bool _showAll = false;

  bool get _prayedToday =>
      _dates.isNotEmpty && isSamePrayedDay(_dates.last, DateTime.now());

  Future<void> _toggle() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final dates = await widget.onToggle();
      if (!mounted) return;
      setState(() => _dates = dates);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _shiftMonth(int delta) {
    setState(() => _month = DateTime(_month.year, _month.month + delta));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final prayed = _prayedToday;
    final monthCount = _dates
        .where((d) => d.year == now.year && d.month == now.month)
        .length;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleInitials(initials: widget.contact.initials, size: 52),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.contact.fullName,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      prayedRecord(_dates, now: now),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: scheme.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 52,
            child: prayed
                ? FilledButton.icon(
                    onPressed: _busy ? null : _toggle,
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('Prayed today · Undo'),
                  )
                : OutlinedButton.icon(
                    onPressed: _busy ? null : _toggle,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: scheme.greenTint,
                      foregroundColor: scheme.primary,
                      side: BorderSide(
                        color: scheme.primary.withValues(alpha: 0.2),
                      ),
                    ),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Mark prayed today'),
                  ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _Stat(value: '${_dates.length}', label: 'times in all'),
              const SizedBox(width: 8),
              _Stat(
                value: '$monthCount',
                label: 'in ${DateFormat.MMMM().format(now)}',
              ),
              const SizedBox(width: 8),
              _Stat(
                value: _dates.isEmpty
                    ? '—'
                    : DateFormat.MMMd().format(_dates.first),
                label: 'first prayed',
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  DateFormat.yMMMM().format(_month),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Previous month',
                onPressed: () => _shiftMonth(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed: () => _shiftMonth(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          _MonthGrid(month: _month, dates: _dates, today: now),
          const SizedBox(height: 12),
          ..._buildHistory(scheme, now),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onOpenProfile();
            },
            icon: const Icon(Icons.person_outline, size: 18),
            label: const Text('Open profile'),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildHistory(ColorScheme scheme, DateTime now) {
    if (_dates.isEmpty) return const [];
    final newestFirst = _dates.reversed.toList();
    final visible = _showAll ? newestFirst : newestFirst.take(5).toList();
    final format = DateFormat('EEE, MMM d, y');
    return [
      for (final date in visible)
        Container(
          height: 44,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: scheme.hairline)),
          ),
          alignment: Alignment.centerLeft,
          child: Text(
            isSamePrayedDay(date, now) ? 'Today' : format.format(date),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ),
      if (newestFirst.length > 5)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _showAll = !_showAll),
            child: Text(
              _showAll ? 'Show fewer' : 'Show all ${newestFirst.length} dates',
            ),
          ),
        ),
    ];
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.surfaceTint,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: scheme.secondaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sunday-first month grid; prayed days are filled, today is ringed.
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.dates,
    required this.today,
  });

  final DateTime month;
  final List<DateTime> dates;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final leading = DateTime(month.year, month.month, 1).weekday % 7;
    final prayedDays = {
      for (final d in dates)
        if (d.year == month.year && d.month == month.month) d.day,
    };
    final cellCount = ((leading + daysInMonth + 6) ~/ 7) * 7;

    return Column(
      children: [
        Row(
          children: [
            for (final label in const ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
              Expanded(
                child: Center(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: scheme.secondaryText,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (var row = 0; row < cellCount ~/ 7; row++)
          Row(
            children: [
              for (var col = 0; col < 7; col++)
                Expanded(
                  child: _DayCell(
                    day: row * 7 + col - leading + 1,
                    daysInMonth: daysInMonth,
                    prayed: prayedDays.contains(row * 7 + col - leading + 1),
                    isToday: isSamePrayedDay(
                      today,
                      DateTime(
                        month.year,
                        month.month,
                        row * 7 + col - leading + 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.daysInMonth,
    required this.prayed,
    required this.isToday,
  });

  final int day;
  final int daysInMonth;
  final bool prayed;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    if (day < 1 || day > daysInMonth) return const SizedBox(height: 38);
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 38,
      child: Center(
        child: Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: prayed ? scheme.primary : null,
            border: isToday
                ? Border.all(color: scheme.onSurface, width: 2)
                : null,
          ),
          child: Text(
            '$day',
            semanticsLabel: prayed ? '$day, prayed' : '$day',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: prayed ? scheme.onPrimary : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
