/// The achievements service.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../providers/providers.dart';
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
final class AchievementManager implements EngineService {
  /// Saves to [storage] — the `jge_engine` database on disk by default.
  AchievementManager({
    ServiceStorage storage = const ServiceStorage.persistent(),
  }) {
    _store = ServiceStore(storage, owner: _owner, save: _save);
    _providers = ProviderLifecycle(
      NoOpAchievementProvider(),
      owner: _owner,
      initialize: (p) => p.initialize(),
      dispose: (p) => p.dispose(),
      onReady: _ready,
    );
  }

  static const String _owner = 'AchievementManager';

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

  /// The achievements restored before what was saved was read: they keep
  /// what they were given.
  final Set<String> _restoredEarly = {};

  /// The progress when it last stopped: progress added while it is stopped
  /// counts on top of what is saved when it starts again.
  Map<String, double> _atStop = const {};

  /// The platform provider. Until it is ready, the achievements it would
  /// be told about wait in [_toReport].
  late final ProviderLifecycle<AchievementProvider> _providers;
  final Set<String> _toReport = {};

  late final ServiceStore _store;
  ServiceContext? _context;

  /// Where it saves.
  ServiceStorage get storage => _store.storage;

  /// Whether it has been started and not stopped.
  bool get isStarted => _context != null;

  /// Whether it has started and read what was saved. For `JustCloudSync`.
  @internal
  bool get isLoaded => _context != null && _loaded;

  /// Whether a database is open for it to save to: false for
  /// [ServiceStorage.none], or one that couldn't be read. For
  /// `JustCloudSync`.
  @internal
  bool get isSaving => _store.isOpen;

  /// What was saved for achievements not defined yet, by id. For
  /// `JustCloudSync`.
  @internal
  Map<String, ({bool unlocked, double progress})> get savedUndefined =>
      Map.unmodifiable(_savedUndefined);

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
  /// initialized, without waiting. Replacements are made one after
  /// another: a provider is disposed only once its initialize has
  /// finished, and one replaced before its turn is never initialized. A
  /// provider that throws is reported.
  ///
  /// A provider is told about achievements only once it is initialized;
  /// what changes before then is told to it right after.
  void registerProvider(AchievementProvider provider) =>
      _providers.replace(provider);

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  /// Opens its storage, reads what was saved, and initializes the provider.
  /// Called by the engine. A storage or provider that fails is reported,
  /// and the service carries on in memory.
  @override
  Future<void> start(ServiceContext context) async {
    _context = context;
    await _load(context);
    await _providers.start();
  }

