import 'package:bnpb/models/prayer_request.dart';
import 'package:bnpb/widgets/prayer_diary_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 11, 3, 9);

PrayerRequest _request({
  PrayerRequestStatus status = PrayerRequestStatus.pending,
  DateTime? answeredAt,
  DateTime? archivedAt,
  String? notes,
}) =>
    PrayerRequest(
      id: 1,
      participantIds: const ['c1'],
      description: 'Recovery after knee surgery',
      status: status,
      requestedAt: DateTime(2026, 11, 1),
      answeredAt: answeredAt,
      archivedAt: archivedAt,
      category: 'Health',
      reflectionNotes: notes,
    );

class _Calls {
  int prayed = 0;
  final statuses = <(PrayerRequestStatus, String?)>[];
  final notes = <String?>[];
}

Future<_Calls> _pump(
  WidgetTester tester,
  PrayerRequest request, {
  List<DateTime> prayed = const [],
  double textScale = 1,
  ThemeData? theme,
}) async {
  final calls = _Calls();
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: PrayerDiaryCard(
            request: request,
            names: 'Grace Liu',
            initials: const ['GL'],
            prayedDates: prayed,
            now: _now,
            onOpen: () {},
            onTogglePrayed: () => calls.prayed++,
            onSetStatus: (status, comment) async =>
                calls.statuses.add((status, comment)),
            onEditNote: (note) async => calls.notes.add(note),
          ),
        ),
      ),
    ),
  );
  return calls;
}

