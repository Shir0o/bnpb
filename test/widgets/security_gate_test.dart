import 'package:bnpb/services/security_service.dart';
import 'package:bnpb/widgets/security_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockSecurityService extends Mock implements SecurityService {}

void main() {
  late _MockSecurityService security;

  setUp(() {
    security = _MockSecurityService();
    when(() => security.hasPasscode()).thenAnswer((_) async => true);
    when(() => security.isBiometricEnabled()).thenAnswer((_) async => false);
    when(() => security.canUseBiometrics()).thenAnswer((_) async => false);
    when(() => security.getLockGracePeriod())
        .thenAnswer((_) async => const Duration(minutes: 1));
    when(() => security.verifyPasscode(any())).thenAnswer(
      (invocation) async => invocation.positionalArguments.first == '123456',
    );
    when(() => security.passcodeLockoutRemaining())
        .thenAnswer((_) async => Duration.zero);
    SecurityService.overrideForTest(security);
  });

  tearDown(SecurityService.resetTestOverride);

  Future<void> pumpGate(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: SecurityGate(child: Text('secret'))),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unlock(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
  }

  void background(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  }

  testWidgets('re-locks after a backgrounded grace period', (tester) async {
    await pumpGate(tester);
    expect(find.text('Enter your passcode'), findsOneWidget);

    await unlock(tester);
    expect(find.text('secret'), findsOneWidget);

    background(tester);
    await tester.pump();
    await tester.pump(const Duration(seconds: 60));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(find.text('secret'), findsNothing);
    expect(find.text('Enter your passcode'), findsOneWidget);
  });

  testWidgets('stays unlocked when returning within the grace period',
      (tester) async {
    await pumpGate(tester);
    await unlock(tester);

    background(tester);
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(minutes: 5));
    expect(find.text('secret'), findsOneWidget);
  });

  testWidgets('never locks when no passcode is configured', (tester) async {
    when(() => security.hasPasscode()).thenAnswer((_) async => false);
    await pumpGate(tester);
    expect(find.text('secret'), findsOneWidget);

    background(tester);
    await tester.pump();
    await tester.pump(const Duration(hours: 1));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(find.text('secret'), findsOneWidget);
    expect(find.text('Enter your passcode'), findsNothing);
  });

  testWidgets('losing focus does not start the auto-lock timer',
      (tester) async {
    await pumpGate(tester);
    await unlock(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    await tester.pump(const Duration(hours: 1));
    expect(find.text('secret'), findsOneWidget);
  });
}
