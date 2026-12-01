import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' hide Batch;

import '../models/batch.dart';
import '../models/payment.dart';
import '../models/student.dart';

/// Owns the on-device SQLite database: schema, CRUD, settings and backup.
class DbHelper {
  DbHelper._();

  static final DbHelper instance = DbHelper._();

  static const String dbName = 'batchledger.db';
  static const int _schemaVersion = 1;
  static const Set<String> _requiredTables = {'batches', 'students', 'payments'};

  Database? _db;
  Future<Database>? _opening;

  Future<Database> get database {
    final existing = _db;
    if (existing != null) return Future<Database>.value(existing);
    return _opening ??= _openShared();
  }

  Future<Database> _openShared() async {
    try {
      final db = await _open();
      _db = db;
      return db;
    } finally {
      _opening = null;
    }
  }

  Future<Database> _open() async {
    final path = await _databasePath();
    return openDatabase(
      path,
      version: _schemaVersion,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: _createSchema,
    );
  }

  /// Where the live database lives.
  ///
  /// Android keeps sqflite's default location. iOS keeps the file in
  /// Application Support instead of Documents, because Documents is exposed to
  /// the Files app so the tutor can manage backup files there — the live
  /// database must never be deletable from the Files app.
  Future<String> _databasePath() async {
    final legacy = p.join(await getDatabasesPath(), dbName);
    if (!Platform.isIOS) return legacy;

    try {
      final support = await getApplicationSupportDirectory();
      await support.create(recursive: true);
      final target = p.join(support.path, dbName);
      if (await File(target).exists()) return target;
      if (!await File(legacy).exists()) return target;

      final moved = await _moveIosDatabase(legacy, target);
      return moved ? target : legacy;
    } catch (error) {
      debugPrint('Could not prepare the iOS database folder: $error');
      return legacy;
    }
  }

  /// Moves a database created by an earlier iOS build out of Documents.
  ///
  /// The copy is staged next to the target and renamed into place, so an
  /// interrupted move can never leave a half-written database behind. On
  /// failure the caller keeps using the old path, so no data is lost.
  Future<bool> _moveIosDatabase(String legacyPath, String target) async {
    final staged = File('$target.migrating');
    try {
      await File(legacyPath).copy(staged.path);
      for (final suffix in const ['-wal', '-shm']) {
        final sidecar = File('$legacyPath$suffix');
        if (await sidecar.exists()) {
          await sidecar.copy('${staged.path}$suffix');
        }
      }
      await staged.rename(target);
      for (final suffix in const ['-wal', '-shm']) {
        final sidecar = File('${staged.path}$suffix');
        if (await sidecar.exists()) {
          await sidecar.rename('$target$suffix');
        }
      }
      for (final suffix in const ['', '-wal', '-shm']) {
        final file = File('$legacyPath$suffix');
        if (await file.exists()) await file.delete();
      }
      return true;
    } catch (error) {
      debugPrint('Could not move the iOS database: $error');
      try {
        if (await staged.exists()) await staged.delete();
      } catch (_) {}
      return false;
    }
  }

  Future<void> _createSchema(Database db, int version) async {
    final batch = db.batch();
    batch.execute('''
      CREATE TABLE batches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        default_fee REAL NOT NULL,
        schedule TEXT,
        created_at TEXT NOT NULL
      )
    ''');
    batch.execute('''
      CREATE TABLE students (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        batch_id INTEGER NOT NULL REFERENCES batches(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        whatsapp_number TEXT NOT NULL,
        monthly_fee REAL NOT NULL,
        joining_year INTEGER NOT NULL,
        joining_month INTEGER NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1
      )
    ''');
    batch.execute('''
      CREATE TABLE payments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        student_id INTEGER NOT NULL REFERENCES students(id) ON DELETE CASCADE,
        year INTEGER NOT NULL,
        month INTEGER NOT NULL,
        amount_paid REAL NOT NULL,
        payment_date TEXT NOT NULL,
        note TEXT
      )
    ''');
    batch.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    batch.execute('CREATE INDEX idx_students_batch ON students(batch_id)');
    batch.execute(
      'CREATE INDEX idx_payments_student_year ON payments(student_id, year)',
    );
    await batch.commit(noResult: true);
  }

  // ---------------------------------------------------------------- batches

  Future<List<Batch>> getBatches() async {
    final db = await database;
    final rows = await db.query('batches', orderBy: 'name COLLATE NOCASE ASC');
    return rows.map(Batch.fromMap).toList();
  }

  Future<int> insertBatch(Batch batch) async {
    final db = await database;
    return db.insert('batches', batch.toMap());
  }

  Future<void> updateBatch(Batch batch) async {
    final db = await database;
    final values = batch.toMap()..remove('id');
    await db.update('batches', values, where: 'id = ?', whereArgs: [batch.id]);
  }

  Future<void> deleteBatch(int id) async {
    final db = await database;
    await db.delete('batches', where: 'id = ?', whereArgs: [id]);
  }

  // --------------------------------------------------------------- students

