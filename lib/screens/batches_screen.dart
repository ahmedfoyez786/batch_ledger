import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/batch.dart';
import '../providers/ledger_provider.dart';
import '../widgets/app_widgets.dart';
import '../widgets/forms.dart';
import 'batch_detail_screen.dart';

/// All batches, each showing how many students still owe money.
class BatchesScreen extends StatelessWidget {
  const BatchesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LedgerProvider>();
    final batches = provider.batches;

    return Scaffold(
      appBar: AppBar(title: const Text('Batches')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => BatchFormSheet.show(context),
        icon: const Icon(Icons.add),
        label: const Text('New batch'),
      ),
      body: batches.isEmpty
          ? EmptyState(
              icon: Icons.groups_2_outlined,
              title: 'No batches yet',
              message:
                  'Create a batch like "HSC Batch A" or "Class 9 Morning", '
                  'then add your students to it.',
              action: FilledButton.icon(
                onPressed: () => BatchFormSheet.show(context),
                icon: const Icon(Icons.add),
                label: const Text('Create batch'),
              ),
            )
          : RefreshIndicator(
              onRefresh: provider.refresh,
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                itemCount: batches.length,
                itemBuilder: (context, index) {
                  final batch = batches[index];
                  return _BatchCard(batch: batch);
                },
              ),
            ),
    );
  }
}

class _BatchCard extends StatelessWidget {
  const _BatchCard({required this.batch});

  final Batch batch;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LedgerProvider>();
    final theme = Theme.of(context);
    final students = provider.studentsOf(batch.id!);
    final withDues = students.where((student) {
      return student.isActive && provider.dueNow(student) > 0;
    }).length;

    final details = <String>[
      '${students.length} ${students.length == 1 ? 'student' : 'students'}',
      if (withDues > 0) '$withDues with dues',
      if (batch.schedule != null) batch.schedule!,
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
        onTap: () => BatchDetailScreen.open(context, batch.id!),
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primaryContainer,
          child: Icon(
            Icons.groups_2_outlined,
            color: theme.colorScheme.onPrimaryContainer,
          ),
        ),
        title: Text(
          batch.name,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(details.join(' · ')),
        trailing: PopupMenuButton<String>(
          onSelected: (value) async {
            if (value == 'edit') {
              await BatchFormSheet.show(context, initial: batch);
            } else if (value == 'delete') {
              await _delete(context, provider);
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: 'edit',
              child: ListTile(
                leading: Icon(Icons.edit_outlined),
                title: Text('Edit batch'),
              ),
            ),
            PopupMenuItem(
              value: 'delete',
              child: ListTile(
                leading: Icon(Icons.delete_outline),
                title: Text('Delete batch'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _delete(BuildContext context, LedgerProvider provider) async {
    final confirmed = await confirmAction(
      context,
      title: 'Delete "${batch.name}"?',
      message:
          'Every student and payment inside this batch will be deleted. '
          'Export a backup first if you are not sure.',
    );
    if (!confirmed || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await provider.deleteBatch(batch.id!);
      messenger.showSnackBar(
        SnackBar(content: Text('${batch.name} deleted')),
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not delete batch: $error')),
      );
    }
  }
}
