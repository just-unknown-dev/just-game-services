// The engine's achievements kept by Just Cloud Services' Achievements
// service: sends paced and coalesced, each player's brought back at
// sign-in.

import 'package:flutter_test/flutter_test.dart';
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

import '../support/services_harness.dart';
import 'fake_data.dart';
import 'fake_players.dart';

const _every = Duration(milliseconds: 40);

Achievement _firstWin() =>
    Achievement(id: 'first-win', name: 'First win', description: '');

Achievement _collector() => Achievement(
  id: 'collector',
  name: 'Collector',
  description: 'Collect 100 coins',
  type: AchievementType.progress,
  goal: 100,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePlayers players;
  late FakeData server;
  late JustCloudAuth auth;

  setUp(() {
    players = FakePlayers();
    server = FakeData(players)
      ..achievement('first-win')
      ..achievement('collector', goal: 50)
      ..achievement('secret', hidden: true)
      ..achievementPace = const Duration(milliseconds: 30);
    auth = JustCloudAuth(
      game: 'dustline',
      apiUrl: 'https://players.example/',
      sessions: MemorySessionStore(),
      client: players.client,
    );
  });

  /// An engine whose achievements the cloud keeps.
  Future<(Engine, JustCloudAchievementProvider)> start() async {
    final manager = AchievementManager(storage: memory)
      ..define(_firstWin())
      ..define(_collector());
    final provider = JustCloudAchievementProvider(
      JustCloudAchievements(
        auth,
        apiUrl: 'https://data.example/',
        client: server.client,
      ),
      manager: manager,
      every: _every,
    );
    manager.registerProvider(provider);
    final engine = await engineWith([
      AuthManager()..registerProvider(JustCloudAuthProvider(auth)),
      manager,
    ]);
    return (engine, provider);
  }

  Future<void> restored(JustCloudAchievementProvider provider) async {
    final player = auth.player.value!.id;
    while (provider.restoredFor.value != player) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('an unlock is sent; progress goes as the share of the dashboard\'s '
      'goal, the latest of many in one send', () async {
    final (engine, provider) = await start();
    await engine.auth.signIn();
    await restored(provider);
    final me = auth.player.value!.id;

    engine.achievements.unlock('first-win');
    for (var i = 0; i < 30; i++) {
      engine.achievements.incrementProgress('collector', 1);
    }
    await provider.flush();
    expect(server.progress[me]!['first-win']!.at, isNotNull);
    // 30 of the engine's 100 is 15 of the dashboard's 50.
    expect(server.progress[me]!['collector']!.progress, 15);
    final sends = server.calls.where((c) => c == 'POST achievements/collector');
    expect(sends.length, lessThanOrEqualTo(2), reason: 'coalesced and paced');
    expect(provider.error.value, isNull);

    // Reaching the goal unlocks it there too.
    engine.achievements.incrementProgress('collector', 70);
    await provider.flush();
    expect(server.progress[me]!['collector']!.at, isNotNull);
  });

  test("each player's achievements come back at sign-in, and another "
      "player's on the device are locked again", () async {
    final (engine, provider) = await start();
    final unlocks = <AchievementUnlockedEvent>[];
    engine.world.events.on<AchievementUnlockedEvent>(unlocks.add);
    await auth.signUpWithUsername('Ana', 'password one');
    await restored(provider);
    final first = auth.player.value!.id;
    engine.achievements.unlock('first-win');
    await provider.flush();

    // Another player on this device: nothing of the first's.
    await engine.auth.signOut();
    await auth.signUpWithUsername('Bo', 'password two');
    await restored(provider);
    final second = auth.player.value!.id;
    expect(second, isNot(first));
    expect(engine.achievements.getAchievement('first-win')!.isUnlocked, false);

    // Theirs, from another device: 40 of 50.
    server.progress[second] = {'collector': (progress: 40, at: null)};
    await provider.restore();
    expect(engine.achievements.getAchievement('collector')!.progress, 80);

    // The first player again: theirs come back, restored.
    unlocks.clear();
    await engine.auth.signOut();
    await auth.signInWithUsername('Ana', 'password one');
    await restored(provider);
    expect(auth.player.value!.id, first);
    expect(engine.achievements.getAchievement('first-win')!.isUnlocked, true);
    expect(engine.achievements.getAchievement('collector')!.progress, 0);
    expect(unlocks.single.restored, isTrue);
  });

  test('progress another device made comes back with the answer', () async {
    final (engine, provider) = await start();
    await engine.auth.signIn();
    await restored(provider);
    final me = auth.player.value!.id;
    // Another device got further: the answer brings it here.
    server.progress[me] = {'collector': (progress: 30, at: null)};
    engine.achievements.incrementProgress('collector', 10);
    await provider.flush();
    expect(engine.achievements.getAchievement('collector')!.progress, 60);
    expect(server.progress[me]!['collector']!.progress, 30);
  });

  test("a send refused for good is reported, and others go on; one the "
      'network failed is tried again', () async {
    final (engine, provider) = await start();
    engine.achievements.define(
      Achievement(id: 'not-in-dashboard', name: 'X', description: ''),
    );
    await engine.auth.signIn();
    await restored(provider);
    final me = auth.player.value!.id;

    engine.achievements.unlock('not-in-dashboard');
    await provider.flush();
    expect(
      provider.error.value,
      isA<DataException>().having((e) => e.status, 'status', 404),
    );

    server.failNext.add(500);
    engine.achievements.unlock('first-win');
    await provider.flush();
    expect(server.progress[me]!['first-win']!.at, isNotNull);
    expect(provider.error.value, isNull);
  });

  test("a signed-out player's waiting sends never go out as the next "
      "player's", () async {
    final (engine, provider) = await start();
    await engine.auth.signIn();
    await restored(provider);
    final first = auth.player.value!.id;
    engine.achievements.unlock('first-win');
    // Signing out through the engine sends what's waiting first.
    await engine.auth.signOut();
    expect(server.progress[first]!['first-win']!.at, isNotNull);
    await auth.signUpWithUsername('Bo', 'password two');
    await restored(provider);
    expect(server.progress[auth.player.value!.id]?['first-win'], isNull);
  });

  test('JustCloudSync with keepAchievements false leaves them out', () async {
    final sync = JustCloudSync.using(
      auth,
      apiUrl: 'https://data.example/',
      client: server.client,
      keepAchievements: false,
    );
    expect(sync.keepAchievements, isFalse);
    final engine = await engineWith([
      AchievementManager(storage: memory)..define(_firstWin()),
      CurrencyManager(storage: memory),
      sync,
    ]);
    await auth.signIn();
    while (sync.loadedFor.value == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    engine.achievements.unlock('first-win');
    engine.currency.add('coins', 5);
    await sync.flush();
    final saved =
        server.data[auth.player.value!.id]![JustCloudSync.key]!.value!
            as Map<String, Object?>;
    expect(saved['achievements'], isEmpty);
    expect(saved['currency'], {'coins': 5});
  });
}
