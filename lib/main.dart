import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'providers/ledger_provider.dart';
import 'screens/batches_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/due_report_screen.dart';
import 'screens/settings_screen.dart';
import 'services/drive_backup_scheduler.dart';
import 'services/google_drive_backup_service.dart';
import 'services/local_backup_scheduler.dart';
import 'services/local_backup_service.dart';
import 'theme/app_theme.dart';
import 'widgets/app_update_prompt.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Schedule the 12 AM Google Drive backup (Android background task).
  // Not awaited: scheduling must never delay or block the first screen.
  unawaited(
    DriveBackupScheduler.initializeAndSchedule().catchError((Object error) {
      debugPrint(
        'Could not schedule midnight Drive backup (${error.runtimeType})',
      );
    }),
  );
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
    final localService = LocalBackupService.instance;

    // Initialize the local backup service and run the midnight backup check.
    await localService.initialize();
    await LocalBackupScheduler.instance.onAppOpened();

    // Google Drive backup needs the network, so do not block the first
    // screen on it. It runs silently and only if already connected.
    unawaited(_driveBackupCheck());

    if (!mounted) return;

    if (mounted) setState(() => _startupChecked = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(checkAndShowAppUpdate(context));
    });
  }

  Future<void> _driveBackupCheck() async {
    try {
      final driveService = GoogleDriveBackupService.instance;
      await driveService.initialize();
      await driveService.backupIfDue();
    } catch (error) {
      debugPrint('Scheduled Google Drive backup failed (${error.runtimeType})');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_startupChecked) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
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
                  onPressed: () => context.read<LedgerProvider>().refresh(),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: Column(
        children: [
          ListenableBuilder(
            listenable: GoogleDriveBackupService.instance,
            builder: (context, _) {
              if (!GoogleDriveBackupService
                  .instance
                  .isAutomaticBackupInProgress) {
                return const SizedBox.shrink();
              }
              return Material(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: SafeArea(
                  bottom: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const LinearProgressIndicator(minHeight: 3),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.cloud_upload_outlined, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Automatic Google Drive backup in progress…',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          Expanded(
            child: IndexedStack(index: _index, children: _screens),
          ),
        ],
      ),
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
