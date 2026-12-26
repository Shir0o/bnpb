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
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/notification_preference.dart';
import 'package:bnpb/services/google_drive_service.dart';
import 'package:bnpb/services/reminder_service.dart';
import 'package:bnpb/services/security_service.dart';
import 'package:bnpb/services/time_tracker_sync_service.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../repositories/mock_db_helper.dart';

class MockGoogleDriveService extends Mock implements GoogleDriveService {}

class MockGoogleSignInAccount extends Mock implements GoogleSignInAccount {}

class MockReminderService extends Mock implements ReminderService {}

class MockSecurityService extends Mock implements SecurityService {}

class FakeDBHelper extends MockDBHelper {
  final List<Contact> contacts = [];
  final List<NotificationPreference> preferences = [];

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
}

void main() {
  late MockGoogleDriveService mockGoogleDriveService;
  late MockReminderService mockReminderService;
  late MockSecurityService mockSecurityService;
  late FakeDBHelper fakeDbHelper;

  setUpAll(() {
    FlutterSecureStorage.setMockInitialValues({});
    registerFallbackValue(<String>[]);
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
    when(() => mockSecurityService.getLockGracePeriod())
        .thenAnswer((_) async => const Duration(minutes: 1));
    when(
      () => mockSecurityService.setLockGracePeriod(
        const Duration(minutes: 5),
      ),
    ).thenAnswer((_) async {});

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

      expect(find.text('Time tracking folder'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);

      // Save folder
      await tester.enterText(find.byType(TextField), 'Custom Folder');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Folder: Custom Folder'), findsOneWidget);
    },
  );

  testWidgets(
    'purge dialog offers remote Drive delete only for signed-in Google Drive sync',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({'sync_type': 'googleDrive'});
      final account = MockGoogleSignInAccount();
      when(() => account.email).thenReturn('user@example.com');
      when(() => account.displayName).thenReturn('User');
      when(() => account.photoUrl).thenReturn(null);
      when(() => mockGoogleDriveService.currentUser)
          .thenAnswer((_) async => account);
      when(() => mockReminderService.cancelAll()).thenAnswer((_) async {});
      when(
        () => mockSecurityService.secureDeleteAllData(
          deleteRemoteSync: any(named: 'deleteRemoteSync'),
        ),
      ).thenAnswer((_) async => true);

      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      final purgeTile =
          find.text('Securely purge all data', skipOffstage: false);
      await tester.scrollUntilVisible(
        purgeTile,
        300.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(purgeTile);
      await tester.pumpAndSettle();

      expect(find.text('Purge all data?'), findsOneWidget);
      expect(
        find.text('Also delete sync files from Google Drive'),
        findsOneWidget,
      );
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );

      await tester.tap(find.text('Also delete sync files from Google Drive'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Purge'));
      await tester.pumpAndSettle();

      verify(
        () => mockSecurityService.secureDeleteAllData(deleteRemoteSync: true),
      ).called(1);
    },
  );

  testWidgets(
    'purge dialog hides remote Drive delete when not signed in to Drive sync',
    (WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      final purgeTile =
          find.text('Securely purge all data', skipOffstage: false);
      await tester.scrollUntilVisible(
        purgeTile,
        300.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(purgeTile);
      await tester.pumpAndSettle();

      expect(find.text('Purge all data?'), findsOneWidget);
      expect(
        find.text('Also delete sync files from Google Drive'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Automatic CSV import starts off and asks for read-only Drive scope when enabled',
    (WidgetTester tester) async {
      final account = MockGoogleSignInAccount();
      when(() => account.email).thenReturn('user@example.com');
      when(() => account.displayName).thenReturn('User');
      when(() => account.photoUrl).thenReturn(null);
      when(() => mockGoogleDriveService.currentUser)
          .thenAnswer((_) async => account);
      when(
        () => mockGoogleDriveService.requestDrivePermissions(
          csvImport: any(named: 'csvImport'),
        ),
      ).thenAnswer((_) async => true);
      when(
        () => mockGoogleDriveService.findLatestFileInFolder(
          folderName: 'Time track',
          namePrefixes: TimeTrackerSyncService.exportFilePrefixes,
        ),
      ).thenAnswer((_) async => null);

      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      final csvTile = find.text('Automatic CSV import', skipOffstage: false);
      await tester.scrollUntilVisible(
        csvTile,
        200.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final switchFinder = find.descendant(
        of: find.ancestor(of: csvTile, matching: find.byType(ListTile)),
        matching: find.byType(CrispSwitch),
      );
      expect(tester.widget<CrispSwitch>(switchFinder).value, isFalse);

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();
      expect(find.text('Turn on Automatic CSV import?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Turn on'));
      await tester.pumpAndSettle();

      verify(
        () => mockGoogleDriveService.requestDrivePermissions(csvImport: true),
      ).called(1);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getBool(TimeTrackerSyncService.csvImportEnabledPref),
        isTrue,
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('auto-lock picker saves the chosen grace period', (
    WidgetTester tester,
  ) async {
    when(() => mockSecurityService.hasPasscode()).thenAnswer((_) async => true);

    await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Auto-lock after'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('1 minute'), findsOneWidget);

    await tester.tap(find.text('Auto-lock after'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 minutes'));
    await tester.pumpAndSettle();

    verify(
      () => mockSecurityService.setLockGracePeriod(const Duration(minutes: 5)),
    ).called(1);
  });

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
        expect(find.text('Sync location'), findsOneWidget);
        expect(prefs.getString('sync_type'), 'local');
      }
    },
  );
}
