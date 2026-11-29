import 'package:material_ui/material_ui.dart';

import '../models/batch.dart';
import '../models/student.dart';
import '../utils/formatters.dart';

/// Modal list used by the quick-payment flow: choose a batch first.
Future<Batch?> showBatchPicker(
  BuildContext context, {
  required List<Batch> batches,
  required String currency,
}) {
  return showModalBottomSheet<Batch>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.75,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _SheetTitle('Select a batch'),
              if (batches.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Create a batch first, then add students to it.'),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: batches.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (itemContext, index) {
                      final batch = batches[index];
                      return ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.groups_2_outlined),
                        ),
                        title: Text(batch.name),
                        subtitle: Text(
                          [
                            if (batch.schedule != null) batch.schedule!,
                            '$currency ${amountText(batch.defaultFee)} / month',
                          ].join(' · '),
                        ),
                        onTap: () => Navigator.of(itemContext).pop(batch),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// Second step of the quick-payment flow: choose a student in the batch.
Future<Student?> showStudentPicker(
  BuildContext context, {
  required Batch batch,
  required List<Student> students,
}) {
  return showModalBottomSheet<Student>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.75,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SheetTitle('Select a student · ${batch.name}'),
              if (students.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('This batch has no students yet.'),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: students.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (itemContext, index) {
                      final student = students[index];
                      return ListTile(
                        leading: CircleAvatar(
                          child: Text(_initial(student.name)),
                        ),
                        title: Text(student.name),
                        subtitle: Text(student.whatsappNumber),
                        onTap: () => Navigator.of(itemContext).pop(student),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

String _initial(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return '?';
  return trimmed.substring(0, 1).toUpperCase();
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
