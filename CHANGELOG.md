## 0.1.0 (unreleased)

The game services of just_game_engine 1.x, which built them into every engine. From just_game_engine 2.0.0 they live here, and a game opts in to the ones it uses. Requires just_game_engine `^2.0.0` and Flutter 3.47.1.

- `AchievementManager`, `AuthManager`, `LeaderboardManager`, `CurrencyManager`, `InventoryManager` and `AdsManager` are `EngineService`s: list them in `EngineConfig.services` (or `engine.services.add`) and the engine starts and stops them. `engine.achievements`, `engine.auth`, `engine.leaderboard`, `engine.currency`, `engine.inventory` and `engine.ads` are getters of the extension `EngineGameServices` on `GameEngine`, over `engine.service<T>()`; they throw a `StateError` naming the fix when the engine has no such service.
- `bindWorld`, `initialize` and `dispose` became `start(ServiceContext)` and `stop()`, called by the engine. `define` and `registerProvider` work before or after the service starts. `AdsManager.initialize({consent})` is unchanged and still yours to call. Achievements, auth and leaderboards say whether they have started (`isStarted`).
- Storage: `ServiceStorage.persistent([name])` (default: `jge_engine`, the 1.x file), `.memory([name])`, `.none()`. The services that name one storage share one database, opened by the first to start and closed after the last one stops (1.x opened it three times and never closed it). A persistent database is shared by every engine in the app that names it, through just_database's `DatabaseManager`, as in 1.x.
- `GameServices.all({storage})` — the six services, as 1.x had them.

### Breaking, from 1.x
- `AdsManager`'s signals are nouns: `isInitialized` → `sdkReady`, `isInterstitialReady` → `interstitialReady`, `isRewardedReady` → `rewardedReady`, `isAppOpenReady` → `appOpenReady`.
- `AdsManager.isInterstitialAdReady`, `isRewardedAdReady` and `isAppOpenAdReady` are gone: read the signals' `value`.
- `AdsProvider.showRewardedAd()` returns a `RewardedAdResult`, `({bool shown, JustRewardItem? reward})`, instead of `JustRewardItem?`, so the manager knows whether an ad was shown.
- `Achievement` throws an `ArgumentError` unless `goal` is a positive, finite number.
- Saves are written a moment after a change, together, instead of at once (see Changed).

### Added
- `flush()` on `AchievementManager`, `CurrencyManager` and `InventoryManager`: writes what changed now.
- `InventoryItem.defaultMaxStack` (999999), the stack of an item never defined.
- `RewardedAdResult`.
- `ServiceDatabases.isFileOpen(name)`, for tests.
- An example, `example/main.dart`.

### Changed
- Changes are coalesced: a service notes what changed and writes it a quarter of a second later, one statement or two per changed achievement, currency or item, and when it stops. just_database rewrites its whole file after every statement, so 50 coins picked up in a second cost one write instead of 100.
- A failed SQL statement is a failure: just_database reports one as a result, not an exception, and the services used to read it as "no row". A save that fails is reported (`CurrencyManager: save failed for coins (…)`). A service whose saved data cannot be read reports it, saves nothing that session, and leaves the saved data as it was.
- `AchievementManager.registerProvider` on a started service disposes the old provider before it initializes the new one. A provider hears of achievements only once it is initialized; what changed before is reported to it right after.
- `AdsManager.registerProvider` also resets the ready signals: the new provider has loaded nothing.
- Sign-in, unlock and score lines are logged only in debug builds, and the player's display name never is.

### Fixed
- Saved progress no longer overwrites progress made around `start()`: an achievement defined late gets its saved state at once (every saved row is read at start), and an unlock, progress, balance or item quantity changed before the saved state was read is merged with it, then saved. Previously it was replaced in memory, and an unlock made in that window was undone.
- Two engines on one persistent storage no longer each write their own copy of the `jge_engine` file over the other's saves.
- Saving a new currency while another save ran failed with a concurrent modification, and every change rewrote every balance.
- `incrementProgress` and `setProgress` ignore, and report, amounts that are not finite. A NaN amount used to unlock the achievement.
- `AdsManager.showRewardedAd` fired `AdShownEvent`, and loaded the next ad, when no ad was shown.
- A provider whose calls throw no longer raises uncaught async errors (achievement unlocks and progress, provider changes in all four services), and an ad provider whose `dispose` or `show…` throws no longer throws at the caller.
- A balance or quantity added past the 64-bit limit wrapped to 0; it now fills up to the maximum.

### Removed
- The dependency on `just_signals`: `Signal` comes from just_game_engine.
