# just_game_services

Opt-in game services for [just_game_engine](https://pub.dev/packages/just_game_engine): achievements, sign-in, leaderboards, a currency wallet, an inventory and ads, and [Just Cloud Services](https://cloudservices.justunknown.com/docs/) for them: cloud sign-in, leaderboards, analytics and saves.

Each is an `EngineService`. List the ones your game uses in `EngineConfig.services`: they start when the engine initializes and stop when it is disposed, and `engine.achievements`, `engine.currency` and the rest find them. An engine without a service says so when you ask for it, naming the fix.

These were built into just_game_engine 1.x, created for every engine whether a game used them or not. From 2.0 they live here, and a game opts in.

## Opting in

```yaml
dependencies:
  just_game_engine: ^2.1.0
  just_game_services: ^0.1.0
```

```dart
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

final engine = Engine(
  config: EngineConfig(
    services: [
      AchievementManager()
        ..define(Achievement(
          id: 'first_win',
          name: 'First Win',
          description: 'Beat level 1',
        ))
        ..registerProvider(MyPlayGamesProvider()),
      CurrencyManager(),
    ],
  ),
);
await engine.initialize();               // starts both

engine.achievements.unlock('first_win');
engine.currency.add('coins', 10);

await engine.services.add(LeaderboardManager()); // later: started at once
await engine.dispose();                  // stops them, closes the database
```

All six at once, as 1.x had them: `EngineConfig(services: GameServices.all())`.

`engine.achievements` and the others are getters on `GameEngine`, so a service of your own reaches them through its engine too: `context.engine.currency` in its `start`.

## Platforms

Achievements, sign-in, leaderboards and ads reach a platform (Play Games, Game Center, an ad network) through a provider: `AchievementProvider`, `AuthProvider`, `LeaderboardProvider`, `AdsProvider`. The defaults do nothing, so every service works without a platform. A provider lives in its own package, and `registerProvider` connects it, before or after the service starts. A provider replaced on a started service is disposed once its `initialize` has finished, and calls made meanwhile wait for the new one. What a provider throws is reported, never thrown at the game.

## Just Cloud Services

[`just_cloud_services_flutter_sdk`](https://pub.dev/packages/just_cloud_services_flutter_sdk) is Just Cloud Services for any Flutter app. This package connects it to the engine:

| Class | Connects |
|-------|----------|
| `JustCloudAuthProvider(auth)` | The SDK's `JustCloudAuth` to `AuthManager`: `engine.auth.signIn()` resumes the player kept on the device, or makes an anonymous one |
| `JustCloudLeaderboardProvider(boards)` | The SDK's `JustCloudLeaderboards` to `LeaderboardManager`: `engine.leaderboard.submitScore` sends to the board with the same id |
| `JustCloudAchievementProvider(achievements, manager:, economy:)` | The SDK's `JustCloudAchievements` to `AchievementManager`: unlocks and progress go to the achievement with the same id, and each player's come back when they sign in |
| `JustCloudEconomyBridge(economy, currency:, inventory:)` | The SDK's `JustCloudEconomy` to `CurrencyManager` and `InventoryManager`: each player's wallet comes in when they sign in, and every buy, use, earn and redeemed purchase puts the server's answer in |
| `JustCloudAnalyticsService(analytics)` | The SDK's `JustCloudAnalytics`, started and stopped with the engine |
| `JustCloudSync(auth)` | Keeps `AchievementManager`, `CurrencyManager` and `InventoryManager` in the cloud, under the player's `jcs.services` key. List it after the services it keeps |

`JustCloudSync` loads when a player signs in, merging the cloud's copy with the device's: two devices that each earned 10 coins end with both. It saves a moment after a change, when the app is paused, when the engine stops, and before a player signs out through `engine.auth`. What it knows of the cloud copy is kept beside the progress, in the services' own storage, so progress lost with its storage is never taken for progress spent. Another player's progress is kept aside on the device, with what they hadn't saved, until they sign in again; a guest whose session ended keeps theirs as the new guest. To keep a guest's progress when they make an account, link it (`JustCloudAuth.linkGoogle`, `linkUsername`) rather than signing in to another account.

With the Achievements service on in the dashboard, the cloud keeps each player's achievements itself: register a `JustCloudAchievementProvider` and give `JustCloudSync` `keepAchievements: false`. Give each achievement the dashboard's id and goal. Progress goes as the share of the goal, the latest of many changes at once, at most once a second per achievement; a send that failed for the network is tried again, and signing out through `engine.auth` sends what's waiting first. At each sign-in the player's achievements replace the device's, and one unlocked on another device fires `AchievementUnlockedEvent` with `restored: true`. The cloud only takes progress up; it checks the number, not how the player earned it.

```dart
final achievements = AchievementManager()
  ..define(Achievement(id: 'first-win', name: 'First win', description: ''));
achievements.registerProvider(
  JustCloudAchievementProvider(JustCloudAchievements(auth), manager: achievements),
);
// In EngineConfig.services: achievements, and JustCloudSync(auth, keepAchievements: false).
```

With the Economy service on, the server keeps each player's currencies and items, and changes them only by the dashboard's catalog: a `JustCloudEconomyBridge` shows its wallet in `engine.currency` and `engine.inventory`, and `JustCloudSync` gets `keepWallet: false`. Spend, use and earn through the bridge, not the managers' own `add`, `spend` or `setQuantity`: at the next sign-in or `refresh()` the server's wallet replaces what the managers hold. Store purchases made with `in_app_purchase` are redeemed with `bridge.redeemPlay` and `bridge.redeemAppStore`.

```dart
final bridge = JustCloudEconomyBridge(
  JustCloudEconomy(auth),
  currency: engine.currency,
  inventory: engine.inventory,
)..start();
await bridge.buy('potion');
// In EngineConfig.services: JustCloudSync(auth, keepWallet: false).
```

An achievement may pay a reward as it unlocks, set in the dashboard. Give the achievement provider the bridge, `economy: bridge`, and the new balances come into the managers; `onReward: (achievement, reward) { … }` hears what each unlock paid, to show it.

```dart
import 'package:just_cloud_services_flutter_sdk/just_cloud_services_flutter_sdk.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

import 'just_cloud_options.dart'; // written by the SDK's configure command

JustCloud.initialize(DefaultJustCloudOptions.currentPlatform);
final auth = JustCloudAuth();
final analytics = JustCloudAnalytics(auth);
final engine = Engine(
  config: EngineConfig(
    services: [
      AuthManager()..registerProvider(JustCloudAuthProvider(auth)),
      CurrencyManager(),
      JustCloudSync(auth), // after the services it keeps
      LeaderboardManager()
        ..define(const LeaderboardDefinition(id: 'high-scores'))
        ..registerProvider(JustCloudLeaderboardProvider(JustCloudLeaderboards(auth))),
      JustCloudAnalyticsService(analytics),
    ],
  ),
);
await engine.initialize();
await engine.auth.signIn(); // loads the player's progress from the cloud
engine.currency.add('coins', 10); // saved to the cloud
await engine.leaderboard.submitScore('high-scores', 1200);
analytics.logEvent('level_complete', {'level': 3});
```

`engine.auth.signIn()` reports failures as `null`; the SDK's classes say why, in words a game can show (`PlayersException`). Google, usernames, linking, names, files and the rest are the SDK's own: see its README and the [docs](https://cloudservices.justunknown.com/docs/).

### Supported Just Cloud Services versions

Each release of this package works with these versions of `just_cloud_services_flutter_sdk`, and so with the Just Cloud Services those versions call:

| just_game_services | just_cloud_services_flutter_sdk |
|--------------------|---------------------------------|
| 0.2.x | 1.4.0 up to, not including, 2.0.0 |
| 0.1.x | 1.3.0 up to, not including, 2.0.0 |

## Storage

Achievements, currency and inventory save to the `jge_engine` database on disk — the database just_game_engine 1.x used, so saved progress carries over. It is a file in the app's support directory (IndexedDB on the web); just_database copies a 1.x file there from the documents directory the first time it is opened. Pass `storage:` to keep it elsewhere, in memory (`ServiceStorage.memory()`, for tests) or nowhere (`ServiceStorage.none()`).

- The services that name one storage share one database: it is opened when the first of them starts and closed when the last one stops. A database on disk is one file, so every engine in the app that names it shares it, and so does other code that opens it, such as just_database's workbench. A database in memory is one engine's own.
- Starting a service reads what was saved. Changes made before that are kept, not overwritten: what was added counts on top of what was saved, and a value set outright replaces it. A value the merge changes fires its event again: 10 coins added during start, with 100 saved, fire a `CurrencyChangedEvent` from 10 to 110.
- Changes are written a moment later (a quarter of a second), together, and when the service stops. `flush()` writes them at once, for example when the app goes to the background.
- A storage that fails is reported, and the service carries on in memory. One whose saved data cannot be read is left as it is: that session saves nothing to it.
