/// A row of a leaderboard.
library;

/// A single entry returned from a leaderboard query.
final class LeaderboardEntry {
  /// [displayName]'s [score], at [rank].
  const LeaderboardEntry({
    required this.playerId,
    required this.displayName,
    required this.score,
    required this.rank,
  });

  /// The player's id on the platform.
  final String playerId;

  /// The player's name on the platform.
  final String displayName;

  /// The score.
  final int score;

  /// Its place on the leaderboard, from 1; 0 when the platform didn't say.
  final int rank;
}
