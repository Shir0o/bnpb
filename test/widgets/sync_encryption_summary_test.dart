import 'package:bnpb/services/sync_coordinator.dart';
import 'package:bnpb/services/sync_encryption.dart';
import 'package:bnpb/widgets/sync_encryption_flows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  SyncEncryptionState state(
    SyncEncryptionStatus status, {
    bool plaintextOptIn = false,
  }) =>
      SyncEncryptionState(status, plaintextOptIn: plaintextOptIn);

  test('describes each state', () {
    expect(
      syncEncryptionSummary(state(SyncEncryptionStatus.off), const {}),
      contains('Setup required'),
    );
    expect(
      syncEncryptionSummary(
        state(SyncEncryptionStatus.off, plaintextOptIn: true),
        const {},
      ),
      startsWith('Off'),
    );
    expect(
      syncEncryptionSummary(state(SyncEncryptionStatus.locked), const {}),
      contains('enter the sync passphrase'),
    );
    expect(
      syncEncryptionSummary(state(SyncEncryptionStatus.keyMismatch), const {}),
      contains("doesn't match"),
    );
    expect(syncEncryptionSummary(null, const {}), isNotEmpty);
  });

  test('counts held and unreadable files', () {
    final text = syncEncryptionSummary(
      state(SyncEncryptionStatus.on),
      const {
        SyncSkipReason.heldForMigration: 3,
        SyncSkipReason.wrongKey: 1,
      },
    );
    expect(
      text,
      contains('3 unencrypted files: update your other devices, then tap '
          'Encrypt'),
    );
    expect(text, contains("1 file can't be read"));
  });
}
