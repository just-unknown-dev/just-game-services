/// Keeping the engine's achievements, currency and inventory in the cloud
/// (docs/design/cloud-data-leaderboards.md in just_cloud_services,
/// "Keeping the engine's services").
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../achievements/achievements.dart';
import '../currency/currency.dart';
import '../inventory/inventory.dart';
import '../storage/service_store.dart';
import '../storage/storage.dart';
import 'saves_before_sign_out.dart';

/// An achievement's state: unlocked or not, and its progress.
typedef AchievementState = ({bool unlocked, double progress});

const AchievementState _locked = (unlocked: false, progress: 0.0);

/// The largest balance or quantity the engine keeps.
const _maxCount = 2147483647;

/// The engine's achievements, currency and inventory, as the cloud keeps
/// them. Locked achievements with no progress, and zeros, are left out.
@immutable
final class ServicesState {
  /// The given [achievements], [currency] and [inventory], without what the
  /// cloud leaves out; balances and quantities kept from 0 to the engine's
  /// largest.
  ServicesState({
    Map<String, AchievementState> achievements = const {},
    Map<String, int> currency = const {},
    Map<String, int> inventory = const {},
  }) : achievements = Map.unmodifiable({
         for (final MapEntry(:key, :value) in achievements.entries)
           if (value.progress.isFinite && value != _locked) key: value,
       }),
       currency = _counts(currency),
       inventory = _counts(inventory);

  /// [json] as [toJson] made it; what it can't read is left out.
  factory ServicesState.fromJson(Object? json) {
    final map = json is Map ? json : const {};
    Map<String, int> counts(Object? section) => {
      if (section is Map)
        for (final MapEntry(:key, :value) in section.entries)
          if (value is num && value.isFinite) '$key': value.toInt(),
    };
    final achievements = map['achievements'];
    return ServicesState(
      achievements: {
        if (achievements is Map)
          for (final MapEntry(:key, :value) in achievements.entries)
            if (value is Map)
              '$key': (
                unlocked: value['unlocked'] == true,
                progress: value['progress'] is num
                    ? (value['progress'] as num).toDouble()
                    : 0.0,
              ),
      },
      currency: counts(map['currency']),
      inventory: counts(map['inventory']),
    );
  }

  /// Nothing yet.
  static final empty = ServicesState();

  /// Unlocked or in progress, by achievement.
  final Map<String, AchievementState> achievements;

  /// Balances, by currency.
  final Map<String, int> currency;

  /// Quantities, by item.
  final Map<String, int> inventory;

  /// As the cloud keeps it, under the player's [JustCloudSync.key].
  Map<String, Object?> toJson() => {
    'v': 1,
    'achievements': {
      for (final MapEntry(:key, :value) in achievements.entries)
        key: {'unlocked': value.unlocked, 'progress': value.progress},
    },
    'currency': currency,
    'inventory': inventory,
  };

