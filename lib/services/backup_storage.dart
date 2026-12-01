import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A file inside the folder the tutor chose for local backups.
class BackupFile {
  const BackupFile({
    required this.name,
    required this.size,
    required this.modified,
    this.uri,
    this.path,
  });

  final String name;
  final int size;
  final DateTime modified;

  /// `content://` document URI, set on Android.
  final String? uri;

  /// Absolute file path, set on iOS.
  final String? path;
}

/// A folder the tutor chose for local backups.
class BackupFolder {
  const BackupFolder({
    required this.location,
    required this.name,
    this.canWrite = true,
  });

  /// SAF tree URI on Android, absolute path on iOS.
  final String location;

  /// Human readable folder name, shown in Settings.
  final String name;

  /// Whether the picked folder accepts new files.
  final bool canWrite;
}

/// A problem that can be shown directly to the tutor.
class BackupStorageException implements Exception {
  const BackupStorageException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Reads and writes backup files in a folder the tutor picked.
///
/// On Android a folder is addressed by a Storage Access Framework tree URI
/// (`content://...`). `dart:io` cannot read or write those, so the work is
/// handed to the platform channel implemented in `MainActivity`. SAF also lets
/// the tutor pick a cloud folder (Google Drive, OneDrive, Dropbox, ...)
/// directly: the provider uploads whatever BatchLedger writes into it.
///
/// On iOS only the app's own Documents folder is writable, so that is used.
class BackupStorage {
  BackupStorage._();

  static const MethodChannel _channel = MethodChannel('batchledger/storage');

  /// Whether [location] is a Storage Access Framework tree URI.
  static bool isSafLocation(String location) =>
      location.startsWith('content://');

  /// Opens the system folder picker.
  ///
  /// Returns null when the tutor cancels the picker. Throws
  /// [BackupStorageException] when the folder cannot be used for backups.
  static Future<BackupFolder?> pickFolder() async {
    if (!Platform.isAndroid) {
      // iOS cannot write outside its own sandbox without security-scoped
      // bookmarks, so backups live in a "Backups" folder inside the app's
      // Documents folder. That folder is visible in the Files app
      // ("On My iPhone/iPad → BatchLedger → Backups") because
      // UIFileSharingEnabled is set in Info.plist.
      final documents = await getApplicationDocumentsDirectory();
      final backups = Directory(p.join(documents.path, 'Backups'));
      await backups.create(recursive: true);
      return BackupFolder(
        location: backups.path,
        name: 'BatchLedger → Backups (Files app)',
      );
    }

    Map<Object?, Object?>? raw;
    try {
      raw = await _channel.invokeMethod<Map<Object?, Object?>>('pickFolder');
    } on MissingPluginException {
      throw const BackupStorageException(
        'The folder picker is not available in this build.',
      );
    } on PlatformException catch (error) {
      throw BackupStorageException(
        error.message ?? 'Could not open the folder picker.',
      );
    }
    if (raw == null) return null;

    final folder = BackupFolder(
      location: raw['uri'] as String? ?? '',
      name: raw['name'] as String? ?? 'Selected folder',
      canWrite: raw['canWrite'] as bool? ?? true,
    );
    if (folder.location.isEmpty) {
      throw const BackupStorageException(
        'Could not read the folder location. Choose another folder.',
      );
    }
    if (!folder.canWrite && !await _probeWrite(folder)) {
      throw BackupStorageException(
        'BatchLedger cannot save files in "${folder.name}". '
        'Choose a folder you can write to.',
      );
    }
    return folder;
  }

  /// Proves the folder really accepts new files.
  ///
  /// Only used when the provider did not advertise write support, which some
  /// third-party providers forget to do.
  static Future<bool> _probeWrite(BackupFolder folder) async {
    try {
      final probe = await write(
        folder.location,
        'batchledger_write_test.tmp',
        Uint8List.fromList(<int>[0]),
      );
      await delete(probe);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Lists the files inside [location].
  static Future<List<BackupFile>> list(String location) async {
    if (!isSafLocation(location)) {
      final directory = Directory(location);
      if (!await directory.exists()) return const <BackupFile>[];
      final files = <BackupFile>[];
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        files.add(
          BackupFile(
            name: p.basename(entity.path),
            path: entity.path,
            size: stat.size,
            modified: stat.modified,
          ),
        );
      }
      return files;
    }

    final raw = await _invoke('listFiles', {'uri': location});
    if (raw is! List) return const <BackupFile>[];
    return raw.map(_fileFrom).whereType<BackupFile>().toList(growable: false);
  }

  /// Writes [bytes] as [name] inside [location], replacing an existing file
  /// with the same name.
  static Future<BackupFile> write(
    String location,
    String name,
    Uint8List bytes,
  ) async {
    if (!isSafLocation(location)) {
      final target = File(p.join(location, name));
      await target.writeAsBytes(bytes, flush: true);
      final stat = await target.stat();
      return BackupFile(
        name: name,
        path: target.path,
        size: stat.size,
        modified: stat.modified,
      );
    }

    final raw = await _invoke('writeFile', {
      'uri': location,
      'name': name,
      'bytes': bytes,
    });
    final file = _fileFrom(raw);
    if (file == null) {
      throw const BackupStorageException(
        'The backup was written but the folder did not report it back.',
      );
    }
    return file;
  }

  /// Reads the bytes of a backup file.
  static Future<Uint8List> read(BackupFile file) async {
    final uri = file.uri;
    if (uri != null) {
      final raw = await _invoke('readFile', {'uri': uri});
      if (raw is Uint8List) return raw;
      if (raw is List<int>) return Uint8List.fromList(raw);
      throw const BackupStorageException('Could not read that backup file.');
    }
    final path = file.path;
    if (path == null) {
      throw const BackupStorageException('Could not read that backup file.');
    }
    return File(path).readAsBytes();
  }

  /// Deletes a backup file.
  static Future<void> delete(BackupFile file) async {
    final uri = file.uri;
    if (uri != null) {
      await _invoke('deleteFile', {'uri': uri});
      return;
    }
    final path = file.path;
    if (path == null) return;
    final target = File(path);
    if (await target.exists()) await target.delete();
  }

  static BackupFile? _fileFrom(Object? raw) {
    if (raw is! Map) return null;
    final map = raw.cast<Object?, Object?>();
    final name = map['name'] as String?;
    if (name == null || name.isEmpty) return null;
    final modified = (map['modified'] as num?)?.toInt() ?? 0;
    return BackupFile(
      name: name,
      uri: map['uri'] as String?,
      path: map['path'] as String?,
      size: (map['size'] as num?)?.toInt() ?? 0,
      modified: DateTime.fromMillisecondsSinceEpoch(modified),
    );
  }

  static Future<Object?> _invoke(
    String method,
    Map<String, Object?> arguments,
  ) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      throw const BackupStorageException(
        'Folder access is not available in this build.',
      );
    } on PlatformException catch (error) {
      throw BackupStorageException(
        error.message ?? 'Could not access the backup folder.',
      );
    }
  }
}
