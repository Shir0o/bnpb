import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:intl/intl.dart';

import '../main.dart'
    show
        fontSizeNotifier,
        updateFontSize,
        themeModeNotifier,
        updateThemeMode,
        CrispColorScheme;
import '../app_version.dart';
import '../widgets/crisp_page_header.dart';
import '../widgets/crisp_switch.dart';
import '../widgets/crisp_toast.dart';
import '../db/db_helper.dart';
import '../models/contact.dart';
import '../models/interaction.dart';
import '../models/notification_preference.dart';
import '../repositories/notification_preferences_repository.dart';
import '../services/contact_service.dart';
import '../services/google_drive_service.dart';
import '../services/reminder_coordinator.dart';
import '../services/reminder_service.dart';
import '../services/security_service.dart';
import '../services/sync_coordinator.dart';
import '../services/sync_encryption.dart';
import '../services/sync_service.dart';
import '../services/time_tracker_sync_service.dart';
import '../widgets/time_tracker_staging_sheet.dart';
import '../widgets/export_options_sheet.dart';
import '../widgets/skeleton_loader.dart';
import '../widgets/sync_encryption_flows.dart';
import 'ai_connector_page.dart';
import 'notification_settings_page.dart';
import 'privacy_policy_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with AutomaticKeepAliveClientMixin {
  final DBHelper _dbHelper = DBHelper();
  final NotificationPreferencesRepository _preferencesRepository =
      NotificationPreferencesRepository();
  final ReminderCoordinator _reminderCoordinator = ReminderCoordinator();
  final SecurityService _securityService = SecurityService();

  late final StreamSubscription<GoogleSignInAccount?> _userSubscription;
  late final StreamSubscription<void> _syncSubscription;

  bool _isLoading = true;
  bool _isUpdating = false;
  bool _isPurging = false;
  bool _supportsExactAlarmPermission = false;
  bool _exactAlarmOptIn = false;
  bool _isGoogleInitializing = true;

  List<Contact> _contacts = const <Contact>[];
  Map<ReminderChannel, NotificationPreference> _globalDefaults =
      const <ReminderChannel, NotificationPreference>{};
  bool _hasPasscode = false;
  bool _biometricEnabled = false;
  bool _biometricAvailable = false;
  Duration _lockGrace = SecurityService.defaultLockGracePeriod;
  String? _syncPath;
  DateTime? _lastBackupTime;
  SyncType _syncType = SyncType.local;
  SyncEncryptionState? _syncEncryption;
  Map<SyncSkipReason, int> _syncSkipped = const {};
  GoogleSignInAccount? _googleUser;
  String _sttFolderName = TimeTrackerSyncService.defaultDriveFolderName;
  String _sttMarkers = TimeTrackerSyncService.defaultNameMarkers.join(', ');
  bool _sttCsvImportEnabled = false;
  int _dismissedRecordCount = 0;
  final TimeTrackerSyncService _timeTrackerService = TimeTrackerSyncService();

  @override
  void initState() {
    super.initState();
    final googleService = GoogleDriveService();
    // If it's already done or won't be attempted, we start with false.
    _isGoogleInitializing = googleService.isInitializing;

    _userSubscription = googleService.onUserChanged.listen((user) {
      if (mounted) {
        setState(() {
          _googleUser = user;
          _isGoogleInitializing = googleService.isInitializing;
        });
      }
    });

    _syncSubscription = SyncService().onSyncComplete.listen((_) {
      if (mounted) {
        _loadSyncState();
      }
    });

    _timeTrackerService.addListener(_onTimeTrackerChanged);

    _load();
  }

  Future<void> _onTimeTrackerChanged() async {
    if (!mounted) return;
    _dismissedRecordCount = await _loadDismissedRecordCount();
    if (mounted) setState(() {});
  }

  /// A settings-page badge must not strand the page when the encrypted DB
  /// cannot be opened; the queue itself remains authoritative.
  Future<int> _loadDismissedRecordCount() async {
    try {
      return (await _timeTrackerService.getDismissedFingerprints()).length;
    } catch (_) {
      return 0;
    }
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final stopwatch = Stopwatch()..start();

    await _preferencesRepository.ensureDefaults();
    _syncPath = await SyncService().getSyncDirectory();
    _lastBackupTime = await SyncService().getLastBackupTime();
    _syncType = await SyncService().getSyncType();
    _syncEncryption = SyncService().encryptionState.value;
    _syncSkipped = await SyncService().getSkippedFileCounts();
    _sttFolderName = await _timeTrackerService.getDriveFolderName();
    _sttMarkers = (await _timeTrackerService.getNameMarkers()).join(', ');
    _sttCsvImportEnabled = await _timeTrackerService.isCsvImportEnabled();
    _dismissedRecordCount = await _loadDismissedRecordCount();

    // Note: We no longer await GoogleDriveService().currentUser here
    // to prevent blocking page load. The listener in initState handles updates.

    _contacts = await _dbHelper.getContacts();

    // Fetch initial Google user state
    final googleService = GoogleDriveService();
    _googleUser = await googleService.currentUser;
    _isGoogleInitializing = googleService.isInitializing;

    final storedPreferences = await _preferencesRepository.loadPreferences();
    final globalDefaults = <ReminderChannel, NotificationPreference>{};
    for (final preference in storedPreferences) {
      if (preference.scopeType == NotificationScopeType.global) {
        globalDefaults[preference.channel] = preference;
      }
    }

    _hasPasscode = await _securityService.hasPasscode();
    _biometricEnabled = await _securityService.isBiometricEnabled();
    _biometricAvailable = await _securityService.canUseBiometrics();
    _lockGrace = await _securityService.getLockGracePeriod();
    final reminderService = ReminderService();
    _supportsExactAlarmPermission =
        await reminderService.isExactAlarmPermissionRelevant();
    _exactAlarmOptIn = await reminderService.isExactAlarmOptInEnabled();

    final elapsed = stopwatch.elapsedMilliseconds;
    if (elapsed < 300) {
      await Future.delayed(Duration(milliseconds: 300 - elapsed));
    }

    if (mounted) {
      setState(() {
        _globalDefaults = globalDefaults;
        _biometricEnabled = _biometricEnabled && _biometricAvailable;
        _isLoading = false;
      });
    }
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _timeTrackerService.removeListener(_onTimeTrackerChanged);
    _userSubscription.cancel();
    _syncSubscription.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const CrispPageHeader(title: 'Settings'),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: _buildBody(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const _SettingsSkeleton(key: ValueKey('loading'));
    }

    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return RefreshIndicator(
      key: const ValueKey('content'),
      onRefresh: _load,
      child: ListTileTheme.merge(
        iconColor: colorScheme.iconColor,
        horizontalTitleGap: 14,
        minTileHeight: 60,
        titleTextStyle: textTheme.bodyLarge?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: colorScheme.onSurface,
        ),
        subtitleTextStyle: textTheme.bodyMedium?.copyWith(
          fontSize: 13,
          color: colorScheme.secondaryText,
        ),
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            if (_isUpdating || _isPurging)
              const LinearProgressIndicator(minHeight: 2),
            _buildSectionHeader('Reminders'),
            _buildCardGroup(
              children: [
                _buildGlobalRemindersTile(context),
                if (_supportsExactAlarmPermission)
                  _buildExactAlarmTile(context),
                ListTile(
                  leading: _rowIcon(Icons.person_pin_circle_outlined),
                  trailing: _chevron(),
                  title: const Text('Contact & category overrides'),
                  subtitle: const Text(
                    'Customize reminders for a specific person or category',
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const NotificationSettingsPage(),
                    ),
                  ),
                ),
              ],
            ),
            _buildSectionHeader('Sync & backup'),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: _buildSyncSegmentedButton(),
            ),
            _buildSyncGroup(context),
            _buildSectionHeader('Security'),
            _buildCardGroup(children: _buildSecurityRows(context)),
            _buildSectionHeader('Display'),
            _buildCardGroup(
              children: [
                _buildDarkModeTile(context),
                _buildFontSizeTile(context),
              ],
            ),
            _buildSectionHeader('Data'),
            _buildCardGroup(
              children: [
                ListTile(
                  leading: _rowIcon(Icons.ios_share_outlined),
                  trailing: _chevron(),
                  title: const Text('Export options'),
                  subtitle: const Text('CSV, PDF, JSON, or encrypted archive'),
                  onTap: _isPurging ? null : _openExportOptions,
                ),
                ListTile(
                  leading: _rowIcon(Icons.hub_outlined),
                  trailing: _chevron(),
                  title: const Text('AI connector'),
                  subtitle: const Text(
                    'Let an AI app look up contacts and suggest changes',
                  ),
                  onTap: _isPurging
                      ? null
                      : () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const AiConnectorPage(),
                            ),
                          ),
                ),
                ListTile(
                  leading: _rowIcon(Icons.delete_forever_outlined, error: true),
                  title: const Text('Securely purge all data'),
                  textColor: Theme.of(context).colorScheme.error,
                  iconColor: Theme.of(context).colorScheme.error,
                  onTap: _isPurging ? null : _confirmSecurePurge,
                ),
              ],
            ),
            _buildSectionHeader('About'),
            _buildCardGroup(
              children: [
                ListTile(
                  leading: _rowIcon(Icons.privacy_tip_outlined),
                  trailing: _chevron(),
                  title: const Text('Privacy policy'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const PrivacyPolicyPage(),
                    ),
                  ),
                ),
                ListTile(
                  leading: _rowIcon(Icons.info_outline),
                  title: const Text('Version'),
                  trailing: Text(
                    appVersion,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.secondaryText,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: Theme.of(context).colorScheme.secondaryText,
        ),
      ),
    );
  }

  Widget _rowIcon(IconData icon, {bool error = false}) {
    final colorScheme = Theme.of(context).colorScheme;
    return Icon(
      icon,
      size: 21,
      color: error ? colorScheme.error : colorScheme.iconColor,
    );
  }

  Widget _chevron() {
    return Icon(
      Icons.chevron_right_rounded,
      size: 18,
      color: Theme.of(context).colorScheme.secondaryText,
    );
  }

  Widget _buildDarkModeTile(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeModeNotifier,
      builder: (context, themeMode, child) {
        final isDark = themeMode == ThemeMode.dark;
        return ListTile(
          leading: _rowIcon(Icons.dark_mode_outlined),
          title: const Text('Dark mode'),
          subtitle: Text(
            isDark
                ? 'On · easier on the eyes at night'
                : 'Off · matches light theme',
          ),
          trailing: CrispSwitch(
            value: isDark,
            onChanged: (value) {
              updateThemeMode(value ? ThemeMode.dark : ThemeMode.light);
            },
          ),
        );
      },
    );
  }

  Widget _buildFontSizeTile(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: fontSizeNotifier,
      builder: (context, currentSize, child) {
        final colorScheme = Theme.of(context).colorScheme;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              leading: _rowIcon(Icons.format_size_outlined),
              title: const Text('Font size'),
              trailing: Text(
                '${currentSize.toStringAsFixed(0)} px',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.primary,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  const Text('A', style: TextStyle(fontSize: 12)),
                  Expanded(
                    child: Slider(
                      value: currentSize,
                      min: 11.0,
                      max: 18.0,
                      divisions: 7,
                      activeColor: colorScheme.primary,
                      inactiveColor: colorScheme.hairline,
                      onChanged: (newSize) {
                        updateFontSize(newSize);
                      },
                    ),
                  ),
                  const Text(
                    'A',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildGlobalRemindersTile(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ExpansionTile(
      leading: _rowIcon(Icons.notifications_none_outlined),
      textColor: colorScheme.onSurface,
      iconColor: colorScheme.iconColor,
      collapsedIconColor: colorScheme.secondaryText,
      title: const Text('Global reminder defaults'),
      subtitle: const Text('Base settings for all notifications'),
      shape: const Border(),
      collapsedShape: const Border(),
      children: ReminderChannel.values.map((channel) {
        final pref = _globalDefaults[channel];
        final enabled = pref?.enabled ?? true;
        final leadTime = pref?.leadTime ?? channel.defaultLeadTime;
        return ListTile(
          title: Text(channel.label),
          subtitle: Text(_formatLeadTime(channel, leadTime)),
          trailing: CrispSwitch(
            value: enabled,
            onChanged: (v) => _setGlobalPreference(channel, v, leadTime),
          ),
          onTap: () => _showLeadTimePicker(context, channel, enabled, leadTime),
        );
      }).toList(),
    );
  }

  Widget _buildExactAlarmTile(BuildContext context) {
    return ListTile(
      leading: _rowIcon(Icons.timer_outlined),
      title: const Text('Precise scheduling'),
      subtitle: const Text('Ensure reminders fire at the exact minute'),
      trailing: CrispSwitch(
        value: _exactAlarmOptIn,
        onChanged: (v) => _toggleExactAlarmOptIn(context, v),
      ),
    );
  }

  Widget _buildSyncGroup(BuildContext context) {
    final lastSyncStr = _lastBackupTime != null
        ? DateFormat.yMMMd().add_jm().format(_lastBackupTime!.toLocal())
        : 'Never';

    final isLocal = _syncType == SyncType.local;

    return _buildCardGroup(
      children: [
        if (isLocal)
          ListTile(
            leading: _rowIcon(Icons.location_on_outlined),
            title: const Text('Sync location'),
            subtitle: Text(_syncPath ?? 'Not set'),
            trailing: _chevron(),
            onTap: () async {
              await SyncService().setSyncDirectory();
              await _loadSyncState();
            },
          )
        else if (_isGoogleInitializing && _googleUser == null)
          const SkeletonLoader(
            child: ListTile(
              leading: SkeletonBox(
                width: 24,
                height: 24,
                shape: BoxShape.circle,
              ),
              title: SkeletonBox(width: 120, height: 16),
              subtitle: SkeletonBox(width: 180, height: 12),
              trailing: SkeletonBox(width: 64, height: 32),
            ),
          )
        else
          ListTile(
            leading: _googleUser != null
                ? CircleAvatar(
                    backgroundImage: (_googleUser!.photoUrl ?? '').isEmpty
                        ? null
                        : NetworkImage(_googleUser!.photoUrl!),
                    radius: 12,
                  )
                : _rowIcon(Icons.account_circle_outlined),
            title: Text(_googleUser?.displayName ?? 'Sign in to sync'),
            subtitle: Text(_googleUser?.email ?? 'Google Drive integration'),
            trailing: TextButton(
              onPressed: () async {
                if (_googleUser == null) {
                  final overlay = Overlay.of(context);
                  final user = await GoogleDriveService().signIn();
                  if (user == null && mounted) {
                    final error = GoogleDriveService().lastSignInError;
                    if (error != null) {
                      CrispToast.showOnOverlay(overlay, error);
                    }
                  }
                } else {
                  await GoogleDriveService().signOut();
                }
                await _loadSyncState();
              },
              child: Text(_googleUser == null ? 'Sign in' : 'Sign out'),
            ),
          ),
        ListTile(
          leading: _rowIcon(Icons.history),
          title: const Text('Last sync status'),
          subtitle: Text(lastSyncStr),
          trailing: _isUpdating
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : IconButton(
                  icon: const Icon(Icons.sync),
                  tooltip: 'Sync now',
                  onPressed: _performSync,
                ),
        ),
        ListTile(
          leading: _rowIcon(Icons.lock_outline),
          title: const Text('Sync encryption'),
          subtitle: Text(syncEncryptionSummary(_syncEncryption, _syncSkipped)),
          trailing: _chevron(),
          onTap: _openSyncEncryption,
        ),
        ListTile(
          leading: _rowIcon(Icons.timer_outlined),
          title: const Text('Time tracking'),
          subtitle: Text(
            _timeTrackerService.hasStagedCandidates
                ? 'Staging: ${_timeTrackerService.stagingQueue.length} pending • Folder: $_sttFolderName'
                : 'Folder: $_sttFolderName • Tap to sync',
          ),
          trailing: IconButton(
            icon: const Icon(Icons.folder_open_outlined),
            tooltip: 'Change Google Drive folder',
            onPressed: _showChangeSttFolderDialog,
          ),
          onTap: () {
            if (_timeTrackerService.hasStagedCandidates) {
              _openTimeTrackerQueue();
            } else {
              _syncTimeTracker();
            }
          },
        ),
        ListTile(
          leading: _rowIcon(Icons.cloud_download_outlined),
          title: const Text('Automatic CSV import'),
          subtitle: Text(
            _sttCsvImportEnabled
                ? 'On — reads time tracking CSVs from Google Drive'
                : 'Off — turn on to read time tracking CSVs from Google Drive',
          ),
          trailing: CrispSwitch(
            value: _sttCsvImportEnabled,
            onChanged: _toggleCsvImport,
          ),
        ),
        ListTile(
          leading: _rowIcon(Icons.tag_outlined),
          title: const Text('Contact name markers'),
          subtitle: Text(
            'Names after "$_sttMarkers" are matched to contacts. '
            'Comma-separated.',
          ),
          trailing: IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit name markers',
            onPressed: _showChangeSttMarkersDialog,
          ),
          onTap: _showChangeSttMarkersDialog,
        ),
        if (_dismissedRecordCount > 0)
          ListTile(
            leading: _rowIcon(Icons.restore_from_trash_outlined),
            trailing: _chevron(),
            title: const Text('Dismissed records'),
            subtitle: Text(
              '$_dismissedRecordCount dismissed record(s). '
              'Tap to restore one.',
            ),
            onTap: _openDismissedRecords,
          ),
        ListTile(
          leading: _rowIcon(Icons.send_to_mobile_outlined),
          title: const Text('Resend review queue'),
          subtitle: const Text(
            'Send the pending review records to your other devices on this '
            'sync. Imported and dismissed decisions stay as they are.',
          ),
          onTap: _resendReviewQueue,
        ),
      ],
    );
  }

  Future<void> _showChangeSttFolderDialog() async {
    final controller = TextEditingController(text: _sttFolderName);
    List<String> availableFolders = [];
    bool isLoadingFolders = false;
    void Function(void Function())? updateDialogState;

    if (_googleUser != null && _sttCsvImportEnabled) {
      isLoadingFolders = true;
      GoogleDriveService().listUserFolders().then((folders) {
        if (mounted) {
          availableFolders = folders
              .map((f) => f.name ?? '')
              .where((n) => n.isNotEmpty)
              .toList();
          isLoadingFolders = false;
          updateDialogState?.call(() {});
        }
      }).catchError((_) {
        if (mounted) {
          isLoadingFolders = false;
          updateDialogState?.call(() {});
        }
      });
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            updateDialogState = setDialogState;
            return AlertDialog(
              title: const Text('Time tracking folder'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Enter the Google Drive folder name where your time tracking app saves its automatic CSV export:',
                      style: TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: controller,
                      decoration: const InputDecoration(
                        labelText: 'Drive folder name',
                        hintText: 'Time track',
                        border: OutlineInputBorder(),
                      ),
                      autofocus: true,
                    ),
                    if (isLoadingFolders) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Loading folders from Drive...',
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context).colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ] else if (availableFolders.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Suggestions from your Drive:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: availableFolders
                            .take(10)
                            .map(
                              (folder) => ActionChip(
                                label: Text(
                                  folder,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onPressed: () {
                                  controller.text = folder;
                                  setDialogState(() {});
                                },
                              ),
                            )
                            .toList(),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () async {
                    final entered = controller.text.trim();
                    if (entered.isNotEmpty) {
                      await _timeTrackerService.setDriveFolderName(entered);
                      if (mounted) {
                        setState(() {
                          _sttFolderName = entered;
                        });
                        CrispToast.show(context, 'Folder set to "$entered"');
                      }
                    }
                    if (dialogCtx.mounted) {
                      Navigator.of(dialogCtx).pop();
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _showChangeSttMarkersDialog() async {
    final controller = TextEditingController(text: _sttMarkers);
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Contact name markers'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Markers (comma-separated)',
            hintText: 'w/, with ',
            helperText:
                'Text after these prefixes is scanned for contact names. '
                'Default: "w/, with ".',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final entered = controller.text.trim();
              if (entered.isNotEmpty) {
                await _timeTrackerService.setNameMarkers(entered);
                if (_timeTrackerService.hasStagedCandidates) {
                  await _timeTrackerService.refreshStagedCandidates(
                    contacts: await ContactService().getContacts(),
                  );
                }
                setState(() {
                  _sttMarkers = entered;
                });
              }
              if (dialogCtx.mounted) {
                Navigator.of(dialogCtx).pop();
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleCsvImport(bool value) async {
    if (!value) {
      await _timeTrackerService.setCsvImportEnabled(false);
      if (mounted) setState(() => _sttCsvImportEnabled = false);
      return;
    }
    final enabled = await _enableCsvImport();
    if (enabled && mounted) {
      setState(() => _sttCsvImportEnabled = true);
      await _syncTimeTracker();
    }
  }

  Future<bool> _enableCsvImport() async {
    final overlay = Overlay.of(context);
    if (_googleUser == null) {
      CrispToast.showOnOverlay(overlay, 'Sign in to Google Drive first');
      return false;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Turn on Automatic CSV import?'),
        content: const Text(
          'BNPB will ask Google for read-only access to your Google Drive '
          '(drive.readonly) so it can read your time tracking CSV export. '
          'You can turn this off in Settings, or revoke access in your '
          'Google account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Turn on'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return false;
    CrispToast.showOnOverlay(
      overlay,
      'Requesting Google Drive read access...',
    );
    final granted =
        await GoogleDriveService().requestDrivePermissions(csvImport: true);
    if (!granted) {
      if (mounted) {
        CrispToast.showOnOverlay(
          overlay,
          'Google Drive read access was not granted',
        );
      }
      return false;
    }
    await _timeTrackerService.setCsvImportEnabled(true);
    return true;
  }

  Future<void> _syncTimeTracker() async {
    final overlay = Overlay.of(context);
    final googleUser = await GoogleDriveService().currentUser;
    if (googleUser == null) {
      CrispToast.showOnOverlay(overlay, 'Please sign in to Google Drive first');
      return;
    }
    if (!_sttCsvImportEnabled) {
      final enabled = await _enableCsvImport();
      if (!enabled || !mounted) return;
      setState(() => _sttCsvImportEnabled = true);
    }

    try {
      final contacts = await ContactService().getContacts();
      CrispToast.showOnOverlay(
        overlay,
        'Checking Google Drive for "$_sttFolderName" CSVs...',
      );

      final candidates = await _timeTrackerService.syncFromDrive(
        contacts: contacts,
      );

      if (!mounted) return;

      if (candidates.isEmpty) {
        CrispToast.showOnOverlay(
          overlay,
          'No new Contact records found in "$_sttFolderName"',
        );
      } else {
        _openTimeTrackerQueue();
      }
    } catch (e) {
      if (!mounted) return;
      final errorStr = e.toString();
      if (errorStr.contains('Not authorized for Google Drive scopes')) {
        // Try interactive scope authorization
        CrispToast.showOnOverlay(
          overlay,
          'Requesting Google Drive read permissions...',
        );
        final granted =
            await GoogleDriveService().requestDrivePermissions(csvImport: true);
        if (granted && mounted) {
          _syncTimeTracker();
          return;
        }
      }
      CrispToast.showOnOverlay(
        overlay,
        'Time tracking sync failed: ${e.runtimeType}',
      );
    }
  }

  Future<void> _openTimeTrackerQueue() async {
    final contacts = await ContactService().getContacts();

    await _timeTrackerService.refreshStagedCandidates(contacts: contacts);
    final nameMarkers = await _timeTrackerService.getNameMarkers();
    if (!mounted) return;
    if (_timeTrackerService.stagingQueue.isEmpty) {
      final overlay = Overlay.of(context);
      CrispToast.showOnOverlay(
        overlay,
        'No pending time tracking records to review',
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => TimeTrackerStagingSheet(
        candidates: _timeTrackerService.stagingQueue,
        contacts: contacts,
        nameMarkers: nameMarkers,
        onPeopleConfirmed: _timeTrackerService.savePeople,
        onDismissCandidates: (fingerprints) =>
            _timeTrackerService.dismissCandidates(fingerprints),
        onRestoreCandidates: (fingerprints) =>
            _timeTrackerService.restoreDismissedCandidates(fingerprints),
        onConfirm: (confirmed) async {
          await _timeTrackerService.commitCandidates(
            confirmed,
            saveInteraction: (Interaction interaction) =>
                DBHelper().insertInteraction(interaction),
          );
          if (mounted) {
            CrispToast.show(
              context,
              confirmed.length == 1
                  ? 'Saved to history'
                  : 'Saved ${confirmed.length} records to history',
            );
          }
        },
      ),
    );
  }

  Future<void> _openDismissedRecords() async {
    final dismissed = await _timeTrackerService.getDismissedCandidates();
    if (!mounted) return;
    if (dismissed.isEmpty) {
      CrispToast.show(context, 'No dismissed records to restore');
      return;
    }
    final dateFormat = DateFormat('MMM d, yyyy  h:mm a');
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return SafeArea(
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.75,
              ),
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    title: const Text(
                      'Dismissed records',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: const Text(
                      'Restore a record to put it back in the staging queue.',
                    ),
                    trailing: TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _clearDismissedRecords();
                      },
                      child: const Text('Restore all…'),
                    ),
                  ),
                  const Divider(height: 1),
                  if (dismissed.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child:
                          Center(child: Text('All dismissed records restored')),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: dismissed.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final item = dismissed[index];
                          final occurredAt = item.occurredAt;
                          return ListTile(
                            leading: const Icon(Icons.restore_outlined),
                            title: Text(item.summary),
                            subtitle: occurredAt == null
                                ? null
                                : Text(dateFormat.format(occurredAt.toLocal())),
                            trailing: TextButton(
                              onPressed: () async {
                                await _timeTrackerService
                                    .restoreDismissedCandidates([
                                  item.fingerprint,
                                ]);
                                if (!ctx.mounted) return;
                                setModalState(() {
                                  dismissed.removeAt(index);
                                });
                                _dismissedRecordCount =
                                    await _loadDismissedRecordCount();
                                if (mounted) setState(() {});
                              },
                              child: const Text('Restore'),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _clearDismissedRecords() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear dismissed records?'),
        content: const Text(
          'Dismissed time tracking records will be suggested again '
          'on the next sync.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    await _timeTrackerService.clearDismissed();
    if (!mounted) return;
    final overlay = Overlay.of(context);
    CrispToast.showOnOverlay(overlay, 'Dismissed records cleared');
  }

  List<Widget> _buildSecurityRows(BuildContext context) {
    return [
      ListTile(
        leading: _rowIcon(Icons.lock_outline),
        title: Text(_hasPasscode ? 'Change passcode' : 'Enable passcode'),
        trailing: _chevron(),
        onTap: _promptForPasscode,
      ),
      if (_hasPasscode)
        ListTile(
          leading: _rowIcon(Icons.fingerprint),
          title: const Text('Biometric unlock'),
          trailing: CrispSwitch(
            value: _biometricEnabled,
            onChanged: _biometricAvailable ? _toggleBiometrics : null,
          ),
        ),
      if (_hasPasscode)
        ListTile(
          leading: _rowIcon(Icons.timer_outlined),
          title: const Text('Auto-lock after'),
          subtitle: Text(SecurityService.formatLockGrace(_lockGrace)),
          trailing: _chevron(),
          onTap: _promptForLockGrace,
        ),
    ];
  }

  Future<void> _promptForLockGrace() async {
    final selected = await showDialog<Duration>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Auto-lock after'),
        children: [
          for (final option in SecurityService.lockGraceOptions)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, option),
              child: Row(
                children: [
                  Expanded(
                      child: Text(SecurityService.formatLockGrace(option))),
                  if (option == _lockGrace) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (selected == null) return;
    await _securityService.setLockGracePeriod(selected);
    await _loadSecurityState();
  }

  Widget _buildCardGroup({required List<Widget> children}) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Material(
        color: colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: colorScheme.cardBorder, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) Divider(height: 1, color: colorScheme.hairline),
              children[i],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSyncSegmentedButton() {
    final colorScheme = Theme.of(context).colorScheme;
    // Segments draw 40 tall; their 4px inset is part of the 48dp tap target.
    return Material(
      color: colorScheme.surfaceTint,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            Expanded(
              child: _buildSyncSegment(
                type: SyncType.local,
                label: 'Local',
                icon: Icons.folder_outlined,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _buildSyncSegment(
                type: SyncType.googleDrive,
                label: 'Google Drive',
                icon: Icons.cloud_outlined,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A fixed-height segment whose icon + label are scaled down rather than
  /// wrapped, keeping both halves balanced on narrow and large-text layouts.
  Widget _buildSyncSegment({
    required SyncType type,
    required String label,
    required IconData icon,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final isSelected = _syncType == type;
    final foreground =
        isSelected ? colorScheme.onSurface : colorScheme.secondaryText;

    return Semantics(
      button: true,
      selected: isSelected,
      onTap: () => _selectSyncType(type),
      child: InkWell(
        excludeFromSemantics: true,
        borderRadius: BorderRadius.circular(11),
        onTap: () => _selectSyncType(type),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: isSelected ? colorScheme.surface : null,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Center(
              heightFactor: 1,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16, color: foreground),
                    const SizedBox(width: 6),
                    Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: foreground,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _selectSyncType(SyncType type) async {
    if (_syncType == type) return;
    setState(() => _syncType = type);
    await SyncService().setSyncType(type);
    await _loadSyncState();
  }

  // --- Actions & Helpers ---

  Future<void> _loadSyncState() async {
    final syncPath = await SyncService().getSyncDirectory();
    final lastBackupTime = await SyncService().getLastBackupTime();
    final syncType = await SyncService().getSyncType();
    final syncSkipped = await SyncService().getSkippedFileCounts();
    final googleUser = await GoogleDriveService().currentUser;
    if (mounted) {
      setState(() {
        _syncPath = syncPath;
        _lastBackupTime = lastBackupTime;
        _syncType = syncType;
        _syncEncryption = SyncService().encryptionState.value;
        _syncSkipped = syncSkipped;
        _googleUser = googleUser;
      });
    }
  }

  Future<void> _resendReviewQueue() async {
    final count = await _timeTrackerService.resendQueue();
    if (!mounted) return;
    CrispToast.show(context, 'Resending $count review record(s)...');
    await _performSync();
  }

  Future<void> _openSyncEncryption() async {
    await showSyncEncryptionFlow(context);
    await _loadSyncState();
  }

  Future<void> _performSync() async {
    setState(() => _isUpdating = true);
    try {
      await SyncService().performSync(force: true, rethrowErrors: true);
      await _loadSyncState();
      if (mounted) {
        CrispToast.show(context, 'Sync complete');
      }
    } catch (e) {
      if (mounted) {
        CrispToast.show(context, 'Sync failed: $e');
      }
    } finally {
      if (mounted) setState(() => _isUpdating = false);
    }
  }

  Future<void> _setGlobalPreference(
    ReminderChannel channel,
    bool enabled,
    Duration leadTime,
  ) async {
    final pref = NotificationPreference(
      scopeType: NotificationScopeType.global,
      scopeId: NotificationPreference.globalScopeId,
      channel: channel,
      enabled: enabled,
      leadTime: leadTime,
    );
    await _preferencesRepository.savePreference(pref);
    await _reminderCoordinator.refreshAllContacts();
    await _loadRemindersState();
  }

  Future<void> _loadRemindersState() async {
    final storedPreferences = await _preferencesRepository.loadPreferences();
    final globalDefaults = <ReminderChannel, NotificationPreference>{};
    for (final preference in storedPreferences) {
      if (preference.scopeType == NotificationScopeType.global) {
        globalDefaults[preference.channel] = preference;
      }
    }

    final reminderService = ReminderService();
    final supportsExactAlarmPermission =
        await reminderService.isExactAlarmPermissionRelevant();
    final exactAlarmOptIn = await reminderService.isExactAlarmOptInEnabled();

    if (mounted) {
      setState(() {
        _globalDefaults = globalDefaults;
        _supportsExactAlarmPermission = supportsExactAlarmPermission;
        _exactAlarmOptIn = exactAlarmOptIn;
      });
    }
  }

  void _showLeadTimePicker(
    BuildContext context,
    ReminderChannel channel,
    bool enabled,
    Duration current,
  ) {
    final options = _leadTimeOptions(channel, current);
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: options
              .map(
                (opt) => ListTile(
                  title: Text(_formatLeadTime(channel, opt)),
                  trailing: opt == current ? const Icon(Icons.check) : null,
                  onTap: () async {
                    Navigator.pop(context);
                    await _setGlobalPreference(channel, enabled, opt);
                  },
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  List<Duration> _leadTimeOptions(ReminderChannel channel, Duration current) {
    // Simplified common options
    return {
      const Duration(minutes: 0),
      const Duration(minutes: 30),
      const Duration(hours: 1),
      const Duration(days: 1),
      current,
    }.toList()
      ..sort();
  }

  String _formatLeadTime(ReminderChannel channel, Duration d) {
    if (d.inMinutes == 0) return 'At scheduled time';
    if (d.inDays > 0) return '${d.inDays} day(s) before';
    if (d.inHours > 0) return '${d.inHours} hour(s) before';
    return '${d.inMinutes} mins before';
  }

  // Re-use logic from previous implementation
  Future<void> _toggleExactAlarmOptIn(BuildContext context, bool value) async {
    final reminderService = ReminderService();
    if (value) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Enable exact alarms?'),
          content: const Text(
            'This ensures reminders fire at the precise minute on Android 12+.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Enable'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await reminderService.updateExactAlarmOptIn(true);
      await reminderService.requestExactAlarmPermission();
    } else {
      await reminderService.updateExactAlarmOptIn(false);
    }
    await _loadRemindersState();
  }

  Future<void> _promptForPasscode() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          final valid = SecurityService.isValidPasscode(value.text);
          return AlertDialog(
            title: const Text('Set passcode'),
            content: TextField(
              controller: controller,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                hintText: '${SecurityService.minPasscodeLength}+ digits',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: valid
                    ? () => Navigator.pop(context, controller.text)
                    : null,
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    if (result != null && SecurityService.isValidPasscode(result)) {
      await _securityService.setPasscode(result);
      await _loadSecurityState();
    }
  }

  Future<void> _loadSecurityState() async {
    final hasPasscode = await _securityService.hasPasscode();
    final biometricEnabled = await _securityService.isBiometricEnabled();
    final biometricAvailable = await _securityService.canUseBiometrics();
    final lockGrace = await _securityService.getLockGracePeriod();
    if (mounted) {
      setState(() {
        _hasPasscode = hasPasscode;
        _biometricEnabled = biometricEnabled && biometricAvailable;
        _biometricAvailable = biometricAvailable;
        _lockGrace = lockGrace;
      });
    }
  }

  Future<void> _toggleBiometrics(bool value) async {
    await _securityService.setBiometricEnabled(value);
    await _loadSecurityState();
  }

  Future<void> _confirmSecurePurge() async {
    final showRemote = _syncType == SyncType.googleDrive && _googleUser != null;
    var deleteRemote = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          scrollable: true,
          title: const Text('Purge all data?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                showRemote
                    ? 'Deletes all local contacts, interactions, and settings on this device. This cannot be undone.'
                    : 'Deletes all local contacts, interactions, and settings on this device. Existing Google Drive sync files are not removed. This cannot be undone.',
              ),
              if (showRemote) ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: deleteRemote,
                  onChanged: (value) =>
                      setDialogState(() => deleteRemote = value ?? false),
                  title: const Text(
                    'Also delete sync files from Google Drive',
                  ),
                  subtitle: const Text(
                    'Permanently removes every file in the BNPB-Sync folder, '
                    'including its key file.',
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              child: const Text('Purge'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      setState(() => _isPurging = true);
      await ReminderService().cancelAll();
      final complete = await _securityService.secureDeleteAllData(
        deleteRemoteSync: deleteRemote,
      );
      if (!complete && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Some data could not be removed. Try purging again.',
            ),
          ),
        );
      }
      _load();
      if (mounted) setState(() => _isPurging = false);
    }
  }

  Future<void> _openExportOptions() async {
    if (_contacts.isEmpty) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => ExportOptionsSheet(contacts: _contacts),
    );
  }
}

class _SettingsSkeleton extends StatelessWidget {
  const _SettingsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonLoader(
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        physics: const NeverScrollableScrollPhysics(),
        children: List.generate(
          10,
          (index) => ListTile(
            leading: const SkeletonBox(
              width: 24,
              height: 24,
              shape: BoxShape.circle,
            ),
            title: SkeletonBox(width: 120 + (index % 4 * 30.0), height: 16),
            subtitle: const SkeletonBox(width: 200, height: 12),
          ),
        ),
      ),
    );
  }
}