  /// Saving merges three copies: the [cloud]'s, the device's ([local]) and
  /// the device's [base], the copy it last loaded or saved. Balances and
  /// quantities are the cloud's plus what the device gained or spent since
  /// its base, so two devices that each earned 10 coins end with both. An
  /// achievement unlocked on either stays unlocked, and its progress is the
  /// higher of the two.
  static ServicesState merge(
    ServicesState cloud,
    ServicesState local,
    ServicesState base,
  ) {
    Map<String, int> counts(
      Map<String, int> cloud,
      Map<String, int> local,
      Map<String, int> base,
    ) => {
      for (final id in {...cloud.keys, ...local.keys, ...base.keys})
        id: ((cloud[id] ?? 0) + (local[id] ?? 0) - (base[id] ?? 0)).clamp(
          0,
          _maxCount,
        ),
    };
    return ServicesState(
      achievements: {
        for (final id in {
          ...cloud.achievements.keys,
          ...local.achievements.keys,
        })
          id: (
            unlocked:
                (cloud.achievements[id] ?? _locked).unlocked ||
                (local.achievements[id] ?? _locked).unlocked,
            progress: [
              (cloud.achievements[id] ?? _locked).progress,
              (local.achievements[id] ?? _locked).progress,
            ].reduce((a, b) => a > b ? a : b),
          ),
      },
      currency: counts(cloud.currency, local.currency, base.currency),
      inventory: counts(cloud.inventory, local.inventory, base.inventory),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ServicesState &&
      mapEquals(achievements, other.achievements) &&
      mapEquals(currency, other.currency) &&
      mapEquals(inventory, other.inventory);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(achievements.entries.map((e) => (e.key, e.value))),
    Object.hashAllUnordered(currency.entries.map((e) => (e.key, e.value))),
    Object.hashAllUnordered(inventory.entries.map((e) => (e.key, e.value))),
  );

  @override
  String toString() => jsonEncode(toJson());

  static Map<String, int> _counts(Map<String, int> counts) => Map.unmodifiable({
    for (final MapEntry(:key, :value) in counts.entries)
      if (value > 0) key: value.clamp(0, _maxCount),
  });
}

/// Keeps the engine's achievements, currency and inventory in the cloud,
/// under the player's `jcs.services` key: an [EngineService] to list after
/// the services it keeps.
///
/// ```dart
/// final auth = JustCloudAuth(game: 'dustline');
/// final engine = Engine(
///   config: EngineConfig(
///     services: [
///       AuthManager()..registerProvider(JustCloudAuthProvider(auth)),
///       AchievementManager()..define(…),
///       CurrencyManager(),
///       InventoryManager(),
///       JustCloudSync(auth),
///     ],
///   ),
/// );
/// await engine.initialize();
/// await engine.auth.signIn(); // loads the player's progress
/// ```
///
/// It loads when a player signs in, merging the cloud's copy with the
/// device's ([ServicesState.merge]). It saves within [checkEvery] of a
/// change, when the app is paused or hidden, on [flush], when its engine
/// stops, and before a player signs out through `engine.auth`. A load that
/// fails is tried again within [checkEvery].
///
/// The device remembers whose progress its services hold, beside that
/// progress, in the services' own storage: progress lost with its storage
/// is never taken for progress spent. Signing in as that player merges;
/// progress from before syncing was on is added to the player's, and so is
/// a guest's when their session ends and a new guest takes over. Another
/// player's is put aside on the device, with what they hadn't saved yet,
/// and this player's takes its place: from the cloud, or as they left it
/// here. Achievements brought from the cloud fire `AchievementUnlockedEvent`
/// with `restored: true`.
///
/// A service the engine gets after the sync started is kept from the next
/// save on; a service the engine hasn't got is left as the cloud has it.
/// So are the achievements with [keepAchievements] false: for a game whose
/// achievements the Achievements service keeps, through
/// `JustCloudAchievementProvider`; and the currency and inventory with
/// [keepWallet] false, for a game whose Economy service keeps them, through
/// `JustCloudEconomyBridge`.
///
/// The cloud copy is as trustworthy as the device it came from: it backs
/// progress up and carries it between devices, and is not an economy. For
/// one, use the Economy service.
final class JustCloudSync implements EngineService {
  /// [apiUrl] defaults to `JustCloud.initialize`'s options, then
  /// `JUST_CLOUD_DATA_API`.
  JustCloudSync(
    JustCloudAuth auth, {
    String? apiUrl,
    http.Client? client,
    Duration checkEvery = const Duration(seconds: 30),
    bool saveWhenPaused = true,
    bool keepAchievements = true,
    bool keepWallet = true,
  }) : this._(
         auth,
         _PlayerGuard(client),
         (guard) => JustCloudData(auth, apiUrl: apiUrl, client: guard),
         checkEvery,
         saveWhenPaused,
         keepAchievements,
         keepWallet,
       );

  /// For tests: calls the data API at [apiUrl] through [client], and
  /// [wait]s between tries.
  @visibleForTesting
  JustCloudSync.using(
    JustCloudAuth auth, {
    required String apiUrl,
    required http.Client client,
    Future<void> Function(Duration)? wait,
    Duration checkEvery = const Duration(seconds: 30),
    bool saveWhenPaused = false,
    bool keepAchievements = true,
    bool keepWallet = true,
  }) : this._(
         auth,
         _PlayerGuard(client),
         (guard) => JustCloudData.using(
           DataApi(auth, apiUrl: apiUrl, client: guard, wait: wait),
         ),
         checkEvery,
         saveWhenPaused,
         keepAchievements,
         keepWallet,
       );

  JustCloudSync._(
    this.auth,
    this._guard,
    JustCloudData Function(http.Client) data,
    this.checkEvery,
    this.saveWhenPaused,
    this.keepAchievements,
    this.keepWallet,
  ) : _data = data(_guard);

  /// The player data key it keeps them under.
  static const key = 'jcs.services';

  /// The sign-in whose player's progress it keeps.
  final JustCloudAuth auth;

  /// How often it looks for changes to save, and tries a failed load again.
  final Duration checkEvery;

  /// Whether it saves when the app is paused or hidden.
  final bool saveWhenPaused;

  /// Whether it keeps the engine's achievements; false leaves them to the
  /// Achievements service, and the copy it has of them as it is.
  final bool keepAchievements;

  /// Whether it keeps the engine's currency and inventory; false leaves
  /// them to the Economy service, and the copy it has of them as it is.
  final bool keepWallet;

  final _PlayerGuard _guard;
  final JustCloudData _data;

  /// The player whose progress the engine's services hold, once it's been
  /// loaded for them; null until then, and when no one is signed in.
  ValueListenable<String?> get loadedFor => _loadedFor;
  final _loadedFor = ValueNotifier<String?>(null);

  /// Why the last load or save it made on its own failed: a
  /// [PlayersException] (a `DataException` for the data API), whose words a
  /// game can show, or the error of the device's storage. Null once one
  /// works. ([load] and [flush] throw instead.)
  ValueListenable<Object?> get error => _error;
  final _error = ValueNotifier<Object?>(null);

