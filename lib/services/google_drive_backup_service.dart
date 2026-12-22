import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart'
    as gsi_platform;
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/googleapis_auth.dart' as gapis_auth;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../database/db_helper.dart';

/// OAuth client IDs are identifiers, not secrets. They are supplied at build
/// time so the same source tree can be built for different Google Cloud
/// projects without editing Dart code:
///
/// ```bash
/// flutter build apk --release \
///   --dart-define=GOOGLE_SERVER_CLIENT_ID=<web-client-id> \
///   --dart-define=GOOGLE_IOS_CLIENT_ID=<ios-client-id>
/// ```
///
/// Android also requires an Android OAuth client registered for the app's
/// package name and signing-certificate SHA-1. iOS additionally requires the
/// reversed client ID URL scheme in `Info.plist`.
// The Web OAuth client ID for the BatchLedger Google Cloud project. Client
// IDs are public identifiers, not secrets, so the default is safe to commit;
// GOOGLE_SERVER_CLIENT_ID can still override it for another project.
const String _serverClientId = String.fromEnvironment(
  'GOOGLE_SERVER_CLIENT_ID',
  defaultValue: '1023205159824-ml9v124ajo4d1heflj5uf38ejpef5eqp.apps.googleusercontent.com',
);
const String _iosClientId = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');

const String _accountEmailKey = 'google_drive_account_email';
const String _accountIdKey = 'google_drive_account_id';
const String _folderIdKey = 'google_drive_folder_id';
const String _lastBackupKey = 'google_drive_last_backup_at';
const String _changeTokenKey = 'google_drive_change_token';

/// Folder created in the tutor's My Drive for BatchLedger backups.
const String googleDriveBackupFolderName = 'BatchLedger Backups';

/// Maximum number of Drive backup files to keep.
///
/// Only the latest backup is kept: each successful backup replaces the
/// previous one, so exactly one backup file exists in Drive.
const int maxGoogleDriveBackups = 1;

/// Whether a daily backup is due on [now] given the [lastBackupAt] time.
///
/// This intentionally mirrors the local-folder backup rule: the first backup
/// is always due, later backups become due on the next calendar day.
bool isGoogleDriveBackupDue(DateTime? lastBackupAt, DateTime now) {
  if (lastBackupAt == null) return true;
  final lastDay = DateTime(
    lastBackupAt.year,
    lastBackupAt.month,
    lastBackupAt.day,
  );
  final today = DateTime(now.year, now.month, now.day);
  return today.isAfter(lastDay);
}

/// Timestamped backup file name used in Google Drive.
String googleDriveBackupFileName(DateTime now) {
  final stamp = DateFormat('yyyyMMdd_HHmmss').format(now);
  return 'batchledger_backup_$stamp.db';
}

final RegExp _googleDriveBackupNamePattern = RegExp(
  r'^batchledger_backup_\d{8}_\d{6}\.db$',
);

/// Only files created by BatchLedger's backup flow are eligible for listing,
/// restore, or retention deletion.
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

/// Returns [files] with [latest] shown first when it is not already listed.
///
/// A backup that has just finished uploading is known locally before a
/// Drive list request necessarily reflects it (the list can lag, fail, or
/// an earlier list request can finish after a newer one). Merging the
/// just-uploaded file in guarantees Settings shows the new backup
/// immediately instead of only after the app is restarted.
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

enum GoogleDriveBackupStatus { backedUp, skipped, notConnected, failed }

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

/// Whether connecting Drive should automatically restore the latest
/// backup: only on a fresh installation (no local ledger data yet) when a
/// backup exists in Drive. Existing local data is never overwritten
/// automatically; the tutor can still restore manually from Settings.
bool shouldAutoRestoreDriveBackup({
  required bool hasLocalData,
  required int backupCount,
}) => !hasLocalData && backupCount > 0;

/// Outcome of connecting Google Drive, including the automatic restore
/// that happens on a fresh installation.
class GoogleDriveConnectResult {
  const GoogleDriveConnectResult({
    this.restoredBackup = false,
    this.restoredFileName,
    this.restoreError,
  });

