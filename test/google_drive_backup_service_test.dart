import 'package:batch_ledger/services/drive_backup_scheduler.dart';
import 'package:batch_ledger/services/google_drive_backup_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isGoogleDriveBackupDue', () {
    test('first backup is always due', () {
      expect(
        isGoogleDriveBackupDue(null, DateTime(2026, 12, 19, 22, 38)),
        isTrue,
      );
    });

    test('backup later the same day is not due', () {
      expect(
        isGoogleDriveBackupDue(
          DateTime(2026, 12, 19, 0, 1),
          DateTime(2026, 12, 19, 23, 59),
        ),
        isFalse,
      );
    });

    test('backup on the next calendar day is due', () {
      expect(
        isGoogleDriveBackupDue(
          DateTime(2026, 12, 19, 23, 59),
          DateTime(2026, 12, 20, 0, 1),
        ),
        isTrue,
      );
    });
  });

  group('nextMidnight', () {
    test('is the coming midnight later the same day', () {
      expect(
        nextMidnight(DateTime(2026, 12, 20, 15, 30)),
        DateTime(2026, 12, 21),
      );
    });

    test('just after midnight means the following midnight', () {
      expect(
        nextMidnight(DateTime(2026, 12, 20, 0, 1)),
        DateTime(2026, 12, 21),
      );
    });

    test('rolls over month and year ends', () {
      expect(
        nextMidnight(DateTime(2026, 12, 31, 23, 59)),
        DateTime(2027, 1, 1),
      );
    });

    test('delay until midnight is positive and under a day', () {
      final delay = delayUntilNextMidnight(DateTime(2026, 12, 20, 23, 0));
      expect(delay, const Duration(hours: 1));
    });

    test('exact midnight alarm requires Android exact-alarm permission', () {
      expect(shouldUseExactMidnightAlarm(true), isTrue);
      expect(shouldUseExactMidnightAlarm(false), isFalse);
    });
  });

  group('shouldAutoRestoreDriveBackup', () {
    test('fresh installation with a Drive backup restores automatically', () {
      expect(
        shouldAutoRestoreDriveBackup(hasLocalData: false, backupCount: 1),
        isTrue,
      );
    });

    test('existing local data is never overwritten automatically', () {
      expect(
        shouldAutoRestoreDriveBackup(hasLocalData: true, backupCount: 1),
        isFalse,
      );
    });

    test('no Drive backup means nothing to restore', () {
      expect(
        shouldAutoRestoreDriveBackup(hasLocalData: false, backupCount: 0),
        isFalse,
      );
    });
  });

  test('only the latest Drive backup is kept', () {
    expect(maxGoogleDriveBackups, 1);
  });

  test('backup file name embeds a sortable timestamp', () {
    expect(
      googleDriveBackupFileName(DateTime(2026, 12, 19, 22, 38, 5)),
      'batchledger_backup_20261219_223805.db',
    );
  });

  test('only exact BatchLedger backup names are eligible', () {
    expect(
      isGoogleDriveBackupFileName('batchledger_backup_20261219_223805.db'),
      isTrue,
    );
    expect(isGoogleDriveBackupFileName('batchledger_backup_evil.db'), isFalse);
    expect(
      isGoogleDriveBackupFileName('xbatchledger_backup_20261219_223805.db'),
      isFalse,
    );
    expect(
      isGoogleDriveBackupFileName('batchledger_backup_20261219_223805.db.exe'),
      isFalse,
    );
  });
}
