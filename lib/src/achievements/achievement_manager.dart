/// The achievements service.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../storage/service_store.dart';
import '../storage/storage.dart';
import 'achievement.dart';
import 'achievement_events.dart';
import 'achievement_provider.dart';

typedef _Saved = ({bool unlocked, double progress});

/// Keeps a game's achievements and the player's progress on them, saves it,
/// and tells a platform [AchievementProvider] what changes.
///
/// An [EngineService]: add it to the engine, and it starts and stops with it.
///
/// ```dart
/// final engine = Engine(
///   config: EngineConfig(
///     services: [
///       AchievementManager()
///         ..define(Achievement(
///           id: 'first_win',
///           name: 'First Win',
///           description: 'Complete level 1.',
///         ))
///         ..registerProvider(MyPlayGamesProvider()),
///     ],
///   ),
/// );
/// await engine.initialize();
///
/// // During gameplay:
/// engine.achievements.unlock('first_win');
/// engine.achievements.incrementProgress('total_coins', 5);
/// ```
///
/// Starting it reads what was saved for every achievement, defined yet or
/// not, so one defined later gets its saved progress at once. Progress made
/// before that is kept, not overwritten: an unlock stays unlocked, progress
/// added counts on top of what was saved, and [setProgress] replaces it.
/// Changes are written to [storage] a moment later, together; [flush]
/// writes them at once.
class AchievementManager implements EngineService {
  /// Saves to [storage] — the `jge_engine` database on disk by default.
  AchievementManager({
    ServiceStorage storage = const ServiceStorage.persistent(),
  }) {
    _store = ServiceStore(storage, owner: 'AchievementManager', save: _save);
  }

  static const String _kTable = 'jge_achievements';

  final Map<String, Achievement> _achievements = {};

  /// What was saved for achievements not defined yet, by id.
  final Map<String, _Saved> _savedUndefined = {};

  /// Whether what was saved has been read, or there is nothing to read.
  bool _loaded = false;

  /// The achievements changed before what was saved was read, and of them
  /// those whose progress was set outright.
  final Set<String> _changedEarly = {};
  final Set<String> _setEarly = {};

  AchievementProvider _provider = NoOpAchievementProvider();

  /// Whether [start] has initialized a provider: from then on, one
  /// registered replaces it at once.
  bool _providerStarted = false;

  /// Whether [_provider] is initialized. Until it is, the achievements it
  /// would be told about wait in [_toReport].
  bool _providerReady = false;
  final Set<String> _toReport = {};

  late final ServiceStore _store;
  ServiceContext? _context;

  /// Where it saves.
  ServiceStorage get storage => _store.storage;

  /// Whether it has been started and not stopped.
  bool get isStarted => _context != null;

  // ── Setup ─────────────────────────────────────────────────────────────────

  /// Registers an achievement definition.
  ///
  /// Before the service starts it is only kept, and its saved progress is
  /// read into it when it does; after, the saved progress is applied at
  /// once. One that replaces an achievement of the same id takes over its
  /// progress.
  void define(Achievement achievement) {
    final id = achievement.id;
    final previous = _achievements[id];
    _achievements[id] = achievement;
    if (previous != null) {
      _apply(achievement, previous.isUnlocked, previous.progress);
    } else if (_loaded) {
      final saved = _savedUndefined.remove(id);
      if (saved != null) _apply(achievement, saved.unlocked, saved.progress);
    }
  }

  /// Replaces the current platform provider.
  ///
  /// Before the service starts it is only kept, and initialized when it
  /// does; after, the previous provider is disposed, then this one
  /// initialized, without waiting. A provider that throws is reported.
  ///
  /// A provider is told about achievements only once it is initialized;
  /// what changes before then is told to it right after.
  void registerProvider(AchievementProvider provider) {
    final previous = _provider;
    _provider = provider;
    if (!_providerStarted) return;
    _providerReady = false;
    unawaited(() async {
      await _guarded('dispose', previous.dispose);
      await _guarded('init', provider.initialize);
      if (identical(provider, _provider) && _providerStarted) _ready();
    }());
  }

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  /// Opens its storage, reads what was saved, and initializes the provider.
  /// Called by the engine. A storage or provider that fails is reported,
  /// and the service carries on in memory.
  @override
  Future<void> start(ServiceContext context) async {
    _context = context;
    await _load(context);
    var provider = _provider;
    await _guarded('init', provider.initialize);
    // Replaced while it initialized: the latest is the one to start.
    while (!identical(provider, _provider)) {
      await _guarded('dispose', provider.dispose);
      provider = _provider;
      await _guarded('init', provider.initialize);
    }
    _providerStarted = true;
    _ready();
  }

