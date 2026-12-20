import 'dart:io';

import 'package:batch_ledger/database/db_helper.dart';
import 'package:batch_ledger/models/batch.dart';
import 'package:batch_ledger/models/payment.dart';
import 'package:batch_ledger/models/student.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Batch;

/// Exercises the real SQLite schema through the FFI factory.
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    await DbHelper.instance.close();
    final db = await DbHelper.instance.database;
    await db.delete('payments');
    await db.delete('students');
    await db.delete('batches');
    await db.delete('app_settings');
  });

  tearDownAll(() async {
    await DbHelper.instance.close();
  });

  Future<int> addBatch({String name = 'HSC Batch A'}) {
    return DbHelper.instance.insertBatch(
      Batch(
        name: name,
        defaultFee: 1500,
        schedule: 'Sat-Mon-Wed 4:00 PM',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
  }

  Future<int> addStudent(int batchId, {String name = 'Rahim Uddin'}) {
    return DbHelper.instance.insertStudent(
      Student(
        batchId: batchId,
        name: name,
        whatsappNumber: '01712345678',
        monthlyFee: 1500,
        joiningYear: 2026,
        joiningMonth: 5,
      ),
    );
  }

  test('creates the schema and round-trips a batch', () async {
    final id = await addBatch();

    final batches = await DbHelper.instance.getBatches();

    expect(batches, hasLength(1));
    expect(batches.single.id, id);
    expect(batches.single.name, 'HSC Batch A');
    expect(batches.single.defaultFee, 1500);
    expect(batches.single.schedule, 'Sat-Mon-Wed 4:00 PM');
    expect(batches.single.createdAt, DateTime(2026, 1, 1));
  });

  test('updates and reads a student', () async {
    final batchId = await addBatch();
    final studentId = await addStudent(batchId);

    await DbHelper.instance.updateStudent(
      (await DbHelper.instance.getStudents()).single.copyWith(
        name: 'Rahim Updated',
        monthlyFee: 1800,
        isActive: false,
      ),
    );

    final students = await DbHelper.instance.getStudents(batchId: batchId);
    expect(students, hasLength(1));
    expect(students.single.id, studentId);
    expect(students.single.name, 'Rahim Updated');
    expect(students.single.monthlyFee, 1800);
    expect(students.single.isActive, isFalse);
  });

  test('filters payments by student and year', () async {
    final batchId = await addBatch();
    final rahim = await addStudent(batchId);
    final karim = await addStudent(batchId, name: 'Karim');

    for (final entry in [
      (rahim, 2026, 5, 1500.0),
      (rahim, 2025, 12, 1200.0),
      (karim, 2026, 5, 500.0),
    ]) {
      await DbHelper.instance.insertPayment(
        Payment(
          studentId: entry.$1,
          year: entry.$2,
          month: entry.$3,
          amountPaid: entry.$4,
          paymentDate: DateTime(entry.$2, entry.$3, 10),
        ),
      );
    }

    expect(await DbHelper.instance.getPayments(), hasLength(3));
    expect(await DbHelper.instance.getPayments(studentId: rahim), hasLength(2));
    expect(await DbHelper.instance.getPayments(year: 2026), hasLength(2));
    expect(
      await DbHelper.instance.getPayments(studentId: karim, year: 2026),
      hasLength(1),
    );
  });

  test('deleting a student cascades to their payments', () async {
    final batchId = await addBatch();
    final studentId = await addStudent(batchId);
    await DbHelper.instance.insertPayment(
      Payment(
        studentId: studentId,
        year: 2026,
        month: 5,
        amountPaid: 1500,
        paymentDate: DateTime(2026, 5, 10),
      ),
    );

    await DbHelper.instance.deleteStudent(studentId);

    expect(await DbHelper.instance.getStudents(), isEmpty);
    expect(await DbHelper.instance.getPayments(), isEmpty);
  });

  test('deleting a batch cascades to students and payments', () async {
    final batchId = await addBatch();
    final studentId = await addStudent(batchId);
    await DbHelper.instance.insertPayment(
      Payment(
        studentId: studentId,
        year: 2026,
        month: 5,
        amountPaid: 1500,
        paymentDate: DateTime(2026, 5, 10),
      ),
    );

    await DbHelper.instance.deleteBatch(batchId);

    expect(await DbHelper.instance.getBatches(), isEmpty);
    expect(await DbHelper.instance.getStudents(), isEmpty);
    expect(await DbHelper.instance.getPayments(), isEmpty);
  });

  test('foreign keys reject a student in a missing batch', () async {
    expect(
      () => DbHelper.instance.insertStudent(
        Student(
          batchId: 9999,
          name: 'Ghost',
          whatsappNumber: '01700000000',
          monthlyFee: 1000,
          joiningYear: 2026,
          joiningMonth: 1,
        ),
      ),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('settings round-trip and overwrite', () async {
    expect(await DbHelper.instance.getSetting('currency'), isNull);

    await DbHelper.instance.setSetting('currency', 'BDT');
    expect(await DbHelper.instance.getSetting('currency'), 'BDT');

    await DbHelper.instance.setSetting('currency', '৳');
    expect(await DbHelper.instance.getSetting('currency'), '৳');
  });

  test('change token changes on edits and non-maximum deletions', () async {
    final batchId = await addBatch();
    final firstStudent = await addStudent(batchId, name: 'First');
    await addStudent(batchId, name: 'Second');

    final beforeEdit = await DbHelper.instance.getChangeToken();
    final student = (await DbHelper.instance.getStudents()).firstWhere(
      (item) => item.id == firstStudent,
    );
    await DbHelper.instance.updateStudent(
      student.copyWith(monthlyFee: 2000, whatsappNumber: '01812345678'),
    );
    final afterEdit = await DbHelper.instance.getChangeToken();
    expect(afterEdit, isNot(beforeEdit));

    await DbHelper.instance.deleteStudent(firstStudent);
    final afterDelete = await DbHelper.instance.getChangeToken();
    expect(afterDelete, isNot(afterEdit));

    await DbHelper.instance.setSetting(
      'google_drive_last_backup_at',
      '2026-12-20T00:00:00Z',
    );
    expect(await DbHelper.instance.getChangeToken(), afterDelete);

    await DbHelper.instance.setSetting('currency', '৳', trackChange: true);
    expect(await DbHelper.instance.getChangeToken(), isNot(afterDelete));
  });

  test('restore rejects non-SQLite and oversized backups', () async {
    await expectLater(
      DbHelper.instance.restoreBackupBytes(
        Uint8List.fromList('not a database'.codeUnits),
      ),
      throwsA(isA<FormatException>()),
    );
    await expectLater(
      DbHelper.instance.restoreBackupBytes(
        Uint8List(DbHelper.maxBackupBytes + 1),
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'backup copy removes device settings and restore preserves current ones',
    () async {
      final temp = await Directory.systemTemp.createTemp('batchledger-test-');
      addTearDown(() async {
        if (await temp.exists()) await temp.delete(recursive: true);
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => temp.path,
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              null,
            );
      });

      await addBatch();
      await DbHelper.instance.setSetting(
        'google_drive_account_email',
        'owner@example.com',
      );
      await DbHelper.instance.setSetting('local_backup_folder', 'content://x');

      final backup = await DbHelper.instance.createBackupFile();
      final copy = await openDatabase(backup.path, readOnly: true);
      try {
        final rows = await copy.query(
          'app_settings',
          where: 'key IN (?, ?)',
          whereArgs: ['google_drive_account_email', 'local_backup_folder'],
        );
        expect(rows, isEmpty);
      } finally {
        await copy.close();
      }

      // Simulate an older/foreign backup that still contains device settings.
      final foreign = await openDatabase(backup.path);
      await foreign.insert('app_settings', {
        'key': 'google_drive_account_email',
        'value': 'foreign@example.com',
      });
      await foreign.close();

      await DbHelper.instance.restoreBackup(backup.path);
      expect(
        await DbHelper.instance.getSetting('google_drive_account_email'),
        'owner@example.com',
      );
      expect(
        await DbHelper.instance.getSetting('local_backup_folder'),
        'content://x',
      );
      expect(await DbHelper.instance.getBatches(), hasLength(1));
    },
  );
}
