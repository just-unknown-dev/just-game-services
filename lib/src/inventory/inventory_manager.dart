/// The inventory service.
library;

import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../storage/service_store.dart';
import '../storage/storage.dart';
import 'inventory_events.dart';
import 'inventory_item.dart';

/// How many of each item the player holds, kept between sessions.
///
/// An [EngineService]: add it to the engine, and it starts and stops with it.
///
/// ```dart
/// final engine = Engine(config: EngineConfig(services: [InventoryManager()]));
/// await engine.initialize();
/// engine.inventory.addItem('key');
/// ```
///
/// A quantity is from 0 to the item's [InventoryItem.maxStack]. Starting
/// the service reads the saved quantities. Changes made before that are
/// kept, not overwritten: what was added counts on top of what was saved,
/// and [setQuantity] replaces it. Until then, a quantity holds only those
/// changes; an [InventoryItemChangedEvent] tells the game what one comes
/// to once merged with what was saved. Changes are written to [storage] a
/// moment later, together; [flush] writes them at once.
final class InventoryManager implements EngineService {
  /// Saves to [storage] — the `jge_engine` database on disk by default.
  InventoryManager({
    ServiceStorage storage = const ServiceStorage.persistent(),
  }) {
    _store = ServiceStore(storage, owner: 'InventoryManager', save: _save);
  }

  static const String _kTable = 'jge_inventory';

  final Map<String, InventoryItem> _definitions = <String, InventoryItem>{};
  final Map<String, int> _quantities = <String, int>{};
  late final ServiceStore _store;
  ServiceContext? _context;

  /// Whether the saved quantities have been read, or there are none to
  /// read.
  bool _loaded = false;

  /// The items changed before the saved quantities were read, and of them
  /// those set outright.
  final Set<String> _changedEarly = {};
  final Set<String> _setEarly = {};

  /// The quantities when it last stopped: what changes while it is stopped
  /// is added to what is saved when it starts again.
  Map<String, int> _atStop = const {};

  /// Where it saves.
  ServiceStorage get storage => _store.storage;

  /// Whether it has started and read what was saved. For `JustCloudSync`.
  @internal
  bool get isLoaded => _context != null && _loaded;

  /// Whether a database is open for it to save to: false for
  /// [ServiceStorage.none], or one that couldn't be read. For
  /// `JustCloudSync`.
  @internal
  bool get isSaving => _store.isOpen;

  /// Defines [item]: from now on its quantity is kept to its
  /// [InventoryItem.maxStack]. It is listed in [allQuantities] from now on,
  /// at 0 if the player holds none. Throws an [ArgumentError] for a
  /// negative [InventoryItem.maxStack].
  void define(InventoryItem item) {
    if (item.maxStack < 0) {
      throw ArgumentError.value(
        item.maxStack,
        'item.maxStack',
        'must not be negative',
      );
    }
    _definitions[item.id] = item;
    final current = _quantities[item.id] ?? 0;
    _quantities[item.id] = current.clamp(0, item.maxStack);
  }

  /// Opens its storage and reads the saved quantities. Called by the
  /// engine; a storage that fails is reported and the items live in memory.
  @override
  Future<void> start(ServiceContext context) async {
    _context = context;
    try {
      if (!await _store.open(context)) return;
      await _store.execute(
        'CREATE TABLE IF NOT EXISTS $_kTable '
        '(item_id TEXT PRIMARY KEY NOT NULL, '
        'quantity INTEGER NOT NULL DEFAULT 0)',
      );
      _merge(await _store.query('SELECT item_id, quantity FROM $_kTable'));
    } catch (e) {
      debugPrint(
        'InventoryManager: load failed, nothing is saved this session ($e)',
      );
      await _store.abandon();
    } finally {
      _loaded = true;
      _changedEarly.clear();
      _setEarly.clear();
      _atStop = const {};
    }
  }

