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
- **Backup / restore** — connect Google Drive for automatic daily backups in
  a visible `BatchLedger Backups` folder, choose a local/SAF folder, or export
  the `.db` file manually. Restore from Drive or a `.db` file; the previous
  database is kept as a safety copy.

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
  services/google_drive_backup_service.dart Google Sign-In + Drive API backup
  services/local_backup_service.dart SAF folder backup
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
- `app_settings(key, value)` — currency, backup state, and a data revision counter used to detect edits/deletes for automatic backup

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

BatchLedger can back up directly to the tutor's own Google Drive through the
Google Drive API. This is the recommended cloud backup on Android because it
does not depend on the phone manufacturer's file picker exposing a Drive
folder — some Samsung devices do not offer Drive folders in the system folder
picker.

- **Connect Google Drive** — Settings → Google Drive backup → Connect.
- **Scope** — the app requests only `drive.file`, so it can access the
  `BatchLedger Backups` folder and backup files it creates, not the tutor's
  other Drive files.
- **Automatic backup** — always on while Drive is connected (no off switch,
  so it cannot be disabled by an accidental tap). On Android an AlarmManager
  alarm wakes BatchLedger at 12 AM every day, even if the app is closed, and
  WorkManager is armed as a fallback/retry path. Exact 12:00 timing requires
  the user to allow exact alarms for BatchLedger in Android settings
  (Settings → Google Drive backup → Allow exact 12 AM backup); without that
  permission Android may delay the midnight backup. The backup only runs if
  data changed since the last Drive backup. If the phone is off or offline at
  midnight, opening the app runs the due backup immediately and shows a
  progress bar while it uploads.
- **Retention** — only the latest Drive backup is kept; each successful backup
  replaces the previous one.
- **Restore** — on a fresh installation, connecting Google Drive restores
  the latest backup automatically; no manual selection is needed. Existing
  local data is never overwritten automatically. Settings also lists stored
  Drive backups with a Restore button for manual restore. Restoring checks
  file size, SQLite integrity, foreign keys, schema, and version, and keeps
  the previous database as a safety copy.
- **Backup contents** — exported/Drive/local backup copies remove Google
  account and device-specific folder settings. The ledger backup itself is
  an unencrypted SQLite `.db` file, so keep it private.
- **Cost** — the Drive API Standard Tier is free and needs no billing account
  or credit card. Backups count against each user's own Google storage.

### Google Cloud setup (developer)

The app cannot use Drive until the developer registers it in Google Cloud:

1. Create/select a Google Cloud project and enable **Google Drive API**.
2. Configure the OAuth consent screen. Add the scope
   `https://www.googleapis.com/auth/drive.file`.
3. Create an **Android** OAuth client for package
   `com.batchledger.batch_ledger` with the SHA-1 fingerprint of every signing
   key you ship/test with (debug, release, and Play App Signing if used).
4. Create a **Web application** OAuth client. Its client ID is passed as
   `GOOGLE_SERVER_CLIENT_ID` at build time.
5. For iOS, create an **iOS** OAuth client for the bundle ID, pass it as
   `GOOGLE_IOS_CLIENT_ID`, and add `GIDClientID` plus the reversed-client-ID
   URL scheme to `ios/Runner/Info.plist`.
6. Build with the client IDs (client IDs are identifiers, not secrets):

   ```bash
   flutter build apk --release \
     --dart-define=GOOGLE_SERVER_CLIENT_ID=<web-client-id>.apps.googleusercontent.com
   ```

   For iOS add `--dart-define=GOOGLE_IOS_CLIENT_ID=<ios-client-id>`.

Until this setup is done, tapping Connect will show a Google Sign-In
configuration error. No server or Firebase project is required.

## Local backup folder

BatchLedger can also keep automatic daily copies of your ledger in a folder
you pick yourself. Pick internal storage, an SD card, or a cloud folder such
as OneDrive or Dropbox. Some devices — notably some Samsung phones — do not
offer Google Drive folders in this picker; use the Google Drive backup above
on those devices.

```text
Your chosen folder /
  batchledger_backup_2026-12-01_000000.db
  batchledger_backup_2026-11-30_000000.db
```

