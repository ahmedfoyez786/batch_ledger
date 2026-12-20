import 'dart:io';

import 'package:flutter/foundation.dart';

import 'local_backup_service.dart';

/// Schedules automatic local backups.
///
/// Runs a midnight check on app open: if it's past midnight since the last
/// backup and data changed, a new local backup is created in the user's
/// chosen folder.
class LocalBackupScheduler {
  LocalBackupScheduler._();

  static final LocalBackupScheduler instance = LocalBackupScheduler._();

  bool _initialized = false;

  bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> initialize() async {
    if (!isSupported || _initialized) return;
    _initialized = true;
  }

  /// Called after the ledger loads on app open. Runs the midnight backup
  /// check if automatic backup is enabled.
  Future<void> onAppOpened() async {
    if (!isSupported) return;
    final service = LocalBackupService.instance;
    await service.initialize();
    try {
      await service.backupIfDue();
    } catch (error) {
      debugPrint('Scheduled local backup failed (${error.runtimeType})');
    }
  }
}