  /// True when the previous Drive backup was restored automatically.
  final bool restoredBackup;
  final String? restoredFileName;

  /// Why automatic restore failed, if it was attempted and failed. The
  /// account is still connected and manual restore remains available.
  final String? restoreError;
}

/// A problem that can be shown directly to the tutor.
class GoogleDriveBackupException implements Exception {
  const GoogleDriveBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Automatic and manual backups to the tutor's own Google Drive.
///
/// This uses Google Sign-In plus the narrow `drive.file` scope. BatchLedger
/// can therefore see and manage only the folder and backup files it creates;
/// it cannot browse the tutor's other Drive files. Unlike picking a Drive
/// folder through Android's Storage Access Framework, this flow does not
/// depend on the device manufacturer's file picker exposing Drive folders.
class GoogleDriveBackupService extends ChangeNotifier {
  GoogleDriveBackupService._();

  static final GoogleDriveBackupService instance = GoogleDriveBackupService._();

  static const List<String> _scopes = <String>[drive.DriveApi.driveFileScope];

  final DbHelper _db = DbHelper.instance;
  final GoogleSignIn _signIn = GoogleSignIn.instance;

  GoogleSignInAccount? _account;
  String? _accountEmail;
  String? _accountId;
  String? _folderId;
  DateTime? _lastBackupAt;
  GoogleDriveBackupFile? _lastBackupFile;
  String? _changeTokenAtLastBackup;
  bool _loaded = false;
  bool _isAutomaticBackupInProgress = false;
  bool _signInInitialized = false;
  Future<void>? _initializing;

  bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Whether the tutor has connected a Google account for Drive backup.
  bool get isConnected =>
      _accountEmail != null && _accountEmail!.trim().isNotEmpty;

  String? get accountEmail => _accountEmail;

  /// Automatic daily backup is always on while Drive is connected.
  ///
  /// There is deliberately no off switch in Settings, so it cannot be
  /// turned off by an accidental tap. Disconnecting Drive is the only
  /// way to stop automatic backups.
  bool get autoBackupEnabled => isConnected;
  DateTime? get lastBackupAt => _lastBackupAt;

  /// The backup file uploaded most recently in this session, if any.
  ///
  /// Settings merges this into the Stored Drive backups list so a backup
  /// that just finished (for example the automatic backup on app open)
  /// appears immediately, even if listing Drive again lags or fails.
  GoogleDriveBackupFile? get lastBackupFile => _lastBackupFile;

  /// True while an automatic (non-interactive) Drive backup is running.
  /// The UI listens to this to show a progress bar when a due backup runs
  /// immediately after the app is opened.
  bool get isAutomaticBackupInProgress => _isAutomaticBackupInProgress;

  /// Loads saved settings and, if previously connected, quietly restores the
  /// Google Sign-In session when the platform allows it.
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
    _loaded = true;
    notifyListeners();

    // Do not restore the Google Sign-In session here. On Android,
    // attemptLightweightAuthentication() can show the account chooser when
    // multiple authorized accounts are on the phone, which made it pop up
    // on every app start. Drive operations request a silent authorization
    // token for the saved account instead.
  }

  /// Re-reads saved Drive settings from the database and notifies listeners
  /// if anything changed.
  ///
  /// The midnight alarm/WorkManager backup runs in a background isolate
  /// with its own copy of this service, so it can update the saved
  /// last-backup time without this (UI) copy ever hearing about it.
  /// Calling this when the app resumes keeps Settings showing the real
  /// last backup instead of the value from when the app first opened.
  Future<void> reloadSettings() async {
    if (!_loaded) {
      await initialize();
      return;
    }
    final accountEmail = _nullIfBlank(await _db.getSetting(_accountEmailKey));
    final accountId = _nullIfBlank(await _db.getSetting(_accountIdKey));
    final folderId = _nullIfBlank(await _db.getSetting(_folderIdKey));
    final last = await _db.getSetting(_lastBackupKey);
    final lastBackupAt = DateTime.tryParse(last ?? '')?.toLocal();
    final changeToken = _nullIfBlank(await _db.getSetting(_changeTokenKey));
    if (accountEmail == _accountEmail &&
        accountId == _accountId &&
        folderId == _folderId &&
        lastBackupAt == _lastBackupAt &&
        changeToken == _changeTokenAtLastBackup) {
      return;
    }
    _accountEmail = accountEmail;
    _accountId = accountId;
    _folderId = folderId;
    _lastBackupAt = lastBackupAt;
    _changeTokenAtLastBackup = changeToken;
    notifyListeners();
  }

