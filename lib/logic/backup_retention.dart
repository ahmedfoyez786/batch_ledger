/// Metadata for one backup stored in Google Drive.
///
/// Kept free of Google API types so retention rules can be unit tested without
/// a network or Flutter plugin.
class BackupFileInfo {
  const BackupFileInfo({
    required this.id,
    required this.name,
    required this.modifiedTime,
    this.size,
  });

  final String id;
  final String name;
  final DateTime modifiedTime;
  final int? size;

  @override
  String toString() => 'BackupFileInfo($id, $name, $modifiedTime)';
}

/// Decides which remote backups can be deleted.
///
/// The newest [keepDaily] backups are always kept. On top of that, the newest
/// backup from every calendar month is kept forever, so a tutor who has used
/// BatchLedger for years still has one snapshot from each month even after the
/// rolling daily window has moved past it.
///
/// Returns the files that are safe to delete, oldest first.
List<BackupFileInfo> selectBackupsToDelete(
  List<BackupFileInfo> files, {
  int keepDaily = 30,
}) {
  if (files.isEmpty) return const <BackupFileInfo>[];

  final newestFirst = List<BackupFileInfo>.of(files)
    ..sort((a, b) => b.modifiedTime.compareTo(a.modifiedTime));

  final keep = <String>{};
  for (var i = 0; i < newestFirst.length && i < keepDaily; i++) {
    keep.add(newestFirst[i].id);
  }

  final seenMonths = <String>{};
  for (final file in newestFirst) {
    final monthKey =
        '${file.modifiedTime.year}-'
        '${file.modifiedTime.month.toString().padLeft(2, '0')}';
    if (seenMonths.add(monthKey)) keep.add(file.id);
  }

  final toDelete = newestFirst
      .where((file) => !keep.contains(file.id))
      .toList()
    ..sort((a, b) => a.modifiedTime.compareTo(b.modifiedTime));
  return toDelete;
}
