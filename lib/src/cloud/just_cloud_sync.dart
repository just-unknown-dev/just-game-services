/// Keeping the engine's achievements, currency and inventory in the cloud
/// (docs/design/cloud-data-leaderboards.md in just_cloud_services,
/// "Keeping the engine's services").
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';
import 'package:just_game_engine/just_game_engine.dart';

import '../achievements/achievements.dart';
import '../currency/currency.dart';
import '../inventory/inventory.dart';

/// An achievement's state: unlocked or not, and its progress.
typedef AchievementState = ({bool unlocked, double progress});

const AchievementState _locked = (unlocked: false, progress: 0.0);

/// The largest balance or quantity the engine keeps.
const _maxCount = 2147483647;

/// The engine's achievements, currency and inventory, as the cloud keeps
/// them. Locked achievements with no progress, and zeros, are left out.
@immutable
class ServicesState {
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

/// What the device remembers: whose progress its services hold, and the
/// copy of it it last loaded or saved, at the cloud's version.
typedef _Record = ({String player, int version, ServicesState base});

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
/// change, when the app is paused or hidden, and on [flush]; call [flush]
/// before signing out, or another player's sign-in leaves the last changes
/// on the device only.
///
/// The device remembers whose progress its services hold. Signing in as
/// that player merges; progress from before syncing was on is added to the
/// player's; another player's is replaced by this one's from the cloud (the
/// other's is safe in the cloud under their ID). Achievements brought from
/// the cloud fire `AchievementUnlockedEvent` with `restored: true`.
///
/// The cloud copy is as trustworthy as the device it came from: it backs
/// progress up and carries it between devices, and is not an economy.
class JustCloudSync implements EngineService {
  /// [apiUrl] defaults to `JustCloud.initialize`'s options, then
  /// `JUST_CLOUD_DATA_API`. What the device remembers is kept in [store]
  /// (`shared_preferences` unless given).
  JustCloudSync(
    this.auth, {
    String? apiUrl,
    http.Client? client,
    SessionStore? store,
    this.checkEvery = const Duration(seconds: 30),
    this.saveWhenPaused = true,
  }) : _data = JustCloudData(auth, apiUrl: apiUrl, client: client),
       _store = store ?? SharedPreferencesSessionStore();

  /// For tests: calls through [api].
  JustCloudSync.using(
    DataApi api, {
    required SessionStore store,
    this.checkEvery = const Duration(seconds: 30),
    this.saveWhenPaused = false,
  }) : auth = api.auth,
       _data = JustCloudData.using(api),
       _store = store;

  /// The player data key it keeps them under.
  static const key = 'jcs.services';

  /// The sign-in whose player's progress it keeps.
  final JustCloudAuth auth;

  /// How often it looks for changes to save.
  final Duration checkEvery;

  /// Whether it saves when the app is paused or hidden.
  final bool saveWhenPaused;

  final JustCloudData _data;
  final SessionStore _store;

  /// The player whose progress the engine's services hold, once it's been
  /// loaded for them; null until then, and when no one is signed in.
  final ValueNotifier<String?> loadedFor = ValueNotifier(null);

  /// Why the last load or save it made on its own failed; null once one
  /// works. ([load] and [flush] throw instead.)
  final ValueNotifier<PlayersException?> error = ValueNotifier(null);

  AchievementManager? _achievements;
  CurrencyManager? _currency;
  InventoryManager? _inventory;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  Future<void> _queue = Future.value();
  String? _loading;
  _Record? _record;
  bool _recordRead = false;

  String get _recordKey => 'just_cloud.${auth.game}.sync';

  // ── EngineService ─────────────────────────────────────────────────────────

  /// Finds the engine's achievements, currency and inventory (those it has),
  /// and follows the player's sign-ins. Called by the engine.
  @override
  Future<void> start(ServiceContext context) async {
    final services = context.engine.services;
    _achievements = services.maybe<AchievementManager>();
    _currency = services.maybe<CurrencyManager>();
    _inventory = services.maybe<InventoryManager>();
    auth.player.addListener(_playerChanged);
    _timer = Timer.periodic(checkEvery, (_) => _saveIfChanged());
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
    _playerChanged();
  }

  /// Saves what changed, and stops following sign-ins. Called by the engine.
  @override
  Future<void> stop() async {
    auth.player.removeListener(_playerChanged);
    _timer?.cancel();
    _timer = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    await _quietly(flush);
    _data.dispose();
  }

  // ── Calls ─────────────────────────────────────────────────────────────────

  /// Loads the player's progress from the cloud now, merges it, and saves
  /// the result. Throws [PlayersException].
  Future<void> load() => _run(() => _sync(fetch: true));

  /// Saves what changed now. Throws [PlayersException].
  Future<void> flush() => _run(() async {
    if (await _changed()) await _sync(fetch: false);
  });

  // ── Inside ────────────────────────────────────────────────────────────────

  bool get _keepsAny =>
      _achievements != null || _currency != null || _inventory != null;

  void _playerChanged() {
    final id = auth.player.value?.id;
    if (id == null) {
      loadedFor.value = null;
      return;
    }
    if (id == loadedFor.value || id == _loading) return;
    loadedFor.value = null;
    _loading = id;
    unawaited(_quietly(load).whenComplete(() => _loading = null));
  }

  void _saveIfChanged() {
    final id = loadedFor.value;
    if (id == null || id != auth.player.value?.id || _loading != null) return;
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
      error.value = null;
    } on PlayersException catch (e) {
      error.value = e;
      debugPrint('JustCloudSync: $e');
    }
  }

