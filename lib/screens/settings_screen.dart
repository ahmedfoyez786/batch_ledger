import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../providers/ledger_provider.dart';
import '../services/google_drive_backup_service.dart';
import '../services/local_backup_service.dart';
import '../utils/formatters.dart';
import '../widgets/app_widgets.dart';
import 'drive_restore_sheet.dart';
import 'google_drive_backup_screen.dart';

/// Currency, backup/restore and app information.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _currency = TextEditingController();
  final _drive = GoogleDriveBackupService.instance;
  final _local = LocalBackupService.instance;
  List<FileSystemEntity> _localFiles = const [];
  bool _initialized = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    try {
      await _drive.initialize();
      await _local.initialize();
      await _refreshLocalFiles();
    } catch (error) {
      debugPrint('Could not load backup settings: $error');
    }
  }

  Future<void> _refreshLocalFiles() async {
    if (!_local.isConfigured) return;
    final files = await _local.listLocalBackups();
    if (mounted) setState(() => _localFiles = files);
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
        bottom: _busy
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
          ListenableBuilder(
            listenable: _drive,
            builder: (context, _) {
              final connected = _drive.isConnected;
              return Card(
                child: ListTile(
                  leading: Icon(
                    connected
                        ? Icons.cloud_done_outlined
                        : Icons.cloud_outlined,
                  ),
                  title: const Text('Google Drive backup'),
                  subtitle: Text(_driveSubtitle()),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openDriveBackup,
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          _LocalBackupSection(
            service: _local,
            files: _localFiles,
            busy: _busy,
            onChooseFolder: _chooseLocalFolder,
            onBackupNow: _backupLocalNow,
            onDeleteFile: _deleteLocalBackup,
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
                    'Share the database file to Drive, iCloud or WhatsApp',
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
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.cloud_download_outlined),
                  title: const Text('Restore from Google Drive'),
                  subtitle: const Text(
                    'Choose a backup from My Drive > BatchLedger Backups',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _busy ? null : _restoreFromDrive,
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
                    'Google Drive for an automatic daily copy, or set a local '
                    'backup folder (e.g. inside OneDrive or Google Drive sync) '
                    'for automatic daily copies there, or export a manual '
                    'backup at the end of every month. Restoring keeps the '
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
                  Text('Version 1.0.0', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Text(
                    'Offline-first tuition fee ledger for private tutors. '
                    'No account, no subscription, no internet required.',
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
          text: 'BatchLedger database backup. Keep this file somewhere safe.',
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

    final path = picked.path;
    if (path == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('That file cannot be read on this device')),
      );
      return;
    }
    if (!mounted) return;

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
      await provider.restoreBackup(path);
      messenger.showSnackBar(
        const SnackBar(content: Text('Backup restored successfully')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Restore failed: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _driveSubtitle() {
    if (!_drive.isSupportedPlatform) {
      return 'Available in the Android and iOS apps';
    }
    if (!_drive.isConfigured) {
      return 'Not configured in this build';
    }
    if (!_drive.isConnected) {
      return 'Connect a Google account for automatic daily backups';
    }
    final last = _drive.lastBackupAt;
    final label = last == null ? 'No backup yet' : dateTimeLabel(last);
    return _drive.autoBackupEnabled ? 'Automatic on · Last backup: $label'
        : 'Automatic off · Last backup: $label';
  }

  Future<void> _openDriveBackup() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const GoogleDriveBackupScreen(),
      ),
    );
  }

  Future<void> _restoreFromDrive() async {
    try {
      await showDriveRestoreSheet(context);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(describeBackupError(error))),
        );
      }
    }
  }

  // ------------------------------------------------ local backup actions

  Future<void> _chooseLocalFolder() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _local.chooseFolder();
      await _refreshLocalFiles();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Backup folder: ${p.basename(_local.folderPath ?? '')}',
          ),
        ),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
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
      messenger.showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteLocalBackup(FileSystemEntity file) async {
    final confirmed = await confirmAction(
      context,
      title: 'Delete this backup?',
      message:
          'The file "${p.basename(file.path)}" will be permanently deleted.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await _local.deleteLocalBackup(file);
      await _refreshLocalFiles();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete backup: $error')),
        );
      }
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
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
            enabled ? 'Automatic local backup is on' : 'Automatic local backup is off',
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
      messenger.showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
    required this.onDeleteFile,
    required this.onClearFolder,
    required this.onToggleAuto,
    required this.onRefresh,
  });

  final LocalBackupService service;
  final List<FileSystemEntity> files;
  final bool busy;
  final VoidCallback onChooseFolder;
  final VoidCallback onBackupNow;
  final ValueChanged<FileSystemEntity> onDeleteFile;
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
            'Choose a folder on your phone (for example inside your OneDrive '
            'or Google Drive sync folder). BatchLedger will copy your '
            'database there once a day at midnight, and your cloud app will '
            'sync it to the cloud.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onChooseFolder,
            icon: const Icon(Icons.folder_open),
            label: const Text('Choose folder'),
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
                    service.folderPath ?? '',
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
              icon: const Icon(Icons.clear, color: Colors.red),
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
                label: Text(
                  service.autoBackupEnabled ? 'Auto off' : 'Auto on',
                ),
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
          ...files.map((file) {
            final stat = file.statSync();
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.backup_outlined),
              title: Text(
                p.basename(file.path),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                dateTimeLabel(stat.modified),
                style: theme.textTheme.bodySmall,
              ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline, color: Colors.red),
                onPressed: busy ? null : () => onDeleteFile(file),
                tooltip: 'Delete',
              ),
            );
          }),
        ],
      ],
    );
  }
}

