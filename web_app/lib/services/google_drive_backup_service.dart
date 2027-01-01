import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/googleapis_auth.dart' as gapis_auth;
import 'package:http/http.dart' as http;

import '../database/db_helper.dart';
import 'drive_backup_rules.dart';
import 'google_identity.dart';

export 'drive_backup_rules.dart';

// The existing Web OAuth client ID for the BatchLedger Google Cloud
// project, same as the Android app uses. Client IDs are public
// identifiers, not secrets. The deployment origin must be added to this
// client's Authorized JavaScript origins in Google Cloud before Google
// sign-in will work on the web.
const String _webClientId = String.fromEnvironment(
  'GOOGLE_WEB_CLIENT_ID',
  defaultValue: '1023205159824-ml9v124ajo4d1heflj5uf38ejpef5eqp.apps.googleusercontent.com',
);

const String _accountEmailKey = 'google_drive_account_email';
const String _accountIdKey = 'google_drive_account_id';
const String _folderIdKey = 'google_drive_folder_id';
const String _lastBackupKey = 'google_drive_last_backup_at';
const String _changeTokenKey = 'google_drive_change_token';
const String _restorePendingKey = 'google_drive_restore_pending';

enum GoogleDriveBackupStatus {
  backedUp,
  skipped,
  notConnected,
  failed,
  needsReplaceConfirmation,
}

/// Result of a Google Drive backup attempt.
class GoogleDriveBackupResult {
  const GoogleDriveBackupResult(
    this.status, {
    this.message,
    this.fileName,
    this.bytes,
  });

  final GoogleDriveBackupStatus status;
  final String? message;
  final String? fileName;
  final int? bytes;

  bool get success => status == GoogleDriveBackupStatus.backedUp;
}

/// Outcome of connecting Google Drive, including the automatic restore
/// that happens on a fresh installation.
class GoogleDriveConnectResult {
  const GoogleDriveConnectResult({
    this.restoredBackup = false,
    this.restoredFileName,
    this.restoreError,
  });

  final bool restoredBackup;
  final String? restoredFileName;
  final String? restoreError;
}

/// A problem that can be shown directly to the tutor.
class GoogleDriveBackupException implements Exception {
  const GoogleDriveBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Automatic and manual backups to the tutor's own Google Drive (web).
///
/// Same Google Cloud project and narrow `drive.file` scope as Android:
/// BatchLedger can see and manage only the folder and backup files it
/// creates, so a backup made by the Android app in the
/// "BatchLedger Backups" folder is visible and restorable here, and vice
/// versa. Automatic backup runs when the app is opened and while it is
/// open after data changes; a closed web app cannot run at midnight.
class GoogleDriveBackupService extends ChangeNotifier {
  GoogleDriveBackupService._();

  static final GoogleDriveBackupService instance = GoogleDriveBackupService._();

  static const List<String> _scopes = <String>[drive.DriveApi.driveFileScope];

  final DbHelper _db = DbHelper.instance;

  String? _accountEmail;
  String? _accountId;
  String? _folderId;
  DateTime? _lastBackupAt;
  GoogleDriveBackupFile? _lastBackupFile;
  String? _changeTokenAtLastBackup;
  bool _restorePending = false;
  bool _loaded = false;
  bool _isAutomaticBackupInProgress = false;
  Future<void>? _initializing;

  String? _accessToken;
  DateTime? _accessTokenExpiry;

  bool get isConnected =>
      _accountEmail != null && _accountEmail!.trim().isNotEmpty;

  String? get accountEmail => _accountEmail;

  /// Automatic backup is always on while Drive is connected; there is
  /// deliberately no off switch. Disconnecting is the only way to stop it.
  bool get autoBackupEnabled => isConnected;
  DateTime? get lastBackupAt => _lastBackupAt;
  GoogleDriveBackupFile? get lastBackupFile => _lastBackupFile;
  bool get isAutomaticBackupInProgress => _isAutomaticBackupInProgress;

  Future<void> initialize() {
    if (_loaded) return Future<void>.value();
    return _initializing ??= _initialize().whenComplete(() {
      _initializing = null;
    });
  }

