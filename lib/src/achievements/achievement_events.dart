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
final class AchievementUnlockedEvent extends GameEvent {
  /// The event for the achievement [id], called [name].
  AchievementUnlockedEvent({
    required this.id,
    required this.name,
    this.restored = false,
  });

  /// The achievement's id (`Achievement.id`).
  final String id;

  /// The achievement's name, as players see it (`Achievement.name`).
  final String name;

  /// Whether it was unlocked elsewhere and brought here
  /// (`AchievementManager.restore`), say from a cloud save, rather than just
  /// now in play. A game shows no toast for one, as a rule.
  final bool restored;
}

/// Fired on the world's event bus when a progress achievement advances.
///
/// [percentComplete] is from 0 to 100. When the goal is reached, an
/// [AchievementUnlockedEvent] follows it.
final class AchievementProgressUpdatedEvent extends GameEvent {
  /// The event for the achievement [id], now [percentComplete] complete.
  AchievementProgressUpdatedEvent({
    required this.id,
    required this.percentComplete,
    this.restored = false,
  });

  /// The achievement's id (`Achievement.id`).
  final String id;

  /// How complete it is now, from 0 to 100.
  final double percentComplete;

  /// Whether the progress was brought here (`AchievementManager.restore`)
  /// rather than made just now in play.
  final bool restored;
}
