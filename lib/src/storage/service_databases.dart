/// The databases the game services share.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_database/just_database.dart';
import 'package:just_game_engine/just_game_engine.dart';

import 'service_storage.dart';

/// The databases the services of one engine share, kept in its context
/// (`ServiceDatabases.of(engine.context)`): each opened once, when the first
/// service asks for it, and closed when the last one lets go.
///
/// A [ServiceStorage.persistent] database is a file on the device, so it is
/// shared further: every engine in the app that names it gets the same
/// database, which closes after the last of them lets go. (Two engines with
/// a copy each would each write the whole file, and whichever wrote last
/// would undo the other's saves.) It is opened through just_database's
/// `DatabaseManager`, as just_game_engine 1.x opened it, so other code in
/// the app that opens it there, such as just_database's admin screen, gets
/// the same database too. A [ServiceStorage.memory] database stays one
/// engine's own.
final class ServiceDatabases implements ContextResource {
  ServiceDatabases._();

  /// [context]'s, made the first time it is asked for.
  static ServiceDatabases of(EngineContext context) =>
      context.slot(#just_game_services.databases, ServiceDatabases._);

  /// The persistent databases open in this app, by [_key]: one per file,
  /// whichever engines use it. The users are the engines.
  static final Map<String, _Shared> _files = {};

  /// The persistent databases still being closed, by [_key]. One opened
  /// again meanwhile waits until its file is written.
  static final Map<String, Future<void>> _closing = {};

  /// A persistent database's name as `DatabaseManager` keys it.
  static String _key(String name) => name.toLowerCase();

  /// This engine's databases. The users are its services.
  final Map<ServiceStorage, _Shared> _open = {};

  /// Whether [storage]'s database is open for this engine — for tests.
  @visibleForTesting
  bool isOpen(ServiceStorage storage) => _open.containsKey(storage);

  /// Whether the persistent database [name] is open for any engine in the
  /// app — for tests.
  @visibleForTesting
  static bool isFileOpen(String name) => _files.containsKey(_key(name));

  /// The database for [storage] — null for [ServiceStorage.none], or when it
  /// cannot be opened. Pair each call with [release].
  Future<JustDatabase?> acquire(ServiceStorage storage) {
    if (storage.isNone) return Future.value();
    final shared = _open[storage] ??= _Shared(
      storage.isPersistent ? _acquireFile(storage) : _openDatabase(storage),
    );
    shared.users++;
    return shared.database;
  }

  /// Lets go of [storage]'s database. The last user's release closes it; a
  /// persistent one closes once no engine in the app uses it.
  Future<void> release(ServiceStorage storage) async {
    final shared = _open[storage];
    if (shared == null) return;
    if (--shared.users > 0) return;
    _open.remove(storage);
    await _letGo(storage, shared);
  }

  /// Lets go of whatever is still open: services that were never stopped.
  @override
  void dispose() {
    for (final MapEntry(key: storage, value: shared) in _open.entries) {
      unawaited(_letGo(storage, shared));
    }
    _open.clear();
  }

  static Future<void> _letGo(ServiceStorage storage, _Shared shared) =>
      storage.isPersistent ? _releaseFile(storage.name) : _close(shared, null);

  static Future<JustDatabase?> _acquireFile(ServiceStorage storage) {
    final shared = _files[_key(storage.name)] ??= _Shared(_openFile(storage));
    shared.users++;
    return shared.database;
  }

  static Future<JustDatabase?> _openFile(ServiceStorage storage) async {
    final closing = _closing[_key(storage.name)];
    if (closing != null) await closing;
    return _openDatabase(storage);
  }

  static Future<void> _releaseFile(String name) async {
    final key = _key(name);
    final shared = _files[key];
    if (shared == null) return;
    if (--shared.users > 0) return;
    _files.remove(key);
    final closing = _closing[key] = _close(shared, name);
    await closing;
    if (identical(_closing[key], closing)) _closing.remove(key);
  }

  static Future<JustDatabase?> _openDatabase(ServiceStorage storage) async {
    try {
      return storage.isPersistent
          ? await DatabaseManager.open(storage.name, persist: true)
          : await JustDatabase.open(storage.name, persist: false);
    } catch (e) {
      debugPrint('GameServices: $storage is unavailable ($e)');
      return null;
    }
  }

  /// Closes [shared]'s database, and takes the persistent database [file]
  /// out of `DatabaseManager` if it is still the one there.
  static Future<void> _close(_Shared shared, String? file) async {
    try {
      final db = await shared.database;
      if (db == null) return;
      if (file != null &&
          identical(DatabaseManager.getOpenDatabase(file), db)) {
        await DatabaseManager.close(file);
      } else if (db.isOpen) {
        await db.close();
      }
    } catch (e) {
      debugPrint('GameServices: closing a database failed ($e)');
    }
  }
}

class _Shared {
  _Shared(this.database);
  final Future<JustDatabase?> database;
  int users = 0;
}
