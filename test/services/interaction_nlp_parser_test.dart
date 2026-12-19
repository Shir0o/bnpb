import 'package:flutter_test/flutter_test.dart';
import 'package:bnpb/services/interaction_nlp_parser.dart';

void main() {
  final now = DateTime(2026, 12, 19, 10, 30);

  test('parses yesterday with an explicit time, duration, and cleans summary',
      () {
    final result = InteractionNlpParser.parse(
      'Coffee with Sam yesterday at 3pm for 30 min',
      now: now,
    );
    expect(result.occurredAt, DateTime(2026, 12, 18, 15, 0));
    expect(result.durationMinutes, 30);
    expect(result.medium, 'in_person');
    expect(result.cleanedText, 'Coffee with Sam');
  });

  test('parses a weekday and 24-hour time', () {
    final result = InteractionNlpParser.parse(
      'Called Alex last Monday at 14:15',
      now: now,
    );
    expect(result.occurredAt, DateTime(2026, 12, 14, 14, 15));
    expect(result.medium, 'call');
    expect(result.cleanedText, 'Called Alex');
  });

  test('parses a bare recent time as the most recent past occurrence', () {
    final result = InteractionNlpParser.parse(
      'Lunch with team at 3pm',
      now: now,
    );
    expect(result.occurredAt, DateTime(2026, 12, 18, 15, 0));
    expect(result.cleanedText, 'Lunch with team');
  });

  test('parses hours ago as a point in time', () {
    final result = InteractionNlpParser.parse(
      'Texted Jordan 2 hours ago',
      now: now,
    );
    expect(result.occurredAt, DateTime(2026, 12, 19, 8, 30));
    expect(result.medium, 'message');
    expect(result.cleanedText, 'Texted Jordan');
  });

  test('parses month names and relative days', () {
    expect(
      InteractionNlpParser.parse('Dinner Jan 5 at 7pm', now: now).occurredAt,
      DateTime(2026, 1, 5, 19, 0),
    );
    expect(
      InteractionNlpParser.parse('Check-in 3 days ago', now: now).occurredAt,
      DateTime(2026, 12, 16, 10, 30),
    );
  });

  test('leaves plain text without date or time alone', () {
    final result = InteractionNlpParser.parse('Coffee with Sam', now: now);
    expect(result.occurredAt, isNull);
    expect(result.durationMinutes, isNull);
    expect(result.medium, 'in_person');
    expect(result.cleanedText, 'Coffee with Sam');
  });
}
