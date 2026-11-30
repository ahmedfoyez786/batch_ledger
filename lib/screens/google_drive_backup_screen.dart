import 'package:material_ui/material_ui.dart';

import '../services/backup_scheduler.dart';
import '../services/google_drive_backup_service.dart';
import '../utils/formatters.dart';
import '../widgets/app_widgets.dart';
import 'drive_restore_sheet.dart';

/// WhatsApp-style Google Drive backup screen: connect an account, upload now,
/// see the last backup time, turn on daily backups, and restore.
class GoogleDriveBackupScreen extends StatefulWidget {
  const GoogleDriveBackupScreen({super.key});

  @override
  State<GoogleDriveBackupScreen> createState() =>
      _GoogleDriveBackupScreenState();
}

class _GoogleDriveBackupScreenState extends State<GoogleDriveBackupScreen> {
  final GoogleDriveBackupService _service =
      GoogleDriveBackupService.instance;

  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await _service.initialize();
      if (_service.isConfigured && _service.isConnected) {
        await _service.trySilentConnect();
      }
    } catch (error) {
      debugPrint('Could not load Drive backup status: $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final email = await _service.connect();
      messenger.showSnackBar(
        SnackBar(content: Text('Connected to $email')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(describeBackupError(error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backupNow() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await _service.uploadBackup();
      if (result.uploaded) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Backup uploaded (${fileSizeLabel(result.bytes)})',
            ),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              result.message ?? 'The backup could not be uploaded.',
            ),
          ),
        );
      }
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(describeBackupError(error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleAutomatic(bool enabled) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _service.setAutoBackupEnabled(enabled);
      await BackupScheduler.instance.syncSchedule();
      if (enabled) {
        final result = await _service.uploadBackup(automatic: true);
        if (result.uploaded) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Automatic backup is on')),
          );
        }
      } else {
        messenger.showSnackBar(
          const SnackBar(content: Text('Automatic backup is off')),
        );
      }
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(describeBackupError(error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final restored = await showDriveRestoreSheet(context);
    if (restored && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Backup restored')),
      );
    }
  }

  Future<void> _disconnect() async {
    final confirmed = await confirmAction(
      context,
      title: 'Disconnect Google Drive?',
      message:
          'Automatic backups will stop. Files already in '
          'My Drive > BatchLedger Backups stay there.',
      confirmLabel: 'Disconnect',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _service.disconnect();
      await BackupScheduler.instance.syncSchedule();
      messenger.showSnackBar(
        const SnackBar(content: Text('Google Drive disconnected')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(describeBackupError(error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Google Drive backup'),
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListenableBuilder(
              listenable: _service,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  if (!_service.isConfigured)
                    _NotConfiguredCard(service: _service)
                  else if (!_service.isConnected)
                    _ConnectCard(
                      busy: _busy,
                      onConnect: _connect,
                      service: _service,
                    )
                  else ...[
                    _ConnectedCard(
                      service: _service,
                      busy: _busy,
                      onBackup: _backupNow,
                      onRestore: _restore,
                      onToggleAutomatic: _toggleAutomatic,
                      onDisconnect: _disconnect,
                    ),
                    const SizedBox(height: 12),
                  ],
                  const _WhereBackupsLiveCard(),
                  const SizedBox(height: 12),
                  const _DriveSafetyCard(),
                ],
              ),
            ),
    );
  }
}

class _ConnectCard extends StatelessWidget {
  const _ConnectCard({
    required this.service,
    required this.busy,
    required this.onConnect,
  });

  final GoogleDriveBackupService service;
  final bool busy;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Icon(
                    Icons.cloud_outlined,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Keep your ledger safe',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Connect a Google account once and BatchLedger will keep a copy '
              'of your database in Google Drive. If you reinstall the app or '
              'change phones, sign in with the same account to restore it.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: busy ? null : onConnect,
              icon: const Icon(Icons.login),
              label: const Text('Connect Google account'),
            ),
            const SizedBox(height: 8),
            Text(
              'Only the BatchLedger Backups folder is accessible. '
              'Your other Drive files stay private.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectedCard extends StatelessWidget {
  const _ConnectedCard({
    required this.service,
    required this.busy,
    required this.onBackup,
    required this.onRestore,
    required this.onToggleAutomatic,
    required this.onDisconnect,
  });

  final GoogleDriveBackupService service;
  final bool busy;
  final VoidCallback onBackup;
  final VoidCallback onRestore;
  final ValueChanged<bool> onToggleAutomatic;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = service.lastBackupAt;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle, color: Color(0xFF2E7D32)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Connected',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: busy ? null : onDisconnect,
                  child: const Text('Disconnect'),
                ),
              ],
            ),
            Text(
              service.connectedEmail ?? 'Google account',
              style: theme.textTheme.bodyMedium,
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
            FilledButton.icon(
              onPressed: busy ? null : onBackup,
              icon: const Icon(Icons.cloud_upload_outlined),
              label: const Text('Back up now'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: busy ? null : onRestore,
              icon: const Icon(Icons.cloud_download_outlined),
              label: const Text('Restore from Google Drive'),
            ),
            const Divider(height: 28),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: service.autoBackupEnabled,
              onChanged: busy ? null : onToggleAutomatic,
              title: const Text('Automatic backup'),
              subtitle: const Text(
                'Once a day when you open the app, and in the background '
                'when Android allows it.',
              ),
            ),
            Text(
              'Android may delay background work to save battery. Opening the '
              'app always runs the daily check, so keep using BatchLedger as '
              'usual.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NotConfiguredCard extends StatelessWidget {
  const _NotConfiguredCard({required this.service});

  final GoogleDriveBackupService service;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.cloud_off_outlined,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Not configured in this build',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              service.isSupportedPlatform
                  ? 'This APK was built without a Google OAuth client ID, so '
                        'Google Drive backup cannot sign in yet. Add '
                        'GOOGLE_DRIVE_SERVER_CLIENT_ID for Android (or '
                        'GOOGLE_DRIVE_IOS_CLIENT_ID for iOS) with --dart-define '
                        'and rebuild. The README has the full Google Cloud '
                        'setup.'
                  : 'Google Drive backup is available in the Android and iOS '
                        'apps only.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 10),
            Text(
              'Manual "Export backup" and "Restore backup" still work.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WhereBackupsLiveCard extends StatelessWidget {
  const _WhereBackupsLiveCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Where backups live',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            const _Bullet(
              icon: Icons.folder_outlined,
              text: 'My Drive > BatchLedger Backups',
            ),
            const _Bullet(
              icon: Icons.history,
              text: 'The latest 30 backups are kept, plus the newest backup '
                  'from every month.',
            ),
            const _Bullet(
              icon: Icons.phonelink_erase_outlined,
              text: 'Files stay in Drive after you uninstall BatchLedger.',
            ),
            const _Bullet(
              icon: Icons.lock_outline,
              text: 'Only this app can see the folder unless you share it.',
            ),
          ],
        ),
      ),
    );
  }
}

class _DriveSafetyCard extends StatelessWidget {
  const _DriveSafetyCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outline, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Backups contain student names and WhatsApp numbers. They are '
                'stored in your private Google Drive but are not password '
                'protected. Keep your Google account secure and do not share '
                'the folder.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}
