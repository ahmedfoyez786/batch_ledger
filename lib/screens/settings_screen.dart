import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../providers/ledger_provider.dart';
import '../widgets/app_widgets.dart';

/// Currency, backup/restore and app information.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _currency = TextEditingController();
  bool _initialized = false;
  bool _busy = false;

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
                    'Everything lives in one SQLite file on this phone. '
                    'Losing the phone means losing the ledger, so export a backup '
                    'at the end of every month. Restoring keeps the previous '
                    'database as a safety copy.',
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
}
