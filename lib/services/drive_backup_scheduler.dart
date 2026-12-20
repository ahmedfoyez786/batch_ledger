import 'dart:io';

import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'google_drive_backup_service.dart';

/// Task name reported to the WorkManager callback for the midnight backup.
const String driveBackupTaskName = 'batchledger-drive-midnight-backup';

/// Stable Android AlarmManager ID for the midnight backup alarm.
const int driveBackupAlarmId = 1200;

const MethodChannel _exactAlarmChannel = MethodChannel(
  'batchledger/exact_alarm',
);

/// The next local midnight strictly after [now].
DateTime nextMidnight(DateTime now) =>
    DateTime(now.year, now.month, now.day + 1);

/// How long from [now] until the next local midnight.
Duration delayUntilNextMidnight(DateTime now) =>
    nextMidnight(now).difference(now);

/// Whether the midnight alarm can be scheduled exactly.
///
/// Android 14+ denies exact-alarm permission by default for most apps. When
/// it is not granted, BatchLedger still schedules an allow-while-idle alarm
/// and a WorkManager fallback, but Android may delay those past midnight.
bool shouldUseExactMidnightAlarm(bool canScheduleExactAlarms) =>
    canScheduleExactAlarms;

String _uniqueNameFor(DateTime midnight) {
  final month = midnight.month.toString().padLeft(2, '0');
  final day = midnight.day.toString().padLeft(2, '0');
  return '$driveBackupTaskName-${midnight.year}-$month-$day';
}

/// Schedules the Google Drive backup for 12 AM every day, even when the
/// app is closed.
///
/// Two Android mechanisms are armed for the same midnight:
///
/// 1. AlarmManager, exact when the user has granted exact-alarm permission.
///    This is the mechanism that can wake the phone at 12:00 AM.
/// 2. WorkManager as a fallback/retry path if the alarm callback cannot
///    complete, the phone was off/offline, or exact alarms are not allowed.
///
/// Opening the app also runs the due-check immediately as a final fallback.
/// If that fallback uploads a backup, the UI shows a progress bar while it
/// is happening.
class DriveBackupScheduler {
  DriveBackupScheduler._();

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  /// Initializes AlarmManager/WorkManager and makes sure tonight's midnight
  /// backup is scheduled. Safe to call on every app start.
  static Future<void> initializeAndSchedule() async {
    if (!_supported) return;
    await AndroidAlarmManager.initialize();
    await Workmanager().initialize(callbackDispatcher);
    await scheduleNextMidnight();
  }

  /// Whether Android currently allows BatchLedger to schedule exact alarms.
  static Future<bool> canScheduleExactAlarms() async {
    if (!_supported) return false;
    try {
      return await _exactAlarmChannel.invokeMethod<bool>(
            'canScheduleExactAlarms',
          ) ??
          false;
    } catch (error) {
      debugPrint(
        'Could not check exact alarm permission (${error.runtimeType})',
      );
      return false;
    }
  }

  /// Opens Android's exact-alarm permission screen for BatchLedger.
  static Future<void> openExactAlarmSettings() async {
    if (!_supported) return;
    await _exactAlarmChannel.invokeMethod<void>('openExactAlarmSettings');
  }

  /// Schedules the next local-midnight backup alarm and WorkManager fallback.
  static Future<void> scheduleNextMidnight() async {
    if (!_supported) return;
    final now = DateTime.now();
    final midnight = nextMidnight(now);
    final exact = shouldUseExactMidnightAlarm(await canScheduleExactAlarms());

    try {
      await AndroidAlarmManager.initialize();
      final scheduled = await AndroidAlarmManager.oneShotAt(
        midnight,
        driveBackupAlarmId,
        midnightDriveBackupAlarmCallback,
        exact: exact,
        allowWhileIdle: true,
        wakeup: true,
        rescheduleOnReboot: true,
      );
      debugPrint(
        'Midnight Drive alarm scheduled: $scheduled '
        '(${exact ? 'exact' : 'inexact'})',
      );
    } catch (error) {
      debugPrint(
        'Could not schedule midnight Drive alarm (${error.runtimeType})',
      );
    }

    await Workmanager().registerOneOffTask(
      _uniqueNameFor(midnight),
      driveBackupTaskName,
      initialDelay: midnight.difference(now),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.replace,
      backoffPolicy: BackoffPolicy.exponential,
      backoffPolicyDelay: const Duration(minutes: 30),
      expedited: true,
      outOfQuotaPolicy: OutOfQuotaPolicy.runAsNonExpeditedWorkRequest,
    );
  }
}

Future<void> _runMidnightBackup(String source) async {
  WidgetsFlutterBinding.ensureInitialized();

  // Schedule tomorrow night first, so the daily chain survives even if
  // tonight's backup fails.
  try {
    await DriveBackupScheduler.scheduleNextMidnight();
  } catch (error) {
    debugPrint('Could not schedule next Drive backup (${error.runtimeType})');
  }

  final service = GoogleDriveBackupService.instance;
  await service.initialize();
  final result = await service.backupIfDue();
  debugPrint('Midnight Drive backup ($source) finished: ${result.status}');
  if (result.status == GoogleDriveBackupStatus.failed) {
    throw StateError('Midnight Drive backup failed');
  }
}

/// AlarmManager entry point invoked at midnight, even if the app is closed.
///
/// Must be a top-level function so the background isolate can find it.
@pragma('vm:entry-point')
Future<void> midnightDriveBackupAlarmCallback() async {
  try {
    await _runMidnightBackup('alarm');
  } catch (error) {
    debugPrint('Midnight Drive alarm backup failed (${error.runtimeType})');
  }
}

/// WorkManager entry point used as the midnight fallback/retry path.
///
/// Must be a top-level function so the background isolate can find it.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    if (taskName != driveBackupTaskName) return true;
    try {
      await _runMidnightBackup('workmanager');
      return true;
    } catch (error) {
      debugPrint(
        'Midnight Drive WorkManager backup failed (${error.runtimeType})',
      );
      return false;
    }
  });
}