  /// Disposes the provider, writes what changed and lets go of its storage.
  /// Called by the engine.
  @override
  Future<void> stop() async {
    _context = null;
    _providerStarted = false;
    _providerReady = false;
    await _guarded('dispose', _provider.dispose);
    await _store.close();
  }

  /// Writes the changes not yet saved now, and completes once they are.
  Future<void> flush() => _store.flush();

  // ── Progress API ──────────────────────────────────────────────────────────

  /// Unlocks an achievement. No-op if already unlocked or not defined.
  void unlock(String id) {
    final a = _achievements[id];
    if (a == null || a.isUnlocked) return;
    a.isUnlockedInternal = true;
    _notifyUnlocked(a);
    _changed(a);
  }

  /// Adds [amount] to a progress achievement's counter.
  ///
  /// When the counter reaches [Achievement.goal] the achievement is
  /// unlocked. No-op if already unlocked, not defined or not a progress
  /// achievement; an [amount] that is not finite is reported and ignored.
  void incrementProgress(String id, double amount) {
    if (!amount.isFinite) return _ignore(id, amount);
    final a = _progressAchievement(id);
    if (a != null) _advance(a, a.progress + amount);
  }

  /// Sets the absolute progress value for a progress achievement.
  ///
  /// Useful when syncing from an external source. No-op if already
  /// unlocked, not defined or not a progress achievement; a [value] that is
  /// not finite is reported and ignored.
  void setProgress(String id, double value) {
    if (!value.isFinite) return _ignore(id, value);
    final a = _progressAchievement(id);
    if (a != null) _advance(a, value, outright: true);
  }

  // ── Query ─────────────────────────────────────────────────────────────────

  /// The achievement [id], or null when none is defined.
  Achievement? getAchievement(String id) => _achievements[id];

  /// Every defined achievement, in the order they were defined.
  List<Achievement> get all => _achievements.values.toList();

  /// The defined achievements the player has unlocked.
  List<Achievement> get unlocked =>
      _achievements.values.where((a) => a.isUnlocked).toList();

  // ── Changes ───────────────────────────────────────────────────────────────

  Achievement? _progressAchievement(String id) {
    final a = _achievements[id];
    if (a == null || a.isUnlocked) return null;
    return a.type == AchievementType.progress ? a : null;
  }

  void _advance(Achievement a, double progress, {bool outright = false}) {
    a.progressInternal = progress.clamp(0.0, a.goal);
    _notifyProgress(a);
    if (a.progress >= a.goal) {
      a.isUnlockedInternal = true;
      _notifyUnlocked(a);
    }
    _changed(a, outright: outright);
  }

  void _changed(Achievement a, {bool outright = false}) {
    if (_loaded) {
      _store.markChanged(a.id);
      return;
    }
    _changedEarly.add(a.id);
    if (outright) _setEarly.add(a.id);
  }

  static void _apply(Achievement a, bool unlocked, double progress) {
    a.isUnlockedInternal = unlocked;
    a.progressInternal = progress.clamp(0.0, a.goal);
  }

  void _ignore(String id, double value) => debugPrint(
    'AchievementManager: ignored progress $value for $id (not finite)',
  );

  void _notifyUnlocked(Achievement a) {
    if (kDebugMode) debugPrint('AchievementManager: unlocked ${a.id}');
    _reportUnlock(a);
    _context?.events.fire(AchievementUnlockedEvent(id: a.id, name: a.name));
  }

  void _notifyProgress(Achievement a) {
    _reportProgress(a);
    _context?.events.fire(
      AchievementProgressUpdatedEvent(
        id: a.id,
        percentComplete: a.percentComplete,
      ),
    );
  }

