import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/candidate_interaction.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/services/backup_service.dart';
import 'package:bnpb/widgets/time_tracker_staging_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDBHelper extends Mock implements DBHelper {}

class MockBackupService extends Mock implements BackupService {}

void main() {
  final contacts = [
    Contact(id: 'c1', firstName: 'Abel', lastName: 'Smith'),
    Contact(id: 'c2', firstName: 'Benji', lastName: 'Lee'),
    Contact(id: 'dp', firstName: 'Daniel', lastName: 'Park'),
    Contact(id: 'dr', firstName: 'Daniel', lastName: 'Ruiz'),
  ];

  /// Later [day]s are newer.
  CandidateInteraction record(
    String fingerprint,
    String comment, {
    int day = 1,
    List<String> people = const [],
    String? duplicateOf,
    CandidateStatus status = CandidateStatus.pending,
  }) =>
      CandidateInteraction(
        fingerprint: fingerprint,
        occurredAt: DateTime(2025, 9, day, 12),
        durationMinutes: 45,
        activityName: 'Meal',
        summary: 'Meal $comment',
        matchedContactIds: [...people],
        rawComment: comment,
        possibleDuplicateOf: duplicateOf,
        status: status,
      );

  late List<CandidateInteraction> saved;
  late List<CandidateInteraction> confirmed;
  late List<String> skipped;
  late List<String> restored;
  late MockDBHelper db;

  setUpAll(() => registerFallbackValue(Contact(id: 'x', firstName: 'X')));

  setUp(() {
    saved = [];
    confirmed = [];
    skipped = [];
    restored = [];
    db = MockDBHelper();
    final backup = MockBackupService();
    when(() => db.insertContact(any())).thenAnswer((_) async {});
    when(backup.exportBackup).thenAnswer((_) async => null);
    DBHelper.overrideForTest(db);
    BackupService.overrideForTest(backup);
  });

  tearDown(() {
    DBHelper.resetTestOverride();
    BackupService.overrideForTest(null);
  });

  Future<void> pumpSheet(
    WidgetTester tester,
    List<CandidateInteraction> records,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimeTrackerStagingSheet(
            candidates: records,
            contacts: contacts,
            onConfirm: saved.addAll,
            onPeopleConfirmed: (item) async => confirmed.add(item),
            onDismissCandidates: (ids) async => skipped.addAll(ids),
            onRestoreCandidates: (ids) async => restored.addAll(ids),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('lists records newest first', (tester) async {
    await pumpSheet(tester, [
      record('old', 'w/ Abel', day: 1, people: ['c1']),
      record('new', 'w/ Benji', day: 2, people: ['c2']),
    ]);
    expect(find.text('Review 2 records'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Meal w/ Benji')).dy,
      lessThan(tester.getTopLeft(find.text('Meal w/ Abel')).dy),
    );
  });

  testWidgets('saves one record and keeps the rest', (tester) async {
    await pumpSheet(tester, [
      record('a', 'w/ Abel', day: 1, people: ['c1']),
      record('b', 'w/ Benji', day: 2, people: ['c2']),
    ]);
    await tap(tester, find.text('Save to history').first);
    expect(saved.single.fingerprint, 'b');
    expect(find.text('Meal w/ Benji'), findsNothing);
    expect(find.text('Meal w/ Abel'), findsOneWidget);
  });

  testWidgets('a record without a person cannot be saved', (tester) async {
    await pumpSheet(tester, [
      record('a', ''),
      record('gone', 'w/ Abel', people: ['deleted-contact']),
    ]);
    expect(find.text('Save to history'), findsNothing);
    expect(find.textContaining('ready to history'), findsNothing);
    expect(find.text('Choose who you were with'), findsNWidgets(2));
  });

  testWidgets('bulk save takes only ready records, after confirming', (
    tester,
  ) async {
    await pumpSheet(tester, [
      record('ready', 'w/ Abel', people: ['c1']),
      record('duplicate', 'w/ Benji', people: ['c2'], duplicateOf: '7'),
      record('partly', 'w/ Abel and Grace Kim', people: ['c1']),
      record('nobody', ''),
    ]);
    await tap(tester, find.text('Save 1 ready to history'));
    await tap(tester, find.widgetWithText(TextButton, 'Cancel'));
    expect(saved, isEmpty);

    await tap(tester, find.text('Save 1 ready to history'));
    await tap(tester, find.widgetWithText(FilledButton, 'Save'));
    expect(saved.map((e) => e.fingerprint), ['ready']);
    expect(find.text('Save anyway'), findsOneWidget);
  });

  testWidgets('filters by person and by what needs a person', (tester) async {
    await pumpSheet(tester, [
      record('a', 'w/ Abel', people: ['c1']),
      record('b', 'w/ Benji', people: ['c2']),
      record('n', 'general'),
    ]);
    await tap(tester, find.widgetWithText(ChoiceChip, 'Abel Smith 1'));
    expect(find.text('Meal w/ Abel'), findsOneWidget);
    expect(find.text('Meal w/ Benji'), findsNothing);

    await tap(tester, find.widgetWithText(ChoiceChip, 'Needs a person 1'));
    expect(find.text('Meal general'), findsOneWidget);
    expect(find.text('Meal w/ Abel'), findsNothing);

    await tap(tester, find.text('Skip all 1'));
    await tap(tester, find.widgetWithText(FilledButton, 'Skip'));
    expect(skipped, ['n']);
  });

  testWidgets('skipping can be undone', (tester) async {
    await pumpSheet(tester, [
      record('a', 'w/ Abel', people: ['c1'])
    ]);
    await tap(tester, find.text('Skip'));
    expect(skipped, ['a']);
    expect(find.text('Meal w/ Abel'), findsNothing);
    await tap(tester, find.text('Undo'));
    expect(restored, ['a']);
    expect(find.text('Meal w/ Abel'), findsOneWidget);
  });

  testWidgets('asks which person when a first name is shared', (tester) async {
    await pumpSheet(tester, [record('a', 'w/ Daniel')]);
    expect(find.text('Which Daniel?'), findsOneWidget);
    expect(find.text('Save to history'), findsNothing);

    await tap(tester, find.text('Daniel Ruiz'));
    expect(find.text('Which Daniel?'), findsNothing);
    expect(confirmed.single.matchedContactIds, ['dr']);
    await tap(tester, find.text('Save to history'));
    expect(saved.single.matchedContactIds, ['dr']);
  });

  testWidgets('does not ask again about confirmed people', (tester) async {
    await pumpSheet(tester, [
      record(
        'a',
        'w/ Daniel',
        people: ['c1'],
        status: CandidateStatus.drafted,
      ),
    ]);
    expect(find.text('Which Daniel?'), findsNothing);
    expect(find.text('Save to history'), findsOneWidget);
  });

  testWidgets('adds a new contact from the record and matches the others', (
    tester,
  ) async {
    await pumpSheet(tester, [
      record('a', 'w/ Daniel Cho', day: 3),
      record('b', 'w/ daniel cho', day: 2),
      record('c', 'w/ Daniel Cho and Abel', day: 1, people: ['c1']),
    ]);
    await tap(tester, find.text('Add Daniel Cho to contacts').first);
    expect(
      find.text('Also matches 1 other record with this name.'),
      findsOneWidget,
    );
    await tap(tester, find.text('Add to contacts'));

    final created =
        verify(() => db.insertContact(captureAny())).captured.single as Contact;
    expect((created.firstName, created.lastName), ('Daniel', 'Cho'));
    expect(
      {for (final c in confirmed) c.fingerprint: c.matchedContactIds},
      {
        'a': [created.id],
        'c': ['c1', created.id],
      },
    );
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a person added in the picker shows up on the record', (
    tester,
  ) async {
    await pumpSheet(tester, [record('a', '')]);
    await tap(tester, find.text('Choose who you were with'));
    await tester.enterText(find.byType(TextField), 'grace kim');
    await tester.pumpAndSettle();
    await tap(tester, find.text('Add Grace Kim to contacts'));
    await tap(tester, find.text('Use 1 person'));
    await tester.pump(const Duration(seconds: 3));

    expect(find.widgetWithText(Chip, 'Grace Kim'), findsOneWidget);
    expect(find.text('Save to history'), findsOneWidget);
  });

  testWidgets('edits the title in place', (tester) async {
    await pumpSheet(tester, [
      record('a', 'w/ Abel', people: ['c1'])
    ]);
    await tap(tester, find.text('Edit title'));
    await tester.enterText(find.byType(TextField), 'Birthday lunch');
    await tap(tester, find.text('Done'));
    expect(find.text('Birthday lunch'), findsOneWidget);
    expect(confirmed.single.summary, 'Birthday lunch');
  });
}