  ServiceContext? _context;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  Future<void> _queue = Future.value();
  String? _loading;
  bool _stopping = false;

  /// Where the records are, by the storage they're kept in; [_memory] for
  /// services that save nowhere.
  final Map<ServiceStorage, _Place> _places = {};
  final _memory = _Place(null);

  /// This device in the cloud copy's `saves`, and how many saves it sent.
  String? _device;
  int _saves = 0;

  // ── EngineService ─────────────────────────────────────────────────────────

  /// Follows the player's sign-ins, and finishes what a stop or a crash cut
  /// short. Called by the engine.
  @override
  Future<void> start(ServiceContext context) async {
    _context = context;
    _stopping = false;
    auth.player.addListener(_playerChanged);
    savesBeforeSignOut[auth] = _saveBeforeSignOut;
    _timer = Timer.periodic(checkEvery, (_) => _tick());
    if (saveWhenPaused) {
      _lifecycle = AppLifecycleListener(
        onStateChange: (state) {
          if (state == AppLifecycleState.paused ||
              state == AppLifecycleState.hidden) {
            unawaited(_quietly(flush));
          }
        },
      );
    }
    unawaited(_quietly(() => _run(_settleAll)));
    _playerChanged();
  }

  /// Saves what changed, if the cloud still has the copy the device last
  /// loaded or saved (otherwise the next start merges), and stops following
  /// sign-ins. Called by the engine.
  @override
  Future<void> stop() async {
    _stopping = true;
    auth.player.removeListener(_playerChanged);
    if (savesBeforeSignOut[auth] == _saveBeforeSignOut) {
      savesBeforeSignOut[auth] = null;
    }
    _timer?.cancel();
    _timer = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    try {
      await _quietly(() => _run(_saveOnStop));
    } finally {
      for (final place in _places.values) {
        try {
          await place.store?.close();
        } on Object catch (e) {
          debugPrint('JustCloudSync: closing its records failed ($e)');
        }
      }
      _places.clear();
      _loadedFor.value = null;
      _guard.close();
      _context = null;
    }
  }

  // ── Calls ─────────────────────────────────────────────────────────────────

  /// Loads the player's progress from the cloud now, merges it, and saves
  /// the result. Throws [PlayersException], or the device's storage's
  /// error.
  Future<void> load() => _run(() => _sync(fetch: true));

  /// Saves what changed now (loading first when the player's progress
  /// hasn't been loaded yet). Throws [PlayersException], or the device's
  /// storage's error.
  Future<void> flush() => _run(() => _sync(fetch: false));

  // ── Following the player ──────────────────────────────────────────────────

  Future<void> _saveBeforeSignOut() => _quietly(flush);

  void _playerChanged() {
    final id = auth.player.value?.id;
    if (id == null) {
      _loadedFor.value = null;
      return;
    }
    if (id == _loadedFor.value || id == _loading) return;
    _startLoad(id);
  }

  void _startLoad(String id) {
    _loadedFor.value = null;
    _loading = id;
    unawaited(
      _quietly(load).whenComplete(() {
        if (_loading == id) _loading = null;
      }),
    );
  }

  /// Saves what changed, or tries a failed load again.
  void _tick() {
    final id = auth.player.value?.id;
    if (id == null || _loading != null || _stopping) return;
    if (_loadedFor.value != id) return _startLoad(id);
    unawaited(_quietly(flush));
  }

