// Achievements: unlocking, progress, saving, and a platform provider.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';
import 'package:just_game_services/src/storage/service_databases.dart';

import '../support/services_harness.dart';

class _Provider implements AchievementProvider {
  _Provider({this.fails = false});

  /// Whether every call throws.
  final bool fails;
  final List<String> calls = [];

  Future<void> _call(String call) async {
    calls.add(call);
    if (fails) throw StateError('$call: offline');
  }

  @override
  Future<void> initialize() => _call('initialize');

  @override
  Future<void> unlockAchievement(String id) => _call('unlock $id');

  @override
  Future<void> reportProgress(String id, double percentComplete) =>
      _call('progress $id $percentComplete');

  @override
  Future<void> dispose() => _call('dispose');
}

/// A provider that runs [onInitialize] while it initializes.
class _RegisteringProvider extends _Provider {
  _RegisteringProvider(this.onInitialize);

  final void Function() onInitialize;

  @override
  Future<void> initialize() async {
    await super.initialize();
    onInitialize();
  }
}

/// A provider whose initialize waits for [gate].
class _SlowProvider extends _Provider {
  _SlowProvider(this.gate);

  final Completer<void> gate;

  @override
  Future<void> initialize() async {
    calls.add('initialize');
    await gate.future;
  }
}

/// A service that runs [onStart] as it starts: listed before another, it
/// sees that one start.
class _Hook implements EngineService {
  _Hook(this.onStart);

  final void Function(ServiceContext context) onStart;

  @override
  Future<void> start(ServiceContext context) async => onStart(context);

  @override
  Future<void> stop() async {}
}

Achievement _firstWin() =>
    Achievement(id: 'first_win', name: 'First Win', description: '');

Achievement _coins({double goal = 100}) => Achievement(
  id: 'coins',
  name: 'Coins',
  description: '',
  type: AchievementType.progress,
  goal: goal,
);

