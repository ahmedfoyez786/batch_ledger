import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'providers/ledger_provider.dart';
import 'screens/batches_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/due_report_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/drive_restore_sheet.dart';
import 'services/backup_scheduler.dart';
import 'services/google_drive_backup_service.dart';
import 'services/local_backup_scheduler.dart';
import 'services/local_backup_service.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BatchLedgerApp());
}

class BatchLedgerApp extends StatelessWidget {
  const BatchLedgerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => LedgerProvider()..initialize(),
      child: MaterialApp(
        title: 'BatchLedger',
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: const HomeShell(),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  bool _startupChecked = false;

  static const List<Widget> _screens = [
    DashboardScreen(),
    BatchesScreen(),
    DueReportScreen(),
    SettingsScreen(),
  ];

  @override
  void initState() {
    super.initState();
    _startupBackupCheck();
  }

  Future<void> _startupBackupCheck() async {
    // Capture state before any await, so BuildContext is not used across an
    // async gap.
    final provider = context.read<LedgerProvider>();
    final driveService = GoogleDriveBackupService.instance;
    final localService = LocalBackupService.instance;

    // Initialize WorkManager and register the daily Drive backup task.
    await BackupScheduler.instance.initialize();
    await BackupScheduler.instance.syncSchedule();

    // On an app open, run a best-effort automatic Drive backup (max once per 20h).
    await BackupScheduler.instance.onAppOpened();

    // Initialize the local backup service and run the midnight backup check.
    await localService.initialize();
    await LocalBackupScheduler.instance.onAppOpened();

    if (!mounted) return;

    // First-launch restore prompt: if the ledger is empty and the user hasn't
    // already seen this prompt, ask whether they want to restore from Drive.
    try {
      await driveService.initialize();
      final isEmpty =
          provider.batches.isEmpty &&
          provider.students.isEmpty &&
          provider.recentPayments(limit: 100000).isEmpty;
      final alreadyPrompted = await driveService.wasRestorePromptShown();
      if (isEmpty && !alreadyPrompted && driveService.isConfigured) {
        await driveService.markRestorePromptShown();
        if (mounted) {
          await showDriveRestoreSheet(context, firstRun: true);
          if (mounted) setState(() {});
        }
      }
    } catch (error) {
      debugPrint('Startup backup check failed: $error');
    } finally {
      if (mounted) setState(() => _startupChecked = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_startupChecked) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final provider = context.watch<LedgerProvider>();
    final isLoading = provider.isLoading;
    final error = provider.error;

    if (isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (error != null) {
      final theme = Theme.of(context);
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 42,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(height: 12),
                Text(
                  'Could not open the ledger',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  error,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () =>
                      context.read<LedgerProvider>().refresh(),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: IndexedStack(index: _index, children: _screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (index) => setState(() => _index = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.groups_2_outlined),
            selectedIcon: Icon(Icons.groups_2),
            label: 'Batches',
          ),
          NavigationDestination(
            icon: Icon(Icons.report_outlined),
            selectedIcon: Icon(Icons.report),
            label: 'Due Report',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
