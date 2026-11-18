/// How achievements reach a platform.
library;

/// A platform's achievements (Play Games, Game Center, Steam, …), as
/// `AchievementManager` reaches them.
///
/// Implement it in the package that talks to the platform, and pass an
/// instance to `AchievementManager.registerProvider`. The manager calls
/// [unlockAchievement] and [reportProgress] as achievements change, and
/// reports, never throws, what they throw.
abstract class AchievementProvider {
  /// Connects to the platform: when the manager starts, or at once when it
  /// is registered on a started one.
  Future<void> initialize();

  /// Called the first time an achievement is unlocked.
  Future<void> unlockAchievement(String id);

  /// Called whenever a progress achievement advances. [percentComplete] is
  /// from 0 to 100.
  Future<void> reportProgress(String id, double percentComplete);

  /// Lets go of the platform: when the manager stops, or when another
  /// provider replaces this one.
  Future<void> dispose();
}

/// The default provider: no platform. Achievements are still kept and
/// saved on the device.
///
/// Used until a platform provider is registered, and where there is none
/// (desktop, tests, the web).
class NoOpAchievementProvider implements AchievementProvider {
  @override
  Future<void> initialize() async {}

  @override
  Future<void> unlockAchievement(String id) async {}

  @override
  Future<void> reportProgress(String id, double percentComplete) async {}

  @override
  Future<void> dispose() async {}
}
