// The services as engine services: started and stopped with the engine,
// and found by name.

import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

import '../support/services_harness.dart';

class _Provider extends AchievementProvider {
  final List<String> calls = [];

  @override
  Future<void> initialize() async => calls.add('initialize');

  @override
  Future<void> unlockAchievement(String id) async => calls.add('unlock $id');

  @override
  Future<void> reportProgress(String id, double percentComplete) async {}

  @override
  Future<void> dispose() async => calls.add('dispose');
}

/// A service of the game's own, which reads another through its engine.
class _Bank implements EngineService {
  int? coinsAtStart;

  @override
  Future<void> start(ServiceContext context) async {
    coinsAtStart = context.engine.currency.getBalance('coins');
  }

  @override
  Future<void> stop() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the engine starts them, and finds them by name', () async {
    final provider = _Provider();
    final engine = await engineWith([
      AchievementManager(storage: memory)
        ..define(
          Achievement(id: 'first_win', name: 'First Win', description: ''),
        )
        ..registerProvider(provider),
      CurrencyManager(storage: memory),
      InventoryManager(storage: memory),
      AuthManager(),
      LeaderboardManager(),
      AdsManager(),
    ]);
    expect(provider.calls, ['initialize']);

    final unlocked = <String>[];
    engine.world.events.on<AchievementUnlockedEvent>((e) => unlocked.add(e.id));
    engine.achievements.unlock('first_win');
    await pumpEventQueue();
    expect(unlocked, ['first_win']);
    expect(provider.calls, contains('unlock first_win'));

    engine.currency.add('coins', 10);
    expect(engine.currency.getBalance('coins'), 10);
    engine.inventory.addItem('key');
    expect(engine.inventory.getQuantity('key'), 1);
    expect(engine.auth.isSignedIn, isFalse);
    expect(engine.leaderboard.all, isEmpty);
    expect(engine.ads.sdkReady.value, isFalse);

    await engine.dispose();
    expect(provider.calls.last, 'dispose');
  });

  test('a service the engine was not given says how to add it', () async {
    final engine = await engineWith(const []);
    expect(
      () => engine.inventory,
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('No InventoryManager'),
            contains('EngineConfig(services: [InventoryManager()])'),
          ),
        ),
      ),
    );
  });

  test('added late, it is started at once', () async {
    final engine = await engineWith(const []);
    await engine.services.add(
      LeaderboardManager()..define(const LeaderboardDefinition(id: 'high')),
    );
    expect(engine.leaderboard.getDefinition('high'), isNotNull);
    expect(engine.leaderboard.isStarted, isTrue);
  });

  test('a service finds the others through its own engine', () async {
    final context = await contextWithSaved(memory, [
      currencyTable,
      "INSERT INTO jge_currency (currency_id, balance) VALUES ('coins', 12)",
    ]);
    final bank = _Bank();
    await engineWith([
      CurrencyManager(storage: memory),
      bank,
    ], context: context);
    expect(bank.coinsAtStart, 12);
  });
}
