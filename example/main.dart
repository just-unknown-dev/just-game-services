// Game services in an engine: an achievement, a wallet and an inventory,
// saved between runs, with a provider that only prints what it is told.

import 'package:flutter/material.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_services/just_game_services.dart';

/// Where a game would reach Play Games or Game Center; this one prints.
class PrintingAchievementProvider implements AchievementProvider {
  @override
  Future<void> initialize() async => debugPrint('provider: ready');

  @override
  Future<void> unlockAchievement(String id) async =>
      debugPrint('provider: unlocked $id');

  @override
  Future<void> reportProgress(String id, double percentComplete) async =>
      debugPrint('provider: $id at $percentComplete%');

  @override
  Future<void> dispose() async {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final engine = Engine(
    config: EngineConfig(
      services: [
        AchievementManager()
          ..define(
            Achievement(
              id: 'collector',
              name: 'Collector',
              description: 'Collect 100 coins',
              type: AchievementType.progress,
              goal: 100,
            ),
          )
          ..registerProvider(PrintingAchievementProvider()),
        CurrencyManager(),
        InventoryManager()
          ..define(const InventoryItem(id: 'key', name: 'Key', maxStack: 3)),
      ],
    ),
  );
  await engine.initialize(); // starts the services, reads what was saved

  engine.world.events.on<AchievementUnlockedEvent>(
    (e) => debugPrint('Unlocked: ${e.name}'),
  );
  engine.currency.add('coins', 10);
  engine.achievements.incrementProgress('collector', 10);
  engine.inventory.addItem('key');
  await engine.currency.flush(); // or wait: changes are written a moment later

  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: Text(
            'Coins: ${engine.currency.getBalance('coins')}, '
            'keys: ${engine.inventory.getQuantity('key')}',
          ),
        ),
      ),
    ),
  );
}