  Future<void> _initialize() async {
    _accountEmail = _nullIfBlank(await _db.getSetting(_accountEmailKey));
    _accountId = _nullIfBlank(await _db.getSetting(_accountIdKey));
    _folderId = _nullIfBlank(await _db.getSetting(_folderIdKey));
    final last = await _db.getSetting(_lastBackupKey);
    _lastBackupAt = DateTime.tryParse(last ?? '')?.toLocal();
    _changeTokenAtLastBackup = _nullIfBlank(
      await _db.getSetting(_changeTokenKey),
    );
    _restorePending = await _db.getSetting(_restorePendingKey) == '1';
    _loaded = true;
    notifyListeners();
  }

  Future<void> reloadSettings() async {
    _loaded = false;
    await initialize();
  }

  /// Connects Google Drive (account chooser + `drive.file` consent).
  ///
  /// On a fresh installation the latest Drive backup is restored
  /// automatically before any backup can run. If that restore fails,
  /// automatic backup stays blocked ([_restorePending]) so empty local
  /// data can never replace the real backup.
  Future<GoogleDriveConnectResult> connect() async {
    await initialize();
    final api = await _driveApi(interactive: true);

    final about = await api.about.get(
      $fields: 'user(emailAddress,permissionId)',
    );
    final email = about.user?.emailAddress;
    if (email == null || email.isEmpty) {
      throw const GoogleDriveBackupException(
        'Google did not return the account email. Try connecting again.',
      );
    }
    final accountChanged =
        _accountEmail != null &&
        _accountEmail!.toLowerCase() != email.toLowerCase();
    _accountEmail = email;
    _accountId = about.user?.permissionId;
    if (accountChanged) _folderId = null;
    await _db.setSetting(_accountEmailKey, email);
    await _db.setSetting(_accountIdKey, _accountId ?? '');
    if (accountChanged) await _db.setSetting(_folderIdKey, '');
    notifyListeners();

    final folderId = await _ensureFolder(api);
    try {
      final backups = await _listBackups(api, folderId);
      if (shouldAutoRestoreDriveBackup(
        hasLocalData: await _db.hasData(),
        backupCount: backups.length,
      )) {
        final latest = backups.first;
        await _downloadAndRestore(api, latest);
        return GoogleDriveConnectResult(
          restoredBackup: true,
          restoredFileName: latest.name,
        );
      }
    } catch (error) {
      debugPrint('Automatic Drive restore failed (${error.runtimeType})');
      _restorePending = true;
      await _db.setSetting(_restorePendingKey, '1');
      notifyListeners();
      return GoogleDriveConnectResult(restoreError: _friendlyError(error));
    }
    return const GoogleDriveConnectResult();
  }

  /// Disconnects Google Drive and revokes the access token. Backup files
  /// already in Drive are left untouched.
  Future<void> disconnect() async {
    await initialize();
    final token = _accessToken;
    _accessToken = null;
    _accessTokenExpiry = null;
    if (token != null) await revokeGoogleAccessToken(token);

    _accountEmail = null;
    _accountId = null;
    _folderId = null;
    _lastBackupAt = null;
    _lastBackupFile = null;
    _changeTokenAtLastBackup = null;
    _restorePending = false;
    await _db.setSetting(_accountEmailKey, '');
    await _db.setSetting(_accountIdKey, '');
    await _db.setSetting(_folderIdKey, '');
    await _db.setSetting(_lastBackupKey, '');
    await _db.setSetting(_changeTokenKey, '');
    await _db.setSetting(_restorePendingKey, '');
    notifyListeners();
  }

  Future<List<GoogleDriveBackupFile>> listBackups({
    bool interactive = false,
  }) async {
    await initialize();
    if (!isConnected) return const <GoogleDriveBackupFile>[];
    final api = await _driveApi(interactive: interactive);
    final folderId = await _ensureFolder(api);
    return _listBackups(api, folderId);
  }

  /// Manual backup. Returns [GoogleDriveBackupStatus.needsReplaceConfirmation]
  /// instead of uploading when the data-safety guard requires the tutor
  /// to confirm replacing the existing Drive backup; call again with
  /// [confirmedReplace] true after that confirmation.
  Future<GoogleDriveBackupResult> backupNow({bool confirmedReplace = false}) {
    return _performBackup(
      interactive: true,
      confirmedReplace: confirmedReplace,
    );
  }

