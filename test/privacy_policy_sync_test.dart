import 'dart:io';

import 'package:bnpb/content/privacy_policy.dart';
import 'package:bnpb/services/sync_key_file.dart';
import 'package:flutter_test/flutter_test.dart';

/// The policy texts must describe the sync encryption the app actually uses.
void main() {
  String normalize(String text) => text
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('`', '"')
      .replaceAll(RegExp(r'\s+'), ' ');

  final policies = {
    'in-app policy': normalize(kPrivacyPolicyText),
    'docs/privacy_policy.md':
        normalize(File('docs/privacy_policy.md').readAsStringSync()),
    'docs/index.html': normalize(File('docs/index.html').readAsStringSync()),
  };

  final params = SyncKdfParams.passphrase;
  final required = [
    'AES-256-GCM',
    'Argon2id (${params.memoryKiB ~/ 1024} MiB, ${params.iterations} passes)',
    SyncKeyFile.fileName,
    'at least $kSyncPassphraseMinLength characters',
    'BNPB-Sync',
    'not the App Data Folder',
    'recovery code',
    'permanently deletes the old one',
    'never the passphrase',
    '.db_key',
    'soft-delete tombstones',
    'not pruned automatically',
    'Automatic CSV import',
    'drive.readonly',
    'California resident',
    'not sell personal information',
    'github.com/Shir0o/bnpb/issues',
    '45 days',
  ];
  final stale = [
    'Only the encrypted database file is copied',
    'sync your encrypted database',
    'source code is not publicly available',
    'new sync files are encrypted with AES-256-CBC',
  ];

  for (final entry in policies.entries) {
    group(entry.key, () {
      for (final phrase in required) {
        test('mentions "$phrase"', () {
          expect(entry.value, contains(phrase));
        });
      }
      for (final phrase in stale) {
        test('no longer claims "$phrase"', () {
          expect(entry.value, isNot(contains(phrase)));
        });
      }
    });
  }
}
