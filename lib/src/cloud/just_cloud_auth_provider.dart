/// Just Cloud Services' player accounts as the engine's `AuthManager`
/// reaches them.
library;

import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';

import '../auth/auth_provider.dart';
import '../auth/auth_user.dart';
import 'saves_before_sign_out.dart';

/// Signs players in to Just Cloud Services through the engine's
/// `AuthManager`:
///
/// ```dart
/// JustCloud.initialize(DefaultJustCloudOptions.currentPlatform);
/// final auth = JustCloudAuth();
/// final engine = Engine(
///   config: EngineConfig(
///     services: [AuthManager()..registerProvider(JustCloudAuthProvider(auth))],
///   ),
/// );
/// await engine.initialize();
/// final user = await engine.auth.signIn(); // the kept player, or a new anonymous one
/// ```
///
/// Each call goes to [auth]. The manager reports failures as `null`; call
/// [auth] itself for the reason, and for Google, usernames, linking and
/// deleting: its methods throw `PlayersException` with words a game can
/// show.
final class JustCloudAuthProvider implements AuthProvider {
  /// Signs in through [auth], which the game's other Just Cloud Services
  /// classes share.
  JustCloudAuthProvider(this.auth);

  /// The SDK's sign-in this provider calls.
  final JustCloudAuth auth;

  /// On the web, finishes a Google sign-in that left the page for Google's.
  @override
  Future<void> initialize() => auth.initialize();

  /// The player kept on this device, or a new anonymous one.
  @override
  Future<AuthUser?> signIn() async => _user(await auth.signIn());

  /// Saves the player's progress first, when a `JustCloudSync` keeps it
  /// (for up to five seconds: what isn't saved stays on the device for
  /// them), then ends this device's session. Never throws.
  @override
  Future<void> signOut() async {
    await saveBeforeSignOut(auth);
    await auth.signOut();
  }

  @override
  bool get isSignedIn => auth.isSignedIn;

  /// [AuthUser.uid] is the player ID; [AuthUser.displayName] is
  /// `Player.defaultName` ("Player ABC234"), the name leaderboards show
  /// until the player chooses one. Never their username, which is half of
  /// how they sign in: for the name they chose, read `JustCloudNames.name`.
  @override
  AuthUser? get currentUser => switch (auth.player.value) {
    final player? => _user(player),
    null => null,
  };

  /// Lets go of the HTTP client [auth] made.
  @override
  Future<void> dispose() => auth.dispose();

  static AuthUser _user(Player player) => AuthUser(
    uid: player.id,
    displayName: player.defaultName,
    platform: AuthPlatform.none,
  );
}
