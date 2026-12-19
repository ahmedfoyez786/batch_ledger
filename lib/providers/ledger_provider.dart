import 'package:flutter/foundation.dart';

import '../database/db_helper.dart';
import '../logic/fee_calculator.dart';
import '../models/batch.dart';
import '../models/payment.dart';
import '../models/student.dart';
import '../models/student_due.dart';
import '../utils/formatters.dart';

/// A payment joined with the student and batch it belongs to, for the feed.
class PaymentRecord {
  const PaymentRecord({
    required this.payment,
    required this.student,
    required this.batch,
  });

  final Payment payment;
  final Student student;
  final Batch batch;

  String get monthLabel => yearMonthLabel(payment.year, payment.month);
}

/// Reactive single source of truth for batches, students and payments.
class LedgerProvider extends ChangeNotifier {
  LedgerProvider({DbHelper? db}) : _db = db ?? DbHelper.instance;

  final DbHelper _db;

  bool _isLoading = true;
  String? _error;
  List<Batch> _batches = const [];
  List<Student> _students = const [];
  List<Payment> _payments = const [];
  String _currency = 'BDT';

  bool get isLoading => _isLoading;
  String? get error => _error;
  String get currency => _currency;
  List<Batch> get batches => List.unmodifiable(_batches);
  List<Student> get students => List.unmodifiable(_students);

  int get currentYear => DateTime.now().year;

  /// The month whose fee is being collected right now (postpaid: last month).
  ({int year, int month}) get billableMonth =>
      FeeCalculator.billableThrough(DateTime.now());

  /// Year that should be selected by default: the year of the billable month,
  /// so December's dues stay visible when the calendar flips to January.
  int get billingYear => billableMonth.year;

  List<Student> get activeStudents =>
      _students.where((student) => student.isActive).toList();

  int get activeStudentCount => activeStudents.length;

  Future<void> initialize() => refresh();

