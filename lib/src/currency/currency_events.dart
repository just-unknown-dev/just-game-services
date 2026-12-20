/// What the currency wallet tells the game.
library;

import 'package:just_game_engine/just_game_engine.dart';

/// Fired on the world's event bus when a currency's balance changes.
final class CurrencyChangedEvent extends GameEvent {
  /// The event for [currencyId], whose balance went from [previousBalance]
  /// to [newBalance].
  CurrencyChangedEvent({
    required this.currencyId,
    required this.previousBalance,
    required this.newBalance,
  });

  /// The currency, as the game names it (`'coins'`, `'gems'`).
  final String currencyId;

  /// The balance before the change.
  final int previousBalance;

  /// The balance after it.
  final int newBalance;
}
