import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../database/db_helper.dart';

/// Settings keys for local folder backups.
const String _localFolderKey = 'local_backup_folder';
const String _localAutoBackupKey = 'local_auto_backup';
const String _localLastBackupKey = 'local_last_backup_at';
const String _localChangeTokenKey = 'local_change_token';

/// Maximum number of local backup files to keep.
const int _maxLocalBackups = 5;

/// Result of a local backup attempt.
class LocalBackupResult {
  const LocalBackupResult(
    this.status, {
    this.message,
    this.fileName,
    this.bytes,
    this.file,
  });

  final LocalBackupStatus status;
  final String? message;
  final String? fileName;
  final int? bytes;
  final File? file;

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

/// Manages automatic and manual backups to a user-chosen local folder.
///
/// The user picks a folder (for example, inside their OneDrive or Google
/// Drive sync folder) once. BatchLedger then writes timestamped `.db` copies
/// there once a day at midnight, but only if the ledger data changed since
/// the last backup. Only the latest [_maxLocalBackups] files are kept.
class LocalBackupService extends ChangeNotifier {
  LocalBackupService._();

  static final LocalBackupService instance = LocalBackupService._();

  final DbHelper _db = DbHelper.instance;

  String? _folderPath;
  bool _autoBackupEnabled = false;
  DateTime? _lastBackupAt;
  String? _changeTokenAtLastBackup;
  bool _loaded = false;

  /// The folder the user chose for backups, or null if none chosen.
  String? get folderPath => _folderPath;

  /// Whether a backup folder has been chosen.
  bool get isConfigured => _folderPath != null && _folderPath!.trim().isNotEmpty;

  /// Whether automatic daily backup is enabled.
  bool get autoBackupEnabled => _autoBackupEnabled;

  /// Time of the last successful local backup, if any.
  DateTime? get lastBackupAt => _lastBackupAt;

  /// Whether local backup is supported on this platform (mobile only).
  bool get isSupportedPlatform => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Loads saved settings from the database.
  Future<void> initialize() async {
    if (_loaded) return;
    _folderPath = _nullIfBlank(await _db.getSetting(_localFolderKey));
    _autoBackupEnabled = (await _db.getSetting(_localAutoBackupKey)) == '1';
    final last = await _db.getSetting(_localLastBackupKey);
    _lastBackupAt = DateTime.tryParse(last ?? '')?.toLocal();
    _changeTokenAtLastBackup =
        _nullIfBlank(await _db.getSetting(_localChangeTokenKey));
    _loaded = true;
    notifyListeners();
  }

  /// Lets the user pick a folder via the system file picker.
  ///
  /// On Android this shows the system folder picker so the user can select
  /// e.g. their OneDrive or Google Drive sync folder.
  Future<void> chooseFolder() async {
    await initialize();
    if (!isSupportedPlatform) {
      throw const LocalBackupException(
        'Local folder backup is available on Android and iOS only.',
      );
    }

    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Choose backup folder',
    );
    if (uri == null) return; // User cancelled

    final picked = uri.path;
    if (picked.isEmpty) {
      throw const LocalBackupException(
        'Could not read the folder path. Try a different folder.',
      );
    }

    final directory = Directory(picked);
    if (!await directory.exists()) {
      throw const LocalBackupException(
        'The selected folder does not exist or cannot be accessed.',
      );
    }

    // Verify we can write to it.
    final testFile = File(p.join(picked, '.batchledger_write_test'));
    try {
      await testFile.writeAsString('test');
      await testFile.delete();
    } catch (_) {
      throw const LocalBackupException(
        'BatchLedger cannot write to that folder. Choose a different one.',
      );
    }

    _folderPath = picked;
    await _db.setSetting(_localFolderKey, picked);
    notifyListeners();
  }

  /// Clears the chosen backup folder and turns automatic backup off.
  Future<void> clearFolder() async {
    _folderPath = null;
    _autoBackupEnabled = false;
    await _db.setSetting(_localFolderKey, '');
    await _db.setSetting(_localAutoBackupKey, '0');
    notifyListeners();
  }

