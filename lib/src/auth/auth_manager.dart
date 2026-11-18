/// The sign-in service.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';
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
class AuthManager implements EngineService {
  AuthProvider _provider = NoOpAuthProvider();
  ServiceContext? _context;

  /// Whether it has been started and not stopped.
  bool get isStarted => _context != null;

  // ── Setup ─────────────────────────────────────────────────────────────────

  /// Replaces the current platform provider.
  ///
  /// Before the service starts it is only kept, and initialized when it
  /// does; after, the previous provider is disposed, then this one
  /// initialized, without waiting. A provider that throws is reported.
  void registerProvider(AuthProvider provider) {
    final previous = _provider;
    _provider = provider;
    if (!isStarted) return;
    unawaited(() async {
      await _guarded('dispose', previous.dispose);
      await _guarded('init', provider.initialize);
    }());
  }

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  /// Initializes the provider. Called by the engine.
  @override
  Future<void> start(ServiceContext context) async {
    _context = context;
    await _guarded('init', _provider.initialize);
  }

  /// Disposes the provider. Called by the engine.
  @override
  Future<void> stop() async {
    _context = null;
    await _guarded('dispose', _provider.dispose);
  }

  /// Runs [call] on the provider; what it throws is reported, never thrown.
  Future<void> _guarded(String what, Future<void> Function() call) async {
    try {
      await call();
    } catch (e) {
      debugPrint('AuthManager: provider $what failed ($e)');
    }
  }

  // ── Auth API ──────────────────────────────────────────────────────────────

  /// Signs the player in via the registered provider.
  ///
  /// Returns the [AuthUser] on success, or `null` on failure / no provider.
  /// Fires [AuthSignedInEvent] on the world's event bus when successful.
  Future<AuthUser?> signIn() async {
    try {
      final user = await _provider.signIn();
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
    if (!_provider.isSignedIn) return;
    try {
      await _provider.signOut();
      _context?.events.fire(AuthSignedOutEvent());
      if (kDebugMode) debugPrint('AuthManager: signed out');
    } catch (e) {
      debugPrint('AuthManager: signOut failed ($e)');
    }
  }

  // ── Query ─────────────────────────────────────────────────────────────────

  /// The currently signed-in player, or `null` when not signed in.
  AuthUser? get currentUser => _provider.currentUser;

  /// Whether a player is currently signed in.
  bool get isSignedIn => _provider.isSignedIn;
}
