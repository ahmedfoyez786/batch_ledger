import 'package:sqflite_common/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

/// SQLite (WebAssembly) persisted in IndexedDB. Requires `sqlite3.wasm`
/// and `sqflite_sw.js` next to `index.html` (see web/).
DatabaseFactory get platformDatabaseFactory => databaseFactoryFfiWeb;
