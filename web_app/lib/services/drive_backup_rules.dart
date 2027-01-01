import 'package:intl/intl.dart';

/// Pure rules for Google Drive backup, shared by the service and tests.
///
/// These mirror the Android app exactly: same folder name, same backup
/// file naming, same `appProperties` markers, latest 1 backup kept. That
/// is what lets a backup created by the Android app be found and restored
/// by this web version (same Google Cloud project, `drive.file` scope).

/// Folder created in the tutor's My Drive for BatchLedger backups.
const String googleDriveBackupFolderName = 'BatchLedger Backups';

/// Only the latest backup is kept: each successful backup replaces the
/// previous one, so exactly one backup file exists in Drive.
const int maxGoogleDriveBackups = 1;

/// Timestamped backup file name used in Google Drive.
String googleDriveBackupFileName(DateTime now) {
  final stamp = DateFormat('yyyyMMdd_HHmmss').format(now);
  return 'batchledger_backup_$stamp.db';
}

final RegExp _googleDriveBackupNamePattern = RegExp(
  r'^batchledger_backup_\d{8}_\d{6}\.db$',
);

/// Only files created by BatchLedger's backup flow are eligible for
/// listing, restore, or retention deletion.
bool isGoogleDriveBackupFileName(String name) =>
    _googleDriveBackupNamePattern.hasMatch(name);

/// A backup file stored in Google Drive.
class GoogleDriveBackupFile {
  const GoogleDriveBackupFile({
    required this.id,
    required this.name,
    required this.size,
    required this.modified,
  });

  final String id;
  final String name;
  final int size;
  final DateTime modified;
}

/// Returns [files] with [latest] shown first when it is not already listed,
/// so a just-finished backup appears in Settings immediately.
List<GoogleDriveBackupFile> mergeLatestDriveBackup(
  List<GoogleDriveBackupFile> files,
  GoogleDriveBackupFile? latest,
) {
  if (latest == null) return files;
  final alreadyListed = files.any(
    (file) =>
        (latest.id.isNotEmpty && file.id == latest.id) ||
        file.name == latest.name,
  );
  if (alreadyListed) return files;
  return <GoogleDriveBackupFile>[latest, ...files];
}

/// Whether connecting Drive should automatically restore the latest
/// backup: only on a fresh installation (no local ledger data yet) when a
/// backup exists in Drive. Existing local data is never overwritten
/// automatically; the tutor can still restore manually from Settings.
bool shouldAutoRestoreDriveBackup({
  required bool hasLocalData,
  required int backupCount,
}) => !hasLocalData && backupCount > 0;

/// Data-safety decision before any upload may replace the Drive backup.
enum BackupGuardDecision {
  /// Safe to upload.
  allow,

  /// Nothing to back up and no existing backup to protect.
  blockNoData,

  /// Automatic backup must not run: it could replace a real backup with
  /// empty, unrestored, or never-yet-backed-up local data.
  blockAutomatic,

  /// A person must explicitly confirm replacing the existing backup.
  needsReplaceConfirmation,
}

/// The guard that stops a fresh or test web install from overwriting the
/// tutor's real latest Drive backup.
///
/// - Empty local data never uploads automatically, and manually only
///   after explicit confirmation when a backup already exists.
/// - If an existing backup could not be auto-restored on connect
///   ([restorePending]), automatic backup stays blocked until the tutor
///   restores it or explicitly confirms replacing it.
/// - If this browser has never completed a backup or restore
///   ([hasBackedUpFromThisBrowser] is false) but a backup already exists
///   in Drive (for example the Android app's backup), the first upload
///   from here needs explicit confirmation; automatic backup is blocked.
BackupGuardDecision decideBackupGuard({
  required bool hasLocalData,
  required int existingBackupCount,
  required bool hasBackedUpFromThisBrowser,
  required bool restorePending,
  required bool confirmedReplace,
  required bool automatic,
}) {
  if (confirmedReplace) return BackupGuardDecision.allow;
  if (!hasLocalData) {
    if (existingBackupCount == 0) return BackupGuardDecision.blockNoData;
    return automatic
        ? BackupGuardDecision.blockAutomatic
        : BackupGuardDecision.needsReplaceConfirmation;
  }
  if (restorePending ||
      (!hasBackedUpFromThisBrowser && existingBackupCount > 0)) {
    return automatic
        ? BackupGuardDecision.blockAutomatic
        : BackupGuardDecision.needsReplaceConfirmation;
  }
  return BackupGuardDecision.allow;
}
