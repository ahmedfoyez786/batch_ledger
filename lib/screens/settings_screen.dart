import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../database/db_helper.dart';
import '../providers/ledger_provider.dart';
import '../services/backup_storage.dart';
import '../services/drive_backup_scheduler.dart';
import '../widgets/app_update_prompt.dart';
import '../services/google_drive_backup_service.dart';
import '../services/local_backup_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/app_widgets.dart';

/// Currency, backup/restore and app information.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  final _currency = TextEditingController();
  final _local = LocalBackupService.instance;
  final _drive = GoogleDriveBackupService.instance;
  List<BackupFile> _localFiles = const [];
  List<GoogleDriveBackupFile> _driveFiles = const [];
  bool _initialized = false;
  bool _busy = false;
  bool _canScheduleExactAlarms = true;

  /// Counts Drive-list refreshes so a slow earlier request cannot
  /// overwrite the result of a newer one with a stale list.
  int _driveRefreshGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _drive.addListener(_onDriveServiceChanged);
    _loadStatus();
  }

  void _onDriveServiceChanged() {
    if (!mounted) return;
    setState(() {
      // Show a just-finished backup in Stored Drive backups right away,
      // without waiting for Drive to list it again.
      _driveFiles = mergeLatestDriveBackup(_driveFiles, _drive.lastBackupFile);
    });
    if (!_drive.isAutomaticBackupInProgress) {
      _refreshDriveFiles();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadExactAlarmPermission();
      DriveBackupScheduler.initializeAndSchedule();
      // A midnight backup may have run in the background while the app
      // was in recents; pick up its last-backup time and file list
      // instead of showing the values from when the app first opened.
      _drive.reloadSettings().then((_) => _refreshDriveFiles());
    }
  }

  Future<void> _loadExactAlarmPermission() async {
    final allowed = await DriveBackupScheduler.canScheduleExactAlarms();
    if (mounted) setState(() => _canScheduleExactAlarms = allowed);
  }

  Future<void> _loadStatus() async {
    try {
      await _local.initialize();
      await _drive.initialize();
      await _loadExactAlarmPermission();
      await _refreshLocalFiles();
      await _refreshDriveFiles();
    } catch (error) {
      debugPrint('Could not load backup settings (${error.runtimeType})');
    }
  }

  Future<void> _refreshLocalFiles() async {
    if (!_local.isConfigured) return;
    final files = await _local.listLocalBackups();
    if (mounted) setState(() => _localFiles = files);
  }

  Future<void> _refreshDriveFiles() async {
    if (!_drive.isConnected) return;
    final generation = ++_driveRefreshGeneration;
    try {
      final files = await _drive.listBackups();
      if (!mounted || generation != _driveRefreshGeneration) return;
      setState(() {
        _driveFiles = mergeLatestDriveBackup(files, _drive.lastBackupFile);
      });
    } catch (error) {
      debugPrint('Could not list Google Drive backups (${error.runtimeType})');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _currency.text = context.read<LedgerProvider>().currency;
      _initialized = true;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _drive.removeListener(_onDriveServiceChanged);
    _currency.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LedgerProvider>();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        bottom: _busy || _drive.isAutomaticBackupInProgress
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Currency symbol',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Used on receipts, due reports and PDF statements.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _currency,
                    maxLength: 4,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Symbol',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _saveCurrency,
                      child: const Text('Save symbol'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _GoogleDriveBackupSection(
            service: _drive,
            files: _driveFiles,
            busy: _busy || _drive.isAutomaticBackupInProgress,
            canScheduleExactAlarms: _canScheduleExactAlarms,
            onAllowExactAlarms: _allowExactAlarms,
            onConnect: _connectDrive,
            onBackupNow: _backupDriveNow,
            onDisconnect: _disconnectDrive,
            onRestore: _restoreDriveBackup,
          ),
          const SizedBox(height: 12),
          _LocalBackupSection(
            service: _local,
            files: _localFiles,
            busy: _busy,
            onChooseFolder: _chooseLocalFolder,
            onBackupNow: _backupLocalNow,
            onClearFolder: _clearLocalFolder,
            onToggleAuto: _toggleLocalAutoBackup,
            onRefresh: _refreshLocalFiles,
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('Export backup'),
                  subtitle: const Text(
                    'Share an unencrypted database backup. Keep it private.',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _busy ? null : _exportBackup,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.restore_outlined),
                  title: const Text('Restore backup'),
                  subtitle: const Text(
                    'Replace current data with a previously saved .db file',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _busy ? null : _restoreBackup,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.shield_outlined, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        'Data safety',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Everything lives in one SQLite file on this phone. Connect '
                    'Google Drive or choose a local backup folder for automatic '
                    'daily copies, or export a manual backup at the end of '
                    'every month. Backup files are not encrypted, so anyone '
                    'who obtains one can read student and payment data. Keep '
                    'backups private and protect your Google account. '
                    'Restoring keeps the previous database as a safety copy.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${provider.batches.length} batches · '
                    '${provider.students.length} students · '
                    '${provider.recentPayments(limit: 100000).length} payments stored',
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'BatchLedger',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text('Version 1.0.4', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () =>
                        checkAndShowAppUpdate(context, showUpToDate: true),
                    icon: const Icon(Icons.system_update_alt),
                    label: const Text('Check for updates'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Offline-first tuition fee ledger for private tutors. '
                    'Core ledger works offline; Google Drive backup needs '
                    'internet. No BatchLedger account or subscription.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _saveCurrency() async {
    final messenger = ScaffoldMessenger.of(context);
    final provider = context.read<LedgerProvider>();
    try {
      await provider.setCurrency(_currency.text);
      _currency.text = provider.currency;
      messenger.showSnackBar(
        const SnackBar(content: Text('Currency symbol saved')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not save setting: $error')),
      );
    }
  }

  Future<void> _exportBackup() async {
    setState(() => _busy = true);
    final provider = context.read<LedgerProvider>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final path = await provider.exportBackup();
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(path, mimeType: 'application/octet-stream')],
          subject: 'BatchLedger backup',
          text:
              'BatchLedger database backup. This file is not encrypted; '
              'keep it private.',
        ),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not export backup: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup() async {
    final messenger = ScaffoldMessenger.of(context);

    final picked = await FilePicker.pickFile(
      dialogTitle: 'Select a BatchLedger backup (.db)',
      type: FileType.any,
    );
    if (picked == null) return;
    if (!mounted) return;
    final pickedSize = picked.lengthSync() ?? await picked.length();
    if (!mounted) return;
    if (pickedSize != null &&
        (pickedSize <= 0 || pickedSize > DbHelper.maxBackupBytes)) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('That file is too large to be a BatchLedger backup.'),
        ),
      );
      return;
    }

    final confirmed = await confirmAction(
      context,
      title: 'Restore this backup?',
      message:
          'All current batches, students and payments will be replaced by the '
          'contents of "${picked.name}". The current database is kept as a '
          'safety copy on the device.',
      confirmLabel: 'Restore',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    final provider = context.read<LedgerProvider>();
    try {
      final path = picked.path;
      if (path != null) {
        await provider.restoreBackup(path);
      } else {
        // Android's system picker hands back a content:// URI, which dart:io
        // cannot open. Stream it with a hard size limit instead of loading an
        // unbounded file into memory.
        final bytes = BytesBuilder(copy: false);
        var total = 0;
        await for (final chunk in picked.readAsByteStream()) {
          total += chunk.length;
          if (total > DbHelper.maxBackupBytes) {
            throw const FormatException(
              'That file is too large to be a BatchLedger backup.',
            );
          }
          bytes.add(chunk);
        }
        await provider.restoreBackupBytes(bytes.takeBytes());
      }
      messenger.showSnackBar(
        const SnackBar(content: Text('Backup restored successfully')),
      );
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('Restore failed: $error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------ Google Drive actions

  Future<void> _allowExactAlarms() async {
    await DriveBackupScheduler.openExactAlarmSettings();
  }

  Future<void> _connectDrive() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final provider = context.read<LedgerProvider>();
    try {
      final connectResult = await _drive.connect();
      if (connectResult.restoredBackup) {
        // Fresh installation: the previous backup was restored
        // automatically. Reload the ledger so the data appears everywhere.
        await provider.refresh();
      }
      await _refreshDriveFiles();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            connectResult.restoredBackup
                ? 'Google Drive connected and your backup was restored '
                      'automatically.'
                : connectResult.restoreError != null
                ? 'Google Drive connected, but automatic restore failed: '
                      '${connectResult.restoreError} You can restore '
                      'manually below.'
                : 'Google Drive connected: ${_drive.accountEmail ?? ''}',
          ),
        ),
      );
      final result = await _drive.backupIfDue();
      await _refreshDriveFiles();
      if (result.success) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Google Drive backup saved')),
        );
      }
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backupDriveNow() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await _drive.backupNow();
      await _refreshDriveFiles();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            result.success
                ? 'Google Drive backup saved'
                      '${result.fileName == null ? '' : ' (${result.fileName})'}'
                : result.message ?? 'Google Drive backup could not be saved.',
          ),
        ),
      );
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnectDrive() async {
    final confirmed = await confirmAction(
      context,
      title: 'Disconnect Google Drive?',
      message:
          'Automatic Google Drive backups will stop. Backup files already '
          'in your Drive will stay there.',
      confirmLabel: 'Disconnect',
      destructive: false,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _drive.disconnect();
      if (mounted) setState(() => _driveFiles = const []);
      messenger.showSnackBar(
        const SnackBar(content: Text('Google Drive disconnected')),
      );
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreDriveBackup(GoogleDriveBackupFile file) async {
    final confirmed = await confirmAction(
      context,
      title: 'Restore this Drive backup?',
      message:
          'All current batches, students and payments will be replaced by '
          '"${file.name}". The current database is kept as a safety copy '
          'on the device.',
      confirmLabel: 'Restore',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final provider = context.read<LedgerProvider>();
    try {
      await _drive.restoreBackup(file);
      await provider.refresh();
      await _refreshDriveFiles();
      messenger.showSnackBar(
        const SnackBar(content: Text('Google Drive backup restored')),
      );
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('Restore failed: $error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------ local backup actions

  Future<void> _chooseLocalFolder() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final changed = await _local.chooseFolder();
      await _refreshLocalFiles();
      if (!changed) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Backup folder: ${_local.folderName ?? ''}')),
      );
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backupLocalNow() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await _local.backupNow();
      await _refreshLocalFiles();
      if (result.success) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Local backup saved${result.fileName == null ? '' : ' (${result.fileName})'}',
            ),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(result.message ?? 'Local backup could not be saved.'),
          ),
        );
      }
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearLocalFolder() async {
    final confirmed = await confirmAction(
      context,
      title: 'Clear backup folder?',
      message:
          'Automatic local backups will stop. Files already in the folder '
          'stay there.',
      confirmLabel: 'Clear',
      destructive: false,
    );
    if (!confirmed || !mounted) return;
    try {
      await _local.clearFolder();
      if (mounted) setState(() => _localFiles = const []);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _toggleLocalAutoBackup(bool enabled) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _local.setAutoBackupEnabled(enabled);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            enabled
                ? 'Automatic local backup is on'
                : 'Automatic local backup is off',
          ),
        ),
      );
      // Run a backup immediately if turning on.
      if (enabled) {
        final result = await _local.backupIfDue();
        await _refreshLocalFiles();
        if (result.success) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Local backup saved')),
          );
        }
      }
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

