import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

import 'google_drive_backup_service.dart';

const String _backupTask = 'batchledger-drive-backup';
const String _backupUniqueName = 'com.batchledger.batch_ledger.drivebackup';

/// Entry point used by Android WorkManager and iOS BGTaskScheduler.
///
/// Android's credential picker needs an Activity, so a background run often
/// cannot refresh the Google token. In that case the attempt is treated as
/// "not connected" and the next app-open check handles it. Data is never lost;
/// the local database remains untouched.
@pragma('vm:entry-point')
void backupCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != _backupTask) return true;
    final result = await GoogleDriveBackupService.instance.uploadBackup(
      automatic: true,
    );
    debugPrint(
      'Background Drive backup: ${result.status.name}'
      '${result.message == null ? '' : ' (${result.message})'}',
    );
    // Only retry real failures. Missing sign-in access will not improve until
    // the user opens the app again.
    return result.status != BackupStatus.failed;
  });
}

/// Registers the daily background task and runs the app-open safety check.
class BackupScheduler {
  BackupScheduler._();

  static final BackupScheduler instance = BackupScheduler._();

  bool _initialized = false;

  bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> initialize() async {
    if (!isSupported || _initialized) return;
    _initialized = true;
    try {
      await Workmanager().initialize(backupCallbackDispatcher);
    } catch (error) {
      _initialized = false;
      debugPrint('WorkManager could not be initialized: $error');
    }
  }

  /// Adds or removes the periodic task to match the saved preference.
  Future<void> syncSchedule() async {
    if (!isSupported) return;
    final service = GoogleDriveBackupService.instance;
    await service.initialize();

    try {
      if (!service.autoBackupEnabled || !service.isConfigured) {
        await Workmanager().cancelByUniqueName(_backupUniqueName);
        return;
      }
      if (!_initialized) await initialize();
      if (!_initialized) return;

      await Workmanager().registerPeriodicTask(
        _backupUniqueName,
        _backupTask,
        frequency: const Duration(hours: 24),
        initialDelay: const Duration(hours: 1),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        backoffPolicy: BackoffPolicy.exponential,
        backoffPolicyDelay: const Duration(minutes: 30),
      );
    } catch (error) {
      debugPrint('Could not schedule the Drive backup task: $error');
    }
  }

  /// Called after the ledger has loaded. Uploads at most once per 20 hours.
  Future<void> onAppOpened() async {
    final service = GoogleDriveBackupService.instance;
    try {
      await service.initialize();
      if (!service.isConfigured || !service.autoBackupEnabled) return;
      final result = await service.uploadBackup(automatic: true);
      debugPrint(
        'App-open Drive backup: ${result.status.name}'
        '${result.message == null ? '' : ' (${result.message})'}',
      );
    } catch (error) {
      debugPrint('App-open Drive backup failed: $error');
    } finally {
      await syncSchedule();
    }
  }
}