  /// Disposes the provider, writes what changed and lets go of its storage.
  /// Called by the engine.
  ///
  /// Started again, it reads what was saved again, and keeps what changed
  /// meanwhile.
  @override
  Future<void> stop() async {
    _context = null;
    _loaded = false;
    _atStop = {for (final a in _achievements.values) a.id: a.progress};
    await _providers.stop();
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

  /// Sets an achievement to a state kept elsewhere, such as a cloud save:
  /// unlocked or not, and its [progress]. Unlike [unlock] and [setProgress]
  /// it may lock an achievement again, and lower its progress, so a player
  /// signing in on another's device gets their own achievements.
  ///
  /// The events it fires say `restored: true`, so a game can leave out the
  /// toast; an unlock is still told to the platform provider, which keeps
  /// its own. A progress achievement whose [progress] reaches its goal is
  /// unlocked. One not defined yet gets this state when it is; a [progress]
  /// that is not finite is reported and ignored.
  void restore(String id, {required bool unlocked, required double progress}) {
    if (!progress.isFinite) return _ignore(id, progress);
    final a = _achievements[id];
    if (!_loaded) _restoredEarly.add(id);
    if (a == null) {
      _savedUndefined[id] = (unlocked: unlocked, progress: progress);
      if (_loaded) _store.markChanged(id);
      return;
    }
    final (wasUnlocked, before) = (a.isUnlocked, a.progress);
    _apply(a, unlocked, a.type == AchievementType.progress ? progress : 0.0);
    if (a.type == AchievementType.progress && a.progress >= a.goal) {
      a.isUnlockedInternal = true;
    }
    if (a.isUnlocked == wasUnlocked && a.progress == before) return;
    if (a.type == AchievementType.progress && a.progress != before) {
      _notifyProgress(a, restored: true);
    }
    if (a.isUnlocked && !wasUnlocked) _notifyUnlocked(a, restored: true);
    _changed(a, outright: true);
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

  void _notifyUnlocked(Achievement a, {bool restored = false}) {
    if (kDebugMode) {
      debugPrint(
        'AchievementManager: ${restored ? 'restored' : 'unlocked'} ${a.id}',
      );
    }
    _reportUnlock(a);
    _context?.events.fire(
      AchievementUnlockedEvent(id: a.id, name: a.name, restored: restored),
    );
  }

  void _notifyProgress(Achievement a, {bool restored = false}) {
    _reportProgress(a);
    _context?.events.fire(
      AchievementProgressUpdatedEvent(
        id: a.id,
        percentComplete: a.percentComplete,
        restored: restored,
      ),
    );
  }

  void _reportUnlock(Achievement a) {
    if (!_providers.isReady) {
      _toReport.add(a.id);
      return;
    }
    final (id, provider) = (a.id, _providers.current);
    unawaited(
      _providers.guarded('unlock', () => provider.unlockAchievement(id)),
    );
  }

  void _reportProgress(Achievement a) {
    if (!_providers.isReady) {
      _toReport.add(a.id);
      return;
    }
    final (id, percent) = (a.id, a.percentComplete);
    final provider = _providers.current;
    unawaited(
      _providers.guarded(
        'progress',
        () => provider.reportProgress(id, percent),
      ),
    );
  }

  /// The provider is initialized: tells it what changed before.
  void _ready() {
    final ids = List.of(_toReport);
    _toReport.clear();
    for (final id in ids) {
      final a = _achievements[id];
      if (a == null) continue;
      if (a.type == AchievementType.progress) _reportProgress(a);
      if (a.isUnlocked) _reportUnlock(a);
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
      _restoredEarly.clear();
      _atStop = const {};
    }
  }

  /// Applies what was saved. An achievement changed before keeps that: an
  /// unlock stays, progress added counts on top of the saved, progress set
  /// replaces it; and it is saved again. The game, told of that progress
  /// as it was made, is told what it comes to.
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
      if (_restoredEarly.contains(a.id)) {
        if (s?.unlocked != a.isUnlocked || s?.progress != a.progress) {
          _store.markChanged(a.id);
        }
        continue;
      }
      if (!_changedEarly.contains(a.id)) {
        if (s != null) _apply(a, s.unlocked, s.progress);
        continue;
      }
      if (s != null) {
        // Unlocked in an earlier session: nothing to tell the provider.
        if (s.unlocked) _toReport.remove(a.id);
        final before = a.progress;
        final progress = _setEarly.contains(a.id)
            ? a.progress
            : s.progress + a.progress - (_atStop[a.id] ?? 0);
        _apply(a, s.unlocked || a.isUnlocked, progress);
        if (!a.isUnlocked && a.type == AchievementType.progress) {
          if (a.progress != before) _notifyProgress(a);
          if (a.progress >= a.goal) {
            a.isUnlockedInternal = true;
            _notifyUnlocked(a);
          }
        }
        if (s.unlocked == a.isUnlocked && s.progress == a.progress) continue;
      }
      _store.markChanged(a.id);
    }
    // One restored before, and not defined yet, keeps what it was given.
    for (final MapEntry(:key, :value) in saved.entries) {
      if (!_restoredEarly.contains(key)) _savedUndefined[key] = value;
    }
    for (final id in _restoredEarly) {
      if (!_achievements.containsKey(id)) _store.markChanged(id);
    }
  }

  static num _number(Object? value) =>
      value is num && value.isFinite ? value : 0;

  Future<void> _save(String id) async {
    final a = _achievements[id];
    // One not defined yet is saved as it was restored.
    final s = a == null
        ? _savedUndefined[id]
        : (unlocked: a.isUnlocked, progress: a.progress);
    if (s == null) return;
    final unlocked = s.unlocked ? 1 : 0;
    final progress = s.progress;
    final updated = await _store.execute(
      'UPDATE $_kTable SET unlocked = ?, progress = ? WHERE id = ?',
      [unlocked, progress, id],
    );
    if (updated == 0) {
      await _store.execute(
        'INSERT INTO $_kTable (id, unlocked, progress) VALUES (?, ?, ?)',
        [id, unlocked, progress],
      );
    }
  }
}
