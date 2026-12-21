/// Just Cloud Services' economy in the engine's currency and inventory.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';

import '../currency/currency.dart';
import '../inventory/inventory.dart';

/// The Economy service's wallet in the engine's [CurrencyManager] and
/// [InventoryManager], for a game whose currencies and items the server
/// keeps:
///
/// ```dart
/// final bridge = JustCloudEconomyBridge(
///   JustCloudEconomy(auth),
///   currency: engine.currency,
///   inventory: engine.inventory,
/// )..start();
/// await bridge.buy('potion');
/// print(engine.currency.getBalance('coins'));
/// ```
///
/// The server is the wallet; the managers show it. Each player's balances
/// and items come into them when the player signs in, replacing the
/// device's, and every [buy], [use], [earn] or redeemed purchase puts the
/// server's answer in. So change them through the bridge, not with the
/// managers' own `add`, `spend` or `setQuantity`: the next [refresh] puts
/// back what the server has. The managers still fire their changed events,
/// for the game's screens, and keep the last wallet for the next start.
///
/// Leave out `JustCloudSync`'s currency and inventory (`keepWallet: false`)
/// when the server keeps them. A balance past 2,147,483,647 shows as that
/// in [CurrencyManager]; [wallet] has the server's.
final class JustCloudEconomyBridge {
  /// Shows [economy]'s wallet in [currency] and [inventory], either of
  /// which may be left out.
  JustCloudEconomyBridge(this.economy, {this.currency, this.inventory});

  /// The SDK's economy this bridge calls.
  final JustCloudEconomy economy;

  /// The engine's currencies, which the player's balances come into.
  final CurrencyManager? currency;

  /// The engine's inventory, which the player's items come into, each
  /// defined with the catalog's name and max held.
  final InventoryManager? inventory;

  /// The signed-in player's wallet, as the server last gave it, with every
  /// change since; null before the first [refresh] and when no one is
  /// signed in.
  ValueListenable<CloudWallet?> get wallet => _wallet;
  final _wallet = ValueNotifier<CloudWallet?>(null);

  /// Why the last refresh made at a sign-in failed: a [PlayersException]
  /// (a `DataException` for the data API), or the network's error. Null
  /// once one works. Calls the game makes throw instead.
  ValueListenable<Object?> get error => _error;
  final _error = ValueNotifier<Object?>(null);

  JustCloudAuth get _auth => economy.auth;
  bool _started = false;
  String? _player;

  /// Counts the answers put in, so a refresh that started before one
  /// doesn't put back what it changed.
  int _changes = 0;

  /// Starts following sign-ins: each player's wallet is brought in when
  /// they sign in. Calling it again does nothing.
  void start() {
    if (_started) return;
    _started = true;
    _player = _auth.player.value?.id;
    _auth.player.addListener(_playerChanged);
    if (_player != null) unawaited(_quietly());
  }

  /// Stops following sign-ins.
  void dispose() {
    if (_started) _auth.player.removeListener(_playerChanged);
    _started = false;
  }

  void _playerChanged() {
    final now = _auth.player.value?.id;
    if (now == _player) return;
    _player = now;
    _wallet.value = null;
    if (now != null) unawaited(_quietly());
  }

  Future<void> _quietly() async {
    try {
      await refresh();
      _error.value = null;
    } catch (e) {
      _error.value = e;
    }
  }

  /// Brings the signed-in player's wallet from the server into the
  /// managers. Throws [PlayersException], or the network's error.
  Future<CloudWallet> refresh() async {
    for (var tries = 0; ; tries++) {
      final player = _auth.player.value?.id;
      final before = _changes;
      final got = await economy.wallet();
      if (player != _auth.player.value?.id) return got;
      // A change answered meanwhile may be newer than this: read again once.
      if (before != _changes && tries == 0) continue;
      _changes++;
      _wallet.value = got;
      for (final i in got.items) {
        inventory?.define(
          InventoryItem(id: i.id, name: i.name, maxStack: i.max),
        );
        inventory?.setQuantity(i.id, i.held);
      }
      for (final c in got.currencies) {
        currency?.setBalance(c.id, c.balance);
      }
      return got;
    }
  }

  /// Buys [quantity] of [item]: see [JustCloudEconomy.buy].
  Future<CloudWalletChange> buy(String item, {int quantity = 1}) =>
      _put(() => economy.buy(item, quantity: quantity));

  /// Uses up [quantity] of [item]: see [JustCloudEconomy.use].
  Future<CloudWalletChange> use(String item, {int quantity = 1}) =>
      _put(() => economy.use(item, quantity: quantity));

  /// Earns by [rule]: see [JustCloudEconomy.earn].
  Future<CloudEarned> earn(String rule) async {
    final earned = await _put(() => economy.earn(rule));
    _earned(rule, earned.today);
    return earned;
  }

  /// Redeems a Google Play purchase: see [JustCloudEconomy.redeemPlay].
  Future<CloudPurchase> redeemPlay({
    required String packageName,
    required String token,
  }) => _redeemed(
    () => economy.redeemPlay(packageName: packageName, token: token),
  );

  /// Redeems an App Store purchase: see [JustCloudEconomy.redeemAppStore].
  Future<CloudPurchase> redeemAppStore(String transaction) =>
      _redeemed(() => economy.redeemAppStore(transaction));

  Future<CloudPurchase> _redeemed(Future<CloudPurchase> Function() send) async {
    final purchase = await _put(send);
    // Granted before: the answer has no balances, so read them.
    if (purchase.already) unawaited(_quietly());
    return purchase;
  }

  Future<T> _put<T extends CloudWalletChange>(Future<T> Function() call) async {
    final player = _auth.player.value?.id;
    final change = await call();
    if (player != null && player == _auth.player.value?.id) _apply(change);
    return change;
  }

  void _apply(CloudWalletChange change) {
    _changes++;
    change.balances.forEach((id, n) => currency?.setBalance(id, n));
    change.items.forEach((id, n) => inventory?.setQuantity(id, n));
    final was = _wallet.value;
    if (was == null) return;
    _wallet.value = CloudWallet(
      currencies: [
        for (final c in was.currencies)
          CloudCurrency(
            id: c.id,
            name: c.name,
            icon: c.icon,
            max: c.max,
            balance: change.balances[c.id] ?? c.balance,
          ),
      ],
      items: [
        for (final i in was.items)
          CloudItem(
            id: i.id,
            name: i.name,
            description: i.description,
            icon: i.icon,
            kind: i.kind,
            max: i.max,
            prices: i.prices,
            held: change.items[i.id] ?? i.held,
          ),
      ],
      earn: was.earn,
      products: was.products,
      account: was.account,
    );
  }

  /// The rule's uses today after an earn, and when it's next allowed as
  /// the server works it out: tomorrow (UTC) once the day's uses are spent,
  /// else after its gap.
  void _earned(String rule, int today) {
    final was = _wallet.value;
    if (was == null) return;
    final now = DateTime.now().toUtc();
    DateTime? next(CloudEarnRule r) => today >= r.perDay
        ? DateTime.utc(now.year, now.month, now.day + 1)
        : r.every > Duration.zero
        ? now.add(r.every)
        : null;
    _wallet.value = CloudWallet(
      currencies: was.currencies,
      items: was.items,
      earn: [
        for (final r in was.earn)
          r.id != rule
              ? r
              : CloudEarnRule(
                  id: r.id,
                  name: r.name,
                  currency: r.currency,
                  amount: r.amount,
                  perDay: r.perDay,
                  every: r.every,
                  today: today,
                  next: next(r),
                ),
      ],
      products: was.products,
      account: was.account,
    );
  }
}
