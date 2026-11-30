import 'dart:io';

import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/googleapis_auth.dart' as gapis;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../database/db_helper.dart';
import '../logic/backup_retention.dart';

/// OAuth client IDs supplied at build time. Keep the secrets out of source
/// control and pass these with `--dart-define` (see README).
const String _iosClientId = String.fromEnvironment(
  'GOOGLE_DRIVE_IOS_CLIENT_ID',
);
const String _androidServerClientId = String.fromEnvironment(
  'GOOGLE_DRIVE_SERVER_CLIENT_ID',
);

const String _scopes = drive.DriveApi.driveFileScope;
const String _folderName = 'BatchLedger Backups';
const String _autoBackupKey = 'gdrive_auto_backup';
const String _lastBackupKey = 'gdrive_last_backup_at';
const String _accountEmailKey = 'gdrive_account_email';
const String _lastFileIdKey = 'gdrive_last_file_id';
const String _restorePromptedKey = 'gdrive_restore_prompted';

/// How old a backup must be before an app-open check uploads a new one.
const Duration _backupInterval = Duration(hours: 20);

/// A problem that can be shown directly to the tutor.
class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum BackupStatus { uploaded, skipped, notConnected, failed }

/// Outcome of a manual or automatic backup attempt.
class BackupResult {
  const BackupResult(
    this.status, {
    this.message,
    this.fileName,
    this.bytes,
  });

  final BackupStatus status;
  final String? message;
  final String? fileName;
  final int? bytes;

  bool get uploaded => status == BackupStatus.uploaded;
}

/// Converts platform/API failures into text a tutor can understand.
String describeBackupError(Object error) {
  if (error is BackupException) return error.message;
  if (error is GoogleSignInException) {
    switch (error.code) {
      case GoogleSignInExceptionCode.canceled:
        return 'Google sign-in was cancelled.';
      case GoogleSignInExceptionCode.interrupted:
        return 'Google sign-in was interrupted. Please try again.';
      case GoogleSignInExceptionCode.uiUnavailable:
        return 'Google sign-in needs the app to be open on screen.';
      case GoogleSignInExceptionCode.clientConfigurationError:
        return 'Google sign-in is not configured for this build. '
            'Check the OAuth client ID and the signing SHA-1.';
      case GoogleSignInExceptionCode.providerConfigurationError:
        return 'Google Play services could not sign in. '
            'Check that Google is available on this phone.';
      case GoogleSignInExceptionCode.userMismatch:
        return 'A different Google account is already signed in.';
      case GoogleSignInExceptionCode.unknownError:
        return error.description ?? 'Google sign-in failed.';
    }
  }
  return error.toString();
}

/// Uploads and restores BatchLedger databases using the tutor's Google Drive.
///
/// Files live in a visible `My Drive/BatchLedger Backups` folder rather than
/// the hidden app-data folder, so a reinstall (or a new phone) can still find
/// them. Only the non-sensitive `drive.file` scope is requested.
class GoogleDriveBackupService extends ChangeNotifier {
  GoogleDriveBackupService._();

  static final GoogleDriveBackupService instance = GoogleDriveBackupService._();

  final DbHelper _db = DbHelper.instance;

  Future<void>? _initFuture;
  Future<void>? _signInInitFuture;
  bool _signInReady = false;

  drive.DriveApi? _drive;
  gapis.AuthClient? _authClient;
  String? _accountEmail;
  DateTime? _lastBackupAt;
  bool _autoBackupEnabled = false;
  bool _settingsLoaded = false;

  String? get connectedEmail => _accountEmail;
  DateTime? get lastBackupAt => _lastBackupAt;
  bool get autoBackupEnabled => _autoBackupEnabled;
  bool get settingsLoaded => _settingsLoaded;

  bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Whether this build was compiled with the right OAuth client ID.
  bool get isConfigured {
    if (!isSupportedPlatform) return false;
    if (Platform.isIOS) return _iosClientId.trim().isNotEmpty;
    if (Platform.isAndroid) {
      return _androidServerClientId.trim().isNotEmpty;
    }
    return false;
  }

  bool get isConnected => (_accountEmail ?? '').trim().isNotEmpty;

