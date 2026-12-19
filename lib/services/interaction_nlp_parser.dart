import 'package:intl/intl.dart';

/// Deterministic natural-language parsing for the quick Log interaction field.
///
/// This is a rule-based parser, not an in-app AI model: it recognizes common
/// date, time, duration, and medium phrases ("yesterday at 3pm", "for 30 min",
/// "called") and returns the remaining text for the summary.
class InteractionNlpResult {
  const InteractionNlpResult({
    this.occurredAt,
    this.durationMinutes,
    this.medium,
    required this.cleanedText,
  });

  final DateTime? occurredAt;
  final int? durationMinutes;
  final String? medium;
  final String cleanedText;

  bool get hasDetails =>
      occurredAt != null || durationMinutes != null || medium != null;
}

class InteractionNlpParser {
  InteractionNlpParser._();

  static const Map<String, int> _weekdays = {
    'monday': DateTime.monday,
    'mon': DateTime.monday,
    'tuesday': DateTime.tuesday,
    'tue': DateTime.tuesday,
    'tues': DateTime.tuesday,
    'wednesday': DateTime.wednesday,
    'wed': DateTime.wednesday,
    'thursday': DateTime.thursday,
    'thu': DateTime.thursday,
    'thur': DateTime.thursday,
    'thurs': DateTime.thursday,
    'friday': DateTime.friday,
    'fri': DateTime.friday,
    'saturday': DateTime.saturday,
    'sat': DateTime.saturday,
    'sunday': DateTime.sunday,
    'sun': DateTime.sunday,
  };

  static const Map<String, int> _months = {
    'jan': 1,
    'january': 1,
    'feb': 2,
    'february': 2,
    'mar': 3,
    'march': 3,
    'apr': 4,
    'april': 4,
    'may': 5,
    'jun': 6,
    'june': 6,
    'jul': 7,
    'july': 7,
    'aug': 8,
    'august': 8,
    'sep': 9,
    'sept': 9,
    'september': 9,
    'oct': 10,
    'october': 10,
    'nov': 11,
    'november': 11,
    'dec': 12,
    'december': 12,
  };

