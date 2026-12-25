import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/google_drive_service.dart';
import '../services/security_service.dart';
import '../services/sync_coordinator.dart';
import '../services/sync_encryption.dart';
import '../services/sync_key_file.dart';
import '../services/sync_migrator.dart';
import '../services/sync_service.dart';
import 'crisp_toast.dart';

/// The Settings subtitle for sync encryption.
String syncEncryptionSummary(
  SyncEncryptionState? state,
  Map<SyncSkipReason, int> skipped,
) {
  final held = skipped[SyncSkipReason.heldForMigration] ?? 0;
  final unreadable = (skipped[SyncSkipReason.wrongKey] ?? 0) +
      (skipped[SyncSkipReason.unreadable] ?? 0) +
      (skipped[SyncSkipReason.locked] ?? 0);
  final newer = skipped[SyncSkipReason.needsNewerApp] ?? 0;
  final base = switch (state?.status) {
    null => 'Tap to check or turn on',
    SyncEncryptionStatus.off => (state?.setupRequired ?? true)
        ? 'Setup required — turn on encryption or allow unencrypted sync'
        : 'Off — sync files are not encrypted',
    SyncEncryptionStatus.legacyV1 => 'Earlier encryption — tap to upgrade it',
    SyncEncryptionStatus.on => 'On',
    SyncEncryptionStatus.locked => 'Sync paused — enter the sync passphrase',
    SyncEncryptionStatus.keyMismatch =>
      "Sync stopped — this device's key doesn't match the sync folder",
    SyncEncryptionStatus.keyFileMissing =>
      'Sync key file missing — tap to restore it or turn encryption off',
    SyncEncryptionStatus.keyFileDamaged =>
      "Sync paused — the sync folder's key file can't be read",
    SyncEncryptionStatus.needsNewerApp =>
      'Sync paused — update BNPB to read the newer sync key file',
  };
  return [
    base,
    if (held > 0)
      '$held unencrypted ${_files(held)}: update your other devices, then '
          'tap Encrypt',
    if (unreadable > 0) "$unreadable ${_files(unreadable)} can't be read",
    if (newer > 0) '$newer ${_files(newer)} need a newer BNPB',
  ].join(' · ');
}

String _files(int n) => n == 1 ? 'file' : 'files';

/// Opens the sync-encryption flow that fits this device's state. Returns
/// true if anything changed.
Future<bool> showSyncEncryptionFlow(
  BuildContext context, {
  @visibleForTesting SyncService? service,
}) async {
  final syncService = service ?? SyncService();
  final SyncEncryptionState? state;
  try {
    state = await _withProgress(
      context,
      'Checking the sync folder…',
      (_) => syncService.refreshEncryptionState(),
    );
  } catch (e) {
    if (context.mounted) {
      CrispToast.show(context, "Couldn't check the sync folder: $e");
    }
    return false;
  }
  if (!context.mounted) return false;
  if (state == null) {
    CrispToast.show(
      context,
      'Set up a sync folder or sign in to Google Drive first',
    );
    return false;
  }
  switch (state.status) {
    case SyncEncryptionStatus.off:
      if (state.setupRequired) {
        return _setupRequired(context, syncService);
      }
      return _turnOn(context, syncService, upgrading: false);
    case SyncEncryptionStatus.legacyV1:
      return _turnOn(context, syncService, upgrading: true);
    case SyncEncryptionStatus.locked:
    case SyncEncryptionStatus.keyMismatch:
      return _unlock(context, syncService, state);
    case SyncEncryptionStatus.on:
      return _manage(context, syncService);
    case SyncEncryptionStatus.keyFileMissing:
      return _keyFileMissing(context, syncService, state);
    case SyncEncryptionStatus.keyFileDamaged:
      if (state.key != null) return _keyFileDamaged(context, syncService);
      CrispToast.show(
        context,
        "The sync folder's key file is damaged. Restore it from a device "
        'that has the sync key, then try again.',
      );
      return false;
    case SyncEncryptionStatus.needsNewerApp:
      CrispToast.show(
        context,
        'Update BNPB on this device to read the newer sync key file.',
      );
      return false;
  }
}

