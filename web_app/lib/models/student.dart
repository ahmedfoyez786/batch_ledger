/// A student enrolled in a [Batch].
class Student {
  const Student({
    this.id,
    required this.batchId,
    required this.name,
    required this.whatsappNumber,
    required this.monthlyFee,
    required this.joiningYear,
    required this.joiningMonth,
    this.isActive = true,
  });

  final int? id;
  final int batchId;
  final String name;

  /// Guardian or student number, stored exactly as the tutor typed it.
  /// Normalisation to international format happens when a message is sent.
  final String whatsappNumber;
  final double monthlyFee;

  /// First month the student is billable. Months before this are "not enrolled".
  final int joiningYear;
  final int joiningMonth;

  final bool isActive;

  factory Student.fromMap(Map<String, Object?> map) {
    return Student(
      id: map['id'] as int?,
      batchId: map['batch_id'] as int,
      name: map['name'] as String,
      whatsappNumber: map['whatsapp_number'] as String,
      monthlyFee: (map['monthly_fee'] as num).toDouble(),
      joiningYear: map['joining_year'] as int,
      joiningMonth: map['joining_month'] as int,
      isActive: (map['is_active'] as int? ?? 1) == 1,
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      if (id != null) 'id': id,
      'batch_id': batchId,
      'name': name,
      'whatsapp_number': whatsappNumber,
      'monthly_fee': monthlyFee,
      'joining_year': joiningYear,
      'joining_month': joiningMonth,
      'is_active': isActive ? 1 : 0,
    };
  }

  Student copyWith({
    int? id,
    int? batchId,
    String? name,
    String? whatsappNumber,
    double? monthlyFee,
    int? joiningYear,
    int? joiningMonth,
    bool? isActive,
  }) {
    return Student(
      id: id ?? this.id,
      batchId: batchId ?? this.batchId,
      name: name ?? this.name,
      whatsappNumber: whatsappNumber ?? this.whatsappNumber,
      monthlyFee: monthlyFee ?? this.monthlyFee,
      joiningYear: joiningYear ?? this.joiningYear,
      joiningMonth: joiningMonth ?? this.joiningMonth,
      isActive: isActive ?? this.isActive,
    );
  }

  @override
  String toString() => 'Student(id: $id, name: $name, fee: $monthlyFee)';
}
