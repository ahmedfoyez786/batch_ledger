import 'package:sqflite_common/sqflite.dart';

/// Non-web fallback. Unit tests inject `databaseFactoryFfi` through
/// `DbHelper.debugFactory`; this getter is only reached if they forget.
DatabaseFactory get platformDatabaseFactory => throw UnsupportedError(
  'BatchLedger web database is only available in a browser.',
);
