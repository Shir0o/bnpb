import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:bnpb/db/daos/prayer_list_dao.dart';
import 'package:bnpb/db/db_helper.dart';
import 'package:bnpb/main.dart';
import 'package:bnpb/models/contact.dart';
import 'package:bnpb/models/contact_stage.dart';
import 'package:bnpb/models/interaction.dart';
import 'package:bnpb/models/notification_preference.dart';
import 'package:bnpb/models/prayer_request.dart';
import 'package:bnpb/models/relationship.dart';
import 'package:bnpb/screens/add_contact_page.dart';
import 'package:bnpb/screens/analytics_page.dart';
import 'package:bnpb/screens/contact_details_page.dart';
import 'package:bnpb/screens/home_page.dart';
import 'package:bnpb/screens/notification_settings_page.dart';
import 'package:bnpb/screens/settings_page.dart';
import 'package:bnpb/services/google_drive_service.dart';
import 'package:bnpb/services/reminder_service.dart';
import 'package:bnpb/services/security_service.dart';
import 'package:bnpb/services/contact_service.dart';
import 'package:bnpb/widgets/crisp_page_header.dart';
import 'package:bnpb/widgets/export_options_sheet.dart';
import 'package:bnpb/widgets/log_interaction_sheet.dart';
import 'package:bnpb/widgets/people_card.dart';
import 'package:bnpb/widgets/smooth_expansion_tile.dart';

import 'repositories/mock_db_helper.dart';

class MockGoogleDriveService extends Mock implements GoogleDriveService {}

class MockPrayerListDao extends Mock implements PrayerListDao {}

class MockReminderService extends Mock implements ReminderService {}

class MockSecurityService extends Mock implements SecurityService {}

class FakeDBHelper extends MockDBHelper {
  final MockPrayerListDao prayerListDaoStub = MockPrayerListDao();

  @override
  PrayerListDao get prayerListDao => prayerListDaoStub;

  final List<Contact> contacts = [];
  final List<PrayerRequest> prayerRequests = [];
  final List<Interaction> interactions = [];
  final List<NotificationPreference> preferences = [];
  final Map<PrayerRequestStatus, int> counts = {
    PrayerRequestStatus.pending: 0,
    PrayerRequestStatus.answered: 0,
    PrayerRequestStatus.archived: 0,
  };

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
  Future<Map<PrayerRequestStatus, int>> getPrayerRequestCounts() async {
    return counts;
  }

  @override
  Future<List<String>> getPrayerCategories() async =>
      const ['Health', 'Family'];

  @override
  Future<List<PrayerRequest>> getPrayerRequests({
    PrayerRequestStatus? status,
    int? limit,
    bool latestAnsweredFirst = false,
    DateTime? updatedSince,
    bool includeDeleted = false,
  }) async {
    final List<PrayerRequest> filtered = prayerRequests
        .where((pr) => includeDeleted ? true : pr.deletedAt == null)
        .where((pr) => status == null ? true : pr.status == status)
        .toList();
    if (limit == null) return filtered;
    return filtered.take(limit).toList();
  }

  @override
  Future<List<Interaction>> getPrayerFocusInteractions({int? limit}) async {
    return interactions;
  }

  @override
  Future<List<Interaction>> getInteractionsForContact(String contactId) async {
    return interactions
        .where((i) => i.participantIds.contains(contactId))
        .toList();
  }

  @override
  Future<List<Relationship>> getRelationshipsForContact(
    String contactId,
  ) async {
    return [];
  }

  @override
  Future<List<NotificationPreference>> getNotificationPreferences({
    NotificationScopeType? scopeType,
  }) async {
    if (scopeType == null) return preferences;
    return preferences.where((p) => p.scopeType == scopeType).toList();
  }