const _rolloutText =
    'Before you start, update BNPB on every device. Then turn encryption on '
    'here, encrypt the existing sync files, and enter the same passphrase on '
    'your other devices. Devices that are not updated stop receiving changes.';

const _recoveryText =
    'Keep the passphrase (and the recovery code) in a password manager. If '
    'both are lost and no device still has the key, the encrypted sync copy '
    "can't be recovered. Data on your devices isn't affected.";

Future<bool> _setupRequired(BuildContext context, SyncService service) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Set up sync encryption'),
      content: const Text(
        'Sync is paused until you protect it. Turn on sync encryption with a '
        'passphrase, or explicitly allow unencrypted sync.\n\n'
        'Unencrypted sync files are plain JSON: anyone with access to the '
        'sync folder or your Google Drive can read your contacts, '
        'interactions and prayers.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop('plaintext'),
          child: const Text('Sync without encryption'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop('encrypt'),
          child: const Text('Turn on encryption'),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return false;
  if (choice == 'encrypt') {
    return _turnOn(context, service, upgrading: false);
  }
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Sync without encryption?'),
      content: const Text(
        'BNPB will write and read plain JSON sync files. Anyone who can '
        'access your sync folder or Google Drive can read them. You can turn '
        'encryption on later in Settings.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Use unencrypted sync'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  try {
    await _withProgress(
      context,
      'Allowing unencrypted sync…',
      (_) => service.allowPlaintextSync(),
    );
  } catch (e) {
    if (context.mounted) CrispToast.show(context, _message(e));
    return false;
  }
  if (!context.mounted) return true;
  CrispToast.show(context, 'Sync will continue without encryption');
  return true;
}

Future<bool> _turnOn(
  BuildContext context,
  SyncService service, {
  required bool upgrading,
}) async {
  final input = await showDialog<_NewPassphrase>(
    context: context,
    builder: (_) => _NewPassphraseDialog(
      title: upgrading ? 'Upgrade sync encryption' : 'Turn on sync encryption',
      intro: [
        if (upgrading)
          'This device uses the earlier sync passphrase. The new encryption '
              'protects sync files with one random key, unlocked by your '
              'passphrase once per device.',
        'Sync files are encrypted (AES-256-GCM) with a random key that only '
            'your passphrase or recovery code can unlock.',
        _rolloutText,
        _recoveryText,
      ],
      action: 'Turn on',
      offerRecoveryCode: true,
    ),
  );
  if (input == null || !context.mounted) return false;

  Future<SyncEnableResult> enable({bool allowUnknown = false}) => _withProgress(
        context,
        'Setting up encryption…',
        (_) => service.enableEncryption(
          input.passphrase,
          createRecoveryCode: input.recoveryCode,
          allowUnknownEncryptedFiles: allowUnknown,
        ),
      );
  SyncEnableResult result;
  try {
    try {
      result = await enable();
    } on SyncUnknownEncryptedFilesException catch (e) {
      if (!context.mounted ||
          !await _confirm(
            context,
            title: 'Encrypted files under another key',
            body: 'The sync folder already has ${e.count} encrypted sync '
                '${_files(e.count)} under a key this device doesn\'t have, '
                'probably from an earlier time encryption was on. A new key '
                "can't read ${e.count == 1 ? 'it' : 'them'}. If another "
                'device still has that key, turn encryption on there '
                'instead.',
            action: 'Turn on anyway',
          ) ||
          !context.mounted) {
        return false;
      }
      result = await enable(allowUnknown: true);
    }
  } catch (e) {
    if (context.mounted) CrispToast.show(context, _message(e));
    return false;
  }
  if (!context.mounted) return true;
  if (result.recoveryCode != null) {
    await _showRecoveryCode(context, result.recoveryCode!);
  }
  if (!context.mounted) return true;
  await _offerMigration(context, service, [input.passphrase]);
  return true;
}

Future<bool> _unlock(
  BuildContext context,
  SyncService service,
  SyncEncryptionState state,
) async {
  final mismatch = state.status == SyncEncryptionStatus.keyMismatch;
  final input = await showDialog<_UnlockInput>(
    context: context,
    builder: (_) => _UnlockDialog(
      title: mismatch ? "Sync key doesn't match" : 'Enter sync passphrase',
      intro: mismatch
          ? "This device's sync key isn't the one in the sync folder, so sync "
              'is stopped. Enter the passphrase for the sync folder to use '
              'its key on this device.'
          : 'Sync encryption is on for this sync folder. Enter the passphrase '
              'you set on your other device to resume syncing here.',
      allowRecoveryCode: state.folderHasRecoveryCode,
    ),
  );
  if (input == null || !context.mounted) return false;
  final SyncMigrationReport? report;
  try {
    report = await _withProgress(
      context,
      'Unlocking…',
      (status) {
        void progress(int done, int total) =>
            status.value = 'Re-encrypting: $done of $total files';
        return input.recoveryCode
            ? service.unlockEncryption(
                recoveryCode: input.secret,
                onProgress: progress,
              )
            : service.unlockEncryption(
                passphrase: input.secret,
                onProgress: progress,
              );
      },
    );
  } catch (e) {
    if (context.mounted) CrispToast.show(context, _message(e));
    return false;
  }
  if (!context.mounted) return true;
  if (report == null || report.complete) {
    CrispToast.show(
      context,
      report == null || report.done == 0
          ? 'Sync encryption unlocked'
          : 'Sync encryption unlocked; ${report.done} ${_files(report.done)} '
              "re-encrypted under the sync folder's key",
    );
  } else {
    await _showReport(
      context,
      report,
      "Some files written under this device's earlier key weren't "
      're-encrypted. This device keeps that key to read them; run "Encrypt '
      'existing sync files" later to retry.',
    );
  }
  return true;
}

enum _ManageAction { encrypt, changePassphrase, recoveryCode, turnOff }

Future<bool> _manage(BuildContext context, SyncService service) async {
  final counts = await service.getSkippedFileCounts();
  if (!context.mounted) return false;
  final held = counts[SyncSkipReason.heldForMigration] ?? 0;
  final action = await showDialog<_ManageAction>(
    context: context,
    builder: (dialogContext) => SimpleDialog(
      title: const Text('Sync encryption is on'),
      children: [
        _option(
          dialogContext,
          _ManageAction.encrypt,
          'Encrypt existing sync files',
          held > 0
              ? '$held unencrypted ${_files(held)} waiting'
              : 'Converts any unencrypted sync files',
        ),
        _option(
          dialogContext,
          _ManageAction.changePassphrase,
          'Change passphrase',
          'Other devices keep working; new devices use the new passphrase',
        ),
        _option(
          dialogContext,
          _ManageAction.recoveryCode,
          'New recovery code',
          'Replaces the recovery code; the old one stops working',
        ),
        _option(
          dialogContext,
          _ManageAction.turnOff,
          'Turn off encryption',
          'Converts sync files back to unencrypted files',
        ),
      ],
    ),
  );
  if (action == null || !context.mounted) return false;
  switch (action) {
    case _ManageAction.encrypt:
      await _runMigration(context, service, const []);
      return true;
    case _ManageAction.changePassphrase:
      return _changePassphrase(context, service, restoring: false);
    case _ManageAction.recoveryCode:
      return _newRecoveryCode(context, service);
    case _ManageAction.turnOff:
      return _turnOff(context, service);
  }
}

Widget _option<T>(
  BuildContext context,
  T value,
  String title,
  String subtitle,
) =>
    SimpleDialogOption(
      onPressed: () => Navigator.of(context).pop(value),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: Text(subtitle),
      ),
    );

Future<bool> _changePassphrase(
  BuildContext context,
  SyncService service, {
  required bool restoring,
}) async {
  if (!await _confirmAppLock(context) || !context.mounted) return false;
  final input = await showDialog<_NewPassphrase>(
    context: context,
    builder: (_) => _NewPassphraseDialog(
      title: restoring ? 'Restore sync key file' : 'Change sync passphrase',
      intro: [
        if (restoring)
          'This writes the sync key back to the sync folder, protected by '
              'the passphrase you enter now, and creates a new recovery code.'
        else
          "Existing sync files aren't changed and your other devices keep "
              'working. New devices and reinstalls use the new passphrase.',
        _recoveryText,
      ],
      action: restoring ? 'Restore' : 'Change',
      offerRecoveryCode: false,
    ),
  );
  if (input == null || !context.mounted) return false;
  final String? code;
  try {
    code = await _withProgress(
      context,
      'Saving…',
      (_) => service.changeSyncPassphrase(input.passphrase),
    );
  } catch (e) {
    if (context.mounted) CrispToast.show(context, _message(e));
    return false;
  }
  if (!context.mounted) return true;
  if (code != null) await _showRecoveryCode(context, code);
  if (context.mounted) CrispToast.show(context, 'Sync passphrase saved');
  return true;
}

Future<bool> _newRecoveryCode(BuildContext context, SyncService service) async {
  if (!await _confirmAppLock(context) || !context.mounted) return false;
  final String code;
  try {
    code = await _withProgress(
      context,
      'Creating a recovery code…',
      (_) => service.newRecoveryCode(),
    );
  } catch (e) {
    if (context.mounted) CrispToast.show(context, _message(e));
    return false;
  }
  if (context.mounted) await _showRecoveryCode(context, code);
  return true;
}

Future<bool> _keyFileDamaged(BuildContext context, SyncService service) async {
  final restore = await _confirm(
    context,
    title: "Sync key file can't be read",
    body: "The sync folder's key file is damaged, so sync is paused. This "
        'device still has the sync key: restore the key file from it, with a '
        'passphrase you choose now.',
    action: 'Restore key file',
  );
  if (!restore || !context.mounted) return false;
  return _changePassphrase(context, service, restoring: true);
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(action),
          ),
        ],
      ),
    ) ==
    true;