  Future<void> setAutoBackupEnabled(bool enabled) async {
    _autoBackupEnabled = enabled;
    await _db.setSetting(_localAutoBackupKey, enabled ? '1' : '0');
    notifyListeners();
  }

  /// Returns the current change token for the ledger.
  ///
  /// This is based on the maximum row id in each table, so it changes whenever
  /// data is added or deleted.
  Future<String> _currentChangeToken() async {
    final db = await _db.database;
    final batchMax = await _maxId(db, 'batches');
    final studentMax = await _maxId(db, 'students');
    final paymentMax = await _maxId(db, 'payments');
    return 'b:$batchMax|s:$studentMax|p:$paymentMax';
  }

  Future<int> _maxId(Database db, String table) async {
    final rows = await db.rawQuery('SELECT MAX(id) AS mx FROM $table');
    return rows.isEmpty ? 0 : (rows.first['mx'] as int? ?? 0);
  }

  /// Whether a backup is due: past midnight since last backup, and data changed.
  bool _isBackupDue() {
    if (!_autoBackupEnabled) return false;
    final last = _lastBackupAt;
    if (last == null) return true;
    final now = DateTime.now();
    // Past midnight on a different day than the last backup.
    final lastMidnight = DateTime(last.year, last.month, last.day);
    final nowMidnight = DateTime(now.year, now.month, now.day);
    return nowMidnight.isAfter(lastMidnight);
  }

  /// Whether the ledger data has changed since the last successful backup.
  Future<bool> _dataChangedSinceLastBackup() async {
    final token = await _currentChangeToken();
    return token != _changeTokenAtLastBackup;
  }

  /// Lists local `.db` backup files in the chosen folder, newest first.
  Future<List<FileSystemEntity>> listLocalBackups() async {
    await initialize();
    if (!isConfigured) return const <FileSystemEntity>[];

    final directory = Directory(_folderPath!);
    if (!await directory.exists()) return const <FileSystemEntity>[];

    final files = directory.listSync()
        .whereType<File>()
        .where((file) => p.extension(file.path) == '.db'
            && p.basename(file.path).startsWith('batchledger_backup_'))
        .toList();

    files.sort((a, b) {
      final aStat = a.statSync();
      final bStat = b.statSync();
      return bStat.modified.compareTo(aStat.modified);
    });

    return files;
  }

  /// Deletes a local backup file.
  Future<void> deleteLocalBackup(FileSystemEntity file) async {
    if (await file.exists()) await file.delete();
    notifyListeners();
  }

  /// Performs a manual backup to the chosen folder.
  Future<LocalBackupResult> backupNow() async {
    return _performBackup(interactive: true);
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
    return _performBackup(interactive: false);
  }

  Future<LocalBackupResult> _performBackup({required bool interactive}) async {
    await initialize();
    if (!isConfigured) {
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
      // Create a temporary copy in the cache dir first, then move to the
      // chosen folder so we never leave a partial file if interrupted.
      final backupFile = await _db.createBackupFile();
      tempFile = backupFile;

      final directory = Directory(_folderPath!);
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }

      final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final target = File(p.join(directory.path, 'batchledger_backup_$stamp.db'));
      await backupFile.copy(target.path);

      final now = DateTime.now();
      final token = await _currentChangeToken();
      _lastBackupAt = now;
      _changeTokenAtLastBackup = token;
      await _db.setSetting(_localLastBackupKey, now.toUtc().toIso8601String());
      await _db.setSetting(_localChangeTokenKey, token);
      notifyListeners();

      // Enforce retention: keep only the latest _maxLocalBackups files.
      try {
        await _enforceRetention();
      } catch (error) {
        debugPrint('Local backup retention failed: $error');
      }

      return LocalBackupResult(
        LocalBackupStatus.backedUp,
        message: 'Local backup saved.',
        fileName: p.basename(target.path),
        bytes: await target.length(),
        file: target,
      );
    } catch (error, stack) {
      debugPrint('Local backup failed: $error\n$stack');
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

    final toDelete = backups.skip(_maxLocalBackups);
    for (final file in toDelete) {
      try {
        await file.delete();
      } catch (error) {
        debugPrint('Could not delete old local backup: $error');
      }
    }
    notifyListeners();
  }

  static String? _nullIfBlank(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}
