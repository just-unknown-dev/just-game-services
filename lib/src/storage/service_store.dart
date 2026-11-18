/// What a saving service holds while it runs; not part of the public API.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_database/just_database.dart';
import 'package:just_game_engine/just_game_engine.dart';

import 'service_databases.dart';
import 'service_storage.dart';

/// What a service that saves holds between [open] and [close]: its storage,
/// the shared database, and the changes not yet written.
///
/// Every statement goes through [execute] or [query], which throw a
/// [StateError] naming the failure. just_database reports a failed
/// statement as a result, not an exception, so unchecked, a failed save or
/// load would pass as "no row".
///
/// Changes are written together, because just_database rewrites its whole
/// file after every statement that changes it. [markChanged] notes a key;
/// the keys noted are written [flushDelay] later, or at [flush] or [close],
/// each by the service's `save`, one after another. Two writes of one key
/// never overlap, and each writes the value the key has when it runs.
@internal
final class ServiceStore {
  /// A store for the service [owner] (named in what it reports), saving to
  /// [storage]; [save] writes one key's current value.
  ServiceStore(
    this.storage, {
    required this.owner,
    required Future<void> Function(String key) save,
  }) : _save = save;

  /// How long a change waits for others to be written with it.
  static const flushDelay = Duration(milliseconds: 250);

  /// Where it saves.
  final ServiceStorage storage;

  /// The service's name, which starts each line it reports.
  final String owner;

  final Future<void> Function(String key) _save;

  ServiceDatabases? _databases;
  JustDatabase? _database;
  final Set<String> _changed = {};
  Timer? _timer;
  Future<void> _writing = Future.value();

  /// Whether a database is open to save to.
  bool get isOpen => _database != null;

  /// Opens [storage] for a service starting in [context]. False when there
  /// is nothing to save to: [ServiceStorage.none], or a database that
  /// cannot be opened.
  Future<bool> open(ServiceContext context) async {
    final databases = _databases = ServiceDatabases.of(context.context);
    _database = await databases.acquire(storage);
    return _database != null;
  }

  /// Runs [sql], a statement that changes the database, and returns how
  /// many rows it changed. Throws a [StateError] when it fails.
  Future<int> execute(String sql) async {
    final result = await _db.execute(sql);
    if (!result.success) throw StateError(_failure(result, sql));
    return result.affectedRows;
  }

  /// The rows [sql], a SELECT, reads. Throws a [StateError] when it fails.
  Future<List<Map<String, dynamic>>> query(String sql) async {
    final result = await _db.query(sql);
    if (!result.success) throw StateError(_failure(result, sql));
    return result.rows;
  }

  JustDatabase get _db =>
      _database ?? (throw StateError('$storage is not open'));

  static String _failure(QueryResult result, String sql) =>
      '${result.errorMessage ?? 'failed'}, in: $sql';

  /// Notes that [key] changed: it is written with the other changes,
  /// [flushDelay] from the first of them. Ignored while no database is
  /// open.
  void markChanged(String key) {
    if (!isOpen) return;
    _changed.add(key);
    _timer ??= Timer(flushDelay, () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// Writes the changes noted so far now. Completes when they, and any
  /// written before them, are written.
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    if (_changed.isNotEmpty && isOpen) {
      final keys = List.of(_changed);
      _changed.clear();
      _writing = _writing.then((_) => _write(keys));
    }
    return _writing;
  }

  Future<void> _write(List<String> keys) async {
    for (final key in keys) {
      try {
        await _save(key);
      } catch (e) {
        debugPrint('$owner: save failed for $key ($e)');
      }
    }
  }

  /// Writes what changed, then lets go of the database.
  Future<void> close() async {
    await flush();
    await _letGo();
  }

  /// Lets go of the database without writing what changed, and saves
  /// nothing more: for a service whose saved state could not be read, so
  /// that this session does not write over it.
  Future<void> abandon() async {
    _timer?.cancel();
    _timer = null;
    _changed.clear();
    await _writing;
    await _letGo();
  }

  Future<void> _letGo() async {
    _database = null;
    final databases = _databases;
    _databases = null;
    await databases?.release(storage);
  }

  /// [value] as an SQL string: in single quotes, with any inside doubled.
  static String quote(String value) => "'${value.replaceAll("'", "''")}'";
}
