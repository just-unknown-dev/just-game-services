// How a saving service talks to its database: checked statements, and
// changes written together.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/src/storage/service_databases.dart';
import 'package:just_game_services/src/storage/service_store.dart';

import '../support/services_harness.dart';

/// A service that saves key-value pairs through a [ServiceStore].
class _Saver implements EngineService {
  _Saver() {
    store = ServiceStore(memory, owner: '_Saver', save: _save);
  }

  late final ServiceStore store;
  final values = <String, int>{};

  /// The keys saved, in order.
  final saved = <String>[];

  /// What a save waits for, when set.
  Completer<void>? gate;
  var _active = 0;
  var maxActive = 0;

  @override
  Future<void> start(ServiceContext context) async {
    await store.open(context);
    await store.execute(
      'CREATE TABLE IF NOT EXISTS kv '
      '(k TEXT PRIMARY KEY NOT NULL, v INTEGER NOT NULL)',
    );
  }

  @override
  Future<void> stop() => store.close();

  void set(String key, int value) {
    values[key] = value;
    store.markChanged(key);
  }

  Future<void> _save(String key) async {
    saved.add(key);
    maxActive = ++_active > maxActive ? _active : maxActive;
    try {
      await gate?.future;
      if (key == 'bad') throw StateError('no room for bad');
      final v = values[key];
      if (await store.execute('UPDATE kv SET v = ? WHERE k = ?', [v, key]) ==
          0) {
        await store.execute('INSERT INTO kv (k, v) VALUES (?, ?)', [key, v]);
      }
    } finally {
      _active--;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(Engine, _Saver)> started() async {
    final saver = _Saver();
    return (await engineWith([saver]), saver);
  }

  test('a statement that fails throws, naming why', () async {
    final (_, saver) = await started();
    await expectLater(
      saver.store.execute('INSERT INTO missing (a) VALUES (1)'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains('no such table'), contains('INSERT INTO missing')),
        ),
      ),
    );
    await expectLater(
      saver.store.query('SELECT nope FROM kv'),
      throwsA(isA<StateError>()),
    );
    expect(await saver.store.query('SELECT k, v FROM kv'), isEmpty);
  });

  test('changes wait, then are written together, once per key', () async {
    final (engine, saver) = await started();
    for (var i = 1; i <= 50; i++) {
      saver.set('a', i);
    }
    saver.set('b', 7);
    expect(saver.saved, isEmpty, reason: 'nothing is written at once');

    await saver.store.flush();
    expect(saver.saved, ['a', 'b']);
    expect(await rowsOf(engine, memory, 'kv'), [
      {'k': 'a', 'v': 50},
      {'k': 'b', 'v': 7},
    ]);
  });

  test('they are written a moment later without a flush', () async {
    final (_, saver) = await started();
    saver.set('a', 1);
    await Future<void>.delayed(
      ServiceStore.flushDelay + const Duration(milliseconds: 50),
    );
    expect(saver.saved, ['a']);
  });

  test(
    'two writes of one key never overlap, and the last value wins',
    () async {
      final (engine, saver) = await started();
      saver.gate = Completer<void>();
      saver.set('a', 1);
      final first = saver.store.flush();
      saver.set('a', 2);
      final second = saver.store.flush();
      await pumpEventQueue();
      expect(saver.saved, ['a'], reason: 'the second waits for the first');

      saver.gate!.complete();
      await first;
      await second;
      expect(saver.saved, ['a', 'a']);
      expect(saver.maxActive, 1);
      expect(await rowsOf(engine, memory, 'kv'), [
        {'k': 'a', 'v': 2},
      ]);
    },
  );

  test(
    'a save that fails is reported, and the others are still written',
    () async {
      final (engine, saver) = await started();
      final log = captureLog('failed');
      saver.set('bad', 1);
      saver.set('good', 2);
      await saver.store.flush();
      expect(log, [contains('_Saver: save failed for bad')]);
      expect(await rowsOf(engine, memory, 'kv'), [
        {'k': 'good', 'v': 2},
      ]);
    },
  );

  test('stopping writes what changed, then lets go of the database', () async {
    final (engine, saver) = await started();
    saver.set('a', 1);
    final databases = ServiceDatabases.of(engine.context);
    await engine.services.remove(saver);
    expect(saver.saved, ['a']);
    expect(databases.isOpen(memory), isFalse);
    expect(saver.store.isOpen, isFalse);
  });

  test('abandoning writes nothing more and lets go of the database', () async {
    final (engine, saver) = await started();
    saver.set('a', 1);
    await saver.store.abandon();
    saver.set('b', 2);
    await saver.store.flush();
    expect(saver.saved, isEmpty);
    expect(ServiceDatabases.of(engine.context).isOpen(memory), isFalse);
  });

  test('a key is saved as it is, quotes and all', () async {
    final (engine, saver) = await started();
    saver.set("it's", 1);
    saver.set("'; DROP TABLE kv; --", 2);
    await saver.store.flush();
    expect(await rowsOf(engine, memory, 'kv'), [
      {'k': "'; DROP TABLE kv; --", 'v': 2},
      {'k': "it's", 'v': 1},
    ]);
  });
}
