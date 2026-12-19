import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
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
  defaultValue:
      '1023205159824-ml9v124ajo4d1heflj5uf38ejpef5eqp.apps.googleusercontent.com',
);
const String _iosClientId = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');

const String _accountEmailKey = 'google_drive_account_email';
const String _accountIdKey = 'google_drive_account_id';
const String _folderIdKey = 'google_drive_folder_id';
const String _autoBackupKey = 'google_drive_auto_backup';
const String _lastBackupKey = 'google_drive_last_backup_at';
const String _changeTokenKey = 'google_drive_change_token';

/// Folder created in the tutor's My Drive for BatchLedger backups.
const String googleDriveBackupFolderName = 'BatchLedger Backups';

/// Maximum number of Drive backup files to keep.
const int maxGoogleDriveBackups = 5;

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
  bool _autoBackupEnabled = false;
  DateTime? _lastBackupAt;
  String? _changeTokenAtLastBackup;
  bool _loaded = false;
  bool _signInInitialized = false;
  Future<void>? _initializing;

  bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Whether the tutor has connected a Google account for Drive backup.
  bool get isConnected =>
      _accountEmail != null && _accountEmail!.trim().isNotEmpty;

  String? get accountEmail => _accountEmail;
  bool get autoBackupEnabled => _autoBackupEnabled;
  DateTime? get lastBackupAt => _lastBackupAt;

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
    _autoBackupEnabled = (await _db.getSetting(_autoBackupKey)) == '1';
    final last = await _db.getSetting(_lastBackupKey);
    _lastBackupAt = DateTime.tryParse(last ?? '')?.toLocal();
    _changeTokenAtLastBackup = _nullIfBlank(
      await _db.getSetting(_changeTokenKey),
    );
    _loaded = true;
    notifyListeners();

    if (isConnected && isSupportedPlatform) {
      try {
        await _restoreSession();
      } catch (error) {
        // Keep the connected state visible. A later manual action can show a
        // useful reconnect message if the grant really has gone away.
        debugPrint('Could not restore Google Drive session: $error');
      }
    }
  }

  /// Connects Google Drive, asking the tutor to choose an account and grant
  /// the `drive.file` scope. Automatic daily backup is turned on.
  Future<void> connect() async {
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
    _autoBackupEnabled = true;
    await _db.setSetting(_accountEmailKey, account.email);
    await _db.setSetting(_accountIdKey, account.id);
    await _db.setSetting(_autoBackupKey, '1');
    notifyListeners();

    // Create/find the visible backup folder now, while the tutor is present,
    // so configuration or permission problems surface immediately.
    final api = drive.DriveApi(authorization.authClient(scopes: _scopes));
    await _ensureFolder(api);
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
      debugPrint('Google Drive disconnect failed: $error');
    }

    _account = null;
    _accountEmail = null;
    _accountId = null;
    _folderId = null;
    _autoBackupEnabled = false;
    _lastBackupAt = null;
    _changeTokenAtLastBackup = null;
    await _db.setSetting(_accountEmailKey, '');
    await _db.setSetting(_accountIdKey, '');
    await _db.setSetting(_folderIdKey, '');
    await _db.setSetting(_autoBackupKey, '0');
    await _db.setSetting(_lastBackupKey, '');
    await _db.setSetting(_changeTokenKey, '');
    notifyListeners();
  }

  Future<void> setAutoBackupEnabled(bool enabled) async {
    await initialize();
    _autoBackupEnabled = enabled;
    await _db.setSetting(_autoBackupKey, enabled ? '1' : '0');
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
    if (!_autoBackupEnabled) {
      return const GoogleDriveBackupResult(
        GoogleDriveBackupStatus.skipped,
        message: 'Automatic Google Drive backup is off.',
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
    final media = await api.files.get(
      file.id,
      downloadOptions: drive.DownloadOptions.fullMedia,
    ) as drive.Media;

    final bytes = BytesBuilder(copy: false);
    await for (final chunk in media.stream) {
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
      _changeTokenAtLastBackup = token;
      await _db.setSetting(_lastBackupKey, now.toUtc().toIso8601String());
      await _db.setSetting(_changeTokenKey, token);
      notifyListeners();

      try {
        await _enforceRetention(api, folderId);
      } catch (error) {
        debugPrint('Google Drive backup retention failed: $error');
      }

      return GoogleDriveBackupResult(
        GoogleDriveBackupStatus.backedUp,
        message: 'Google Drive backup saved.',
        fileName: uploaded.name ?? name,
        bytes: int.tryParse(uploaded.size ?? '') ?? bytes.length,
      );
    } catch (error, stack) {
      debugPrint('Google Drive backup failed: $error\n$stack');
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
          "and name contains 'batchledger_backup_'",
      spaces: 'drive',
      orderBy: 'modifiedTime desc',
      pageSize: 100,
      $fields: 'files(id,name,size,modifiedTime,createdTime)',
    );

    final files = <GoogleDriveBackupFile>[];
    for (final file in result.files ?? const <drive.File>[]) {
      final id = file.id;
      final name = file.name;
      if (id == null || name == null || !name.endsWith('.db')) continue;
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
        debugPrint('Could not delete old Drive backup ${file.name}: $error');
      }
    }
  }

  Future<String> _ensureFolder(drive.DriveApi api) async {
    final savedId = _folderId;
    if (savedId != null && savedId.isNotEmpty) {
      try {
        final existing = await api.files.get(
          savedId,
          $fields: 'id,name,mimeType,trashed',
        ) as drive.File;
        if (existing.id != null && existing.trashed != true) {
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
          'and trashed = false',
      spaces: 'drive',
      pageSize: 10,
      $fields: 'files(id,name,modifiedTime)',
    );
    final existing = found.files?.where((file) => file.id != null).firstOrNull;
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
    _requireSupportedPlatform();
    var account = _account ?? await _restoreSession();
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

  Future<GoogleSignInAccount?> _restoreSession() async {
    await _ensureSignInInitialized();
    final future = _signIn.attemptLightweightAuthentication();
    if (future == null) return _account;
    final account = await future;
    if (account != null) _account = account;
    return account;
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
