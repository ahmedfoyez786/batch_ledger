import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../logic/fee_calculator.dart';
import '../models/batch.dart';
import '../models/payment.dart';
import '../models/student.dart';
import '../providers/ledger_provider.dart';
import '../services/pdf_service.dart';
import '../services/whatsapp_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/app_widgets.dart';
import '../widgets/month_grid_tile.dart';
import '../widgets/payment_bottom_sheet.dart';

/// 12-month ledger, transaction history and PDF proof for one student.
class StudentDetailScreen extends StatefulWidget {
  const StudentDetailScreen({super.key, required this.studentId});

  final int studentId;

  static Future<void> open(BuildContext context, int studentId) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StudentDetailScreen(studentId: studentId),
      ),
    );
  }

  @override
  State<StudentDetailScreen> createState() => _StudentDetailScreenState();
}

class _StudentDetailScreenState extends State<StudentDetailScreen> {
  int _year = DateTime.now().year;
  int _startMonth = 1;
  int _endMonth = 12;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LedgerProvider>();
    final student = provider.studentById(widget.studentId);

    if (student == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('This student no longer exists.')),
      );
    }

    final batch = provider.batchById(student.batchId);
    final currency = provider.currency;
    final years = provider.availableYears;
    final year = years.contains(_year) ? _year : years.first;
    final summary = provider.summaryFor(student, year,
        startMonth: _startMonth, endMonth: _endMonth,
        upToCurrentMonth: false);
    final payments = provider.paymentsOf(student.id ?? -1);
    final now = DateTime.now();

    return Scaffold(
      appBar: AppBar(
        title: Text(student.name),
        actions: [
          PopupMenuButton<String>(
            enabled: !_busy,
            tooltip: 'Export',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onSelected: (value) => _exportProof(
              student: student,
              batch: batch,
              share: value == 'share',
            ),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'share',
                child: ListTile(
                  leading: Icon(Icons.ios_share),
                  title: Text('Share PDF proof'),
                ),
              ),
              PopupMenuItem(
                value: 'print',
                child: ListTile(
                  leading: Icon(Icons.print_outlined),
                  title: Text('Print statement'),
                ),
              ),
            ],
          ),
        ],
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
      ),
      floatingActionButton: batch == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () => PaymentBottomSheet.show(
                context,
                student: student,
                batch: batch,
                year: now.year,
                month: now.month,
              ),
              icon: const Icon(Icons.add),
              label: const Text('Add payment'),
            ),
      body: RefreshIndicator(
        onRefresh: provider.refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            _HeaderCard(
              student: student,
              batch: batch,
              summary: summary,
              currency: currency,
            ),
            const SizedBox(height: 16),
            _yearSelector(years, year),
            const SizedBox(height: 10),
            _monthRangeSelector(),
            const SizedBox(height: 10),
            _grid(student: student, batch: batch, summary: summary, year: year),
            const SizedBox(height: 10),
            const Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [
                LegendDot(color: AppColors.paid, label: 'Paid'),
                LegendDot(color: AppColors.partial, label: 'Partial'),
                LegendDot(color: AppColors.due, label: 'Due'),
                LegendDot(color: AppColors.notEnrolled, label: 'Not enrolled'),
              ],
            ),
            const SizedBox(height: 20),
            SectionHeader(
              title: 'Transactions',
              trailing: Text(
                '${payments.length} total',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            if (payments.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'No payments recorded yet. Tap a month above to add the first one.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              )
            else
              Card(
                child: Column(
                  children: [
                    for (var index = 0; index < payments.length; index++) ...[
                      if (index > 0) const Divider(height: 1),
                      _PaymentTile(
                        payment: payments[index],
                        currency: currency,
                        onResend: () => _resend(student, payments[index]),
                        onSharePdf: () =>
                            _shareReceipt(student, payments[index]),
                        onDelete: () => _delete(payments[index]),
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

  Widget _yearSelector(List<int> years, int year) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        child: Row(
          children: [
            const Icon(Icons.calendar_month_outlined, size: 18),
            const SizedBox(width: 8),
            const Text('Ledger year'),
            const Spacer(),
            DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                value: year,
                items: [
                  for (final option in years)
                    DropdownMenuItem(value: option, child: Text('$option')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _year = value);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _monthRangeSelector() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        child: Row(
          children: [
            const Icon(Icons.calendar_today_outlined, size: 18),
            const SizedBox(width: 8),
            const Text('Month range'),
            const Spacer(),
            Row(
              children: [
                // Start month dropdown
                // Start month dropdown
                Expanded(
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: _startMonth,
                      isExpanded: true,
                      hint: const Text('From'),
                      items: [
                        for (var month = 1; month <= 12; month++)
                          DropdownMenuItem(value: month, child: Text(monthName(month))),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _startMonth = value);
                        }
                      },
                    ),
                  ),
                ),
                // End month dropdown
                Expanded(
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: _endMonth,
                      isExpanded: true,
                      hint: const Text('To'),
                      items: [
                        for (var month = 1; month <= 12; month++)
                          DropdownMenuItem(value: month, child: Text(monthName(month))),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _endMonth = value);
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _grid({
    required Student student,
    required Batch? batch,
    required StudentYearSummary summary,
    required int year,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 520 ? 4 : 3;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 12,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 1.05,
          ),
          itemBuilder: (context, index) {
            final month = index + 1;
            final ledger = summary.month(month);
            return MonthGridTile(
              ledger: ledger,
              onTap: batch == null
                  ? null
                  : () => PaymentBottomSheet.show(
                      context,
                      student: student,
                      batch: batch,
                      year: year,
                      month: month,
                    ),
            );
          },
        );
      },
    );
  }

  Future<void> _resend(Student student, Payment payment) async {
    final provider = context.read<LedgerProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final ledger = FeeCalculator.monthLedger(
      student: student,
      year: payment.year,
      month: payment.month,
      payments: provider.paymentsOf(student.id ?? -1),
    );
    final summary = provider.summaryFor(student, payment.year);
    final text = WhatsAppService.receiptText(
      studentName: student.name,
      batchName: provider.batchById(student.batchId)?.name ?? 'Batch',
      year: payment.year,
      month: payment.month,
      paidNow: payment.amountPaid,
      monthPaidTotal: ledger.paid,
      monthDue: ledger.due,
      yearDue: summary.remainingDue,
      currency: provider.currency,
      date: payment.paymentDate,
    );
    final opened = await WhatsAppService.openChat(
      phone: student.whatsappNumber,
      message: text,
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          opened ? 'Opening WhatsApp…' : 'Could not open WhatsApp',
        ),
      ),
    );
  }

  Future<void> _shareReceipt(Student student, Payment payment) async {
    final provider = context.read<LedgerProvider>();
    final batch = provider.batchById(student.batchId);
    if (batch == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final ledger = FeeCalculator.monthLedger(
      student: student,
      year: payment.year,
      month: payment.month,
      payments: provider.paymentsOf(student.id ?? -1),
    );
    final summary = provider.summaryFor(student, payment.year);

    try {
      final bytes = await PdfService.receipt(
        student: student,
        batch: batch,
        year: payment.year,
        month: payment.month,
        paidNow: payment.amountPaid,
        ledger: ledger,
        yearDue: summary.remainingDue,
        currency: provider.currency,
        generatedAt: payment.paymentDate,
      );
      await PdfService.sharePdf(
        bytes,
        'BatchLedger_Receipt_${safeFileName(student.name)}_'
            '${payment.year}_${payment.month}.pdf',
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not create receipt: $error')),
      );
    }
  }

  Future<void> _delete(Payment payment) async {
    final confirmed = await confirmAction(
      context,
      title: 'Delete this payment?',
      message:
          '${money(context.read<LedgerProvider>().currency, payment.amountPaid)} '
          'recorded for ${yearMonthLabel(payment.year, payment.month)} will be removed. '
          'The month will show as due again.',
    );
    if (!confirmed || !mounted) return;
    final provider = context.read<LedgerProvider>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await provider.deletePayment(payment.id!);
      messenger.showSnackBar(
        const SnackBar(content: Text('Payment deleted')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not delete payment: $error')),
      );
    }
  }

  Future<void> _exportProof({
    required Student student,
    required Batch? batch,
    required bool share,
  }) async {
    if (batch == null) return;
    setState(() => _busy = true);
    final provider = context.read<LedgerProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final year = _year;
    final summary = provider.summaryFor(
      student,
      year,
      startMonth: _startMonth,
      endMonth: _endMonth,
      upToCurrentMonth: false,
    );

    try {
      final bytes = await PdfService.yearStatement(
        student: student,
        batch: batch,
        summary: summary,
        currency: provider.currency,
        generatedAt: DateTime.now(),
        upToCurrentMonth: false,
      );
      final name = 'BatchLedger_${safeFileName(student.name)}_$year.pdf';
      if (share) {
        await PdfService.sharePdf(bytes, name);
      } else {
        await PdfService.printPdf(bytes, name: name);
      }
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not create PDF: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    required this.student,
    required this.batch,
    required this.summary,
    required this.currency,
  });

  final Student student;
  final Batch? batch;
  final StudentYearSummary summary;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final initial = student.name.trim().isEmpty
        ? '?'
        : student.name.trim().substring(0, 1).toUpperCase();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Text(
                    initial,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        student.name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        batch?.name ?? 'No batch',
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        student.whatsappNumber,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (!student.isActive)
                  Chip(
                    label: const Text('Inactive'),
                    visualDensity: VisualDensity.compact,
                    labelStyle: theme.textTheme.labelSmall,
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _MiniStat(
                    label: 'Monthly fee',
                    value: money(currency, student.monthlyFee),
                  ),
                ),
                Expanded(
                  child: _MiniStat(
                    label: 'Joined',
                    value: joinedLabel(
                      student.joiningYear,
                      student.joiningMonth,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _MiniStat(
                    label: 'Paid in ${summary.year}',
                    value: money(currency, summary.totalPaid),
                    color: AppColors.paid,
                  ),
                ),
                Expanded(
                  child: _MiniStat(
                    label: 'Due in ${summary.year}',
                    value: money(currency, summary.remainingDue),
                    color: summary.remainingDue > 0
                        ? AppColors.due
                        : AppColors.paid,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _PaymentTile extends StatelessWidget {
  const _PaymentTile({
    required this.payment,
    required this.currency,
    required this.onResend,
    required this.onSharePdf,
    required this.onDelete,
  });

  final Payment payment;
  final String currency;
  final VoidCallback onResend;
  final VoidCallback onSharePdf;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = [
      dateTimeLabel(payment.paymentDate),
      if (payment.note != null) payment.note!,
    ].join(' · ');

    return ListTile(
      leading: CircleAvatar(
        backgroundColor: AppColors.paid.withValues(alpha: 0.12),
        child: const Icon(
          Icons.receipt_long_outlined,
          size: 18,
          color: AppColors.paid,
        ),
      ),
      title: Row(
        children: [
          Expanded(child: Text(yearMonthLabel(payment.year, payment.month))),
          Text(
            money(currency, payment.amountPaid),
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: PopupMenuButton<String>(
        onSelected: (value) {
          if (value == 'resend') onResend();
          if (value == 'pdf') onSharePdf();
          if (value == 'delete') onDelete();
        },
        itemBuilder: (_) => const [
          PopupMenuItem(
            value: 'resend',
            child: ListTile(
              leading: Icon(Icons.send_outlined),
              title: Text('Resend receipt'),
            ),
          ),
          PopupMenuItem(
            value: 'pdf',
            child: ListTile(
              leading: Icon(Icons.picture_as_pdf_outlined),
              title: Text('Share PDF receipt'),
            ),
          ),
          PopupMenuItem(
            value: 'delete',
            child: ListTile(
              leading: Icon(Icons.delete_outline),
              title: Text('Delete payment'),
            ),
          ),
        ],
      ),
    );
  }
}
