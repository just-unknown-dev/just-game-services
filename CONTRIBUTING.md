# Contributing to Just Game Services

Thank you for your interest in contributing to **Just Game Services**. Bug fixes, features, tests and documentation are all welcome.

---

## Table of Contents

- [Code of Conduct](#code-of-conduct)
- [Reporting Bugs and Suggesting Features](#reporting-bugs-and-suggesting-features)
- [Development Setup](#development-setup)
- [Working Against Unpublished Dependencies](#working-against-unpublished-dependencies)
- [How the Package Fits Together](#how-the-package-fits-together)
- [Running the Tests](#running-the-tests)
- [Coding Guidelines](#coding-guidelines)
- [Submitting a Pull Request](#submitting-a-pull-request)
- [Commit Message Convention](#commit-message-convention)
- [License](#license)

---

## Code of Conduct

This project follows our [Code of Conduct](CODE_OF_CONDUCT.md). By taking part you agree to its terms. Please report unacceptable behaviour to the maintainers.

---

## Reporting Bugs and Suggesting Features

Before opening an issue, search the [existing issues](https://github.com/just-unknown-dev/just-game-services/issues) and check that the problem happens on the latest version.

A bug report should have:

- a clear title;
- steps to reproduce, and what you expected instead of what happened;
- the output of `flutter --version`, and the platform (Android, iOS, Linux, macOS, Windows, web);
- which services the engine has, and how they got there: `EngineConfig.services`, `engine.services.add`, or `GameServices.all`;
- for a saving bug, the `ServiceStorage` each service uses (`persistent`, `memory` or `none`, and the name), and whether the saved progress was written by just_game_engine 1.x or by this package;
- the `debugPrint` lines the services wrote: they start with the class name (`CurrencyManager: save failed …`) or with `GameServices:`;
- for a sign-in, leaderboard, achievement or ads bug, the provider you registered, and whether the bug also happens with the default no-op provider;
- for an ads bug, whether and when the game called `AdsManager.initialize`, and with what `ConsentConfig`.

If the bug goes away with the no-op provider, it is in the provider: report it to the package that provides it. When a service starts or stops, `engine.services.add` and `remove`, and the `StateError` for a missing service are `just_game_engine`'s: report those in [just-game-engine](https://github.com/just-unknown-dev/just-game-engine/issues). A database that fails to open or loses data the services wrote correctly belongs to `just_database`.

For a feature, open an issue labelled **`enhancement`** that describes the problem it solves and how it should behave. The package's scope is the services a game adds to its engine (achievements, sign-in, leaderboards, a currency wallet, an inventory and ads), the storage they share, and the provider interfaces that connect them to a platform. Talking to a platform SDK (Play Games, Game Center, an ad network) is a provider's job, in its own package. Starting and stopping services is `just_game_engine`'s. A change to what the services save affects every player's saved progress, so open the issue first and agree the approach before you write it.

---

## Development Setup

| Tool | Minimum version |
|------|-----------------|
| Dart | 3.11.0 |
| Flutter | 3.47.1 |

`just_game_engine` 2.1.0 is made for Flutter 3.47 (3.47.1 or newer); see "Flutter versions" in its README. CI tests on Flutter 3.47.9.

You work on the package and its tests; `example/main.dart` shows the services in an engine. To try a change in a real game, add the package to a Flutter app as a path dependency (`path: ../just_game_services`) and list the services in `EngineConfig.services`.

```bash
git clone https://github.com/just-unknown-dev/just-game-services.git just_game_services
cd just_game_services
flutter pub get
flutter test
```

If you're working from the Just engine monorepo, run every command from `packages/just_game_services`.

---

## Working Against Unpublished Dependencies

The package's `just_*` dependencies are `just_game_engine`, `just_database` and `just_cloud_services_flutter_sdk`; `http` and `meta` come from pub.dev too. When a change needs an unreleased version of one of them, check it out next to this repository and point this package at it with a `pubspec_overrides.yaml` in the repository root:

```yaml
# pubspec_overrides.yaml: local only, never commit it.
dependency_overrides:
  just_game_engine:
    path: ../just_game_engine
```

Then run `flutter pub get`. Pub reads overrides only from the package you run it in, so if the engine checkout needs versions of its own `just_*` dependencies that are not published yet, add those too. The monorepo's file shows the full set (`just_signals`, `just_database`, `just_physics_engine`, `just_graphics_engine` and the rest). `.gitignore` keeps the file out of commits. Delete it (or the entry) and run `flutter pub get` again to go back to the published version.

Do not change `pubspec.yaml` to a path dependency. If your pull request needs a version of `just_game_engine`, `just_database` or `just_cloud_services_flutter_sdk` that is not published yet, say so in the pull request: this package can only be released after it. The SDK sits in `JustCloudServices/just_cloud_services_flutter_sdk` beside the engine workspace (`path: ../../../../JustCloudServices/just_cloud_services_flutter_sdk` from the monorepo's `packages/just_game_services`).

**Supported Just Cloud Services versions.** Three places state which SDK versions a release works with, and they change together: the `just_cloud_services_flutter_sdk` range in `pubspec.yaml`, the README's "Supported Just Cloud Services versions" table (a row per release line), and a `Just Cloud Services:` line at the top of every CHANGELOG entry. Raise the range only after the tests pass against the new SDK version; a new major version of the SDK needs a new row.

No other Just package depends on this one: games add it themselves. It builds on `EngineService`, `ServiceContext` and `engine.services` from `just_game_engine`, so a change there can need one here. If you change the public API, say in the pull request what games will need.

---

## How the Package Fits Together

`lib/src/` has one folder per feature, in four layers. A feature imports only its own layer or below, and the six services import nothing of each other:

1. `storage/`, `providers/`
2. `achievements/`, `ads/`, `auth/`, `currency/`, `inventory/`, `leaderboards/`
3. `cloud/`
4. `core/`

| Folder | Contents |
|--------|----------|
| `lib/src/storage/` | `ServiceStorage` and `ServiceDatabases`: where the services save, one shared database per storage. `ServiceStore` (internal): what a saving service holds while it runs, its checked statements and its coalesced writes. Only this folder imports `just_database` |
| `lib/src/providers/` | `ProviderLifecycle` (internal): how achievements, sign-in and leaderboards start, replace and stop their platform provider, one call at a time. The public library does not export this folder |
| `lib/src/achievements/` | `AchievementManager`, `Achievement`, `AchievementProvider` and the achievement events |
| `lib/src/auth/` | `AuthManager`, `AuthUser`, `AuthProvider` and the sign-in events |
| `lib/src/leaderboards/` | `LeaderboardManager`, `LeaderboardDefinition`, `LeaderboardEntry`, `LeaderboardProvider` and `LeaderboardScoreSubmittedEvent` |
| `lib/src/currency/` | `CurrencyManager` and `CurrencyChangedEvent` |
| `lib/src/inventory/` | `InventoryManager`, `InventoryItem` and `InventoryItemChangedEvent` |
| `lib/src/ads/` | `AdsManager`, `AdsProvider`, the ad types (`BannerAdConfig`, `ConsentConfig`, `RewardedAdResult`, …) and the ad events |
| `lib/src/cloud/` | Just Cloud Services for the services: `JustCloudAuthProvider`, `JustCloudLeaderboardProvider`, `JustCloudAnalyticsService` and `JustCloudSync`, over `just_cloud_services_flutter_sdk`'s public library. Only this folder imports the SDK |
| `lib/src/core/` | `EngineGameServices` (`engine.achievements`, `engine.currency` and the rest) and `GameServices.all`: the composition root |
| `test/` | One folder per feature, as in `lib/src/`; `test/support/services_harness.dart`, what the tests share; `test/library_layout_test.dart`, the layout rules |

A few rules hold the package together. Keep them:

- **Every service is an `EngineService`.** The engine calls `start(ServiceContext)` while it initializes, or at once for a service added later with `engine.services.add`, and `stop()` while it disposes. A service never starts itself, and it must not touch the world after `stop()`. `EngineGameServices` finds each one by type (`engine.service<T>()`), so asking for a missing one throws the engine's `StateError`, which names the fix.
- **A broken storage or provider never stops the game.** A throw from `start` fails `engine.initialize()`, so each service catches what its database and provider throw, reports it, and carries on in memory. Every call to a provider is guarded, the ones not waited for too, so none raises an uncaught error; so are the provider's getters (`AuthProvider.isSignedIn`).
- **Events only while started.** Services fire `GameEvent`s through `ServiceContext.events`, which reads the world on each call. They keep the context only between `start` and `stop` (`_context?.events.fire`), so nothing fires after `stop`. Never keep the world itself.
- **One database per storage.** A service that saves goes through a `ServiceStore`. It opens the database with `ServiceDatabases.acquire` and lets go with `release`, and the last service to let go closes it. Never open a `JustDatabase` anywhere else. `ServiceDatabases` lives in the engine's context and holds one reference per storage, opened with `JustDatabase.open` and released with `close()`. just_database keeps one instance per database name in the app and counts its openers, so every engine that names a persistent database gets the same one, and it closes when the last opener lets go. (Two copies of one file would each write the whole file, and the last to write would undo the other's saves.) Never open it through `DatabaseManager`: that holds a single reference that anyone, such as just_database's workbench, can release. Because just_database shares by name, a memory database is opened as `<name>-memory<n>`, so it stays one engine's own and never clashes with a file of the same name.
- **Check every statement.** just_database reports a failed statement as a result, not an exception. Run SQL only through `ServiceStore.execute` and `ServiceStore.query`, which throw a `StateError` naming the failure. Read with `query`: just_database saves its file after an `execute` that changes it.
- **Write changes together.** just_database saves its whole file after a statement that changes it. A service calls `ServiceStore.markChanged(id)` for what changed; the store writes the ids noted a moment later (`ServiceStore.flushDelay`), at `flush()` or at `close()`, one after another, each through the service's `save`, which writes the id's current value.
- **Keep what changed before the load.** A service may be changed before it has read what was saved: before it starts, or while it starts. When it reads the saved state, it merges: what was added counts on top of the saved, what was set replaces it, an unlock stays. A value the merge changes fires its event again, so the game hears what it comes to. A service whose saved state cannot be read saves nothing that session (`ServiceStore.abandon`), so it never writes over what it could not read.
- **Saved progress must keep loading.** `ServiceStorage.persistent()` saves to the `jge_engine` database, the file just_game_engine 1.x used, so players' progress carries over. Never rename the database, a table (`jge_achievements`, `jge_currency`, `jge_inventory`) or a column. Tables are made with `CREATE TABLE IF NOT EXISTS`, which leaves a table a player already has as it is, so a new column also needs a way to reach those tables.
- **Platforms plug in through providers.** `AchievementProvider`, `AuthProvider`, `LeaderboardProvider` and `AdsProvider` are interfaces with no-op defaults (`NoOpAchievementProvider` and the rest), so every service works with no platform at all. Platform SDK code goes in a provider in its own package, never here. Just Cloud Services, the engine's own cloud, is the one exception: `cloud/` connects its SDK, which itself needs no engine. `registerProvider` works before or after the service starts. Achievements, sign-in and leaderboards start, replace and stop their provider only through `ProviderLifecycle`, so a provider is never disposed before its initialize has finished, and calls to it wait for one still starting. Starting `AdsManager` only connects it to the engine: the game calls `AdsManager.initialize` itself, with its consent settings. A service may be started again after it stops (an engine whose `initialize()` failed can be initialized again), so `stop()` leaves it ready to start.
- **`GameServices.all` is the six services.** It returns them all, saving to the one storage passed in, and `test/core/game_services_test.dart` checks the list and its order.

---

## Running the Tests

Run every command from the repository root.

```bash
# The whole suite.
flutter test

# One feature.
flutter test test/currency
```

The tests build real engines through `engineWith` (`test/support/services_harness.dart`), which initializes an `Engine` with the given services and disposes it after the test. Each service's folder covers what it does, its events, its provider, what it saves and reads back, changes made before it starts, and a statement that fails. `test/storage/` covers the shared databases and `ServiceStore`; `test/core/` the engine getters and `GameServices.all`; `test/library_layout_test.dart` the layout rules above.

**Writing tests.** Use `memory` (`ServiceStorage.memory('just_game_services_test')`) or `ServiceStorage.none()`. A test of persistent storage calls `useTemporaryFolders()`, which points the app's support and documents folders at temporary ones, and names its storage with `newPersistentStorage()`; never use the default `jge_engine`. A memory database lasts only while it is open: `contextWithSaved` makes a context whose database holds an earlier session's rows (the 1.x tables are `achievementsTable`, `currencyTable` and `inventoryTable`), and `rowsOf` reads what a service saved, after its `flush()`. To check what a service reports, use `captureLog`, which keeps the `debugPrint` lines containing a text and puts `debugPrint` back after the test. A persistent database's `close()` waits for its file to be written, so a test reads it back after the engine is disposed without waiting.

---

## Coding Guidelines

- **Formatting.** Code is formatted with `dart format`. This must report no changes:

  ```bash
  dart format --output=none --set-exit-if-changed lib test example
  ```

- **Analysis.** `flutter analyze` must report no issues at all: no errors, warnings or infos. The rules are in `analysis_options.yaml`: `flutter_lints`, plus `avoid_relative_lib_imports` and `public_member_api_docs`, and using a `@visibleForTesting` member outside tests is a warning.
- **No `dart:io` or `dart:html`.** Nothing in `lib/` imports them; keep it that way, so the package builds wherever the engine does. Platform checks belong in a provider or in the game, as the `AdsManager` doc example shows.
- **Errors.** Report a failure with `debugPrint`, starting with the class name (`CurrencyManager: save failed for coins (…)`), and carry on. The tests look for these lines. Log what is not a failure (an unlock, a sign-in) only `if (kDebugMode)`, and never a player's name.
- **SQL.** A value, such as an id from the game or a balance, goes into SQL only as a parameter (`?`, bound by `ServiceStore.execute`), never pasted into the statement.
- **No process-wide state**, but one. State belongs to a service instance, or, for the shared databases, to the engine's context. A service belongs to one engine. just_database itself shares persistent databases across the app; the package's one static is the counter that numbers memory databases.
- **Documentation.** Give every public API you add a `///` doc comment (`public_member_api_docs` checks). Describe user-visible changes in [CHANGELOG.md](CHANGELOG.md), and update [README.md](README.md) if the public API changes.
- **Tests.** Add or update tests for any behaviour you change. A bug fix comes with a test that fails without it.
- **Dependencies.** Do not add a dependency without discussing it in an issue first.
- **Structure.** Match the existing folders under `lib/src/`, and their layers (above). Each folder has a library that exports it (`achievements/achievements.dart`, `ads/ads.dart`, …), and `lib/just_game_services.dart` exports those. A file no barrel exports marks its declarations `@internal` (`storage/service_store.dart`), and so does one in `providers/`, whose barrel the public library does not export. Other code imports that library, not files under `lib/src/`. `test/library_layout_test.dart` checks all of this.

---

## Submitting a Pull Request

1. Create a topic branch from `main`:
   ```bash
   git checkout -b fix/inventory-save-on-stop
   ```
2. Make your change, following the [Coding Guidelines](#coding-guidelines).
3. Check that everything passes:
   ```bash
   dart format --output=none --set-exit-if-changed lib test example
   flutter analyze
   flutter test
   ```
4. Commit with a [conventional commit message](#commit-message-convention).
5. Push to your fork and open a pull request against `main`. Say what changed and why. List any unpublished `just_game_engine` version it needs, and say what it changes for games: the public API, or what the services save.
6. Answer review feedback.

Small pull requests are easier to review.

---

## Commit Message Convention

We use [Conventional Commits](https://www.conventionalcommits.org/):

```
<type>(<scope>): <short summary>
```

| Type | When to use |
|------|-------------|
| `feat` | New feature |
| `fix` | Bug fix |
| `docs` | Documentation only |
| `refactor` | Code change that neither fixes a bug nor adds a feature |
| `perf` | Performance improvement |
| `test` | Adding or updating tests |
| `chore` | Build process, tooling, dependencies |

Use the area as the scope: `achievements`, `auth`, `leaderboards`, `currency`, `inventory`, `ads`, `storage`, `providers` or `core`. Mark a change that breaks the public API or what players have saved with `!` and a `BREAKING CHANGE:` footer.

**Examples:**
```
fix(currency): save only the balance that changed
feat(inventory): fire an event when an item reaches its max stack
docs(readme): show ServiceStorage.memory for tests
```

---

## License

By contributing to Just Game Services you agree that your contributions will be licensed under the [BSD-3-Clause License](LICENSE).