  /// Automatic backup on app open / while open: only when connected,
  /// data changed since the last backup, and the guard allows it. Never
  /// shows sign-in UI beyond a silent token request.
  Future<GoogleDriveBackupResult> backupIfDue() async {
    await initialize();
    if (!isConnected) {
      return const GoogleDriveBackupResult(
        GoogleDriveBackupStatus.notConnected,
        message: 'Google Drive is not connected.',
      );
    }
    if (!await _db.hasData()) {
      return const GoogleDriveBackupResult(
        GoogleDriveBackupStatus.skipped,
        message: 'There is no ledger data to back up yet.',
      );
    }
    final token = await _db.getChangeToken();
    if (token == _changeTokenAtLastBackup) {
      return const GoogleDriveBackupResult(
        GoogleDriveBackupStatus.skipped,
        message: 'No data changed since the last Google Drive backup.',
      );
    }
    return _performBackup(interactive: false, confirmedReplace: false);
  }

  Future<void> restoreBackup(GoogleDriveBackupFile file) async {
    await initialize();
    final api = await _driveApi(interactive: true);
    await _downloadAndRestore(api, file);
  }

  Future<void> _downloadAndRestore(
    drive.DriveApi api,
    GoogleDriveBackupFile file,
  ) async {
    if (!isGoogleDriveBackupFileName(file.name) ||
        file.size <= 0 ||
        file.size > DbHelper.maxBackupBytes) {
      throw const GoogleDriveBackupException(
        'That Drive file is not a valid BatchLedger backup.',
      );
    }
    final media = await api.files.get(
      file.id,
      downloadOptions: drive.DownloadOptions.fullMedia,
    ) as drive.Media;

    final bytes = BytesBuilder(copy: false);
    var downloaded = 0;
    await for (final chunk in media.stream) {
      downloaded += chunk.length;
      if (downloaded > DbHelper.maxBackupBytes) {
        throw const GoogleDriveBackupException(
          'That Drive backup is too large to restore safely.',
        );
      }
      bytes.add(chunk);
    }
    await _db.restoreBackupBytes(bytes.takeBytes());

    // Restoring replaces app_settings too (device settings are preserved
    // by DbHelper). Mark this browser as in sync with the restored
    // backup so automatic backup does not immediately re-upload, and
    // clear any restore-pending block.
    _loaded = false;
    await initialize();
    _lastBackupAt = file.modified;
    _lastBackupFile = file;
    _changeTokenAtLastBackup = await _db.getChangeToken();
    _restorePending = false;
    await _db.setSetting(
      _lastBackupKey,
      file.modified.toUtc().toIso8601String(),
    );
    await _db.setSetting(_changeTokenKey, _changeTokenAtLastBackup!);
    await _db.setSetting(_restorePendingKey, '');
    notifyListeners();
  }

  Future<GoogleDriveBackupResult> _performBackup({
    required bool interactive,
    required bool confirmedReplace,
  }) async {
    if (!interactive && !_isAutomaticBackupInProgress) {
      _isAutomaticBackupInProgress = true;
      notifyListeners();
    }
    try {
      return await _performBackupInternal(
        interactive: interactive,
        confirmedReplace: confirmedReplace,
      );
    } finally {
      if (!interactive && _isAutomaticBackupInProgress) {
        _isAutomaticBackupInProgress = false;
        notifyListeners();
      }
    }
  }

