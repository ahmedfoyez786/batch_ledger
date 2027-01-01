import 'package:flutter/foundation.dart';
import 'package:sqflite_common/sqflite.dart' hide Batch;

import 'db_factory.dart';

import '../models/batch.dart';
import '../models/payment.dart';
import '../models/student.dart';

/// Owns the in-browser SQLite database: schema, CRUD, settings and backup.
///
/// Web version of the Android DbHelper: same schema and same `.db` backup
/// format, stored in IndexedDB via SQLite compiled to WebAssembly.
class DbHelper {
  DbHelper._();

  static final DbHelper instance = DbHelper._();

  static const String dbName = 'batchledger.db';

  /// Refuse absurdly large restore files before loading/copying them.
  ///
  /// A tutor ledger should normally be far below this size. The limit still
  /// leaves generous room for many years of students and payments while
  /// preventing a crafted file from exhausting memory or storage.
  static const int maxBackupBytes = 50 * 1024 * 1024;

  static const int _schemaVersion = 1;
  static const String _dataRevisionKey = 'data_revision';
  static const Map<String, Set<String>> _requiredColumns = {
    'batches': {'id', 'name', 'default_fee', 'schedule', 'created_at'},
    'students': {
      'id',
      'batch_id',
      'name',
      'whatsapp_number',
      'monthly_fee',
      'joining_year',
      'joining_month',
      'is_active',
    },
    'payments': {
      'id',
      'student_id',
      'year',
      'month',
      'amount_paid',
      'payment_date',
      'note',
    },
    'app_settings': {'key', 'value'},
  };

  /// Account/device-specific settings that must never travel inside an
  /// exported backup. They are removed from backup copies and are preserved
  /// from the current device when a backup is restored.
  static const Set<String> _deviceSettingKeys = {
    'google_drive_account_email',
    'google_drive_account_id',
    'google_drive_folder_id',
    'google_drive_last_backup_at',
    'google_drive_change_token',
    'google_drive_restore_pending',
    'local_backup_folder',
    'local_backup_folder_name',
    'local_auto_backup',
    'local_last_backup_at',
    'local_change_token',
  };

  Database? _db;
  Future<Database>? _opening;

  /// Test hook: unit tests on the Dart VM inject `databaseFactoryFfi`.
  /// On the web this stays null and the IndexedDB-backed factory is used.
  static DatabaseFactory? debugFactory;

  DatabaseFactory get factory => debugFactory ?? platformDatabaseFactory;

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

  Future<Database> _open() {
    return factory.openDatabase(
      dbName,
      options: OpenDatabaseOptions(
        version: _schemaVersion,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: _createSchema,
      ),
    );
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
    return db.transaction((txn) async {
      final id = await txn.insert('batches', batch.toMap());
      await _bumpDataRevision(txn);
      return id;
    });
  }

  Future<void> updateBatch(Batch batch) async {
    final db = await database;
    final values = batch.toMap()..remove('id');
    await db.transaction((txn) async {
      final changed = await txn.update(
        'batches',
        values,
        where: 'id = ?',
        whereArgs: [batch.id],
      );
      if (changed > 0) await _bumpDataRevision(txn);
    });
  }

  Future<void> deleteBatch(int id) async {
    final db = await database;
    await db.transaction((txn) async {
      final changed = await txn.delete(
        'batches',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) await _bumpDataRevision(txn);
    });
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
    return db.transaction((txn) async {
      final id = await txn.insert('students', student.toMap());
      await _bumpDataRevision(txn);
      return id;
    });
  }

  Future<void> updateStudent(Student student) async {
    final db = await database;
    final values = student.toMap()..remove('id');
    await db.transaction((txn) async {
      final changed = await txn.update(
        'students',
        values,
        where: 'id = ?',
        whereArgs: [student.id],
      );
      if (changed > 0) await _bumpDataRevision(txn);
    });
  }

