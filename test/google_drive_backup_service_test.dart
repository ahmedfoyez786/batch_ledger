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

  group('mergeLatestDriveBackup', () {
    final oldFile = GoogleDriveBackupFile(
      id: 'old-id',
      name: 'batchledger_backup_20261221_115500.db',
      size: 100,
      modified: DateTime(2026, 12, 21, 11, 55),
    );
    final newFile = GoogleDriveBackupFile(
      id: 'new-id',
      name: 'batchledger_backup_20261222_010000.db',
      size: 110,
      modified: DateTime(2026, 12, 22, 1),
    );

    test('just-finished backup appears before Drive lists it', () {
      final merged = mergeLatestDriveBackup([oldFile], newFile);
      expect(merged.map((file) => file.id), ['new-id', 'old-id']);
    });

    test('already listed backup is not duplicated', () {
      final merged = mergeLatestDriveBackup([newFile], newFile);
      expect(merged, [newFile]);
    });

    test('same name is not duplicated even without an id', () {
      final merged = mergeLatestDriveBackup(
        [newFile],
        GoogleDriveBackupFile(
          id: '',
          name: newFile.name,
          size: newFile.size,
          modified: newFile.modified,
        ),
      );
      expect(merged, [newFile]);
    });

    test('no latest backup leaves the list unchanged', () {
      expect(mergeLatestDriveBackup([oldFile], null), [oldFile]);
    });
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