/// Widget showing the Google Drive backup section in Settings.
class _GoogleDriveBackupSection extends StatelessWidget {
  const _GoogleDriveBackupSection({
    required this.service,
    required this.files,
    required this.busy,
    required this.canScheduleExactAlarms,
    required this.onAllowExactAlarms,
    required this.onConnect,
    required this.onBackupNow,
    required this.onDisconnect,
    required this.onRestore,
  });

  final GoogleDriveBackupService service;
  final List<GoogleDriveBackupFile> files;
  final bool busy;
  final bool canScheduleExactAlarms;
  final VoidCallback onAllowExactAlarms;
  final VoidCallback onConnect;
  final VoidCallback onBackupNow;
  final VoidCallback onDisconnect;
  final ValueChanged<GoogleDriveBackupFile> onRestore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.tealDark, AppColors.teal],
        ),
        border: Border.all(color: AppColors.tealBright.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: _buildContent(theme),
      ),
    );
  }

  Widget _buildContent(ThemeData theme) {
    if (!service.isSupportedPlatform) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Google Drive backup',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Google Drive backup is not supported on this platform.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      );
    }

    if (!service.isConnected) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.cloud_outlined),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Google Drive backup',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Connect your Google account and BatchLedger will save a copy '
            'of your ledger at 12 AM every day in a '
            '"$googleDriveBackupFolderName" folder '
            'in your Drive. On a fresh installation, signing in restores '
            'your previous backup automatically. BatchLedger can access '
            'only files it creates, not your other Drive files.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: busy ? null : onConnect,
            icon: const Icon(Icons.cloud_upload_outlined),
            label: const Text('Connect Google Drive'),
          ),
        ],
      );
    }

    final last = service.lastBackupAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.cloud_done_outlined),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Google Drive backup',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    service.accountEmail ?? '',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.link_off, color: AppColors.due),
              onPressed: busy ? null : onDisconnect,
              tooltip: 'Disconnect Google Drive',
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Icon(Icons.schedule, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  last == null
                      ? 'No Drive backup yet. Tap Back up now.'
                      : 'Last backup: ${dateTimeLabel(last)}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: busy ? null : onBackupNow,
                icon: const Icon(Icons.cloud_upload_outlined),
                label: const Text('Back up now'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              // Static indicator, not a button: automatic backup is always
              // on while Drive is connected and cannot be switched off by
              // an accidental tap.
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outline),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.schedule,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Auto on',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          canScheduleExactAlarms
              ? 'Automatic backup is always on. It backs up at 12 AM every '
                    'day, even if the app is closed, only if your data '
                    'changed. Only the latest backup is kept in Drive — '
                    'each new backup replaces the previous one.'
              : 'Automatic backup is always on, but Android has not allowed '
                    'exact 12 AM alarms for BatchLedger, so the midnight '
                    'backup may be delayed. If it has not run, opening the '
                    'app starts it immediately and shows a progress bar. '
                    'Only the latest backup is kept in Drive.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (!canScheduleExactAlarms) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: busy ? null : onAllowExactAlarms,
            icon: const Icon(Icons.alarm_outlined),
            label: const Text('Allow exact 12 AM backup'),
          ),
        ],
        if (files.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Stored Drive backups',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          ...files.map((file) {
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.backup_outlined),
              title: Text(
                file.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(dateTimeLabel(file.modified)),
              trailing: TextButton(
                onPressed: busy ? null : () => onRestore(file),
                child: const Text('Restore'),
              ),
            );
          }),
        ],
      ],
    );
  }
}

