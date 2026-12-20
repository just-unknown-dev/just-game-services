// The currency wallet: balances, their events, and saving them.

import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

import '../support/services_harness.dart';

const _max = 2147483647;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<Map<String, dynamic>>> saved(Engine engine) async {
    await engine.currency.flush();
    return rowsOf(engine, memory, 'jge_currency');
  }

  test('add, spend and set a balance, each change an event', () async {
    final engine = await engineWith([CurrencyManager(storage: memory)]);
    final changes = <String>[];
    engine.world.events.on<CurrencyChangedEvent>(
      (e) =>
          changes.add('${e.currencyId} ${e.previousBalance}->${e.newBalance}'),
    );
    final currency = engine.currency;

    currency.add('coins', 10);
    expect(currency.spend('coins', 4), isTrue);
    expect(currency.spend('coins', 7), isFalse, reason: 'only 6 left');
    currency.setBalance('gems', 3);
    currency.setBalance('gems', 3);
    expect(currency.getBalance('coins'), 6);
    expect(currency.getBalance('gems'), 3);
    expect(currency.getBalance('never'), 0);
    expect(changes, ['coins 0->10', 'coins 10->6', 'gems 0->3']);
    expect(await saved(engine), [
      {'currency_id': 'coins', 'balance': 6},
      {'currency_id': 'gems', 'balance': 3},
    ]);
  });

  test('amounts that are not positive change nothing', () async {
    final engine = await engineWith([CurrencyManager(storage: memory)]);
    engine.currency.add('coins', 0);
    engine.currency.add('coins', -5);
    expect(engine.currency.spend('coins', 0), isTrue);
    expect(engine.currency.spend('coins', -1), isTrue);
    expect(engine.currency.allBalances, isEmpty);
  });

  test('a balance is kept from 0 to 2,147,483,647', () async {
    final engine = await engineWith([CurrencyManager(storage: memory)]);
    final currency = engine.currency;
    currency.setBalance('coins', -5);
    expect(currency.getBalance('coins'), 0);
    currency.setBalance('coins', 1 << 40);
    expect(currency.getBalance('coins'), _max);

    currency.setBalance('gems', _max - 1);
    // Past the 64-bit limit too: an add that overflows still fills up.
    currency.add('gems', 0x7FFFFFFFFFFFFFFF);
    expect(currency.getBalance('gems'), _max);
  });

  test('allBalances does not change as the balances do', () async {
    final engine = await engineWith([CurrencyManager(storage: memory)]);
    engine.currency.add('coins', 1);
    final balances = engine.currency.allBalances;
    engine.currency.add('coins', 1);
    expect(balances, {'coins': 1});
    expect(() => balances['coins'] = 5, throwsUnsupportedError);
  });

  test('what was saved is read back', () async {
    final context = await contextWithSaved(memory, [
      currencyTable,
      "INSERT INTO jge_currency (currency_id, balance) VALUES ('coins', 100)",
    ]);
    final engine = await engineWith([
      CurrencyManager(storage: memory),
    ], context: context);
    expect(engine.currency.getBalance('coins'), 100);
    engine.currency.add('coins', 5);
    expect(await saved(engine), [
      {'currency_id': 'coins', 'balance': 105},
    ]);
  });

  test('changes made before start are kept, not overwritten', () async {
    final context = await contextWithSaved(memory, [
      currencyTable,
      "INSERT INTO jge_currency (currency_id, balance) VALUES ('coins', 100)",
      "INSERT INTO jge_currency (currency_id, balance) VALUES ('gems', 50)",
      "INSERT INTO jge_currency (currency_id, balance) VALUES ('keys', 2)",
    ]);
    final manager = CurrencyManager(storage: memory)
      // Before the saved balances are read: by a service started first.
      ..add('coins', 10)
      ..setBalance('gems', 0)
      ..add('tickets', 4);
    final engine = await engineWith([manager], context: context);

    expect(engine.currency.allBalances, {
      'coins': 110,
      'gems': 0,
      'keys': 2,
      'tickets': 4,
    });
    expect(await saved(engine), [
      {'currency_id': 'coins', 'balance': 110},
      {'currency_id': 'gems', 'balance': 0},
      {'currency_id': 'keys', 'balance': 2},
      {'currency_id': 'tickets', 'balance': 4},
    ]);
  });

  test('a new currency while a save is going does not fail it', () async {
    final engine = await engineWith([CurrencyManager(storage: memory)]);
    final log = captureLog('CurrencyManager: ');
    engine.currency.add('coins', 1);
    await null; // A save may be under way.
    engine.currency.add('gems', 5);
    engine.currency.add('rubies', 2);
    expect(await saved(engine), [
      {'currency_id': 'coins', 'balance': 1},
      {'currency_id': 'gems', 'balance': 5},
      {'currency_id': 'rubies', 'balance': 2},
    ]);
    expect(log, isEmpty);
  });

  test('many changes reach the database as one write', () async {
    final engine = await engineWith([CurrencyManager(storage: memory)]);
    for (var i = 0; i < 50; i++) {
      engine.currency.add('coins', 1);
    }
    expect(
      await rowsOf(engine, memory, 'jge_currency'),
      isEmpty,
      reason: 'not written yet',
    );
    expect(await saved(engine), [
      {'currency_id': 'coins', 'balance': 50},
    ]);
  });

  test('stopping writes what changed', () async {
    final context = await contextWithSaved(memory, const []);
    final engine = await engineWith([
      CurrencyManager(storage: memory),
    ], context: context);
    engine.currency.add('coins', 7);
    await engine.dispose();

    final next = await engineWith([
      CurrencyManager(storage: memory),
    ], context: context);
    expect(next.currency.getBalance('coins'), 7);
  });

  test('a save that fails is reported', () async {
    final context = await contextWithSaved(memory, [
      'CREATE TABLE jge_currency (currency_id TEXT PRIMARY KEY NOT NULL, '
          'balance INTEGER NOT NULL DEFAULT 0, extra TEXT NOT NULL)',
    ]);
    final engine = await engineWith([
      CurrencyManager(storage: memory),
    ], context: context);
    final log = captureLog('CurrencyManager: ');
    engine.currency.add('coins', 1);
    await engine.currency.flush();
    expect(log, [
      allOf(
        startsWith('CurrencyManager: save failed for coins'),
        contains('NOT NULL'),
      ),
    ]);
  });

  test('saved balances that cannot be read are not written over', () async {
    final context = await contextWithSaved(memory, [
      'CREATE TABLE jge_currency (currency_id TEXT PRIMARY KEY NOT NULL)',
      "INSERT INTO jge_currency (currency_id) VALUES ('coins')",
    ]);
    final log = captureLog('CurrencyManager: ');
    final engine = await engineWith([
      CurrencyManager(storage: memory),
    ], context: context);
    expect(log, [startsWith('CurrencyManager: load failed, nothing is saved')]);
    engine.currency.add('coins', 3);
    await engine.currency.flush();
    expect(engine.currency.getBalance('coins'), 3, reason: 'in memory');
    expect(log, hasLength(1), reason: 'no save was tried');
    expect(await rowsOf(engine, memory, 'jge_currency'), [
      {'currency_id': 'coins'},
    ]);
  });

  test('a change made while it starts is told to the game once merged '
      'with the saved', () async {
    final context = await contextWithSaved(memory, [
      currencyTable,
      "INSERT INTO jge_currency (currency_id, balance) VALUES ('coins', 100)",
    ]);
    final engine = await engineWith([], context: context);
    final changes = <String>[];
    engine.world.events.on<CurrencyChangedEvent>(
      (e) =>
          changes.add('${e.currencyId} ${e.previousBalance}->${e.newBalance}'),
    );
    final manager = CurrencyManager(storage: memory);
    final starting = engine.services.add(manager);
    manager
      ..add('coins', 10)
      ..add('gems', 3);
    await starting;

    expect(manager.getBalance('coins'), 110);
    expect(changes, ['coins 0->10', 'gems 0->3', 'coins 10->110']);
  });

  test(
    'a change made while it was stopped is kept when it starts again',
    () async {
      useTemporaryFolders();
      final storage = newPersistentStorage();
      final manager = CurrencyManager(storage: storage);
      final engine = await engineWith([manager]);
      manager.add('gold', 5);
      await engine.services.remove(manager);
      manager.add('gold', 2);
      manager.spend('gold', 1);
      await engine.services.add(manager);
      expect(manager.getBalance('gold'), 6);
      await manager.flush();
      expect(await rowsOf(engine, storage, 'jge_currency'), [
        {'currency_id': 'gold', 'balance': 6},
      ]);
    },
  );
}
