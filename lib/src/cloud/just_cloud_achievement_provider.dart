/// Just Cloud Services' achievements as the engine's `AchievementManager`
/// reaches them.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';

import '../achievements/achievements.dart';
import 'just_cloud_economy_bridge.dart';
import 'saves_before_sign_out.dart';

/// Sends the engine's achievements to Just Cloud Services, and brings each
/// player's back when they sign in:
///
/// ```dart
/// final cloud = JustCloudAchievements(auth);
/// final achievements = AchievementManager()
///   ..define(Achievement(id: 'first-win', name: 'First win', description: ''))
///   ..define(
///     Achievement(
///       id: 'collector',
///       name: 'Collector',
///       description: 'Collect 100 coins',
///       type: AchievementType.progress,
///       goal: 100,
///     ),
///   );
/// achievements.registerProvider(
///   JustCloudAchievementProvider(cloud, manager: achievements),
/// );
/// ```
///
/// An achievement's id is the one its developer gave it in the dashboard,
/// where the Achievements service is on. Give the dashboard's the same goal
/// as the engine's: progress is sent as the share of the goal the player
/// has, in the dashboard's steps.
///
/// The cloud keeps each player's progress: it only rises, and an unlock
/// stays. Changes to one achievement are sent at most once [every] (the
/// data API's pace), the latest of them; one that fails because the
/// network or the service is down is tried again a few times. A player's
/// sends still waiting when they sign out through `engine.auth` are sent
/// first. What the provider couldn't send says why in [error].
///
/// With [manager], each player's achievements come from the cloud when
/// they sign in, replacing the device's: another player's on this device
/// are locked again, and an unlock from another device arrives with
/// `AchievementUnlockedEvent`'s `restored: true`. Leave out
/// `JustCloudSync`'s achievements (`keepAchievements: false`) when the
/// cloud keeps them here.
///
/// An achievement may pay a reward from the Economy service as it unlocks.
/// Give the game's [economy] bridge, and its managers show the new balances;
/// [onReward] hears what each unlock paid.
///
/// The cloud checks the number sent, not how the player earned it, as with
/// scores.
final class JustCloudAchievementProvider implements AchievementProvider {
  /// Sends through [achievements]; restores into [manager], when given, at
  /// each sign-in, and refreshes [economy], when given, once a reward is
  /// paid.
  JustCloudAchievementProvider(
    this.achievements, {
    this.manager,
    this.economy,
    this.onReward,
    this.every = const Duration(seconds: 1),
    this.tries = 4,
  });

  /// The SDK's achievements this provider calls.
  final JustCloudAchievements achievements;

  /// The engine's achievements, which each player's come back into when
  /// they sign in.
  final AchievementManager? manager;

  /// The game's wallet, read again when an unlock pays a reward.
  final JustCloudEconomyBridge? economy;

  /// Called once for each reward paid to the signed-in player, to show it.
  final void Function(CloudAchievement achievement, CloudReward reward)?
  onReward;

  /// The least time between two sends for one achievement.
  final Duration every;

  /// How many times a send that failed for the network or a busy service
  /// is tried, all told.
  final int tries;

  /// Why the last send or restore failed: a [PlayersException] (a
  /// `DataException` for the data API), whose words a game can show, or
  /// the network's error. Null once one works.
  ValueListenable<Object?> get error => _error;
  final _error = ValueNotifier<Object?>(null);

  /// The player whose achievements the manager holds, once they've come
  /// from the cloud; null until then, and when no one is signed in.
  ValueListenable<String?> get restoredFor => _restoredFor;
  final _restoredFor = ValueNotifier<String?>(null);

  JustCloudAuth get _auth => achievements.auth;

  /// By achievement: the dashboard's goal, and what the cloud has.
  final _goals = <String, int>{};
  final _known = <String, ({int progress, bool unlocked})>{};

  /// By achievement: what's waiting to be sent, and for whom.
  final _wants = <String, _Want>{};
  final _sending = <String>{};
  final _timers = <String, Timer>{};
  final _sentAt = <String, DateTime>{};
  final _idle = <Completer<void>>[];

  String? _player;
  (String, Future<void>)? _restoring;
  bool _started = false;