  /// Initializes Google Sign-In once and loads the cached backup settings.
  Future<void> initialize() {
    return _initFuture ??= _initialize();
  }

  Future<void> _initialize() async {
    await _loadLocalState();
    if (!isConfigured) return;
    if (_signInReady) return;
    if (_signInInitFuture != null) return _signInInitFuture!;

    final future = _initializeSignIn();
    _signInInitFuture = future;
    try {
      await future;
      _signInReady = true;
    } finally {
      _signInInitFuture = null;
    }
  }

  Future<void> _initializeSignIn() {
    final clientId = Platform.isIOS ? _nullIfBlank(_iosClientId) : null;
    final serverClientId = Platform.isAndroid
        ? _nullIfBlank(_androidServerClientId)
        : null;
    return GoogleSignIn.instance.initialize(
      clientId: clientId,
      serverClientId: serverClientId,
    );
  }

  Future<void> _loadLocalState() async {
    if (_settingsLoaded) return;
    final email = await _db.getSetting(_accountEmailKey);
    final last = await _db.getSetting(_lastBackupKey);

    _accountEmail = _nullIfBlank(email);
    _autoBackupEnabled = (await _db.getSetting(_autoBackupKey)) == '1';
    _lastBackupAt = DateTime.tryParse(last ?? '')?.toLocal();
    _settingsLoaded = true;
    notifyListeners();
  }

  /// Runs the interactive Google account picker and grants Drive access.
  Future<String> connect() async {
    await initialize();
    if (!isConfigured) {
      throw const BackupException(
        'Google Drive backup is not configured in this build. '
        'Add the Google OAuth client ID at build time.',
      );
    }
    await _requireDrive(interactive: true);
    return _accountEmail ?? '';
  }

  /// Tries to restore a previous sign-in without showing any UI.
  ///
  /// Background tasks use this. Android's Credential Manager needs an Activity,
  /// so the task may simply return null and be retried when the app is open.
  Future<String?> trySilentConnect() async {
    try {
      await initialize();
      if (!isConfigured) return null;
      await _requireDrive(interactive: false);
      return _accountEmail;
    } catch (error) {
      debugPrint('Silent Google Drive connect failed: $error');
      return null;
    }
  }

  /// Signs out and turns automatic backup off.
  Future<void> disconnect() async {
    _resetDrive();
    try {
      if (isConfigured) await GoogleSignIn.instance.signOut();
    } catch (error) {
      debugPrint('Google sign-out failed: $error');
    }
    _accountEmail = null;
    _autoBackupEnabled = false;
    await _db.setSetting(_accountEmailKey, '');
    await _db.setSetting(_autoBackupKey, '0');
    notifyListeners();
  }

  Future<void> setAutoBackupEnabled(bool enabled) async {
    _autoBackupEnabled = enabled;
    await _db.setSetting(_autoBackupKey, enabled ? '1' : '0');
    notifyListeners();
  }

  Future<bool> wasRestorePromptShown() async =>
      (await _db.getSetting(_restorePromptedKey)) == '1';

  Future<void> markRestorePromptShown() async {
    await _db.setSetting(_restorePromptedKey, '1');
  }

