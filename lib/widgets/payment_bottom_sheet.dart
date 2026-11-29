import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../logic/fee_calculator.dart';
import '../models/batch.dart';
import '../models/student.dart';
import '../providers/ledger_provider.dart';
import '../services/whatsapp_service.dart';
import '../utils/formatters.dart';

/// Records a payment for one student/month and optionally sends the receipt.
class PaymentBottomSheet extends StatefulWidget {
  const PaymentBottomSheet({
    super.key,
    required this.student,
    required this.batch,
    required this.year,
    required this.month,
  });

  final Student student;
  final Batch batch;
  final int year;
  final int month;

  static Future<bool?> show(
    BuildContext context, {
    required Student student,
    required Batch batch,
    required int year,
    required int month,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => PaymentBottomSheet(
        student: student,
        batch: batch,
        year: year,
        month: month,
      ),
    );
  }

  @override
  State<PaymentBottomSheet> createState() => _PaymentBottomSheetState();
}

class _PaymentBottomSheetState extends State<PaymentBottomSheet> {
  final _formKey = GlobalKey<FormState>();
  final _note = TextEditingController();
  late final TextEditingController _amount;
  late final MonthLedger _ledger;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final provider = context.read<LedgerProvider>();
    _ledger = FeeCalculator.monthLedger(
      student: widget.student,
      year: widget.year,
      month: widget.month,
      payments: provider.paymentsOf(widget.student.id ?? -1),
    );
    final remaining = round2(_ledger.fee - _ledger.paid);
    _amount = TextEditingController(
      text: remaining > 0 ? amountText(remaining) : '',
    );
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  double get _remaining => round2(_ledger.fee - _ledger.paid);

  Future<void> _save({required bool sendWhatsApp}) async {
    if (!_formKey.currentState!.validate()) return;
    final studentId = widget.student.id;
    if (studentId == null) return;

    final amount = parseAmount(_amount.text);
    if (amount == null || amount <= 0) return;

    setState(() => _saving = true);
    final provider = context.read<LedgerProvider>();
    final messenger = ScaffoldMessenger.of(context);

    try {
      await provider.addPayment(
        studentId: studentId,
        year: widget.year,
        month: widget.month,
        amount: amount,
        note: _note.text,
      );

      final student = provider.studentById(studentId) ?? widget.student;
      final ledger = FeeCalculator.monthLedger(
        student: student,
        year: widget.year,
        month: widget.month,
        payments: provider.paymentsOf(studentId),
      );
      final summary = provider.summaryFor(student, widget.year);
      final receipt = WhatsAppService.receiptText(
        studentName: student.name,
        batchName: widget.batch.name,
        year: widget.year,
        month: widget.month,
        paidNow: amount,
        monthPaidTotal: ledger.paid,
        monthDue: ledger.due,
        yearDue: summary.remainingDue,
        currency: provider.currency,
      );

      if (!mounted) return;
      Navigator.of(context).pop(true);

      if (sendWhatsApp) {
        final opened = await WhatsAppService.openChat(
          phone: student.whatsappNumber,
          message: receipt,
        );
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              opened
                  ? 'Receipt ready in WhatsApp'
                  : 'Payment saved, but WhatsApp could not be opened',
            ),
          ),
        );
      } else {
        messenger.showSnackBar(
          const SnackBar(content: Text('Payment saved')),
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(content: Text('Could not save payment: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currency = context.read<LedgerProvider>().currency;
    final entered = parseAmount(_amount.text) ?? 0;
    final advance = entered > _remaining ? round2(entered - _remaining) : 0.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Record payment',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${widget.student.name} · ${widget.batch.name}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.5,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      yearMonthLabel(widget.year, widget.month),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        _Fact(
                          label: 'Fee',
                          value: money(currency, _ledger.fee),
                        ),
                        _Fact(
                          label: 'Paid so far',
                          value: money(currency, _ledger.paid),
                        ),
                        _Fact(
                          label: 'Remaining',
                          value: money(
                            currency,
                            _remaining > 0 ? _remaining : 0,
                          ),
                          accent: _remaining > 0
                              ? theme.colorScheme.error
                              : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _amount,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Amount received',
                  prefixText: '$currency ',
                ),
                onChanged: (_) => setState(() {}),
                validator: (value) {
                  final amount = parseAmount(value ?? '');
                  if (amount == null || amount <= 0) {
                    return 'Enter an amount greater than zero';
                  }
                  return null;
                },
              ),
              if (advance > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '${money(currency, advance)} above the balance will be saved as advance.',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _note,
                maxLines: 2,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  hintText: 'Cash received at class',
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _saving ? null : () => _save(sendWhatsApp: true),
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded, size: 18),
                label: const Text('Save & send on WhatsApp'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _saving ? null : () => _save(sendWhatsApp: false),
                child: const Text('Save only'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value, this.accent});

  final String label;
  final String value;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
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
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