  @override
  Future<NotificationPreference?> getNotificationPreference({
    required NotificationScopeType scopeType,
    required String scopeId,
    required ReminderChannel channel,
  }) async {
    for (final preference in preferences) {
      if (preference.scopeType == scopeType &&
          preference.scopeId == scopeId &&
          preference.channel == channel) {
        return preference;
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
}

/// Points path_provider at a throwaway directory so backup/export surfaces
/// can settle instead of waiting on a missing platform channel.
class MockPathProviderPlatform extends PathProviderPlatform {
  MockPathProviderPlatform(this.documentPath);

  final String documentPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => documentPath;
}

void main() {
  late MockGoogleDriveService mockGoogleDriveService;
  late MockReminderService mockReminderService;
  late MockSecurityService mockSecurityService;
  late FakeDBHelper fakeDbHelper;
  late Directory tempDir;

  setUpAll(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'onboarding.completed': true,
    });

    tempDir = Directory.systemTemp.createTempSync('ui_ux_audit');
    PathProviderPlatform.instance = MockPathProviderPlatform(tempDir.path);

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

    fakeDbHelper = FakeDBHelper();
    when(() => fakeDbHelper.prayerListDaoStub.getAllPrayerListContactIds())
        .thenAnswer((_) async => <String>[]);

    GoogleDriveService.overrideForTest(mockGoogleDriveService);
    ReminderService.overrideForTest(mockReminderService);
    SecurityService.overrideForTest(mockSecurityService);
    DBHelper.overrideForTest(fakeDbHelper);
    ContactService().clearCache();

    fakeDbHelper.contacts.addAll([
      Contact(
        id: 'c1',
        firstName: 'Sarah',
        lastName: 'Jenkins',
        location: 'San Francisco',
        updatedAt: DateTime.now(),
      ),
      Contact(
        id: 'c2',
        firstName: 'David',
        lastName: 'Kim',
        location: 'Seattle',
        updatedAt: DateTime.now(),
      ),
    ]);
    fakeDbHelper.counts[PrayerRequestStatus.pending] = 4;
    fakeDbHelper.counts[PrayerRequestStatus.answered] = 12;
    fakeDbHelper.counts[PrayerRequestStatus.archived] = 2;
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
    ContactService().clearCache();
    GoogleDriveService.resetTestOverride();
    ReminderService.resetTestOverride();
    SecurityService.resetTestOverride();
    DBHelper.resetTestOverride();
  });

