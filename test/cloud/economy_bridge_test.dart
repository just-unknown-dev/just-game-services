// The Economy service's wallet in the engine's currency and inventory:
// brought in at each sign-in, and every change's answer put in.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

import '../support/services_harness.dart';
import 'fake_data.dart';
import 'fake_players.dart';

/// The economy's routes, with a wallet for each player: coins (start 100),
/// a potion for 30 coins, a daily bonus.
class _Economy {
  _Economy(this.players);

  final FakePlayers players;
  final coins = <String, int>{};
  final potions = <String, int>{};
  final calls = <String>[];

  /// Called before the wallet is answered.
  Future<void> Function()? beforeWallet;

  late final client = MockClient((req) async {
    final rest = req.url.path.replaceFirst('/v1/dustline/', '');
    calls.add('${req.method} $rest');
    final bearer = req.headers['authorization']?.replaceFirst('Bearer ', '');
    final me = players.access[bearer];
    if (me == null) {
      return _json(401, {
        'errors': ['Your sign-in has expired.'],
      });
    }
    coins.putIfAbsent(me, () => 100);
    potions.putIfAbsent(me, () => 0);
    switch ((req.method, rest)) {
      case ('GET', 'economy'):
        final (c, p) = (coins[me]!, potions[me]!);
        await beforeWallet?.call();
        return _json(200, {
          'currencies': [
            {'id': 'coins', 'name': 'Coins', 'max': 1000, 'balance': c},
          ],
          'items': [
            {
              'id': 'potion',
              'name': 'Potion',
              'kind': 'consumable',
              'max': 5,
              'prices': {'coins': 30},
              'held': p,
            },
          ],
          'earn': [
            {
              'id': 'daily',
              'name': 'Daily bonus',
              'currency': 'coins',
              'amount': 50,
              'perDay': 1,
              'every': 0,
              'today': 0,
              'next': null,
            },
          ],
          'products': <Object>[],
          'account': '4f1c2a90-6b3e-8d21-9a40-5e7c13f2b8d6',
        });
      case ('POST', 'economy/buy/potion'):
        if (coins[me]! < 30) {
          return _json(409, {
            'errors': ['Not enough coins.'],
            'code': 'not-enough',
          });
        }
        coins[me] = coins[me]! - 30;
        potions[me] = potions[me]! + 1;
        return _json(200, {
          'balances': {'coins': coins[me]},
          'items': {'potion': potions[me]},
        });
      case ('POST', 'economy/earn/daily'):
        coins[me] = coins[me]! + 50;
        return _json(200, {
          'balances': {'coins': coins[me]},
          'items': <String, int>{},
          'granted': 50,
          'today': 1,
        });
      case ('POST', 'economy/purchases'):
        return _json(200, {
          'already': true,
          'granted': {
            'currencies': {'coins': 1000},
            'items': <String, int>{},
          },
          'balances': <String, int>{},
          'items': <String, int>{},
          'test': false,
        });
    }
    return _json(404, {
      'errors': ['No such route.'],
    });
  });

  static http.Response _json(int status, Object body) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePlayers players;
  late _Economy server;
  late JustCloudAuth auth;

  setUp(() {
    players = FakePlayers();
    server = _Economy(players);
    auth = JustCloudAuth(
      game: 'dustline',
      apiUrl: 'https://players.example/',
      sessions: MemorySessionStore(),
      client: players.client,
    );
  });

  Future<(Engine, JustCloudEconomyBridge)> start() async {
    final engine = await engineWith([
      CurrencyManager(storage: memory),
      InventoryManager(storage: memory),
    ]);
    final bridge = JustCloudEconomyBridge(
      JustCloudEconomy(
        auth,
        apiUrl: 'https://data.example/',
        client: server.client,
      ),
      currency: engine.currency,
      inventory: engine.inventory,
    )..start();
    addTearDown(bridge.dispose);
    return (engine, bridge);
  }