  /// Whether the services hold changes not saved yet, for the player whose
  /// they are.
  Future<bool> _changed() async {
    final record = await _readRecord();
    final player = auth.player.value?.id;
    if (!_keepsAny || record == null || record.player != player) return false;
    if (loadedFor.value != player) return false;
    return _upload(record.base) != record.base;
  }

  Future<void> _sync({required bool fetch}) async {
    final player = auth.player.value?.id;
    if (player == null || !_keepsAny) return;
    var record = await _readRecord();
    var (cloud, version) = fetch || record == null || record.player != player
        ? await _fetch()
        : (record.base, record.version);
    for (var attempt = 1; ; attempt++) {
      if (auth.player.value?.id != player) return;
      final ServicesState target;
      final ServicesState before;
      if (record == null) {
        // Progress from before syncing was on: added to the player's.
        target = ServicesState.merge(cloud, _local(cloud), _absent(cloud));
        before = ServicesState.empty;
      } else if (record.player != player) {
        // Another player's: replaced by this one's.
        target = cloud;
        before = ServicesState.empty;
      } else {
        target = ServicesState.merge(
          cloud,
          _local(cloud),
          _absent(cloud, record.base),
        );
        before = record.base;
      }
      _apply(target, before);
      // The services now hold the cloud's copy and this device's changes
      // not saved yet: that copy is their base.
      record = (player: player, version: version, base: cloud);
      await _writeRecord(record);
      loadedFor.value = player;
      final upload = _upload(target);
      if (upload == cloud) return;
      try {
        final saved = await _data.set(key, upload.toJson(), ifVersion: version);
        record = (player: player, version: saved, base: upload);
        await _writeRecord(record);
        return;
      } on DataException catch (e) {
        // Another device saved first: load theirs, and merge again.
        if (e.status != 409 || attempt >= 3) rethrow;
        (cloud, version) = await _fetch();
      }
    }
  }

  Future<(ServicesState, int)> _fetch() async {
    final value = await _data.get(key);
    return (ServicesState.fromJson(value?.value), value?.version ?? 0);
  }

  /// What the services hold. Those the engine hasn't got take [cloud]'s.
  ServicesState _local(ServicesState cloud) => ServicesState(
    achievements: switch (_achievements) {
      null => cloud.achievements,
      final a => {
        for (final achievement in a.all)
          achievement.id: (
            unlocked: achievement.isUnlocked,
            progress: achievement.progress,
          ),
      },
    },
    currency: _currency?.allBalances ?? cloud.currency,
    inventory: _inventory?.allQuantities ?? cloud.inventory,
  );

  /// [base], with [cloud]'s sections for the services the engine hasn't got,
  /// so merging leaves those as the cloud has them.
  ServicesState _absent(ServicesState cloud, [ServicesState? base]) =>
      ServicesState(
        achievements: _achievements == null
            ? cloud.achievements
            : base?.achievements ?? const {},
        currency: _currency == null
            ? cloud.currency
            : base?.currency ?? const {},
        inventory: _inventory == null
            ? cloud.inventory
            : base?.inventory ?? const {},
      );

  /// Gives the services [target]'s state. [before] is what the device last
  /// knew, for achievements not defined yet (their state is only kept).
  void _apply(ServicesState target, ServicesState before) {
    if (_achievements case final achievements?) {
      final defined = {for (final a in achievements.all) a.id: a};
      for (final id in {...target.achievements.keys, ...defined.keys}) {
        final want = target.achievements[id] ?? _locked;
        final a = defined[id];
        final differs = a == null
            ? (before.achievements[id] ?? _locked) != want
            : a.isUnlocked != want.unlocked ||
                  (a.type == AchievementType.progress &&
                      a.progress != want.progress);
        if (differs) {
          achievements.restore(
            id,
            unlocked: want.unlocked,
            progress: want.progress,
          );
        }
      }
    }
    if (_currency case final currency?) {
      for (final id in {
        ...target.currency.keys,
        ...currency.allBalances.keys,
      }) {
        final want = target.currency[id] ?? 0;
        if (currency.getBalance(id) != want) currency.setBalance(id, want);
      }
    }
    if (_inventory case final inventory?) {
      final held = inventory.allQuantities;
      for (final id in {...target.inventory.keys, ...held.keys}) {
        final want = target.inventory[id] ?? 0;
        if (inventory.getQuantity(id) != want) inventory.setQuantity(id, want);
      }
    }
  }

  /// What saving now would keep: [target], with what the services actually
  /// hold (a stack the engine keeps smaller, an achievement it defines).
  ServicesState _upload(ServicesState target) {
    final local = _local(target);
    return ServicesState(
      achievements: {...target.achievements, ...local.achievements},
      currency: local.currency,
      inventory: local.inventory,
    );
  }

  Future<_Record?> _readRecord() async {
    if (_recordRead) return _record;
    final text = await _store.read(_recordKey);
    _recordRead = true;
    if (text == null) return _record = null;
    try {
      final json = jsonDecode(text) as Map<String, Object?>;
      return _record = (
        player: json['player'] as String,
        version: (json['version'] as num).toInt(),
        base: ServicesState.fromJson(json['base']),
      );
    } on Object {
      // Unreadable: as if the device had never synced. Its progress is added.
      return _record = null;
    }
  }

  Future<void> _writeRecord(_Record record) async {
    _record = record;
    _recordRead = true;
    await _store.write(
      _recordKey,
      jsonEncode({
        'player': record.player,
        'version': record.version,
        'base': record.base.toJson(),
      }),
    );
  }
}
