// Leaderboards: definitions, scores, and a platform provider.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_services/just_game_services.dart';

import '../support/services_harness.dart';

class _Provider implements LeaderboardProvider {
  _Provider({this.fails = false});

  /// Whether every call throws.
  final bool fails;
  final List<String> calls = [];

  void _call(String call) {
    calls.add(call);
    if (fails) throw StateError('$call: offline');
  }

  @override
  Future<void> initialize() async => _call('initialize');

  @override
  Future<void> submitScore(
    LeaderboardDefinition leaderboard,
    int score,
  ) async => _call('submit ${leaderboard.id} $score');

  @override
  Future<List<LeaderboardEntry>> getTopScores(
    LeaderboardDefinition leaderboard, {
    int limit = 10,
  }) async {
    _call('top ${leaderboard.id} $limit');
    return const [
      LeaderboardEntry(playerId: 'p1', displayName: 'A', score: 9, rank: 1),
    ];
  }

  @override
  Future<void> showLeaderboard(LeaderboardDefinition leaderboard) async =>
      _call('show ${leaderboard.id}');

  @override
  Future<void> dispose() async => _call('dispose');
}

/// A provider whose initialize waits for [gate].
class _SlowProvider extends _Provider {
  _SlowProvider(this.gate);

  final Completer<void> gate;

  @override
  Future<void> initialize() async {
    calls.add('initialize');
    await gate.future;
  }
}

const _high = LeaderboardDefinition(id: 'high', androidLeaderboardId: 'Cgk');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a score goes to the provider, and fires the event', () async {
    final provider = _Provider();
    final engine = await engineWith([
      LeaderboardManager()
        ..define(_high)
        ..registerProvider(provider),
    ]);
    final submitted = <String>[];
    engine.world.events.on<LeaderboardScoreSubmittedEvent>(
      (e) => submitted.add('${e.leaderboardId} ${e.score}'),
    );

    await engine.leaderboard.submitScore('high', 120);
    expect(provider.calls, ['initialize', 'submit high 120']);
    expect(submitted, ['high 120']);
    expect(engine.leaderboard.getDefinition('high'), same(_high));
    expect(engine.leaderboard.all, [_high]);
  });

  test('top scores and the platform UI come from the provider', () async {
    final provider = _Provider();
    final engine = await engineWith([
      LeaderboardManager()
        ..define(_high)
        ..registerProvider(provider),
    ]);
    final top = await engine.leaderboard.getTopScores('high', limit: 3);
    expect(top.single.score, 9);
    await engine.leaderboard.showLeaderboard('high');
    expect(provider.calls, ['initialize', 'top high 3', 'show high']);
  });

  test('an unknown leaderboard reaches no provider, and says so', () async {
    final provider = _Provider();
    final engine = await engineWith([
      LeaderboardManager()..registerProvider(provider),
    ]);
    final log = captureLog('LeaderboardManager: ');
    final submitted = <Object>[];
    engine.world.events.on<LeaderboardScoreSubmittedEvent>(submitted.add);

    await engine.leaderboard.submitScore('nope', 1);
    expect(await engine.leaderboard.getTopScores('nope'), isEmpty);
    await engine.leaderboard.showLeaderboard('nope');
    expect(provider.calls, ['initialize']);
    expect(submitted, isEmpty);
    expect(log, List.filled(3, contains('unknown leaderboard "nope"')));
  });

  test('a provider that throws is reported, never thrown', () async {
    final engine = await engineWith([
      LeaderboardManager()
        ..define(_high)
        ..registerProvider(_Provider(fails: true)),
    ]);
    final log = captureLog('LeaderboardManager: ');
    final submitted = <Object>[];
    engine.world.events.on<LeaderboardScoreSubmittedEvent>(submitted.add);

    await engine.leaderboard.submitScore('high', 1);
    expect(await engine.leaderboard.getTopScores('high'), isEmpty);
    await engine.leaderboard.showLeaderboard('high');
    engine.leaderboard.registerProvider(_Provider(fails: true));
    await pumpEventQueue();
    expect(submitted, isEmpty);
    expect(log, [
      contains('submitScore "high" failed'),
      contains('getTopScores "high" failed'),
      contains('showLeaderboard "high" failed'),
      contains('provider dispose failed'),
      contains('provider init failed'),
    ]);
  });

  test('a provider registered after start replaces the old one', () async {
    final first = _Provider();
    final second = _Provider();
    final engine = await engineWith([
      LeaderboardManager()..registerProvider(first),
    ]);
    expect(engine.leaderboard.isStarted, isTrue);
    engine.leaderboard.registerProvider(second);
    await pumpEventQueue();
    expect(first.calls, ['initialize', 'dispose']);
    expect(second.calls, ['initialize']);
    await engine.dispose();
    expect(second.calls, ['initialize', 'dispose']);
    expect(engine.leaderboard.isStarted, isFalse);
  });

  test('a score waits for a provider still starting', () async {
    final first = _Provider();
    final gate = Completer<void>();
    final slow = _SlowProvider(gate);
    final engine = await engineWith([
      LeaderboardManager()
        ..define(_high)
        ..registerProvider(first),
    ]);
    engine.leaderboard.registerProvider(slow);
    final submitting = engine.leaderboard.submitScore('high', 7);
    await pumpEventQueue();
    expect(slow.calls, ['initialize']);

    gate.complete();
    await submitting;
    expect(first.calls, ['initialize', 'dispose']);
    expect(slow.calls, ['initialize', 'submit high 7']);
  });
}
