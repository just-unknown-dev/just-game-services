/// A leaderboard a game defines.
library;

/// Defines a leaderboard with its platform-specific IDs.
///
/// Register leaderboards with `LeaderboardManager.define`:
/// ```dart
/// engine.leaderboard.define(const LeaderboardDefinition(
///   id: 'high_score',
///   androidLeaderboardId: 'CgkI_your_android_id',
///   iosLeaderboardId: 'your_ios_leaderboard_id',
/// ));
/// ```
final class LeaderboardDefinition {
  /// The leaderboard [id], with its id on each platform that has it.
  const LeaderboardDefinition({
    required this.id,
    this.androidLeaderboardId,
    this.iosLeaderboardId,
    this.steamLeaderboardName,
    this.epicLeaderboardName,
  });

  /// What the game's code calls it, in `LeaderboardManager`'s methods.
  final String id;

  /// Google Play Games leaderboard ID (Android).
  final String? androidLeaderboardId;

  /// Apple Game Center leaderboard ID (iOS / macOS).
  final String? iosLeaderboardId;

  /// Steam leaderboard name (Windows / Linux).
  final String? steamLeaderboardName;

  /// Epic Online Services leaderboard name (Windows / macOS).
  final String? epicLeaderboardName;
}
