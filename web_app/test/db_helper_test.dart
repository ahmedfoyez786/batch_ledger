import 'dart:convert';
import 'dart:typed_data';

import 'package:batch_ledger_web/database/db_helper.dart';
import 'package:batch_ledger_web/models/batch.dart';
import 'package:batch_ledger_web/models/payment.dart';
import 'package:batch_ledger_web/models/student.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqflite.dart' hide Batch;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Batch;

/// Builds a database with the exact schema the Android app creates
/// (copied from the Android DbHelper), as an Android backup file would
/// contain, and returns its bytes.
Future<Uint8List> androidFormatFixtureBytes() async {
  const name = 'android_fixture.db';
  await databaseFactoryFfi.deleteDatabase(name);
  final db = await databaseFactoryFfi.openDatabase(
    name,
    options: OpenDatabaseOptions(
      version: 1,
      onCreate: (db, version) async {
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
      },
    ),
  );
  await db.insert('batches', {
    'id': 1,
    'name': 'Morning Batch',
    'default_fee': 1500.0,
    'schedule': 'Sat Mon Wed',
    'created_at': '2026-12-01T10:00:00.000',
  });
  await db.insert('students', {
    'id': 1,
    'batch_id': 1,
    'name': 'Test Student',
    'whatsapp_number': '8801000000000',
    'monthly_fee': 1500.0,
    'joining_year': 2026,
    'joining_month': 12,
    'is_active': 1,
  });
  await db.insert('payments', {
    'id': 1,
    'student_id': 1,
    'year': 2026,
    'month': 12,
    'amount_paid': 1500.0,
    'payment_date': '2026-12-05T10:00:00.000',
    'note': null,
  });
  await db.insert('app_settings', {'key': 'currency', 'value': 'BDT'});
  await db.insert('app_settings', {
    'key': 'google_drive_account_email',
    'value': 'should-not-travel@example.com',
  });
  await db.close();
  final bytes = await databaseFactoryFfi.readDatabaseBytes(name);
  await databaseFactoryFfi.deleteDatabase(name);
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  DbHelper.debugFactory = databaseFactoryFfi;
  final helper = DbHelper.instance;

  setUp(() async {
    await helper.close();
    await databaseFactoryFfi.deleteDatabase(DbHelper.dbName);
  });

  tearDown(() async {
    await helper.close();
  });

  test('Android-format backup restores into the web database', () async {
    await helper.restoreBackupBytes(await androidFormatFixtureBytes());

    final batches = await helper.getBatches();
    expect(batches, hasLength(1));
    expect(batches.single.name, 'Morning Batch');
    final students = await helper.getStudents();
    expect(students.single.name, 'Test Student');
    final payments = await helper.getPayments();
    expect(payments.single.amountPaid, 1500);
    expect(await helper.getSetting('currency'), 'BDT');
    expect(await helper.hasData(), isTrue);
  });

  test('exported backup is a real SQLite file with the Android schema '
      'and no device settings', () async {
    await helper.restoreBackupBytes(await androidFormatFixtureBytes());
    final exported = await helper.createBackupBytes();

    expect(utf8.decode(exported.take(15).toList()), 'SQLite format 3');

    const probeName = 'export_probe.db';
    await databaseFactoryFfi.deleteDatabase(probeName);
    await databaseFactoryFfi.writeDatabaseBytes(probeName, exported);
    final probe = await databaseFactoryFfi.openDatabase(
      probeName,
      options: OpenDatabaseOptions(readOnly: true),
    );
    final tables = (await probe.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    )).map((row) => row['name']).toSet();
    expect(
      tables,
      containsAll(['batches', 'students', 'payments', 'app_settings']),
    );
    final version = await probe.rawQuery('PRAGMA user_version');
    expect(version.first.values.first, 1);
    final settings = await probe.query('app_settings');
    final keys = settings.map((row) => row['key']).toSet();
    expect(keys, contains('currency'));
    expect(keys, isNot(contains('google_drive_account_email')));
    await probe.close();
    await databaseFactoryFfi.deleteDatabase(probeName);
  });

  test('CRUD and change token behave like Android', () async {
    expect(await helper.hasData(), isFalse);
    final before = await helper.getChangeToken();
    final batchId = await helper.insertBatch(
      Batch(
        name: 'Evening Batch',
        defaultFee: 2000,
        createdAt: DateTime(2027, 1, 1),
      ),
    );
    final studentId = await helper.insertStudent(
      Student(
        batchId: batchId,
        name: 'Another Student',
        whatsappNumber: '8801000000001',
        monthlyFee: 2000,
        joiningYear: 2027,
        joiningMonth: 1,
      ),
    );
    await helper.insertPayment(
      Payment(
        studentId: studentId,
        year: 2027,
        month: 1,
        amountPaid: 2000,
        paymentDate: DateTime(2027, 1, 5),
      ),
    );
    expect(await helper.hasData(), isTrue);
    expect(await helper.getChangeToken(), isNot(before));
  });

  test('invalid backup bytes are rejected and data is kept', () async {
    await helper.restoreBackupBytes(await androidFormatFixtureBytes());
    await expectLater(
      helper.restoreBackupBytes(Uint8List.fromList(utf8.encode('not a db'))),
      throwsFormatException,
    );
    expect((await helper.getBatches()).single.name, 'Morning Batch');
  });
}
