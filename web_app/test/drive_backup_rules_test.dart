import 'package:batch_ledger_web/services/drive_backup_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('backup naming matches the Android app', () {
    test('file name format', () {
      expect(
        googleDriveBackupFileName(DateTime(2027, 1, 1, 12, 30, 45)),
        'batchledger_backup_20270101_123045.db',
      );
      expect(
        isGoogleDriveBackupFileName('batchledger_backup_20270101_123045.db'),
        isTrue,
      );
      expect(isGoogleDriveBackupFileName('something_else.db'), isFalse);
    });

    test('folder name and retention', () {
      expect(googleDriveBackupFolderName, 'BatchLedger Backups');
      expect(maxGoogleDriveBackups, 1);
    });
  });

  group('auto-restore on fresh install', () {
    test('restores only when empty and a backup exists', () {
      expect(
        shouldAutoRestoreDriveBackup(hasLocalData: false, backupCount: 1),
        isTrue,
      );
      expect(
        shouldAutoRestoreDriveBackup(hasLocalData: true, backupCount: 1),
        isFalse,
      );
      expect(
        shouldAutoRestoreDriveBackup(hasLocalData: false, backupCount: 0),
        isFalse,
      );
    });
  });

  group('data-safety guard', () {
    BackupGuardDecision decide({
      bool hasLocalData = true,
      int existingBackupCount = 1,
      bool hasBackedUpFromThisBrowser = true,
      bool restorePending = false,
      bool confirmedReplace = false,
      bool automatic = false,
    }) => decideBackupGuard(
      hasLocalData: hasLocalData,
      existingBackupCount: existingBackupCount,
      hasBackedUpFromThisBrowser: hasBackedUpFromThisBrowser,
      restorePending: restorePending,
      confirmedReplace: confirmedReplace,
      automatic: automatic,
    );

    test(
      'empty local data never replaces an existing backup automatically',
      () {
        expect(
          decide(hasLocalData: false, automatic: true),
          BackupGuardDecision.blockAutomatic,
        );
      },
    );

    test('empty local data needs explicit confirmation manually', () {
      expect(
        decide(hasLocalData: false),
        BackupGuardDecision.needsReplaceConfirmation,
      );
      expect(
        decide(hasLocalData: false, confirmedReplace: true),
        BackupGuardDecision.allow,
      );
    });

    test('empty local data with no existing backup is skipped', () {
      expect(
        decide(hasLocalData: false, existingBackupCount: 0),
        BackupGuardDecision.blockNoData,
      );
    });

    test('first upload from a new browser cannot silently replace the '
        'Android backup', () {
      expect(
        decide(hasBackedUpFromThisBrowser: false, automatic: true),
        BackupGuardDecision.blockAutomatic,
      );
      expect(
        decide(hasBackedUpFromThisBrowser: false),
        BackupGuardDecision.needsReplaceConfirmation,
      );
      expect(
        decide(hasBackedUpFromThisBrowser: false, confirmedReplace: true),
        BackupGuardDecision.allow,
      );
    });

    test('restore-pending blocks automatic backup', () {
      expect(
        decide(restorePending: true, automatic: true),
        BackupGuardDecision.blockAutomatic,
      );
      expect(
        decide(restorePending: true),
        BackupGuardDecision.needsReplaceConfirmation,
      );
    });

    test('normal backup after a previous backup is allowed', () {
      expect(decide(automatic: true), BackupGuardDecision.allow);
      expect(decide(), BackupGuardDecision.allow);
    });

    test('first ever backup with no existing Drive backup is allowed', () {
      expect(
        decide(
          existingBackupCount: 0,
          hasBackedUpFromThisBrowser: false,
          automatic: true,
        ),
        BackupGuardDecision.allow,
      );
    });
  });

  group('mergeLatestDriveBackup', () {
    final older = GoogleDriveBackupFile(
      id: 'old',
      name: 'batchledger_backup_20261231_120000.db',
      size: 100,
      modified: DateTime(2026, 12, 31),
    );
    final newer = GoogleDriveBackupFile(
      id: 'new',
      name: 'batchledger_backup_20270101_120000.db',
      size: 100,
      modified: DateTime(2027, 1, 1),
    );

    test('just-uploaded backup shows immediately', () {
      expect(mergeLatestDriveBackup([older], newer), [newer, older]);
    });

    test('already listed backup is not duplicated', () {
      expect(mergeLatestDriveBackup([newer, older], newer), [newer, older]);
    });

    test('null latest leaves the list unchanged', () {
      expect(mergeLatestDriveBackup([older], null), [older]);
    });
  });
}
