import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../logic/fee_calculator.dart';
import '../models/student_due.dart';
import '../providers/ledger_provider.dart';
import '../services/whatsapp_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/app_widgets.dart';
import '../widgets/payment_bottom_sheet.dart';
import '../widgets/pickers.dart';
import 'student_detail_screen.dart';

/// Fee Dashboard (Option 3, Dark Teal): Expected / Collected / Pending
/// stat cards, 6-month collection chart, paid-vs-due donut, top dues and
/// the latest receipts. All figures come from the existing provider data.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int? _year;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final provider = context.watch<LedgerProvider>();
    final currency = provider.currency;
    final years = provider.availableYears;
    final requestedYear = _year ?? provider.billingYear;
    final year = years.contains(requestedYear) ? requestedYear : years.first;
    final billed = provider.billableMonth;

    var expected = 0.0;
    for (final student in provider.activeStudents) {
      expected += provider.summaryFor(student, year).totalExpected;
    }
    expected = round2(expected);
    final collected = provider.collectedInYear(year);
    final pending = provider.pendingForYear(year);
    final recent = provider.recentPayments(limit: 10);
    final topDues = provider.dueEntries(year: year).take(5).toList();
    final paidFraction = expected <= 0
        ? 0.0
        : (collected / expected).clamp(0.0, 1.0);

    // Last 6 billable months, oldest first.
    final months = <({int year, int month, double collected})>[];
    for (var i = 5; i >= 0; i--) {
      final date = DateTime(billed.year, billed.month - i);
      months.add((
        year: date.year,
        month: date.month,
        collected: provider.collectedInMonth(date.year, date.month),
      ));
    }

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _startQuickPayment,
        icon: const Icon(Icons.add),
        label: const Text('Record payment'),
      ),
      body: RefreshIndicator(
        onRefresh: provider.refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            SafeArea(
              bottom: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${monthName(billed.month)} ${billed.year}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                        Text(
                          'Fee Dashboard',
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _YearPicker(
                    year: year,
                    years: years,
                    onChanged: (value) => setState(() => _year = value),
                  ),
                  const SizedBox(width: 10),
                  const GradientAvatar(name: 'BatchLedger', radius: 22),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _DashboardStat(
                    value: _compactMoney(currency, expected),
                    label: 'Expected',
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _DashboardStat(
                    value: _compactMoney(currency, collected),
                    label: 'Collected',
                    color: AppColors.paid,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _DashboardStat(
                    value: _compactMoney(currency, pending),
                    label: 'Pending due',
                    color: AppColors.gold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Collection · last 6 months',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 16),
                    _CollectionBars(months: months, currency: currency),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        _PaidDonut(fraction: paidFraction),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _LegendLine(
                                color: AppColors.tealBright,
                                text: 'Paid ${money(currency, collected)}',
                              ),
                              const SizedBox(height: 6),
                              _LegendLine(
                                color: AppColors.gold,
                                text: 'Due ${money(currency, pending)}',
                              ),
                              const SizedBox(height: 6),
                              _LegendLine(
                                color: AppColors.textMuted,
                                text:
                                    '${provider.activeStudentCount} active students · '
                                    '${provider.batches.length} '
                                    '${provider.batches.length == 1 ? 'batch' : 'batches'}',
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            SectionHeader(
              title: 'Top dues',
              trailing: Text(
                year == billed.year
                    ? 'Up to ${monthName(billed.month)} $year'
                    : '$year',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ),
            if (provider.batches.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'Open the Batches tab to create your first batch and add students.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              )
            else if (topDues.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_outline,
                        color: AppColors.paid,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'No dues for $year. Everyone is clear.',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              for (final entry in topDues) ...[
                _TopDueTile(
                  entry: entry,
                  currency: currency,
                  onTap: () =>
                      StudentDetailScreen.open(context, entry.student.id!),
                ),
                const SizedBox(height: 10),
              ],
            const SizedBox(height: 10),
            SectionHeader(
              title: 'Recent payments',
              trailing: Text(
                '${recent.length} shown',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ),
            if (recent.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'No payments recorded yet. Tap "Record payment" to add the first receipt.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              )
            else
              Card(
                child: Column(
                  children: [
                    for (var index = 0; index < recent.length; index++) ...[
                      if (index > 0) const Divider(height: 1),
                      _RecentPaymentTile(
                        record: recent[index],
                        currency: currency,
                        onTap: () => StudentDetailScreen.open(
                          context,
                          recent[index].student.id!,
                        ),
                        onResend: () => _resend(recent[index]),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _startQuickPayment() async {
    final provider = context.read<LedgerProvider>();
    if (provider.batches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Create a batch first, then add students to it.'),
        ),
      );
      return;
    }

    final batch = await showBatchPicker(
      context,
      batches: provider.batches,
      currency: provider.currency,
    );
    if (batch == null || !mounted) return;

    final students = provider
        .studentsOf(batch.id!)
        .where((student) => student.isActive)
        .toList();
    final student = await showStudentPicker(
      context,
      batch: batch,
      students: students,
    );
    if (student == null || !mounted) return;

    final now = provider.billableMonth;
    await PaymentBottomSheet.show(
      context,
      student: student,
      batch: batch,
      year: now.year,
      month: now.month,
    );
  }

  Future<void> _resend(PaymentRecord record) async {
    final provider = context.read<LedgerProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final student = provider.studentById(record.student.id) ?? record.student;
    final ledger = FeeCalculator.monthLedger(
      student: student,
      year: record.payment.year,
      month: record.payment.month,
      payments: provider.paymentsOf(student.id ?? -1),
    );
    final summary = provider.summaryFor(student, record.payment.year);
    final text = WhatsAppService.receiptText(
      studentName: student.name,
      batchName: record.batch.name,
      year: record.payment.year,
      month: record.payment.month,
      paidNow: record.payment.amountPaid,
      monthPaidTotal: ledger.paid,
      monthDue: ledger.due,
      yearDue: summary.remainingDue,
      currency: provider.currency,
      date: record.payment.paymentDate,
    );
    final opened = await WhatsAppService.openChat(
      phone: student.whatsappNumber,
      message: text,
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(opened ? 'Opening WhatsApp…' : 'Could not open WhatsApp'),
      ),
    );
  }
}

/// "BDT 60.5k" style compact amount for the stat cards.
String _compactMoney(String currency, double amount) {
  final symbol = currency == 'BDT' ? '৳' : '$currency ';
  if (amount >= 100000) {
    final value = amount / 100000;
    return '$symbol${value.toStringAsFixed(value >= 10 ? 0 : 1)}L';
  }
  if (amount >= 1000) {
    final value = amount / 1000;
    final text = value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(1);
    return '$symbol${text}k';
  }
  return '$symbol${amountText(amount)}';
}

class _YearPicker extends StatelessWidget {
  const _YearPicker({
    required this.year,
    required this.years,
    required this.onChanged,
  });

  final int year;
  final List<int> years;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.tealBright.withValues(alpha: 0.25)),
      ),
      child: PopupMenuButton<int>(
        initialValue: year,
        color: AppColors.backgroundRaised,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onSelected: onChanged,
        itemBuilder: (context) => [
          for (final option in years)
            PopupMenuItem(
              value: option,
              child: Text(
                '$option',
                style: TextStyle(
                  color: option == year
                      ? AppColors.gold
                      : AppColors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$year',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Icon(
                Icons.keyboard_arrow_down,
                color: AppColors.gold,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashboardStat extends StatelessWidget {
  const _DashboardStat({
    required this.value,
    required this.label,
    required this.color,
  });

  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollectionBars extends StatelessWidget {
  const _CollectionBars({required this.months, required this.currency});

  final List<({int year, int month, double collected})> months;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final maxValue = months.fold<double>(
      0,
      (max, entry) => math.max(max, entry.collected),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final entry in months)
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Tooltip(
                  message:
                      '${monthName(entry.month)} ${entry.year}: '
                      '${money(currency, entry.collected)}',
                  child: Container(
                    height: maxValue <= 0
                        ? 10
                        : 12 + 68 * (entry.collected / maxValue),
                    margin: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      gradient: const LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [AppColors.teal, AppColors.gold],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  shortMonth(entry.month),
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PaidDonut extends StatelessWidget {
  const _PaidDonut({required this.fraction});

  final double fraction;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 84,
      height: 84,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: const Size(84, 84),
            painter: _DonutPainter(fraction: fraction),
          ),
          Text(
            '${(fraction * 100).round()}%',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.fraction});

  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final track = Paint()
      ..color = AppColors.gold.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12;
    final arc = Paint()
      ..color = AppColors.tealBright
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect.deflate(6), 0, math.pi * 2, false, track);
    if (fraction > 0) {
      canvas.drawArc(
        rect.deflate(6),
        -math.pi / 2,
        math.pi * 2 * fraction,
        false,
        arc,
      );
    }
  }

  @override
  bool shouldRepaint(_DonutPainter oldDelegate) =>
      oldDelegate.fraction != fraction;
}

class _LegendLine extends StatelessWidget {
  const _LegendLine({required this.color, required this.text});

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class _TopDueTile extends StatelessWidget {
  const _TopDueTile({
    required this.entry,
    required this.currency,
    required this.onTap,
  });

  final StudentDue entry;
  final String currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: GradientAvatar(name: entry.student.name),
        title: Text(
          entry.student.name,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(entry.batch.name),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              money(currency, entry.amount),
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 3),
            const StatusPill(paid: false),
          ],
        ),
      ),
    );
  }
}

class _RecentPaymentTile extends StatelessWidget {
  const _RecentPaymentTile({
    required this.record,
    required this.currency,
    required this.onTap,
    required this.onResend,
  });

  final PaymentRecord record;
  final String currency;
  final VoidCallback onTap;
  final VoidCallback onResend;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      onTap: onTap,
      leading: GradientAvatar(name: record.student.name),
      title: Row(
        children: [
          Expanded(
            child: Text(
              record.student.name,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          Text(
            money(currency, record.payment.amountPaid),
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w800,
              color: AppColors.paid,
            ),
          ),
        ],
      ),
      subtitle: Text(
        '${record.monthLabel} · ${dateTimeLabel(record.payment.paymentDate)}',
      ),
      trailing: IconButton(
        tooltip: 'Resend receipt on WhatsApp',
        icon: const Icon(Icons.send_outlined, color: AppColors.tealBright),
        onPressed: onResend,
      ),
    );
  }
}
