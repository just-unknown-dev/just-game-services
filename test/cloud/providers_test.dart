import 'package:flutter_test/flutter_test.dart';
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

import 'fake_data.dart';
import 'fake_players.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePlayers players;
  late FakeData server;
  late JustCloudAuth auth;

  setUp(() {
    players = FakePlayers();
    server = FakeData(players);
    auth = JustCloudAuth(
      game: 'dustline',
      apiUrl: 'https://players.example/',
      sessions: MemorySessionStore(),
      client: players.client,
    );
  });

  test("the engine's AuthManager signs in through JustCloudAuth", () async {
    final provider = JustCloudAuthProvider(auth);
    expect(provider.auth, same(auth));
    final manager = AuthManager()..registerProvider(provider);
    expect(manager.isSignedIn, isFalse);
    expect(provider.currentUser, isNull);

    final user = await manager.signIn();
    final player = auth.player.value!;
    expect(user!.uid, player.id);
    expect(user.uid, players.players.keys.single);
    // Never the username, which is half of a sign-in.
    expect(user.displayName, player.defaultName);
    expect(
      user.displayName,
      'Player ${player.id.substring(0, 6).toUpperCase()}',
    );
    expect(user.platform, AuthPlatform.none);
    expect(manager.isSignedIn, isTrue);
    expect(manager.currentUser!.uid, player.id);

    // A sign-in through the SDK shows in the manager too.
    await auth.signUpWithUsername('Ana', 'password one');
    expect(manager.currentUser!.uid, auth.player.value!.id);
    expect(manager.currentUser!.displayName, startsWith('Player '));

    await manager.signOut();
    expect(auth.isSignedIn, isFalse);
    expect(provider.currentUser, isNull);
  });

  test(
    "the engine's LeaderboardManager sends scores through JustCloudLeaderboards",
    () async {
      await auth.signIn();
      final boards = JustCloudLeaderboards(
        auth,
        apiUrl: 'https://data.example/',
        client: server.client,
      );
      final provider = JustCloudLeaderboardProvider(boards);
      expect(provider.boards, same(boards));
      server.board('high-scores');
      const definition = LeaderboardDefinition(id: 'high-scores');

      await provider.initialize();
      await provider.submitScore(definition, 1200);
      expect(server.calls, contains('POST boards/high-scores'));
      final entries = await provider.getTopScores(definition, limit: 5);
      expect(
        server.calls.last,
        'GET boards/high-scores?period=current&limit=5',
      );
      expect(entries.single.playerId, auth.player.value!.id);
      expect(entries.single.displayName, auth.player.value!.defaultName);
      expect(entries.single.score, 1200);
      expect(entries.single.rank, 1);
      await provider.showLeaderboard(definition); // nothing to show
      await provider.dispose();

      final manager = LeaderboardManager()
        ..define(definition)
        ..registerProvider(
          JustCloudLeaderboardProvider(
            JustCloudLeaderboards(
              auth,
              apiUrl: 'https://data.example/',
              client: server.client,
            ),
          ),
        );
      await manager.submitScore('high-scores', 1500);
      expect(server.scores['high-scores']!.values.single, 1500);
      expect((await manager.getTopScores('high-scores')).single.score, 1500);
    },
  );

  test('JustCloudAnalyticsService starts and stops the analytics with the '
      'engine', () async {
    await auth.signIn();
    final analytics = JustCloudAnalytics(
      auth,
      apiUrl: 'https://data.example/',
      client: server.client,
      store: MemorySessionStore(),
    );
    final service = JustCloudAnalyticsService(analytics);
    expect(service.analytics, same(analytics));
    final engine = Engine(config: EngineConfig(services: [service]));
    addTearDown(engine.dispose);

    await engine.initialize();
    expect(analytics.queued, 1, reason: 'session_start');
    analytics.logEvent('level_complete', {'level': 3});

    await engine.dispose();
    final sent = [
      for (final request in server.eventRequests)
        for (final event in request) event['name'],
    ];
    expect(sent, ['session_start', 'level_complete', 'session_end']);
    expect(analytics.queued, 0);
  });
}