  /// One load or save at a time.
  Future<void> _run(Future<void> Function() job) {
    final done = _queue.then((_) => job());
    _queue = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  Future<void> _quietly(Future<void> Function() job) async {
    try {
      await job();
      _error.value = null;
    } on Object catch (e) {
      _error.value = e;
      debugPrint('JustCloudSync: $e');
    }
  }

  /// Whether the services may be changed for [player]: the engine isn't
  /// stopping them, [player] is still the one signed in, and the services
  /// are still [kept].
  bool _mayApply(Player player, List<_Kept> kept) {
    if (_stopping || auth.player.value?.id != player.id) return false;
    final now = _keptNow();
    return now != null &&
        now.length == kept.length &&
        [
          for (final (i, k) in kept.indexed)
            identical(k.service, now[i].service),
        ].every((same) => same);
  }

  // ── Syncing ───────────────────────────────────────────────────────────────

  /// The services the engine has of those it keeps; null while one of them
  /// hasn't read what it saved yet.
  List<_Kept>? _keptNow() {
    final services = _context?.engine.services;
    if (services == null) return null;
    final kept = [
      if (keepAchievements)
        if (services.maybe<AchievementManager>() case final a?)
          _Kept(_Section.achievements, a),
      if (keepWallet) ...[
        if (services.maybe<CurrencyManager>() case final c?)
          _Kept(_Section.currency, c),
        if (services.maybe<InventoryManager>() case final i?)
          _Kept(_Section.inventory, i),
      ],
    ];
    return kept.every((k) => k.loaded) ? kept : null;
  }

  Future<void> _settleAll() async {
    final kept = _keptNow();
    if (kept != null) await _settle(kept);
  }

  Future<void> _sync({required bool fetch}) async {
    final player = auth.player.value;
    if (player == null || _stopping) return;
    final kept = _keptNow();
    if (kept == null || kept.isEmpty) return;
    _guard.player = player.id;
    try {
      for (final k in kept) {
        await _placeOf(k);
      }
      await _settle(kept);
      if (!_mayApply(player, kept)) return;
      await _switchTo(player, kept);
      if (!_mayApply(player, kept)) return;
      await _merge(player, kept, fetch: fetch || _loadedFor.value != player.id);
    } finally {
      _guard.player = null;
    }
  }

  /// Finishes what a stop or a crash cut short: a player's progress being
  /// put in another's place is put there again; for a merge, each count the
  /// services saved from it is based on the copy it merged, the rest on the
  /// copy before.
  Future<void> _settle(List<_Kept> kept) async {
    for (final k in kept) {
      final place = await _placeOf(k);
      var record = place.records[k.section];
      if (record == null) continue;
      if (record.switching case final target?) {
        if (_stopping) return;
        k.apply(target);
        await k.flush();
        record = record.copy(switching: null);
        await _write(place, k.section, record);
      }
      if (record.next case final next?) {
        final base = _settled(k.section, k.local, next, record.base);
        await _write(
          place,
          k.section,
          record.copy(
            base: _with(next.base, k.section, base),
            version: _sameIn(k.section, base, next.base) ? next.version : -1,
            next: null,
          ),
        );
      }
    }
  }

  /// Makes every service's record [player]'s, keeping another player's
  /// progress aside on the device for them.
  Future<void> _switchTo(Player player, List<_Kept> kept) async {
    for (final k in kept) {
      final place = await _placeOf(k);
      final record = place.records[k.section];
      if (record == null) {
        // Progress from before syncing: added to the player's.
        await _write(place, k.section, _fresh(player, const {}));
        continue;
      }
      if (record.player == player.id) {
        if (record.anonymous != player.isAnonymous ||
            record.parked.containsKey(player.id)) {
          await _write(
            place,
            k.section,
            record.copy(
              anonymous: player.isAnonymous,
              parked: {...record.parked}..remove(player.id),
            ),
          );
        }
        continue;
      }
      if (record.anonymous && player.isAnonymous) {
        // A guest whose session ended, and a new guest: the old one can't
        // be reached any more, so the new one carries on with it.
        await _write(place, k.section, _fresh(player, record.parked));
        continue;
      }
      // Another player's: kept aside for them, with what they hadn't saved,
      // and this player's put in its place, as they left it here or empty
      // until it's loaded.
      final parked = {...record.parked}..remove(record.player);
      final back = parked.remove(player.id);
      final target = back?.local ?? ServicesState.empty;
      var local = k.local;
      while (true) {
        final aside = {
          ...parked,
          record.player: (record: record.bare(), local: local),
        };
        while (aside.length > _parkedMax) {
          aside.remove(aside.keys.first);
        }
        final next = (back?.record ?? _fresh(player, const {})).copy(
          anonymous: player.isAnonymous,
          parked: aside,
          switching: _only(k.section, target),
        );
        await _write(place, k.section, next);
        if (!_mayApply(player, kept)) return;
        final again = k.local;
        if (again != local) {
          local = again;
          continue;
        }
        k.apply(target);
        await k.flush();
        await _write(place, k.section, next.copy(switching: null));
        break;
      }
    }
  }

  /// Loads the cloud's copy when [fetch] says to, or the device can't tell
  /// what it is; merges it with what the services hold; and saves.
  Future<void> _merge(
    Player player,
    List<_Kept> kept, {
    required bool fetch,
  }) async {
    final records = {
      for (final k in kept) k: (await _placeOf(k)).records[k.section]!,
    };
    final first = records.values.first;
    final clean =
        first.version >= 0 &&
        records.values.every(
          (r) => r.version == first.version && r.pending == null,
        );
    ServicesState cloud;
    int version;
    Map<String, int> saves;
    if (fetch || !clean) {
      (cloud, version, saves) = await _fetch();
      if (auth.player.value?.id != player.id) return;
    } else {
      cloud = first.base;
      for (final MapEntry(key: k, value: r) in records.entries) {
        cloud = _with(cloud, k.section, r.base);
      }
      version = first.version;
      saves = first.savedBy;
    }
    for (var attempt = 1; ; attempt++) {
      // What the services' progress is based on: the record's copy, or the
      // copy it last sent if the cloud has it (an answer lost on the way).
      var base = cloud;
      for (final k in kept) {
        final r = (await _placeOf(k)).records[k.section]!;
        final pending = r.pending;
        final saved = pending != null && (saves[r.device] ?? 0) >= pending.save;
        base = _with(base, k.section, saved ? pending.state : r.base);
      }
      var target = _target(cloud, base, kept);
      if (kept.any((k) => k.apply(target, dryRun: true))) {
        // Kept with what is about to change first: a stop or a crash before
        // the services have saved it then knows which copy they hold.
        while (true) {
          await _writeAll(
            kept,
            player,
            (k, r) => r.copy(
              base: base,
              version: -1,
              savedBy: saves,
              pending: null,
              next: (
                base: cloud,
                version: version,
                target: _only(k.section, target),
              ),
            ),
          );
          if (!_mayApply(player, kept)) return;
          final again = _target(cloud, base, kept);
          if (again == target) break;
          target = again;
        }
        for (final k in kept) {
          k.apply(target);
        }
        await Future.wait([for (final k in kept) k.flush()]);
      }
      final upload = _upload(target, kept);
      if (upload == cloud) {
        await _writeAll(
          kept,
          player,
          (k, r) => r.copy(
            base: cloud,
            version: version,
            savedBy: saves,
            pending: null,
            next: null,
          ),
        );
        if (auth.player.value?.id == player.id) _loadedFor.value = player.id;
        return;
      }
      final save = ++_saves;
      final sent = {...saves}..remove(_deviceId);
      sent[_deviceId] = save;
      while (sent.length > _savesMax) {
        sent.remove(sent.keys.first);
      }
      // Kept before it's sent: if the answer is lost, the next load finds
      // whether the cloud has it.
      await _writeAll(
        kept,
        player,
        (k, r) => r.copy(
          base: cloud,
          version: version,
          savedBy: saves,
          pending: (save: save, state: upload),
          next: null,
        ),
      );
      if (auth.player.value?.id == player.id) _loadedFor.value = player.id;
      try {
        final saved = await _data.set(key, {
          ...upload.toJson(),
          'saves': sent,
        }, ifVersion: version);
        await _writeAll(
          kept,
          player,
          (k, r) => r.copy(
            base: upload,
            version: saved,
            savedBy: sent,
            pending: null,
          ),
        );
        return;
      } on DataException catch (e) {
        // Another device saved first (or this one did, and its answer was
        // lost): load the cloud's, and merge again.
        if (e.status != 409 || attempt >= 3) rethrow;
      }
      if (_stopping || auth.player.value?.id != player.id) return;
      (cloud, version, saves) = await _fetch();
      if (auth.player.value?.id != player.id) return;
    }
  }

  /// What the engine's stopping saves: the services' changes, sent only if
  /// the cloud still has the copy the device last loaded or saved. The
  /// services aren't changed (they're stopping); otherwise the next start
  /// loads and merges.
  Future<void> _saveOnStop() async {
    final player = auth.player.value;
    if (player == null || _loadedFor.value != player.id) return;
    final kept = _keptNow();
    if (kept == null || kept.isEmpty) return;
    final records = <_Kept, _Record>{};
    for (final k in kept) {
      final r = (await _placeOf(k)).records[k.section];
      if (r == null ||
          r.player != player.id ||
          r.version < 0 ||
          r.pending != null ||
          r.next != null ||
          r.switching != null) {
        return;
      }
      records[k] = r;
    }
    final first = records.values.first;
    if (records.values.any((r) => r.version != first.version)) return;
    var cloud = first.base;
    for (final MapEntry(key: k, value: r) in records.entries) {
      cloud = _with(cloud, k.section, r.base);
    }
    final upload = _upload(cloud, kept);
    if (upload == cloud) return;
    final save = ++_saves;
    final sent = {...first.savedBy}..remove(_deviceId);
    sent[_deviceId] = save;
    while (sent.length > _savesMax) {
      sent.remove(sent.keys.first);
    }
    await _writeAll(
      kept,
      player,
      (k, r) => r.copy(pending: (save: save, state: upload)),
    );
    _guard.player = player.id;
    try {
      final saved = await _data.set(key, {
        ...upload.toJson(),
        'saves': sent,
      }, ifVersion: first.version);
      await _writeAll(
        kept,
        player,
        (k, r) =>
            r.copy(base: upload, version: saved, savedBy: sent, pending: null),
      );
    } finally {
      _guard.player = null;
    }
  }

  Future<(ServicesState, int, Map<String, int>)> _fetch() async {
    final value = await _data.get(key);
    final json = value?.value;
    final saves = json is Map ? json['saves'] : null;
    return (
      ServicesState.fromJson(json),
      value?.version ?? 0,
      <String, int>{
        if (saves is Map)
          for (final MapEntry(:key, :value) in saves.entries)
            if (value is num && value.isFinite) '$key': value.toInt(),
      },
    );
  }

  /// The [cloud]'s copy merged with what the services hold, from [base].
  /// The services the engine hasn't got keep the cloud's.
  ServicesState _target(
    ServicesState cloud,
    ServicesState base,
    List<_Kept> kept,
  ) {
    var local = cloud;
    for (final k in kept) {
      local = _with(local, k.section, k.local);
    }
    return ServicesState.merge(cloud, local, base);
  }

  /// What saving now would keep: [target], with what the services actually
  /// hold (a stack the engine keeps smaller, an achievement it defines).
  ServicesState _upload(ServicesState target, List<_Kept> kept) {
    var upload = target;
    for (final k in kept) {
      final local = k.local;
      upload = _with(
        upload,
        k.section,
        k.section == _Section.achievements
            ? ServicesState(
                achievements: {...target.achievements, ...local.achievements},
              )
            : local,
      );
    }
    return upload;
  }

  // ── Records ───────────────────────────────────────────────────────────────

  String get _deviceId => _device ??= _newId();

  String _rowId(_Section section) => '${auth.game}.${section.name}';

  _Record _fresh(Player player, Map<String, _Parked> parked) => _Record(
    player: player.id,
    anonymous: player.isAnonymous,
    version: 0,
    base: ServicesState.empty,
    savedBy: const {},
    device: _deviceId,
    saves: _saves,
    parked: parked,
  );

  /// Where [k]'s record is kept: beside its progress, in the database it
  /// saves to; in memory when it saves nowhere.
  Future<_Place> _placeOf(_Kept k) async {
    if (!k.saving) return _memory;
    final storage = k.storage;
    if (_places[storage] case final place?) return place;
    final store = ServiceStore(
      storage,
      owner: 'JustCloudSync',
      save: (_) async {},
    );
    if (!await store.open(_context!)) return _memory;
    try {
      await store.execute(
        'CREATE TABLE IF NOT EXISTS $_table '
        '(id TEXT PRIMARY KEY NOT NULL, record TEXT NOT NULL)',
      );
      final place = _Place(store);
      for (final row in await store.query('SELECT id, record FROM $_table')) {
        for (final section in _Section.values) {
          if (row['id'] == _rowId(section)) {
            if (_Record.fromText(row['record']) case final record?) {
              place.records[section] = record;
              _device ??= record.device;
              if (record.saves > _saves) _saves = record.saves;
            }
          }
        }
      }
      return _places[storage] = place;
    } on Object {
      await store.close();
      rethrow;
    }
  }

  Future<void> _write(_Place place, _Section section, _Record record) async {
    if (place.store case final store?) {
      final text = jsonEncode(record.toJson());
      final id = _rowId(section);
      final updated = await store.execute(
        'UPDATE $_table SET record = ? WHERE id = ?',
        [text, id],
      );
      if (updated == 0) {
        await store.execute('INSERT INTO $_table (id, record) VALUES (?, ?)', [
          id,
          text,
        ]);
      }
    }
    place.records[section] = record;
  }

  /// Writes each of [kept]'s records as [change] makes it, for [player].
  Future<void> _writeAll(
    List<_Kept> kept,
    Player player,
    _Record Function(_Kept k, _Record record) change,
  ) async {
    for (final k in kept) {
      final place = await _placeOf(k);
      final record = place.records[k.section]!;
      await _write(
        place,
        k.section,
        change(
          k,
          record,
        ).copy(anonymous: player.isAnonymous, device: _deviceId, saves: _saves),
      );
    }
  }

  static String _newId() {
    final random = Random.secure();
    const letters = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return [
      for (var i = 0; i < 16; i++) letters[random.nextInt(letters.length)],
    ].join();
  }

  /// The table the records are kept in.
  static const _table = 'jcs_sync';

  /// The most players whose progress a device keeps aside.
  static const _parkedMax = 8;

  /// The most devices a cloud copy's `saves` names.
  static const _savesMax = 32;
}

// ── Inside ──────────────────────────────────────────────────────────────────

/// The parts of the cloud copy, each kept by one of the engine's services.
enum _Section { achievements, currency, inventory }

/// [state] with only [section]'s part.
ServicesState _only(_Section section, ServicesState state) =>
    _with(ServicesState.empty, section, state);

/// [into], with [section]'s part from [from].
ServicesState _with(ServicesState into, _Section section, ServicesState from) =>
    ServicesState(
      achievements: section == _Section.achievements
          ? from.achievements
          : into.achievements,
      currency: section == _Section.currency ? from.currency : into.currency,
      inventory: section == _Section.inventory
          ? from.inventory
          : into.inventory,
    );

bool _sameIn(_Section section, ServicesState a, ServicesState b) =>
    _only(section, a) == _only(section, b);

/// What [section]'s base is after a merge cut short ([next]): each count
/// the services hold as [next] set it is based on the copy it merged; the
/// rest on [before]. Achievements merge without a base.
ServicesState _settled(
  _Section section,
  ServicesState local,
  _Next next,
  ServicesState before,
) {
  Map<String, int> counts(Map<String, int> Function(ServicesState) of) => {
    for (final id in {
      ...of(next.target).keys,
      ...of(local).keys,
      ...of(next.base).keys,
      ...of(before).keys,
    })
      id: (of(local)[id] ?? 0) == (of(next.target)[id] ?? 0)
          ? of(next.base)[id] ?? 0
          : of(before)[id] ?? 0,
  };
  return switch (section) {
    _Section.achievements => _only(section, next.base),
    _Section.currency => ServicesState(currency: counts((s) => s.currency)),
    _Section.inventory => ServicesState(inventory: counts((s) => s.inventory)),
  };
}

/// One of the engine's services the sync keeps.
final class _Kept {
  _Kept(this.section, this.service);

