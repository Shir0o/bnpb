import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('macOS release signing configuration', () {
    test(
      'Release.entitlements declares Data Protection Keychain entitlements without unexpanded variables',
      () {
        final file = File('macos/Runner/Release.entitlements');
        expect(file.existsSync(), isTrue);

        final contents = file.readAsStringSync();
        final withoutComments = contents.replaceAll(
          RegExp(r'<!--[\s\S]*?-->'),
          '',
        );
        expect(
          withoutComments,
          contains('<key>com.apple.application-identifier</key>'),
        );
        expect(
          withoutComments,
          contains('<string>4DP58Y67SQ.com.bnpb.app</string>'),
        );
        expect(
          withoutComments,
          contains('<key>com.apple.developer.team-identifier</key>'),
        );
        expect(withoutComments, contains('<string>4DP58Y67SQ</string>'));
        expect(
          withoutComments,
          contains('<key>keychain-access-groups</key>'),
        );
        expect(
          withoutComments,
          isNot(contains(r'$(')),
          reason:
              'codesign --entitlements does not expand Xcode variables like \$(AppIdentifierPrefix)',
        );
      },
    );

    test(
      'sign_macos_app.sh fails fast when restricted entitlements lack MACOS_PROVISIONING_PROFILE',
      () {
        final tempDir = Directory.systemTemp.createTempSync('bnpb_sign_test_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        final dummyApp = Directory('${tempDir.path}/bnpb.app');
        Directory('${dummyApp.path}/Contents').createSync(recursive: true);

        final env = Map<String, String>.from(Platform.environment)
          ..remove('MACOS_PROVISIONING_PROFILE');

        final result = Process.runSync(
          'bash',
          ['tool/sign_macos_app.sh', dummyApp.path],
          environment: env,
          includeParentEnvironment: false,
        );

        expect(result.exitCode, isNonZero);
        expect(
          result.stderr.toString(),
          contains('MACOS_PROVISIONING_PROFILE'),
        );
      },
    );
  });
}
