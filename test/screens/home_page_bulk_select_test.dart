import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/screens/home_page.dart';
import 'package:bnpb/widgets/people_card.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/prayer_request.dart';
import 'package:bnpb/services/google_drive_service.dart';
import 'package:bnpb/services/reminder_coordinator.dart';
import 'package:bnpb/services/reminder_service.dart';
import 'package:bnpb/services/security_service.dart';
import 'package:bnpb/services/backup_service.dart';

import '../../test/repositories/mock_db_helper.dart';

class MockGoogleDriveService extends Mock implements GoogleDriveService {}

class MockReminderService extends Mock implements ReminderService {}

class MockSecurityService extends Mock implements SecurityService {}

class MockBackupService extends Mock implements BackupService {}

class MockReminderCoordinator extends Mock implements ReminderCoordinator {}

class FakeDBHelper extends MockDBHelper {
  final List<Contact> contacts = [];
  final List<Contact> updatedContacts = [];
  final List<Contact> deletedContacts = [];
  Set<String> nameOnlyIds = {};

  @override
  Future<Set<String>> getNameOnlyContactIds() async => nameOnlyIds;

  @override
  Future<void> deleteContacts(List<String> ids) async {
    deletedContacts.addAll(contacts.where((c) => ids.contains(c.id)));
    contacts.removeWhere((c) => ids.contains(c.id));
  }

  @override
  Future<void> restoreContacts(List<String> ids) async {
    contacts.addAll(deletedContacts.where((c) => ids.contains(c.id)));
    deletedContacts.removeWhere((c) => ids.contains(c.id));
  }

