import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../logic/backup_retention.dart';
import '../providers/ledger_provider.dart';
import '../services/google_drive_backup_service.dart';
import '../utils/formatters.dart';
import '../widgets/app_widgets.dart';

/// Opens the shared Google Drive restore picker.
///
/// Used from Settings and from the first-launch prompt on a new installation.
/// Returns true when a backup was restored.
Future<bool> showDriveRestoreSheet(
  BuildContext context, {
  bool firstRun = false,
}) async {
  final restored = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DriveRestoreSheet(firstRun: firstRun),
  );

  if (firstRun) {
    final service = GoogleDriveBackupService.instance;
    await service.initialize();
    await service.markRestorePromptShown();
  }
  return restored ?? false;
}

class DriveRestoreSheet extends StatefulWidget {
  const DriveRestoreSheet({super.key, this.firstRun = false});

  final bool firstRun;

  @override
  State<DriveRestoreSheet> createState() => _DriveRestoreSheetState();
}

class _DriveRestoreSheetState extends State<DriveRestoreSheet> {
  final GoogleDriveBackupService _service =
      GoogleDriveBackupService.instance;

  bool _loading = true;
  bool _busy = false;
  String? _email;
  String? _error;
  List<BackupFileInfo> _backups = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _service.initialize();
      _email = _service.connectedEmail;
      if (_email == null || _email!.isEmpty) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final backups = await _service.listBackups(interactive: false);
      _backups = backups;
    } catch (error) {
      _error = describeBackupError(error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      _email = await _service.connect();
      messenger.showSnackBar(
        SnackBar(content: Text('Connected to $_email')),
      );
      await _load();
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(describeBackupError(error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore(BackupFileInfo backup) async {
    final confirmed = await confirmAction(
      context,
      title: 'Restore this backup?',
      message:
          'All current batches, students and payments will be replaced by the '
          'backup from ${dateTimeLabel(backup.modifiedTime)}. The current '
          'database is kept as a safety copy on this device.',
      confirmLabel: 'Restore',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final provider = context.read<LedgerProvider>();
    try {
      final downloaded = await _service.downloadBackup(backup);
      try {
        await provider.restoreBackup(downloaded.path);
      } finally {
        try {
          if (await downloaded.exists()) await downloaded.delete();
        } catch (_) {
          // A stale cache file is harmless.
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
      messenger.showSnackBar(
        const SnackBar(content: Text('Backup restored successfully')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Restore failed: ${describeBackupError(error)}'),
        ),
      );
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final height = MediaQuery.of(context).size.height * 0.72;

    return SafeArea(
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.firstRun ? 'Restore your ledger?' : 'Restore from Drive',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.firstRun
                    ? 'If you used BatchLedger before, connect the same Google '
                          'account and choose a backup. Otherwise start fresh.'
                    : 'Choose a backup from My Drive > BatchLedger Backups.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (_busy) const LinearProgressIndicator(minHeight: 3),
              Expanded(child: _buildBody(theme)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_email == null || _email!.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_outlined,
                size: 52,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                'Connect Google Drive',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Sign in with the Google account that holds your BatchLedger '
                'backups.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy ? null : _connect,
                icon: const Icon(Icons.login),
                label: const Text('Connect Google account'),
              ),
              if (widget.firstRun) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Start fresh'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: 48,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: 10),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _busy ? null : _load,
                child: const Text('Try again'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy ? null : _connect,
                child: const Text('Reconnect Google account'),
              ),
            ],
          ),
        ),
      );
    }

    if (_backups.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.folder_open_outlined,
              size: 48,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 10),
            Text(
              'No backups found',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'This Google account has no BatchLedger backups yet.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: _busy ? null : _load,
              child: const Text('Refresh'),
            ),
            if (widget.firstRun) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Start fresh'),
              ),
            ],
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      itemCount: _backups.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final backup = _backups[index];
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.storage_outlined),
          title: Text(dateTimeLabel(backup.modifiedTime)),
          subtitle: Text(
            '${fileSizeLabel(backup.size)} · ${backup.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.restore),
          onTap: _busy ? null : () => _restore(backup),
        );
      },
    );
  }
}