  Future<List<Student>> getStudents({int? batchId}) async {
    final db = await database;
    final rows = await db.query(
      'students',
      where: batchId == null ? null : 'batch_id = ?',
      whereArgs: batchId == null ? null : [batchId],
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(Student.fromMap).toList();
  }

  Future<int> insertStudent(Student student) async {
    final db = await database;
    return db.insert('students', student.toMap());
  }

  Future<void> updateStudent(Student student) async {
    final db = await database;
    final values = student.toMap()..remove('id');
    await db.update('students', values, where: 'id = ?', whereArgs: [student.id]);
  }

  Future<void> deleteStudent(int id) async {
    final db = await database;
    await db.delete('students', where: 'id = ?', whereArgs: [id]);
  }

  // --------------------------------------------------------------- payments

  Future<List<Payment>> getPayments({int? studentId, int? year}) async {
    final db = await database;
    final clauses = <String>[];
    final args = <Object?>[];
    if (studentId != null) {
      clauses.add('student_id = ?');
      args.add(studentId);
    }
    if (year != null) {
      clauses.add('year = ?');
      args.add(year);
    }
    final rows = await db.query(
      'payments',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'payment_date DESC, id DESC',
    );
    return rows.map(Payment.fromMap).toList();
  }

  Future<int> insertPayment(Payment payment) async {
    final db = await database;
    return db.insert('payments', payment.toMap());
  }

  Future<void> deletePayment(int id) async {
    final db = await database;
    await db.delete('payments', where: 'id = ?', whereArgs: [id]);
  }

  // --------------------------------------------------------------- settings

  Future<String?> getSetting(String key) async {
    final db = await database;
    final rows = await db.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      'app_settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ------------------------------------------------------- backup / restore

  /// Returns a change token based on the maximum row id in each table.
  ///
  /// The token changes whenever data is added or deleted, so callers can
  /// detect whether the ledger changed since a previous backup.
  Future<String> getChangeToken() async {
    final db = await database;
    final batchMax = await _maxId(db, 'batches');
    final studentMax = await _maxId(db, 'students');
    final paymentMax = await _maxId(db, 'payments');
    return 'b:$batchMax|s:$studentMax|p:$paymentMax';
  }

  Future<int> _maxId(Database db, String table) async {
    final rows = await db.rawQuery('SELECT MAX(id) AS mx FROM $table');
    return rows.isEmpty ? 0 : (rows.first['mx'] as int? ?? 0);
  }

  /// Whether the ledger contains anything worth backing up.
  ///
  /// Settings alone do not count, so a fresh installation never uploads an
  /// empty database over a tutor's real history.
  Future<bool> hasData() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT
        (SELECT COUNT(*) FROM batches) +
        (SELECT COUNT(*) FROM students) +
        (SELECT COUNT(*) FROM payments) AS total
    ''');
    final total = rows.isEmpty ? 0 : (rows.first['total'] as int? ?? 0);
    return total > 0;
  }

  /// Copies the live database to a shareable file in the cache directory.
  ///
  /// The WAL is checkpointed first so the copy is always complete even when
  /// the database uses write-ahead logging.
  Future<File> createBackupFile() async {
    final db = await database;
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');

    final directory = await getTemporaryDirectory();
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final target = File(p.join(directory.path, 'batchledger_backup_$stamp.db'));
    final bytes = await File(db.path).readAsBytes();
    await target.writeAsBytes(bytes, flush: true);
    return target;
  }

  /// Replaces the live database with [sourcePath] after validating it.
  ///
  /// The previous database is kept as `<db>.before-restore.bak` so a wrong
  /// file can never destroy the tutor's records.
  Future<void> restoreBackup(String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw const FileSystemException('The selected backup file is missing.');
    }

    final db = await database;
    if (p.equals(p.normalize(source.path), p.normalize(db.path))) {
      throw const FormatException('That file is already the active database.');
    }

    await _validateBackup(source.path);
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');

    final livePath = db.path;
    await db.close();
    _db = null;

    try {
      final live = File(livePath);
      if (await live.exists()) {
        final safety = File('$livePath.before-restore.bak');
        if (await safety.exists()) await safety.delete();
        await live.copy(safety.path);
      }
      for (final suffix in const ['-wal', '-shm']) {
        final sidecar = File('$livePath$suffix');
        if (await sidecar.exists()) await sidecar.delete();
      }
      await source.copy(livePath);
    } finally {
      // Re-open so the app is never left without a database handle.
      await database;
    }
  }

  /// Restores a backup that reached the app as raw bytes.
  ///
  /// Android's system file picker returns a `content://` URI, which `dart:io`
  /// cannot open, so the bytes are staged in a temporary file and restored
  /// exactly like [restoreBackup].
  Future<void> restoreBackupBytes(Uint8List bytes) async {
    final directory = await getTemporaryDirectory();
    final staged = File(
      p.join(
        directory.path,
        'batchledger_restore_${DateTime.now().microsecondsSinceEpoch}.db',
      ),
    );
    await staged.writeAsBytes(bytes, flush: true);
    try {
      await restoreBackup(staged.path);
    } finally {
      try {
        if (await staged.exists()) await staged.delete();
      } catch (_) {}
    }
  }

  Future<void> _validateBackup(String path) async {
    Database? probe;
    try {
      probe = await openDatabase(path, readOnly: true);
      final rows = await probe.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tables = rows.map((row) => row['name']).whereType<String>().toSet();
      if (!tables.containsAll(_requiredTables)) {
        throw const FormatException(
          'That file is not a BatchLedger backup (tables missing).',
        );
      }
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('That file is not a valid BatchLedger backup.');
    } finally {
      if (probe != null) await probe.close();
    }
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