  /// Renders the audit with Flutter's built-in test font so the pixel-based
  /// contrast guideline isn't skewed by bundled font anti-aliasing.
  ThemeData auditTheme(Brightness brightness) {
    final theme = buildAppTheme(brightness, 13.0);
    return theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'Ahem'),
      primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'Ahem'),
    );
  }

  Widget createTestWidget({
    required Brightness brightness,
    required double textScale,
    required Size size,
    EdgeInsets padding = EdgeInsets.zero,
  }) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: auditTheme(Brightness.light),
      darkTheme: auditTheme(Brightness.dark),
      themeMode:
          brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          padding: padding,
          viewPadding: padding,
          textScaler: TextScaler.linear(textScale),
          platformBrightness: brightness,
        ),
        child: const MainPage(),
      ),
    );
  }

  /// True for the "A RenderFlex overflowed by N pixels" diagnostic that the
  /// layout engine reports through [FlutterError.onError].
  bool isOverflowError(FlutterErrorDetails details) {
    final message = details.exceptionAsString();
    return message.contains('A RenderFlex overflowed') ||
        message.contains('overflowed by');
  }

  Future<void> runVariantAudit(
    WidgetTester tester, {
    required String name,
    required Size size,
    required Brightness brightness,
    required double textScale,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final List<FlutterErrorDetails> errors = [];
    final originalOnError = FlutterError.onError;
    // Overflow diagnostics are collected and asserted at the next checkpoint
    // (which gives a named, actionable failure) instead of being re-reported
    // to the test binding. Every other Flutter error still fails the test.
    FlutterError.onError = (FlutterErrorDetails details) {
      if (isOverflowError(details)) {
        errors.add(details);
      } else {
        originalOnError?.call(details);
      }
    };

    /// Goldens are only written/compared when the suite is run with
    /// `--update-goldens`. CI never compares pixels, so platform font
    /// differences cannot fail the build.
    Future<void> captureGolden(String state) async {
      if (autoUpdateGoldenFiles) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/${name}_${state.replaceAll(' ', '_')}.png',
          ),
        );
      }
    }

    /// Fails with a descriptive reason when any RenderFlex overflow was
    /// reported since the last checkpoint, then asserts the accessibility
    /// guidelines on the currently visible screen.
    Future<void> checkpoint(String state, {bool settle = true}) async {
      if (settle) {
        await tester.pumpAndSettle();
      } else {
        // Views that hold a perpetual progress indicator (e.g. a sheet whose
        // file-system future cannot resolve under fake async) never settle.
        await tester.pump(const Duration(milliseconds: 300));
      }

      // Any exception that escaped the framework (layout, build, or paint)
      // fails the audit at the checkpoint for the view that caused it.
      final escaped = tester.takeException();
      expect(
        escaped,
        isNull,
        reason: 'No layout/render exceptions expected in $name / $state',
      );

      final overflowErrors = errors.where(isOverflowError).toList();
      errors.clear();
      expect(
        overflowErrors,
        isEmpty,
        reason: 'Zero RenderFlex overflows expected in $name / $state',
      );

      await expectLater(
        tester,
        meetsGuideline(androidTapTargetGuideline),
        reason:
            'Android tap targets must be at least 48x48dp in $name / $state',
      );
      await expectLater(
        tester,
        meetsGuideline(textContrastGuideline),
        reason: 'Text contrast must meet WCAG 4.5:1 in $name / $state',
      );

      await captureGolden(state);
    }

    Finder navIcon(IconData icon) {
      return find.descendant(
        of: find.byType(NavigationBar),
        matching: find.byIcon(icon),
      );
    }

    Future<void> tapTab(IconData icon, String state) async {
      await tester.tap(navIcon(icon));
      await checkpoint(state);
    }

    /// Scrolls the settings list until [label] is on screen, then taps it.
    /// Items are visited top to bottom so the scroll only ever moves forward.
    Future<void> tapSettingsItem(String label, String state) async {
      final settingsScrollable = find
          .descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text(label),
        180,
        scrollable: settingsScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await checkpoint(state);
    }

    Future<void> openContactDetails() async {
      // Contacts live under collapsible location groups on the home feed, and
      // the same people can also appear in recommendation tiles, so scope the
      // tappable targets to the location tile and the PeopleCard.
      final homeScrollable = find
          .descendant(
            of: find.byType(HomePage),
            matching: find.byType(Scrollable),
          )
          .first;

      Future<void> revealOnHome(Finder finder, String label) async {
        for (var attempt = 0;
            attempt < 12 && finder.evaluate().isEmpty;
            attempt++) {
          await tester.drag(homeScrollable, const Offset(0, -200));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, findsWidgets, reason: '$label should exist on Home');
        await tester.ensureVisible(finder.first);
        await tester.pumpAndSettle();
      }

      final locationTile = find.ancestor(
        of: find.text('San Francisco'),
        matching: find.byType(SmoothExpansionTile),
      );
      await revealOnHome(locationTile, 'San Francisco group');
      await tester.tap(locationTile.first);
      await checkpoint('home location expanded');

      final sarahName = find.descendant(
        of: find.byType(PeopleCard),
        matching: find.text('Sarah Jenkins'),
      );
      expect(sarahName, findsOneWidget);
      final sarahNameSize = tester.getSize(sarahName);
      expect(
        sarahNameSize.width,
        greaterThanOrEqualTo(120),
        reason: 'Sarah Jenkins must not collapse into a narrow vertical column '
            'in $name (size: $sarahNameSize)',
      );
      expect(
        sarahNameSize.height,
        lessThanOrEqualTo(80),
        reason: 'Sarah Jenkins must stay compact within two lines in $name '
            '(size: $sarahNameSize)',
      );

      final firstNamePill = find.descendant(
        of: find.byType(PeopleCard),
        matching: find.text('First'),
      );
      expect(firstNamePill, findsOneWidget);
      final firstNamePillRect = tester.getRect(firstNamePill);
      expect(
        firstNamePillRect.left >= 0 && firstNamePillRect.right <= size.width,
        isTrue,
        reason: 'First stage pill must stay within viewport bounds in $name '
            '(rect: $firstNamePillRect, width: ${size.width})',
      );

      final sarahCard = find.descendant(
        of: find.byType(PeopleCard),
        matching: find.text('Sarah Jenkins'),
      );
      await revealOnHome(sarahCard, 'Sarah Jenkins card');
      await tester.tap(sarahCard);
      await checkpoint('contact details');
      expect(find.byType(ContactDetailsPage), findsOneWidget);
      for (final stage in ContactStage.values) {
        final stageChip = find.text(stage.shortLabel);
        expect(
          stageChip,
          findsOneWidget,
          reason: 'Stage chip "${stage.shortLabel}" should be visible in $name',
        );
        final rect = tester.getRect(stageChip);
        expect(
          rect.left >= 0 && rect.right <= size.width,
          isTrue,
          reason:
              'Stage chip "${stage.shortLabel}" must be horizontally contained '
              'within the viewport in $name (rect: $rect, width: ${size.width})',
        );
      }
    }

    try {
      await tester.pumpWidget(
        createTestWidget(
          brightness: brightness,
          textScale: textScale,
          size: size,
        ),
      );
      await checkpoint('home');

      // ---------------------------------------------------------------
      // Home tab: header actions, sheets, and the prayer surfaces.
      // ---------------------------------------------------------------

      // The More menu holds Backup and restore and Export.
      await tester.tap(find.byTooltip('More options'));
      await checkpoint('home more menu');
      expect(find.text('Backup and restore'), findsOneWidget);

      // Export options bottom sheet: the widest set of controls on Home.
      await tester.tap(find.text('Export'));
      await checkpoint('export sheet');
      expect(find.byType(ExportOptionsSheet), findsOneWidget);
      expect(find.text('Export contacts'), findsOneWidget);

      await tester.tap(find.byTooltip('Cancel export'));
      await checkpoint('home after export sheet');
      expect(find.byType(ExportOptionsSheet), findsNothing);

      // Backup & restore bottom sheet (empty-state "no backups" view).
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Backup and restore'));
      await checkpoint('backup restore sheet', settle: false);
      expect(find.text('Restore from backup'), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await checkpoint('home after restore sheet');
      expect(find.text('Restore from backup'), findsNothing);

      // Prayer diary tab plus its filter tabs and log sheet.
      await tapTab(Icons.menu_book_outlined, 'prayer diary');
      expect(find.text('Prayer diary'), findsOneWidget);

      // The filter chips scroll sideways on narrow screens.
      await tester.ensureVisible(find.text('Answered').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Answered').first);
      await checkpoint('prayer diary answered filter');
      final answeredChip = tester.widget<Semantics>(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label?.startsWith('Answered,') == true,
        ),
      );
      expect(
        answeredChip.properties.selected,
        isTrue,
        reason: 'Tapping Answered selects the filter',
      );

      await tester.tap(find.byTooltip('Log prayer request'));
      await checkpoint('log prayer request sheet');

      await tester.tap(find.byTooltip('Close'));
      await checkpoint('prayer diary after log sheet');

      // Pray tab (empty state; the merged list of all contacts).
      await tapTab(Icons.people_outline_rounded, 'prayer lists');
      expect(find.text('Prayer list'), findsOneWidget);
      expect(find.byTooltip('Back'), findsNothing);

      await tapTab(Icons.home_outlined, 'home after prayer lists');

      // ---------------------------------------------------------------
      // Contact details: delete confirmation, relationship dialog, log sheet.
      // ---------------------------------------------------------------
      await openContactDetails();

      final deleteContact = find.descendant(
        of: find.byType(AppBar),
        matching: find.byIcon(Icons.delete_outline),
      );
      await tester.tap(deleteContact);
      await checkpoint('delete contact dialog');
      expect(find.text('Delete contact'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await checkpoint('contact details after delete dialog');
      expect(find.text('Delete contact'), findsNothing);

      await tester.tap(find.text('Log interaction'));
      await checkpoint('log interaction sheet');
      expect(find.byType(LogInteractionSheet), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(LogInteractionSheet),
          matching: find.text('Log interaction'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byIcon(Icons.close));
      await checkpoint('contact details after log sheet');
      expect(find.byType(LogInteractionSheet), findsNothing);

      await tester.pageBack();
      await checkpoint('home after contact details');

      // ---------------------------------------------------------------
      // Analytics tab: period review screen and its period chips.
      // ---------------------------------------------------------------
      await tapTab(Icons.insights_outlined, 'analytics tab');

      final analyticsScrollable = find
          .descendant(
            of: find.byType(AnalyticsPage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Period review'),
        150,
        scrollable: analyticsScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Period review'));
      await checkpoint('review page');
      expect(find.text('Review'), findsOneWidget);

      await tester.tap(find.text('Year'));
      await checkpoint('review page year period');

      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await checkpoint('analytics after review');

      // ---------------------------------------------------------------
      // Add contact (the + on Home): the form.
      // ---------------------------------------------------------------
      await tapTab(Icons.home_outlined, 'home before add contact');
      // Home hides its header after scrolling down; a short scroll up shows
      // the header (and its Add contact button) again.
      await tester.drag(
        find
            .descendant(
              of: find.byType(HomePage),
              matching: find.byType(Scrollable),
            )
            .first,
        const Offset(0, 300),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add contact'));
      await checkpoint('add contact page');

      final saveText = find.descendant(
        of: find.byType(AddContactPage),
        matching: find.text('Save'),
      );
      expect(saveText, findsOneWidget);
      final saveTextWidget = tester.widget<Text>(saveText);
      final saveColorScheme = Theme.of(tester.element(saveText)).colorScheme;
      expect(
        saveTextWidget.style?.color,
        saveColorScheme.onPrimary,
        reason: 'Save button text must use colorScheme.onPrimary in $name',
      );
      final saveMaterialAncestors = find
          .ancestor(of: saveText, matching: find.byType(Material))
          .evaluate()
          .map((element) => element.widget as Material)
          .where((material) => material.color == saveColorScheme.primary);
      expect(
        saveMaterialAncestors,
        isNotEmpty,
        reason:
            'Save button must be painted by a Material using colorScheme.primary in $name',
      );

      await tester.tap(find.text('Save'));
      await checkpoint('add contact validation');

      await tester.pageBack();
      await checkpoint('home after add contact');

      // ---------------------------------------------------------------
      // Settings tab: reminder defaults, notification overrides, security,
      // data tools, and the privacy policy.
      // ---------------------------------------------------------------
      await tapTab(Icons.settings_outlined, 'settings tab');

      await tester.tap(find.text('Global reminder defaults'));
      await checkpoint('global reminders expanded');

      await tapSettingsItem(
        'Contact & category overrides',
        'notification settings',
      );
      expect(find.byType(NotificationSettingsPage), findsOneWidget);

      await tester.pageBack();
      await checkpoint('settings after notification settings');

      await tapSettingsItem('Enable passcode', 'set passcode dialog');
      expect(find.text('Set passcode'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await checkpoint('settings after passcode dialog');
      expect(find.text('Set passcode'), findsNothing);

      await tapSettingsItem('Export options', 'settings export sheet');
      expect(find.byType(ExportOptionsSheet), findsOneWidget);

      await tester.tap(find.byTooltip('Cancel export'));
      await checkpoint('settings after export sheet');
      expect(find.byType(ExportOptionsSheet), findsNothing);

      await tapSettingsItem('Securely purge all data', 'purge data dialog');
      expect(find.text('Purge all data?'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await checkpoint('settings after purge dialog');
      expect(find.text('Purge all data?'), findsNothing);

      await tapSettingsItem('Privacy policy', 'privacy policy');
      expect(find.text('Privacy & usage'), findsOneWidget);

      await tester.pageBack();
      await checkpoint('settings after privacy policy');

      // Back to the initial tab to confirm the shell survives the round trip.
      await tapTab(Icons.home_outlined, 'back to home');
    } finally {
      FlutterError.onError = originalOnError;
    }
  }

  testWidgets(
    'UI/UX usability audit - phone_light (390x844 @ 1.0x)',
    (WidgetTester tester) async {
      await runVariantAudit(
        tester,
        name: 'phone_light',
        size: const Size(390, 844),
        brightness: Brightness.light,
        textScale: 1.0,
      );
    },
  );

  testWidgets(
    'UI/UX usability audit - phone_dark (390x844 @ 1.0x)',
    (WidgetTester tester) async {
      await runVariantAudit(
        tester,
        name: 'phone_dark',
        size: const Size(390, 844),
        brightness: Brightness.dark,
        textScale: 1.0,
      );
    },
  );

  testWidgets(
    'UI/UX usability audit - small_large_font (320x568 @ 1.6x)',
    (WidgetTester tester) async {
      await runVariantAudit(
        tester,
        name: 'small_large_font',
        size: const Size(320, 568),
        brightness: Brightness.light,
        textScale: 1.6,
      );
    },
  );

  // A tall status bar (camera cutout) and the gesture bar are applied once,
  // on every tab, with nothing blank added beyond the header's own padding.
  for (final textScale in [1.0, 1.6]) {
    testWidgets('every tab clears the system bars without a gap @ $textScale', (
      WidgetTester tester,
    ) async {
      // Wide enough that the test font's square glyphs keep each nav label on
      // one line, as the real font does on a phone.
      const size = Size(560, 918);
      const insets = EdgeInsets.only(top: 64, bottom: 37);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        createTestWidget(
          brightness: Brightness.dark,
          textScale: textScale,
          size: size,
          padding: insets,
        ),
      );
      await tester.pumpAndSettle();

      final tabs = {
        Icons.home_outlined: 'Contacts',
        Icons.people_outline_rounded: 'Prayer list',
        Icons.menu_book_outlined: 'Prayer diary',
        Icons.insights_outlined: 'Insights',
        Icons.settings_outlined: 'Settings',
      };
      for (final MapEntry(key: icon, value: title) in tabs.entries) {
        final bar = find.byType(NavigationBar);
        await tester.tap(
          find.descendant(of: bar, matching: find.byIcon(icon)),
        );
        await tester.pumpAndSettle();

        final titleRect = tester.getRect(
          find.descendant(
            of: find.byType(CrispPageHeader),
            matching: find.text(title),
          ),
        );
        expect(
          titleRect.top - insets.top,
          inInclusiveRange(0, 16),
          reason: '$title below the status bar',
        );

        final barRect = tester.getRect(bar);
        expect(barRect.bottom, size.height);
        expect(barRect.height, 64 + insets.bottom, reason: title);
        final labels = find.descendant(of: bar, matching: find.byType(Text));
        for (final label in labels.evaluate()) {
          final rect = tester.getRect(find.byWidget(label.widget));
          expect(
            rect.bottom,
            lessThanOrEqualTo(size.height - insets.bottom),
            reason: 'nav label above the gesture bar on $title',
          );
        }
      }
    });
  }
}
