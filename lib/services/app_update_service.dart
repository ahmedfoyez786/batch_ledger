import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.apkName,
    required this.downloadUrl,
    required this.sizeBytes,
    this.sha256Digest,
    this.releaseNotes,
  });

  final String currentVersion;
  final String latestVersion;
  final String apkName;
  final Uri downloadUrl;
  final int sizeBytes;
  final String? sha256Digest;
  final String? releaseNotes;

  bool get isUpdateAvailable =>
      compareAppVersions(latestVersion, currentVersion) > 0;
}

class AppUpdateException implements Exception {
  const AppUpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

List<int> parseAppVersion(String version) {
  final clean = version.trim().replaceFirst(RegExp(r'^[vV]'), '');
  final core = clean.split('+').first.split('-').first;
  final parts = core.split('.');
  return List<int>.generate(3, (index) {
    if (index >= parts.length) return 0;
    return int.tryParse(parts[index]) ?? 0;
  });
}

int compareAppVersions(String a, String b) {
  final left = parseAppVersion(a);
  final right = parseAppVersion(b);
  for (var i = 0; i < 3; i++) {
    if (left[i] != right[i]) return left[i].compareTo(right[i]);
  }
  return 0;
}

AppUpdateInfo? parseGitHubRelease(
  Map<String, dynamic> json, {
  required String currentVersion,
}) {
  final tag = (json['tag_name'] as String?)?.trim();
  if (tag == null || tag.isEmpty) return null;
  final latestVersion = tag.replaceFirst(RegExp(r'^[vV]'), '');
  final assets = json['assets'];
  if (assets is! List) return null;

  Map<String, dynamic>? chosen;
  for (final raw in assets) {
    if (raw is! Map) continue;
    final asset = Map<String, dynamic>.from(raw);
    final name = asset['name'] as String?;
    if (name == null || !name.toLowerCase().endsWith('.apk')) continue;
    if (name == 'BatchLedger-v$latestVersion.apk') {
      chosen = asset;
      break;
    }
    chosen ??= asset;
  }
  if (chosen == null) return null;

  final name = chosen['name'] as String;
  final url = Uri.tryParse(chosen['browser_download_url'] as String? ?? '');
  if (url == null || url.scheme != 'https' || url.host != 'github.com') {
    return null;
  }
  final digest = chosen['digest'] as String?;
  return AppUpdateInfo(
    currentVersion: currentVersion,
    latestVersion: latestVersion,
    apkName: name,
    downloadUrl: url,
    sizeBytes: (chosen['size'] as num?)?.toInt() ?? 0,
    sha256Digest: digest != null && digest.startsWith('sha256:')
        ? digest.substring('sha256:'.length).toLowerCase()
        : null,
    releaseNotes: (json['body'] as String?)?.trim(),
  );
}

class AppUpdateService {
  AppUpdateService({http.Client? client}) : _client = client ?? http.Client();

  static const _channel = MethodChannel('batchledger/app_update');
  static final _latestReleaseUri = Uri.parse(
    'https://api.github.com/repos/ahmedfoyez786/batch_ledger/releases/latest',
  );

  final http.Client _client;

  Future<AppUpdateInfo?> checkForUpdate() async {
    if (!Platform.isAndroid) return null;
    final packageInfo = await PackageInfo.fromPlatform();
    final response = await _client
        .get(
          _latestReleaseUri,
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'BatchLedger-Android',
            'X-GitHub-Api-Version': '2022-11-28',
          },
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw AppUpdateException(
        'Could not check for updates (GitHub returned ${response.statusCode}).',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw const AppUpdateException('Could not read update information.');
    }
    return parseGitHubRelease(
      Map<String, dynamic>.from(decoded),
      currentVersion: packageInfo.version,
    );
  }

  Future<bool> canInstallPackages() async {
    if (!Platform.isAndroid) return false;
    return await _channel.invokeMethod<bool>('canInstallPackages') ?? false;
  }

  Future<void> openInstallSettings() async {
    await _channel.invokeMethod<void>('openInstallSettings');
  }

  Future<File> downloadUpdate(
    AppUpdateInfo update, {
    void Function(double progress)? onProgress,
  }) async {
    final supportDir = await getApplicationSupportDirectory();
    final updateDir = Directory(p.join(supportDir.path, 'updates'));
    await updateDir.create(recursive: true);
    final destination = File(p.join(updateDir.path, update.apkName));
    final partial = File('${destination.path}.part');

    final request = http.Request('GET', update.downloadUrl)
      ..headers['User-Agent'] = 'BatchLedger-Android';
    final response = await _client
        .send(request)
        .timeout(const Duration(minutes: 5));
    if (response.statusCode != 200) {
      throw AppUpdateException(
        'Update download failed (GitHub returned ${response.statusCode}).',
      );
    }

    final total = response.contentLength ?? update.sizeBytes;
    var received = 0;
    final sink = partial.openWrite();
    try {
      await for (final chunk in response.stream) {
        received += chunk.length;
        sink.add(chunk);
        if (total > 0) onProgress?.call(received / total);
      }
    } finally {
      await sink.close();
    }

    if (update.sizeBytes > 0 && received != update.sizeBytes) {
      await partial.delete().catchError((_) => partial);
      throw const AppUpdateException(
        'The downloaded update was incomplete. Please try again.',
      );
    }
    if (update.sha256Digest != null) {
      final digest = await sha256.bind(partial.openRead()).first;
      if (digest.toString().toLowerCase() != update.sha256Digest) {
        await partial.delete().catchError((_) => partial);
        throw const AppUpdateException(
          'The downloaded update failed its safety check. Please try again.',
        );
      }
    }
    if (await destination.exists()) await destination.delete();
    return partial.rename(destination.path);
  }

  Future<void> installUpdate(File apk) async {
    await _channel.invokeMethod<void>('installApk', {'path': apk.path});
  }
}