### What you get

- **Choose folder** — pick any folder the system picker offers: phone storage,
  an SD card, or a cloud folder (e.g. Google Drive → My Drive → BatchLedger).
- **Back up now** — save a fresh copy of the database on demand.
- **Last backup** — time of the most recent successful local backup.
- **Automatic backup** — on/off switch. When on, BatchLedger copies the
  database once a day at midnight, but only if your data changed since the last
  backup.
- **Retention** — only the latest 5 local backup files are kept; older ones are
  deleted automatically.
- **Restore** — Settings → Restore backup → pick any `.db` file. The current
  database is kept as a safety copy.

### How to set up

1. Open **Settings → Local backup folder**.
2. Tap **Choose folder**.
3. Pick the folder you want — for a cloud backup, open **Google Drive**,
   **OneDrive** or **Dropbox** in the picker and choose (or create) a folder
   such as `BatchLedger`, then tap **Use this folder**.
4. Turn **Automatic backup** on.

> Android 11+ blocks the picker from selecting a few roots (internal storage
> root, the `Download` folder itself, `Android/data`). Create a subfolder such
> as `Download/BatchLedger` and pick that one.

### How it works

Android's Storage Access Framework hands the app a folder token instead of a
file path. BatchLedger writes, lists and deletes backup files through that token
with the platform `ContentResolver` (see
`android/app/src/main/kotlin/com/batchledger/batch_ledger/MainActivity.kt` and
`lib/services/backup_storage.dart`). This is why a cloud folder can be used
directly: the provider uploads each `.db` file as soon as it is written.

### Privacy and limits

- Backups contain student names, WhatsApp numbers, and payment history and
  are not encrypted. They are stored in the folder you picked and uploaded
  by that provider. Keep your cloud account secure and do not share backup
  files publicly.
- Android Auto Backup and device-to-device app-data transfer are disabled;
  use BatchLedger's explicit Drive/local/export backup instead.
- "Once a day at midnight" is checked when you open the app; if you don't open
  the app for several days, backups run at the next open.
- On iOS the app cannot write into another app's folder, so automatic backups
  go to `Files app → On My iPhone/iPad → BatchLedger → Backups` (inside the
  app's own Documents folder). Copy them to iCloud Drive from there, or delete
  old ones. The live database is stored outside that folder, so it cannot be
  deleted from the Files app by mistake.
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

## Tests

`flutter test` runs tests across four files:

| File | Covers |
| --- | --- |
| `test/fee_calculator_test.dart` | month statuses, partial and advance payments, joining-month rules, expected-month windows, year summaries, money rounding |
| `test/whatsapp_service_test.dart` | phone normalisation, receipt/reminder text, `wa.me` URI building |
| `test/db_helper_test.dart` | the real SQLite schema via `sqflite_common_ffi`: CRUD, cascade deletes, foreign-key enforcement, settings, change-token revisions, restore validation |
| `test/google_drive_backup_service_test.dart` | Drive backup due dates, midnight scheduling, fresh-install auto-restore decision, retention, backup filename validation |

## Build notes

A release APK was built and inspected locally:

- `com.batchledger.batch_ledger`, label **BatchLedger**, target SDK 36
- Universal APK ≈ 52 MB because it carries `arm64-v8a`, `armeabi-v7a` and
  `x86_64`. Use `flutter build apk --release --split-per-abi` for roughly
  18 MB per device, or ship an App Bundle for Play Store delivery.
- `android/gradle.properties` sets the Gradle heap to 2 GB. The Flutter
  template default is 8 GB, which gets OOM-killed on an 8 GB laptop with no
  swap; raise it if you build on a larger machine.



## In-app updates

On Android, BatchLedger checks the latest public GitHub Release when the app opens. If a newer version is available, it shows an update prompt. Tapping **Update now** downloads the versioned APK (for example `BatchLedger-v1.0.4.apk`) inside the app, verifies its size and SHA-256 digest when GitHub provides one, and opens Android's installer. Android may first ask the user to allow BatchLedger to install unknown apps, and always asks the user to confirm the installation. A manual **Check for updates** button is also available in Settings. This uses GitHub's free public release hosting; no paid update service is required.
