## 0.2.0 (unreleased)

Just Cloud Services: `just_cloud_services_flutter_sdk` 1.4.0 up to, not including, 2.0.0.

- `JustCloudAchievementProvider` sends `AchievementManager`'s unlocks and progress to Just Cloud Services' Achievements service (1.4.0) through the SDK's `JustCloudAchievements`, and, given the `manager`, brings each player's achievements back when they sign in: the device's are replaced, and another player's are locked again. Progress goes as the share of the dashboard's goal; changes to one achievement are sent at most once a second (`every`), the latest of them, and a send that failed for the network or a busy service is tried again (`tries`). `flush`, `restore`, `error` and `restoredFor` are public. Signing out through `engine.auth` sends what's waiting first.
- An achievement's reward, paid by the Economy service as it unlocks: `JustCloudAchievementProvider(economy: bridge)` reads the wallet again into the engine's managers, also after an unlock whose answer was lost, and `onReward` hears what each unlock paid.
- `JustCloudSync(keepAchievements: false)` leaves the achievements to the Achievements service, and the cloud copy of them as it is.
- `JustCloudEconomyBridge` shows the Economy service's wallet (1.4.0, the SDK's `JustCloudEconomy`) in `CurrencyManager` and `InventoryManager`: each player's balances and held items replace the device's when they sign in, items are defined with the catalog's name and max held, and `buy`, `use`, `earn`, `redeemPlay` and `redeemAppStore` put the server's answer in. `wallet`, `error` and `refresh` are public. A refresh that read before a change answered reads again.
- `JustCloudSync(keepWallet: false)` leaves the currency and inventory to the Economy service.

## 0.1.0 - 2026-12-20

Just Cloud Services: `just_cloud_services_flutter_sdk` 1.3.0 up to, not including, 2.0.0.

The game services of just_game_engine 1.x, which built them into every engine. From just_game_engine 2.0.0 they live here, and a game opts in to the ones it uses. Requires just_game_engine `^2.1.0` (the first on just_database 2.0) and Flutter 3.47.1.

- `AchievementManager`, `AuthManager`, `LeaderboardManager`, `CurrencyManager`, `InventoryManager` and `AdsManager` are `EngineService`s: list them in `EngineConfig.services` (or `engine.services.add`) and the engine starts and stops them. `engine.achievements`, `engine.auth`, `engine.leaderboard`, `engine.currency`, `engine.inventory` and `engine.ads` are getters of the extension `EngineGameServices` on `GameEngine`, over `engine.service<T>()`; they throw a `StateError` naming the fix when the engine has no such service.
- `bindWorld`, `initialize` and `dispose` became `start(ServiceContext)` and `stop()`, called by the engine. `define` and `registerProvider` work before or after the service starts. `AdsManager.initialize({consent})` is unchanged and still yours to call. Achievements, auth and leaderboards say whether they have started (`isStarted`).
- Storage: `ServiceStorage.persistent([name])` (default: `jge_engine`, the 1.x file), `.memory([name])`, `.none()`. The services that name one storage share one database, opened by the first to start and closed after the last one stops (1.x opened it three times and never closed it). A persistent database is shared by every engine in the app that names it, and by other code that opens it: just_database keeps one instance per name. The services hold a reference of their own, so code that opens and closes it through `DatabaseManager`, such as just_database's workbench, cannot close it under them. A memory database stays one engine's own (just_database knows it as `<name>-memory<n>`), and never clashes with a file of the same name.
- `GameServices.all({storage})` — the six services, as 1.x had them.
- Saves through just_database 2.0: the `jge_engine` file is in the app's support directory, and a 1.x file is copied there from the documents directory the first time it is opened (moved on Android and iOS).
- A service stopped and started again (`engine.services.remove`, then `add`) reads what was saved again, and keeps what changed while it was stopped.
- Just Cloud Services for the engine's services, in `lib/src/cloud`, now that the SDK (`just_cloud_services_flutter_sdk` 1.3.0) needs no engine: `JustCloudAuthProvider` signs players in through `AuthManager` with the SDK's `JustCloudAuth`; `JustCloudLeaderboardProvider` sends `LeaderboardManager`'s scores through `JustCloudLeaderboards`; `JustCloudAnalyticsService` starts and stops `JustCloudAnalytics` with the engine; and `JustCloudSync`, moved from the SDK, keeps the achievements, currency and inventory in the cloud. The README's "Supported Just Cloud Services versions" says which SDK versions each release works with.
- `JustCloudSync` keeps what it knows of the cloud copy (whose progress the services hold, and the copy it last loaded or saved) beside the progress, in the services' own storage, in a `jcs_sync` table; services that save nowhere keep it in memory. Progress lost with its storage is added to the player's again, never taken for progress spent.
  - Before it applies a merge, it notes what the services are about to hold, and before it sends a save, what it sends. The cloud copy names each device's last save (`saves`), so a save whose answer was lost isn't counted twice, and a merge cut short by a crash is finished from the copy the services saved.
  - When its engine stops, it sends what changed only if the cloud still has the copy it last loaded or saved; otherwise the next start merges. It never changes the services as they stop.
  - A guest whose session ended, replaced by a new guest, keeps their progress. Another player's progress, with what they hadn't saved, is kept aside on the device and given back when they sign in again (the last 8 players). Signing out through `engine.auth` (`JustCloudAuthProvider.signOut`) saves first, for up to five seconds.
  - Achievements saved but not defined yet are saved, and replaced, with the rest: the next player doesn't get them.
  - A call that would leave with another player's access token (one signing in as it goes) is refused.
  - A load that failed is tried again within `checkEvery`. Services added to the engine later are kept from the next save on. `loadedFor` and `error` are `ValueListenable`s; `error` holds any error, not only a `PlayersException`. `JustCloudSync.using` is for tests, and takes the sign-in, the data API's address and an HTTP client.

