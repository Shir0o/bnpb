import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bnpb/widgets/export_options_sheet.dart';
import 'package:bnpb/models/contact.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('ExportOptionsSheet displays all export format buttons', (
    WidgetTester tester,
  ) async {
    final contacts = [Contact(id: '1', firstName: 'Alice')];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ExportOptionsSheet(contacts: contacts)),
      ),
    );

    // Verify format buttons exist
    expect(find.text('Export JSON'), findsOneWidget);
    expect(find.text('Export CSV'), findsOneWidget);
    expect(find.text('Export PDF'), findsOneWidget);
    expect(find.text('Create encrypted archive'), findsOneWidget);

    // Verify field selection exists
    expect(find.text('First name'), findsOneWidget);
    expect(find.text('Nickname'), findsOneWidget);
  });

  testWidgets(
    'ExportOptionsSheet keeps fields visible at 320x568 with 1.6x text',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final contacts = [Contact(id: '1', firstName: 'Alice')];
      late BuildContext pageContext;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                pageContext = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      showModalBottomSheet<void>(
        context: pageContext,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => ExportOptionsSheet(contacts: contacts),
      );
      await tester.pumpAndSettle();

      // No layout exceptions or RenderFlex overflows on the compact viewport.
      expect(tester.takeException(), isNull);

      // The first field checkbox is on screen instead of being pushed below
      // the pinned action footer.
      expect(find.text('First name'), findsOneWidget);
      final firstField = find.byType(CheckboxListTile).first;
      final firstFieldRect = tester.getRect(firstField);
      expect(firstFieldRect.top, greaterThanOrEqualTo(0));
      expect(firstFieldRect.bottom, lessThanOrEqualTo(568));

      // All controls still exist and remain reachable by scrolling.
      expect(find.text('Export CSV'), findsOneWidget);
      expect(find.text('Export PDF'), findsOneWidget);
      expect(find.text('Export JSON'), findsOneWidget);
      expect(find.text('Create encrypted archive'), findsOneWidget);
      expect(
        find.widgetWithText(TextField, 'Encrypted archive passphrase'),
        findsOneWidget,
      );

      await expectLater(
        tester,
        meetsGuideline(androidTapTargetGuideline),
      );
      await expectLater(
        tester,
        meetsGuideline(textContrastGuideline),
      );
    },
  );
}