  final _Section section;
  final EngineService service;

  bool get loaded => switch (service) {
    final AchievementManager m => m.isLoaded,
    final CurrencyManager m => m.isLoaded,
    final InventoryManager m => m.isLoaded,
    _ => false,
  };

  bool get saving => switch (service) {
    final AchievementManager m => m.isSaving,
    final CurrencyManager m => m.isSaving,
    final InventoryManager m => m.isSaving,
    _ => false,
  };

  ServiceStorage get storage => switch (service) {
    final AchievementManager m => m.storage,
    final CurrencyManager m => m.storage,
    final InventoryManager m => m.storage,
    _ => const ServiceStorage.none(),
  };

  Future<void> flush() => switch (service) {
    final AchievementManager m => m.flush(),
    final CurrencyManager m => m.flush(),
    final InventoryManager m => m.flush(),
    _ => Future.value(),
  };

  /// What it holds: its part only. Achievements include those saved and
  /// not defined yet.
  ServicesState get local => switch (service) {
    final AchievementManager m => ServicesState(
      achievements: {
        ...m.savedUndefined,
        for (final a in m.all)
          a.id: (unlocked: a.isUnlocked, progress: a.progress),
      },
    ),
    final CurrencyManager m => ServicesState(currency: m.allBalances),
    final InventoryManager m => ServicesState(inventory: m.allQuantities),
    _ => ServicesState.empty,
  };

