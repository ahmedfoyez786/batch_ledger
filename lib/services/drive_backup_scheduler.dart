import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'google_drive_backup_service.dart';

/// Task name reported to the background callback for the midnight backup.
const String driveBackupTaskName = 'batchledger-drive-midnight-backup';

/// The next local midnight strictly after [now].
DateTime nextMidnight(DateTime now) =>
    DateTime(now.year, now.month, now.day + 1);

/// How long from [now] until the next local midnight.
Duration delayUntilNextMidnight(DateTime now) =>
    nextMidnight(now).difference(now);

String _uniqueNameFor(DateTime midnight) {
  final month = midnight.month.toString().padLeft(2, '0');
  final day = midnight.day.toString().padLeft(2, '0');
  return '$driveBackupTaskName-${midnight.year}-$month-$day';
}

/// Schedules the Google Drive backup for 12 AM every day, even when the
/// app is closed (Android WorkManager).
///
/// Each night's run schedules the following night, so the chain continues
/// without the app being opened. Opening the app also re-checks the
/// schedule and runs the usual due-check as a fallback, in case Android
/// delayed the background run (battery saving, device off, no network).
///
/// Android does not guarantee the exact minute: WorkManager runs the task
/// at or shortly after midnight when the device allows it. If the phone is
/// off or offline at midnight, the backup runs as soon as possible after.
class DriveBackupScheduler {
  DriveBackupScheduler._();

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  /// Initializes WorkManager and makes sure tonight's midnight backup is
  /// scheduled. Safe to call on every app start.
  static Future<void> initializeAndSchedule() async {
    if (!_supported) return;
    await Workmanager().initialize(callbackDispatcher);
    await scheduleNextMidnight();
  }

  /// Schedules a one-off backup for the next local midnight.
  ///
  /// The unique name contains the date, so scheduling tomorrow's run from
  /// inside tonight's run never disturbs the run in progress.
  static Future<void> scheduleNextMidnight() async {
    if (!_supported) return;
    final now = DateTime.now();
    final midnight = nextMidnight(now);
    await Workmanager().registerOneOffTask(
      _uniqueNameFor(midnight),
      driveBackupTaskName,
      initialDelay: midnight.difference(now),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.keep,
      backoffPolicy: BackoffPolicy.exponential,
      backoffPolicyDelay: const Duration(minutes: 30),
    );
  }
}

/// Background entry point invoked by Android WorkManager at midnight.
///
/// Must be a top-level function so the background isolate can find it.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    if (taskName != driveBackupTaskName) return true;
    WidgetsFlutterBinding.ensureInitialized();

    // Schedule tomorrow night first, so the daily chain survives even if
    // tonight's backup fails.
    try {
      await DriveBackupScheduler.scheduleNextMidnight();
    } catch (error) {
      debugPrint('Could not schedule next Drive backup (${error.runtimeType})');
    }

    try {
      final service = GoogleDriveBackupService.instance;
      await service.initialize();
      final result = await service.backupIfDue();
      debugPrint('Midnight Drive backup finished: ${result.status}');
      // A failed backup asks WorkManager to retry with backoff. Skipped
      // (no change / not due) and not-connected are finished for tonight.
      return result.status != GoogleDriveBackupStatus.failed;
    } catch (error) {
      debugPrint('Midnight Drive backup failed (${error.runtimeType})');
      return false;
    }
  });
}
