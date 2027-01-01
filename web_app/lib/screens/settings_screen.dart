import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../database/db_helper.dart';
import '../providers/ledger_provider.dart';
import '../services/file_download.dart';
import '../services/google_drive_backup_service.dart';
import '../services/install_state.dart';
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
  final _drive = GoogleDriveBackupService.instance;
  List<GoogleDriveBackupFile> _driveFiles = const [];
  bool _initialized = false;
  bool _busy = false;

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
      _drive.reloadSettings().then((_) => _refreshDriveFiles());
    }
  }

  Future<void> _loadStatus() async {
    try {
      await _drive.initialize();
      await _refreshDriveFiles();
    } catch (error) {
      debugPrint('Could not load backup settings (${error.runtimeType})');
    }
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
          if (isIosBrowser && !isStandaloneApp) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Add to Home Screen',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'In Safari, tap the Share button, then '
                      '"Add to Home Screen". BatchLedger then opens '
                      'full-screen from its home-screen icon and works '
                      'offline. Keep using that icon so your data stays '
                      'in one place.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _GoogleDriveBackupSection(
            service: _drive,
            files: _driveFiles,
            busy: _busy || _drive.isAutomaticBackupInProgress,
            onConnect: _connectDrive,
            onBackupNow: _backupDriveNow,
            onDisconnect: _disconnectDrive,
            onRestore: _restoreDriveBackup,
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('Export backup'),
                  subtitle: const Text(
                    'Download an unencrypted database backup (.db). '
                    'Keep it private.',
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
                    'Everything lives in one SQLite database in this '
                    'browser on this device. Connect Google Drive for '
                    'automatic copies when you open the app, or export a '
                    'manual backup at the end of every month. Clearing '
                    'Safari website data can delete the local database, '
                    'so keep a Drive or exported backup. Backup files are '
                    'not encrypted, so anyone who obtains one can read '
                    'student and payment data. Keep backups private and '
                    'protect your Google account. Restoring keeps the '
                    'previous database as a safety copy.',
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
                  Text('Version 1.0.4 (web)', style: theme.textTheme.bodySmall),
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
      final bytes = await provider.exportBackupBytes();
      final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      downloadBytes(bytes, 'batchledger_backup_$stamp.db');
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Backup downloaded. This file is not encrypted; keep it private.',
          ),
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
    final pickedSize = await picked.length();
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
          'safety copy in this browser.',
      confirmLabel: 'Restore',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    final provider = context.read<LedgerProvider>();
    try {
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
      var result = await _drive.backupNow();
      if (result.status == GoogleDriveBackupStatus.needsReplaceConfirmation &&
          mounted) {
        final confirmed = await confirmAction(
          context,
          title: 'Replace the Drive backup?',
          message:
              '${result.message ?? ''} Only continue if the data in this '
              'browser is the data you want to keep. If this is a new '
              'phone, restore the existing backup instead.',
          confirmLabel: 'Replace backup',
          destructive: true,
        );
        if (!confirmed) return;
        result = await _drive.backupNow(confirmedReplace: true);
      }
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
          'in this browser.',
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
}

/// Widget showing the Google Drive backup section in Settings.
class _GoogleDriveBackupSection extends StatelessWidget {
  const _GoogleDriveBackupSection({
    required this.service,
    required this.files,
    required this.busy,
    required this.onConnect,
    required this.onBackupNow,
    required this.onDisconnect,
    required this.onRestore,
  });

  final GoogleDriveBackupService service;
  final List<GoogleDriveBackupFile> files;
  final bool busy;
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
            'of your ledger in a "$googleDriveBackupFolderName" folder '
            'in your Drive when you open the app and while it is open. '
            'On a fresh installation, signing in restores your previous '
            'backup automatically. BatchLedger can access only files it '
            'creates, not your other Drive files.',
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
          'Automatic backup is always on. It backs up when you open the '
          'app and while the app is open, only if your data changed. A '
          'closed web app cannot back up at midnight. Only the latest '
          'backup is kept in Drive — each new backup replaces the '
          'previous one.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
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
