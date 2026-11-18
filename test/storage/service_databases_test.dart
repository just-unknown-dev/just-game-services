// The databases the services share: per engine in memory, per file on disk.

import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

import '../support/services_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(useTemporaryDocuments);

  test(
    'the services share one database, closed after the last one stops',
    () async {
      final engine = await engineWith([
        AchievementManager(storage: memory),
        CurrencyManager(storage: memory),
        InventoryManager(storage: memory),
      ]);
      final databases = ServiceDatabases.of(engine.context);
      expect(databases.isOpen(memory), isTrue);

      await engine.services.remove(engine.currency);
      expect(databases.isOpen(memory), isTrue, reason: 'two still use it');
      await engine.dispose();
      expect(databases.isOpen(memory), isFalse);
    },
  );

  test('a memory database is one engine\'s own', () async {
    final a = await engineWith([CurrencyManager(storage: memory)]);
    a.currency.add('coins', 5);
    await a.currency.flush();

    final b = await engineWith([CurrencyManager(storage: memory)]);
    expect(b.currency.getBalance('coins'), 0, reason: 'b started after');
    expect(
      ServiceDatabases.of(a.context),
      isNot(same(ServiceDatabases.of(b.context))),
    );
    expect(
      await ServiceDatabases.of(a.context).acquire(memory),
      isNot(same(await ServiceDatabases.of(b.context).acquire(memory))),
    );
    await ServiceDatabases.of(a.context).release(memory);
    await ServiceDatabases.of(b.context).release(memory);
  });

  test('a persistent database is shared by every engine that names it, '
      'and closed after the last one lets go', () async {
    final storage = newPersistentStorage();
    final a = await engineWith([CurrencyManager(storage: storage)]);
    final b = await engineWith([InventoryManager(storage: storage)]);

    final fromA = await ServiceDatabases.of(a.context).acquire(storage);
    final fromB = await ServiceDatabases.of(b.context).acquire(storage);
    expect(fromA, isNotNull);
    expect(fromB, same(fromA));
    await ServiceDatabases.of(a.context).release(storage);
    await ServiceDatabases.of(b.context).release(storage);

    await a.dispose();
    expect(ServiceDatabases.isFileOpen(storage.name), isTrue, reason: 'b');
    expect(fromA!.isOpen, isTrue);
    await b.dispose();
    expect(ServiceDatabases.isFileOpen(storage.name), isFalse);
    expect(fromA.isOpen, isFalse);
  });

  test(
    'two engines on one persistent database keep each other\'s saves',
    () async {
      final storage = newPersistentStorage();
      // Both running at once: a game and, say, the editor's play session.
      final a = await engineWith([CurrencyManager(storage: storage)]);
      final b = await engineWith([InventoryManager(storage: storage)]);
      a.currency.add('coins', 5);
      await a.currency.flush();
      b.inventory.addItem('key');
      await b.inventory.flush();

      // A third engine reads the database the other two wrote, not a copy of
      // the file holding one engine's tables.
      final c = await engineWith([
        CurrencyManager(storage: storage),
        InventoryManager(storage: storage),
      ]);
      expect(c.currency.getBalance('coins'), 5);
      expect(c.inventory.getQuantity('key'), 1);
    },
  );

  test('what was saved is in the file when the last engine has gone', () async {
    final storage = newPersistentStorage();
    final a = await engineWith([CurrencyManager(storage: storage)]);
    a.currency.add('gems', 3);
    await a.currency.flush();
    await settleFileWrites();
    await a.dispose();
    expect(ServiceDatabases.isFileOpen(storage.name), isFalse);

    final b = await engineWith([CurrencyManager(storage: storage)]);
    expect(b.currency.getBalance('gems'), 3);
  });

  test('one opened again while it closes waits for its file', () async {
    final storage = newPersistentStorage();
    final first = EngineContext();
    final second = EngineContext();
    addTearDown(first.dispose);
    addTearDown(second.dispose);

    final db = (await ServiceDatabases.of(first).acquire(storage))!;
    expect(
      (await db.execute(
        'CREATE TABLE t (id TEXT PRIMARY KEY NOT NULL)',
      )).success,
      isTrue,
    );
    expect((await db.execute("INSERT INTO t (id) VALUES ('a')")).success, true);
    await settleFileWrites();
    final closing = ServiceDatabases.of(first).release(storage);

    final again = (await ServiceDatabases.of(second).acquire(storage))!;
    addTearDown(() => ServiceDatabases.of(second).release(storage));
    await closing;
    expect(again, isNot(same(db)));
    expect(again.isOpen, isTrue);
    expect((await again.query('SELECT id FROM t')).rows, [
      {'id': 'a'},
    ]);
  });

  test(
    'disposing the context lets go of what its services left open',
    () async {
      final storage = newPersistentStorage();
      final context = EngineContext();
      final databases = ServiceDatabases.of(context);
      await databases.acquire(storage);
      await databases.acquire(memory);
      expect(ServiceDatabases.isFileOpen(storage.name), isTrue);

      context.dispose();
      await pumpEventQueue();
      expect(databases.isOpen(memory), isFalse);
      expect(ServiceDatabases.isFileOpen(storage.name), isFalse);
    },
  );

  test('without storage there is no database, and the services work from '
      'memory', () async {
    const none = ServiceStorage.none();
    final engine = await engineWith([CurrencyManager(storage: none)]);
    engine.currency.add('coins', 2);
    await engine.currency.flush();
    expect(engine.currency.getBalance('coins'), 2);
    expect(ServiceDatabases.of(engine.context).isOpen(none), isFalse);
    expect(await ServiceDatabases.of(engine.context).acquire(none), isNull);
  });
}