/// Saved rows, as an earlier session left them.
const _saved = [
  achievementsTable,
  "INSERT INTO jge_achievements (id, unlocked, progress) "
      "VALUES ('coins', 0, 40.0)",
  "INSERT INTO jge_achievements (id, unlocked, progress) "
      "VALUES ('first_win', 1, 0.0)",
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<Map<String, dynamic>>> saved(Engine engine) async {
    await engine.achievements.flush();
    return rowsOf(engine, memory, 'jge_achievements');
  }

  test('unlocking fires the event once, and tells the provider', () async {
    final provider = _Provider();
    final engine = await engineWith([
      AchievementManager(storage: memory)
        ..define(_firstWin())
        ..registerProvider(provider),
    ]);
    final unlocked = <String>[];
    engine.world.events.on<AchievementUnlockedEvent>((e) => unlocked.add(e.id));

    engine.achievements.unlock('first_win');
    engine.achievements.unlock('first_win');
    engine.achievements.unlock('missing');
    await pumpEventQueue();
    expect(unlocked, ['first_win']);
    expect(provider.calls, ['initialize', 'unlock first_win']);
    expect(engine.achievements.unlocked.map((a) => a.id), ['first_win']);
    expect(await saved(engine), [
      {'id': 'first_win', 'unlocked': 1, 'progress': 0.0},
    ]);
  });

  test('progress counts up to the goal, then unlocks', () async {
    final engine = await engineWith([
      AchievementManager(storage: memory)..define(_coins(goal: 10)),
    ]);
    final percents = <double>[];
    final unlocked = <String>[];
    engine.world.events
      ..on<AchievementProgressUpdatedEvent>(
        (e) => percents.add(e.percentComplete),
      )
      ..on<AchievementUnlockedEvent>((e) => unlocked.add(e.id));

    engine.achievements.incrementProgress('coins', 4);
    final coins = engine.achievements.getAchievement('coins')!;
    expect(coins.progress, 4);
    expect(coins.percentComplete, 40);
    expect(unlocked, isEmpty);

    engine.achievements.incrementProgress('coins', 10);
    expect(coins.progress, 10, reason: 'kept to the goal');
    expect(coins.isUnlocked, isTrue);
    expect(percents, [40, 100]);
    expect(unlocked, ['coins']);

    engine.achievements.incrementProgress('coins', 1);
    expect(percents, [40, 100], reason: 'unlocked: no more progress');
    expect(await saved(engine), [
      {'id': 'coins', 'unlocked': 1, 'progress': 10.0},
    ]);
  });

  test('setProgress replaces the progress, kept from 0 to the goal', () async {
    final engine = await engineWith([
      AchievementManager(storage: memory)..define(_coins(goal: 10)),
    ]);
    engine.achievements.setProgress('coins', 6);
    expect(engine.achievements.getAchievement('coins')!.progress, 6);
    engine.achievements.setProgress('coins', -3);
    expect(engine.achievements.getAchievement('coins')!.progress, 0);
    engine.achievements.setProgress('coins', 15);
    expect(engine.achievements.getAchievement('coins')!.isUnlocked, isTrue);
    expect(engine.achievements.getAchievement('coins')!.progress, 10);
  });

  test(
    'progress on a boolean, unknown or unlocked achievement does nothing',
    () async {
      final engine = await engineWith([
        AchievementManager(storage: memory)..define(_firstWin()),
      ]);
      final events = <GameEvent>[];
      engine.world.events.on<AchievementProgressUpdatedEvent>(events.add);
      engine.achievements
        ..incrementProgress('first_win', 1)
        ..setProgress('first_win', 1)
        ..incrementProgress('missing', 1);
      expect(
        engine.achievements.getAchievement('first_win')!.isUnlocked,
        false,
      );
      expect(events, isEmpty);
      expect(await saved(engine), isEmpty);
    },
  );

  test(
    'progress that is not a finite number is reported and ignored',
    () async {
      final engine = await engineWith([
        AchievementManager(storage: memory)..define(_coins()),
      ]);
      final log = captureLog('ignored progress');
      engine.achievements
        ..incrementProgress('coins', 3)
        ..incrementProgress('coins', double.nan)
        ..setProgress('coins', double.infinity)
        ..incrementProgress('coins', double.negativeInfinity);
      final coins = engine.achievements.getAchievement('coins')!;
      expect(coins.progress, 3);
      expect(coins.percentComplete, 3);
      expect(log, hasLength(3));
      expect(await saved(engine), [
        {'id': 'coins', 'unlocked': 0, 'progress': 3.0},
      ]);
    },
  );

  test('what was saved is read back', () async {
    final context = await contextWithSaved(memory, _saved);
    final engine = Engine(
      context: context,
      config: EngineConfig(
        services: [
          AchievementManager(storage: memory)
            ..define(_coins())
            ..define(_firstWin()),
        ],
      ),
    );
    addTearDown(engine.dispose);
    await engine.initialize();
    expect(engine.achievements.getAchievement('coins')!.progress, 40);
    expect(engine.achievements.getAchievement('first_win')!.isUnlocked, true);
  });

  test('one defined after start gets its saved progress at once', () async {
    final context = await contextWithSaved(memory, _saved);
    final engine = await engineWith([
      AchievementManager(storage: memory),
    ], context: context);

    engine.achievements.define(_coins());
    expect(engine.achievements.getAchievement('coins')!.progress, 40);
    engine.achievements.define(_firstWin());
    expect(engine.achievements.getAchievement('first_win')!.isUnlocked, true);
  });

  test(
    'progress right after a late define counts on top of the saved',
    () async {
      final context = await contextWithSaved(memory, _saved);
      final engine = await engineWith([
        AchievementManager(storage: memory),
      ], context: context);

      // The same frame: define, then progress.
      engine.achievements
        ..define(_coins())
        ..incrementProgress('coins', 5);
      await pumpEventQueue();
      expect(engine.achievements.getAchievement('coins')!.progress, 45);
      expect(await saved(engine), [
        {'id': 'coins', 'unlocked': 0, 'progress': 45.0},
        {'id': 'first_win', 'unlocked': 1, 'progress': 0.0},
      ]);
    },
  );

  test('changes made before start are kept, not overwritten', () async {
    final context = await contextWithSaved(memory, _saved);
    final manager = AchievementManager(storage: memory)
      ..define(_coins())
      ..define(_firstWin())
      ..define(Achievement(id: 'speed', name: 'Speed', description: ''))
      // Made before the service has read what was saved.
      ..incrementProgress('coins', 5)
      ..unlock('speed');
    final engine = await engineWith([manager], context: context);

    expect(engine.achievements.getAchievement('coins')!.progress, 45);
    expect(engine.achievements.getAchievement('first_win')!.isUnlocked, true);
    expect(engine.achievements.getAchievement('speed')!.isUnlocked, true);
    expect(await saved(engine), [
      {'id': 'coins', 'unlocked': 0, 'progress': 45.0},
      {'id': 'first_win', 'unlocked': 1, 'progress': 0.0},
      {'id': 'speed', 'unlocked': 1, 'progress': 0.0},
    ]);
  });

  test(
    'an unlock made before start stays unlocked over the saved row',
    () async {
      final context = await contextWithSaved(memory, [
        achievementsTable,
        "INSERT INTO jge_achievements (id, unlocked, progress) "
            "VALUES ('first_win', 0, 0.0)",
      ]);
      final manager = AchievementManager(storage: memory)
        ..define(_firstWin())
        ..unlock('first_win');
      final engine = await engineWith([manager], context: context);
      final unlocked = <String>[];
      engine.world.events.on<AchievementUnlockedEvent>(
        (e) => unlocked.add(e.id),
      );

      expect(engine.achievements.getAchievement('first_win')!.isUnlocked, true);
      engine.achievements.unlock('first_win');
      expect(unlocked, isEmpty, reason: 'it was unlocked already');
      expect(await saved(engine), [
        {'id': 'first_win', 'unlocked': 1, 'progress': 0.0},
      ]);
    },
  );

  test('setProgress made before start replaces what was saved', () async {
    final context = await contextWithSaved(memory, _saved);
    final manager = AchievementManager(storage: memory)
      ..define(_coins())
      ..setProgress('coins', 12);
    final engine = await engineWith([manager], context: context);
    expect(engine.achievements.getAchievement('coins')!.progress, 12);
    expect((await saved(engine)).first, {
      'id': 'coins',
      'unlocked': 0,
      'progress': 12.0,
    });
  });

  test('progress before start that reaches the goal with the saved unlocks '
      'it once started', () async {
    final context = await contextWithSaved(memory, _saved);
    final provider = _Provider();
    final manager = AchievementManager(storage: memory)
      ..define(_coins(goal: 42))
      ..registerProvider(provider)
      ..incrementProgress('coins', 3);
    final engine = await engineWith([manager], context: context);
    final coins = engine.achievements.getAchievement('coins')!;
    expect(coins.isUnlocked, isTrue);
    expect(coins.progress, 42);
    expect(provider.calls, [
      'initialize',
      'progress coins 100.0',
      'unlock coins',
    ]);
  });

  test('the provider hears of changes made before start once it is '
      'initialized, and not of unlocks saved before', () async {
    final context = await contextWithSaved(memory, _saved);
    final provider = _Provider();
    final manager = AchievementManager(storage: memory)
      ..define(_firstWin())
      ..define(Achievement(id: 'speed', name: 'Speed', description: ''))
      ..registerProvider(provider)
      ..unlock('first_win')
      ..unlock('speed');
    expect(provider.calls, isEmpty);
    await engineWith([manager], context: context);
    expect(provider.calls, ['initialize', 'unlock speed']);
  });

  test(
    'a provider registered while the saves are read is started once',
    () async {
      final context = await contextWithSaved(memory, _saved);
      final first = _Provider();
      final second = _Provider();
      final manager = AchievementManager(storage: memory)
        ..define(_coins(goal: 42))
        ..registerProvider(first)
        // With the saved 40, this unlocks it while the saves are read.
        ..incrementProgress('coins', 3);
      final hook = _Hook(
        (context) => context.events.on<AchievementUnlockedEvent>(
          (_) => manager.registerProvider(second),
        ),
      );
      await engineWith([hook, manager], context: context);
      expect(first.calls, isEmpty, reason: 'replaced before it started');
      expect(second.calls, [
        'initialize',
        'progress coins 100.0',
        'unlock coins',
      ]);
    },
  );

  test(
    'a provider registered while one initializes is the one started',
    () async {
      final second = _Provider();
      late final AchievementManager manager;
      final first = _RegisteringProvider(
        () => manager.registerProvider(second),
      );
      manager = AchievementManager(storage: memory)..registerProvider(first);
      await engineWith([manager]);
      expect(first.calls, ['initialize', 'dispose']);
      expect(second.calls, ['initialize']);
    },
  );

  test('redefining an achievement keeps its progress', () async {
    final engine = await engineWith([
      AchievementManager(storage: memory)..define(_coins()),
    ]);
    engine.achievements.incrementProgress('coins', 30);
    engine.achievements.define(_coins(goal: 20));
    final coins = engine.achievements.getAchievement('coins')!;
    expect(coins.goal, 20);
    expect(coins.progress, 20, reason: 'kept to the new goal');
    expect(engine.achievements.all, hasLength(1));
  });

  test('a provider registered after start replaces the old one', () async {
    final first = _Provider();
    final second = _Provider();
    final engine = await engineWith([
      AchievementManager(storage: memory)..registerProvider(first),
    ]);
    engine.achievements.registerProvider(second);
    await pumpEventQueue();
    expect(first.calls, ['initialize', 'dispose']);
    expect(second.calls, ['initialize']);
    await engine.dispose();
    expect(second.calls, ['initialize', 'dispose']);
  });

  test('a provider that throws is reported, never thrown', () async {
    final log = captureLog('provider');
    final engine = await engineWith([
      AchievementManager(storage: memory)
        ..define(_firstWin())
        ..define(_coins())
        ..registerProvider(_Provider(fails: true)),
    ]);
    engine.achievements
      ..incrementProgress('coins', 1)
      ..unlock('first_win')
      ..registerProvider(_Provider(fails: true));
    await pumpEventQueue();
    expect(engine.achievements.getAchievement('first_win')!.isUnlocked, true);
    for (final what in ['init', 'progress', 'unlock', 'dispose']) {
      expect(
        log,
        contains(startsWith('AchievementManager: provider $what failed')),
      );
    }
  });

  test('a save that fails is reported', () async {
    // A table that refuses the row: a column the services do not write.
    final context = await contextWithSaved(memory, [
      'CREATE TABLE jge_achievements (id TEXT PRIMARY KEY NOT NULL, '
          'unlocked INTEGER NOT NULL DEFAULT 0, '
          'progress REAL NOT NULL DEFAULT 0.0, extra TEXT NOT NULL)',
    ]);
    final engine = await engineWith([
      AchievementManager(storage: memory)..define(_firstWin()),
    ], context: context);
    final log = captureLog('failed');
    engine.achievements.unlock('first_win');
    await engine.achievements.flush();
    expect(log, [
      allOf(
        startsWith('AchievementManager: save failed for first_win'),
        contains('NOT NULL'),
      ),
    ]);
  });

  test('saved achievements that cannot be read are not written over', () async {
    // A table without the progress column: the read fails.
    final context = await contextWithSaved(memory, [
      'CREATE TABLE jge_achievements (id TEXT PRIMARY KEY NOT NULL, '
          'unlocked INTEGER NOT NULL DEFAULT 0)',
      "INSERT INTO jge_achievements (id, unlocked) VALUES ('first_win', 1)",
    ]);
    final log = captureLog('AchievementManager: ');
    final engine = await engineWith([
      AchievementManager(storage: memory)..define(_firstWin()),
    ], context: context);
    expect(log, [
      startsWith('AchievementManager: load failed, nothing is saved'),
    ]);
    engine.achievements.unlock('first_win');
    await engine.achievements.flush();
    expect(
      log.where((l) => l.contains('save failed')),
      isEmpty,
      reason: 'no save was tried',
    );
    expect(await rowsOf(engine, memory, 'jge_achievements'), [
      {'id': 'first_win', 'unlocked': 1},
    ]);
  });

  test('a database closed under it is reported when it saves', () async {
    final engine = await engineWith([
      AchievementManager(storage: memory)..define(_firstWin()),
    ]);
    final databases = ServiceDatabases.of(engine.context);
    final db = await databases.acquire(memory);
    addTearDown(() => databases.release(memory));
    final log = captureLog('failed');
    await db!.close();

    engine.achievements.unlock('first_win');
    await engine.achievements.flush();
    expect(log, [startsWith('AchievementManager: save failed for first_win')]);
  });

  test('progress made while it starts is told to the game once merged '
      'with the saved', () async {
    final context = await contextWithSaved(memory, _saved);
    final engine = await engineWith([], context: context);
    final percents = <double>[];
    engine.world.events.on<AchievementProgressUpdatedEvent>(
      (e) => percents.add(e.percentComplete),
    );
    final manager = AchievementManager(storage: memory)..define(_coins());
    final starting = engine.services.add(manager);
    manager.incrementProgress('coins', 5);
    await starting;

    expect(manager.getAchievement('coins')!.progress, 45);
    expect(percents, [5.0, 45.0]);
  });

  test(
    'a provider is disposed only once its initialize has finished',
    () async {
      final first = _Provider();
      final gate = Completer<void>();
      final second = _SlowProvider(gate);
      final third = _Provider();
      final engine = await engineWith([
        AchievementManager(storage: memory)..registerProvider(first),
      ]);
      engine.achievements.registerProvider(second);
      await pumpEventQueue();
      engine.achievements.registerProvider(third);
      await pumpEventQueue();
      expect(second.calls, ['initialize']);
      expect(third.calls, isEmpty, reason: 'it waits for the second');

      gate.complete();
      await pumpEventQueue();
      expect(first.calls, ['initialize', 'dispose']);
      expect(second.calls, ['initialize', 'dispose']);
      expect(third.calls, ['initialize']);
    },
  );

  test('a provider replaced before its turn is never started', () async {
    final first = _Provider();
    final second = _Provider();
    final third = _Provider();
    final engine = await engineWith([
      AchievementManager(storage: memory)..registerProvider(first),
    ]);
    engine.achievements
      ..registerProvider(second)
      ..registerProvider(third);
    await pumpEventQueue();
    expect(first.calls, ['initialize', 'dispose']);
    expect(second.calls, isEmpty);
    expect(third.calls, ['initialize']);
  });

  test('stopping while a provider starts disposes it once it has', () async {
    final gate = Completer<void>();
    final slow = _SlowProvider(gate);
    final engine = await engineWith([AchievementManager(storage: memory)]);
    engine.achievements
      ..define(_firstWin())
      ..registerProvider(slow)
      ..unlock('first_win');
    await pumpEventQueue();
    final disposing = engine.dispose();
    await pumpEventQueue();
    expect(slow.calls, ['initialize']);

    gate.complete();
    await disposing;
    expect(
      slow.calls,
      ['initialize', 'dispose'],
      reason:
          'never told of '
          'the unlock: it was stopped as it became ready',
    );
  });

  test('an engine that initializes again starts the provider again', () async {
    final provider = _Provider();
    var fail = true;
    final engine = Engine(
      config: EngineConfig(
        services: [
          AchievementManager(storage: memory)
            ..define(_firstWin())
            ..registerProvider(provider),
          _Hook((_) {
            if (fail) throw StateError('not this time');
          }),
        ],
      ),
    );
    addTearDown(engine.dispose);
    await expectLater(engine.initialize(), throwsA(isA<EngineInitException>()));
    expect(provider.calls, ['initialize', 'dispose']);

    fail = false;
    await engine.initialize();
    engine.achievements.unlock('first_win');
    await pumpEventQueue();
    expect(provider.calls, [
      'initialize',
      'dispose',
      'initialize',
      'unlock first_win',
    ]);
  });

  group('restore', () {
    test('sets the state from elsewhere, firing events marked restored, and '
        'still tells the provider', () async {
      final provider = _Provider();
      final engine = await engineWith([
        AchievementManager(storage: memory)
          ..define(_coins())
          ..define(_firstWin())
          ..registerProvider(provider),
      ]);
      final events = <String>[];
      engine.world.events
        ..on<AchievementUnlockedEvent>(
          (e) => events.add('unlocked ${e.id} restored ${e.restored}'),
        )
        ..on<AchievementProgressUpdatedEvent>(
          (e) => events.add(
            'progress ${e.id} ${e.percentComplete} '
            'restored ${e.restored}',
          ),
        );

      engine.achievements
        ..restore('first_win', unlocked: true, progress: 0)
        ..restore('coins', unlocked: false, progress: 30);
      await pumpEventQueue();
      expect(events, [
        'unlocked first_win restored true',
        'progress coins 30.0 restored true',
      ]);
      expect(provider.calls, [
        'initialize',
        'unlock first_win',
        'progress coins 30.0',
      ]);
      expect(await saved(engine), [
        {'id': 'coins', 'unlocked': 0, 'progress': 30.0},
        {'id': 'first_win', 'unlocked': 1, 'progress': 0.0},
      ]);

      // The same state again: nothing to tell.
      events.clear();
      engine.achievements.restore('coins', unlocked: false, progress: 30);
      expect(events, isEmpty);
      // Plain unlocks still say they're not restored.
      engine.achievements.incrementProgress('coins', 70);
      expect(events, [
        'progress coins 100.0 restored false',
        'unlocked coins restored false',
      ]);
    });

    test('may lock again and lower progress, for another player', () async {
      final context = await contextWithSaved(memory, _saved);
      final engine = await engineWith([
        AchievementManager(storage: memory)
          ..define(_coins())
          ..define(_firstWin()),
      ], context: context);
      final unlocked = <String>[];
      engine.world.events.on<AchievementUnlockedEvent>(
        (e) => unlocked.add(e.id),
      );

      engine.achievements
        ..restore('first_win', unlocked: false, progress: 0)
        ..restore('coins', unlocked: false, progress: 5);
      expect(
        engine.achievements.getAchievement('first_win')!.isUnlocked,
        false,
      );
      expect(engine.achievements.getAchievement('coins')!.progress, 5);
      expect(unlocked, isEmpty);
      expect(await saved(engine), [
        {'id': 'coins', 'unlocked': 0, 'progress': 5.0},
        {'id': 'first_win', 'unlocked': 0, 'progress': 0.0},
      ]);
      // Locked again, it can be unlocked again.
      engine.achievements.unlock('first_win');
      expect(unlocked, ['first_win']);
    });

    test('progress that reaches the goal unlocks; a boolean one keeps no '
        'progress; not finite is ignored', () async {
      final log = captureLog('ignored');
      final engine = await engineWith([
        AchievementManager(storage: memory)
          ..define(_coins(goal: 10))
          ..define(_firstWin()),
      ]);
      engine.achievements
        ..restore('coins', unlocked: false, progress: 25)
        ..restore('first_win', unlocked: false, progress: 3)
        ..restore('first_win', unlocked: true, progress: double.nan);
      final coins = engine.achievements.getAchievement('coins')!;
      expect([coins.isUnlocked, coins.progress], [true, 10]);
      final firstWin = engine.achievements.getAchievement('first_win')!;
      expect([firstWin.isUnlocked, firstWin.progress], [false, 0]);
      expect(log, hasLength(1));
    });

    test('one not defined yet gets the state when it is, and is saved '
        'meanwhile', () async {
      final engine = await engineWith([AchievementManager(storage: memory)]);
      engine.achievements.restore('coins', unlocked: false, progress: 12);
      expect(await saved(engine), [
        {'id': 'coins', 'unlocked': 0, 'progress': 12.0},
      ]);
      engine.achievements.define(_coins());
      expect(engine.achievements.getAchievement('coins')!.progress, 12);
    });

    test('made before start, it wins over what was saved', () async {
      final context = await contextWithSaved(memory, [
        ..._saved,
        "INSERT INTO jge_achievements (id, unlocked, progress) "
            "VALUES ('later', 1, 0.0)",
      ]);
      final manager = AchievementManager(storage: memory)
        ..define(_coins())
        ..define(_firstWin())
        ..restore('first_win', unlocked: false, progress: 0)
        ..restore('coins', unlocked: false, progress: 7)
        ..restore('later', unlocked: false, progress: 0);
      final engine = await engineWith([manager], context: context);
      expect(
        engine.achievements.getAchievement('first_win')!.isUnlocked,
        false,
      );
      expect(engine.achievements.getAchievement('coins')!.progress, 7);
      expect(await saved(engine), [
        {'id': 'coins', 'unlocked': 0, 'progress': 7.0},
        {'id': 'first_win', 'unlocked': 0, 'progress': 0.0},
        {'id': 'later', 'unlocked': 0, 'progress': 0.0},
      ]);
      engine.achievements.define(
        Achievement(id: 'later', name: 'Later', description: ''),
      );
      expect(engine.achievements.getAchievement('later')!.isUnlocked, false);
    });
  });

  test(
    'progress made while it was stopped counts when it starts again',
    () async {
      useTemporaryFolders();
      final storage = newPersistentStorage();
      final manager = AchievementManager(storage: storage)..define(_coins());
      final engine = await engineWith([manager]);
      manager.incrementProgress('coins', 10);
      await engine.services.remove(manager);
      manager.incrementProgress('coins', 5);
      await engine.services.add(manager);
      expect(manager.getAchievement('coins')!.progress, 15);
      await manager.flush();
      expect(await rowsOf(engine, storage, 'jge_achievements'), [
        {'id': 'coins', 'unlocked': 0, 'progress': 15.0},
      ]);
    },
  );
}
