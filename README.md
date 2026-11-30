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
  green = paid, amber = partial, red = due, blue = upcoming, grey = not
  enrolled. Fees are **postpaid**: a month's fee is collected during the
  following month, so November's tile turns "due" on 1 December.
  Several partial payments for one month are summed automatically, and paying
  more than the balance is stored as an advance.
- **Instant WhatsApp receipt** — the app opens the guardian's chat with a
  pre-filled receipt using the free `wa.me` deep link. No WhatsApp Business API,
  no per-message fees.
- **Due report** — filter by year, batch, and scope ("up to last month" or
  "full year"), sorted highest balance first, with a one-tap WhatsApp reminder.
- **PDF proof** — A4 annual statement per student, a due summary report, and a
  printable receipt. Share through the native share sheet or print directly.
- **Backup / restore** — export the `.db` file to Drive, iCloud or WhatsApp, and
  restore it later. Connect Google Drive for automatic daily backups in a
  visible `BatchLedger Backups` folder (kept for your lifetime), plus manual
  restore on any device. The previous database is kept as a safety copy.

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

## Google Drive backup

BatchLedger can keep automatic daily copies of your ledger in Google Drive at
no cost to you (the files use your own Drive quota). Backups live in a visible
folder so they survive reinstall or device loss:

```text
My Drive / BatchLedger Backups /
  batchledger_2026-11-30_143000.db
  batchledger_2026-11-29_140000.db
```

### What you get

- **Connect Google account** — sign in once; your email is shown on screen.
- **Back up now** — upload a fresh copy of the database on demand.
- **Last backup** — time of the most recent successful upload.
- **Automatic backup** — on/off switch. When on, BatchLedger uploads at most
  once per day whenever you open the app, plus a best-effort background task on
  Android (WorkManager). Android may delay background work to save battery,
  but opening the app always runs the daily check.
- **Restore from Google Drive** — choose any stored backup by date and size.
- **Retention** — the latest 30 daily backups are kept forever, plus the newest
  backup from every calendar month. Older backups are removed automatically.

### One-time setup (you must do this)

Google Drive backup needs an OAuth client ID that BatchLedger does not ship.
You have to create it yourself:

1. Go to the [Google Cloud Console](https://console.cloud.google.com/).
2. Create a project and enable the **Google Drive API**.
3. Configure the **OAuth consent screen** (External, free).
4. Create an **OAuth 2.0 Client ID** for **Android** with package name
   `com.batchledger.batch_ledger` and the signing certificate SHA-1 of your
   build keystore (the debug key for local builds, your release keystore for
   releases).
5. Create an **OAuth 2.0 Client ID** for **iOS** (bundle ID
   `com.batchledger.batch_ledger`) if you build for iPhone.
6. Rebuild with the client IDs:

```bash
flutter build apk --release \
  --dart-define=GOOGLE_DRIVE_SERVER_CLIENT_ID=YOUR_ANDROID_WEB_CLIENT_ID \
  --dart-define=GOOGLE_DRIVE_IOS_CLIENT_ID=YOUR_IOS_CLIENT_ID
```

CI uses GitHub secrets `GOOGLE_DRIVE_SERVER_CLIENT_ID` and
`GOOGLE_DRIVE_IOS_CLIENT_ID` automatically. Never commit real client IDs or
secrets.

### Privacy and limits

- Backups contain student names and WhatsApp numbers. They are stored in your
  private Google Drive, are not password protected, and are only visible to
  you unless you share the folder. Keep your Google account secure.
- The app only sees files inside `BatchLedger Backups`; your other Drive files
  stay private. It uses the non-sensitive `drive.file` scope only.
- "Daily" is best-effort, not an exact midnight schedule.
- iOS background execution is less reliable; backups run when the app opens.
- If you revoke Google access or change accounts, reconnect in Settings.
- Manual "Export backup" / "Restore backup" still works as a fallback.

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

`flutter test` runs tests across five files:

| File | Covers |
| --- | --- |
| `test/fee_calculator_test.dart` | month statuses, partial and advance payments, joining-month rules, expected-month windows, year summaries, money rounding |
| `test/whatsapp_service_test.dart` | phone normalisation, receipt/reminder text, `wa.me` URI building |
| `test/db_helper_test.dart` | the real SQLite schema via `sqflite_common_ffi`: CRUD, cascade deletes, foreign-key enforcement, settings |
| `test/app_smoke_test.dart` | drives the real widget tree at phone size and records a payment end to end |
| `test/backup_retention_test.dart` | Google Drive retention: keep latest 30 dailies plus newest monthly backup |

## Build notes

A release APK was built and inspected locally:

- `com.batchledger.batch_ledger`, version 1.0.0 (1), label **BatchLedger**, target SDK 36
- Universal APK ≈ 52 MB because it carries `arm64-v8a`, `armeabi-v7a` and
  `x86_64`. Use `flutter build apk --release --split-per-abi` for roughly
  18 MB per device, or ship an App Bundle for Play Store delivery.
- `android/gradle.properties` sets the Gradle heap to 2 GB. The Flutter
  template default is 8 GB, which gets OOM-killed on an 8 GB laptop with no
  swap; raise it if you build on a larger machine.

