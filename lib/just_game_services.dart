/// Game services for just_game_engine: achievements, sign-in, leaderboards,
/// a currency wallet, an inventory and ads, and Just Cloud Services for them:
/// cloud sign-in, leaderboards, analytics and saves.
///
/// Each is an `EngineService` a game opts into: listed in
/// `EngineConfig.services`, it starts when the engine initializes and stops
/// when it is disposed; `engine.achievements` and the rest find them.
///
/// ```dart
/// import 'package:just_game_engine/just_game_engine.dart';
/// import 'package:just_game_services/just_game_services.dart';
///
/// final engine = Engine(
///   config: EngineConfig(
///     services: [
///       AchievementManager()
///         ..define(Achievement(
///           id: 'first_win',
///           name: 'First Win',
///           description: 'Beat level 1',
///         )),
///       CurrencyManager(),
///     ],
///   ),
/// );
/// await engine.initialize();              // starts both
/// engine.achievements.unlock('first_win');
/// engine.currency.add('coins', 10);
/// await engine.dispose();                 // stops both, closes the database
/// ```
///
/// With Just Cloud Services (the `just_cloud_services_flutter_sdk` package),
/// [JustCloudAuthProvider] signs players in through `AuthManager`,
/// [JustCloudLeaderboardProvider] sends `LeaderboardManager`'s scores,
/// [JustCloudAnalyticsService] starts and stops its analytics with the
/// engine, and [JustCloudSync] keeps the achievements, currency and
/// inventory in the cloud.
library;

export 'src/achievements/achievements.dart';
export 'src/ads/ads.dart';
export 'src/auth/auth.dart';
export 'src/cloud/cloud.dart';
export 'src/core/core.dart';
export 'src/currency/currency.dart';
export 'src/inventory/inventory.dart';
export 'src/leaderboards/leaderboards.dart';
export 'src/storage/storage.dart';
