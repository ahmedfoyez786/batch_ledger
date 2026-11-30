import 'package:batch_ledger/logic/fee_calculator.dart';
import 'package:batch_ledger/models/payment.dart';
import 'package:batch_ledger/models/student.dart';
import 'package:flutter_test/flutter_test.dart';

Student buildStudent({
  double fee = 1500,
  int joiningYear = 2026,
  int joiningMonth = 5,
  int id = 1,
  bool isActive = true,
}) {
  return Student(
    id: id,
    batchId: 1,
    name: 'Test Student',
    whatsappNumber: '01712345678',
    monthlyFee: fee,
    joiningYear: joiningYear,
    joiningMonth: joiningMonth,
    isActive: isActive,
  );
}

Payment buildPayment({
  int year = 2026,
  int month = 5,
  double amount = 1500,
  int studentId = 1,
}) {
  return Payment(
    studentId: studentId,
    year: year,
    month: month,
    amountPaid: amount,
    paymentDate: DateTime(year, month, 10, 12),
  );
}

void main() {
  group('month status', () {
    test('months before the joining month are not enrolled and owe nothing', () {
      final student = buildStudent(joiningMonth: 5);
      final ledger = FeeCalculator.monthLedger(
        student: student,
        year: 2026,
        month: 4,
        payments: const [],
      );

      expect(ledger.status, MonthStatus.notEnrolled);
      expect(ledger.isEnrolled, isFalse);
      expect(ledger.due, 0);
    });

    test('months in a year before joining are not enrolled', () {
      final student = buildStudent(joiningYear: 2026);
      final ledger = FeeCalculator.monthLedger(
        student: student,
        year: 2025,
        month: 12,
        payments: const [],
      );

      expect(ledger.status, MonthStatus.notEnrolled);
    });

    test('the joining month itself is billable', () {
      final student = buildStudent(joiningMonth: 5);
      final ledger = FeeCalculator.monthLedger(
        student: student,
        year: 2026,
        month: 5,
        payments: const [],
      );

      expect(ledger.status, MonthStatus.unpaid);
      expect(ledger.due, 1500);
    });

    test('no payment means unpaid with the full fee due', () {
      final ledger = FeeCalculator.monthLedger(
        student: buildStudent(),
        year: 2026,
        month: 6,
        payments: const [],
      );

      expect(ledger.status, MonthStatus.unpaid);
      expect(ledger.due, 1500);
      expect(ledger.paid, 0);
    });

    test('paying exactly the fee marks the month paid', () {
      final ledger = FeeCalculator.monthLedger(
        student: buildStudent(),
        year: 2026,
        month: 6,
        payments: [buildPayment(month: 6)],
      );

      expect(ledger.status, MonthStatus.paid);
      expect(ledger.due, 0);
    });

    test('a smaller payment leaves the month partial with the rest due', () {
      final ledger = FeeCalculator.monthLedger(
        student: buildStudent(),
        year: 2026,
        month: 6,
        payments: [buildPayment(month: 6, amount: 1000)],
      );

      expect(ledger.status, MonthStatus.partial);
      expect(ledger.paid, 1000);
      expect(ledger.due, 500);
    });

    test('several partial payments for one month are summed', () {
      final ledger = FeeCalculator.monthLedger(
        student: buildStudent(),
        year: 2026,
        month: 6,
        payments: [
          buildPayment(month: 6, amount: 500),
          buildPayment(month: 6, amount: 1000),
        ],
      );

      expect(ledger.status, MonthStatus.paid);
      expect(ledger.paid, 1500);
      expect(ledger.due, 0);
    });

    test('payments for another month or student are ignored', () {
      final ledger = FeeCalculator.monthLedger(
        student: buildStudent(),
        year: 2026,
        month: 6,
        payments: [
          buildPayment(month: 7),
          buildPayment(month: 6, studentId: 99),
        ],
      );

      expect(ledger.status, MonthStatus.unpaid);
      expect(ledger.paid, 0);
    });

    test('overpayment still counts as paid and never goes negative', () {
      final ledger = FeeCalculator.monthLedger(
        student: buildStudent(),
        year: 2026,
        month: 6,
        payments: [buildPayment(month: 6, amount: 2000)],
      );

      expect(ledger.status, MonthStatus.paid);
      expect(ledger.due, 0);
    });
  });

  group('expected window', () {
    test('a student joining in May is only billed from May onwards', () {
      final window = FeeCalculator.expectedWindow(
        student: buildStudent(joiningMonth: 5),
        year: 2026,
        upToCurrentMonth: false,
      );

      expect(window.start, 5);
      expect(window.end, 12);
    });

    test('a full year for a student who joined before this year starts in Jan', () {
      final window = FeeCalculator.expectedWindow(
        student: buildStudent(joiningYear: 2025, joiningMonth: 9),
        year: 2026,
        upToCurrentMonth: false,
      );

      expect(window.start, 1);
      expect(window.end, 12);
    });

    test('up to the current month clips the window at the previous month', () {
      final window = FeeCalculator.expectedWindow(
        student: buildStudent(joiningMonth: 5),
        year: 2026,
        upToCurrentMonth: true,
        now: DateTime(2026, 8, 15),
      );

      expect(window.start, 5);
      expect(window.end, 7); // August's fee is collected in September
    });

    test('the billable month is the previous calendar month', () {
      expect(
        FeeCalculator.billableThrough(DateTime(2026, 11, 30)),
        (year: 2026, month: 10),
      );
      expect(
        FeeCalculator.billableThrough(DateTime(2026, 1, 5)),
        (year: 2025, month: 12),
      );
    });

    test('a student who joined this month is not billed yet', () {
      final window = FeeCalculator.expectedWindow(
        student: buildStudent(joiningMonth: 11),
        year: 2026,
        upToCurrentMonth: true,
        now: DateTime(2026, 11, 30),
      );

      expect(window.start, 0);
      expect(window.end, 0);
    });

    test('a student joining four months back owes four months', () {
      final window = FeeCalculator.expectedWindow(
        student: buildStudent(joiningMonth: 7),
        year: 2026,
        upToCurrentMonth: true,
        now: DateTime(2026, 11, 30),
      );

      expect(window.start, 7);
      expect(window.end, 10);
    });

    test('a year before joining expects nothing', () {
      final window = FeeCalculator.expectedWindow(
        student: buildStudent(joiningYear: 2026),
        year: 2025,
        upToCurrentMonth: false,
      );

      expect(window.start, 0);
      expect(window.end, 0);
    });

    test('a future year expects nothing when scoped up to now', () {
      final window = FeeCalculator.expectedWindow(
        student: buildStudent(),
        year: 2027,
        upToCurrentMonth: true,
        now: DateTime(2026, 8, 15),
      );

      expect(window.start, 0);
      expect(window.end, 0);
    });
  });

  group('year summary', () {
    test('up to the current month counts only billed months', () {
      final summary = FeeCalculator.yearSummary(
        student: buildStudent(joiningMonth: 5),
        year: 2026,
        payments: [
          buildPayment(month: 5),
          buildPayment(month: 6),
          buildPayment(month: 7, amount: 500),
        ],
        upToCurrentMonth: true,
        now: DateTime(2026, 8, 15),
      );

      expect(summary.expectedMonths, 3); // May, Jun, Jul
      expect(summary.totalExpected, 4500);
      expect(summary.totalPaid, 3500);
      expect(summary.remainingDue, 1000);
    });

    test('postpaid window stops at October when today is 30 Nov', () {
      final summary = FeeCalculator.yearSummary(
        student: buildStudent(joiningMonth: 7),
        year: 2026,
        payments: const [],
        upToCurrentMonth: true,
        now: DateTime(2026, 11, 30),
      );

      expect(summary.expectedMonths, 4); // Jul, Aug, Sep, Oct
      expect(summary.totalExpected, 6000);
      expect(summary.remainingDue, 6000);
      expect(summary.month(10).billed, isTrue);
      expect(summary.month(11).billed, isFalse);
      expect(summary.month(11).isUpcoming, isTrue);
      expect(summary.month(12).isUpcoming, isTrue);
      expect(
        summary.dueMonths.map((ledger) => ledger.month).toList(),
        [7, 8, 9, 10],
      );
    });

    test('January bills the previous December', () {
      final lastYear = FeeCalculator.yearSummary(
        student: buildStudent(joiningMonth: 5),
        year: 2026,
        payments: const [],
        upToCurrentMonth: true,
        now: DateTime(2027, 1, 5),
      );

      expect(lastYear.expectedMonths, 8); // May through December
      expect(lastYear.month(12).billed, isTrue);

      final newYear = FeeCalculator.yearSummary(
        student: buildStudent(joiningMonth: 5),
        year: 2027,
        payments: const [],
        upToCurrentMonth: true,
        now: DateTime(2027, 1, 5),
      );

      expect(newYear.expectedMonths, 0);
      expect(newYear.month(1).billed, isFalse);
      expect(newYear.dueMonths, isEmpty);
    });

    test('full year counts every month from joining to December', () {
      final summary = FeeCalculator.yearSummary(
        student: buildStudent(joiningMonth: 5),
        year: 2026,
        payments: [buildPayment(month: 5)],
        upToCurrentMonth: false,
        now: DateTime(2026, 8, 15),
      );

      expect(summary.expectedMonths, 8);
      expect(summary.totalExpected, 12000);
      expect(summary.remainingDue, 10500);
    });

    test('joining-year months before joining are never expected', () {
      final summary = FeeCalculator.yearSummary(
        student: buildStudent(joiningYear: 2026, joiningMonth: 10),
        year: 2026,
        payments: const [],
        upToCurrentMonth: false,
      );

      expect(summary.expectedMonths, 3); // Oct, Nov, Dec
      expect(summary.totalExpected, 4500);
      expect(summary.month(1).status, MonthStatus.notEnrolled);
      expect(summary.month(10).status, MonthStatus.unpaid);
    });

    test('remaining due never drops below zero when overpaid', () {
      final summary = FeeCalculator.yearSummary(
        student: buildStudent(),
        year: 2026,
        payments: [
          for (var month = 5; month <= 8; month++)
            buildPayment(month: month, amount: 2000),
        ],
        upToCurrentMonth: true,
        now: DateTime(2026, 8, 15),
      );

      expect(summary.totalPaid, 8000);
      expect(summary.remainingDue, 0);
      expect(summary.isClear, isTrue);
    });

    test('an advance payment for a later month reduces the remaining due', () {
      final summary = FeeCalculator.yearSummary(
        student: buildStudent(),
        year: 2026,
        payments: [
          buildPayment(month: 5),
          buildPayment(month: 6),
          buildPayment(month: 7),
          buildPayment(month: 8),
          buildPayment(month: 9), // paid early
        ],
        upToCurrentMonth: true,
        now: DateTime(2026, 8, 15),
      );

      expect(summary.totalPaid, 7500);
      expect(summary.remainingDue, 0);
      // August is genuinely settled, September was prepaid.
      expect(summary.month(8).status, MonthStatus.paid);
      expect(summary.month(9).status, MonthStatus.paid);
    });

    test('payments in another year are excluded', () {
      final summary = FeeCalculator.yearSummary(
        student: buildStudent(),
        year: 2026,
        payments: [
          buildPayment(year: 2025, month: 12, amount: 1500),
          buildPayment(year: 2026, month: 5, amount: 1500),
        ],
        upToCurrentMonth: false,
      );

      expect(summary.totalPaid, 1500);
      expect(summary.totalExpected, 12000);
      expect(summary.remainingDue, 10500);
    });

    test('due months list only billed unpaid months inside the window', () {
      final summary = FeeCalculator.yearSummary(
        student: buildStudent(joiningMonth: 5),
        year: 2026,
        payments: [buildPayment(month: 6)],
        upToCurrentMonth: true,
        now: DateTime(2026, 8, 15),
      );

      expect(
        summary.dueMonths.map((ledger) => ledger.month).toList(),
        [5, 7],
      );
      expect(summary.dueInMonths, 3000);
    });

    test('a year before joining has no expected total', () {
      final summary = FeeCalculator.yearSummary(
        student: buildStudent(joiningYear: 2026),
        year: 2025,
        payments: const [],
        upToCurrentMonth: false,
      );

      expect(summary.expectedMonths, 0);
      expect(summary.totalExpected, 0);
      expect(summary.remainingDue, 0);
      expect(summary.dueMonths, isEmpty);
    });

    test('zero-fee students are treated as paid', () {
      final summary = FeeCalculator.yearSummary(
        student: buildStudent(fee: 0),
        year: 2026,
        payments: const [],
        upToCurrentMonth: true,
        now: DateTime(2026, 8, 15),
      );

      expect(summary.remainingDue, 0);
      expect(summary.month(6).status, MonthStatus.paid);
    });
  });

  group('rounding', () {
    test('round2 keeps money at two decimals', () {
      expect(round2(1500.004), 1500);
      expect(round2(1500.005), 1500.01);
      expect(round2(0.1 + 0.2), 0.3);
    });

    test('floating point sums do not leak into dues', () {
      final ledger = FeeCalculator.monthLedger(
        student: buildStudent(fee: 0.1),
        year: 2026,
        month: 6,
        payments: [
          buildPayment(month: 6, amount: 0.05),
          buildPayment(month: 6, amount: 0.05),
        ],
      );

      expect(ledger.status, MonthStatus.paid);
      expect(ledger.due, 0);
    });
  });
}
