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

  test('only the latest Drive backup is kept', () {
    expect(maxGoogleDriveBackups, 1);
  });

  test('backup file name embeds a sortable timestamp', () {
    expect(
      googleDriveBackupFileName(DateTime(2026, 12, 19, 22, 38, 5)),
      'batchledger_backup_20261219_223805.db',
    );
  });
}
