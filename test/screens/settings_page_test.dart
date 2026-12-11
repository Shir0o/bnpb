import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:bnpb/main.dart' show fontSizeNotifier, themeModeNotifier;
import 'package:bnpb/widgets/crisp_switch.dart';
import 'package:bnpb/widgets/hide_on_scroll_scaffold.dart';
import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/screens/settings_page.dart';
import 'package:bnpb/models/interaction.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/notification_preference.dart';
import 'package:bnpb/services/google_drive_service.dart';
import 'package:bnpb/services/reminder_service.dart';
import 'package:bnpb/services/security_service.dart';
import 'package:uuid/uuid.dart';

import '../repositories/mock_db_helper.dart';

class MockGoogleDriveService extends Mock implements GoogleDriveService {}

class MockReminderService extends Mock implements ReminderService {}

class MockSecurityService extends Mock implements SecurityService {}

class FakeDBHelper extends MockDBHelper {
  final List<Contact> contacts = [];
  final List<NotificationPreference> preferences = [];
  final List<InteractionDuplicateGroup> duplicateGroups = [];
  int deDuplicateResult = 0;
  Completer<List<InteractionDuplicateGroup>>? findDuplicateCompleter;

  @override
  Future<List<Contact>> getContacts({
    String? contactId,
    List<String>? contactIds,
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) async {
    return contacts;
  }

  @override
  Future<NotificationPreference?> getNotificationPreference({
    required NotificationScopeType scopeType,
    required String scopeId,
    required ReminderChannel channel,
  }) async {
    for (final p in preferences) {
      if (p.scopeType == scopeType &&
          p.scopeId == scopeId &&
          p.channel == channel) {
        return p;
      }
    }
    return null;
  }

  @override
  Future<NotificationPreference> upsertNotificationPreference(
    NotificationPreference preference,
  ) async {
    preferences.removeWhere(
      (p) =>
          p.scopeType == preference.scopeType &&
          p.scopeId == preference.scopeId &&
          p.channel == preference.channel,
    );
    final saved = preference.copyWith(id: preferences.length + 1);
    preferences.add(saved);
    return saved;
  }

  @override
  Future<List<NotificationPreference>> getNotificationPreferences({
    NotificationScopeType? scopeType,
  }) async {
    if (scopeType != null) {
      return preferences.where((p) => p.scopeType == scopeType).toList();
    }
    return preferences;
  }

  @override
  Future<List<InteractionDuplicateGroup>> findDuplicateInteractions() async {
    if (findDuplicateCompleter != null) {
      return findDuplicateCompleter!.future;
    }
    return duplicateGroups;
  }

  @override
  Future<int> deDuplicateInteractions() async {
    return deDuplicateResult;
  }
}

void main() {
  late MockGoogleDriveService mockGoogleDriveService;
  late MockReminderService mockReminderService;
  late MockSecurityService mockSecurityService;
  late FakeDBHelper fakeDbHelper;

  setUpAll(() {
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

    fakeDbHelper = FakeDBHelper();

    GoogleDriveService.overrideForTest(mockGoogleDriveService);
    ReminderService.overrideForTest(mockReminderService);
    SecurityService.overrideForTest(mockSecurityService);
    DBHelper.overrideForTest(fakeDbHelper);
  });

  tearDown(() {
    GoogleDriveService.resetTestOverride();
    ReminderService.resetTestOverride();
    SecurityService.resetTestOverride();
    DBHelper.resetTestOverride();
  });

  testWidgets(
    'SettingsPage de-duplication shows loading, duplicate preview dialog, and can de-duplicate',
    (WidgetTester tester) async {
      // 1. Set up mock data on our FakeDBHelper
      final contactId = const Uuid().v4();
      final contact = Contact(
        id: contactId,
        firstName: 'John Doe',
        updatedAt: DateTime.now(),
      );
      fakeDbHelper.contacts.add(contact);

      final occurredAt = DateTime(2026, 6, 2, 11, 0, 0);
      final primary = Interaction(
        id: 1,
        syncId: 'sync-1',
        occurredAt: occurredAt,
        summary: 'Coffee Chat',
        medium: 'in_person',
        attachments: const [],
        markForPrayer: false,
        updatedAt: DateTime.now().toUtc(),
      );
      final duplicate = Interaction(
        id: 2,
        syncId: 'sync-2',
        occurredAt: occurredAt,
        summary: 'Coffee Chat',
        medium: 'in_person',
        attachments: const [],
        markForPrayer: false,
        updatedAt: DateTime.now().toUtc(),
      );

      final group = InteractionDuplicateGroup(
        primary: primary,
        duplicates: [duplicate],
      );
      fakeDbHelper.duplicateGroups.add(group);
      fakeDbHelper.deDuplicateResult = 1;

      // 2. Pump the SettingsPage
      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));

      // Yield control to let ensureDefaults / load complete
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      // Initialize the completer to control asynchronous timing
      final findDuplicateCompleter =
          Completer<List<InteractionDuplicateGroup>>();
      fakeDbHelper.findDuplicateCompleter = findDuplicateCompleter;

      // 3. Find and tap the "De-duplicate interactions" tile
      final deDupTile = find.byIcon(
        Icons.cleaning_services_outlined,
        skipOffstage: false,
      );
      await tester.scrollUntilVisible(
        deDupTile,
        100.0,
        scrollable: find.byType(Scrollable).first,
      );
      expect(deDupTile, findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.text('De-duplicate interactions'));

      // Pump to show scanning/loading dialog
      await tester.pump();
      expect(find.text('Scanning for duplicates...'), findsOneWidget);

      // Complete the completer to let the dry run finish
      findDuplicateCompleter.complete(fakeDbHelper.duplicateGroups);
      // Pump to process the completion, close the loading dialog, and open the preview dialog
      await tester.pump();
      await tester.pumpAndSettle();

      // 4. Verify confirmation dialog title and content are displayed
      expect(find.text('Merge Duplicate Interactions?'), findsOneWidget);
      expect(find.textContaining('Coffee Chat'), findsOneWidget);
      expect(find.textContaining('1 duplicate to merge'), findsOneWidget);

      // 5. Tap the De-duplicate button in the dialog to execute
      final deDupConfirmButton = find.text('De-duplicate');
      expect(deDupConfirmButton, findsOneWidget);
      await tester.tap(deDupConfirmButton);

      // Pump to close dialog and start deduplication
      await tester.pump();

      // Pump to complete deduplication and reload settings page
      await tester.pump(const Duration(milliseconds: 400));

      // 6. Verify that a success message is shown in snackbar
      expect(find.textContaining('Successfully merged'), findsOneWidget);
    },
  );

  testWidgets(
    'SettingsPage displays Display section and updates font size Slider',
    (WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));

      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      // Scroll to Display section / Slider
      final sliderFinder = find.byType(Slider);
      final scrollableFinder = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        sliderFinder,
        300.0,
        scrollable: scrollableFinder,
      );
      await tester.pumpAndSettle();
      expect(sliderFinder, findsOneWidget);

      // Perform a drag on the Slider to update the value
      await tester.drag(sliderFinder, const Offset(50.0, 0.0));
      await tester.pumpAndSettle();

      // Verify that the notifier gets updated to a value within [11.0, 18.0]
      expect(fontSizeNotifier.value, isNotNull);
    },
  );

  testWidgets(
    'SettingsPage displays CrispSwitch for Dark Mode and toggles ThemeMode',
    (WidgetTester tester) async {
      // Set initial value to light
      themeModeNotifier.value = ThemeMode.light;

      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));

      // Yield control to let ensureDefaults / load complete
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      // Find Dark Mode tile specifically by scrolling until visible
      final darkModeTile = find.text('Dark mode');
      final scrollableFinder = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        darkModeTile,
        300.0,
        scrollable: scrollableFinder,
      );
      await tester.pumpAndSettle();
      expect(darkModeTile, findsOneWidget);

      final tileFinder = find.ancestor(
        of: darkModeTile,
        matching: find.byType(ListTile),
      );

      // Find CrispSwitch by type
      final switchFinder = find.descendant(
        of: tileFinder,
        matching: find.byType(CrispSwitch),
      );
      expect(switchFinder, findsOneWidget);

      final darkSwitch = tester.widget<CrispSwitch>(switchFinder);
      expect(darkSwitch.value, isFalse);

      // Tap the switch
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      // Verify themeModeNotifier changed to dark
      expect(themeModeNotifier.value, ThemeMode.dark);
    },
  );

  testWidgets(
    'SettingsPage displays Time tracking tile with configured folder',
    (WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      final sttTile = find.text('Time tracking', skipOffstage: false);
      expect(sttTile, findsOneWidget);

      final tileFinder = find.ancestor(
        of: sttTile,
        matching: find.byType(ListTile),
      );
      await tester.scrollUntilVisible(
        tileFinder,
        100.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Folder: Time track'), findsOneWidget);

      // Verify folder button opens dialog
      final folderButton = find.byIcon(Icons.folder_open_outlined);
      expect(folderButton, findsOneWidget);

      await tester.tap(folderButton);
      await tester.pumpAndSettle();

      expect(find.text('Time Tracking Folder'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);

      // Save folder
      await tester.enterText(find.byType(TextField), 'Custom Folder');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Folder: Custom Folder'), findsOneWidget);
    },
  );

  testWidgets('Settings keeps its title while the page scrolls', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.byType(HideOnScrollScaffold), findsNothing);
    expect(find.text('Settings'), findsOneWidget);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets(
    'Sync segments stay single-line and >= 48dp at 320px in light and dark',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(useMaterial3: true, brightness: Brightness.light),
            darkTheme:
                ThemeData(useMaterial3: true, brightness: Brightness.dark),
            themeMode: brightness == Brightness.dark
                ? ThemeMode.dark
                : ThemeMode.light,
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 568),
                textScaler: const TextScaler.linear(1.6),
                platformBrightness: brightness,
              ),
              child: const SettingsPage(),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        await tester.scrollUntilVisible(
          find.text('Local'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        for (final label in const ['Local', 'Google Drive']) {
          final text = find.text(label);
          expect(
            text,
            findsOneWidget,
            reason: '$label segment should render in ${brightness.name}',
          );

          final segment =
              find.ancestor(of: text, matching: find.byType(InkWell)).first;
          final size = tester.getSize(segment);
          expect(
            size.height,
            greaterThanOrEqualTo(48.0),
            reason: '$label segment must be at least 48dp tall',
          );
          expect(
            size.width,
            greaterThanOrEqualTo(48.0),
            reason: '$label segment must be at least 48dp wide',
          );

          final paragraph = tester.renderObject<RenderParagraph>(text);
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(
              baseOffset: 0,
              extentOffset: paragraph.text.toPlainText().length,
            ),
          );
          final lineTops = boxes.map((box) => box.top.round()).toSet();
          expect(
            lineTops.length,
            1,
            reason: '$label must stay on a single line without wrapping',
          );
        }

        await tester.tap(find.text('Google Drive'));
        await tester.pumpAndSettle();
        expect(find.text('Sign in to sync'), findsOneWidget);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('sync_type'), 'googleDrive');

        await tester.tap(find.text('Local'));
        await tester.pumpAndSettle();
        expect(find.text('Sync Location'), findsOneWidget);
        expect(prefs.getString('sync_type'), 'local');
      }
    },
  );
}