Future<bool> _turnOff(BuildContext context, SyncService service) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Turn off sync encryption?'),
      content: const Text(
        'Every encrypted sync file is converted back to an unencrypted file, '
        'then the sync key is deleted from the sync folder and this device. '
        'Sync will continue without encryption, so anyone with access to the '
        'sync folder can read the files. Your other devices ask you to '
        'confirm before they stop encrypting.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Turn off'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  if (!await _confirmAppLock(context) || !context.mounted) return false;
  final SyncMigrationReport report;
  try {
    report = await _withProgress(
      context,
      'Decrypting sync files…',
      (status) => service.turnOffEncryption(
        onProgress: (done, total) => status.value = '$done of $total files',
      ),
    );
  } catch (e) {
    if (context.mounted) CrispToast.show(context, _message(e));
    return false;
  }
  if (!context.mounted) return true;
  if (report.complete && !report.checkedOnly) {
    CrispToast.show(context, 'Sync encryption turned off');
  } else {
    await _showReport(
      context,
      report,
      _turnOffAdvice(report, 'Encryption is still on.'),
    );
  }
  return true;
}

String _turnOffAdvice(SyncMigrationReport report, String stillOn) => [
      if (report.checkedOnly)
        'Nothing was changed: these files have to be readable before '
            'encryption can be turned off. $stillOn'
      else if (report.done > 0)
        '${report.done} ${_files(report.done)} are now unencrypted, but not '
            'all of them could be converted. $stillOn Run "Encrypt existing '
            'sync files" to encrypt them again, or try again later.'
      else
        '$stillOn Try again later.',
      if (report.wrongKey > 0)
        'Files under a different sync key were written by a device that '
            'had another key. Unlock sync encryption on that device and '
            'convert them there, or delete them from the sync folder.',
    ].join('\n\n');

