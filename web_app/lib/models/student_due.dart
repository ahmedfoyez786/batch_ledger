import '../logic/fee_calculator.dart';
import 'batch.dart';
import 'student.dart';

/// A student with a pending balance, ready for the due report and PDF export.
class StudentDue {
  const StudentDue({
    required this.student,
    required this.batch,
    required this.summary,
  });

  final Student student;
  final Batch batch;
  final StudentYearSummary summary;

  double get amount => summary.remainingDue;
}
