/// How sign-in reaches a platform.
library;

import 'auth_user.dart';

/// A platform's sign-in (Play Games, Game Center, Steam, Epic Games, …), as
/// `AuthManager` reaches it.
///
/// Implement it in the package that talks to the platform, and pass an
/// instance to `AuthManager.registerProvider`. The manager reports, never
/// throws, what its methods throw.
abstract class AuthProvider {
  /// Connects to the platform: when the manager starts, or at once when it
  /// is registered on a started one.
  Future<void> initialize();

  /// Signs the player in and returns their [AuthUser], or `null` on failure.
  Future<AuthUser?> signIn();

  /// Signs the current player out.
  Future<void> signOut();

  /// Whether a player is currently signed in.
  bool get isSignedIn;

  /// The currently signed-in player, or `null` when not signed in.
  AuthUser? get currentUser;

  /// Lets go of the platform: when the manager stops, or when another
  /// provider replaces this one.
  Future<void> dispose();
}

/// The default provider: no platform, and never signed in.
///
/// Used until a platform provider is registered, and where there is none
/// (the web, desktops without one, tests).
class NoOpAuthProvider implements AuthProvider {
  @override
  Future<void> initialize() async {}

  @override
  Future<AuthUser?> signIn() async => null;

  @override
  Future<void> signOut() async {}

  @override
  bool get isSignedIn => false;

  @override
  AuthUser? get currentUser => null;

  @override
  Future<void> dispose() async {}
}
