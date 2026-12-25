import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/services/backup_service.dart';
import 'package:bnpb/widgets/contact_multi_select.dart';

class MockDBHelper extends Mock implements DBHelper {}

class MockBackupService extends Mock implements BackupService {}

void main() {
  late MockDBHelper mockDBHelper;
  late MockBackupService mockBackupService;

  setUpAll(() {
    registerFallbackValue(Contact(id: 'fake', firstName: 'Fake'));
  });

  setUp(() {
    mockDBHelper = MockDBHelper();
    mockBackupService = MockBackupService();
    DBHelper.overrideForTest(mockDBHelper);
    BackupService.overrideForTest(mockBackupService);
  });

  tearDown(() {
    DBHelper.resetTestOverride();
    BackupService.overrideForTest(null);
  });

  testWidgets(
    'ContactMultiSelect allows quick creating a contact when search is empty',
    (tester) async {
      Contact? created;
      when(() => mockDBHelper.insertContact(any()))
          .thenAnswer((invocation) async {
        created = invocation.positionalArguments[0] as Contact;
      });
      when(() => mockBackupService.exportBackup())
          .thenAnswer((_) async => null);

      final contacts = [
        Contact(id: 'c1', firstName: 'Alice', lastName: 'Smith'),
      ];

      List<String>? selectedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  selectedResult = await ContactMultiSelect.show(
                    context,
                    contacts: contacts,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Alice Smith'), findsOneWidget);

      // Search for someone nonexistent
      await tester.enterText(find.byType(TextField), 'Bob Builder');
      await tester.pumpAndSettle();

      // One tap adds and picks the person; the search text stays.
      await tester.tap(find.text('Add Bob Builder to contacts'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'Bob Builder',
      );

      expect(created, isNotNull);
      expect(created!.firstName, 'Bob');
      expect(created!.lastName, 'Builder');

      await tester.tap(find.text('Use 1 person'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));

      expect(selectedResult, isNotNull);
      expect(selectedResult, contains(created!.id));
    },
  );

  testWidgets(
    'ContactMultiSelect keeps the search so two matches can be selected',
    (tester) async {
      final contacts = [
        Contact(id: 'c1', firstName: 'Alice', lastName: 'Smith'),
        Contact(id: 'c2', firstName: 'Bob', lastName: 'Smith'),
      ];

      List<String>? selectedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  selectedResult = await ContactMultiSelect.show(
                    context,
                    contacts: contacts,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Smith');
      await tester.pumpAndSettle();
      expect(find.text('Alice Smith'), findsOneWidget);
      expect(find.text('Bob Smith'), findsOneWidget);

      await tester.tap(find.text('Alice Smith'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'Smith',
      );
      expect(find.text('Bob Smith'), findsOneWidget);

      await tester.tap(find.text('Bob Smith'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use 2 people'));
      await tester.pumpAndSettle();

      expect(selectedResult, containsAll(['c1', 'c2']));
    },
  );

  testWidgets('the search box stays put and typing replaces the last search', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ContactMultiSelect(
            contacts: [
              Contact(id: 'c1', firstName: 'Alice', lastName: 'Smith'),
              Contact(id: 'c2', firstName: 'Bob', lastName: 'Smith'),
            ],
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Smith');
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(find.byType(TextField));

    await tester.tap(find.text('Alice Smith'));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.byType(TextField)), before);
    final selection =
        tester.widget<TextField>(find.byType(TextField)).controller!.selection;
    expect((selection.start, selection.end), (0, 5));
  });

  testWidgets('lists people similar to the suggested name first', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ContactMultiSelect(
            suggestedName: 'Daniel Cho',
            contacts: [
              Contact(id: 'c1', firstName: 'Alice', lastName: 'Smith'),
              Contact(id: 'c2', firstName: 'Dan', lastName: 'Whitfield'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Add Daniel Cho to contacts'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Dan Whitfield').first).dy,
      lessThan(tester.getTopLeft(find.text('Alice Smith')).dy),
    );
  });
}