  Future<GoogleDriveBackupResult> _performBackupInternal({
    required bool interactive,
    required bool confirmedReplace,
  }) async {
    await initialize();
    if (!isConnected) {
      return const GoogleDriveBackupResult(
        GoogleDriveBackupStatus.notConnected,
        message: 'Connect Google Drive first.',
      );
    }
    try {
      final api = await _driveApi(interactive: interactive);
      final folderId = await _ensureFolder(api);
      final existing = await _listBackups(api, folderId);

      final guard = decideBackupGuard(
        hasLocalData: await _db.hasData(),
        existingBackupCount: existing.length,
        hasBackedUpFromThisBrowser: _lastBackupAt != null,
        restorePending: _restorePending,
        confirmedReplace: confirmedReplace,
        automatic: !interactive,
      );
      switch (guard) {
        case BackupGuardDecision.blockNoData:
          return const GoogleDriveBackupResult(
            GoogleDriveBackupStatus.skipped,
            message: 'There is no ledger data to back up yet.',
          );
        case BackupGuardDecision.blockAutomatic:
          return const GoogleDriveBackupResult(
            GoogleDriveBackupStatus.skipped,
            message:
                'Automatic backup is paused to protect the backup '
                'already in Google Drive. Open Settings to restore it '
                'or confirm replacing it.',
          );
        case BackupGuardDecision.needsReplaceConfirmation:
          return GoogleDriveBackupResult(
            GoogleDriveBackupStatus.needsReplaceConfirmation,
            message:
                'A BatchLedger backup already exists in Google Drive'
                '${existing.isEmpty ? '' : ' (${existing.first.name})'}. '
                'Backing up now will replace it with the data in this '
                'browser.',
          );
        case BackupGuardDecision.allow:
          break;
      }

      final bytes = await _db.createBackupBytes();
      final now = DateTime.now();
      final name = googleDriveBackupFileName(now);
      final metadata = drive.File()
        ..name = name
        ..parents = <String>[folderId]
        ..mimeType = 'application/octet-stream'
        ..appProperties = <String, String>{'batchledgerBackup': 'true'};

      final uploaded = await api.files.create(
        metadata,
        uploadMedia: drive.Media(
          Stream<List<int>>.value(bytes),
          bytes.length,
          contentType: 'application/octet-stream',
        ),
        $fields: 'id,name,size,modifiedTime',
      );

      final token = await _db.getChangeToken();
      _lastBackupAt = now;
      _lastBackupFile = GoogleDriveBackupFile(
        id: uploaded.id ?? '',
        name: uploaded.name ?? name,
        size: int.tryParse(uploaded.size ?? '') ?? bytes.length,
        modified: uploaded.modifiedTime?.toLocal() ?? now,
      );
      _changeTokenAtLastBackup = token;
      _restorePending = false;
      await _db.setSetting(_lastBackupKey, now.toUtc().toIso8601String());
      await _db.setSetting(_changeTokenKey, token);
      await _db.setSetting(_restorePendingKey, '');
      notifyListeners();

      try {
        await _enforceRetention(api, folderId);
      } catch (error) {
        debugPrint(
          'Google Drive backup retention failed (${error.runtimeType})',
        );
      }

      return GoogleDriveBackupResult(
        GoogleDriveBackupStatus.backedUp,
        message: 'Google Drive backup saved.',
        fileName: uploaded.name ?? name,
        bytes: int.tryParse(uploaded.size ?? '') ?? bytes.length,
      );
    } catch (error) {
      debugPrint('Google Drive backup failed (${error.runtimeType})');
      return GoogleDriveBackupResult(
        GoogleDriveBackupStatus.failed,
        message: _friendlyError(error),
      );
    }
  }

  Future<List<GoogleDriveBackupFile>> _listBackups(
    drive.DriveApi api,
    String folderId,
  ) async {
    final result = await api.files.list(
      q:
          "'$folderId' in parents and trashed = false "
          "and appProperties has { key='batchledgerBackup' and value='true' }",
      spaces: 'drive',
      orderBy: 'modifiedTime desc',
      pageSize: 100,
      $fields: 'files(id,name,size,modifiedTime,createdTime,appProperties)',
    );

    final files = <GoogleDriveBackupFile>[];
    for (final file in result.files ?? const <drive.File>[]) {
      final id = file.id;
      final name = file.name;
      if (id == null ||
          name == null ||
          !isGoogleDriveBackupFileName(name) ||
          file.appProperties?['batchledgerBackup'] != 'true') {
        continue;
      }
      files.add(
        GoogleDriveBackupFile(
          id: id,
          name: name,
          size: int.tryParse(file.size ?? '') ?? 0,
          modified: (file.modifiedTime ?? file.createdTime ?? DateTime.now())
              .toLocal(),
        ),
      );
    }
    files.sort((a, b) {
      final byTime = b.modified.compareTo(a.modified);
      return byTime != 0 ? byTime : b.name.compareTo(a.name);
    });
    return files;
  }