  Future<void> walletFor(JustCloudEconomyBridge bridge) async {
    while (bridge.wallet.value == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('a sign-in brings the player\'s wallet into the engine, replacing '
      'the device\'s', () async {
    final (engine, bridge) = await start();
    engine.currency.setBalance('coins', 9999);
    engine.inventory.setQuantity('potion', 3);
    await auth.signIn();
    await walletFor(bridge);
    expect(engine.currency.getBalance('coins'), 100);
    expect(engine.inventory.getQuantity('potion'), 0);
    expect(engine.inventory.maxStackOf('potion'), 5, reason: 'the max held');
    expect(bridge.wallet.value!.account, isNotEmpty);
    expect(bridge.error.value, isNull);
  });

  test('a buy and an earn put the server\'s answer in, wallet too', () async {
    final (engine, bridge) = await start();
    await auth.signIn();
    await walletFor(bridge);
    final events = <CurrencyChangedEvent>[];
    engine.world.events.on<CurrencyChangedEvent>(events.add);
    await bridge.buy('potion');
    expect(engine.currency.getBalance('coins'), 70);
    expect(engine.inventory.getQuantity('potion'), 1);
    expect(bridge.wallet.value!.balance('coins'), 70);
    expect(bridge.wallet.value!.held('potion'), 1);
    expect(events.single.newBalance, 70);
    await bridge.earn('daily');
    expect(engine.currency.getBalance('coins'), 120);
    final daily = bridge.wallet.value!.earn.single;
    expect(daily.today, 1);
    expect(daily.canEarn(), isFalse, reason: 'its one use today is spent');
  });

  test('a refusal changes nothing and throws', () async {
    final (engine, bridge) = await start();
    await auth.signIn();
    await walletFor(bridge);
    server.coins[auth.player.value!.id] = 10;
    await expectLater(
      bridge.buy('potion'),
      throwsA(isA<DataException>().having((e) => e.code, 'code', 'not-enough')),
    );
    expect(engine.currency.getBalance('coins'), 100);
  });

  test('a refresh that read before a change answered reads again', () async {
    final (engine, bridge) = await start();
    await auth.signIn();
    await walletFor(bridge);
    var first = true;
    server.beforeWallet = () async {
      if (!first) return;
      first = false;
      // The buy lands after this read was taken.
      await bridge.buy('potion');
    };
    await bridge.refresh();
    expect(engine.currency.getBalance('coins'), 70);
    expect(engine.inventory.getQuantity('potion'), 1);
  });

  test('a purchase granted before reads the wallet again', () async {
    final (_, bridge) = await start();
    await auth.signIn();
    await walletFor(bridge);
    final before = server.calls.where((c) => c == 'GET economy').length;
    final purchase = await bridge.redeemPlay(
      packageName: 'com.example.dustline',
      token: 'tok',
    );
    expect(purchase.already, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(server.calls.where((c) => c == 'GET economy').length, before + 1);
  });

  test('another player signing in brings theirs', () async {
    final (engine, bridge) = await start();
    await auth.signIn();
    await walletFor(bridge);
    await bridge.buy('potion');
    await auth.signUpWithUsername('Bo', 'password two');
    while (engine.currency.getBalance('coins') != 100) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(engine.inventory.getQuantity('potion'), 0);
  });

  test('JustCloudSync with keepWallet false leaves currency and inventory '
      'out', () async {
    final data = FakeData(players);
    final sync = JustCloudSync.using(
      auth,
      apiUrl: 'https://data.example/',
      client: data.client,
      keepWallet: false,
    );
    expect(sync.keepWallet, isFalse);
    final engine = await engineWith([
      AchievementManager(storage: memory),
      CurrencyManager(storage: memory),
      InventoryManager(storage: memory),
      sync,
    ]);
    await auth.signIn();
    while (sync.loadedFor.value == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    engine.currency.add('coins', 5);
    engine.inventory.addItem('potion');
    engine.achievements.define(
      Achievement(id: 'first-win', name: 'First win', description: ''),
    );
    engine.achievements.unlock('first-win');
    await sync.flush();
    final saved =
        data.data[auth.player.value!.id]![JustCloudSync.key]!.value!
            as Map<String, Object?>;
    expect(saved['currency'], isEmpty);
    expect(saved['inventory'], isEmpty);
    expect(saved['achievements'], isNotEmpty, reason: 'still kept');
  });
}
