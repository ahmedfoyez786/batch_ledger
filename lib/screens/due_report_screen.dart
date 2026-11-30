import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../logic/fee_calculator.dart';
import '../models/student_due.dart';
import '../providers/ledger_provider.dart';
import '../services/pdf_service.dart';
import '../services/whatsapp_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/app_widgets.dart';
import 'student_detail_screen.dart';

/// Year-end clarity: everyone who still owes money, sorted by amount.
class DueReportScreen extends StatefulWidget {
  const DueReportScreen({super.key});

  @override
  State<DueReportScreen> createState() => _DueReportScreenState();
}

class _DueReportScreenState extends State<DueReportScreen> {
  int? _year;
  int? _batchId;
  bool _upToCurrentMonth = true;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LedgerProvider>();
    final currency = provider.currency;
    final years = provider.availableYears;
    final requestedYear = _year ?? provider.billingYear;
    final year = years.contains(requestedYear) ? requestedYear : years.first;
    final batchId = provider.batchById(_batchId) == null ? null : _batchId;
    final entries = provider.dueEntries(
      year: year,
      batchId: batchId,
      upToCurrentMonth: _upToCurrentMonth,
    );
    final total = entries.fold<double>(0, (sum, entry) => sum + entry.amount);
    final batchLabel = batchId == null
        ? 'All batches'
        : provider.batchById(batchId)!.name;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Due Report'),
        actions: [
          IconButton(
            tooltip: 'Export due summary PDF',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: entries.isEmpty
                ? null
                : () => _exportPdf(
                    entries: entries,
                    year: year,
                    batchLabel: batchLabel,
                  ),
          ),
        ],
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
      ),
      body: RefreshIndicator(
        onRefresh: provider.refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            _filters(provider, years, year, batchId),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(
                      entries.isEmpty
                          ? Icons.check_circle_outline
                          : Icons.hourglass_bottom,
                      color: entries.isEmpty ? AppColors.paid : AppColors.due,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        entries.isEmpty
                            ? 'No outstanding dues for this selection'
                            : '${entries.length} '
                                  '${entries.length == 1 ? 'student' : 'students'} with dues',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    Text(
                      money(currency, total),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: entries.isEmpty
                            ? AppColors.paid
                            : AppColors.due,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (entries.isEmpty)
              const EmptyState(
                icon: Icons.emoji_events_outlined,
                title: 'All clear',
                message:
                    'Every student is settled for this selection. '
                    'Switch the scope to "Full year" to see what is still expected.',
              )
            else
              for (final entry in entries)
                _DueTile(
                  entry: entry,
                  currency: currency,
                  onTap: () =>
                      StudentDetailScreen.open(context, entry.student.id!),
                  onRemind: () => _sendReminder(entry),
                ),
          ],
        ),
      ),
    );
  }

  Widget _filters(
    LedgerProvider provider,
    List<int> years,
    int year,
    int? batchId,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: year,
                    decoration: const InputDecoration(labelText: 'Year'),
                    items: [
                      for (final option in years)
                        DropdownMenuItem(
                          value: option,
                          child: Text('$option'),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _year = value);
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<int?>(
                    initialValue: batchId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Batch'),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('All batches'),
                      ),
                      for (final batch in provider.batches)
                        DropdownMenuItem<int?>(
                          value: batch.id,
                          child: Text(batch.name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (value) => setState(() => _batchId = value),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: true,
                    label: Text('Up to now'),
                    icon: Icon(Icons.today_outlined, size: 16),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text('Full year'),
                    icon: Icon(Icons.event_available_outlined, size: 16),
                  ),
                ],
                selected: {_upToCurrentMonth},
                onSelectionChanged: (selection) {
                  setState(() => _upToCurrentMonth = selection.first);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _sendReminder(StudentDue entry) async {
    final provider = context.read<LedgerProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final text = WhatsAppService.reminderText(
      studentName: entry.student.name,
      batchName: entry.batch.name,
      outstanding: entry.amount,
      unpaidMonths: entry.summary.dueMonths
          .map((ledger) => ledger.month)
          .toList(),
      currency: provider.currency,
    );
    final opened = await WhatsAppService.openChat(
      phone: entry.student.whatsappNumber,
      message: text,
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(opened ? 'Reminder ready in WhatsApp' : 'Could not open WhatsApp'),
      ),
    );
  }

  Future<void> _exportPdf({
    required List<StudentDue> entries,
    required int year,
    required String batchLabel,
  }) async {
    setState(() => _busy = true);
    final provider = context.read<LedgerProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final now = DateTime.now();
    final billed = FeeCalculator.billableThrough(now);
    final scope = !_upToCurrentMonth
        ? 'Full year $year'
        : year == billed.year
            ? 'Up to ${monthName(billed.month)} $year'
            : year < billed.year
                ? 'Full year $year'
                : 'Nothing billed yet';

    try {
      final bytes = await PdfService.dueSummary(
        year: year,
        batchLabel: batchLabel,
        scopeLabel: scope,
        rows: entries,
        currency: provider.currency,
        generatedAt: now,
      );
      await PdfService.sharePdf(
        bytes,
        'BatchLedger_DueReport_${year}_${safeFileName(batchLabel)}.pdf',
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not create report: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _DueTile extends StatelessWidget {
  const _DueTile({
    required this.entry,
    required this.currency,
    required this.onTap,
    required this.onRemind,
  });

  final StudentDue entry;
  final String currency;
  final VoidCallback onTap;
  final VoidCallback onRemind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final months = entry.summary.dueMonths.isEmpty
        ? 'As per ledger'
        : entry.summary.dueMonths
              .map((ledger) => shortMonth(ledger.month))
              .join(', ');

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: AppColors.due.withValues(alpha: 0.12),
          child: Text(
            initialOf(entry.student.name),
            style: const TextStyle(
              color: AppColors.due,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        title: Row(
          children: [
            Expanded(child: Text(entry.student.name)),
            Text(
              money(currency, entry.amount),
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
                color: AppColors.due,
              ),
            ),
          ],
        ),
        subtitle: Text(
          '${entry.batch.name} · Due: $months',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: IconButton(
          tooltip: 'Send WhatsApp reminder',
          icon: const Icon(Icons.send_outlined),
          onPressed: onRemind,
        ),
      ),
    );
  }
}