  /// Gives it [target]'s part; returns whether that changed anything. With
  /// [dryRun], only says whether it would.
  bool apply(ServicesState target, {bool dryRun = false}) {
    var changed = false;
    switch (service) {
      case final AchievementManager m:
        final defined = {for (final a in m.all) a.id: a};
        final undefined = m.savedUndefined;
        for (final id in {
          ...target.achievements.keys,
          ...defined.keys,
          ...undefined.keys,
        }) {
          final want = target.achievements[id] ?? _locked;
          final a = defined[id];
          final differs = a == null
              ? (undefined[id] ?? _locked) != want
              : a.isUnlocked != want.unlocked ||
                    (a.type == AchievementType.progress &&
                        a.progress != want.progress);
          if (!differs) continue;
          changed = true;
          if (!dryRun) {
            m.restore(id, unlocked: want.unlocked, progress: want.progress);
          }
        }
      case final CurrencyManager m:
        for (final id in {...target.currency.keys, ...m.allBalances.keys}) {
          final want = target.currency[id] ?? 0;
          if (m.getBalance(id) == want) continue;
          changed = true;
          if (!dryRun) m.setBalance(id, want);
        }
      case final InventoryManager m:
        for (final id in {...target.inventory.keys, ...m.allQuantities.keys}) {
          // A stack the engine keeps smaller stays as it keeps it.
          final want = (target.inventory[id] ?? 0)
              .clamp(0, m.maxStackOf(id))
              .toInt();
          if (m.getQuantity(id) == want) continue;
          changed = true;
          if (!dryRun) m.setQuantity(id, want);
        }
    }
    return changed;
  }
}

/// Where the records of the services that save to one storage are kept: a
/// table in its database, or memory ([store] null).
final class _Place {
  _Place(this.store);