  Future<void> deleteStudent(int id) async {
    final db = await database;
    await db.transaction((txn) async {
      final changed = await txn.delete(
        'students',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) await _bumpDataRevision(txn);
    });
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
    return db.transaction((txn) async {
      final id = await txn.insert('payments', payment.toMap());
      await _bumpDataRevision(txn);
      return id;
    });
  }

  Future<void> deletePayment(int id) async {
    final db = await database;
    await db.transaction((txn) async {
      final changed = await txn.delete(
        'payments',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) await _bumpDataRevision(txn);
    });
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

  Future<void> setSetting(
    String key,
    String value, {
    bool trackChange = false,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert('app_settings', {
        'key': key,
        'value': value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (trackChange) await _bumpDataRevision(txn);
    });
  }

  Future<void> _bumpDataRevision(DatabaseExecutor txn) async {
    final rows = await txn.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [_dataRevisionKey],
      limit: 1,
    );
    final current = rows.isEmpty
        ? 0
        : int.tryParse(rows.first['value'] as String? ?? '') ?? 0;
    await txn.insert('app_settings', {
      'key': _dataRevisionKey,
      'value': '${current + 1}',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ------------------------------------------------------- backup / restore

  /// Returns a token that changes after every ledger mutation.
  ///
  /// A revision counter is incremented in the same transaction as inserts,
  /// updates and deletes. This catches edits and non-maximum-row deletions
  /// that a maximum-row-ID token would miss. Row counts/max IDs are included
  /// as a stable fallback for databases created before the revision counter.
  Future<String> getChangeToken() async {
    final db = await database;
    final revision = await getSetting(_dataRevisionKey) ?? '0';
    final batchMax = await _maxId(db, 'batches');
    final studentMax = await _maxId(db, 'students');
    final paymentMax = await _maxId(db, 'payments');
    return 'r:$revision|b:$batchMax|s:$studentMax|p:$paymentMax';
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

  /// Returns the live database as backup bytes, in exactly the same
  /// SQLite `.db` format the Android app produces and restores.
  ///
  /// The WAL is checkpointed first so the copy is complete. Account and
  /// device-specific backup settings are removed from the copy: a backup
  /// should contain the ledger and currency, not the tutor's Google
  /// account email/ID or Drive folder ID.
  Future<Uint8List> createBackupBytes() async {
    final db = await database;
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    final raw = await factory.readDatabaseBytes(dbName);

    const copyName = 'batchledger_backup_export.db';
    await factory.deleteDatabase(copyName);
    await factory.writeDatabaseBytes(copyName, raw);
    Database? copy;
    try {
      copy = await factory.openDatabase(copyName);
      await copy.transaction((txn) async {
        for (final key in _deviceSettingKeys) {
          await txn.delete('app_settings', where: 'key = ?', whereArgs: [key]);
        }
      });
      await copy.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      await copy.execute('VACUUM');
      await copy.close();
      copy = null;
      return await factory.readDatabaseBytes(copyName);
    } finally {
      await copy?.close();
      await factory.deleteDatabase(copyName);
    }
  }

  /// Restores a backup that reached the app as raw bytes (Drive download
  /// or a `.db` file picked in the browser).
  ///
  /// The previous database is kept inside browser storage as
  /// `batchledger_before_restore.db`. Current account/device backup
  /// settings are preserved, while any such settings inside the restored
  /// file are discarded. On any failure the previous database is put
  /// back before the error is reported.
  Future<void> restoreBackupBytes(Uint8List bytes) async {
    _requireBackupSize(bytes.length);
    const sqliteHeader = 'SQLite format 3\u0000';
    if (bytes.length < sqliteHeader.length ||
        String.fromCharCodes(bytes.take(sqliteHeader.length)) != sqliteHeader) {
      throw const FormatException(
        'That file is not a valid BatchLedger backup.',
      );
    }
    await _validateBackupBytes(bytes);

    final db = await database;
    final preservedSettings = await _readDeviceSettings(db);
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    final previousBytes = await factory.readDatabaseBytes(dbName);
    await db.close();
    _db = null;

    const safetyName = 'batchledger_before_restore.db';
    try {
      await factory.deleteDatabase(safetyName);
      await factory.writeDatabaseBytes(safetyName, previousBytes);
      await factory.deleteDatabase(dbName);
      await factory.writeDatabaseBytes(dbName, bytes);

      // Re-open and prove the restored database is usable before
      // reporting success. If anything fails, roll back.
      final restored = await database;
      await _replaceDeviceSettings(restored, preservedSettings);
      await restored.rawQuery('SELECT COUNT(*) AS total FROM batches');
    } catch (_) {
      await _db?.close();
      _db = null;
      await factory.deleteDatabase(dbName);
      await factory.writeDatabaseBytes(dbName, previousBytes);
      await database;
      rethrow;
    }
  }

  Future<Map<String, String>> _readDeviceSettings(Database db) async {
    final placeholders = List.filled(_deviceSettingKeys.length, '?').join(',');
    final rows = await db.query(
      'app_settings',
      where: 'key IN ($placeholders)',
      whereArgs: _deviceSettingKeys.toList(),
    );
    return {
      for (final row in rows)
        if (row['key'] is String && row['value'] is String)
          row['key'] as String: row['value'] as String,
    };
  }

  Future<void> _replaceDeviceSettings(
    Database db,
    Map<String, String> preserved,
  ) async {
    await db.transaction((txn) async {
      for (final key in _deviceSettingKeys) {
        await txn.delete('app_settings', where: 'key = ?', whereArgs: [key]);
      }
      for (final entry in preserved.entries) {
        if (entry.value.isEmpty) continue;
        await txn.insert('app_settings', {
          'key': entry.key,
          'value': entry.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  static void _requireBackupSize(int bytes) {
    if (bytes <= 0) {
      throw const FormatException('That backup file is empty.');
    }
    if (bytes > maxBackupBytes) {
      throw const FormatException(
        'That backup file is too large to be a BatchLedger backup.',
      );
    }
  }

  Future<void> _validateBackupBytes(Uint8List bytes) async {
    const probeName = 'batchledger_restore_probe.db';
    await factory.deleteDatabase(probeName);
    await factory.writeDatabaseBytes(probeName, bytes);
    Database? probe;
    try {
      probe = await factory.openDatabase(
        probeName,
        options: OpenDatabaseOptions(readOnly: true),
      );

      final integrity = await probe.rawQuery('PRAGMA integrity_check');
      final integrityValues = integrity
          .expand((row) => row.values)
          .map((value) => value?.toString().toLowerCase())
          .toSet();
      if (integrityValues.length != 1 || !integrityValues.contains('ok')) {
        throw const FormatException(
          'That backup file is damaged and cannot be restored.',
        );
      }

      final foreignKeyProblems = await probe.rawQuery(
        'PRAGMA foreign_key_check',
      );
      if (foreignKeyProblems.isNotEmpty) {
        throw const FormatException(
          'That backup file contains inconsistent records.',
        );
      }

      final versionRows = await probe.rawQuery('PRAGMA user_version');
      final userVersion = versionRows.isEmpty
          ? 0
          : versionRows.first.values.first as int? ?? 0;
      if (userVersion > _schemaVersion) {
        throw const FormatException(
          'That backup was created by a newer version of BatchLedger. '
          'Update the app before restoring it.',
        );
      }

      final tableRows = await probe.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tables = tableRows
          .map((row) => row['name'])
          .whereType<String>()
          .toSet();
      if (!tables.containsAll(_requiredColumns.keys)) {
        throw const FormatException(
          'That file is not a BatchLedger backup (tables missing).',
        );
      }

      for (final entry in _requiredColumns.entries) {
        final columns = await probe.rawQuery('PRAGMA table_info(${entry.key})');
        final names = columns
            .map((row) => row['name'])
            .whereType<String>()
            .toSet();
        if (!names.containsAll(entry.value)) {
          throw const FormatException(
            'That file is not a BatchLedger backup (schema mismatch).',
          );
        }
      }
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(
        'That file is not a valid BatchLedger backup.',
      );
    } finally {
      await probe?.close();
      await factory.deleteDatabase(probeName);
    }
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
