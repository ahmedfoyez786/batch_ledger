/// A tuition batch: a group of students taught together on a fixed schedule.
class Batch {
  const Batch({
    this.id,
    required this.name,
    required this.defaultFee,
    this.schedule,
    required this.createdAt,
  });

  final int? id;
  final String name;

  /// Monthly fee applied to new students by default.
  final double defaultFee;
  final String? schedule;
  final DateTime createdAt;

  factory Batch.fromMap(Map<String, Object?> map) {
    return Batch(
      id: map['id'] as int?,
      name: map['name'] as String,
      defaultFee: (map['default_fee'] as num).toDouble(),
      schedule: map['schedule'] as String?,
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      if (id != null) 'id': id,
      'name': name,
      'default_fee': defaultFee,
      'schedule': schedule,
      'created_at': createdAt.toIso8601String(),
    };
  }

  Batch copyWith({
    int? id,
    String? name,
    double? defaultFee,
    String? schedule,
    bool clearSchedule = false,
    DateTime? createdAt,
  }) {
    return Batch(
      id: id ?? this.id,
      name: name ?? this.name,
      defaultFee: defaultFee ?? this.defaultFee,
      schedule: clearSchedule ? null : (schedule ?? this.schedule),
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  String toString() => 'Batch(id: $id, name: $name, fee: $defaultFee)';
}
