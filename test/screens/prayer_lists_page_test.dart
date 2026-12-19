import 'package:bnpb/db/daos/contact_prayed_dao.dart';
import 'package:bnpb/db/daos/prayer_list_dao.dart';
import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/prayer_request.dart';
import 'package:bnpb/screens/prayer_lists_page.dart';
import 'package:bnpb/widgets/add_people_to_prayer_list_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDBHelper extends Mock implements DBHelper {}

class MockPrayerListDao extends Mock implements PrayerListDao {}

class MockContactPrayedDao extends Mock implements ContactPrayedDao {}

void main() {
  late MockDBHelper db;
  late MockPrayerListDao dao;
  late MockContactPrayedDao prayedDao;
  final alice = Contact(id: 'c1', firstName: 'Alice', lastName: 'Smith');
  final bob = Contact(id: 'c2', firstName: 'Bob', lastName: 'Jones');

  setUpAll(() {
    registerFallbackValue(DateTime(2026));
  });

  setUp(() {
    db = MockDBHelper();
    dao = MockPrayerListDao();
    prayedDao = MockContactPrayedDao();
    when(() => db.prayerListDao).thenReturn(dao);
    when(() => db.contactPrayedDao).thenReturn(prayedDao);
    when(() => prayedDao.getPrayedDates(any())).thenAnswer(
      (_) async => {
        'c1': [DateTime(2026, 12, 1, 9), DateTime(2026, 12, 3, 9)],
      },
    );
    when(
      () => prayedDao.togglePrayedToday(any(), now: any(named: 'now')),
    ).thenAnswer((_) async => true);
    when(() => dao.getAllPrayerListContactIds())
        .thenAnswer((_) async => ['c1']);
    when(() => db.getContacts(contactIds: any(named: 'contactIds')))
        .thenAnswer((_) async => [alice]);
    when(() => db.getContacts()).thenAnswer((_) async => [alice, bob]);
    when(
      () => db.getPrayerRequests(status: any(named: 'status')),
    ).thenAnswer(
      (_) async => [
        PrayerRequest(
          participantIds: ['c1'],
          description: 'Healing',
          status: PrayerRequestStatus.pending,
          requestedAt: DateTime(2026, 1, 1),
        ),
      ],
    );
    when(() => dao.addContactsToDefaultList(any())).thenAnswer((_) async {});
  });

  testWidgets('shows merged members with latest open request', (tester) async {
    await tester.pumpWidget(MaterialApp(home: PrayerListPage(dbHelper: db)));
    await tester.pumpAndSettle();

    expect(find.text('1 person'), findsOneWidget);
    expect(find.text('Alice Smith'), findsOneWidget);
    expect(find.text('Healing'), findsOneWidget);
    expect(find.text(' · 1 open'), findsOneWidget);
    expect(find.text('Pray · 2'), findsOneWidget);
  });

  testWidgets('Pray marks today and adds to the count', (tester) async {
    await tester.pumpWidget(MaterialApp(home: PrayerListPage(dbHelper: db)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pray · 2'));
    await tester.pumpAndSettle();

    verify(
      () => prayedDao.togglePrayedToday('c1', now: any(named: 'now')),
    ).called(1);
    expect(find.text('Prayed · 3'), findsOneWidget);
  });

  testWidgets('tapping a person opens the prayed history sheet',
      (tester) async {
    await tester.pumpWidget(MaterialApp(home: PrayerListPage(dbHelper: db)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Alice Smith'));
    await tester.pumpAndSettle();

    expect(find.text('Mark prayed today'), findsOneWidget);
    expect(find.text('times in all'), findsOneWidget);
    expect(find.text('Open profile'), findsOneWidget);
  });

  testWidgets('add sheet greys members and returns selection', (tester) async {
    List<String>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                result = await AddPeopleToPrayerListSheet.show(
              context,
              onListIds: {'c1'},
              dbHelper: db,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('On list'), findsOneWidget);
    expect(find.text('Select people to add'), findsOneWidget);

    await tester.tap(find.text('Alice Smith'));
    await tester.pump();
    expect(find.text('0 selected'), findsOneWidget);

    await tester.tap(find.text('Bob Jones'));
    await tester.pump();
    expect(find.text('Add 1 person'), findsOneWidget);

    await tester.tap(find.text('Add 1 person'));
    await tester.pumpAndSettle();
    expect(result, ['c2']);
  });
}
