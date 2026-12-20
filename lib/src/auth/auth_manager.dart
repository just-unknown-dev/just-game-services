/// The sign-in service.
library;

import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../providers/providers.dart';
import 'auth_events.dart';
import 'auth_provider.dart';
import 'auth_user.dart';

/// Manages platform authentication and exposes the signed-in [AuthUser].
///
/// An [EngineService]: add it to the engine, and it starts and stops with it.
///
/// Typical setup:
/// ```dart
/// final engine = Engine(
///   config: EngineConfig(
///     services: [AuthManager()..registerProvider(MyAuthProvider())],
///   ),
/// );
/// await engine.initialize();
///
/// // Sign in (e.g. at app start):
/// final user = await engine.auth.signIn();
///
/// // Check state at any time:
/// final signedIn = engine.auth.isSignedIn;
/// ```
///
/// What the provider throws is reported, never thrown at the game.
final class AuthManager implements EngineService {
  final _providers = ProviderLifecycle<AuthProvider>(
    NoOpAuthProvider(),
    owner: 'AuthManager',
    initialize: (p) => p.initialize(),
    dispose: (p) => p.dispose(),
  );
  ServiceContext? _context;

  /// Whether it has been started and not stopped.
  bool get isStarted => _context != null;

  // ── Setup ─────────────────────────────────────────────────────────────────

  /// Replaces the current platform provider.
  ///
  /// Before the service starts it is only kept, and initialized when it
  /// does; after, the previous provider is disposed, then this one
  /// initialized, without waiting. Replacements are made one after
  /// another, and [signIn] and [signOut] wait for them. A provider that
  /// throws is reported.
  void registerProvider(AuthProvider provider) => _providers.replace(provider);

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  /// Initializes the provider. Called by the engine.
  @override
  Future<void> start(ServiceContext context) async {
    _context = context;
    await _providers.start();
  }

  /// Disposes the provider. Called by the engine.
  @override
  Future<void> stop() async {
    _context = null;
    await _providers.stop();
  }

  // ── Auth API ──────────────────────────────────────────────────────────────

  /// Signs the player in via the registered provider.
  ///
  /// Returns the [AuthUser] on success, or `null` on failure / no provider.
  /// Fires [AuthSignedInEvent] on the world's event bus when successful.
  Future<AuthUser?> signIn() async {
    await _providers.settled;
    try {
      final user = await _providers.current.signIn();
      if (user != null) {
        if (kDebugMode) {
          debugPrint('AuthManager: signed in (${user.platform.name})');
        }
        _context?.events.fire(AuthSignedInEvent(user: user));
      }
      return user;
    } catch (e) {
      debugPrint('AuthManager: signIn failed ($e)');
      return null;
    }
  }

  /// Signs the current player out. Fires [AuthSignedOutEvent] if signed in.
  Future<void> signOut() async {
    await _providers.settled;
    final provider = _providers.current;
    try {
      if (!provider.isSignedIn) return;
      await provider.signOut();
      _context?.events.fire(AuthSignedOutEvent());
      if (kDebugMode) debugPrint('AuthManager: signed out');
    } catch (e) {
      debugPrint('AuthManager: signOut failed ($e)');
    }
  }

  // ── Query ─────────────────────────────────────────────────────────────────

  /// The currently signed-in player, or `null` when not signed in.
  AuthUser? get currentUser =>
      _read('currentUser', () => _providers.current.currentUser, null);

  /// Whether a player is currently signed in.
  bool get isSignedIn =>
      _read('isSignedIn', () => _providers.current.isSignedIn, false);

  /// What [read] reads from the provider; [fallback], reported, when it
  /// throws.
  static T _read<T>(String what, T Function() read, T fallback) {
    try {
      return read();
    } catch (e) {
      debugPrint('AuthManager: provider $what failed ($e)');
      return fallback;
    }
  }
}