void main() {
  testWidgets(
      'pending card shows the record, meta, primary action and status menu', (
    tester,
  ) async {
    final calls = await _pump(tester, _request());

    expect(find.text('Praying'), findsOneWidget);
    expect(find.text('Health · Requested Nov 1'), findsOneWidget);
    expect(find.text('Not prayed for yet'), findsOneWidget);

    await tester.tap(find.text('Pray'));
    expect(calls.prayed, 1);
    expect(find.byTooltip('More prayer actions'), findsOneWidget);
  });

  testWidgets('prayed today fills the button and keeps the record concise', (
    tester,
  ) async {
    await _pump(
      tester,
      _request(),
      prayed: [DateTime(2026, 10, 28), DateTime(2026, 11, 1), _now],
    );

    expect(find.text('Undo'), findsOneWidget);
    expect(find.text('Prayed 3× · today'), findsOneWidget);
    expect(find.text('Oct 28 · Nov 1 · Nov 3'), findsNothing);
  });

  testWidgets('earlier record shows only the summary', (
    tester,
  ) async {
    await _pump(
      tester,
      _request(),
      prayed: [
        DateTime(2026, 10, 20),
        DateTime(2026, 10, 24),
        DateTime(2026, 10, 27),
        DateTime(2026, 10, 31),
      ],
    );

    expect(find.text('Pray'), findsOneWidget);
    expect(find.text('Prayed 4× · last Oct 31'), findsOneWidget);
    expect(find.text('Oct 24 · Oct 27 · Oct 31'), findsNothing);
  });

  testWidgets('Answered expands a comment field and confirms with it', (
    tester,
  ) async {
    final calls = await _pump(tester, _request());

    await tester.tap(find.byTooltip('More prayer actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark answered'));
    await tester.pumpAndSettle();
    expect(find.text('How was it answered?'), findsOneWidget);
    expect(find.text('Pray'), findsNothing);

    await tester.enterText(find.byType(TextField), '  Surgery went well  ');
    await tester.tap(find.text('Mark answered'));
    await tester.pump();

    expect(
        calls.statuses, [(PrayerRequestStatus.answered, 'Surgery went well')]);
  });

  testWidgets('Archive with a blank comment sends null; Cancel sends nothing', (
    tester,
  ) async {
    final calls = await _pump(tester, _request());

    await tester.tap(find.byTooltip('More prayer actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(find.text('Why archive it?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(find.text('Why archive it?'), findsNothing);
    expect(calls.statuses, isEmpty);

    await tester.tap(find.byTooltip('More prayer actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Archive'));
    await tester.pump();
    expect(calls.statuses, [(PrayerRequestStatus.archived, null)]);
  });

  testWidgets('answered card shows its outcome and can be reopened', (
    tester,
  ) async {
    final calls = await _pump(
      tester,
      _request(
        status: PrayerRequestStatus.answered,
        answeredAt: DateTime(2026, 11, 2),
        notes: 'Moved to the final round',
      ),
    );

    expect(find.text('Answered Nov 2'), findsOneWidget);
    expect(find.text('Moved to the final round'), findsOneWidget);
    expect(find.text('Pray'), findsNothing);

    await tester.tap(find.byTooltip('Edit note'));
    await tester.pumpAndSettle();
    expect(find.text('Edit answer note'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      'Moved to the final round and accepted the offer',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(calls.notes, ['Moved to the final round and accepted the offer']);

    await tester.tap(find.text('Reopen'));
    expect(calls.statuses, [(PrayerRequestStatus.pending, null)]);
  });

  testWidgets('archived card without a comment says so', (tester) async {
    await _pump(
      tester,
      _request(
        status: PrayerRequestStatus.archived,
        archivedAt: DateTime(2026, 10, 20),
      ),
    );

    expect(find.text('Archived Oct 20'), findsOneWidget);
    expect(find.text('Add a note'), findsOneWidget);
  });

  testWidgets('the person and record sit beside the Pray button', (
    tester,
  ) async {
    await _pump(tester, _request(), prayed: [DateTime(2026, 10, 31)]);

    final pray = tester.getRect(find.byType(OutlinedButton));
    for (final text in ['Grace Liu', 'Prayed 1× · last Oct 31']) {
      final rect = tester.getRect(find.text(text));
      expect(rect.right, lessThanOrEqualTo(pray.left), reason: text);
      expect(
        rect.center.dy,
        inInclusiveRange(pray.top, pray.bottom),
        reason: text,
      );
    }
  });

  for (final prayedToday in [false, true]) {
    for (final scale in [1.0, 1.5, 2.0, 3.0]) {
      testWidgets(
          'a 360px phone at ${scale}x text keeps every detail and 48px targets '
          '(prayed today: $prayedToday)', (tester) async {
        tester.view.physicalSize = const Size(360, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await _pump(
          tester,
          _request(),
          prayed: [DateTime(2026, 10, 31), if (prayedToday) _now],
          textScale: scale,
        );

        expect(tester.takeException(), isNull);
        final details = [
          'Praying',
          'Health · Requested Nov 1',
          'Recovery after knee surgery',
          'Grace Liu',
          prayedToday ? 'Prayed 2× · today' : 'Prayed 1× · last Oct 31',
          prayedToday ? 'Undo' : 'Pray',
        ];
        for (final text in details) {
          expect(find.text(text), findsOneWidget);
          final rect = tester.getRect(find.text(text));
          expect(rect.left, greaterThanOrEqualTo(0), reason: text);
          expect(rect.right, lessThanOrEqualTo(360), reason: text);
        }
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      });
    }
  }

  testWidgets('the card buttons use the app font, not the platform one', (
    tester,
  ) async {
    const family = 'AppFont';
    final theme = ThemeData(
      textTheme: const TextTheme(labelLarge: TextStyle(fontFamily: family)),
    );

    String? familyOf(String label) => tester
        .widget<RichText>(
          find.descendant(
            of: find.text(label),
            matching: find.byType(RichText),
          ),
        )
        .text
        .style!
        .fontFamily;

    await _pump(tester, _request(), theme: theme);
    expect(familyOf('Pray'), family);

    await _pump(
      tester,
      _request(status: PrayerRequestStatus.answered),
      theme: theme,
    );
    await tester.pumpAndSettle();
    expect(familyOf('Reopen'), family);
  });
}
