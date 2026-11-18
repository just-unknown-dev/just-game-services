import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_services/just_game_services.dart';

void main() {
  Achievement withGoal(double goal) => Achievement(
    id: 'coins',
    name: 'Coins',
    description: '',
    type: AchievementType.progress,
    goal: goal,
  );

  test('the goal must be a positive, finite number', () {
    for (final goal in [0.0, -1.0, double.nan, double.infinity]) {
      expect(
        () => withGoal(goal),
        throwsA(isA<ArgumentError>().having((e) => e.name, 'name', 'goal')),
        reason: '$goal',
      );
    }
    expect(withGoal(0.5).goal, 0.5);
  });

  test('a new achievement is locked, with no progress', () {
    final a = Achievement(id: 'first_win', name: 'First Win', description: '');
    expect(a.type, AchievementType.boolean);
    expect(a.goal, 1.0);
    expect(a.isUnlocked, isFalse);
    expect(a.progress, 0.0);
    expect(a.percentComplete, 0.0);
  });

  test('percentComplete follows progress, and is 100 once unlocked', () {
    final progress = withGoal(40)..progressInternal = 10;
    expect(progress.percentComplete, 25.0);
    progress.isUnlockedInternal = true;
    expect(progress.percentComplete, 100.0);

    final boolean = Achievement(id: 'b', name: 'B', description: '');
    expect(boolean.percentComplete, 0.0);
    boolean.isUnlockedInternal = true;
    expect(boolean.percentComplete, 100.0);
  });
}
