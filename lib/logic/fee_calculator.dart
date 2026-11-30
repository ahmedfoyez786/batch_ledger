import 'dart:math' as math;

import '../models/payment.dart';
import '../models/student.dart';

/// Status of one student for one calendar month.
enum MonthStatus { notEnrolled, unpaid, partial, paid }

/// Rounds to paisa (2 decimal places) so money never renders as 1499.9999999.
double round2(double value) {
  if (!value.isFinite) return 0;
  return (value * 100).roundToDouble() / 100;
}

/// The computed ledger for a single month.
class MonthLedger {
  const MonthLedger({
    required this.year,
    required this.month,
    required this.fee,
    required this.paid,
    required this.status,
    this.billed = true,
  });

  final int year;
  final int month;
  final double fee;
  final double paid;
  final MonthStatus status;

  /// Whether this month's fee has already fallen due.
  ///
  /// Fees are postpaid: the fee for month M is billable from the 1st of M+1.
  /// Months after the latest billable month are still [status] unpaid/partial
  /// but are not owed yet, so they are excluded from dues.
  final bool billed;

  bool get isEnrolled => status != MonthStatus.notEnrolled;

  /// Enrolled, not fully paid, and not billable yet.
  bool get isUpcoming =>
      isEnrolled && !billed && status == MonthStatus.unpaid;

  double get due {
    switch (status) {
      case MonthStatus.notEnrolled:
      case MonthStatus.paid:
        return 0;
      case MonthStatus.partial:
        return round2(math.max(0, fee - paid));
      case MonthStatus.unpaid:
        return round2(math.max(0, fee));
    }
  }
}

/// Everything the UI needs to describe one student for one year.
class StudentYearSummary {
  const StudentYearSummary({
    required this.year,
    required this.months,
    required this.expectedMonths,
    required this.totalExpected,
    required this.totalPaid,
    required this.remainingDue,
    required this.windowStart,
    required this.windowEnd,
  });

  final int year;

  /// Always 12 entries, January (index 0) through December (index 11).
  final List<MonthLedger> months;
  final int expectedMonths;
  final double totalExpected;

  /// Every payment recorded in [year], including advance payments for later months.
  final double totalPaid;
  final double remainingDue;

  /// First and last month counted in the expected total; both 0 when nothing is expected.
  final int windowStart;
  final int windowEnd;

  MonthLedger month(int monthNumber) => months[monthNumber - 1];

  /// Enrolled months that have fallen due and still owe money.
  List<MonthLedger> get dueMonths {
    return months.where((ledger) {
      return ledger.isEnrolled && ledger.billed && ledger.due > 0;
    }).toList();
  }

  /// Sum of the per-month dues inside the window.
  double get dueInMonths {
    return round2(dueMonths.fold<double>(0, (sum, ledger) => sum + ledger.due));
  }

  bool get isClear => remainingDue <= 0;
}

/// Pure fee arithmetic. No Flutter or database imports so it is unit testable.
class FeeCalculator {
  const FeeCalculator._();

  static bool isEnrolled(Student student, int year, int month) {
    if (year < student.joiningYear) return false;
    if (year == student.joiningYear && month < student.joiningMonth) {
      return false;
    }
    return true;
  }

  static double paidInMonth(
    List<Payment> payments, {
    required int studentId,
    required int year,
    required int month,
  }) {
    var total = 0.0;
    for (final payment in payments) {
      if (payment.studentId == studentId &&
          payment.year == year &&
          payment.month == month) {
        total += payment.amountPaid;
      }
    }
    return round2(total);
  }

  static MonthLedger monthLedger({
    required Student student,
    required int year,
    required int month,
    required List<Payment> payments,
  }) {
    final fee = round2(student.monthlyFee);
    if (!isEnrolled(student, year, month)) {
      return MonthLedger(
        year: year,
        month: month,
        fee: fee,
        paid: 0,
        status: MonthStatus.notEnrolled,
      );
    }

    final paid = paidInMonth(
      payments,
      studentId: student.id ?? -1,
      year: year,
      month: month,
    );

    final MonthStatus status;
    if (fee <= 0) {
      status = MonthStatus.paid;
    } else if (paid >= fee) {
      status = MonthStatus.paid;
    } else if (paid > 0) {
      status = MonthStatus.partial;
    } else {
      status = MonthStatus.unpaid;
    }

    return MonthLedger(
      year: year,
      month: month,
      fee: fee,
      paid: paid,
      status: status,
    );
  }

  /// The last calendar month whose fee is now payable.
  ///
  /// BatchLedger uses a postpaid model: a month's fee is collected during the
  /// following month. On 30 Nov 2026 the billable month is October 2026; on
  /// 5 Jan 2027 it is December 2026.
  static ({int year, int month}) billableThrough(DateTime now) {
    final previous = DateTime(now.year, now.month - 1);
    return (year: previous.year, month: previous.month);
  }

  /// Months that count towards the expected fee for [year].
  ///
  /// [upToCurrentMonth] clips the window at the latest billable month (the
  /// previous calendar month); otherwise the whole year up to December counts.
  static ({int start, int end}) expectedWindow({
    required Student student,
    required int year,
    required bool upToCurrentMonth,
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    if (year < student.joiningYear) return (start: 0, end: 0);

    final start = year == student.joiningYear ? student.joiningMonth : 1;
    var end = 12;

    if (upToCurrentMonth) {
      final billed = billableThrough(today);
      if (year > billed.year) {
        // Nothing in this year has been billed yet.
        end = 0;
      } else if (year == billed.year) {
        end = billed.month;
      }
      // A past year is fully billed, so end stays at December.
    }

    if (end < start) return (start: 0, end: 0);
    return (start: start, end: end);
  }

  static StudentYearSummary yearSummary({
    required Student student,
    required int year,
    required List<Payment> payments,
    required bool upToCurrentMonth,
    DateTime? now,
  }) {
    final window = expectedWindow(
      student: student,
      year: year,
      upToCurrentMonth: upToCurrentMonth,
      now: now,
    );

    final months = <MonthLedger>[];
    for (var month = 1; month <= 12; month++) {
      final ledger = monthLedger(
        student: student,
        year: year,
        month: month,
        payments: payments,
      );
      months.add(
        MonthLedger(
          year: ledger.year,
          month: ledger.month,
          fee: ledger.fee,
          paid: ledger.paid,
          status: ledger.status,
          billed: window.start != 0 &&
              month >= window.start &&
              month <= window.end,
        ),
      );
    }

    var totalPaid = 0.0;
    for (final payment in payments) {
      if (payment.studentId == student.id && payment.year == year) {
        totalPaid += payment.amountPaid;
      }
    }
    totalPaid = round2(totalPaid);

    final count = window.start == 0 ? 0 : window.end - window.start + 1;
    final totalExpected = round2(student.monthlyFee * count);
    final remainingDue = round2(math.max(0, totalExpected - totalPaid));

    return StudentYearSummary(
      year: year,
      months: months,
      expectedMonths: count,
      totalExpected: totalExpected,
      totalPaid: totalPaid,
      remainingDue: remainingDue,
      windowStart: window.start,
      windowEnd: window.end,
    );
  }
}