  @override
  Future<void> initialize() async {
    if (_started) return;
    _started = true;
    _player = _auth.player.value?.id;
    _auth.player.addListener(_playerChanged);
    sendsBeforeSignOut[_auth] = _beforeSignOut;
    if (_player != null) unawaited(_quietly(restore));
  }

  @override
  Future<void> unlockAchievement(String id) async => _want(id, unlock: true);

  @override
  Future<void> reportProgress(String id, double percentComplete) async =>
      percentComplete >= 100
      ? _want(id, unlock: true)
      : _want(id, percent: percentComplete);

  /// Brings the signed-in player's achievements from the cloud into
  /// [manager], replacing the device's; sends of theirs still waiting are
  /// kept and sent after. Called at each sign-in. Throws
  /// [PlayersException], or the network's error.
  Future<void> restore() {
    final player = _auth.player.value?.id;
    if (player == null) return Future.value();
    if (_restoring case (final p, final running) when p == player) {
      return running;
    }
    final running = _restore(player).whenComplete(() {
      if (_restoring?.$1 == player) _restoring = null;
    });
    _restoring = (player, running);
    return running;
  }

  /// Completes once what's waiting is sent, each at the pace [every]
  /// allows.
  Future<void> flush() {
    if (_wants.isEmpty && _sending.isEmpty && _timers.isEmpty) {
      return Future.value();
    }
    final done = Completer<void>();
    _idle.add(done);
    return done.future;
  }

  /// Stops following sign-ins, drops what's waiting, and lets go of the
  /// HTTP client [achievements] made. There is no built-in screen: draw
  /// what [achievements]' `all` returns.
  @override
  Future<void> dispose() async {
    _started = false;
    _auth.player.removeListener(_playerChanged);
    if (sendsBeforeSignOut[_auth] == _beforeSignOut) {
      sendsBeforeSignOut[_auth] = null;
    }
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _wants.clear();
    _settleIdle();
    await achievements.dispose();
  }

  // ── Following the player ──────────────────────────────────────────────────

  void _playerChanged() {
    final id = _auth.player.value?.id;
    if (id == _player) return;
    _player = id;
    // Another player's sends never go out as this one's.
    _wants.removeWhere((_, want) => want.player != id);
    _known.clear();
    _restoredFor.value = null;
    if (id != null) unawaited(_quietly(restore));
    _settleIdle();
  }

  Future<void> _beforeSignOut() => flush();

  Future<void> _restore(String player) async {
    final list = await achievements.all();
    if (_auth.player.value?.id != player) return;
    for (final a in list.achievements) {
      _goals[a.id] = a.goal;
      _known[a.id] = (progress: a.progress, unlocked: a.unlocked);
    }
    final m = manager;
    if (m != null) {
      final listed = {for (final a in list.achievements) a.id: a};
      for (final engine in m.all) {
        // Theirs, still to be sent: the cloud hasn't got it yet.
        if (_wants[engine.id]?.player == player) continue;
        final cloud = listed[engine.id];
        m.restore(
          engine.id,
          unlocked: cloud?.unlocked ?? false,
          progress: cloud == null ? 0 : engine.goal * cloud.fraction,
        );
      }
      for (final cloud in list.achievements) {
        if (m.getAchievement(cloud.id) == null) {
          m.restore(
            cloud.id,
            unlocked: cloud.unlocked,
            progress: cloud.progress.toDouble(),
          );
        }
      }
    }
    _restoredFor.value = player;
  }

  // ── Sending ───────────────────────────────────────────────────────────────

  void _want(String id, {bool unlock = false, double percent = 0}) {
    final player = _auth.player.value?.id;
    if (player == null || !_started) return;
    final before = _wants[id];
    final want = _Want(
      player,
      unlock: unlock || (before?.unlock ?? false),
      percent: before == null || percent > before.percent
          ? percent
          : before.percent,
    );
    if (_alreadyThere(id, want)) return;
    _wants[id] = want;
    _pump(id);
  }

  /// Whether the cloud has [want] already, as far as this device knows.
  bool _alreadyThere(String id, _Want want) {
    final known = _known[id];
    if (known == null) return false;
    if (known.unlocked) return true;
    return !want.unlock &&
        _goals[id] != null &&
        _steps(id, want) <= known.progress;
  }

