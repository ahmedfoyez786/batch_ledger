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
  });

  final int year;
  final int month;
  final double fee;
  final double paid;
  final MonthStatus status;

  bool get isEnrolled => status != MonthStatus.notEnrolled;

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

  /// Enrolled months inside the expected window that still owe money.
  List<MonthLedger> get dueMonths {
    return months.where((ledger) {
      return ledger.isEnrolled &&
          ledger.due > 0 &&
          ledger.month >= windowStart &&
          ledger.month <= windowEnd;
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

  /// Months that count towards the expected fee for [year].
  ///
  /// [upToCurrentMonth] clips the window at today's month; otherwise the whole
  /// year up to December is counted.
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
      if (year > today.year) {
        end = 0;
      } else if (year == today.year) {
        end = today.month;
      }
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
    int? startMonth,
    int? endMonth,
  }) {
    final window = expectedWindow(
      student: student,
      year: year,
      upToCurrentMonth: upToCurrentMonth,
      now: now,
    );

    // If window starts at 0, no months are expected (year before joining)
    if (window.start == 0) {
      return StudentYearSummary(
        year: year,
        months: List<MonthLedger>.filled(12, MonthLedger(
          year: year,
          month: 0,
          fee: student.monthlyFee,
          paid: 0,
          status: MonthStatus.notEnrolled,
        )),
        expectedMonths: 0,
        totalExpected: 0,
        totalPaid: 0,
        remainingDue: 0,
        windowStart: 0,
        windowEnd: 0,
      );
    }

    // Apply date range filtering: adjust windowStart/windowEnd
    final effectiveStart = startMonth ?? window.start;
    final effectiveEnd = endMonth ?? window.end;

    // Clamp to valid 1-12 range
    final clampedStart = effectiveStart.clamp(1, 12);
    final clampedEnd = effectiveEnd.clamp(1, 12);

    // Adjust count based on the effective window
    final adjustedCount = clampedStart <= clampedEnd
        ? clampedEnd - clampedStart + 1
        : 0;

    // Generate all 12 months
    final allMonths = <MonthLedger>[
      for (var month = 1; month <= 12; month++)
        monthLedger(
          student: student,
          year: year,
          month: month,
          payments: payments,
        ),
    ];

    // Apply date range filtering: filter months for display
    final filteredMonths = startMonth != null || endMonth != null
        ? allMonths.where((ledger) =>
            ledger.month >= clampedStart && ledger.month <= clampedEnd,
          ).toList()
        : allMonths;

    final totalExpected = round2(student.monthlyFee * adjustedCount);
    final totalPaid = filteredMonths.fold<double>(0, (sum, ledger) => sum + ledger.paid);
    final remainingDue = round2(math.max(0, totalExpected - totalPaid));

    return StudentYearSummary(
      year: year,
      months: filteredMonths,
      expectedMonths: adjustedCount,
      totalExpected: totalExpected,
      totalPaid: totalPaid,
      remainingDue: remainingDue,
      windowStart: clampedStart,
      windowEnd: clampedEnd,
    );
  }
}