Future<bool> _keyFileMissing(
  BuildContext context,
  SyncService service,
  SyncEncryptionState state,
) async {
  final hasKey = state.key != null;
  final choice = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Sync key file missing'),
      content: Text(
        'The sync folder no longer has its sync key file. If you turned '
        'encryption off on another device, turn it off here too: any files '
        'this device encrypted since then are converted back first.'
        '${hasKey ? ' Otherwise restore the key file: this device keeps '
            'encrypting until you choose.' : ''}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop('off'),
          child: const Text('Turn off on this device'),
        ),
        if (hasKey)
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop('restore'),
            child: const Text('Restore key file'),
          ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return false;
  if (choice == 'restore') {
    return _changePassphrase(context, service, restoring: true);
  }
  if (!await _confirmAppLock(context) || !context.mounted) return false;
  final SyncMigrationReport? report;
  try {
    report = await _withProgress(
      context,
      'Turning off encryption on this device…',
      (status) => service.forgetEncryptionOnThisDevice(
        onProgress: (done, total) => status.value = '$done of $total files',
      ),
    );
  } catch (e) {
    if (context.mounted) CrispToast.show(context, _message(e));
    return false;
  }
  if (!context.mounted) return true;
  if (report == null || (report.complete && !report.checkedOnly)) {
    CrispToast.show(context, 'Sync encryption is off on this device');
  } else {
    await _showReport(
      context,
      report,
      _turnOffAdvice(report, 'This device keeps its key.'),
    );
  }
  return true;
}

