import 'package:batch_ledger/logic/backup_retention.dart';
import 'package:flutter_test/flutter_test.dart';

BackupFileInfo file({
  required String id,
  required DateTime modifiedTime,
}) {
  return BackupFileInfo(
    id: id,
    name: 'batchledger_${modifiedTime.year}_${modifiedTime.month}_${modifiedTime.day}.db',
    modifiedTime: modifiedTime,
    size: 1000,
  );
}

void main() {
  group('selectBackupsToDelete', () {
    test('returns empty for no files', () {
      expect(selectBackupsToDelete([]), isEmpty);
    });

    test('keeps up to keepDaily newest backups', () {
      // 35 backups all within November 2026 (same month key).
      final now = DateTime(2026, 11, 15, 12);
      final files = List.generate(
        35,
        (i) => file(
          id: 'f$i',
          modifiedTime: now.subtract(Duration(hours: i)),
        ),
      );

      final deletes = selectBackupsToDelete(files);

      // keepDaily=30 keeps the 30 newest; month retention adds nothing new.
      expect(deletes.length, 5);
      expect(deletes.map((f) => f.id), ['f34', 'f33', 'f32', 'f31', 'f30']);
    });

    test('keeps the newest backup from every month forever', () {
      // 30 November backups fill the daily window, plus two backups each in
      // October and September. The daily window keeps all 30 November files;
      // month retention must keep the newest October and September backups
      // even though they fall outside the 30-daily window.
      final files = <BackupFileInfo>[
        // November 2026 — 30 backups, days 1..30 (newest first: nov30..nov01)
        for (var d = 30; d >= 1; d--)
          file(id: 'nov${d.toString().padLeft(2, '0')}', modifiedTime: DateTime(2026, 11, d)),
        // October 2026
        file(id: 'oct-newest', modifiedTime: DateTime(2026, 10, 15)),
        file(id: 'oct-older', modifiedTime: DateTime(2026, 10, 10)),
        // September 2026
        file(id: 'sep-newest', modifiedTime: DateTime(2026, 9, 5)),
        file(id: 'sep-older', modifiedTime: DateTime(2026, 9, 1)),
      ];

      final deletes = selectBackupsToDelete(files);

      final deleteIds = deletes.map((f) => f.id).toSet();
      // Only the older October and September backups are deleted.
      expect(deletes.length, 2);
      expect(deleteIds.contains('oct-older'), isTrue);
      expect(deleteIds.contains('sep-older'), isTrue);
      expect(deleteIds.contains('oct-newest'), isFalse);
      expect(deleteIds.contains('sep-newest'), isFalse);
      // Every November backup is within the daily window, so none deleted.
      expect(deleteIds.any((id) => id.startsWith('nov')), isFalse);
    });

    test('returns deletions oldest first', () {
      // 32 backups within December 2026 (same month key).
      final now = DateTime(2026, 12, 15, 12);
      final files = List.generate(
        32,
        (i) => file(
          id: 'f$i',
          modifiedTime: now.subtract(Duration(hours: i)),
        ),
      );

      final deletes = selectBackupsToDelete(files);

      // keepDaily=30 keeps f0..f29; deletes f30, f31 (oldest first).
      expect(deletes.length, 2);
      expect(deletes.map((f) => f.id), ['f31', 'f30']);
    });
  });
}
