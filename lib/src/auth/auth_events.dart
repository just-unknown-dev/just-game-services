/// What sign-in tells the game.
library;

import 'package:just_game_engine/just_game_engine.dart';
import 'auth_user.dart';

/// Fired when a player successfully signs in via any `AuthProvider`.
class AuthSignedInEvent extends GameEvent {
  /// The event for [user], who signed in.
  AuthSignedInEvent({required this.user});

  /// The player who signed in.
  final AuthUser user;
}

/// Fired when the current player signs out.
class AuthSignedOutEvent extends GameEvent {
  /// The event.
  AuthSignedOutEvent();
}
