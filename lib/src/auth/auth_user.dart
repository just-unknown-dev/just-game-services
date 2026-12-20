/// A signed-in player.
library;

/// The platform that authenticated the current user.
enum AuthPlatform {
  /// Google Play Games.
  playGames,

  /// Apple Game Center.
  gameCenter,

  /// Epic Online Services.
  epicGames,

  /// Steam.
  steam,

  /// None: a provider of the game's own, or no platform.
  none,
}

/// A signed-in player returned by an `AuthProvider`.
final class AuthUser {
  /// The player [uid], called [displayName] on [platform].
  const AuthUser({
    required this.uid,
    required this.displayName,
    required this.platform,
    this.avatarUrl,
  });

  /// Platform-provided player ID (unique per platform).
  final String uid;

  /// Player's display name on the platform. Personal data: the services
  /// never log it.
  final String displayName;

  /// Platform that authenticated this user.
  final AuthPlatform platform;

  /// Optional URL to the player's avatar image.
  final String? avatarUrl;
}
