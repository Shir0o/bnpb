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
    'never the new passphrase',
    'new sync files from updated devices are encrypted',
    'run "Encrypt existing sync files" to convert older ones',
    'stays in the device key store until no sync file written with it is left',
    '.db_key',
    'owner-only permissions',
    'migrates it back to the key store',
    'soft-delete tombstones',
    'hides the contact and its associated history and reminders',
    'not pruned automatically',
    'Automatic CSV import',
    'drive.readonly',
    'drive.file',
    'BNPB requests only',
    'only when you turn on Automatic CSV import',
    'Automatic CSV import (off by default)',
    'Sync encryption is required before BNPB imports or exports sync files',
    'explicitly opt in to unencrypted sync in Settings after a warning',
    'records the choice to continue with unencrypted sync',
    'Also delete sync files from Google Drive',
    'permanently delete every file in the BNPB-Sync folder in your Google Drive',
    'reports the purge as not complete while local data is still removed',
    'Deterministic features',
    'plain rules and regular expressions',
    'language model',
    'embeddings',
    'network service',
    'in-app AI',
    'Local MCP server (optional, macOS)',
    '127.0.0.1',
    'cannot see or control what that client does with the response',
    'AI connector (optional)',
    'the name, nickname, place and stage of every contact',
    'notes, interactions, prayers, relationships, email and phone',
    'Nothing changes in BNPB until you apply it in Settings',
    'erases the published contacts and the queued changes and disconnects',
    'for up to 30 days',
    'provider keys',
    'ai.*',
    'downloaded model files',
    'vector index',
    'California resident',
    'not sell personal information',
    'github.com/Shir0o/bnpb/issues',
    '45 days',
    're-locks after the app has been in the background for the auto-lock period you choose',
    'stops the local MCP server while locked',
    'Selected-contact exports include only',
    'omit the device identifier',
    'Full backup payloads, sync delta payloads, and sync delta file names include it',
    'Effective date: December 27, 2026',
    'Do Not Track',
    'Global Privacy Control',
    'Sec-GPC: 1',
    'navigator.globalPrivacyControl',
    'operated by Tony Wang (@Shir0o)',
    'no cookies, analytics, or tracking scripts',
    'announce material changes',
    'release notes',
    'Continued use after the effective date means acceptance',
  ];
  final stale = [
    'Last updated: December 2026',
    'Only the encrypted database file is copied',
    'sync your encrypted database',
    'source code is not publicly available',
    'new sync files are encrypted with AES-256-CBC',
    'every sync file is encrypted',
    'never the passphrase.',
    'removes all associated history and reminders from the local database immediately',
    'We are evaluating removing this plaintext fallback',
    'appears only in full backup payloads',
    'Sync encryption is optional and stays off until you turn it on in Settings',
    'with only the Drive file and read-only scopes needed for that folder',
    'When Google Drive time tracking sync is enabled',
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