  /// Uploads a fresh copy of the database.
  ///
  /// When [automatic] is true the method respects the automatic-backup switch
  /// and the 20-hour interval, and it never shows Google UI. It is safe to call
  /// from WorkManager.
  Future<BackupResult> uploadBackup({bool automatic = false}) async {
    await initialize();

    if (!isConfigured) {
      return const BackupResult(
        BackupStatus.skipped,
        message: 'Google Drive backup is not configured in this build.',
      );
    }
    if (automatic && !_autoBackupEnabled) {
      return const BackupResult(
        BackupStatus.skipped,
        message: 'Automatic backup is off.',
      );
    }
    if (automatic && !_isBackupDue()) {
      return const BackupResult(
        BackupStatus.skipped,
        message: 'The last backup is still recent.',
      );
    }
    if (!await _db.hasData()) {
      return const BackupResult(
        BackupStatus.skipped,
        message: 'There is no ledger data to back up yet.',
      );
    }

    File? temporary;
    try {
      final backupFile = await _db.createBackupFile();
      temporary = backupFile;
      final bytes = await backupFile.length();
      final fileName = p.basename(backupFile.path);

      final folderId = await _withDrive(
        (api) => _ensureFolder(api),
        interactive: !automatic,
      );

      final uploaded = await _withDrive(
        (api) {
          final media = drive.Media(
            backupFile.openRead(),
            bytes,
            contentType: 'application/octet-stream',
          );
          return api.files.create(
            drive.File()
              ..name = fileName
              ..parents = [folderId]
              ..mimeType = 'application/octet-stream',
            uploadMedia: media,
            $fields: 'id,name,modifiedTime,size',
          );
        },
        interactive: !automatic,
      );

      final now = DateTime.now();
      _lastBackupAt = now;
      await _db.setSetting(_lastBackupKey, now.toUtc().toIso8601String());
      if (uploaded.id != null) {
        await _db.setSetting(_lastFileIdKey, uploaded.id!);
      }
      notifyListeners();

      // Retention is best effort: a cleanup failure must never make a good
      // backup look unsuccessful.
      try {
        await _withDrive(
          (api) => _applyRetention(api, folderId),
          interactive: false,
        );
      } catch (error) {
        debugPrint('Drive backup retention failed: $error');
      }

      return BackupResult(
        BackupStatus.uploaded,
        message: 'Backup uploaded to Google Drive.',
        fileName: fileName,
        bytes: bytes,
      );
    } catch (error, stack) {
      debugPrint('Google Drive backup failed: $error\n$stack');
      if (automatic &&
          (error is GoogleSignInException || error is BackupException)) {
        return BackupResult(
          BackupStatus.notConnected,
          message: describeBackupError(error),
        );
      }
      return BackupResult(
        BackupStatus.failed,
        message: describeBackupError(error),
      );
    } finally {
      if (temporary != null) {
        try {
          if (await temporary.exists()) await temporary.delete();
        } catch (error) {
          debugPrint('Could not delete temporary backup: $error');
        }
      }
    }
  }

  /// Lists every database in the BatchLedger Backups folder, newest first.
  Future<List<BackupFileInfo>> listBackups({bool interactive = true}) async {
    await initialize();
    if (!isConfigured) {
      throw const BackupException(
        'Google Drive backup is not configured in this build.',
      );
    }
    final folderId = await _withDrive(
      (api) => _ensureFolder(api),
      interactive: interactive,
    );
    return _withDrive(
      (api) => _listBackups(api, folderId),
      interactive: interactive,
    );
  }

  /// Downloads one remote backup into the cache and returns the local file.
  ///
  /// The caller is responsible for restoring and then deleting the file.
  Future<File> downloadBackup(
    BackupFileInfo file, {
    bool interactive = true,
  }) async {
    await initialize();
    if (!isConfigured) {
      throw const BackupException(
        'Google Drive backup is not configured in this build.',
      );
    }

    final media = await _withDrive<drive.Media?>(
      (api) async {
        final result = await api.files.get(
          file.id,
          downloadOptions: drive.DownloadOptions.fullMedia,
        );
        return result is drive.Media ? result : null;
      },
      interactive: interactive,
    );
    if (media == null) {
      throw const BackupException(
        'Google Drive did not return the backup file.',
      );
    }

    final directory = await getTemporaryDirectory();
    final safeName = file.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final target = File(p.join(directory.path, 'drive_restore_$safeName'));
    final sink = target.openWrite();
    try {
      await sink.addStream(media.stream);
    } finally {
      await sink.close();
    }
    return target;
  }

  bool _isBackupDue() {
    final last = _lastBackupAt;
    if (last == null) return true;
    return DateTime.now().difference(last) >= _backupInterval;
  }

  Future<T> _withDrive<T>(
    Future<T> Function(drive.DriveApi api) action, {
    required bool interactive,
  }) async {
    var api = await _requireDrive(interactive: interactive);
    try {
      return await action(api);
    } on drive.DetailedApiRequestError catch (error) {
      // Access tokens from Google Sign-In are short lived. Drop the cached
      // client and try once with a fresh token.
      if (error.status == 401) {
        _resetDrive();
        api = await _requireDrive(interactive: interactive);
        return action(api);
      }
      rethrow;
    }
  }