Future<void> _offerMigration(
  BuildContext context,
  SyncService service,
  List<String> earlierPassphrases,
) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Encrypt existing sync files?'),
      content: const Text(
        'Each unencrypted sync file in the sync folder is replaced by an '
        'encrypted copy. The original is deleted only after its copy is '
        'checked. Keep the app open until it finishes.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Encrypt'),
        ),
      ],
    ),
  );
  if (go == true && context.mounted) {
    await _runMigration(context, service, earlierPassphrases);
  }
}

Future<void> _runMigration(
  BuildContext context,
  SyncService service,
  List<String> earlierPassphrases, {
  bool includeLaterFiles = false,
}) async {
  final SyncMigrationReport report;
  try {
    report = await _withProgress(
      context,
      'Encrypting sync files…',
      (status) => service.encryptExistingFiles(
        earlierPassphrases: earlierPassphrases,
        includeLaterFiles: includeLaterFiles,
        onProgress: (done, total) => status.value = '$done of $total files',
      ),
    );
  } catch (e) {
    if (context.mounted) CrispToast.show(context, _message(e));
    return;
  }
  if (!context.mounted) return;
  if (report.complete) {
    CrispToast.show(
      context,
      report.total == 0
          ? 'No unencrypted sync files'
          : 'Encrypted ${report.converted + report.alreadyDone} sync files',
    );
    return;
  }
  if (report.laterFiles > 0) {
    final devices = report.laterDeviceIds.map(_shortDeviceId).join(', ');
    final include = await _confirm(
      context,
      title: 'Unencrypted files written later',
      body: '${report.laterFiles} unencrypted sync '
          '${_files(report.laterFiles)} ${report.laterFiles == 1 ? 'was' : 'were'} '
          'written after encryption was turned on, by '
          '${report.laterDeviceIds.length == 1 ? 'device' : 'devices'} '
          '$devices. That is expected from a device that wasn\'t updated '
          "yet. If you don't recognize ${report.laterDeviceIds.length == 1 ? 'it' : 'them'}, "
          'leave the files alone: someone else may have written to the sync '
          'folder.',
      action: 'Encrypt them too',
    );
    if (!context.mounted) return;
    if (include) {
      return _runMigration(
        context,
        service,
        earlierPassphrases,
        includeLaterFiles: true,
      );
    }
  }
  if (report.needsPassphrase > 0) {
    final earlier = await showDialog<String>(
      context: context,
      builder: (_) => _SinglePassphraseDialog(
        title: 'Earlier sync passphrase',
        intro: '${report.needsPassphrase} ${_files(report.needsPassphrase)} '
            'were encrypted with an earlier sync passphrase. Enter it to '
            'convert them, or skip to leave them as they are.',
      ),
    );
    if (earlier != null && earlier.trim().isNotEmpty && context.mounted) {
      return _runMigration(
        context,
        service,
        [earlier.trim()],
        includeLaterFiles: includeLaterFiles,
      );
    }
    return;
  }
  if (context.mounted) {
    await _showReport(context, report, 'Run it again later to retry.');
  }
}

