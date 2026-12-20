/// Just Cloud Services' leaderboards as the engine's `LeaderboardManager`
/// reaches them.
library;

import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';

import '../leaderboards/leaderboard_definition.dart';
import '../leaderboards/leaderboard_entry.dart';
import '../leaderboards/leaderboard_provider.dart';

/// Sends the engine's scores to Just Cloud Services' leaderboards:
///
/// ```dart
/// final boards = JustCloudLeaderboards(auth);
/// final engine = Engine(
///   config: EngineConfig(
///     services: [
///       LeaderboardManager()
///         ..define(const LeaderboardDefinition(id: 'high-scores'))
///         ..registerProvider(JustCloudLeaderboardProvider(boards)),
///     ],
///   ),
/// );
/// engine.leaderboard.submitScore('high-scores', 1200);
/// ```
///
/// A definition's id is the board's, as its developer gave it in the
/// dashboard. There is no built-in screen, so [showLeaderboard] does
/// nothing: draw what [boards]' `top` and `myScore` return. Calls throw
/// `DataException`; the manager reports what its own calls throw.
final class JustCloudLeaderboardProvider implements LeaderboardProvider {
  /// Sends scores through [boards].
  JustCloudLeaderboardProvider(this.boards);

  /// The SDK's leaderboards this provider calls.
  final JustCloudLeaderboards boards;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> submitScore(LeaderboardDefinition leaderboard, int score) =>
      boards.submit(leaderboard.id, score);

  /// The top [limit] of the current period. A score past the 1,000th has
  /// rank 0.
  @override
  Future<List<LeaderboardEntry>> getTopScores(
    LeaderboardDefinition leaderboard, {
    int limit = 10,
  }) async => [
    for (final row in (await boards.top(leaderboard.id, limit: limit)).scores)
      LeaderboardEntry(
        playerId: row.player,
        displayName: row.name,
        score: row.score,
        rank: row.rank ?? 0,
      ),
  ];

  /// Does nothing: there is no built-in screen.
  @override
  Future<void> showLeaderboard(LeaderboardDefinition leaderboard) async {}

  /// Lets go of the HTTP client [boards] made.
  @override
  Future<void> dispose() => boards.dispose();
}