  /// Parses [input] relative to [now] (local time by default).
  static InteractionNlpResult parse(String input, {DateTime? now}) {
    final reference = now ?? DateTime.now();
    var text = input.trim();
    if (text.isEmpty) {
      return const InteractionNlpResult(cleanedText: '');
    }

    DateTime? date;
    int? hour;
    int? minute;
    int? duration;
    String? medium;

    // 1. "2 hours ago" / "30 minutes ago" is a point in time.
    final agoMatch = RegExp(
      r'\b(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)\s+ago\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (agoMatch != null) {
      final amount = double.tryParse(agoMatch.group(1)!) ?? 0;
      final unit = agoMatch.group(2)!.toLowerCase();
      final delta = unit.startsWith('h')
          ? Duration(minutes: (amount * 60).round())
          : Duration(minutes: amount.round());
      final parsed = reference.subtract(delta);
      date = DateTime(parsed.year, parsed.month, parsed.day);
      hour = parsed.hour;
      minute = parsed.minute;
      text = _remove(text, agoMatch.start, agoMatch.end);
    }

    // 2. Explicit dates: ISO, month name, or M/D.
    if (date == null) {
      final iso = RegExp(r'\b(\d{4})-(\d{1,2})-(\d{1,2})\b').firstMatch(text);
      if (iso != null) {
        date = _safeDate(
          int.parse(iso.group(1)!),
          int.parse(iso.group(2)!),
          int.parse(iso.group(3)!),
        );
        text = _remove(text, iso.start, iso.end);
      }
    }
    if (date == null) {
      final named = RegExp(
        r'\b(' +
            _months.keys.join('|') +
            r')\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s*(\d{4}))?\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (named != null) {
        final month = _months[named.group(1)!.toLowerCase()];
        final day = int.tryParse(named.group(2)!);
        final year = int.tryParse(named.group(3) ?? '') ?? reference.year;
        if (month != null && day != null) {
          date = _safeDate(year, month, day);
        }
        if (date != null) text = _remove(text, named.start, named.end);
      }
    }
    if (date == null) {
      final numeric =
          RegExp(r'\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b').firstMatch(text);
      if (numeric != null) {
        final month = int.tryParse(numeric.group(1)!);
        final day = int.tryParse(numeric.group(2)!);
        var year = int.tryParse(numeric.group(3) ?? '') ?? reference.year;
        if (year < 100) year += 2000;
        if (month != null && day != null) date = _safeDate(year, month, day);
        if (date != null) text = _remove(text, numeric.start, numeric.end);
      }
    }

    // 3. Relative day words.
    if (date == null) {
      final relative = RegExp(
        r'\b(today|tonight|yesterday|last\s+night|this\s+morning|this\s+afternoon|this\s+evening)\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (relative != null) {
        final word = relative.group(1)!.toLowerCase();
        date = DateTime(reference.year, reference.month, reference.day);
        if (word.contains('yesterday') || word == 'last night') {
          date = date.subtract(const Duration(days: 1));
        }
        if (word == 'tonight' ||
            word == 'last night' ||
            word == 'this evening') {
          hour ??= 20;
          minute ??= 0;
        } else if (word == 'this morning') {
          hour ??= 9;
          minute ??= 0;
        } else if (word == 'this afternoon') {
          hour ??= 15;
          minute ??= 0;
        }
        text = _remove(text, relative.start, relative.end);
      }
    }

    // 4. "2 days ago" / "3 weeks ago".
    if (date == null) {
      final daysAgo = RegExp(
        r'\b(\d{1,3})\s+(days?|weeks?)\s+ago\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (daysAgo != null) {
        final n = int.parse(daysAgo.group(1)!);
        final days =
            daysAgo.group(2)!.toLowerCase().startsWith('w') ? n * 7 : n;
        final parsed = reference.subtract(Duration(days: days));
        date = DateTime(parsed.year, parsed.month, parsed.day);
        text = _remove(text, daysAgo.start, daysAgo.end);
      }
    }

    // 5. Weekday names: "last Monday", "on Tuesday".
    if (date == null) {
      final names = _weekdays.keys.join('|');
      final weekday = RegExp(
        r'\b(?:(last|this|on)\s+)?(' + names + r')\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (weekday != null) {
        final modifier = weekday.group(1)?.toLowerCase();
        final target = _weekdays[weekday.group(2)!.toLowerCase()];
        if (target != null) {
          final base = DateTime(reference.year, reference.month, reference.day);
          var delta = (base.weekday - target) % 7;
          if (modifier == 'last' && delta == 0) delta = 7;
          if (delta == 0 && modifier == null) {
            // A bare weekday usually names the most recent past one.
            delta = 7;
          }
          date = base.subtract(Duration(days: delta));
        }
        text = _remove(text, weekday.start, weekday.end);
      }
    }

    // 6. Relative duration ("for 30 min", "1.5 hours") and medium words.
    final durationMatch = RegExp(
      r'\b(?:for\s+)?(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (durationMatch != null) {
      final amount = double.tryParse(durationMatch.group(1)!) ?? 0;
      final unit = durationMatch.group(2)!.toLowerCase();
      duration = unit.startsWith('h') ? (amount * 60).round() : amount.round();
      // Keep a leading "for" when it is not attached to the removed phrase.
      final raw = durationMatch.group(0)!;
      final removeStart = raw.toLowerCase().startsWith('for')
          ? durationMatch.start
          : durationMatch.start;
      text = _remove(text, removeStart, durationMatch.end);
      if (duration <= 0) duration = null;
    }

    // 7. Times of day.
    if (hour == null) {
      final ampm = RegExp(
        r'\b(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (ampm != null) {
        var h = int.parse(ampm.group(1)!);
        final m = int.tryParse(ampm.group(2) ?? '0') ?? 0;
        final suffix = ampm.group(3)!.toLowerCase();
        if (h >= 1 && h <= 12 && m < 60) {
          if (suffix == 'pm' && h != 12) h += 12;
          if (suffix == 'am' && h == 12) h = 0;
          hour = h;
          minute = m;
          text = _remove(text, ampm.start, ampm.end);
        }
      }
    }
    if (hour == null) {
      final clock = RegExp(
        r'\b(?:at\s+)?([01]?\d|2[0-3]):([0-5]\d)\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (clock != null) {
        hour = int.parse(clock.group(1)!);
        minute = int.parse(clock.group(2)!);
        text = _remove(text, clock.start, clock.end);
      }
    }
    if (hour == null) {
      final word = RegExp(
        r'\b(noon|midday|midnight)\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (word != null) {
        final w = word.group(1)!.toLowerCase();
        hour = w == 'midnight' ? 0 : 12;
        minute = 0;
        text = _remove(text, word.start, word.end);
      }
    }

    // 8. Medium hints.
    final lower = input.toLowerCase();
    if (RegExp(r'\b(called|phone call|call)\b').hasMatch(lower)) {
      medium = 'call';
    } else if (RegExp(r'\b(texted|text message|messaged|message)\b')
        .hasMatch(lower)) {
      medium = 'message';
    } else if (RegExp(r'\b(video call|zoom|zoomed|online meeting|video)\b')
        .hasMatch(lower)) {
      medium = 'online';
    } else if (RegExp(
            r'\b(met|in person|in-person|visited|coffee|lunch|dinner)\b')
        .hasMatch(lower)) {
      medium = 'in_person';
    }

    DateTime? occurredAt;
    if (date != null) {
      occurredAt = DateTime(
        date.year,
        date.month,
        date.day,
        hour ?? reference.hour,
        minute ?? reference.minute,
      );
    } else if (hour != null) {
      var candidate = DateTime(
        reference.year,
        reference.month,
        reference.day,
        hour,
        minute ?? 0,
      );
      // A time without a date is the most recent past occurrence.
      if (candidate.isAfter(reference)) {
        candidate = candidate.subtract(const Duration(days: 1));
      }
      occurredAt = candidate;
    }

    final cleaned = _cleanText(text);
    return InteractionNlpResult(
      occurredAt: occurredAt,
      durationMinutes: duration,
      medium: medium,
      cleanedText: cleaned,
    );
  }

  static DateTime? _safeDate(int year, int month, int day) {
    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return null;
    }
    return parsed;
  }

  static String _remove(String text, int start, int end) {
    final result = text.replaceRange(start, end, ' ');
    return result.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _cleanText(String text) {
    var cleaned = text
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[\s,.;:—-]+'), '')
        .replaceAll(RegExp(r'[\s,.;:—-]+$'), '')
        .trim();
    if (cleaned.isEmpty) return '';
    return cleaned[0].toUpperCase() + cleaned.substring(1);
  }

  /// Creates a form-friendly date/time string for tests and debug display.
  static String describeTime(DateTime value) =>
      DateFormat('EEE, MMM d, y • h:mm a').format(value);
}
