/// What the leaderboards tell the game.
library;

import 'package:just_game_engine/just_game_engine.dart';

/// Fired on the world's event bus after a score is submitted.
final class LeaderboardScoreSubmittedEvent extends GameEvent {
  /// The event for [score], submitted to [leaderboardId].
  LeaderboardScoreSubmittedEvent({
    required this.leaderboardId,
    required this.score,
  });

  /// The leaderboard (`LeaderboardDefinition.id`).
  final String leaderboardId;

  /// The score submitted.
  final int score;
}
