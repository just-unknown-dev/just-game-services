/// The leaderboards service.
library;

import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../providers/providers.dart';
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
///
/// What the provider throws is reported, never thrown at the game.
final class LeaderboardManager implements EngineService {
  final Map<String, LeaderboardDefinition> _leaderboards = {};
  final _providers = ProviderLifecycle<LeaderboardProvider>(
    NoOpLeaderboardProvider(),
    owner: 'LeaderboardManager',
    initialize: (p) => p.initialize(),
    dispose: (p) => p.dispose(),
  );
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
  /// initialized, without waiting. Replacements are made one after
  /// another, and the calls below wait for them. A provider that throws
  /// is reported.
  void registerProvider(LeaderboardProvider provider) =>
      _providers.replace(provider);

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

  // ── Leaderboard API ───────────────────────────────────────────────────────

  /// Submits [score] to the leaderboard identified by [leaderboardId].
  ///
  /// No-op if [leaderboardId] has not been defined via [define].
  /// Fires [LeaderboardScoreSubmittedEvent] on success.
  Future<void> submitScore(String leaderboardId, int score) async {
    final def = _definition(leaderboardId);
    if (def == null) return;
    await _providers.settled;
    try {
      await _providers.current.submitScore(def, score);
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
    await _providers.settled;
    try {
      return await _providers.current.getTopScores(def, limit: limit);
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
    await _providers.settled;
    try {
      await _providers.current.showLeaderboard(def);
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
