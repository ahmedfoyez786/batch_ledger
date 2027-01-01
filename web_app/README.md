# BatchLedger Web (iOS PWA)

Separate web subproject of BatchLedger for iPhone/iPad: open the link in
Safari, **Share → Add to Home Screen**, then use it full-screen from the
home-screen icon, offline after the first load.

**The Android app in the repository root is complete at v1.0.3 and is not
changed by this subproject.** Everything web-specific lives in this
`web_app/` folder with its own `pubspec.yaml`. The feature code was copied
from the Android app and adapted; the originals were not edited.

## What is the same as Android

- Batches, students, tuition fees, dues, payments, WhatsApp receipts,
  PDF statements, due report, currency setting.
- Same SQLite schema and same `.db` backup format: a backup created by
  the Android app restores here, and a backup exported/backed up here
  restores on Android. In the browser the database is real SQLite
  (WebAssembly) persisted in IndexedDB.
- Google Drive backup: same Google Cloud project, `drive.file` scope
  only, same `BatchLedger Backups` folder, same backup file naming and
  markers, only the latest 1 backup kept, fresh-install auto-restore,
  immediate Last backup / Stored Drive backups refresh.
- Data-safety guard: a fresh or test web install can never silently
  replace the existing Drive backup. Empty local data, an unrestored
  existing backup, or the first upload from a new browser all require
  explicit confirmation before replacing it; automatic backup is blocked
  in those states.

## Web differences

- No closed-app midnight backup (iOS web cannot run in the background).
  Automatic backup runs when the app is opened and while it is open
  after data changes, when a Google token is available; otherwise tap
  **Back up now** in Settings.
- No local backup folder, exact-alarm setting, or APK updater. Export
  downloads a `.db` file; Restore picks a `.db` file.
- Mobile layout everywhere (centered phone-width column on computers).
- Clearing Safari website data can delete the local database, so a
  Drive or exported backup matters.

## Build

Binary assets are generated, not committed (Muse's GitHub connector
cannot push binary files):

```bash
cd web_app
flutter pub get
dart run sqflite_common_ffi_web:setup   # web/sqlite3.wasm + web/sqflite_sw.js
pip install cairosvg
python3 tool/generate_icons.py          # PNG icons + favicon from web/icons/icon.svg
flutter test
flutter build web --release             # add --base-href /path/ if not at domain root
```

Serve `build/web/` over HTTPS. The service worker makes it work offline
after the first load.

## Google sign-in setup (one-time, by the project owner)

Drive sign-in uses the existing BatchLedger Web OAuth client. Before it
works on a deployment, that client's **Authorized JavaScript origins** in
Google Cloud Console must include the deployment origin, for example
`https://ahmedfoyez786.github.io`. No new scope, billing, or card is
needed; the scope stays `drive.file` only.