/// The start of a device id, enough to recognize it.
String _shortDeviceId(String id) => id.length > 8 ? id.substring(0, 8) : id;

Future<void> _showReport(
  BuildContext context,
  SyncMigrationReport report,
  String advice,
) =>
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Some sync files were not converted'),
        content: Text(
          [
            if (!report.checkedOnly)
              'Converted: ${report.done} of ${report.total}.',
            if (report.unreadable > 0)
              "Couldn't read: ${report.unreadable} (left in place).",
            if (report.needsPassphrase > 0)
              'Need an earlier passphrase: ${report.needsPassphrase}.',
            if (report.wrongKey > 0)
              'Under a different sync key: ${report.wrongKey}.',
            if (report.verifyFailed > 0)
              "Copy didn't check out: ${report.verifyFailed} (original kept).",
            if (report.errors > 0) 'Failed: ${report.errors}.',
            if (report.cannotDelete > 0)
              "Can't be deleted by BNPB: ${report.cannotDelete} (another "
                  'account may own them; delete them in Google Drive).',
            if (report.laterFiles > 0)
              'Written after encryption was turned on, left as they are: '
                  '${report.laterFiles}.',
            advice,
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );

Future<void> _showRecoveryCode(BuildContext context, String code) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Your recovery code'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'It unlocks sync on a new device if you forget the passphrase. '
              'It is shown only once: store it in your password manager now.',
            ),
            const SizedBox(height: 12),
            SelectableText(
              code,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              _clearClipboardLater(code);
              if (dialogContext.mounted) {
                CrispToast.show(
                  dialogContext,
                  'Copied. The clipboard is cleared in 60 seconds.',
                );
              }
            },
            child: const Text('Copy'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text("I've saved it"),
          ),
        ],
      ),
    );

/// Clears the clipboard after a minute if it still holds [secret].
void _clearClipboardLater(String secret) {
  Timer(const Duration(seconds: 60), () async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (data?.text == secret) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (_) {}
  });
}

/// Asks for the app lock (biometrics or passcode) when one is set.
Future<bool> _confirmAppLock(BuildContext context) async {
  final security = SecurityService();
  if (!await security.hasPasscode()) return true;
  if (await security.isBiometricEnabled() &&
      await security.authenticateWithBiometrics()) {
    return true;
  }
  if (!context.mounted) return false;
  final passcode = await showDialog<String>(
    context: context,
    builder: (_) => const _SinglePassphraseDialog(
      title: 'Enter your passcode',
      intro: 'Confirm it is you before changing sync encryption.',
      numeric: true,
      cancelLabel: 'Cancel',
    ),
  );
  if (passcode == null) return false;
  if (await security.verifyPasscode(passcode)) return true;
  if (context.mounted) CrispToast.show(context, 'Wrong passcode');
  return false;
}

