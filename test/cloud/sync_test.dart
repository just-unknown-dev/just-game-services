import 'package:flutter_test/flutter_test.dart';
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

import 'fake_data.dart';
import 'fake_players.dart';

Achievement _firstWin() =>
    Achievement(id: 'first_win', name: 'First Win', description: '');

Achievement _coins() => Achievement(
  id: 'coins',
  name: 'Coins',
  description: '',
  type: AchievementType.progress,
  goal: 100,
);

/// One device: its engine, its player's sign-in, and its sync.
class Device {
  Device._(this.engine, this.auth, this.sync, this.restored);

  final Engine engine;
  final JustCloudAuth auth;
  final JustCloudSync sync;

  /// The achievements brought from the cloud, as the events said.
  final List<String> restored;

  static var _count = 0;

  static Future<Device> make(
    FakePlayers players,
    FakeData server, {
    bool inventory = true,
    Duration checkEvery = const Duration(minutes: 10),
  }) async {
    final storage = ServiceStorage.memory('device${_count++}');
    final auth = JustCloudAuth(
      game: 'dustline',
      apiUrl: 'https://players.example/',
      sessions: MemorySessionStore(),
      client: players.client,
    );
    final sync = JustCloudSync.using(
      DataApi(
        auth,
        apiUrl: 'https://data.example/',
        client: server.client,
        wait: (_) async {},
      ),
      store: MemorySessionStore(),
      checkEvery: checkEvery,
    );
    final engine = Engine(
      config: EngineConfig(
        services: [
          AchievementManager(storage: storage)
            ..define(_firstWin())
            ..define(_coins()),
          CurrencyManager(storage: storage),
          if (inventory) InventoryManager(storage: storage),
          sync,
        ],
      ),
    );
    addTearDown(engine.dispose);
    await engine.initialize();
    final restored = <String>[];
    engine.world.events.on<AchievementUnlockedEvent>((e) {
      if (e.restored) restored.add(e.id);
    });
    return Device._(engine, auth, sync, restored);
  }

  int coins() => engine.currency.getBalance('gold');

  /// Signs in as [username] and waits for the load.
  Future<void> signIn(String username) async {
    try {
      await auth.signInWithUsername(username, 'password one');
    } on PlayersException {
      await auth.signUpWithUsername(username, 'password one');
    }
    await loaded();
  }