  @override
  Future<List<Contact>> getContacts({
    String? contactId,
    List<String>? contactIds,
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) async =>
      contacts;

  @override
  Future<Map<PrayerRequestStatus, int>> getPrayerRequestCounts() async => {};

  @override
  Future<void> updateContact(Contact contact) async {
    updatedContacts.add(contact);
    final idx = contacts.indexWhere((c) => c.id == contact.id);
    if (idx != -1) {
      contacts[idx] = contact;
    }
  }
}

void main() {
  late MockGoogleDriveService mockGoogleDriveService;
  late MockReminderService mockReminderService;
  late MockSecurityService mockSecurityService;
  late MockBackupService mockBackupService;
  late MockReminderCoordinator mockReminders;
  late FakeDBHelper fakeDbHelper;

  setUpAll(() {
    registerFallbackValue(<String>[]);
    FlutterSecureStorage.setMockInitialValues({});
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockGoogleDriveService = MockGoogleDriveService();
    when(() => mockGoogleDriveService.isInitializing).thenReturn(false);
    when(() => mockGoogleDriveService.onUserChanged)
        .thenAnswer((_) => const Stream.empty());
    when(() => mockGoogleDriveService.currentUser)
        .thenAnswer((_) async => null);

    mockReminderService = MockReminderService();
    when(() => mockReminderService.isExactAlarmPermissionRelevant())
        .thenAnswer((_) async => false);
    when(() => mockReminderService.isExactAlarmOptInEnabled())
        .thenAnswer((_) async => false);

    mockSecurityService = MockSecurityService();
    when(() => mockSecurityService.hasPasscode())
        .thenAnswer((_) async => false);
    when(() => mockSecurityService.isBiometricEnabled())
        .thenAnswer((_) async => false);
    when(() => mockSecurityService.canUseBiometrics())
        .thenAnswer((_) async => false);

    mockBackupService = MockBackupService();
    when(() => mockBackupService.exportBackup()).thenAnswer((_) async => null);

    mockReminders = MockReminderCoordinator();
    when(
      () => mockReminders.refreshContact(any(), silent: any(named: 'silent')),
    ).thenAnswer((_) async {});
    when(() => mockReminders.cancelAllForContacts(any()))
        .thenAnswer((_) async {});
    when(() => mockReminders.scheduleReviewPrompts()).thenAnswer((_) async {});

    fakeDbHelper = FakeDBHelper();
    ReminderCoordinator.overrideForTest(mockReminders);
    GoogleDriveService.overrideForTest(mockGoogleDriveService);
    ReminderService.overrideForTest(mockReminderService);
    SecurityService.overrideForTest(mockSecurityService);
    BackupService.overrideForTest(mockBackupService);
    DBHelper.overrideForTest(fakeDbHelper);
  });

  tearDown(() {
    ReminderCoordinator.resetTestOverride();
    GoogleDriveService.resetTestOverride();
    ReminderService.resetTestOverride();
    SecurityService.resetTestOverride();
    BackupService.overrideForTest(null);
    DBHelper.resetTestOverride();
  });

  testWidgets(
    'HomePage can enter bulk select mode and bulk edit contact locations',
    (WidgetTester tester) async {
      // Set screen size to avoid any off-screen tap warnings
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final contact1 = Contact(
        id: 'c1',
        firstName: 'Alice',
        lastName: 'Smith',
        location: 'New York',
        updatedAt: DateTime.now(),
      );
      final contact2 = Contact(
        id: 'c2',
        firstName: 'Bob',
        lastName: 'Jones',
        location: 'London',
        updatedAt: DateTime.now(),
      );
      fakeDbHelper.contacts.addAll([contact1, contact2]);

      await tester.pumpWidget(const MaterialApp(home: HomePage()));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      // Verify groups New York and London are rendered
      expect(find.text('New York'), findsOneWidget);
      expect(find.text('London'), findsOneWidget);

      // Expand New York group
      final newYorkHeader = find.text('New York').first;
      await tester.tap(newYorkHeader);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      // Expand London group
      final londonHeader = find.text('London').first;
      await tester.tap(londonHeader);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      // Find Alice's card and long press to enter bulk select mode
      final aliceCard = find.byWidgetPredicate(
        (widget) => widget is PeopleCard && widget.contact.id == 'c1',
      );
      expect(aliceCard, findsOneWidget);

      await tester.longPress(aliceCard);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      // Verify we are in select mode (should show "1 selected" since long press selects the pressed item)
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byIcon(Icons.select_all_rounded), findsOneWidget);
      expect(find.byIcon(Icons.deselect), findsOneWidget);

      final bobCard = find.byWidgetPredicate(
        (widget) => widget is PeopleCard && widget.contact.id == 'c2',
      );
      expect(bobCard, findsOneWidget);

      // Tap Bob to select him too
      await tester.tap(bobCard);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);

      // Tap Edit Location
      await tester.tap(find.byIcon(Icons.edit_location_alt_rounded));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      // Dialog should show up
      expect(find.text('Change Location'), findsOneWidget);
      expect(
        find.textContaining(
          'Enter a new location for the 2 selected contact(s).',
        ),
        findsOneWidget,
      );

      // Fill location
      await tester.enterText(find.byType(TextFormField), 'Paris');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      // Click Change
      await tester.tap(find.text('Change'));
      await tester.pump(); // Start change dialog dismiss
      await tester.pump(
        const Duration(milliseconds: 100),
      ); // loading dialog shows up and performs updates
      await tester.pump(
        const Duration(milliseconds: 100),
      ); // loading dialog dismiss and sets state
      await tester.pump(const Duration(milliseconds: 400));

      // Verify locations were updated in DBHelper
      expect(fakeDbHelper.updatedContacts.length, 2);
      expect(fakeDbHelper.updatedContacts[0].location, 'Paris');
      expect(fakeDbHelper.updatedContacts[1].location, 'Paris');
    },
  );

  group('bulk delete', () {
    Finder card(String id) => find.byWidgetPredicate(
          (widget) => widget is PeopleCard && widget.contact.id == id,
        );

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> openHome(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      Contact contact(String id, String firstName, String location,
              {String? notes}) =>
          Contact(
            id: id,
            firstName: firstName,
            location: location,
            notes: notes,
            updatedAt: DateTime(2026),
          );
      fakeDbHelper.contacts.addAll([
        contact('plain1', 'Alpha', 'Paris'),
        contact('plain2', 'Bravo', 'Rome'),
        contact('noted', 'Charlie', 'Paris', notes: 'Likes tea'),
      ]);
      fakeDbHelper.nameOnlyIds = {'plain1', 'plain2'};

      await tester.pumpWidget(const MaterialApp(home: HomePage()));
      await settle(tester);
    }

    Future<void> startReview(WidgetTester tester) async {
      await tester.tap(find.byTooltip('More options'));
      await settle(tester);
      await tester.tap(find.text('Name-only contacts'));
      await settle(tester);
    }

    testWidgets('the review lists and selects only name-only contacts', (
      tester,
    ) async {
      await openHome(tester);
      await startReview(tester);

      expect(find.text('2 selected'), findsOneWidget);
      expect(card('plain1'), findsOneWidget);
      expect(card('plain2'), findsOneWidget);
      expect(card('noted'), findsNothing);

      // Select All stays within the review.
      await tester.tap(find.byTooltip('Select All'));
      await settle(tester);
      expect(find.text('2 selected'), findsOneWidget);

      // Closing brings the full list back with nothing selected.
      await tester.tap(find.byIcon(Icons.close));
      await settle(tester);
      expect(find.text('Contacts'), findsOneWidget);
      await tester.tap(find.text('Paris').first);
      await settle(tester);
      expect(card('noted'), findsOneWidget);
      expect(fakeDbHelper.deletedContacts, isEmpty);
    });

    testWidgets('nothing is deleted without confirming', (tester) async {
      await openHome(tester);
      await startReview(tester);

      await tester.tap(find.byTooltip('Delete selected'));
      await settle(tester);
      expect(find.text('Delete 2 contacts?'), findsOneWidget);
      expect(find.text('Alpha, Bravo'), findsOneWidget);
      expect(find.textContaining('more than a name'), findsNothing);

      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(fakeDbHelper.deletedContacts, isEmpty);
      expect(find.text('2 selected'), findsOneWidget);
    });

    testWidgets('deletes the ticked contacts and undo restores them', (
      tester,
    ) async {
      await openHome(tester);
      await startReview(tester);

      // Untick one to keep it.
      await tester.tap(card('plain2'));
      await settle(tester);
      await tester.tap(find.byTooltip('Delete selected'));
      await settle(tester);
      await tester.tap(find.text('Delete 1'));
      await settle(tester);

      expect(fakeDbHelper.contacts.map((c) => c.id), ['plain2', 'noted']);
      verify(() => mockReminders.cancelAllForContacts(['plain1'])).called(1);
      expect(find.text('Contacts'), findsOneWidget);
      expect(find.text('Deleted 1 contact'), findsOneWidget);

      await tester.tap(find.text('UNDO'));
      await settle(tester);
      expect(
        fakeDbHelper.contacts.map((c) => c.id).toSet(),
        {'plain1', 'plain2', 'noted'},
      );
      verify(() => mockReminders.refreshContact('plain1', silent: true))
          .called(1);
      expect(find.text('Deleted 1 contact'), findsNothing);
    });

    testWidgets('warns when the selection has recorded details', (
      tester,
    ) async {
      await openHome(tester);
      await tester.tap(find.text('Paris').first);
      await settle(tester);
      await tester.longPress(card('noted'));
      await settle(tester);
      await tester.tap(find.byTooltip('Select All'));
      await settle(tester);

      await tester.tap(find.byTooltip('Delete selected'));
      await settle(tester);
      expect(find.text('Delete 3 contacts?'), findsOneWidget);
      expect(
        find.textContaining('1 of them has more than a name'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(fakeDbHelper.deletedContacts, isEmpty);
    });
  });
}