  /// Writes what changed and lets go of its storage. Called by the engine.
  /// Started again, it reads what was saved again, and keeps what changed
  /// meanwhile.
  @override
  Future<void> stop() async {
    _context = null;
    _loaded = false;
    _atStop = Map.of(_quantities);
    await _store.close();
  }

  /// Writes the changes not yet saved now, and completes once they are.
  Future<void> flush() => _store.flush();

  /// How many of [itemId] the player holds.
  int getQuantity(String itemId) => _quantities[itemId] ?? 0;

  /// Every quantity, by item, defined items included. It does not change
  /// as they do.
  Map<String, int> get allQuantities =>
      Map<String, int>.unmodifiable(_quantities);

  /// Adds [amount] of [itemId], up to its [InventoryItem.maxStack]. Returns
  /// whether the quantity changed: false for a non-positive [amount], or a
  /// full stack.
  bool addItem(String itemId, {int amount = 1}) {
    if (amount <= 0) return false;
    final max = _maxStack(itemId);
    final current = getQuantity(itemId);
    return _set(itemId, amount >= max - current ? max : current + amount);
  }

  /// Takes [amount] of [itemId], if the player holds that many. Returns
  /// whether it did; a non-positive [amount] takes nothing and returns true.
  bool consumeItem(String itemId, {int amount = 1}) {
    if (amount <= 0) return true;
    final current = getQuantity(itemId);
    if (current < amount) return false;
    _set(itemId, current - amount);
    return true;
  }

  /// Sets how many of [itemId] the player holds to [value], kept from 0 to
  /// its [InventoryItem.maxStack].
  void setQuantity(String itemId, int value) =>
      _set(itemId, value, outright: true);

  /// The most of [itemId] the player can hold. For `JustCloudSync`.
  @internal
  int maxStackOf(String itemId) => _maxStack(itemId);

  int _maxStack(String itemId) =>
      _definitions[itemId]?.maxStack ?? InventoryItem.defaultMaxStack;

  bool _set(String id, int value, {bool outright = false}) {
    final next = value.clamp(0, _maxStack(id));
    final previous = getQuantity(id);
    if (!_loaded && outright) {
      _changedEarly.add(id);
      _setEarly.add(id);
    }
    if (next == previous) return false;
    _quantities[id] = next;
    if (_loaded) {
      _store.markChanged(id);
    } else {
      _changedEarly.add(id);
    }
    _changed(id, previous, next);
    return true;
  }

  void _changed(String id, int previous, int next) {
    _context?.events.fire(
      InventoryItemChangedEvent(
        itemId: id,
        previousQuantity: previous,
        newQuantity: next,
      ),
    );
  }

  /// Applies the saved quantities. One changed before keeps that change,
  /// and is saved again; the game, told of the change, is told what it
  /// comes to.
  void _merge(List<Map<String, dynamic>> rows) {
    final saved = <String>{};
    for (final row in rows) {
      if (row['item_id'] case final String id) {
        saved.add(id);
        final max = _maxStack(id);
        final quantity = _number(row['quantity']).clamp(0, max).toInt();
        if (!_changedEarly.contains(id)) {
          _quantities[id] = quantity;
          continue;
        }
        final held = getQuantity(id);
        final merged = _setEarly.contains(id)
            ? held
            : (quantity + held - (_atStop[id] ?? 0)).clamp(0, max).toInt();
        _quantities[id] = merged;
        if (merged != quantity) _store.markChanged(id);
        if (merged != held) _changed(id, held, merged);
      }
    }
    for (final id in _changedEarly) {
      if (!saved.contains(id)) _store.markChanged(id);
    }
  }

  static num _number(Object? value) =>
      value is num && value.isFinite ? value : 0;

  Future<void> _save(String id) async {
    final quantity = getQuantity(id);
    final updated = await _store.execute(
      'UPDATE $_kTable SET quantity = ? WHERE item_id = ?',
      [quantity, id],
    );
    if (updated == 0) {
      await _store.execute(
        'INSERT INTO $_kTable (item_id, quantity) VALUES (?, ?)',
        [id, quantity],
      );
    }
  }
}