  Future<void> loaded() async {
    for (
      var i = 0;
      i < 100 && sync.loadedFor.value != auth.player.value?.id;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(sync.loadedFor.value, auth.player.value?.id);
    expect(sync.error.value, isNull);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePlayers players;
  late FakeData server;

  setUp(() {
    players = FakePlayers();
    server = FakeData(players);
  });

  Map<String, Object?>? cloudOf(String player) =>
      server.data[player]?['jcs.services']?.value as Map<String, Object?>?;

  String idOf(Device d) => d.auth.player.value!.id;

  test('merging: counts add what each device changed; unlocks and the '
      'higher progress stay', () {
    final cloud = ServicesState(
      achievements: {
        'a': (unlocked: true, progress: 0),
        'p': (unlocked: false, progress: 30),
      },
      currency: {'gold': 120, 'gems': 5},
      inventory: {'sword': 1},
    );
    final base = ServicesState(
      currency: {'gold': 100, 'gems': 5},
      inventory: {'sword': 1},
    );
    final local = ServicesState(
      achievements: {
        'p': (unlocked: false, progress: 50),
        'b': (unlocked: true, progress: 0),
      },
      currency: {'gold': 90, 'gems': 5},
      inventory: {'sword': 1, 'shield': 2},
    );
    expect(
      ServicesState.merge(cloud, local, base),
      ServicesState(
        achievements: {
          'a': (unlocked: true, progress: 0),
          'p': (unlocked: false, progress: 50),
          'b': (unlocked: true, progress: 0),
        },
        currency: {'gold': 110, 'gems': 5},
        inventory: {'sword': 1, 'shield': 2},
      ),
    );
    // Spent more than the cloud has: nothing, not less.
    expect(
      ServicesState.merge(
        ServicesState(currency: {'gold': 10}),
        ServicesState(),
        ServicesState(currency: {'gold': 50}),
      ).currency,
      isEmpty,
    );
    expect(ServicesState.fromJson(cloud.toJson()), cloud);
    expect(ServicesState.fromJson('nonsense'), ServicesState.empty);
  });

  test(
    'progress from before syncing is added to the player\'s, and saved',
    () async {
      final device = await Device.make(players, server);
      device.engine.currency.add('gold', 25);
      device.engine.achievements.unlock('first_win');
      await device.signIn('ana');
      final ana = idOf(device);
      expect(cloudOf(ana), {
        'v': 1,
        'achievements': {
          'first_win': {'unlocked': true, 'progress': 0.0},
        },
        'currency': {'gold': 25},
        'inventory': <String, Object?>{},
      });

      // Nothing changed: nothing to send.
      final calls = server.calls.length;
      await device.sync.flush();
      expect(server.calls.length, calls);
    },
  );

  test('two devices each earning offline end with both', () async {
    final a = await Device.make(players, server);
    final b = await Device.make(players, server);
    await a.signIn('ana');
    await b.signIn('ana');

    a.engine.currency.add('gold', 10);
    b.engine.currency.add('gold', 10);
    b.engine.inventory.addItem('sword');
    a.engine.achievements.incrementProgress('coins', 40);
    b.engine.achievements.incrementProgress('coins', 30);
    await a.sync.flush();
    // b saved last at a version a has since changed: it loads and merges.
    await b.sync.flush();
    expect(b.coins(), 20);
    expect(b.engine.achievements.getAchievement('coins')!.progress, 40);

    await a.sync.load();
    expect(a.coins(), 20);
    expect(a.engine.inventory.getQuantity('sword'), 1);
    expect(server.data[idOf(a)]!['jcs.services']!.version, 2);
  });

  test(
    'another player\'s progress is replaced by this one\'s, restored',
    () async {
      final device = await Device.make(players, server);
      await device.signIn('ana');
      device.engine.currency.add('gold', 50);
      device.engine.achievements.unlock('first_win');
      await device.sync.flush();

      // Bea, saved elsewhere.
      final other = await Device.make(players, server);
      await other.signIn('bea');
      other.engine.achievements.incrementProgress('coins', 100);
      other.engine.currency.add('gold', 7);
      await other.sync.flush();

      await device.auth.signOut();
      await device.signIn('bea');
      expect(device.coins(), 7);
      expect(
        device.engine.achievements.getAchievement('first_win')!.isUnlocked,
        isFalse,
      );
      expect(
        device.engine.achievements.getAchievement('coins')!.isUnlocked,
        isTrue,
      );
      expect(device.restored, ['coins'], reason: 'events say restored: true');
      // Ana's is safe in the cloud.
      expect(cloudOf(players.usernames['ana']!)!['currency'], {'gold': 50});

      // And back.
      await device.auth.signOut();
      await device.signIn('ana');
      expect(device.coins(), 50);
      expect(
        device.engine.achievements.getAchievement('first_win')!.isUnlocked,
        isTrue,
      );
    },
  );

  test(
    'a service the engine hasn\'t got is left as the cloud has it',
    () async {
      final full = await Device.make(players, server);
      await full.signIn('ana');
      full.engine.inventory.addItem('sword', amount: 3);
      await full.sync.flush();

      final partial = await Device.make(players, server, inventory: false);
      await partial.signIn('ana');
      partial.engine.currency.add('gold', 5);
      await partial.sync.flush();
      expect(cloudOf(idOf(partial))!['inventory'], {'sword': 3});
      expect(cloudOf(idOf(partial))!['currency'], {'gold': 5});
    },
  );

  test('it saves on its own a moment after a change', () async {
    final device = await Device.make(
      players,
      server,
      checkEvery: const Duration(milliseconds: 20),
    );
    await device.signIn('ana');
    device.engine.currency.add('gold', 3);
    for (
      var i = 0;
      i < 100 && cloudOf(idOf(device))?['currency'] == null;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(cloudOf(idOf(device))!['currency'], {'gold': 3});
  });

  test('a failed save keeps the changes for the next', () async {
    final device = await Device.make(players, server);
    await device.signIn('ana');
    device.engine.currency.add('gold', 4);
    server.failNext.addAll([500]);
    await expectLater(
      device.sync.flush(),
      throwsA(isA<DataException>().having((e) => e.status, 'status', 500)),
    );
    await device.sync.flush();
    expect(cloudOf(idOf(device))!['currency'], {'gold': 4});
  });

  test(
    'a change saved by another device meanwhile isn\'t counted twice',
    () async {
      final a = await Device.make(players, server);
      final b = await Device.make(players, server);
      await a.signIn('ana');
      await b.signIn('ana');
      a.engine.currency.add('gold', 10);
      await a.sync.flush();
      b.engine.currency.add('gold', 1);
      // b's save loads a's, merges (11), then fails to send.
      var failed = false;
      server.onCall = (call) {
        if (!failed && call == 'POST data' && b.coins() == 11) {
          failed = true;
          server.failNext.add(500);
        }
      };
      await expectLater(b.sync.flush(), throwsA(isA<DataException>()));
      expect(b.coins(), 11);
      await b.sync.flush();
      expect(b.coins(), 11);
      expect(cloudOf(idOf(b))!['currency'], {'gold': 11});
    },
  );

  test("the device keeps what it loaded under the game's own key", () async {
    final auth = JustCloudAuth(
      game: 'dustline',
      apiUrl: 'https://players.example/',
      sessions: MemorySessionStore(),
      client: players.client,
    );
    final kept = MemorySessionStore();
    final sync = JustCloudSync.using(
      DataApi(
        auth,
        apiUrl: 'https://data.example/',
        client: server.client,
        wait: (_) async {},
      ),
      store: kept,
    );
    expect(sync.auth, same(auth));
    final engine = Engine(
      config: EngineConfig(
        services: [
          CurrencyManager(storage: ServiceStorage.memory('key')),
          sync,
        ],
      ),
    );
    addTearDown(engine.dispose);
    await engine.initialize();
    await auth.signIn();
    for (var i = 0; i < 100 && sync.loadedFor.value == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(sync.loadedFor.value, auth.player.value!.id);
    expect(sync.error.value, isNull);
    expect(kept.values.keys, ['just_cloud.dustline.sync']);
  });
}
