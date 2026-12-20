// The inventory: quantities kept to each item's stack, events, saving.

import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

import '../support/services_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const potion = InventoryItem(id: 'potion', name: 'Potion', maxStack: 5);

  Future<List<Map<String, dynamic>>> saved(Engine engine) async {
    await engine.inventory.flush();
    return rowsOf(engine, memory, 'jge_inventory');
  }

  test('add, consume and set a quantity, each change an event', () async {
    final engine = await engineWith([
      InventoryManager(storage: memory)..define(potion),
    ]);
    final changes = <String>[];
    engine.world.events.on<InventoryItemChangedEvent>(
      (e) => changes.add('${e.itemId} ${e.previousQuantity}->${e.newQuantity}'),
    );
    final inventory = engine.inventory;

    expect(inventory.addItem('potion', amount: 3), isTrue);
    expect(inventory.consumeItem('potion'), isTrue);
    expect(inventory.consumeItem('potion', amount: 5), isFalse);
    inventory.setQuantity('key', 2);
    expect(inventory.getQuantity('potion'), 2);
    expect(inventory.getQuantity('key'), 2);
    expect(changes, ['potion 0->3', 'potion 3->2', 'key 0->2']);
    expect(await saved(engine), [
      {'item_id': 'key', 'quantity': 2},
      {'item_id': 'potion', 'quantity': 2},
    ]);
  });

  test('a quantity is kept to its stack', () async {
    final engine = await engineWith([
      InventoryManager(storage: memory)..define(potion),
    ]);
    final inventory = engine.inventory;
    expect(inventory.addItem('potion', amount: 9), isTrue);
    expect(inventory.getQuantity('potion'), 5);
    expect(inventory.addItem('potion'), isFalse, reason: 'a full stack');
    inventory.setQuantity('potion', -2);
    expect(inventory.getQuantity('potion'), 0);

    // An item never defined stacks to the default.
    inventory.addItem('coin', amount: 0x7FFFFFFFFFFFFFFF);
    expect(inventory.getQuantity('coin'), InventoryItem.defaultMaxStack);
  });

  test('amounts that are not positive change nothing', () async {
    final engine = await engineWith([InventoryManager(storage: memory)]);
    expect(engine.inventory.addItem('key', amount: 0), isFalse);
    expect(engine.inventory.consumeItem('key', amount: -1), isTrue);
    expect(engine.inventory.allQuantities, isEmpty);
  });

  test(
    'defining an item lists it, and keeps what is held to its stack',
    () async {
      final engine = await engineWith([InventoryManager(storage: memory)]);
      engine.inventory.addItem('potion', amount: 8);
      engine.inventory.define(potion);
      engine.inventory.define(const InventoryItem(id: 'map', name: 'Map'));
      expect(engine.inventory.allQuantities, {'potion': 5, 'map': 0});
      expect(
        () => engine.inventory.allQuantities['map'] = 1,
        throwsUnsupportedError,
      );
    },
  );

  test('what was saved is read back, kept to its stack', () async {
    final context = await contextWithSaved(memory, [
      inventoryTable,
      "INSERT INTO jge_inventory (item_id, quantity) VALUES ('potion', 9)",
      "INSERT INTO jge_inventory (item_id, quantity) VALUES ('key', 1)",
    ]);
    final engine = await engineWith([
      InventoryManager(storage: memory)..define(potion),
    ], context: context);
    expect(engine.inventory.allQuantities, {'potion': 5, 'key': 1});
  });

  test('changes made before start are kept, not overwritten', () async {
    final context = await contextWithSaved(memory, [
      inventoryTable,
      "INSERT INTO jge_inventory (item_id, quantity) VALUES ('potion', 3)",
      "INSERT INTO jge_inventory (item_id, quantity) VALUES ('key', 1)",
      "INSERT INTO jge_inventory (item_id, quantity) VALUES ('map', 1)",
    ]);
    final manager = InventoryManager(storage: memory)
      ..define(potion)
      ..addItem('potion', amount: 4)
      ..setQuantity('key', 0)
      ..addItem('sword');
    final engine = await engineWith([manager], context: context);

    expect(engine.inventory.allQuantities, {
      'potion': 5, // 3 saved + 4, kept to the stack
      'key': 0,
      'map': 1,
      'sword': 1,
    });
    expect(await saved(engine), [
      {'item_id': 'key', 'quantity': 0},
      {'item_id': 'map', 'quantity': 1},
      {'item_id': 'potion', 'quantity': 5},
      {'item_id': 'sword', 'quantity': 1},
    ]);
  });

  test('a save that fails is reported', () async {
    final context = await contextWithSaved(memory, [
      'CREATE TABLE jge_inventory (item_id TEXT PRIMARY KEY NOT NULL, '
          'quantity INTEGER NOT NULL DEFAULT 0, extra TEXT NOT NULL)',
    ]);
    final engine = await engineWith([
      InventoryManager(storage: memory),
    ], context: context);
    final log = captureLog('InventoryManager: ');
    engine.inventory.addItem('key');
    await engine.inventory.flush();
    expect(log, [startsWith('InventoryManager: save failed for key')]);
  });

  test('saved items that cannot be read are not written over', () async {
    final context = await contextWithSaved(memory, [
      'CREATE TABLE jge_inventory (item_id TEXT PRIMARY KEY NOT NULL)',
    ]);
    final log = captureLog('InventoryManager: ');
    final engine = await engineWith([
      InventoryManager(storage: memory),
    ], context: context);
    engine.inventory.addItem('key');
    await engine.inventory.flush();
    expect(log, [
      startsWith('InventoryManager: load failed, nothing is saved'),
    ]);
    expect(await rowsOf(engine, memory, 'jge_inventory'), isEmpty);
  });

  test('a change made while it starts is told to the game once merged '
      'with the saved', () async {
    final context = await contextWithSaved(memory, [
      inventoryTable,
      "INSERT INTO jge_inventory (item_id, quantity) VALUES ('potion', 3)",
    ]);
    final engine = await engineWith([], context: context);
    final changes = <String>[];
    engine.world.events.on<InventoryItemChangedEvent>(
      (e) => changes.add('${e.itemId} ${e.previousQuantity}->${e.newQuantity}'),
    );
    final manager = InventoryManager(storage: memory)..define(potion);
    final starting = engine.services.add(manager);
    manager.addItem('potion', amount: 4);
    await starting;

    expect(manager.getQuantity('potion'), 5, reason: 'kept to its stack');
    expect(changes, ['potion 0->4', 'potion 4->5']);
  });

  test(
    'a change made while it was stopped is kept when it starts again',
    () async {
      useTemporaryFolders();
      final storage = newPersistentStorage();
      final manager = InventoryManager(storage: storage);
      final engine = await engineWith([manager]);
      manager.addItem('arrow', amount: 5);
      await engine.services.remove(manager);
      manager.addItem('arrow', amount: 2);
      manager.consumeItem('arrow');
      await engine.services.add(manager);
      expect(manager.getQuantity('arrow'), 6);
      await manager.flush();
      expect(await rowsOf(engine, storage, 'jge_inventory'), [
        {'item_id': 'arrow', 'quantity': 6},
      ]);
    },
  );

  test('an item that would hold fewer than none is refused', () async {
    final engine = await engineWith([InventoryManager(storage: memory)]);
    expect(
      () => engine.inventory.define(
        const InventoryItem(id: 'odd', name: 'Odd', maxStack: -1),
      ),
      throwsA(
        isA<ArgumentError>().having((e) => e.name, 'name', 'item.maxStack'),
      ),
    );
    expect(engine.inventory.allQuantities, isEmpty);
  });
}
