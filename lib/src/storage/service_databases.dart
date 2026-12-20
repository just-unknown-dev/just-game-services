/// The databases the game services share.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_database/just_database.dart';
import 'package:just_game_engine/just_game_engine.dart';

import 'service_storage.dart';

/// The databases the services of one engine share, kept in its context
/// (`ServiceDatabases.of(engine.context)`): each opened once, when the first
/// service asks for it, and let go of when the last one does.
///
/// A [ServiceStorage.persistent] database is a file on the device, so it is
/// shared further: just_database keeps one instance of each open database
/// in the app, so every engine that names it, and any other code that opens
/// it (such as just_database's workbench), gets the same database. It
/// closes once the last of them lets go. (Two copies of one file would each
/// write the whole file, and whichever wrote last would undo the other's
/// saves.)
///
/// A [ServiceStorage.memory] database stays one engine's own. just_database
/// knows it by its storage's name plus `-memory` and a number, so that
/// neither another engine's nor a file of the same name is mixed up with
/// it.
///
/// Internal: a game reaches a service's data through the service.
@internal
final class ServiceDatabases implements ContextResource {
  ServiceDatabases._();

  /// [context]'s, made the first time it is asked for.
  static ServiceDatabases of(EngineContext context) =>
      context.slot(#just_game_services.databases, ServiceDatabases._);

  /// The number in the name of the next memory database.
  static int _memoryDatabases = 0;

  /// This engine's databases. The users are its services.
  final Map<ServiceStorage, _Shared> _open = {};

  /// Whether [storage]'s database is open for this engine — for tests.
  @visibleForTesting
  bool isOpen(ServiceStorage storage) => _open.containsKey(storage);

  /// Whether the persistent database [name] is open in the app, for an
  /// engine or anything else — for tests.
  @visibleForTesting
  static bool isFileOpen(String name) => JustDatabase.findOpen(name) != null;

  /// The database for [storage] — null for [ServiceStorage.none], or when it
  /// cannot be opened (reported). Pair each call with [release].
  Future<JustDatabase?> acquire(ServiceStorage storage) {
    if (storage.isNone) return Future.value();
    final shared = _open[storage] ??= _Shared(_openDatabase(storage));
    shared.users++;
    return shared.database;
  }

  /// Lets go of [storage]'s database. The last user's release closes this
  /// engine's use of it; a persistent one closes once nothing in the app
  /// uses it.
  Future<void> release(ServiceStorage storage) async {
    final shared = _open[storage];
    if (shared == null) return;
    if (--shared.users > 0) return;
    _open.remove(storage);
    await _close(shared);
  }

  /// Lets go of whatever is still open: services that were never stopped.
  @override
  void dispose() {
    final open = List.of(_open.values);
    _open.clear();
    for (final shared in open) {
      unawaited(_close(shared));
    }
  }

  static Future<JustDatabase?> _openDatabase(ServiceStorage storage) async {
    try {
      return storage.isPersistent
          ? await JustDatabase.open(storage.name)
          : await JustDatabase.open(_memoryName(storage.name), persist: false);
    } catch (e) {
      debugPrint('GameServices: $storage is unavailable ($e)');
      return null;
    }
  }

  /// A name for a new memory database of storage [name], no other open
  /// database's, and within just_database's 128 characters.
  static String _memoryName(String name) {
    final suffix = '-memory${_memoryDatabases++}';
    final room = 128 - suffix.length;
    return '${name.length > room ? name.substring(0, room) : name}$suffix';
  }

  static Future<void> _close(_Shared shared) async {
    try {
      await (await shared.database)?.close();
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
