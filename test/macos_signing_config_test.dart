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

    test(
      'entitlements files avoid double hyphens inside XML comments',
      () {
        // XML forbids `--` in comments, and AMFI's parser enforces it even
        // though plutil is lenient: codesign fails with
        // "AMFIUnserializeXML: syntax error" before signing.
        final files = Directory('macos/Runner')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.entitlements'));

        expect(files, isNotEmpty);
        for (final file in files) {
          final contents = file.readAsStringSync();
          final comments = RegExp(
            r'<!--([\s\S]*?)-->',
          ).allMatches(contents).map((m) => m.group(1)!);
          for (final comment in comments) {
            expect(
              comment,
              isNot(contains('--')),
              reason: '${file.path} has "--" inside an XML comment',
            );
          }
        }
      },
    );

    test(
      'release workflow builds macOS unsigned so Xcode does not demand a '
      'provisioning profile before the profile exists',
      () {
        final workflow =
            File('.github/workflows/release.yml').readAsStringSync();

        final buildStep = workflow.indexOf('Build release macOS app');
        final signingStep = workflow.indexOf('- name: Sign macOS app');
        expect(buildStep, isNonNegative);
        expect(signingStep, greaterThan(buildStep));

        final buildSection = workflow.substring(buildStep, signingStep);
        expect(
          buildSection,
          contains('FLUTTER_XCODE_CODE_SIGNING_ALLOWED: "NO"'),
          reason:
              'Release.entitlements declares restricted keychain entitlements; '
              'Xcode fails the build unless signing is deferred to '
              'tool/sign_macos_app.sh',
        );
      },
    );
  });
}