  final ServiceStore? store;
  final Map<_Section, _Record> records = {};
}

/// A save sent whose answer hasn't come: its number, and what it sent.
typedef _Pending = ({int save, ServicesState state});

/// A merge being applied: the cloud's copy, its version, and what the
/// service's part becomes.
typedef _Next = ({ServicesState base, int version, ServicesState target});

/// A player's progress kept aside on the device: their record, and what
/// the service held for them.
typedef _Parked = ({_Record record, ServicesState local});

/// What the device remembers of one service's part, kept beside it.
@immutable
final class _Record {
  const _Record({
    required this.player,
    required this.anonymous,
    required this.version,
    required this.base,
    required this.savedBy,
    required this.device,
    required this.saves,
    this.pending,
    this.next,
    this.switching,
    this.parked = const {},
  });

  /// Whose progress the service holds, and whether they were a guest.
  final String player;
  final bool anonymous;

  /// The cloud's copy the service's progress is based on, and its version
  /// (-1: not known; the next save loads first) and `saves`.
  final ServicesState base;
  final int version;
  final Map<String, int> savedBy;

  /// This device in the cloud copy's `saves`, and how many it sent.
  final String device;
  final int saves;

  /// A save sent whose answer hasn't come.
  final _Pending? pending;

  /// A merge being applied.
  final _Next? next;