/// Shows a blocking progress dialog while [task] runs.
Future<T> _withProgress<T>(
  BuildContext context,
  String message,
  Future<T> Function(ValueNotifier<String> status) task,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final status = ValueNotifier<String>('');
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: status,
                builder: (_, detail, __) => Text(
                  detail.isEmpty ? message : '$message\n$detail',
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  try {
    return await task(status);
  } finally {
    navigator.pop();
    status.dispose();
  }
}

String _message(Object error) => switch (error) {
      SyncKeyFileException(:final message) => message,
      SyncConfigurationException(:final message) => message,
      SyncMigrationAborted(:final message) => message,
      DriveDeleteDeniedException() => error.toString(),
      _ => 'Something went wrong: $error',
    };

class _NewPassphrase {
  final String passphrase;
  final bool recoveryCode;
  const _NewPassphrase(this.passphrase, this.recoveryCode);
}

class _NewPassphraseDialog extends StatefulWidget {
  const _NewPassphraseDialog({
    required this.title,
    required this.intro,
    required this.action,
    required this.offerRecoveryCode,
  });

  final String title;
  final List<String> intro;
  final String action;
  final bool offerRecoveryCode;

  @override
  State<_NewPassphraseDialog> createState() => _NewPassphraseDialogState();
}

class _NewPassphraseDialogState extends State<_NewPassphraseDialog> {
  final _passphrase = TextEditingController();
  final _confirm = TextEditingController();
  bool _recoveryCode = true;
  String? _error;

  @override
  void dispose() {
    _passphrase.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _passphrase.text.trim();
    if (value.length < kSyncPassphraseMinLength) {
      setState(
        () => _error = 'Use at least $kSyncPassphraseMinLength characters',
      );
      return;
    }
    if (value != _confirm.text.trim()) {
      setState(() => _error = "The passphrases don't match");
      return;
    }
    Navigator.of(context).pop(_NewPassphrase(value, _recoveryCode));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final paragraph in widget.intro) ...[
              Text(paragraph),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: _passphrase,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(
                labelText:
                    'Sync passphrase ($kSyncPassphraseMinLength+ characters)',
              ),
            ),
            TextField(
              controller: _confirm,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'Confirm passphrase',
                errorText: _error,
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (widget.offerRecoveryCode)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _recoveryCode,
                onChanged: (v) => setState(() => _recoveryCode = v ?? true),
                title: const Text('Also create a recovery code'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.action)),
      ],
    );
  }
}

class _UnlockInput {
  final String secret;
  final bool recoveryCode;
  const _UnlockInput(this.secret, this.recoveryCode);
}

class _UnlockDialog extends StatefulWidget {
  const _UnlockDialog({
    required this.title,
    required this.intro,
    required this.allowRecoveryCode,
  });

  final String title;
  final String intro;
  final bool allowRecoveryCode;

  @override
  State<_UnlockDialog> createState() => _UnlockDialogState();
}

class _UnlockDialogState extends State<_UnlockDialog> {
  final _controller = TextEditingController();
  bool _useRecoveryCode = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    Navigator.of(context).pop(_UnlockInput(value, _useRecoveryCode));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.intro),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            obscureText: !_useRecoveryCode,
            autofocus: true,
            decoration: InputDecoration(
              labelText: _useRecoveryCode ? 'Recovery code' : 'Sync passphrase',
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (widget.allowRecoveryCode)
            TextButton(
              onPressed: () => setState(() {
                _useRecoveryCode = !_useRecoveryCode;
                _controller.clear();
              }),
              child: Text(
                _useRecoveryCode
                    ? 'Use the passphrase instead'
                    : 'Use a recovery code instead',
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Unlock')),
      ],
    );
  }
}

class _SinglePassphraseDialog extends StatefulWidget {
  const _SinglePassphraseDialog({
    required this.title,
    required this.intro,
    this.numeric = false,
    this.cancelLabel = 'Skip',
  });

  final String title;
  final String intro;
  final bool numeric;
  final String cancelLabel;

  @override
  State<_SinglePassphraseDialog> createState() =>
      _SinglePassphraseDialogState();
}

class _SinglePassphraseDialogState extends State<_SinglePassphraseDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.intro),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            obscureText: true,
            autofocus: true,
            keyboardType:
                widget.numeric ? TextInputType.number : TextInputType.text,
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
