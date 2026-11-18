/// How leaderboards reach a platform.
library;

import 'leaderboard_definition.dart';
import 'leaderboard_entry.dart';

/// A platform's leaderboards (Play Games, Game Center, Steam, Epic Games,
/// …), as `LeaderboardManager` reaches them.
///
/// Implement it in the package that talks to the platform, and pass an
/// instance to `LeaderboardManager.registerProvider`. The manager reports,
/// never throws, what its methods throw.
abstract class LeaderboardProvider {
  /// Connects to the platform: when the manager starts, or at once when it
  /// is registered on a started one.
  Future<void> initialize();

  /// Submits [score] to the specified leaderboard.
  Future<void> submitScore(LeaderboardDefinition leaderboard, int score);

  /// Returns the top [limit] entries for [leaderboard].
  ///
  /// Providers that do not support programmatic reads return an empty list.
  /// Use [showLeaderboard] to display the platform's native UI instead.
  Future<List<LeaderboardEntry>> getTopScores(
    LeaderboardDefinition leaderboard, {
    int limit = 10,
  });

  /// Opens the platform's native leaderboard UI for [leaderboard].
  Future<void> showLeaderboard(LeaderboardDefinition leaderboard);

  /// Lets go of the platform: when the manager stops, or when another
  /// provider replaces this one.
  Future<void> dispose();
}

/// The default provider: no platform; every call does nothing.
///
/// Used until a platform provider is registered, and where there is none
/// (the web, desktops without one, tests).
class NoOpLeaderboardProvider implements LeaderboardProvider {
  @override
  Future<void> initialize() async {}

  @override
  Future<void> submitScore(
    LeaderboardDefinition leaderboard,
    int score,
  ) async {}

  @override
  Future<List<LeaderboardEntry>> getTopScores(
    LeaderboardDefinition leaderboard, {
    int limit = 10,
  }) async => [];

  @override
  Future<void> showLeaderboard(LeaderboardDefinition leaderboard) async {}

  @override
  Future<void> dispose() async {}
}