  /// [want] in the dashboard's steps: the share of its goal, or of the
  /// engine's achievement's progress where the goal isn't known (a hidden
  /// one).
  int _steps(String id, _Want want) {
    if (_goals[id] case final goal?) {
      return (goal * want.percent / 100).floor().clamp(0, goal);
    }
    final engine = manager?.getAchievement(id);
    return engine == null ? 0 : engine.progress.floor();
  }

  void _pump(String id) {
    if (_sending.contains(id) || _timers.containsKey(id)) return;
    final want = _wants[id];
    if (want == null) return _settleIdle();
    final last = _sentAt[id];
    if (last != null) {
      final wait = every - DateTime.now().difference(last);
      if (wait > Duration.zero) {
        _timers[id] = Timer(wait, () {
          _timers.remove(id);
          _pump(id);
        });
        return;
      }
    }
    _sending.add(id);
    _wants.remove(id);
    unawaited(
      _send(id, want).whenComplete(() {
        _sending.remove(id);
        _pump(id);
        _settleIdle();
      }),
    );
  }

  Future<void> _send(String id, _Want want) async {
    for (var attempt = 1; ; attempt++) {
      if (_auth.player.value?.id != want.player || !_started) return;
      if (_alreadyThere(id, want)) return;
      final steps = _steps(id, want);
      if (!want.unlock && steps == 0) return;
      _sentAt[id] = DateTime.now();
      try {
        final answer = want.unlock
            ? await achievements.unlock(id)
            : await achievements.progress(id, steps);
        _heard(id, want.player, answer.achievement);
        _error.value = null;
        _paid(want.player, answer);
        return;
      } on Object catch (e) {
        final retry = attempt < tries && _passing(e);
        if (!retry) {
          _error.value = e;
          debugPrint('JustCloudAchievementProvider: $id: $e');
          return;
        }
        await Future<void>.delayed(every * attempt);
      }
    }
  }

  /// What the cloud said of [a] for [player]: the manager catches up with
  /// what it has beyond the device, from another device or a goal lowered
  /// to the player's progress.
  void _heard(String id, String player, CloudAchievement a) {
    _goals[id] = a.goal;
    _known[id] = (progress: a.progress, unlocked: a.unlocked);
    final m = manager;
    final engine = m?.getAchievement(id);
    if (m == null || engine == null || engine.isUnlocked) return;
    if (_auth.player.value?.id != player) return;
    final progress = engine.goal * a.fraction;
    if (a.unlocked || progress > engine.progress) {
      m.restore(id, unlocked: a.unlocked, progress: progress);
    }
  }

  /// Shows the reward [answer] paid. One unlocked already, which this device
  /// didn't know, paid its reward then (another device's, or a send whose
  /// answer was lost): the wallet is read for it too.
  void _paid(String player, AchievementProgress answer) {
    if (_auth.player.value?.id != player) return;
    final a = answer.achievement;
    final reward = answer.reward;
    if (reward == null && !(a.unlocked && a.reward != null)) return;
    if (economy case final bridge?) unawaited(_quietly(bridge.refresh));
    if (reward != null) onReward?.call(a, reward);
  }

  /// Whether [e] passes: the network, a busy service, or the pace.
  static bool _passing(Object e) => switch (e) {
    PlayersException(:final status) =>
      status == null || status == 429 || status >= 500,
    _ => true,
  };

  void _settleIdle() {
    if (_wants.isNotEmpty || _sending.isNotEmpty || _timers.isNotEmpty) {
      return;
    }
    for (final done in _idle) {
      if (!done.isCompleted) done.complete();
    }
    _idle.clear();
  }

  Future<void> _quietly(Future<void> Function() job) async {
    try {
      await job();
      _error.value = null;
    } on Object catch (e) {
      _error.value = e;
      debugPrint('JustCloudAchievementProvider: $e');
    }
  }
}

/// What's waiting to be sent for one achievement.
final class _Want {
  _Want(this.player, {required this.unlock, required this.percent});

  /// Whose it is.
  final String player;
  final bool unlock;

  /// 0 to 100.
  final double percent;
}
