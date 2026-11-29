# BatchLedger

An offline-first Flutter app for private tutors who collect monthly batch tuition
fees. Record a payment in three taps, send the receipt to the guardian on
WhatsApp, and see exactly who still owes money at the end of the year.

No account, no server, no subscription. All data lives in a single SQLite file
on the phone.

## What it does

- **Batches** — group students (e.g. "HSC Batch A", "Class 9 Morning") with a
  default monthly fee and an optional schedule.
- **Students** — name, WhatsApp number, per-student fee, and a **joining month**
  so a student who joins in May is never shown as due for January–April.
- **12-month ledger** — Jan–Dec grid per student, colour coded:
  green = paid, amber = partial, red = due, grey = not enrolled.
  Several partial payments for one month are summed automatically, and paying
  more than the balance is stored as an advance.
- **Instant WhatsApp receipt** — the app opens the guardian's chat with a
  pre-filled receipt using the free `wa.me` deep link. No WhatsApp Business API,
  no per-message fees.
- **Due report** — filter by year, batch, and scope ("up to current month" or
  "full year"), sorted highest balance first, with a one-tap WhatsApp reminder.
- **PDF proof** — A4 annual statement per student, a due summary report, and a
  printable receipt. Share through the native share sheet or print directly.
- **Backup / restore** — export the `.db` file to Drive, iCloud or WhatsApp, and
  restore it later. The previous database is kept as a safety copy.

## Screens

| Tab | Purpose |
| --- | --- |
| Dashboard | Year totals, pending dues, active students, latest 10 receipts, quick payment |
| Batches | Batch list → student list with live due badges and search |
| Due Report | Everyone with an outstanding balance, WhatsApp reminders, PDF export |
| Settings | Currency symbol, backup/restore, data summary |

Student detail holds the 12-month grid, full transaction history (with resend and
delete), and the PDF export.

## Project layout

```
lib/
  main.dart                     app shell + bottom navigation
  models/                       batch, student, payment, student_due
  logic/fee_calculator.dart     pure fee maths (unit tested, no Flutter imports)
  database/db_helper.dart       schema, CRUD, settings, backup/restore
  providers/ledger_provider.dart reactive state and derived balances
  services/whatsapp_service.dart number normalisation, receipt text, wa.me launch
  services/pdf_service.dart     statements, receipts, due reports, share/print
  screens/                      dashboard, batches, batch detail, student detail,
                                due report, settings
  widgets/                      month tile, payment sheet, forms, pickers, shared UI
  theme/                        Material 3 theme and semantic status colours
test/                           fee logic and WhatsApp formatting tests
```

## Database

Three related tables with `ON DELETE CASCADE`, plus a settings table:

- `batches(id, name, default_fee, schedule, created_at)`
- `students(id, batch_id, name, whatsapp_number, monthly_fee, joining_year,
  joining_month, is_active)`
- `payments(id, student_id, year, month, amount_paid, payment_date, note)`
- `app_settings(key, value)` — stores the currency symbol

`PRAGMA foreign_keys = ON` is set on every connection, and indexes cover
`students(batch_id)` and `payments(student_id, year)`.

## Build locally

```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

Release builds:

```bash
flutter build apk --release        # build/app/outputs/flutter-apk/app-release.apk
flutter build ios --release        # requires macOS + Xcode + signing
```

## CI

`.github/workflows/build.yml` runs on pushes and pull requests to `main`:

1. **Android** (ubuntu) — analyze, test, `flutter build apk --release`, uploads
   `batchledger-android-apk`.
2. **iOS** (macOS) — `flutter build ios --release --no-codesign`, packages
   `Runner.app` into `BatchLedger-unsigned.ipa`, uploads it.

Flutter is pinned to `3.50.1` in the workflow `env` block so builds stay
reproducible; bump it deliberately.

The unsigned IPA is for inspection/testing only. Installing on a real iPhone
requires an Apple Developer signing identity and a provisioning profile.

## Platform configuration

- **Android** — `<queries>` entries for `https`, `wa.me`, `com.whatsapp` and
  `com.whatsapp.w4b` so `url_launcher` works on Android 11+. Minimum SDK comes
  from Flutter (24), which satisfies all plugins.
- **iOS** — `LSApplicationQueriesSchemes` contains `whatsapp` and `https`.

## Notes and limits

- **WhatsApp deep links need a real device.** `wa.me` cannot be exercised in
  unit tests or on a desktop simulator; the app shows a snackbar if WhatsApp is
  unavailable.
- **Money is stored as `REAL`** and rounded to two decimals before display so
  receipts never show floating-point artefacts.
- **English UI.** Receipt text and PDFs use the bundled Latin fonts, so Bangla
  text would need an embedded Bengali font.
- **Deleting is permanent** (with a confirmation dialog). Marking a student
  inactive keeps their history while hiding them from due reports.
- The launcher icon is still the Flutter default; replace it with
  `flutter_launcher_icons` before publishing to a store.

## Tests

`flutter test` covers month statuses, partial/advance payments, joining-month
rules, expected-month windows, year summaries, money rounding, phone number
normalisation, receipt text and `wa.me` URI building.
