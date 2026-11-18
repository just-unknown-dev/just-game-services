/// The leaderboards service.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

import 'leaderboard_definition.dart';
import 'leaderboard_entry.dart';
import 'leaderboard_events.dart';
import 'leaderboard_provider.dart';

/// Manages leaderboard definitions, submission, and platform delegation.
///
/// An [EngineService]: add it to the engine, and it starts and stops with it.
///
/// Typical setup:
/// ```dart
/// final engine = Engine(
///   config: EngineConfig(
///     services: [
///       LeaderboardManager()
///         ..define(const LeaderboardDefinition(
///           id: 'high_score',
///           androidLeaderboardId: 'CgkI_your_android_id',
///           iosLeaderboardId: 'your_ios_id',
///         ))
///         ..registerProvider(MyLeaderboardProvider()),
///     ],
///   ),
/// );
/// await engine.initialize();
///
/// // Submit a score during gameplay:
/// engine.leaderboard.submitScore('high_score', playerScore);
///
/// // Open the platform native leaderboard UI:
/// engine.leaderboard.showLeaderboard('high_score');
/// ```
class LeaderboardManager implements EngineService {
  final Map<String, LeaderboardDefinition> _leaderboards = {};
  LeaderboardProvider _provider = NoOpLeaderboardProvider();
  ServiceContext? _context;

  /// Whether it has been started and not stopped.
  bool get isStarted => _context != null;

  // ── Setup ─────────────────────────────────────────────────────────────────

  /// Registers a leaderboard definition.
  ///
  /// Call before gameplay begins so the manager knows the platform-specific
  /// IDs to use when submitting or displaying the leaderboard.
  void define(LeaderboardDefinition leaderboard) {
    _leaderboards[leaderboard.id] = leaderboard;
  }

  /// Replaces the current platform provider.
  ///
  /// Before the service starts it is only kept, and initialized when it
  /// does; after, the previous provider is disposed, then this one
  /// initialized, without waiting. A provider that throws is reported.
  void registerProvider(LeaderboardProvider provider) {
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
      debugPrint('LeaderboardManager: provider $what failed ($e)');
    }
  }

  // ── Leaderboard API ───────────────────────────────────────────────────────

  /// Submits [score] to the leaderboard identified by [leaderboardId].
  ///
  /// No-op if [leaderboardId] has not been defined via [define].
  /// Fires [LeaderboardScoreSubmittedEvent] on success.
  Future<void> submitScore(String leaderboardId, int score) async {
    final def = _definition(leaderboardId);
    if (def == null) return;
    try {
      await _provider.submitScore(def, score);
      if (kDebugMode) {
        debugPrint(
          'LeaderboardManager: submitted score $score to "$leaderboardId"',
        );
      }
      _context?.events.fire(
        LeaderboardScoreSubmittedEvent(
          leaderboardId: leaderboardId,
          score: score,
        ),
      );
    } catch (e) {
      debugPrint(
        'LeaderboardManager: submitScore "$leaderboardId" failed ($e)',
      );
    }
  }

  /// Returns the top [limit] entries for [leaderboardId].
  ///
  /// Returns an empty list if [leaderboardId] is not defined or the provider
  /// does not support programmatic reads.
  Future<List<LeaderboardEntry>> getTopScores(
    String leaderboardId, {
    int limit = 10,
  }) async {
    final def = _definition(leaderboardId);
    if (def == null) return [];
    try {
      return await _provider.getTopScores(def, limit: limit);
    } catch (e) {
      debugPrint(
        'LeaderboardManager: getTopScores "$leaderboardId" failed ($e)',
      );
      return [];
    }
  }

  /// Opens the platform's native leaderboard UI for [leaderboardId].
  ///
  /// No-op if [leaderboardId] has not been defined via [define].
  Future<void> showLeaderboard(String leaderboardId) async {
    final def = _definition(leaderboardId);
    if (def == null) return;
    try {
      await _provider.showLeaderboard(def);
    } catch (e) {
      debugPrint(
        'LeaderboardManager: showLeaderboard "$leaderboardId" failed ($e)',
      );
    }
  }

  LeaderboardDefinition? _definition(String leaderboardId) {
    final def = _leaderboards[leaderboardId];
    if (def == null) {
      debugPrint('LeaderboardManager: unknown leaderboard "$leaderboardId"');
    }
    return def;
  }

  // ── Query ─────────────────────────────────────────────────────────────────

  /// Returns the [LeaderboardDefinition] for [id], or `null` if not defined.
  LeaderboardDefinition? getDefinition(String id) => _leaderboards[id];

  /// All registered leaderboard definitions.
  List<LeaderboardDefinition> get all => _leaderboards.values.toList();
}
