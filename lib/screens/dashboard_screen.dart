import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../logic/fee_calculator.dart';
import '../providers/ledger_provider.dart';
import '../services/whatsapp_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/app_widgets.dart';
import '../widgets/payment_bottom_sheet.dart';
import '../widgets/pickers.dart';
import 'student_detail_screen.dart';

/// Year summary, quick payment entry and the latest receipts.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int? _year;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LedgerProvider>();
    final currency = provider.currency;
    final years = provider.availableYears;
    final requestedYear = _year ?? provider.billingYear;
    final year = years.contains(requestedYear) ? requestedYear : years.first;
    final billed = provider.billableMonth;

    final collectedLastMonth = provider.collectedInMonth(
      billed.year,
      billed.month,
    );
    final pending = provider.pendingForYear(year);
    final recent = provider.recentPayments(limit: 10);
    final pendingCaption = year == billed.year
        ? 'Up to ${monthName(billed.month)} $year'
        : year < billed.year
            ? 'Full year $year'
            : 'Nothing billed yet';

    return Scaffold(
      appBar: AppBar(
        title: const Text('BatchLedger'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                value: year,
                borderRadius: BorderRadius.circular(12),
                items: [
                  for (final option in years)
                    DropdownMenuItem(value: option, child: Text('$option')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _year = value);
                },
              ),
            ),
          ),
        ],
      ),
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
            Row(
              children: [
                Expanded(
                  child: StatCard(
                    label: 'Collected last month',
                    value: money(currency, collectedLastMonth),
                    icon: Icons.savings_outlined,
                    accent: AppColors.paid,
                    caption: '${monthName(billed.month)} ${billed.year}',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: StatCard(
                    label: 'Pending due',
                    value: money(currency, pending),
                    icon: Icons.hourglass_bottom,
                    accent: AppColors.due,
                    caption: pendingCaption,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            StatCard(
              label: 'Active students',
              value: '${provider.activeStudentCount}',
              icon: Icons.people_alt_outlined,
              caption:
                  '${provider.batches.length} ${provider.batches.length == 1 ? 'batch' : 'batches'} · ${provider.students.length} total on record',
            ),
            const SizedBox(height: 20),
            SectionHeader(
              title: 'Recent payments',
              trailing: Text(
                '${recent.length} shown',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            if (provider.batches.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'Open the Batches tab to create your first batch and add students.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              )
            else if (recent.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'No payments recorded yet. Tap "Record payment" to add the first receipt.',
                    style: Theme.of(context).textTheme.bodyMedium,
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
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.primaryContainer,
        child: Text(
          initialOf(record.student.name),
          style: TextStyle(
            color: theme.colorScheme.onPrimaryContainer,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      title: Row(
        children: [
          Expanded(child: Text(record.student.name)),
          Text(
            money(currency, record.payment.amountPaid),
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      subtitle: Text(
        '${record.monthLabel} · ${dateTimeLabel(record.payment.paymentDate)}',
      ),
      trailing: IconButton(
        tooltip: 'Resend receipt on WhatsApp',
        icon: const Icon(Icons.send_outlined),
        onPressed: onResend,
      ),
    );
  }
}