  /// Connects Google Drive, asking the tutor to choose an account and grant
  /// the `drive.file` scope. Automatic daily backup is always on while
  /// connected.
  ///
  /// On a fresh installation (no local ledger data yet), the latest Drive
  /// backup is restored automatically, so signing in is all the tutor has
  /// to do on a new device. Existing local data is never overwritten
  /// automatically.
  Future<GoogleDriveConnectResult> connect() async {
    await initialize();
    _requireSupportedPlatform();

    final account = await _authenticate();
    final authorization = await _authorize(account, interactive: true);
    if (authorization == null) {
      throw const GoogleDriveBackupException(
        'Google Drive permission was not granted.',
      );
    }

    _account = account;
    _accountEmail = account.email;
    _accountId = account.id;
    await _db.setSetting(_accountEmailKey, account.email);
    await _db.setSetting(_accountIdKey, account.id);
    notifyListeners();

    // Create/find the visible backup folder now, while the tutor is present,
    // so configuration or permission problems surface immediately.
    final api = drive.DriveApi(authorization.authClient(scopes: _scopes));
    final folderId = await _ensureFolder(api);

    // Fresh installation: restore the previous backup automatically.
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
      return GoogleDriveConnectResult(restoreError: _friendlyError(error));
    }
    return const GoogleDriveConnectResult();
  }

  /// Disconnects Google Drive and revokes BatchLedger's Drive grant.
  ///
  /// Backup files already in Drive are left untouched.
  Future<void> disconnect() async {
    await initialize();
    try {
      await _ensureSignInInitialized();
      await _signIn.disconnect();
    } catch (error) {
      debugPrint('Google Drive disconnect failed (${error.runtimeType})');
    }

    _account = null;
    _accountEmail = null;
    _accountId = null;
    _folderId = null;
    _lastBackupAt = null;
    _lastBackupFile = null;
    _changeTokenAtLastBackup = null;
    await _db.setSetting(_accountEmailKey, '');
    await _db.setSetting(_accountIdKey, '');
    await _db.setSetting(_folderIdKey, '');
    await _db.setSetting(_lastBackupKey, '');
    await _db.setSetting(_changeTokenKey, '');
    notifyListeners();
  }

  /// Lists BatchLedger backups in Drive, newest first.
  Future<List<GoogleDriveBackupFile>> listBackups({
    bool interactive = false,
  }) async {
    await initialize();
    if (!isConnected) return const <GoogleDriveBackupFile>[];
    final api = await _driveApi(interactive: interactive);
    final folderId = await _ensureFolder(api);
    return _listBackups(api, folderId);
  }

  /// Performs a manual backup now. This may show Google Sign-In UI if the
  /// previous grant needs to be renewed.
  Future<GoogleDriveBackupResult> backupNow() {
    return _performBackup(interactive: true);
  }

  /// Runs the daily backup if it is due and the ledger changed.
  ///
  /// This never starts an interactive sign-in flow, so it is safe to call on
  /// app startup. If authorization cannot be restored silently, it reports a
  /// skipped/failed result and the tutor can reconnect from Settings.
  Future<GoogleDriveBackupResult> backupIfDue() async {
    await initialize();
    if (!isConnected) {
      return const GoogleDriveBackupResult(
        GoogleDriveBackupStatus.notConnected,
        message: 'Google Drive is not connected.',
      );
    }
    if (!isGoogleDriveBackupDue(_lastBackupAt, DateTime.now())) {
      return const GoogleDriveBackupResult(
        GoogleDriveBackupStatus.skipped,
        message: 'Not yet due for a daily Google Drive backup.',
      );
    }
    final token = await _db.getChangeToken();
    if (token == _changeTokenAtLastBackup) {
      return const GoogleDriveBackupResult(
        GoogleDriveBackupStatus.skipped,
        message: 'No data changed since the last Google Drive backup.',
      );
    }
    return _performBackup(interactive: false);
  }

  /// Downloads [file] from Drive and restores it as the live database.
  ///
  /// [DbHelper.restoreBackupBytes] validates the file and keeps the previous
  /// database as a safety copy before replacing it.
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

    // Restoring replaces app_settings too. Reload Drive settings from the
    // restored database so the UI does not keep showing stale state.
    _loaded = false;
    _account = null;
    await initialize();
  }

  Future<GoogleDriveBackupResult> _performBackup({
    required bool interactive,
  }) async {
    if (!interactive && !_isAutomaticBackupInProgress) {
      _isAutomaticBackupInProgress = true;
      notifyListeners();
    }
    try {
      return await _performBackupInternal(interactive: interactive);
    } finally {
      if (!interactive && _isAutomaticBackupInProgress) {
        _isAutomaticBackupInProgress = false;
        notifyListeners();
      }
    }
  }

  Future<GoogleDriveBackupResult> _performBackupInternal({
    required bool interactive,
  }) async {
    await initialize();
    if (!isConnected) {
      return const GoogleDriveBackupResult(
        GoogleDriveBackupStatus.notConnected,
        message: 'Connect Google Drive first.',
      );
    }
    if (!await _db.hasData()) {
      return const GoogleDriveBackupResult(
        GoogleDriveBackupStatus.skipped,
        message: 'There is no ledger data to back up yet.',
      );
    }

    File? tempFile;
    try {
      final api = await _driveApi(interactive: interactive);
      final folderId = await _ensureFolder(api);

      final backupFile = await _db.createBackupFile();
      tempFile = backupFile;
      final bytes = await backupFile.readAsBytes();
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
      await _db.setSetting(_lastBackupKey, now.toUtc().toIso8601String());
      await _db.setSetting(_changeTokenKey, token);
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
    } finally {
      if (tempFile != null) {
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {}
      }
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
        // The folder may have been deleted or the account changed. Fall
        // through and find/create it again.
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

  /// Requests a Drive access token for the already-connected account
  /// without authentication UI.
  ///
  /// `attemptLightweightAuthentication()` can still show Android's account
  /// chooser when more than one Google account on the phone has authorized
  /// the app. That made the chooser appear on every app start because
  /// Settings lists Drive backups during startup. Authorization for the
  /// saved account with `promptIfUnauthorized: false` is truly silent: it
  /// either returns a token for the existing grant or returns null.
  Future<drive.DriveApi?> _silentDriveApiForSavedAccount() async {
    if (!Platform.isAndroid || _accountEmail == null) return null;
    await _ensureSignInInitialized();
    try {
      final tokenData = await gsi_platform.GoogleSignInPlatform.instance
          .clientAuthorizationTokensForScopes(
            gsi_platform.ClientAuthorizationTokensForScopesParameters(
              request: gsi_platform.AuthorizationRequestDetails(
                scopes: _scopes,
                userId: _accountId,
                email: _accountEmail,
                promptIfUnauthorized: false,
              ),
            ),
          );
      final accessToken = tokenData?.accessToken;
      if (accessToken == null || accessToken.isEmpty) return null;
      final credentials = gapis_auth.AccessCredentials(
        gapis_auth.AccessToken(
          'Bearer',
          accessToken,
          DateTime.now().toUtc().add(const Duration(minutes: 55)),
        ),
        null,
        _scopes,
      );
      return drive.DriveApi(
        gapis_auth.authenticatedClient(http.Client(), credentials),
      );
    } catch (error) {
      debugPrint(
        'Silent Google Drive authorization failed (${error.runtimeType})',
      );
      return null;
    }
  }

  Future<drive.DriveApi> _driveApi({required bool interactive}) async {
    _requireSupportedPlatform();
    if (!interactive) {
      final silentApi = await _silentDriveApiForSavedAccount();
      if (silentApi != null) return silentApi;
      throw const GoogleDriveBackupException(
        'Google Drive needs to be reconnected in Settings.',
      );
    }
    final silentApi = await _silentDriveApiForSavedAccount();
    if (silentApi != null) return silentApi;
    var account = _account;
    if (account == null && interactive) {
      account = await _authenticate();
    }
    if (account == null) {
      throw const GoogleDriveBackupException(
        'Google Drive needs to be reconnected in Settings.',
      );
    }

    // If the restored session is for a different account than the one saved
    // in settings, do not silently upload to the wrong Drive.
    final accountMismatch = _accountId != null
        ? account.id != _accountId
        : _accountEmail != null &&
              account.email.toLowerCase() != _accountEmail!.toLowerCase();
    if (accountMismatch) {
      if (!interactive) {
        throw const GoogleDriveBackupException(
          'Google Drive is signed in with a different account. '
          'Reconnect it in Settings.',
        );
      }
      _accountEmail = account.email;
      _accountId = account.id;
      _folderId = null;
      await _db.setSetting(_accountEmailKey, account.email);
      await _db.setSetting(_accountIdKey, account.id);
      await _db.setSetting(_folderIdKey, '');
      notifyListeners();
    }
    _account = account;

    final authorization = await _authorize(account, interactive: interactive);
    if (authorization == null) {
      throw const GoogleDriveBackupException(
        'Google Drive permission needs to be renewed in Settings.',
      );
    }
    return drive.DriveApi(authorization.authClient(scopes: _scopes));
  }

  Future<GoogleSignInAccount> _authenticate() async {
    await _ensureSignInInitialized();
    try {
      final account = await _signIn.authenticate(scopeHint: _scopes);
      _account = account;
      return account;
    } on GoogleSignInException catch (error) {
      throw GoogleDriveBackupException(_friendlySignInError(error));
    }
  }

  Future<GoogleSignInClientAuthorization?> _authorize(
    GoogleSignInAccount account, {
    required bool interactive,
  }) async {
    try {
      final existing = await account.authorizationClient.authorizationForScopes(
        _scopes,
      );
      if (existing != null || !interactive) return existing;
      return await account.authorizationClient.authorizeScopes(_scopes);
    } on GoogleSignInException catch (error) {
      throw GoogleDriveBackupException(_friendlySignInError(error));
    }
  }

  Future<void> _ensureSignInInitialized() async {
    if (_signInInitialized) return;
    _requireSupportedPlatform();
    await _signIn.initialize(
      clientId: Platform.isIOS && _iosClientId.isNotEmpty ? _iosClientId : null,
      serverClientId: _serverClientId.isNotEmpty ? _serverClientId : null,
    );
    _signInInitialized = true;
  }

  void _requireSupportedPlatform() {
    if (!isSupportedPlatform) {
      throw const GoogleDriveBackupException(
        'Google Drive backup is available on Android and iOS only.',
      );
    }
  }

  String _friendlyError(Object error) {
    if (error is GoogleDriveBackupException) return error.message;
    if (error is drive.DetailedApiRequestError) {
      final message = error.message ?? '';
      if (error.status == 401 || error.status == 403) {
        return 'Google Drive permission was denied. Reconnect Google Drive '
            'in Settings and try again.';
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
    if (error is SocketException) {
      return 'No internet connection. Google Drive backup will retry later.';
    }
    return error.toString();
  }

  String _friendlySignInError(GoogleSignInException error) {
    return switch (error.code) {
      GoogleSignInExceptionCode.canceled =>
        'Google Sign-In was cancelled. If you selected an account and it '
            'still cancelled, check the app\'s Google Cloud OAuth setup.',
      GoogleSignInExceptionCode.clientConfigurationError =>
        'Google Sign-In is not configured for this build yet. Check the '
            'Google Cloud OAuth client, package name and signing SHA-1.',
      GoogleSignInExceptionCode.providerConfigurationError =>
        'Google Sign-In is not configured correctly for this app yet.',
      _ =>
        error.description ??
            'Google Sign-In failed. Check your connection and try again.',
    };
  }

  static String? _nullIfBlank(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}
