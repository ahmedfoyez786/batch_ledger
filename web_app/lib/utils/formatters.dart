import 'package:intl/intl.dart';

import '../logic/fee_calculator.dart';

final NumberFormat _whole = NumberFormat('#,##0');
final NumberFormat _withDecimals = NumberFormat('#,##0.00');

/// Formats an amount without a currency symbol, e.g. 1500 -> "1,500".
String amountText(double amount) {
  final rounded = round2(amount);
  if (rounded == rounded.roundToDouble()) return _whole.format(rounded);
  return _withDecimals.format(rounded);
}

/// Formats an amount with the tutor's currency symbol, e.g. "BDT 1,500".
String money(String currency, double amount) =>
    '$currency ${amountText(amount)}';

String monthName(int month) => DateFormat('MMMM').format(DateTime(2026, month));

String shortMonth(int month) => DateFormat('MMM').format(DateTime(2026, month));

String yearMonthLabel(int year, int month) =>
    DateFormat('MMM yyyy').format(DateTime(year, month));

String joinedLabel(int year, int month) =>
    DateFormat('MMM yyyy').format(DateTime(year, month));

String dateTimeLabel(DateTime value) =>
    DateFormat('dd MMM yyyy, hh:mm a').format(value);

String dayLabel(DateTime value) => DateFormat('dd MMM yyyy').format(value);

/// Human-readable size for a Google Drive backup file.
String fileSizeLabel(int? bytes) {
  if (bytes == null || bytes <= 0) return 'unknown size';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Keeps generated file names safe on every platform.
String safeFileName(String input) {
  final cleaned = input.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
  return cleaned.replaceAll(RegExp(r'_+'), '_');
}

/// Parses a user-typed amount, tolerating commas and spaces.
double? parseAmount(String input) {
  final cleaned = input.replaceAll(',', '').replaceAll(' ', '').trim();
  if (cleaned.isEmpty) return null;
  final value = double.tryParse(cleaned);
  if (value == null || !value.isFinite) return null;
  return value;
}

/// First letter of a name, for avatar circles.
String initialOf(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return '?';
  return trimmed.substring(0, 1).toUpperCase();
}