  Future<drive.DriveApi> _requireDrive({required bool interactive}) async {
    final cached = _drive;
    if (cached != null) return cached;

    await initialize();
    if (!isConfigured) {
      throw const BackupException(
        'Google Drive backup is not configured in this build.',
      );
    }

    GoogleSignInAccount? account;
    try {
      account = await GoogleSignIn.instance.attemptLightweightAuthentication();
    } catch (error) {
      debugPrint('Lightweight Google authentication failed: $error');
    }
    if (account == null && interactive) {
      account = await GoogleSignIn.instance.authenticate(scopeHint: [_scopes]);
    }
    if (account == null) {
      throw const BackupException(
        'Google Drive is not connected. Connect your Google account first.',
      );
    }

    var authorization = await account.authorizationClient
        .authorizationForScopes([_scopes]);
    if (authorization == null && interactive) {
      authorization = await account.authorizationClient.authorizeScopes([
        _scopes,
      ]);
    }
    if (authorization == null) {
      throw const BackupException(
        'Google Drive permission was not granted. Try connecting again.',
      );
    }

    final authClient = authorization.authClient(scopes: [_scopes]);
    _authClient = authClient;
    _drive = drive.DriveApi(authClient);
    _accountEmail = account.email;
    await _db.setSetting(_accountEmailKey, account.email);
    notifyListeners();
    return _drive!;
  }

  Future<String> _ensureFolder(drive.DriveApi api) async {
    final result = await api.files.list(
      q:
          "mimeType = 'application/vnd.google-apps.folder' and "
          "name = '$_folderName' and trashed = false",
      spaces: 'drive',
      pageSize: 10,
      $fields: 'files(id,name)',
    );
    for (final folder in result.files ?? const <drive.File>[]) {
      final id = folder.id;
      if (id != null && id.isNotEmpty) return id;
    }

    final created = await api.files.create(
      drive.File()
        ..name = _folderName
        ..mimeType = 'application/vnd.google-apps.folder',
      $fields: 'id',
    );
    final id = created.id;
    if (id == null || id.isEmpty) {
      throw const BackupException(
        'Could not create the BatchLedger Backups folder in Google Drive.',
      );
    }
    return id;
  }

  Future<List<BackupFileInfo>> _listBackups(
    drive.DriveApi api,
    String folderId,
  ) async {
    final backups = <BackupFileInfo>[];
    String? pageToken;
    do {
      final result = await api.files.list(
        q:
            "'$folderId' in parents and trashed = false and "
            "mimeType != 'application/vnd.google-apps.folder'",
        spaces: 'drive',
        orderBy: 'modifiedTime desc',
        pageSize: 1000,
        pageToken: pageToken,
        $fields: 'files(id,name,modifiedTime,size),nextPageToken',
      );
      for (final file in result.files ?? const <drive.File>[]) {
        final id = file.id;
        final name = file.name;
        if (id == null || name == null) continue;
        backups.add(
          BackupFileInfo(
            id: id,
            name: name,
            modifiedTime:
                file.modifiedTime?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0),
            size: int.tryParse(file.size ?? ''),
          ),
        );
      }
      pageToken = result.nextPageToken;
    } while (pageToken != null && pageToken.isNotEmpty);

    backups.sort((a, b) => b.modifiedTime.compareTo(a.modifiedTime));
    return backups;
  }

  Future<void> _applyRetention(
    drive.DriveApi api,
    String folderId,
  ) async {
    final backups = await _listBackups(api, folderId);
    final toDelete = selectBackupsToDelete(backups);
    for (final file in toDelete) {
      try {
        await api.files.delete(file.id);
      } catch (error) {
        debugPrint('Could not delete old Drive backup ${file.name}: $error');
      }
    }
  }

  void _resetDrive() {
    _drive = null;
    try {
      _authClient?.close();
    } catch (error) {
      debugPrint('Could not close the Drive auth client: $error');
    }
    _authClient = null;
  }

  static String? _nullIfBlank(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}
