import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../database/db_helper.dart';
import 'backup_storage.dart';

/// Settings keys for local folder backups.
const String _localFolderKey = 'local_backup_folder';
const String _localFolderNameKey = 'local_backup_folder_name';
const String _localAutoBackupKey = 'local_auto_backup';
const String _localLastBackupKey = 'local_last_backup_at';
const String _localChangeTokenKey = 'local_change_token';

/// Maximum number of local backup files to keep.
const int _maxLocalBackups = 5;

final RegExp _localBackupNamePattern = RegExp(
  r'^batchledger_backup_\d{8}_\d{6}\.db$',
);

/// Result of a local backup attempt.
class LocalBackupResult {
  const LocalBackupResult(
    this.status, {
    this.message,
    this.fileName,
    this.bytes,
  });

  final LocalBackupStatus status;
  final String? message;
  final String? fileName;
  final int? bytes;

  bool get success => status == LocalBackupStatus.backedUp;
}

enum LocalBackupStatus { backedUp, skipped, notConfigured, failed }

/// A problem that can be shown directly to the tutor.
class LocalBackupException implements Exception {
  const LocalBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Manages automatic and manual backups to a folder the tutor chooses.
///
/// The folder is picked with the system folder picker. On Android that folder
/// may be anywhere the system allows — internal storage, an SD card, or a
/// cloud folder such as Google Drive, OneDrive or Dropbox. Files are written
/// through the Storage Access Framework, so cloud providers upload them on
/// their own; no account setup or OAuth is needed inside BatchLedger.
///
/// A timestamped `.db` copy is written once a day at midnight, but only if the
/// ledger data changed since the last backup. Only the latest
/// [_maxLocalBackups] files are kept.
class LocalBackupService extends ChangeNotifier {
  LocalBackupService._();

  static final LocalBackupService instance = LocalBackupService._();

  final DbHelper _db = DbHelper.instance;

  String? _folderLocation;
  String? _folderName;
  bool _autoBackupEnabled = false;
  DateTime? _lastBackupAt;
  String? _changeTokenAtLastBackup;
  bool _loaded = false;

  /// Where backups are written: a SAF tree URI on Android, a path on iOS.
  String? get folderLocation => _folderLocation;

  /// Display name of the chosen folder, for the settings screen.
  String? get folderName => _folderName;

  /// Whether a backup folder has been chosen.
  bool get isConfigured =>
      _folderLocation != null && _folderLocation!.trim().isNotEmpty;

  /// Whether automatic daily backup is enabled.
  bool get autoBackupEnabled => _autoBackupEnabled;

  /// Time of the last successful local backup, if any.
  DateTime? get lastBackupAt => _lastBackupAt;

  /// Whether local backup is supported on this platform (mobile only).
  bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Whether backups live in the app's own folder instead of a folder the
  /// tutor picks. True on iOS, where the system gives apps no writable folder
  /// outside their own sandbox.
  bool get usesAppFolder => !kIsWeb && Platform.isIOS;

  /// Loads saved settings from the database.
  Future<void> initialize() async {
    if (_loaded) return;
    _folderLocation = _nullIfBlank(await _db.getSetting(_localFolderKey));
    _folderName =
        _nullIfBlank(await _db.getSetting(_localFolderNameKey)) ??
        _fallbackFolderName(_folderLocation);
    _autoBackupEnabled = (await _db.getSetting(_localAutoBackupKey)) == '1';
    final last = await _db.getSetting(_localLastBackupKey);
    _lastBackupAt = DateTime.tryParse(last ?? '')?.toLocal();
    _changeTokenAtLastBackup = _nullIfBlank(
      await _db.getSetting(_localChangeTokenKey),
    );
    _loaded = true;
    notifyListeners();
  }

  /// Lets the tutor pick the backup folder with the system folder picker.
  ///
  /// Returns false when the picker was cancelled.
  Future<bool> chooseFolder() async {
    await initialize();
    if (!isSupportedPlatform) {
      throw const LocalBackupException(
        'Local folder backup is available on Android and iOS only.',
      );
    }

    final folder = await BackupStorage.pickFolder();
    if (folder == null) return false;

    _folderLocation = folder.location;
    _folderName = folder.name;
    await _db.setSetting(_localFolderKey, folder.location);
    await _db.setSetting(_localFolderNameKey, folder.name);
    notifyListeners();
    return true;
  }

  /// Clears the chosen backup folder and turns automatic backup off.
  Future<void> clearFolder() async {
    _folderLocation = null;
    _folderName = null;
    _autoBackupEnabled = false;
    await _db.setSetting(_localFolderKey, '');
    await _db.setSetting(_localFolderNameKey, '');
    await _db.setSetting(_localAutoBackupKey, '0');
    notifyListeners();
  }

  Future<void> setAutoBackupEnabled(bool enabled) async {
    _autoBackupEnabled = enabled;
    await _db.setSetting(_localAutoBackupKey, enabled ? '1' : '0');
    notifyListeners();
  }

