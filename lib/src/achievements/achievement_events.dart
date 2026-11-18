/// What the achievements tell the game.
library;

import 'package:just_game_engine/just_game_engine.dart';

/// Fired on the world's event bus when an achievement is first unlocked.
///
/// Subscribe with [EventBus.on]:
/// ```dart
/// engine.world.events.on<AchievementUnlockedEvent>((e) {
///   showUnlockToast(e.name);
/// });
/// ```
class AchievementUnlockedEvent extends GameEvent {
  /// The event for the achievement [id], called [name].
  AchievementUnlockedEvent({required this.id, required this.name});

  /// The achievement's id (`Achievement.id`).
  final String id;

  /// The achievement's name, as players see it (`Achievement.name`).
  final String name;
}

/// Fired on the world's event bus when a progress achievement advances.
///
/// [percentComplete] is from 0 to 100. When the goal is reached, an
/// [AchievementUnlockedEvent] follows it.
class AchievementProgressUpdatedEvent extends GameEvent {
  /// The event for the achievement [id], now [percentComplete] complete.
  AchievementProgressUpdatedEvent({
    required this.id,
    required this.percentComplete,
  });

  /// The achievement's id (`Achievement.id`).
  final String id;

  /// How complete it is now, from 0 to 100.
  final double percentComplete;
}