### Breaking, from 1.x
- `AdsManager`'s signals are nouns: `isInitialized` → `sdkReady`, `isInterstitialReady` → `interstitialReady`, `isRewardedReady` → `rewardedReady`, `isAppOpenReady` → `appOpenReady`.
- `AdsManager.isInterstitialAdReady`, `isRewardedAdReady` and `isAppOpenAdReady` are gone: read the signals' `value`.
- `AdsProvider.showRewardedAd()` returns a `RewardedAdResult`, `({bool shown, JustRewardItem? reward})`, instead of `JustRewardItem?`, so the manager knows whether an ad was shown.
- `Achievement` throws an `ArgumentError` unless `goal` is a positive, finite number.
- Saves are written a moment after a change, together, instead of at once (see Changed).
- Every class is `final` except the providers (`AchievementProvider`, `AuthProvider`, `LeaderboardProvider`, `AdsProvider`) and their no-op defaults, which games implement or extend.
- `AdsManager`'s signals (`consentStatus`, `sdkReady` and the ready signals) are read-only `ValueListenable`s. `AdsProvider.dispose()` returns a `Future`, and the manager's `stop()` waits for it.

### Added
- `AchievementManager.restore(id, unlocked:, progress:)` sets an achievement to a state kept elsewhere, such as a cloud save (Just Cloud Services' sync). Unlike `unlock` and `setProgress` it may lock one again and lower its progress, so a player signing in on another's device gets their own. One not defined yet gets the state when it is; one restored before the service starts wins over what was saved.
- `AchievementUnlockedEvent.restored` and `AchievementProgressUpdatedEvent.restored` say whether the change came from `restore`, so a game can leave out the toast. A restored unlock is still told to the platform provider.
- `flush()` on `AchievementManager`, `CurrencyManager` and `InventoryManager`: writes what changed now.
- `InventoryItem.defaultMaxStack` (999999), the stack of an item never defined.
- `RewardedAdResult`.
- `JustAdSize` equals another of the same width and height.
- An example, `example/main.dart`.

### Changed
- Changes are coalesced: a service notes what changed and writes it a quarter of a second later, one statement or two per changed achievement, currency or item, and when it stops. just_database saves its whole file after a statement that changes it, so 50 coins picked up in a second cost one statement instead of 50. Values are bound to the statements as parameters.
- A balance, quantity or achievement progress changed while the service starts fires its event again once merged with what was saved (10 coins added during start, with 100 saved: a `CurrencyChangedEvent` from 10 to 110), so the game shows what it comes to.
- A failed SQL statement is a failure: just_database reports one as a result, not an exception, and the services used to read it as "no row". A save that fails is reported (`CurrencyManager: save failed for coins (…)`). A service whose saved data cannot be read reports it, saves nothing that session, and leaves the saved data as it was.
- `registerProvider` on a started `AchievementManager`, `AuthManager` or `LeaderboardManager` disposes the old provider before it initializes the new one, one replacement after another: a provider is disposed only once its `initialize` has finished, one replaced before its turn is never initialized, and stopping the service waits for both. Sign-in and leaderboard calls made meanwhile wait for the new provider. A provider hears of achievements only once it is initialized; what changed before is reported to it right after.
- `AdsManager.registerProvider` also resets the ready signals: the new provider has loaded nothing. A load or an `initialize` that finishes after another provider was registered, or after the service stopped, readies nothing.
- `AdsManager.initialize` called while one is running waits for it, instead of initializing the provider again.
- `AdsManager.stop()` disposes the provider and sets `sdkReady` and the ready signals to false, instead of disposing the signals: an engine whose `initialize()` failed can be initialized again, which starts its services again, and then `initialize` starts the SDK again.
- Sign-in, unlock and score lines are logged only in debug builds, and the player's display name never is.
- `InventoryManager.define` throws an `ArgumentError` for a negative `maxStack`, in every build (`InventoryItem` asserted it, in debug builds only).
- `LeaderboardEntry.rank` is 0 when the platform didn't say.

### Fixed
- Saved progress no longer overwrites progress made around `start()`: an achievement defined late gets its saved state at once (every saved row is read at start), and an unlock, progress, balance or item quantity changed before the saved state was read is merged with it, then saved. Previously it was replaced in memory, and an unlock made in that window was undone.
- Two engines on one persistent storage no longer each write their own copy of the `jge_engine` file over the other's saves.
- Saving a new currency while another save ran failed with a concurrent modification, and every change rewrote every balance.
- `incrementProgress` and `setProgress` ignore, and report, amounts that are not finite. A NaN amount used to unlock the achievement.
- `AdsManager.showRewardedAd` fired `AdShownEvent`, and loaded the next ad, when no ad was shown.
- A provider whose calls throw no longer raises uncaught async errors (achievement unlocks and progress, provider changes in all four services), and an ad provider whose `dispose` or `show…` throws no longer throws at the caller. `AuthManager.isSignedIn`, `currentUser` and `signOut` report what the provider's `isSignedIn` or `currentUser` throws, instead of throwing it.
- A balance or quantity added past the 64-bit limit wrapped to 0; it now fills up to the maximum.

### Removed
- The dependency on `just_signals`: `Signal` comes from just_game_engine.
