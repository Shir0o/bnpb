import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/interaction.dart';
import 'package:bnpb/services/backup_service.dart';
import 'package:bnpb/widgets/log_interaction_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDBHelper extends Mock implements DBHelper {}

class MockBackupService extends Mock implements BackupService {}

void main() {
  late MockDBHelper mockDBHelper;
  late MockBackupService mockBackupService;

  setUpAll(() {
    registerFallbackValue(
      Interaction(occurredAt: DateTime(2026), summary: 'fake', medium: 'call'),
    );
  });

  setUp(() {
    mockDBHelper = MockDBHelper();
    mockBackupService = MockBackupService();
    DBHelper.overrideForTest(mockDBHelper);
    BackupService.overrideForTest(mockBackupService);
    when(() => mockDBHelper.getDistinctLocations()).thenAnswer((_) async => []);
    when(() => mockBackupService.exportBackup()).thenAnswer((_) async => null);
  });

  tearDown(() {
    DBHelper.resetTestOverride();
    BackupService.overrideForTest(null);
  });

  testWidgets(
    'a prefilled interaction without an id is logged as new, not updated',
    (WidgetTester tester) async {
      final primary = Contact(id: 'c1', firstName: 'Alex', lastName: 'Sample');
      final other = Contact(id: 'c2', firstName: 'Jamie', lastName: 'Sample');

      when(() => mockDBHelper.insertInteraction(any()))
          .thenAnswer((invocation) async {
        final interaction = invocation.positionalArguments[0] as Interaction;
        return interaction.copyWith(id: 42);
      });

      // What Home's follow-up "Log" passes: a copy of the last interaction
      // with no id.
      final prefill = Interaction(
        summary: 'Dinner together',
        medium: 'in_person',
        durationMinutes: 60,
        occurredAt: DateTime(2026, 11, 23, 18, 10),
        participantIds: const ['c1', 'c2'],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LogInteractionSheet(
              contact: primary,
              existingInteractions: const [],
              availableContacts: [primary, other],
              initialInteraction: prefill,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Log interaction'), findsOneWidget);
      expect(find.text('Edit interaction'), findsNothing);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      verify(() => mockDBHelper.insertInteraction(any())).called(1);
      verifyNever(() => mockDBHelper.updateInteraction(any()));
      expect(find.textContaining('Failed to save interaction'), findsNothing);
    },
  );

  testWidgets(
    'an existing interaction with an id is still updated',
    (WidgetTester tester) async {
      final primary = Contact(id: 'c1', firstName: 'Alex', lastName: 'Sample');

      when(() => mockDBHelper.updateInteraction(any()))
          .thenAnswer((_) async {});

      final existing = Interaction(
        id: 7,
        summary: 'Coffee',
        medium: 'in_person',
        occurredAt: DateTime(2026, 11, 23, 18, 10),
        participantIds: const ['c1'],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LogInteractionSheet(
              contact: primary,
              existingInteractions: [existing],
              availableContacts: [primary],
              initialInteraction: existing,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit interaction'), findsOneWidget);

      await tester.tap(find.text('Update'));
      await tester.pumpAndSettle();

      verify(() => mockDBHelper.updateInteraction(any())).called(1);
      verifyNever(() => mockDBHelper.insertInteraction(any()));
    },
  );
}