  Future<void> refresh() async {
    try {
      final batches = await _db.getBatches();
      final students = await _db.getStudents();
      final payments = await _db.getPayments();
      final currency = await _db.getSetting('currency');

      _batches = batches;
      _students = students;
      _payments = payments;
      _currency = (currency == null || currency.trim().isEmpty)
          ? 'BDT'
          : currency.trim();
      _error = null;
    } catch (error) {
      _error = error.toString();
      debugPrint('LedgerProvider.refresh failed (${error.runtimeType})');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ------------------------------------------------------------- lookups

  Batch? batchById(int? id) {
    if (id == null) return null;
    for (final batch in _batches) {
      if (batch.id == id) return batch;
    }
    return null;
  }

  Student? studentById(int? id) {
    if (id == null) return null;
    for (final student in _students) {
      if (student.id == id) return student;
    }
    return null;
  }

  List<Student> studentsOf(int batchId) =>
      _students.where((student) => student.batchId == batchId).toList();

  List<Payment> paymentsOf(int studentId) {
    final rows = _payments
        .where((payment) => payment.studentId == studentId)
        .toList();
    rows.sort((a, b) {
      final byDate = b.paymentDate.compareTo(a.paymentDate);
      if (byDate != 0) return byDate;
      return (b.id ?? 0).compareTo(a.id ?? 0);
    });
    return rows;
  }

  /// Every year worth showing in a selector: joining years, payment years,
  /// and the current year, newest first.
  List<int> get availableYears {
    final years = <int>{
      DateTime.now().year,
      billingYear,
      ..._students.map((student) => student.joiningYear),
      ..._payments.map((payment) => payment.year),
    };
    final list = years.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  // ------------------------------------------------------------ money math

  StudentYearSummary summaryFor(
    Student student,
    int year, {
    bool upToCurrentMonth = true,
  }) {
    return FeeCalculator.yearSummary(
      student: student,
      year: year,
      payments: _payments,
      upToCurrentMonth: upToCurrentMonth,
    );
  }

  /// Outstanding balance for the current billing year, up to the latest
  /// billable month (postpaid: last month's fee).
  double dueNow(Student student) {
    return summaryFor(student, billingYear).remainingDue;
  }

  double collectedInMonth(int year, int month) {
    var total = 0.0;
    for (final payment in _payments) {
      if (payment.year == year && payment.month == month) {
        total += payment.amountPaid;
      }
    }
    return round2(total);
  }

  double collectedInYear(int year) {
    var total = 0.0;
    for (final payment in _payments) {
      if (payment.year == year) total += payment.amountPaid;
    }
    return round2(total);
  }

  double pendingForYear(
    int year, {
    bool upToCurrentMonth = true,
    int? batchId,
  }) {
    var total = 0.0;
    for (final student in activeStudents) {
      if (batchId != null && student.batchId != batchId) continue;
      total += summaryFor(
        student,
        year,
        upToCurrentMonth: upToCurrentMonth,
      ).remainingDue;
    }
    return round2(total);
  }

  List<StudentDue> dueEntries({
    required int year,
    int? batchId,
    bool upToCurrentMonth = true,
  }) {
    final entries = <StudentDue>[];
    for (final student in activeStudents) {
      if (batchId != null && student.batchId != batchId) continue;
      final batch = batchById(student.batchId);
      if (batch == null) continue;
      final summary = summaryFor(
        student,
        year,
        upToCurrentMonth: upToCurrentMonth,
      );
      if (summary.remainingDue > 0) {
        entries.add(
          StudentDue(student: student, batch: batch, summary: summary),
        );
      }
    }
    entries.sort((a, b) {
      final byAmount = b.amount.compareTo(a.amount);
      if (byAmount != 0) return byAmount;
      return a.student.name.toLowerCase().compareTo(
        b.student.name.toLowerCase(),
      );
    });
    return entries;
  }

  List<PaymentRecord> recentPayments({int limit = 10}) {
    final records = <PaymentRecord>[];
    for (final payment in _payments) {
      final student = studentById(payment.studentId);
      if (student == null) continue;
      final batch = batchById(student.batchId);
      if (batch == null) continue;
      records.add(
        PaymentRecord(payment: payment, student: student, batch: batch),
      );
    }
    records.sort((a, b) {
      final byDate = b.payment.paymentDate.compareTo(a.payment.paymentDate);
      if (byDate != 0) return byDate;
      return (b.payment.id ?? 0).compareTo(a.payment.id ?? 0);
    });
    if (records.length <= limit) return records;
    return records.sublist(0, limit);
  }

  // -------------------------------------------------------------- batches

  Future<Batch> addBatch({
    required String name,
    required double defaultFee,
    String? schedule,
  }) async {
    final id = await _db.insertBatch(
      Batch(
        name: name.trim(),
        defaultFee: defaultFee,
        schedule: _clean(schedule),
        createdAt: DateTime.now(),
      ),
    );
    await refresh();
    final created = batchById(id);
    if (created == null) throw StateError('Batch $id could not be loaded.');
    return created;
  }

  Future<void> updateBatch(Batch batch) async {
    await _db.updateBatch(batch);
    await refresh();
  }

  Future<void> deleteBatch(int id) async {
    await _db.deleteBatch(id);
    await refresh();
  }

  // ------------------------------------------------------------- students

  Future<Student> addStudent({
    required int batchId,
    required String name,
    required String whatsappNumber,
    required double monthlyFee,
    required int joiningYear,
    required int joiningMonth,
    bool isActive = true,
  }) async {
    final id = await _db.insertStudent(
      Student(
        batchId: batchId,
        name: name.trim(),
        whatsappNumber: whatsappNumber.trim(),
        monthlyFee: monthlyFee,
        joiningYear: joiningYear,
        joiningMonth: joiningMonth,
        isActive: isActive,
      ),
    );
    await refresh();
    final created = studentById(id);
    if (created == null) throw StateError('Student $id could not be loaded.');
    return created;
  }

  Future<void> updateStudent(Student student) async {
    await _db.updateStudent(student);
    await refresh();
  }

  Future<void> setStudentActive(Student student, bool active) async {
    await _db.updateStudent(student.copyWith(isActive: active));
    await refresh();
  }

  Future<void> deleteStudent(int id) async {
    await _db.deleteStudent(id);
    await refresh();
  }

  // ------------------------------------------------------------- payments

  Future<Payment> addPayment({
    required int studentId,
    required int year,
    required int month,
    required double amount,
    String? note,
    DateTime? paidAt,
  }) async {
    final payment = Payment(
      studentId: studentId,
      year: year,
      month: month,
      amountPaid: round2(amount),
      paymentDate: paidAt ?? DateTime.now(),
      note: _clean(note),
    );
    final id = await _db.insertPayment(payment);
    await refresh();
    return payment.copyWith(id: id);
  }

  Future<void> deletePayment(int id) async {
    await _db.deletePayment(id);
    await refresh();
  }

  // ------------------------------------------------------------- settings

  Future<void> setCurrency(String symbol) async {
    final cleaned = symbol.trim().isEmpty ? 'BDT' : symbol.trim();
    await _db.setSetting('currency', cleaned, trackChange: true);
    _currency = cleaned;
    notifyListeners();
  }

  // --------------------------------------------------------- backup/restore

  Future<String> exportBackup() async {
    final file = await _db.createBackupFile();
    return file.path;
  }

  Future<void> restoreBackup(String path) async {
    await _db.restoreBackup(path);
    await refresh();
  }

  /// Restores a backup that reached the app as raw bytes (Android content URIs).
  Future<void> restoreBackupBytes(Uint8List bytes) async {
    await _db.restoreBackupBytes(bytes);
    await refresh();
  }

  String? _clean(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
