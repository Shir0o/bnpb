import 'package:bnpb/services/security_service.dart';
import 'package:bnpb/services/sync_encryption.dart';
import 'package:bnpb/services/sync_migrator.dart';
import 'package:bnpb/services/sync_service.dart';
import 'package:bnpb/widgets/sync_encryption_flows.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/sync_crypto_fakes.dart';

class MockSyncService extends Mock implements SyncService {}

class MockSecurityService extends Mock implements SecurityService {}

SyncEncryptionState _onState() => SyncEncryptionState(
      SyncEncryptionStatus.on,
      key: testSyncKey(1),
    );

SyncMigrationReport _laterReport() => SyncMigrationReport()
  ..total = 2
  ..converted = 1
  ..laterFiles = 1
  ..laterDeviceIds.add('stranger-device');

Future<void> _openFlow(WidgetTester tester, SyncService service) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () =>
                  showSyncEncryptionFlow(context, service: service),
              child: const Text('Open sync encryption'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open sync encryption'));
  await tester.pumpAndSettle();
}

/// Lets any toast timers finish so the test ends with none pending.
Future<void> _drainToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
}

void main() {
  late MockSecurityService security;

  setUp(() {
    security = MockSecurityService();
    when(() => security.hasPasscode()).thenAnswer((_) async => false);
    when(() => security.isBiometricEnabled()).thenAnswer((_) async => false);
    SecurityService.overrideForTest(security);
  });

  tearDown(() {
    SecurityService.resetTestOverride();
  });

  testWidgets(
      'later-files confirmation lists the device and leaves the files on '
      'Cancel', (tester) async {
    final service = MockSyncService();
    when(() => service.refreshEncryptionState())
        .thenAnswer((_) async => _onState());
    when(() => service.getSkippedFileCounts()).thenAnswer((_) async => {});
    when(() => service.encryptExistingFiles(
          earlierPassphrases: any(named: 'earlierPassphrases'),
          includeLaterFiles: any(named: 'includeLaterFiles'),
          onProgress: any(named: 'onProgress'),
        )).thenAnswer((_) async => _laterReport());

    await _openFlow(tester, service);
    await tester.tap(find.text('Encrypt existing sync files'));
    await tester.pumpAndSettle();

    expect(find.text('Unencrypted files written later'), findsOneWidget);
    expect(find.textContaining('stranger'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Unencrypted files written later'), findsNothing);
    verify(() => service.encryptExistingFiles(
          earlierPassphrases: const [],
          includeLaterFiles: false,
          onProgress: any(named: 'onProgress'),
        )).called(1);
    verifyNever(() => service.encryptExistingFiles(
          earlierPassphrases: any(named: 'earlierPassphrases'),
          includeLaterFiles: true,
          onProgress: any(named: 'onProgress'),
        ));
  });

  testWidgets('later-files confirmation converts them when confirmed',
      (tester) async {
    final service = MockSyncService();
    when(() => service.refreshEncryptionState())
        .thenAnswer((_) async => _onState());
    when(() => service.getSkippedFileCounts()).thenAnswer((_) async => {});
    var runs = 0;
    when(() => service.encryptExistingFiles(
          earlierPassphrases: any(named: 'earlierPassphrases'),
          includeLaterFiles: any(named: 'includeLaterFiles'),
          onProgress: any(named: 'onProgress'),
        )).thenAnswer((_) async {
      runs++;
      return runs == 1
          ? _laterReport()
          : (SyncMigrationReport()
            ..total = 1
            ..converted = 1);
    });

    await _openFlow(tester, service);
    await tester.tap(find.text('Encrypt existing sync files'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Encrypt them too'));
    await tester.pumpAndSettle();

    verify(() => service.encryptExistingFiles(
          earlierPassphrases: const [],
          includeLaterFiles: true,
          onProgress: any(named: 'onProgress'),
        )).called(1);
    expect(find.text('Unencrypted files written later'), findsNothing);
  });

  testWidgets('off state offers encryption setup or explicit plaintext opt-in',
      (tester) async {
    final service = MockSyncService();
    when(() => service.refreshEncryptionState())
        .thenAnswer((_) async => const SyncEncryptionState(
              SyncEncryptionStatus.off,
            ));
    when(() => service.allowPlaintextSync()).thenAnswer((_) async {});

    await _openFlow(tester, service);

    expect(find.text('Set up sync encryption'), findsOneWidget);
    expect(find.text('Turn on encryption'), findsOneWidget);
    expect(find.text('Sync without encryption'), findsOneWidget);

    await tester.tap(find.text('Sync without encryption'));
    await tester.pumpAndSettle();

    expect(find.text('Sync without encryption?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    verifyNever(() => service.allowPlaintextSync());

    await tester.tap(find.text('Open sync encryption'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync without encryption'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use unencrypted sync'));
    await tester.pumpAndSettle();

    verify(() => service.allowPlaintextSync()).called(1);
    expect(find.textContaining('without encryption'), findsWidgets);
    await _drainToasts(tester);
  });

  testWidgets('unknown-key warning enables only after confirmation',
      (tester) async {
    final service = MockSyncService();
    when(() => service.refreshEncryptionState())
        .thenAnswer((_) async => const SyncEncryptionState(
              SyncEncryptionStatus.off,
            ));
    var enables = 0;
    when(() => service.enableEncryption(
          any(),
          createRecoveryCode: any(named: 'createRecoveryCode'),
          allowUnknownEncryptedFiles: any(named: 'allowUnknownEncryptedFiles'),
        )).thenAnswer((_) async {
      enables++;
      if (enables == 1) {
        throw const SyncUnknownEncryptedFilesException(2);
      }
      return SyncEnableResult(testSyncKey(1));
    });

    await _openFlow(tester, service);
    await tester.tap(find.text('Turn on encryption'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'a long shared sync passphrase');
    await tester.enterText(fields.at(1), 'a long shared sync passphrase');
    await tester.tap(find.widgetWithText(FilledButton, 'Turn on'));
    await tester.pumpAndSettle();

    expect(find.text('Encrypted files under another key'), findsOneWidget);
    expect(find.textContaining('2 encrypted sync files'), findsOneWidget);

    await tester.tap(find.text('Turn on anyway'));
    await tester.pumpAndSettle();

    verify(() => service.enableEncryption(
          'a long shared sync passphrase',
          createRecoveryCode: true,
          allowUnknownEncryptedFiles: false,
        )).called(1);
    verify(() => service.enableEncryption(
          'a long shared sync passphrase',
          createRecoveryCode: true,
          allowUnknownEncryptedFiles: true,
        )).called(1);

    // The offer to encrypt existing files follows; decline it.
    expect(find.text('Encrypt existing sync files?'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
  });

  testWidgets('unknown-key warning can be cancelled', (tester) async {
    final service = MockSyncService();
    when(() => service.refreshEncryptionState())
        .thenAnswer((_) async => const SyncEncryptionState(
              SyncEncryptionStatus.off,
            ));
    when(() => service.enableEncryption(
          any(),
          createRecoveryCode: any(named: 'createRecoveryCode'),
          allowUnknownEncryptedFiles: any(named: 'allowUnknownEncryptedFiles'),
        )).thenThrow(const SyncUnknownEncryptedFilesException(1));

    await _openFlow(tester, service);
    await tester.tap(find.text('Turn on encryption'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'a long shared sync passphrase');
    await tester.enterText(fields.at(1), 'a long shared sync passphrase');
    await tester.tap(find.widgetWithText(FilledButton, 'Turn on'));
    await tester.pumpAndSettle();

    expect(find.text('Encrypted files under another key'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Encrypted files under another key'), findsNothing);
    verifyNever(() => service.enableEncryption(
          any(),
          createRecoveryCode: any(named: 'createRecoveryCode'),
          allowUnknownEncryptedFiles: true,
        ));
  });

  testWidgets('manage dialog shows a new recovery code once', (tester) async {
    final service = MockSyncService();
    when(() => service.refreshEncryptionState())
        .thenAnswer((_) async => _onState());
    when(() => service.getSkippedFileCounts()).thenAnswer((_) async => {});
    const code = 'ABCD-EFGH-IJKL-MNOP-QRST-UVWX-YZ';
    when(() => service.newRecoveryCode()).thenAnswer((_) async => code);

    await _openFlow(tester, service);
    await tester.tap(find.text('New recovery code'));
    await tester.pumpAndSettle();

    expect(find.text('Your recovery code'), findsOneWidget);
    expect(find.text(code), findsOneWidget);

    await tester.tap(find.text("I've saved it"));
    await tester.pumpAndSettle();
    expect(find.text('Your recovery code'), findsNothing);
  });

  testWidgets('"Turn off on this device" needs the app lock passcode',
      (tester) async {
    when(() => security.hasPasscode()).thenAnswer((_) async => true);
    when(() => security.verifyPasscode(any()))
        .thenAnswer((inv) async => inv.positionalArguments.first == '1234');
    final service = MockSyncService();
    when(() => service.refreshEncryptionState()).thenAnswer(
      (_) async => SyncEncryptionState(
        SyncEncryptionStatus.keyFileMissing,
        key: testSyncKey(1),
      ),
    );
    when(() => service.forgetEncryptionOnThisDevice(
          onProgress: any(named: 'onProgress'),
        )).thenAnswer(
      (_) async => SyncMigrationReport()
        ..total = 1
        ..converted = 1,
    );

    await _openFlow(tester, service);
    expect(find.text('Sync key file missing'), findsOneWidget);
    await tester.tap(find.text('Turn off on this device'));
    await tester.pumpAndSettle();

    expect(find.text('Enter your passcode'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '0000');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('Wrong passcode'), findsOneWidget);
    verifyNever(() => service.forgetEncryptionOnThisDevice(
          onProgress: any(named: 'onProgress'),
        ));
    await _drainToasts(tester);

    await _openFlow(tester, service);
    await tester.tap(find.text('Turn off on this device'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    verify(() => service.forgetEncryptionOnThisDevice(
          onProgress: any(named: 'onProgress'),
        )).called(1);
    expect(find.text('Sync encryption is off on this device'), findsOneWidget);
    await _drainToasts(tester);
  });
}
