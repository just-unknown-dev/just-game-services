/// Every game service at once.
library;

import 'package:just_game_engine/just_game_engine.dart';

import '../achievements/achievements.dart';
import '../ads/ads.dart';
import '../auth/auth.dart';
import '../currency/currency.dart';
import '../inventory/inventory.dart';
import '../leaderboards/leaderboards.dart';
import '../storage/storage.dart';

/// Every game service at once — what just_game_engine 1.x made for every
/// engine.
abstract final class GameServices {
  /// All six services, saving to [storage] — the `jge_engine` database on
  /// disk by default, the file 1.x used, so saved progress carries over.
  ///
  /// ```dart
  /// final engine = Engine(config: EngineConfig(services: GameServices.all()));
  /// ```
  static List<EngineService> all({
    ServiceStorage storage = const ServiceStorage.persistent(),
  }) => [
    AchievementManager(storage: storage),
    AuthManager(),
    LeaderboardManager(),
    CurrencyManager(storage: storage),
    InventoryManager(storage: storage),
    AdsManager(),
  ];
}
