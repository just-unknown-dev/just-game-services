// What the tests share: engines with services, what debugPrint says, a
// documents folder of their own for persistent storage, and a look at the
// rows a database holds.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// The storage the tests use unless they test another.
const memory = ServiceStorage.memory('just_game_services_test');

/// The tables as just_game_engine 1.x made them, which players' saves hold.
const achievementsTable =
    'CREATE TABLE jge_achievements (id TEXT PRIMARY KEY NOT NULL, '
    'unlocked INTEGER NOT NULL DEFAULT 0, '
    'progress REAL NOT NULL DEFAULT 0.0)';
const currencyTable =
    'CREATE TABLE jge_currency (currency_id TEXT PRIMARY KEY NOT NULL, '
    'balance INTEGER NOT NULL DEFAULT 0)';
const inventoryTable =
    'CREATE TABLE jge_inventory (item_id TEXT PRIMARY KEY NOT NULL, '
    'quantity INTEGER NOT NULL DEFAULT 0)';

/// A context whose [storage] database already holds what [statements]
/// write, as an earlier session saved it. The database stays open until the
/// test ends, so a memory one keeps it.
Future<EngineContext> contextWithSaved(
  ServiceStorage storage,
  List<String> statements,
) async {
  final context = EngineContext();
  addTearDown(context.dispose);
  final databases = ServiceDatabases.of(context);
  final db = (await databases.acquire(storage))!;
  addTearDown(() => databases.release(storage));
  for (final sql in statements) {
    final result = await db.execute(sql);
    expect(result.success, isTrue, reason: '$sql: ${result.errorMessage}');
  }
  return context;
}

/// An initialized engine with [services], on [context] if given, disposed
/// after the test.
Future<Engine> engineWith(
  List<EngineService> services, {
  EngineContext? context,
}) async {
  final engine = Engine(
    context: context,
    config: EngineConfig(services: services),
  );
  addTearDown(engine.dispose);
  await engine.initialize();
  return engine;
}

/// What debugPrint says, in lines that contain [containing], while the test
/// runs. (The engine reports through it too, and the services report more
/// in debug builds, as tests are.)
List<String> captureLog([String containing = '']) {
  final log = <String>[];
  final previous = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null && message.contains(containing)) log.add(message);
  };
  addTearDown(() => debugPrint = previous);
  return log;
}

/// Points the app's documents folder, where persistent databases are
/// written, at a new temporary folder until the tests of the file (in
/// `setUpAll`) or the test are done; deleted after.
void useTemporaryDocuments() {
  final folder = Directory.systemTemp.createTempSync('just_game_services_');
  final previous = PathProviderPlatform.instance;
  PathProviderPlatform.instance = _Documents(folder.path);
  addTearDown(() {
    PathProviderPlatform.instance = previous;
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      // A save still finishing; the folder is in the temporary folder.
    }
  });
}

final class _Documents extends PathProviderPlatform {
  _Documents(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

/// Lets the file writes just_database started finish.
///
/// After each statement that changes a persistent database, just_database
/// rewrites its file without waiting for the write; its `close()` waits
/// only for its own. A test that reads the file back, after the database
/// closes, first lets the earlier writes land, so none of them lands after
/// the close's.
Future<void> settleFileWrites() =>
    Future<void>.delayed(const Duration(milliseconds: 200));

var _names = 0;

/// A persistent storage no other test uses.
ServiceStorage newPersistentStorage() =>
    ServiceStorage.persistent('just_game_services_test_${_names++}');

/// The rows of [table] in [storage]'s database, as [engine]'s services see
/// it, sorted by their first column.
Future<List<Map<String, dynamic>>> rowsOf(
  Engine engine,
  ServiceStorage storage,
  String table,
) async {
  final databases = ServiceDatabases.of(engine.context);
  final db = await databases.acquire(storage);
  try {
    final result = await db!.query('SELECT * FROM $table');
    expect(result.success, isTrue, reason: result.errorMessage);
    final rows = [...result.rows];
    if (rows.isEmpty) return rows;
    final key = rows.first.keys.first;
    rows.sort((a, b) => '${a[key]}'.compareTo('${b[key]}'));
    return rows;
  } finally {
    await databases.release(storage);
  }
}

/// Runs [sql] on [storage]'s database, as [engine]'s services see it.
Future<void> runSql(Engine engine, ServiceStorage storage, String sql) async {
  final databases = ServiceDatabases.of(engine.context);
  final db = await databases.acquire(storage);
  try {
    final result = await db!.execute(sql);
    expect(result.success, isTrue, reason: result.errorMessage);
  } finally {
    await databases.release(storage);
  }
}
