import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/batch.dart';
import '../models/student.dart';
import '../providers/ledger_provider.dart';
import '../utils/formatters.dart';

/// Create or edit a batch.
class BatchFormSheet extends StatefulWidget {
  const BatchFormSheet({super.key, this.initial});

  final Batch? initial;

  static Future<bool?> show(BuildContext context, {Batch? initial}) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => BatchFormSheet(initial: initial),
    );
  }

  @override
  State<BatchFormSheet> createState() => _BatchFormSheetState();
}

class _BatchFormSheetState extends State<BatchFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _fee;
  late final TextEditingController _schedule;
  bool _saving = false;

  bool get _isEditing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.initial?.name ?? '');
    _fee = TextEditingController(
      text: widget.initial == null
          ? ''
          : amountText(widget.initial!.defaultFee),
    );
    _schedule = TextEditingController(text: widget.initial?.schedule ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _fee.dispose();
    _schedule.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final provider = context.read<LedgerProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final fee = parseAmount(_fee.text) ?? 0;
    try {
      if (_isEditing) {
        await provider.updateBatch(
          widget.initial!.copyWith(
            name: _name.text.trim(),
            defaultFee: fee,
            schedule: _schedule.text.trim(),
            clearSchedule: _schedule.text.trim().isEmpty,
          ),
        );
      } else {
        await provider.addBatch(
          name: _name.text.trim(),
          defaultFee: fee,
          schedule: _schedule.text.trim(),
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(content: Text('Could not save batch: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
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
                _isEditing ? 'Edit batch' : 'New batch',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Batch name',
                  hintText: 'HSC Batch A',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Enter a batch name';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _fee,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Default monthly fee',
                  prefixText: '${context.read<LedgerProvider>().currency} ',
                ),
                validator: (value) {
                  final amount = parseAmount(value ?? '');
                  if (amount == null || amount <= 0) {
                    return 'Enter a fee greater than zero';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _schedule,
                decoration: const InputDecoration(
                  labelText: 'Schedule (optional)',
                  hintText: 'Sat-Mon-Wed 4:00 PM',
                ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(_isEditing ? 'Save changes' : 'Create batch'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Create or edit a student inside a batch.
class StudentFormSheet extends StatefulWidget {
  const StudentFormSheet({super.key, required this.batch, this.initial});

  final Batch batch;
  final Student? initial;

  static Future<bool?> show(
    BuildContext context, {
    required Batch batch,
    Student? initial,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => StudentFormSheet(batch: batch, initial: initial),
    );
  }

  @override
  State<StudentFormSheet> createState() => _StudentFormSheetState();
}

class _StudentFormSheetState extends State<StudentFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _fee;
  late int _joiningMonth;
  late int _joiningYear;
  late bool _isActive;
  bool _saving = false;

  bool get _isEditing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final initial = widget.initial;
    _name = TextEditingController(text: initial?.name ?? '');
    _phone = TextEditingController(text: initial?.whatsappNumber ?? '');
    _fee = TextEditingController(
      text: amountText(initial?.monthlyFee ?? widget.batch.defaultFee),
    );
    _joiningMonth = initial?.joiningMonth ?? now.month;
    _joiningYear = initial?.joiningYear ?? now.year;
    _isActive = initial?.isActive ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _fee.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final provider = context.read<LedgerProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final fee = parseAmount(_fee.text) ?? 0;
    try {
      if (_isEditing) {
        await provider.updateStudent(
          widget.initial!.copyWith(
            name: _name.text.trim(),
            whatsappNumber: _phone.text.trim(),
            monthlyFee: fee,
            joiningYear: _joiningYear,
            joiningMonth: _joiningMonth,
            isActive: _isActive,
          ),
        );
      } else {
        await provider.addStudent(
          batchId: widget.batch.id!,
          name: _name.text.trim(),
          whatsappNumber: _phone.text.trim(),
          monthlyFee: fee,
          joiningYear: _joiningYear,
          joiningMonth: _joiningMonth,
          isActive: _isActive,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(content: Text('Could not save student: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final years = [
      for (var year = DateTime.now().year - 4;
          year <= DateTime.now().year + 2;
          year++)
        year,
    ];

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
                _isEditing ? 'Edit student' : 'New student',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              Text(
                widget.batch.name,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Student name'),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Enter the student name';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'WhatsApp number',
                  hintText: '017XXXXXXXX',
                  helperText: 'Used for instant receipts',
                ),
                validator: (value) {
                  final digits = (value ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                  if (digits.length < 10 || digits.length > 15) {
                    return 'Enter a valid phone number';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _fee,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Monthly fee',
                  prefixText: '${context.read<LedgerProvider>().currency} ',
                ),
                validator: (value) {
                  final amount = parseAmount(value ?? '');
                  if (amount == null || amount <= 0) {
                    return 'Enter a fee greater than zero';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _joiningMonth,
                      decoration: const InputDecoration(
                        labelText: 'Joining month',
                      ),
                      items: [
                        for (var month = 1; month <= 12; month++)
                          DropdownMenuItem(
                            value: month,
                            child: Text(monthName(month)),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _joiningMonth = value);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _joiningYear,
                      decoration: const InputDecoration(
                        labelText: 'Joining year',
                      ),
                      items: [
                        for (final year in years)
                          DropdownMenuItem(
                            value: year,
                            child: Text('$year'),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _joiningYear = value);
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _isActive,
                onChanged: (value) => setState(() => _isActive = value),
                title: const Text('Active student'),
                subtitle: const Text(
                  'Inactive students stay in the ledger but are hidden from due reports.',
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(_isEditing ? 'Save changes' : 'Add student'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