  /// Another player's progress being put in place: what the service's part
  /// becomes.
  final ServicesState? switching;

  /// Other players' progress kept aside, by player, oldest first.
  final Map<String, _Parked> parked;

  _Record copy({
    String? player,
    bool? anonymous,
    int? version,
    ServicesState? base,
    Map<String, int>? savedBy,
    String? device,
    int? saves,
    Object? pending = _same,
    Object? next = _same,
    Object? switching = _same,
    Map<String, _Parked>? parked,
  }) => _Record(
    player: player ?? this.player,
    anonymous: anonymous ?? this.anonymous,
    version: version ?? this.version,
    base: base ?? this.base,
    savedBy: savedBy ?? this.savedBy,
    device: device ?? this.device,
    saves: saves ?? this.saves,
    pending: identical(pending, _same) ? this.pending : pending as _Pending?,
    next: identical(next, _same) ? this.next : next as _Next?,
    switching: identical(switching, _same)
        ? this.switching
        : switching as ServicesState?,
    parked: parked ?? this.parked,
  );

  /// This record as kept aside: without the progress it keeps aside.
  _Record bare() => copy(parked: const {}, switching: null);

  Map<String, Object?> toJson() => {
    'player': player,
    'anonymous': anonymous,
    'version': version,
    'base': base.toJson(),
    'savedBy': savedBy,
    'device': device,
    'saves': saves,
    if (pending case final p?)
      'pending': {'save': p.save, 'state': p.state.toJson()},
    if (next case final n?)
      'next': {
        'base': n.base.toJson(),
        'version': n.version,
        'target': n.target.toJson(),
      },
    if (switching case final s?) 'switching': s.toJson(),
    if (parked.isNotEmpty)
      'parked': {
        for (final MapEntry(:key, :value) in parked.entries)
          key: {'record': value.record.toJson(), 'local': value.local.toJson()},
      },
  };

  /// [text] as [toJson] made it; null when it can't be read (as if the
  /// device had never synced: its progress is added to the player's).
  static _Record? fromText(Object? text) {
    try {
      return text is String ? _fromJson(jsonDecode(text)) : null;
    } on Object {
      return null;
    }
  }

  static _Record _fromJson(Object? json) {
    final map = json! as Map<String, Object?>;
    final pending = map['pending'] as Map<String, Object?>?;
    final next = map['next'] as Map<String, Object?>?;
    final parked = map['parked'] as Map<String, Object?>?;
    return _Record(
      player: map['player']! as String,
      anonymous: map['anonymous'] == true,
      version: (map['version']! as num).toInt(),
      base: ServicesState.fromJson(map['base']),
      savedBy: {
        for (final MapEntry(:key, :value)
            in (map['savedBy'] as Map<String, Object?>? ?? const {}).entries)
          key: (value! as num).toInt(),
      },
      device: map['device']! as String,
      saves: (map['saves'] as num? ?? 0).toInt(),
      pending: pending == null
          ? null
          : (
              save: (pending['save']! as num).toInt(),
              state: ServicesState.fromJson(pending['state']),
            ),
      next: next == null
          ? null
          : (
              base: ServicesState.fromJson(next['base']),
              version: (next['version']! as num).toInt(),
              target: ServicesState.fromJson(next['target']),
            ),
      switching: map.containsKey('switching')
          ? ServicesState.fromJson(map['switching'])
          : null,
      parked: {
        for (final MapEntry(:key, :value) in (parked ?? const {}).entries)
          key: (
            record: _fromJson((value! as Map<String, Object?>)['record']),
            local: ServicesState.fromJson(
              (value as Map<String, Object?>)['local'],
            ),
          ),
      },
    );
  }
}

const Object _same = Object();

/// The HTTP client the sync's calls go through: a call carrying the access
/// token of a player other than [player] (one signing in as it goes) never
/// leaves.
final class _PlayerGuard extends http.BaseClient {
  _PlayerGuard(this._given);

  final http.Client? _given;
  http.Client? _own;

  /// The player the calls in flight are for; null: none.
  String? player;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final subject = _subjectOf(request.headers['authorization']);
    if (subject != null && subject != player) {
      return Future.error(
        http.ClientException(
          'Another player signed in meanwhile; not sent.',
          request.url,
        ),
      );
    }
    return (_given ?? (_own ??= http.Client())).send(request);
  }

  /// Lets go of the client it made; a client it was given stays open.
  @override
  void close() {
    _own?.close();
    _own = null;
  }

  /// The `sub` of a bearer token that is a JWT; null for any other.
  static String? _subjectOf(String? authorization) {
    if (authorization == null || !authorization.startsWith('Bearer ')) {
      return null;
    }
    final parts = authorization.substring(7).split('.');
    if (parts.length != 3) return null;
    try {
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      return claims is Map && claims['sub'] is String
          ? claims['sub'] as String
          : null;
    } on FormatException {
      return null;
    }
  }
}