  Future<void> _enforceRetention(drive.DriveApi api, String folderId) async {
    final backups = await _listBackups(api, folderId);
    if (backups.length <= maxGoogleDriveBackups) return;
    for (final file in backups.skip(maxGoogleDriveBackups)) {
      try {
        await api.files.delete(file.id);
      } catch (error) {
        debugPrint(
          'Could not delete an old Drive backup (${error.runtimeType})',
        );
      }
    }
  }

  Future<String> _ensureFolder(drive.DriveApi api) async {
    final savedId = _folderId;
    if (savedId != null && savedId.isNotEmpty) {
      try {
        final existing = await api.files.get(
          savedId,
          $fields: 'id,name,mimeType,trashed,appProperties',
        ) as drive.File;
        if (existing.id != null &&
            existing.trashed != true &&
            existing.mimeType == 'application/vnd.google-apps.folder' &&
            existing.appProperties?['batchledgerBackupFolder'] == 'true') {
          return existing.id!;
        }
      } catch (_) {
        // Folder deleted or account changed: find/create it again below.
      }
    }

    final found = await api.files.list(
      q:
          "name = '$googleDriveBackupFolderName' "
          "and mimeType = 'application/vnd.google-apps.folder' "
          'and trashed = false '
          "and appProperties has { key='batchledgerBackupFolder' and value='true' }",
      spaces: 'drive',
      pageSize: 10,
      $fields: 'files(id,name,modifiedTime,appProperties)',
    );
    final existing = found.files
        ?.where(
          (file) =>
              file.id != null &&
              file.appProperties?['batchledgerBackupFolder'] == 'true',
        )
        .firstOrNull;
    if (existing?.id != null) {
      await _saveFolderId(existing!.id!);
      return existing.id!;
    }

    final created = await api.files.create(
      drive.File()
        ..name = googleDriveBackupFolderName
        ..mimeType = 'application/vnd.google-apps.folder'
        ..appProperties = <String, String>{'batchledgerBackupFolder': 'true'},
      $fields: 'id,name',
    );
    final id = created.id;
    if (id == null || id.isEmpty) {
      throw const GoogleDriveBackupException(
        'Google Drive did not return a backup folder.',
      );
    }
    await _saveFolderId(id);
    return id;
  }

  Future<void> _saveFolderId(String id) async {
    _folderId = id;
    await _db.setSetting(_folderIdKey, id);
  }

  Future<drive.DriveApi> _driveApi({required bool interactive}) async {
    final cached = _accessToken;
    final expiry = _accessTokenExpiry;
    if (cached != null && expiry != null && DateTime.now().isBefore(expiry)) {
      return _apiForToken(cached);
    }
    final token = await requestGoogleAccessToken(
      clientId: _webClientId,
      scope: _scopes.join(' '),
      interactive: interactive,
      loginHint: _accountEmail,
    );
    _accessToken = token;
    // GIS tokens last about an hour; refresh a little early.
    _accessTokenExpiry = DateTime.now().add(const Duration(minutes: 50));
    return _apiForToken(token);
  }

  drive.DriveApi _apiForToken(String token) {
    final credentials = gapis_auth.AccessCredentials(
      gapis_auth.AccessToken(
        'Bearer',
        token,
        DateTime.now().toUtc().add(const Duration(minutes: 55)),
      ),
      null,
      _scopes,
    );
    return drive.DriveApi(
      gapis_auth.authenticatedClient(http.Client(), credentials),
    );
  }

  String _friendlyError(Object error) {
    if (error is GoogleDriveBackupException) return error.message;
    if (error is drive.DetailedApiRequestError) {
      final message = error.message ?? '';
      if (error.status == 401 || error.status == 403) {
        return 'Google Drive permission was denied. Reconnect Google '
            'Drive in Settings and try again.';
      }
      if (error.status == 404) {
        return 'The Google Drive backup folder could not be found. '
            'Reconnect Google Drive and try again.';
      }
      if (message.toLowerCase().contains('storagequotaexceeded') ||
          message.toLowerCase().contains('storage quota')) {
        return 'Your Google Drive storage is full. Free some space and '
            'try again.';
      }
      return message.isEmpty
          ? 'Google Drive backup failed. Check your connection and try again.'
          : 'Google Drive backup failed: $message';
    }
    if (error is http.ClientException) {
      return 'No internet connection. Google Drive backup will retry later.';
    }
    return error.toString();
  }

  static String? _nullIfBlank(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}
