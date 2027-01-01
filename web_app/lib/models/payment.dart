/// A single money receipt recorded against a student for one calendar month.
///
/// Several payments may exist for the same month; their amounts are summed.
class Payment {
  const Payment({
    this.id,
    required this.studentId,
    required this.year,
    required this.month,
    required this.amountPaid,
    required this.paymentDate,
    this.note,
  });

  final int? id;
  final int studentId;
  final int year;

  /// 1 (January) to 12 (December).
  final int month;
  final double amountPaid;
  final DateTime paymentDate;
  final String? note;

  factory Payment.fromMap(Map<String, Object?> map) {
    return Payment(
      id: map['id'] as int?,
      studentId: map['student_id'] as int,
      year: map['year'] as int,
      month: map['month'] as int,
      amountPaid: (map['amount_paid'] as num).toDouble(),
      paymentDate: DateTime.parse(map['payment_date'] as String),
      note: map['note'] as String?,
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      if (id != null) 'id': id,
      'student_id': studentId,
      'year': year,
      'month': month,
      'amount_paid': amountPaid,
      'payment_date': paymentDate.toIso8601String(),
      'note': note,
    };
  }

  Payment copyWith({
    int? id,
    int? studentId,
    int? year,
    int? month,
    double? amountPaid,
    DateTime? paymentDate,
    String? note,
    bool clearNote = false,
  }) {
    return Payment(
      id: id ?? this.id,
      studentId: studentId ?? this.studentId,
      year: year ?? this.year,
      month: month ?? this.month,
      amountPaid: amountPaid ?? this.amountPaid,
      paymentDate: paymentDate ?? this.paymentDate,
      note: clearNote ? null : (note ?? this.note),
    );
  }

  @override
  String toString() =>
      'Payment(id: $id, student: $studentId, $year-$month, amount: $amountPaid)';
}
