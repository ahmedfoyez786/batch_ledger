import 'package:url_launcher/url_launcher.dart';

import '../utils/formatters.dart';

/// Builds and launches WhatsApp receipts using the free `wa.me` deep link.
class WhatsAppService {
  const WhatsAppService._();

  /// Converts a locally typed number into WhatsApp's international format.
  ///
  /// Bangladesh: `01712345678` -> `8801712345678`. Spaces, dashes, brackets
  /// and a leading `+` or `00` are removed first.
  static String sanitizeNumber(String raw) {
    var digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    if (digits.startsWith('00')) digits = digits.substring(2);
    if (digits.startsWith('880')) return digits;
    if (digits.startsWith('0') && digits.length == 11) {
      return '880${digits.substring(1)}';
    }
    if (digits.startsWith('1') && digits.length == 10) {
      return '880$digits';
    }
    return digits;
  }

  static String receiptText({
    required String studentName,
    required String batchName,
    required int year,
    required int month,
    required double paidNow,
    required double monthPaidTotal,
    required double monthDue,
    required double yearDue,
    required String currency,
    DateTime? date,
  }) {
    final sentAt = date ?? DateTime.now();
    final String status;
    if (monthDue <= 0) {
      status = 'Paid';
    } else if (monthPaidTotal > 0) {
      status = 'Partial (Due: $currency ${amountText(monthDue)})';
    } else {
      status = 'Due ($currency ${amountText(monthDue)})';
    }

    return '*TUITION FEE RECEIPT*\n'
        'Student: $studentName\n'
        'Batch: $batchName\n'
        'Month: ${yearMonthLabel(year, month)}\n'
        'Paid Now: $currency ${amountText(paidNow)}\n'
        'Month Status: $status\n'
        'Year-to-Date Due: $currency ${amountText(yearDue)}\n'
        'Date: ${dateTimeLabel(sentAt)}\n'
        'Thank you.';
  }

  static String reminderText({
    required String studentName,
    required String batchName,
    required double outstanding,
    required List<int> unpaidMonths,
    required String currency,
  }) {
    final months = unpaidMonths.isEmpty
        ? 'As per ledger'
        : unpaidMonths.map(shortMonth).join(', ');
    return '*FEE REMINDER*\n'
        'Student: $studentName\n'
        'Batch: $batchName\n'
        'Outstanding: $currency ${amountText(outstanding)}\n'
        'Unpaid Months: $months\n'
        'Please contact your tutor to clear the balance.\n'
        'Thank you.';
  }

  static Uri chatUri({required String phone, required String message}) {
    final number = sanitizeNumber(phone);
    return Uri.parse(
      'https://wa.me/$number?text=${Uri.encodeComponent(message)}',
    );
  }

  /// Returns true when WhatsApp (or a browser fallback) was opened.
  static Future<bool> openChat({
    required String phone,
    required String message,
  }) async {
    if (sanitizeNumber(phone).isEmpty) return false;
    final uri = chatUri(phone: phone, message: message);
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
