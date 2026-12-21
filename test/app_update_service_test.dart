import 'package:batch_ledger/services/app_update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('version comparison handles v prefix and patch versions', () {
    expect(compareAppVersions('v1.0.4', '1.0.3'), greaterThan(0));
    expect(compareAppVersions('1.0.3', '1.0.3'), 0);
    expect(compareAppVersions('1.0.2', '1.0.3'), lessThan(0));
  });

  test('GitHub release parser chooses versioned BatchLedger APK', () {
    final update = parseGitHubRelease({
      'tag_name': 'v1.0.4',
      'body': 'Notes',
      'assets': [
        {
          'name': 'app-release.apk',
          'browser_download_url': 'https://github.com/ahmedfoyez786/batch_ledger/releases/download/v1.0.4/app-release.apk',
          'size': 10,
        },
        {
          'name': 'BatchLedger-v1.0.4.apk',
          'browser_download_url': 'https://github.com/ahmedfoyez786/batch_ledger/releases/download/v1.0.4/BatchLedger-v1.0.4.apk',
          'size': 20,
          'digest': 'sha256:ABC',
        },
      ],
    }, currentVersion: '1.0.3');
    expect(update, isNotNull);
    expect(update!.isUpdateAvailable, isTrue);
    expect(update.apkName, 'BatchLedger-v1.0.4.apk');
    expect(update.sha256Digest, 'abc');
  });

  test('GitHub release parser rejects non-GitHub download host', () {
    final update = parseGitHubRelease({
      'tag_name': 'v1.0.4',
      'assets': [
        {
          'name': 'BatchLedger-v1.0.4.apk',
          'browser_download_url': 'https://example.com/BatchLedger.apk',
          'size': 20,
        },
      ],
    }, currentVersion: '1.0.3');
    expect(update, isNull);
  });
}
