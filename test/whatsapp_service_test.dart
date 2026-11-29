import 'package:batch_ledger/services/whatsapp_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('sanitizeNumber', () {
    test('converts a local Bangladeshi number to international format', () {
      expect(WhatsAppService.sanitizeNumber('01712345678'), '8801712345678');
    });

    test('strips spaces, dashes, brackets and a leading plus', () {
      expect(
        WhatsAppService.sanitizeNumber('+880 1712-345678'),
        '8801712345678',
      );
      expect(
        WhatsAppService.sanitizeNumber('(017) 1234 5678'),
        '8801712345678',
      );
    });

    test('keeps an already international number unchanged', () {
      expect(
        WhatsAppService.sanitizeNumber('8801712345678'),
        '8801712345678',
      );
    });

    test('drops the 00 international prefix', () {
      expect(
        WhatsAppService.sanitizeNumber('008801712345678'),
        '8801712345678',
      );
    });

    test('accepts a bare 10-digit mobile number', () {
      expect(WhatsAppService.sanitizeNumber('1712345678'), '8801712345678');
    });

    test('returns an empty string when there are no digits', () {
      expect(WhatsAppService.sanitizeNumber(''), '');
      expect(WhatsAppService.sanitizeNumber('not a number'), '');
    });
  });

  group('receiptText', () {
    test('builds a paid receipt with the expected lines', () {
      final text = WhatsAppService.receiptText(
        studentName: 'Rahim Uddin',
        batchName: 'HSC Batch A',
        year: 2026,
        month: 11,
        paidNow: 1500,
        monthPaidTotal: 1500,
        monthDue: 0,
        yearDue: 0,
        currency: 'BDT',
        date: DateTime(2026, 11, 29, 16, 5),
      );

      expect(text, contains('*TUITION FEE RECEIPT*'));
      expect(text, contains('Student: Rahim Uddin'));
      expect(text, contains('Batch: HSC Batch A'));
      expect(text, contains('Month: Nov 2026'));
      expect(text, contains('Paid Now: BDT 1,500'));
      expect(text, contains('Month Status: Paid'));
      expect(text, contains('Year-to-Date Due: BDT 0'));
      expect(text, contains('Date: 29 Nov 2026, 04:05 PM'));
      expect(text, endsWith('Thank you.'));
    });

    test('shows the remaining amount for a partial month', () {
      final text = WhatsAppService.receiptText(
        studentName: 'Karim',
        batchName: 'Class 9',
        year: 2026,
        month: 6,
        paidNow: 1000,
        monthPaidTotal: 1000,
        monthDue: 500,
        yearDue: 3500,
        currency: 'BDT',
      );

      expect(text, contains('Month Status: Partial (Due: BDT 500)'));
      expect(text, contains('Year-to-Date Due: BDT 3,500'));
    });

    test('formats decimals and a custom currency symbol', () {
      final text = WhatsAppService.receiptText(
        studentName: 'Nabila',
        batchName: 'HSC',
        year: 2026,
        month: 1,
        paidNow: 1250.5,
        monthPaidTotal: 1250.5,
        monthDue: 249.5,
        yearDue: 249.5,
        currency: '৳',
      );

      expect(text, contains('Paid Now: ৳ 1,250.50'));
      expect(text, contains('Year-to-Date Due: ৳ 249.50'));
    });
  });

  group('reminderText', () {
    test('lists the unpaid months and outstanding amount', () {
      final text = WhatsAppService.reminderText(
        studentName: 'Rahim',
        batchName: 'HSC Batch A',
        outstanding: 4500,
        unpaidMonths: const [10, 11, 12],
        currency: 'BDT',
      );

      expect(text, contains('*FEE REMINDER*'));
      expect(text, contains('Outstanding: BDT 4,500'));
      expect(text, contains('Unpaid Months: Oct, Nov, Dec'));
    });

    test('falls back gracefully when no months are supplied', () {
      final text = WhatsAppService.reminderText(
        studentName: 'Rahim',
        batchName: 'HSC',
        outstanding: 100,
        unpaidMonths: const [],
        currency: 'BDT',
      );

      expect(text, contains('Unpaid Months: As per ledger'));
    });
  });

  group('chatUri', () {
    test('encodes the message and normalises the number', () {
      final uri = WhatsAppService.chatUri(
        phone: '01712345678',
        message: 'Paid 1,500 & due 0',
      );

      expect(uri.scheme, 'https');
      expect(uri.host, 'wa.me');
      expect(uri.path, '/8801712345678');
      expect(uri.queryParameters['text'], 'Paid 1,500 & due 0');
    });
  });
}