  /// Whether a backup is due: past midnight since last backup, and data changed.
  bool _isBackupDue() {
    if (!_autoBackupEnabled) return false;
    final last = _lastBackupAt;
    if (last == null) return true;
    final now = DateTime.now();
    final lastMidnight = DateTime(last.year, last.month, last.day);
    final nowMidnight = DateTime(now.year, now.month, now.day);
    return nowMidnight.isAfter(lastMidnight);
  }

  /// Whether the ledger data has changed since the last successful backup.
  Future<bool> _dataChangedSinceLastBackup() async {
    final token = await _db.getChangeToken();
    return token != _changeTokenAtLastBackup;
  }

  /// Lists `.db` backup files in the chosen folder, newest first.
  Future<List<BackupFile>> listLocalBackups() async {
    await initialize();
    final location = _folderLocation;
    if (location == null || location.trim().isEmpty) {
      return const <BackupFile>[];
    }

    List<BackupFile> files;
    try {
      files = await BackupStorage.list(location);
    } catch (error) {
      debugPrint('Could not list local backups (${error.runtimeType})');
      return const <BackupFile>[];
    }

    final backups =
        files
            .where((file) => _localBackupNamePattern.hasMatch(file.name))
            .toList()
          ..sort((a, b) {
            final byTime = b.modified.compareTo(a.modified);
            if (byTime != 0) return byTime;
            // Names embed the timestamp, so they break ties when a provider does
            // not report a modification time.
            return b.name.compareTo(a.name);
          });
    return backups;
  }

  /// Performs a manual backup to the chosen folder.
  Future<LocalBackupResult> backupNow() async {
    return _performBackup();
  }

  /// Runs the scheduled midnight backup if due.
  ///
  /// Safe to call from app startup. Does nothing if auto backup is off,
  /// no folder is chosen, or it's not yet midnight / data hasn't changed.
  Future<LocalBackupResult> backupIfDue() async {
    await initialize();
    if (!isConfigured) {
      return const LocalBackupResult(
        LocalBackupStatus.notConfigured,
        message: 'No backup folder chosen.',
      );
    }
    if (!_isBackupDue()) {
      return const LocalBackupResult(
        LocalBackupStatus.skipped,
        message: 'Not yet due for a daily backup.',
      );
    }
    if (!await _dataChangedSinceLastBackup()) {
      return const LocalBackupResult(
        LocalBackupStatus.skipped,
        message: 'No data changed since last backup.',
      );
    }
    return _performBackup();
  }

  Future<LocalBackupResult> _performBackup() async {
    await initialize();
    final location = _folderLocation;
    if (location == null || location.trim().isEmpty) {
      return const LocalBackupResult(
        LocalBackupStatus.notConfigured,
        message: 'No backup folder chosen.',
      );
    }
    if (!await _db.hasData()) {
      return const LocalBackupResult(
        LocalBackupStatus.skipped,
        message: 'There is no ledger data to back up yet.',
      );
    }

    File? tempFile;
    try {
      // Create a temporary copy in the cache directory first, then hand its
      // bytes to the chosen folder, so a partial file is never left behind.
      final backupFile = await _db.createBackupFile();
      tempFile = backupFile;
      final bytes = await backupFile.readAsBytes();

      final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final name = 'batchledger_backup_$stamp.db';
      final saved = await BackupStorage.write(location, name, bytes);

      final now = DateTime.now();
      final token = await _db.getChangeToken();
      _lastBackupAt = now;
      _changeTokenAtLastBackup = token;
      await _db.setSetting(_localLastBackupKey, now.toUtc().toIso8601String());
      await _db.setSetting(_localChangeTokenKey, token);
      notifyListeners();

      // Enforce retention: keep only the latest _maxLocalBackups files.
      try {
        await _enforceRetention();
      } catch (error) {
        debugPrint('Local backup retention failed (${error.runtimeType})');
      }

      return LocalBackupResult(
        LocalBackupStatus.backedUp,
        message: 'Local backup saved.',
        fileName: saved.name,
        bytes: saved.size,
      );
    } catch (error) {
      debugPrint('Local backup failed (${error.runtimeType})');
      return LocalBackupResult(
        LocalBackupStatus.failed,
        message: error.toString(),
      );
    } finally {
      if (tempFile != null) {
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  /// Deletes old local backup files, keeping only the latest [_maxLocalBackups].
  Future<void> _enforceRetention() async {
    final backups = await listLocalBackups();
    if (backups.length <= _maxLocalBackups) return;

    for (final file in backups.skip(_maxLocalBackups)) {
      try {
        await BackupStorage.delete(file);
      } catch (error) {
        debugPrint('Could not delete old local backup (${error.runtimeType})');
      }
    }
    notifyListeners();
  }

  static String? _fallbackFolderName(String? location) {
    final value = _nullIfBlank(location);
    if (value == null) return null;
    if (value.startsWith('content://')) {
      final decoded = Uri.decodeFull(value);
      final segment = decoded.split('/').last;
      return segment.split(':').last;
    }
    return p.basename(value);
  }

  static String? _nullIfBlank(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}