  void _reportUnlock(Achievement a) {
    if (!_providerReady) {
      _toReport.add(a.id);
      return;
    }
    final id = a.id;
    unawaited(_guarded('unlock', () => _provider.unlockAchievement(id)));
  }

  void _reportProgress(Achievement a) {
    if (!_providerReady) {
      _toReport.add(a.id);
      return;
    }
    final (id, percent) = (a.id, a.percentComplete);
    unawaited(
      _guarded('progress', () => _provider.reportProgress(id, percent)),
    );
  }

  /// The provider is initialized: tells it what changed before.
  void _ready() {
    _providerReady = true;
    final ids = List.of(_toReport);
    _toReport.clear();
    for (final id in ids) {
      final a = _achievements[id];
      if (a == null) continue;
      if (a.type == AchievementType.progress) _reportProgress(a);
      if (a.isUnlocked) _reportUnlock(a);
    }
  }

  /// Runs [call] on the provider; what it throws is reported, never thrown.
  Future<void> _guarded(String what, Future<void> Function() call) async {
    try {
      await call();
    } catch (e) {
      debugPrint('AchievementManager: provider $what failed ($e)');
    }
  }

  // ── Persistence ───────────────────────────────────────────────────────────

  /// Reads what was saved and merges it with what changed before. A storage
  /// that cannot be read is let go, so this session cannot write over it.
  Future<void> _load(ServiceContext context) async {
    try {
      if (!await _store.open(context)) return;
      await _store.execute(
        'CREATE TABLE IF NOT EXISTS $_kTable '
        '(id TEXT PRIMARY KEY NOT NULL, '
        'unlocked INTEGER NOT NULL DEFAULT 0, '
        'progress REAL NOT NULL DEFAULT 0.0)',
      );
      _merge(await _store.query('SELECT id, unlocked, progress FROM $_kTable'));
    } catch (e) {
      debugPrint(
        'AchievementManager: load failed, nothing is saved this session ($e)',
      );
      await _store.abandon();
    } finally {
      _loaded = true;
      _changedEarly.clear();
      _setEarly.clear();
    }
  }

  /// Applies what was saved. An achievement changed before keeps that: an
  /// unlock stays, progress added counts on top of the saved, progress set
  /// replaces it; and it is saved again.
  void _merge(List<Map<String, dynamic>> rows) {
    final saved = <String, _Saved>{
      for (final row in rows)
        if (row['id'] case final String id)
          id: (
            unlocked: _number(row['unlocked']) != 0,
            progress: _number(row['progress']).toDouble(),
          ),
    };
    for (final a in _achievements.values) {
      final s = saved.remove(a.id);
      if (!_changedEarly.contains(a.id)) {
        if (s != null) _apply(a, s.unlocked, s.progress);
        continue;
      }
      if (s != null) {
        // Unlocked in an earlier session: nothing to tell the provider.
        if (s.unlocked) _toReport.remove(a.id);
        final progress = _setEarly.contains(a.id)
            ? a.progress
            : s.progress + a.progress;
        _apply(a, s.unlocked || a.isUnlocked, progress);
        if (!a.isUnlocked &&
            a.type == AchievementType.progress &&
            a.progress >= a.goal) {
          a.isUnlockedInternal = true;
          _notifyUnlocked(a);
        }
        if (s.unlocked == a.isUnlocked && s.progress == a.progress) continue;
      }
      _store.markChanged(a.id);
    }
    _savedUndefined.addAll(saved);
  }

  static num _number(Object? value) =>
      value is num && value.isFinite ? value : 0;

  Future<void> _save(String id) async {
    final a = _achievements[id];
    if (a == null) return;
    final key = ServiceStore.quote(id);
    final unlocked = a.isUnlocked ? 1 : 0;
    final progress = a.progress;
    final updated = await _store.execute(
      'UPDATE $_kTable SET unlocked = $unlocked, progress = $progress '
      'WHERE id = $key',
    );
    if (updated == 0) {
      await _store.execute(
        'INSERT INTO $_kTable (id, unlocked, progress) '
        'VALUES ($key, $unlocked, $progress)',
      );
    }
  }
}
