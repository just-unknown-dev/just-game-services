/// An achievement, and the player's progress on it.
library;

import 'package:meta/meta.dart';

/// Whether an achievement takes one action or builds up progress.
enum AchievementType {
  /// Unlocked by one action (`AchievementManager.unlock`).
  boolean,

  /// Unlocked when its progress reaches [Achievement.goal]
  /// (`AchievementManager.incrementProgress` and `setProgress`).
  progress,
}

/// An achievement a game defines (`AchievementManager.define`), with the
/// player's progress on it.
///
/// What it is ([id], [name], [description], [type], [goal]) is set when it
/// is made. How far the player has got ([isUnlocked], [progress]) is the
/// manager's to change, and the manager saves it between sessions.
final class Achievement {
  /// The achievement [id], shown to players as [name] and [description].
  ///
  /// A [AchievementType.progress] one unlocks when its progress reaches
  /// [goal]. Throws an [ArgumentError] unless [goal] is a positive, finite
  /// number.
  Achievement({
    required this.id,
    required this.name,
    required this.description,
    this.type = AchievementType.boolean,
    this.goal = 1.0,
  }) {
    if (!goal.isFinite || goal <= 0) {
      throw ArgumentError.value(goal, 'goal', 'must be positive and finite');
    }
  }

  /// What the game's code and the saves call it; one per achievement.
  final String id;

  /// Its name, as players see it.
  final String name;

  /// What it asks of the player, as players see it.
  final String description;

  /// Whether it takes one action or builds up progress.
  final AchievementType type;

  /// The progress that unlocks a [AchievementType.progress] achievement.
  /// Ignored for [AchievementType.boolean].
  final double goal;

  double _progress = 0.0;
  bool _isUnlocked = false;

  /// Whether the player has unlocked it.
  bool get isUnlocked => _isUnlocked;

  /// How far a [AchievementType.progress] achievement has got, from 0 to
  /// [goal]. Always 0 for a [AchievementType.boolean] one.
  double get progress => _progress;

  /// How complete it is, from 0 to 100: 100 once unlocked, and 0 for a
  /// [AchievementType.boolean] one until then.
  double get percentComplete {
    if (_isUnlocked) return 100.0;
    if (type == AchievementType.boolean) return 0.0;
    return (_progress / goal * 100.0).clamp(0.0, 100.0);
  }

  /// Sets [isUnlocked]. For `AchievementManager`.
  @internal
  set isUnlockedInternal(bool value) => _isUnlocked = value;

  /// Sets [progress]. For `AchievementManager`.
  @internal
  set progressInternal(double value) => _progress = value;
}
