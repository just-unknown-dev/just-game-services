/// The services on an engine, by name.
library;

import 'package:just_game_engine/just_game_engine.dart';

import '../achievements/achievements.dart';
import '../ads/ads.dart';
import '../auth/auth.dart';
import '../currency/currency.dart';
import '../inventory/inventory.dart';
import '../leaderboards/leaderboards.dart';

/// `engine.achievements` and the rest, as just_game_engine 1.x had them —
/// now each the engine's service of that type ([GameEngine.service]).
/// Asking for one the engine was not given throws a [StateError] that says
/// how to add it:
///
/// ```dart
/// Engine(config: EngineConfig(services: [AchievementManager()]))
/// ```
///
/// It is on [GameEngine], so an `Engine` has it, and so does a service's
/// own engine: `context.engine.currency` in [EngineService.start].
extension EngineGameServices on GameEngine {
  /// The engine's [AchievementManager].
  AchievementManager get achievements => service<AchievementManager>();

  /// The engine's [AuthManager].
  AuthManager get auth => service<AuthManager>();

  /// The engine's [LeaderboardManager].
  LeaderboardManager get leaderboard => service<LeaderboardManager>();

  /// The engine's [CurrencyManager].
  CurrencyManager get currency => service<CurrencyManager>();

  /// The engine's [InventoryManager].
  InventoryManager get inventory => service<InventoryManager>();

  /// The engine's [AdsManager].
  AdsManager get ads => service<AdsManager>();
}
