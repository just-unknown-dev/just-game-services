import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_services/just_game_services.dart';

import '../support/services_harness.dart';

void main() {
  test('GameServices.all is the six of them, saving to one storage', () {
    final all = GameServices.all(storage: memory);
    expect(all.map((s) => s.runtimeType), [
      AchievementManager,
      AuthManager,
      LeaderboardManager,
      CurrencyManager,
      InventoryManager,
      AdsManager,
    ]);
    expect((all[0] as AchievementManager).storage, memory);
    expect((all[3] as CurrencyManager).storage, memory);
    expect((all[4] as InventoryManager).storage, memory);
  });

  test('by default they save to jge_engine on disk, as 1.x did', () {
    final all = GameServices.all();
    expect(
      (all.first as AchievementManager).storage,
      const ServiceStorage.persistent('jge_engine'),
    );
  });
}
