import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/student.dart';
import '../providers/ledger_provider.dart';
import '../utils/formatters.dart';
import '../widgets/app_widgets.dart';
import '../widgets/forms.dart';
import 'student_detail_screen.dart';

/// Students inside one batch, with live due badges and search.
class BatchDetailScreen extends StatefulWidget {
  const BatchDetailScreen({super.key, required this.batchId});

  final int batchId;

  static Future<void> open(BuildContext context, int batchId) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BatchDetailScreen(batchId: batchId),
      ),
    );
  }

  @override
  State<BatchDetailScreen> createState() => _BatchDetailScreenState();
}

class _BatchDetailScreenState extends State<BatchDetailScreen> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LedgerProvider>();
    final batch = provider.batchById(widget.batchId);

    if (batch == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('This batch no longer exists.')),
      );
    }

    final currency = provider.currency;
    final allStudents = provider.studentsOf(batch.id!);
    final query = _query.trim().toLowerCase();
    final students = query.isEmpty
        ? allStudents
        : allStudents.where((student) {
            return student.name.toLowerCase().contains(query) ||
                student.whatsappNumber.contains(query);
          }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(batch.name),
        actions: [
          IconButton(
            tooltip: 'Edit batch',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => BatchFormSheet.show(context, initial: batch),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => StudentFormSheet.show(context, batch: batch),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Add student'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                hintText: 'Search name or number',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Text(
                  '${allStudents.length} students',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const Spacer(),
                Text(
                  batch.schedule ?? 'No schedule set',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: students.isEmpty
                ? EmptyState(
                    icon: Icons.person_search_outlined,
                    title: query.isEmpty ? 'No students yet' : 'No matches',
                    message: query.isEmpty
                        ? 'Add a student to start tracking their monthly fee.'
                        : 'Try a different name or number.',
                    action: query.isEmpty
                        ? FilledButton.icon(
                            onPressed: () =>
                                StudentFormSheet.show(context, batch: batch),
                            icon: const Icon(Icons.person_add_alt_1),
                            label: const Text('Add student'),
                          )
                        : null,
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                    itemCount: students.length,
                    itemBuilder: (context, index) {
                      final student = students[index];
                      return _StudentRow(
                        student: student,
                        currency: currency,
                        due: provider.dueNow(student),
                        onTap: () => StudentDetailScreen.open(
                          context,
                          student.id!,
                        ),
                        onEdit: () => StudentFormSheet.show(
                          context,
                          batch: batch,
                          initial: student,
                        ),
                        onToggleActive: () => provider.setStudentActive(
                          student,
                          !student.isActive,
                        ),
                        onDelete: () => _deleteStudent(provider, student),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteStudent(
    LedgerProvider provider,
    Student student,
  ) async {
    final confirmed = await confirmAction(
      context,
      title: 'Delete ${student.name}?',
      message:
          'All payment history for this student will be deleted permanently. '
          'If you only want to stop tracking them, mark them inactive instead.',
    );
    if (!confirmed || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await provider.deleteStudent(student.id!);
      messenger.showSnackBar(
        SnackBar(content: Text('${student.name} deleted')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not delete student: $error')),
      );
    }
  }
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({
    required this.student,
    required this.currency,
    required this.due,
    required this.onTap,
    required this.onEdit,
    required this.onToggleActive,
    required this.onDelete,
  });

  final Student student;
  final String currency;
  final double due;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onToggleActive;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primaryContainer,
          child: Text(
            initialOf(student.name),
            style: TextStyle(
              color: theme.colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        title: Text(
          student.name,
          style: student.isActive
              ? null
              : TextStyle(color: theme.disabledColor),
        ),
        subtitle: Text(
          student.isActive
              ? student.whatsappNumber
              : '${student.whatsappNumber} · Inactive',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DueBadge(amount: due, currency: currency),
            PopupMenuButton<String>(
              onSelected: (value) {
                switch (value) {
                  case 'edit':
                    onEdit();
                  case 'toggle':
                    onToggleActive();
                  case 'delete':
                    onDelete();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'edit',
                  child: ListTile(
                    leading: Icon(Icons.edit_outlined),
                    title: Text('Edit student'),
                  ),
                ),
                PopupMenuItem(
                  value: 'toggle',
                  child: ListTile(
                    leading: Icon(
                      student.isActive
                          ? Icons.pause_circle_outline
                          : Icons.play_circle_outline,
                    ),
                    title: Text(
                      student.isActive ? 'Mark inactive' : 'Mark active',
                    ),
                  ),
                ),
                const PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    leading: Icon(Icons.delete_outline),
                    title: Text('Delete student'),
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
