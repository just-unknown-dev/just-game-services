/// The currency wallet.
library;

import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../storage/service_store.dart';
import '../storage/storage.dart';
import 'currency_events.dart';

/// Balances of a game's currencies — coins, gems — kept between sessions.
///
/// An [EngineService]: add it to the engine, and it starts and stops with it.
///
/// ```dart
/// final engine = Engine(config: EngineConfig(services: [CurrencyManager()]));
/// await engine.initialize();
/// engine.currency.add('coins', 10);
/// ```
///
/// A balance is from 0 to 2,147,483,647. Starting the service reads the
/// saved balances. Changes made before that are kept, not overwritten: what
/// was added counts on top of what was saved, and [setBalance] replaces it.
/// Until then, a balance holds only those changes; a [CurrencyChangedEvent]
/// tells the game what one comes to once merged with what was saved.
/// Changes are written to [storage] a moment later, together; [flush]
/// writes them at once.
final class CurrencyManager implements EngineService {
  /// Saves to [storage] — the `jge_engine` database on disk by default.
  CurrencyManager({
    ServiceStorage storage = const ServiceStorage.persistent(),
  }) {
    _store = ServiceStore(storage, owner: 'CurrencyManager', save: _save);
  }

  static const String _kTable = 'jge_currency';

  /// The largest balance: 1.x saved balances as 32-bit numbers.
  static const int _kMax = 2147483647;

  final Map<String, int> _balances = <String, int>{};
  late final ServiceStore _store;
  ServiceContext? _context;

  /// Whether the saved balances have been read, or there are none to read.
  bool _loaded = false;

  /// The currencies changed before the saved balances were read, and of
  /// them those set outright.
  final Set<String> _changedEarly = {};
  final Set<String> _setEarly = {};

  /// The balances when it last stopped: what changes while it is stopped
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

  /// Opens its storage and reads the saved balances. Called by the engine;
  /// a storage that fails is reported and the balances live in memory.
  @override
  Future<void> start(ServiceContext context) async {
    _context = context;
    try {
      if (!await _store.open(context)) return;
      await _store.execute(
        'CREATE TABLE IF NOT EXISTS $_kTable '
        '(currency_id TEXT PRIMARY KEY NOT NULL, '
        'balance INTEGER NOT NULL DEFAULT 0)',
      );
      _merge(await _store.query('SELECT currency_id, balance FROM $_kTable'));
    } catch (e) {
      debugPrint(
        'CurrencyManager: load failed, nothing is saved this session ($e)',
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
    _atStop = Map.of(_balances);
    await _store.close();
  }

  /// Writes the changes not yet saved now, and completes once they are.
  Future<void> flush() => _store.flush();

  /// The balance of [currencyId]; 0 for one never added to.
  int getBalance(String currencyId) => _balances[currencyId] ?? 0;

  /// Every balance, by currency. It does not change as they do.
  Map<String, int> get allBalances => Map<String, int>.unmodifiable(_balances);

  /// Sets [currencyId]'s balance to [value], kept from 0 to 2,147,483,647.
  void setBalance(String currencyId, int value) =>
      _set(currencyId, value, outright: true);

  /// Adds [amount] to [currencyId]'s balance, up to 2,147,483,647.
  /// No-op unless [amount] is positive.
  void add(String currencyId, int amount) {
    if (amount <= 0) return;
    final current = getBalance(currencyId);
    _set(currencyId, amount >= _kMax - current ? _kMax : current + amount);
  }

  /// Takes [amount] from [currencyId]'s balance, if it holds that much.
  /// Returns whether it did; a non-positive [amount] takes nothing and
  /// returns true.
  bool spend(String currencyId, int amount) {
    if (amount <= 0) return true;
    final current = getBalance(currencyId);
    if (current < amount) return false;
    _set(currencyId, current - amount);
    return true;
  }

  void _set(String id, int value, {bool outright = false}) {
    final next = _clamp(value);
    final previous = getBalance(id);
    if (!_loaded && outright) {
      _changedEarly.add(id);
      _setEarly.add(id);
    }
    if (next == previous) return;
    _balances[id] = next;
    if (_loaded) {
      _store.markChanged(id);
    } else {
      _changedEarly.add(id);
    }
    _changed(id, previous, next);
  }

  void _changed(String id, int previous, int next) {
    _context?.events.fire(
      CurrencyChangedEvent(
        currencyId: id,
        previousBalance: previous,
        newBalance: next,
      ),
    );
  }

  static int _clamp(num value) => value.clamp(0, _kMax).toInt();

  /// Applies the saved balances. One changed before keeps that change, and
  /// is saved again; the game, told of the change, is told what it comes to.
  void _merge(List<Map<String, dynamic>> rows) {
    final saved = <String>{};
    for (final row in rows) {
      if (row['currency_id'] case final String id) {
        saved.add(id);
        final balance = _clamp(_number(row['balance']));
        if (!_changedEarly.contains(id)) {
          _balances[id] = balance;
          continue;
        }
        final held = getBalance(id);
        final merged = _setEarly.contains(id)
            ? held
            : _clamp(balance + held - (_atStop[id] ?? 0));
        _balances[id] = merged;
        if (merged != balance) _store.markChanged(id);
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
    final balance = getBalance(id);
    final updated = await _store.execute(
      'UPDATE $_kTable SET balance = ? WHERE currency_id = ?',
      [balance, id],
    );
    if (updated == 0) {
      await _store.execute(
        'INSERT INTO $_kTable (currency_id, balance) VALUES (?, ?)',
        [id, balance],
      );
    }
  }
}
