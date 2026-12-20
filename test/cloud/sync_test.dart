import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';
import 'package:just_game_services/src/storage/service_databases.dart';

import '../support/services_harness.dart';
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

  /// A device whose services keep their progress in [storage] (a memory
  /// database of its own unless given), and whose sign-in is kept in
  /// [sessions]: give both again to start the app again.
  static Future<Device> make(
    FakePlayers players,
    FakeData server, {
    bool inventory = true,
    Duration checkEvery = const Duration(minutes: 10),
    ServiceStorage? storage,
    SessionStore? sessions,
    bool signsInThroughTheEngine = false,
  }) async {
    storage ??= ServiceStorage.memory('device${_count++}');
    final auth = JustCloudAuth(
      game: 'dustline',
      apiUrl: 'https://players.example/',
      sessions: sessions ?? MemorySessionStore(),
      client: players.client,
    );
    final sync = JustCloudSync.using(
      auth,
      apiUrl: 'https://data.example/',
      client: server.client,
      wait: (_) async {},
      checkEvery: checkEvery,
    );
    final engine = Engine(
      config: EngineConfig(
        services: [
          if (signsInThroughTheEngine)
            AuthManager()..registerProvider(JustCloudAuthProvider(auth)),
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
      expect({...?cloudOf(ana)}..remove('saves'), {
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

  test("the device keeps what it loaded beside the progress, under the game's "
      'own name', () async {
    final auth = JustCloudAuth(
      game: 'dustline',
      apiUrl: 'https://players.example/',
      sessions: MemorySessionStore(),
      client: players.client,
    );
    final sync = JustCloudSync.using(
      auth,
      apiUrl: 'https://data.example/',
      client: server.client,
      wait: (_) async {},
    );
    expect(sync.auth, same(auth));
    const storage = ServiceStorage.memory('key');
    final engine = Engine(
      config: EngineConfig(
        services: [
          CurrencyManager(storage: storage),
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
    final rows = await rowsOf(engine, storage, 'jcs_sync');
    expect(rows.map((r) => r['id']), ['dustline.currency']);
  });

  group('what the device keeps', () {
    test("progress the device lost doesn't wipe the cloud's", () async {
      final sessions = MemorySessionStore();
      final first = await Device.make(players, server, sessions: sessions);
      await first.signIn('ana');
      first.engine.currency.add('gold', 25);
      await first.sync.flush();
      await first.engine.dispose();

      // The app again, its progress gone: a memory database is new each run.
      final again = await Device.make(players, server, sessions: sessions);
      await again.auth.signIn();
      await again.loaded();
      expect(again.coins(), 25);
      expect(cloudOf(idOf(again))!['currency'], {'gold': 25});
    });

    test("a save whose answer was lost isn't counted twice", () async {
      final device = await Device.make(players, server);
      await device.signIn('ana');
      device.engine.currency.add('gold', 10);
      await device.sync.flush();
      device.engine.currency.add('gold', 5);
      server.loseNextChange = true;
      await expectLater(device.sync.flush(), throwsA(isA<DataException>()));
      expect(cloudOf(idOf(device))!['currency'], {'gold': 15}, reason: 'saved');

      await device.sync.flush();
      expect(device.coins(), 15);
      expect(cloudOf(idOf(device))!['currency'], {'gold': 15});
    });

    test(
      "a save the engine's stopping cut short is merged at the next start",
      () async {
        useTemporaryFolders();
        final storage = newPersistentStorage();
        final sessions = MemorySessionStore();
        final a = await Device.make(
          players,
          server,
          storage: storage,
          sessions: sessions,
        );
        final b = await Device.make(players, server);
        await a.signIn('ana');
        await b.signIn('ana');
        b.engine.currency.add('gold', 10);
        await b.sync.flush();
        a.engine.currency.add('gold', 3);
        // Its save finds b's, at a newer version, as its services stop.
        await a.engine.dispose();

        final again = await Device.make(
          players,
          server,
          storage: storage,
          sessions: sessions,
        );
        await again.auth.signIn();
        await again.loaded();
        expect(again.coins(), 13);
        expect(cloudOf(idOf(again))!['currency'], {'gold': 13});
      },
    );

    test('a guest whose session ended keeps their progress', () async {
      useTemporaryFolders();
      final storage = newPersistentStorage();
      final sessions = MemorySessionStore();
      final first = await Device.make(
        players,
        server,
        storage: storage,
        sessions: sessions,
      );
      await first.auth.signIn();
      await first.loaded();
      first.engine.currency.add('gold', 30);
      await first.sync.flush();
      final guest = idOf(first);
      await first.engine.dispose();
      players.sessions.clear(); // it ended

      final again = await Device.make(
        players,
        server,
        storage: storage,
        sessions: sessions,
      );
      await again.auth.signIn(); // a new guest
      await again.loaded();
      expect(idOf(again), isNot(guest));
      expect(again.coins(), 30);
      expect(cloudOf(idOf(again))!['currency'], {'gold': 30});
    });

    test('changes not saved when another player signs in are kept for '
        'their player', () async {
      final device = await Device.make(players, server);
      await device.signIn('ana');
      device.engine.currency.add('gold', 10);
      await device.sync.flush();
      device.engine.currency.add('gold', 5); // not saved yet
      await device.auth.signOut();
      await device.signIn('bea');
      expect(device.coins(), 0);
      device.engine.currency.add('gold', 2);

      await device.signIn('ana'); // from bea's, without signing out
      expect(device.coins(), 15);
      await device.sync.flush();
      expect(cloudOf(players.usernames['ana']!)!['currency'], {'gold': 15});

      await device.auth.signOut();
      await device.signIn('bea');
      expect(device.coins(), 2);
    });

    test('signing out through the engine saves first', () async {
      final device = await Device.make(
        players,
        server,
        signsInThroughTheEngine: true,
      );
      await device.signIn('ana');
      device.engine.currency.add('gold', 4);
      await device.engine.auth.signOut();
      expect(device.auth.isSignedIn, isFalse);
      expect(cloudOf(players.usernames['ana']!)!['currency'], {'gold': 4});
    });

    test("an achievement the game hasn't defined isn't handed to the next "
        'player', () async {
      Achievement secret() =>
          Achievement(id: 'secret', name: 'Secret', description: '');
      final other = await Device.make(players, server);
      await other.signIn('ana');
      other.engine.achievements.define(secret());
      other.engine.achievements.unlock('secret');
      await other.sync.flush();

      final device = await Device.make(players, server);
      await device.signIn('ana');
      await device.auth.signOut();
      await device.signIn('bea');
      device.engine.achievements.define(secret());
      expect(
        device.engine.achievements.getAchievement('secret')!.isUnlocked,
        isFalse,
      );
      device.engine.currency.add('gold', 1);
      await device.sync.flush();
      expect(
        cloudOf(players.usernames['bea']!)!['achievements'],
        isNot(contains('secret')),
      );
    });

    test("a save never leaves with the next player's sign-in", () async {
      final bea = await Device.make(players, server);
      await bea.signIn('bea');
      bea.engine.currency.add('gold', 7);
      await bea.sync.flush();

      final sessions = _GatedSessions();
      final device = await Device.make(players, server, sessions: sessions);
      await device.signIn('ana');
      device.engine.currency.add('gold', 5);
      // Bea signs in here: her token is kept, the player not yet changed.
      final gate = sessions.gate = Completer<void>();
      final signingIn = device.auth.signInWithUsername('bea', 'password one');
      for (var i = 0; i < 100 && !sessions.waiting; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(sessions.waiting, isTrue);
      expect(device.auth.player.value!.id, players.usernames['ana']);
      await expectLater(device.sync.flush(), throwsA(isA<DataException>()));
      expect(cloudOf(players.usernames['bea']!)!['currency'], {'gold': 7});

      gate.complete();
      await signingIn;
      await device.loaded();
      expect(device.coins(), 7);
      expect(cloudOf(players.usernames['bea']!)!['currency'], {'gold': 7});
    });

    for (final saved in [false, true]) {
      test(
        'a merge cut short ${saved ? 'after' : 'before'} the wallet saved it '
        'is merged from the copy the wallet holds',
        () async {
          useTemporaryFolders();
          final storage = newPersistentStorage();
          final sessions = MemorySessionStore();
          final a = await Device.make(
            players,
            server,
            storage: storage,
            sessions: sessions,
          );
          await a.signIn('ana');
          a.engine.currency.add('gold', 10);
          await a.sync.flush();
          await a.engine.dispose();
          final b = await Device.make(players, server);
          await b.signIn('ana');
          b.engine.currency.add('gold', 5);
          await b.sync.flush(); // the cloud: 15, at version 2

          // a was applying b's 15 when it stopped: its record says so, and
          // its wallet holds 10 (not saved yet) or 15 (saved).
          final context = EngineContext();
          addTearDown(context.dispose);
          final databases = ServiceDatabases.of(context);
          final db = (await databases.acquire(storage))!;
          final row = (await db.query(
            "SELECT record FROM jcs_sync WHERE id = 'dustline.currency'",
          )).rows.single;
          final fifteen = {
            'v': 1,
            'achievements': <String, Object?>{},
            'currency': {'gold': 15},
            'inventory': <String, Object?>{},
          };
          final record =
              jsonDecode(row['record']! as String) as Map<String, Object?>
                ..['version'] = -1
                ..['next'] = {'base': fifteen, 'version': 2, 'target': fifteen};
          await db.execute(
            "UPDATE jcs_sync SET record = ? WHERE id = 'dustline.currency'",
            [jsonEncode(record)],
          );
          await db.execute(
            "UPDATE jge_currency SET balance = ${saved ? 15 : 10} "
            "WHERE currency_id = 'gold'",
          );
          await databases.release(storage);

          final again = await Device.make(
            players,
            server,
            storage: storage,
            sessions: sessions,
          );
          await again.auth.signIn();
          await again.loaded();
          expect(again.coins(), 15);
          expect(cloudOf(idOf(again))!['currency'], {'gold': 15});
        },
      );
    }

    test('a load that failed is tried again', () async {
      final device = await Device.make(
        players,
        server,
        checkEvery: const Duration(milliseconds: 20),
      );
      server.failNext.add(500);
      await device.signIn('ana');
      expect(server.calls.first, startsWith('GET data'));
    });

    test('a service added after the sync started is kept too', () async {
      final device = await Device.make(players, server, inventory: false);
      await device.signIn('ana');
      await device.engine.services.add(
        InventoryManager(storage: ServiceStorage.memory('late')),
      );
      device.engine.inventory.addItem('sword');
      await device.sync.flush();
      expect(cloudOf(idOf(device))!['inventory'], {'sword': 1});
    });
  });
}

/// Sign-ins kept in memory; while [gate] is set, keeping one waits for it.
class _GatedSessions implements SessionStore {
  final _kept = MemorySessionStore();

  /// What a write waits for, when set.
  Completer<void>? gate;

  /// Whether a write is waiting for [gate].
  bool waiting = false;

  @override
  Future<String?> read(String key) => _kept.read(key);

  @override
  Future<void> write(String key, String value) async {
    if (gate case final gate?) {
      waiting = true;
      await gate.future;
      waiting = false;
    }
    await _kept.write(key, value);
  }

  @override
  Future<void> delete(String key) => _kept.delete(key);
}