/// Widget showing the local backup folder section in Settings.
class _LocalBackupSection extends StatelessWidget {
  const _LocalBackupSection({
    required this.service,
    required this.files,
    required this.busy,
    required this.onChooseFolder,
    required this.onBackupNow,
    required this.onClearFolder,
    required this.onToggleAuto,
    required this.onRefresh,
  });

  final LocalBackupService service;
  final List<BackupFile> files;
  final bool busy;
  final VoidCallback onChooseFolder;
  final VoidCallback onBackupNow;
  final VoidCallback onClearFolder;
  final ValueChanged<bool> onToggleAuto;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: _buildContent(theme),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(ThemeData theme) {
    final isAppFolder = service.usesAppFolder;

    if (!service.isSupportedPlatform) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Local backup folder',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Local folder backup is not supported on this platform.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      );
    }

    if (!service.isConfigured) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Local backup folder',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            isAppFolder
                ? 'On iPhone and iPad, backups are saved in BatchLedger\'s own '
                      'folder. Open the Files app → On My iPhone → BatchLedger '
                      '→ Backups to copy them to iCloud Drive or delete old '
                      'ones. BatchLedger writes a copy of your database there '
                      'once a day at midnight.'
                : 'Pick any folder your phone allows — internal storage, an SD '
                      'card, or a cloud folder such as Google Drive, OneDrive '
                      'or Dropbox. BatchLedger writes a copy of your database '
                      'there once a day at midnight, so the cloud app uploads '
                      'it for you.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onChooseFolder,
            icon: const Icon(Icons.folder_open),
            label: Text(isAppFolder ? 'Use app folder' : 'Choose folder'),
          ),
        ],
      );
    }

    final last = service.lastBackupAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.folder_outlined),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Local backup folder',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    service.folderName ?? '',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.clear, color: AppColors.due),
              onPressed: busy ? null : onClearFolder,
              tooltip: 'Clear folder',
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Icon(Icons.schedule, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  last == null
                      ? 'No backup yet. Tap Back up now.'
                      : 'Last backup: ${dateTimeLabel(last)}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: busy ? null : onBackupNow,
                icon: const Icon(Icons.cloud_upload_outlined),
                label: const Text('Back up now'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () => onToggleAuto(!service.autoBackupEnabled),
                icon: Icon(
                  service.autoBackupEnabled
                      ? Icons.schedule
                      : Icons.schedule_outlined,
                ),
                label: Text(service.autoBackupEnabled ? 'Auto off' : 'Auto on'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (service.autoBackupEnabled) ...[
          Text(
            'Backs up once a day at midnight, only if your data changed.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (files.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Stored backups',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            isAppFolder
                ? 'Open the Files app → On My iPhone → BatchLedger → Backups '
                      'to delete old backups.'
                : 'Delete old backups from the chosen folder (for example in '
                      'Google Drive).',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          ...files.map((file) {
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.backup_outlined),
              title: Text(
                file.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                dateTimeLabel(file.modified),
                style: theme.textTheme.bodySmall,
              ),
            );
          }),
        ],
      ],
    );
  }
}
